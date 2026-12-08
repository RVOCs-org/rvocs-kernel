#!/bin/bash
# Rebuild amdgpu.ko for a given kernel with the KFD indirect-link fix.
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(dirname "$SELF")
KVER=${KVER:-$(uname -r)}; WORK=${WORK:-$ROOT/work}; OUT=$WORK/out
WITH_DEBUG=0; USE_COCCI=1; REBASE=""; SRCVER_OVERRIDE=""
while [ $# -gt 0 ]; do case "$1" in
  --with-debug) WITH_DEBUG=1;; --no-cocci) USE_COCCI=0;;
  --kernel) KVER=$2; shift;; --rebase) REBASE=$2; shift;; --srcver) SRCVER_OVERRIDE=$2; shift;;
  *) echo "unknown arg: $1" >&2; exit 2;; esac; shift; done
die(){ echo "ERROR: $*" >&2; exit 1; }
KDIR=${KDIR:-/lib/modules/$KVER/build}
[ -d "$KDIR" ] || die "$KDIR missing (install kernel headers for $KVER)"
for t in make gcc patch strip zstd; do command -v $t >/dev/null || die "missing tool: $t"; done
mkdir -p "$OUT" "$WORK/logs"
. /etc/os-release
SRC=""
if [ -n "$REBASE" ]; then echo "rebase mode: apply cocci then diff into patches/lines/$REBASE/"; fi
# ---- fetch kernel source ----
case " $ID $ID_LIKE " in
*debian*|*ubuntu*)
  BASE=${KVER%%-*}; ABI=$(echo "$KVER" | awk -F- '{print $2}')
  SRCVER=$(apt-cache madison linux-source-$BASE 2>/dev/null | awk '{print $3}' | grep -E "^${BASE}-${ABI}\." | head -1 || true)
  [ -n "${SRCVER_OVERRIDE:-}" ] && SRCVER=$SRCVER_OVERRIDE
  [ -n "${SRCVER:-}" ] || SRCVER=$(apt-cache policy linux-source-$BASE 2>/dev/null | awk '/Candidate:/{print $2}')
  [ -n "${SRCVER:-}" ] && [ "$SRCVER" != "(none)" ] || die "linux-source-$BASE not in apt cache (sudo apt update?)"
  DEB=$(ls "$WORK"/linux-source-"${BASE}"_"$SRCVER"_*.deb 2>/dev/null | head -1 || true)
  [ -n "$DEB" ] || { ( cd "$WORK" && apt-get download "linux-source-$BASE=$SRCVER" ); DEB=$(ls "$WORK"/linux-source-"${BASE}"_"$SRCVER"_*.deb | head -1); }
  rm -rf "$WORK/pkg" "$WORK/src"; dpkg-deb -x "$DEB" "$WORK/pkg"
  TAR=$(find "$WORK/pkg/usr/src" -name 'linux-source-*.tar.*' | head -1); [ -n "$TAR" ] || die "source tarball not found"
  mkdir -p "$WORK/src"; KNAME=ksrc-$BASE
  tar -xf "$TAR" -C "$WORK/src" --wildcards '*/drivers/gpu/drm/amd/*'
  rm -rf "$WORK/src/$KNAME"; mv "$WORK/src"/linux-source-* "$WORK/src/$KNAME"; SRC="$WORK/src/$KNAME";;
*rhel*|*fedora*|*centos*)
  command -v dnf >/dev/null || die "dnf required on RHEL family"
  ( cd "$WORK" && dnf download --source kernel >/dev/null 2>&1 ) || die "dnf download --source kernel failed (enable source repo)"
  SRPM=$(ls "$WORK"/kernel-*.src.rpm | head -1); tar -xf "$SRPM" -C "$WORK" linux-*.tar.xz 2>/dev/null || rpm2cpio "$SRPM" | cpio -idm --quiet './linux-*.tar.xz'
  KNAME=ksrc-$KVER; rm -rf "$WORK/src/$KNAME"; mkdir -p "$WORK/src"
  tar -xf "$WORK"/linux-*.tar.xz -C "$WORK/src" --wildcards '*/drivers/gpu/drm/amd/*'
  mv "$WORK/src"/linux-* "$WORK/src/$KNAME"; SRC="$WORK/src/$KNAME";;
*) die "unsupported distro: $ID";;
esac
AMD=$SRC/drivers/gpu/drm/amd; [ -d "$AMD/amdgpu" ] || die "amd subtree extraction failed"
case "$AMD" in *linux*) die "build path contains 'linux' token ($AMD) - set WORK to a path without it";; esac
# ---- apply patch ----
done_patch=0
if [ "$USE_COCCI" = 1 ] && command -v spatch >/dev/null; then
  spatch --sp-file "$ROOT/patches/functional.cocci" --dir "$AMD" --in-place --very-quiet && done_patch=1 || true
  grep -rq 'continue with direct p2p' "$AMD" || done_patch=0
fi
if [ "$done_patch" = 0 ]; then
  echo "== cocci unavailable/ineffective, falling back to quilt patch"
  patch -p1 -d "$SRC" --dry-run -l --fuzz=3 < "$ROOT/patches/7001-drm-amdkfd-dont-abort-topology-on-indirect-link.patch" \
    || die "7001 does not apply to this kernel; run --rebase and add patches/lines/$(echo "$KVER" | cut -d- -f1-2)/"
  patch -p1 -d "$SRC" -l --fuzz=3 < "$ROOT/patches/7001-drm-amdkfd-dont-abort-topology-on-indirect-link.patch"
fi
if [ "$WITH_DEBUG" = 1 ]; then patch -p1 -d "$SRC" -l --fuzz=3 < "$ROOT/patches/7002-drm-amdgpu-p2pchk-diagnostics.patch"; fi
grep -q 'continue with direct p2p' "$AMD/amdkfd/kfd_topology.c" || die "functional patch not present"
# ---- TRACE_INCLUDE_PATH absolute ----
for f in $(grep -rl 'define TRACE_INCLUDE_PATH' "$AMD"); do sed -i "s|^\(#define TRACE_INCLUDE_PATH\).*|\1 $(dirname "$f")|" "$f"; done
# ---- build ----
make -C "$KDIR" M="$AMD/amdgpu" modules -j"$(nproc)" > "$WORK/logs/build.log" 2>&1 || { tail -40 "$WORK/logs/build.log" >&2; die "build failed"; }
cp -f "$AMD/amdgpu/amdgpu.ko" "$OUT/amdgpu_p2p.ko"; strip --strip-debug "$OUT/amdgpu_p2p.ko"
zstd -q -f -19 -o "$OUT/amdgpu_p2p.ko.zst" "$OUT/amdgpu_p2p.ko"
# ---- self-check ----
V=$(modinfo -F vermagic "$OUT/amdgpu_p2p.ko.zst" | awk '{print $1}'); [ "$V" = "$KVER" ] || die "vermagic $V != $KVER"
[ "$(grep -ac 'continue with direct p2p' "$OUT/amdgpu_p2p.ko")" = 1 ] || die "functional marker missing"
[ "$WITH_DEBUG" = 0 ] || [ "$(grep -ac P2PCHK "$OUT/amdgpu_p2p.ko")" = 1 ] || die "P2PCHK marker missing"
echo "OK: $OUT/amdgpu_p2p.ko.zst"; md5sum "$OUT/amdgpu_p2p.ko.zst"
echo "next: sudo bash scripts/install.sh $OUT/amdgpu_p2p.ko.zst && sudo systemctl reboot"

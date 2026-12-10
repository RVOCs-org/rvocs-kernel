#!/bin/bash
# Rebuild amdgpu.ko for a given kernel with the KFD indirect-link fix.
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(dirname "$SELF")
KB_ROOT=$(cd "$ROOT/../../.." && pwd)
KVER=${KVER:-$(uname -r)}; WORK=${WORK:-$ROOT/work}; OUT=$WORK/out
WITH_DEBUG=0; USE_COCCI=1; REBASE=""; SRCVER_OVERRIDE=""
while [ $# -gt 0 ]; do case "$1" in
  --with-debug) WITH_DEBUG=1;; --no-cocci) USE_COCCI=0;;
  --kernel) KVER=$2; shift;; --rebase) REBASE=$2; shift;; --srcver) SRCVER_OVERRIDE=$2; shift;;
  *) echo "unknown arg: $1" >&2; exit 2;; esac; shift; done
die(){ echo "ERROR: $*" >&2; exit 1; }
md5of(){ md5sum "$1" | cut -d' ' -f1; }
. "$KB_ROOT/lib/os/load.sh"
os_load
KDIR=${KDIR:-/lib/modules/$KVER/build}
[ -d "$KDIR" ] || die "$KDIR missing (install kernel headers for $KVER)"
for t in make gcc patch strip zstd; do command -v $t >/dev/null || die "missing tool: $t"; done
mkdir -p "$OUT" "$WORK/logs"
SRC=""
if [ -n "$REBASE" ]; then echo "rebase mode: apply cocci then diff into patches/lines/$REBASE/"; fi
# ---- fetch kernel source (OS-specific, see lib/os/) ----
SRC=$(os_fetch_ksrc "$WORK" "$KVER" "$SRCVER_OVERRIDE") || die "kernel source fetch failed for $KVER ($(os_name))"
OS_SRCVER=$(cat "$WORK/src/SRCVER" 2>/dev/null || echo "")   # set by lib/os via file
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
# ---- build manifest (consumed by kb pack / docs) ----
cat > "$OUT/build-info.txt" <<EOF
series=amdkfd-indirect-link
kver=$KVER
srcver=${OS_SRCVER:-unknown}
os=$(os_name)
ko_md5=$(md5of "$OUT/amdgpu_p2p.ko.zst")
ko_size=$(stat -c%s "$OUT/amdgpu_p2p.ko.zst")
vermagic=$V
with_debug=$WITH_DEBUG
built=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF
echo "OK: $OUT/amdgpu_p2p.ko.zst"; md5sum "$OUT/amdgpu_p2p.ko.zst"
echo "next: kb module install --series amdkfd-indirect-link $OUT/amdgpu_p2p.ko.zst && sudo systemctl reboot"

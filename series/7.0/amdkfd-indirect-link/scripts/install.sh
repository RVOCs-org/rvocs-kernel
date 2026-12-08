#!/bin/bash
# Install the P2P-patched amdgpu module.
#   sudo bash install.sh <amdgpu_p2p.ko.zst>   # in-tree replace + backup + initramfs
#   sudo bash install.sh --dkms                # DKMS build/install into updates/dkms
#   bash install.sh --backup-only              # only refresh the stock backup (testable)
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(dirname "$SELF"); KVER=$(uname -r)
BACKUP_DIR=${BACKUP_DIR:-/root}
MODDIR=${MODDIR:-/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu}
if [ -z "${DST:-}" ]; then
  if   [ -f "$MODDIR/amdgpu.ko.zst" ]; then DST="$MODDIR/amdgpu.ko.zst"
  elif [ -f "$MODDIR/amdgpu.ko" ];     then DST="$MODDIR/amdgpu.ko"
  else echo "ERROR: no amdgpu.ko[.zst] under $MODDIR" >&2; exit 1; fi
fi
case "$DST" in *.ko.zst) SUF=.ko.zst;; *.ko) SUF=.ko;; *) echo "ERROR: odd module name $DST" >&2; exit 1;; esac
md5of(){ md5sum "$1" | cut -d' ' -f1; }

# Keep the true stock module next to a checksum sidecar.
# A pre-existing backup whose checksum differs from what we are about to replace is
# ROTATED (never silently reused): the canonical path always mirrors the module that
# is being replaced right now, so restore.sh cannot bring back a foreign kernel build.
ensure_stock_backup(){
  local dst=$1 base="$BACKUP_DIR/amdgpu_stock_$KVER$SUF" cur old rot
  [ -f "$dst" ] || { echo "ERROR: $dst not found (unexpected module layout)" >&2; return 1; }
  cur=$(md5of "$dst")
  if [ -f "$base" ]; then
    old=$(md5of "$base")
    if [ "$old" = "$cur" ]; then
      [ -f "$base.md5" ] || echo "$cur" > "$base.md5"   # heal missing sidecar
      echo "backup ok: $base ($cur)"; return 0
    fi
    rot="$base.rot.$(date +%Y%m%d-%H%M%S)"
    mv -f "$base" "$rot"; [ -f "$base.md5" ] && mv -f "$base.md5" "$rot.md5" || true
    echo "rotated stale backup -> $rot ($old)"
  fi
  cp -p "$dst" "$base"; echo "$cur" > "$base.md5"
  echo "backup: $base ($cur)"
}

KO=""; DKMS=0; BACKUP_ONLY=0
while [ $# -gt 0 ]; do case "$1" in
  --dkms) DKMS=1;; --backup-only) BACKUP_ONLY=1;; *) KO=$1;; esac; shift; done

if [ "$BACKUP_ONLY" = 1 ]; then ensure_stock_backup "$DST"; exit 0; fi
[ "$(id -u)" = 0 ] || { echo "run as root: sudo bash $0 <ko> | --dkms" >&2; exit 1; }

if [ "$DKMS" = 1 ]; then
  command -v dkms >/dev/null || { echo "dkms not installed" >&2; exit 1; }
  SRC=$(ls -d "${WORK:-$ROOT/work}"/src/ksrc-* 2>/dev/null | head -1)
  [ -n "$SRC" ] || { echo "run scripts/build.sh first (DKMS for in-tree amdgpu needs kernel SOURCE, not just headers)" >&2; exit 1; }
  PV=${PKGVER:-1.0}; case "$PV" in *[!0-9.]*) echo "bad PKGVER '$PV'" >&2; exit 2;; esac
  ensure_stock_backup "$DST"
  D=/usr/src/rvocs-kfd-p2p-$PV; rm -rf "$D"; mkdir -p "$D"
  cp -a "$SRC"/. "$D"/
  sed "s|@SRCDIR@|$D/drivers/gpu/drm/amd/amdgpu|g; s|@PKGVER@|$PV|g" "$ROOT/dkms/dkms.conf.in" > "$D/dkms.conf"
  for v in $(dkms status -m rvocs-kfd-p2p 2>/dev/null | awk -F'[/,]' '{print $2}'); do dkms remove -m rvocs-kfd-p2p -v "$v" --all || true; done
  dkms add -m rvocs-kfd-p2p -v "$PV"; dkms build -m rvocs-kfd-p2p -v "$PV" -k "$KVER"
  dkms install -m rvocs-kfd-p2p -v "$PV" -k "$KVER" --force
  depmod -a "$KVER"; command -v update-initramfs >/dev/null && update-initramfs -u -k "$KVER" || true
  echo "DKMS installed into /lib/modules/$KVER/updates/dkms (overrides in-tree). Reboot required."
  exit 0
fi

[ -f "${KO:-}" ] || { echo "usage: sudo bash $0 <amdgpu_p2p.ko.zst> | --dkms" >&2; exit 1; }
VM=$(modinfo -F vermagic "$KO" | awk '{print $1}')
[ "$VM" = "$KVER" ] || { echo "vermagic $VM != $KVER; rebuild first (scripts/build.sh)" >&2; exit 1; }
ensure_stock_backup "$DST"
TMPK=$(mktemp /tmp/amdgpu_inst.XXXXXX)
case "$KO" in *.zst) zstd -dc "$KO" > "$TMPK";; *) cp -f "$KO" "$TMPK";; esac
if [ "$SUF" = .ko.zst ]; then
  zstd -q -19 -f -o "$DST" "$TMPK"; chmod 644 "$DST"; chown root:root "$DST"
else
  install -m 644 -o root -g root "$TMPK" "$DST"
fi
rm -f "$TMPK"
depmod -a "$KVER"
if command -v update-initramfs >/dev/null; then update-initramfs -u -k "$KVER"; elif command -v dracut >/dev/null; then dracut -f; else echo "WARN: regenerate initramfs manually"; fi
echo "installed $DST"; echo "REBOOT required. NEVER modprobe -r amdgpu on this platform."

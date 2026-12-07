#!/bin/bash
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(dirname "$SELF"); KVER=$(uname -r)
KO=""; DKMS=0
while [ $# -gt 0 ]; do case "$1" in --dkms) DKMS=1;; *) KO=$1;; esac; shift; done
if [ "$DKMS" = 1 ]; then
  command -v dkms >/dev/null || { echo "dkms not installed" >&2; exit 1; }
  SRC=$(ls -d "${WORK:-$ROOT/work}"/src/ksrc-* 2>/dev/null | head -1)
  [ -n "$SRC" ] || { echo "run scripts/build.sh first (needs work/src/ksrc-*); DKMS for in-tree amdgpu requires kernel SOURCE, not just headers" >&2; exit 1; }
  PV=${PKGVER:-1.0}
  case "$PV" in *[!0-9.]*) echo "bad PKGVER '$PV'" >&2; exit 2;; esac
  D=/usr/src/rvocs-kfd-p2p-$PV; rm -rf "$D"; mkdir -p "$D"
  cp -a "$SRC"/. "$D"/; sed "s|@SRCDIR@|$D/drivers/gpu/drm/amd/amdgpu|g; s|@PKGVER@|$PV|g" "$ROOT/dkms/dkms.conf.in" > "$D/dkms.conf"
  for v in $(dkms status -m rvocs-kfd-p2p 2>/dev/null | awk -F'[/,]' '{print $2}'); do dkms remove -m rvocs-kfd-p2p -v "$v" --all || true; done
  dkms add -m rvocs-kfd-p2p -v "$PV"; dkms build -m rvocs-kfd-p2p -v "$PV" -k "$KVER"; dkms install -m rvocs-kfd-p2p -v "$PV" -k "$KVER" --force
  depmod -a "$KVER"; command -v update-initramfs >/dev/null && update-initramfs -u -k "$KVER" || true
  echo "DKMS installed into /lib/modules/$KVER/updates/dkms (overrides in-tree). Reboot required."; exit 0
fi
[ -f "$KO" ] || { echo "usage: sudo bash install.sh <amdgpu_p2p.ko.zst> | --dkms" >&2; exit 1; }
VM=$(modinfo -F vermagic "$KO" | awk '{print $1}')
[ "$VM" = "$KVER" ] || { echo "vermagic $VM != $KVER; rebuild first" >&2; exit 1; }
DST=/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst
[ -f "$DST" ] || { echo "$DST not found (unexpected layout)" >&2; exit 1; }
B=/root/amdgpu_stock_$KVER.ko.zst; [ -f "$B" ] || { cp -p "$DST" "$B"; echo "backup: $B"; }
install -m 644 -o root -g root "$KO" "$DST"; depmod -a "$KVER"
command -v update-initramfs >/dev/null && update-initramfs -u -k "$KVER" || command -v dracut >/dev/null && dracut -f || echo "WARN: update initramfs manually"
echo "installed $DST"; echo "REBOOT required. NEVER modprobe -r amdgpu on this platform."

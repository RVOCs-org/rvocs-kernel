#!/bin/bash
set -euo pipefail
[ "$(id -u)" = 0 ] || exec sudo bash "$0" "$@"
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(dirname "$SELF")
KB_ROOT=$(cd "$ROOT/../../.." && pwd); KVER=$(uname -r)
. "$KB_ROOT/lib/os/load.sh"; os_load
if [ "${1:-}" = "--reinstall" ]; then
  if command -v apt-get >/dev/null; then apt-get install -y --reinstall "linux-modules-$KVER"; else dnf reinstall -y kernel-modules; fi
elif command -v dkms >/dev/null && dkms status -m rvocs-kfd-p2p 2>/dev/null | grep -q .; then
  for v in $(dkms status -m rvocs-kfd-p2p | awk -F'[/,]' '{print $2}'); do dkms remove -m rvocs-kfd-p2p -v "$v" --all || true; done
else
  MODDIR=${MODDIR:-$(os_moddir "$KVER")}
  if   [ -f "$MODDIR/amdgpu.ko.zst" ]; then DST="$MODDIR/amdgpu.ko.zst"
  elif [ -f "$MODDIR/amdgpu.ko" ];     then DST="$MODDIR/amdgpu.ko"
  else echo "ERROR: no amdgpu.ko[.zst] under $MODDIR" >&2; exit 1; fi
  case "$DST" in *.ko.zst) SUF=.ko.zst;; *.ko) SUF=.ko;; *) echo "ERROR: odd module $DST" >&2; exit 1;; esac
  B=${BACKUP_DIR:-/root}/amdgpu_stock_$KVER$SUF; [ -f "$B" ] || { echo "no backup; use --reinstall" >&2; exit 1; }
  if [ -f "$B.md5" ] && [ "$(md5sum "$B" | cut -d' ' -f1)" != "$(cat "$B.md5")" ]; then
    echo "WARN: backup checksum mismatch ($B); use --reinstall to be safe" >&2
  fi
  install -m 644 -o root -g root "$B" "$DST"
fi
rm -rf /usr/src/rvocs-kfd-p2p-*
os_refresh_module_deps "$KVER"
echo "restored. Reboot: sudo systemctl reboot"

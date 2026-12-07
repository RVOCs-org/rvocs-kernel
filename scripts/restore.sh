#!/bin/bash
set -euo pipefail
[ "$(id -u)" = 0 ] || exec sudo bash "$0" "$@"
KVER=$(uname -r)
if [ "${1:-}" = "--reinstall" ]; then
  if command -v apt-get >/dev/null; then apt-get install -y --reinstall linux-modules-$KVER; else dnf reinstall -y kernel-modules; fi
elif command -v dkms >/dev/null && dkms status -m rvocs-kfd-p2p 2>/dev/null | grep -q .; then
  for v in $(dkms status -m rvocs-kfd-p2p | awk -F'[/,]' '{print $2}'); do dkms remove -m rvocs-kfd-p2p -v "$v" --all || true; done
else
  DST=/lib/modules/$KVER/kernel/drivers/gpu/drm/amd/amdgpu/amdgpu.ko.zst
  B=/root/amdgpu_stock_$KVER.ko.zst; [ -f "$B" ] || { echo "no backup; use --reinstall" >&2; exit 1; }
  install -m 644 -o root -g root "$B" "$DST"
fi
rm -rf /usr/src/rvocs-kfd-p2p-*
depmod -a "$KVER"; command -v update-initramfs >/dev/null && update-initramfs -u -k "$KVER" || true
echo "restored. Reboot: sudo systemctl reboot"

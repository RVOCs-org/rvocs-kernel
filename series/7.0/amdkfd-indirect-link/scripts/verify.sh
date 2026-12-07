#!/bin/bash
set -uo pipefail
[ "$(id -u)" = 0 ] || exec sudo bash "$0" "$@"
echo "=== kernel ==="; uname -r
echo "=== kfd p2p_links_count (GPU nodes must be >0 for same-switch peers) ==="
for n in /sys/class/kfd/kfd/topology/nodes/*; do
  simd=$(grep -m1 simd_count "$n/properties" | awk '{print $2}')
  [ "${simd:-0}" = 0 ] && continue
  echo "node $(basename "$n") simd=$simd p2p_links=$(grep -m1 p2p_links_count "$n/properties" | awk '{print $2}')"
done
echo "=== dmesg ==="
dmesg | grep -E 'indirect link creation failed|P2PCHK' | sed -n '1,40p'
echo "indirect_warns=$(dmesg | grep -c 'indirect link creation failed')  p2pchk_ok=$(dmesg | grep P2PCHK | grep -c 'p2p_access=1.*addr=1')"
echo "HIP check: see tests/p2p_bw_multi.hip (run in ROCm container with /dev/kfd,/dev/dri,--ipc=host)"

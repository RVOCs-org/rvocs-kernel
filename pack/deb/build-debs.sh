#!/bin/bash
# Build the .deb delivery set for the module pipeline.
#
#   rvocs-kfd-p2p-modules-<kver>_<version>_<arch>.deb
#       patched amdgpu.ko.zst under /lib/modules/<kver>/updates/drm/amd/amdgpu/
#       (shadows the in-tree module; dpkg -r brings the stock one back)
#   rvocs-kfd-p2p-follow_<version>_all.deb
#       install-once package: apt hook that keeps every installed kernel
#       supplied with its matching module package, now and after upgrades
#
# Usage:  SERIES=amdkfd-indirect-link DEBVER=0.1.0-1 ABIS=all \
#         bash pack/deb/build-debs.sh
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd); ROOT=$(cd "$SELF/../.." && pwd)
. "$ROOT/lib/common.sh"
os_load
[ "$(os_pkg_format)" = deb ] || die "build-debs: host is not deb-based ($(os_name))"

SERIES=${SERIES:-amdkfd-indirect-link}
# NB: never name this VERSION — `. /etc/os-release` (inside os_load) would clobber it.
DEBVER=${DEBVER:-0.1.0-1}
ABIS=${ABIS:-all}
OUTDIR=${OUTDIR:-$ROOT/dist}
MAINTAINER=${MAINTAINER:-RVOCs <kernel@rvocs.org>}
HOMEPAGE=${HOMEPAGE:-https://github.com/RVOCs-org/rvocs-kernel}
PKG=rvocs-kfd-p2p
case "$DEBVER" in ''|*[!0-9A-Za-z.+~-]*) die "invalid deb version '$DEBVER'";; esac
[ -d "$OUTDIR" ] || mkdir -p "$OUTDIR"
ARCH=$(dpkg --print-architecture)
STAGE=$OUTDIR/.stage
rm -rf "$STAGE"; mkdir -p "$STAGE"
built=()

build_module_deb(){
  local kver=$1 ko=$ROOT/work/$1/out/amdgpu_p2p.ko.zst srcver="" sv
  [ -f "$ko" ] || { log "SKIP $kver: missing $ko (kb module build --abi ${kver#*-*-})"; return 1; }
  sv=$(abi_srcver "$kver")
  local vm; vm=$(modinfo -F vermagic "$ko" | awk '{print $1}')
  [ "$vm" = "$kver" ] || die "$kver: artifact vermagic '$vm' mismatches the kernel"
  local s=$STAGE/$kver d=$STAGE/$kver/lib/modules/$kver/updates/drm/amd/amdgpu
  mkdir -p "$d" "$s/DEBIAN"
  install -m 644 "$ko" "$d/amdgpu.ko.zst"
  local isz; isz=$(du -sk "$s" | cut -f1)
  cat > "$s/DEBIAN/control" <<EOF
Package: $PKG-modules-$kver
Version: $DEBVER
Architecture: $ARCH
Maintainer: $MAINTAINER
Installed-Size: $isz
Depends: linux-image-$kver
Section: kernel
Priority: optional
Homepage: $HOMEPAGE
Description: RVOCs patched amdgpu module for $kver
 Host kernel enablement package: KFD indirect-link fix ($SERIES).
 Built against $kver${sv:+ (linux-source $sv)}; installed under
 /lib/modules/$kver/updates/drm/amd/amdgpu/ so it shadows the in-tree module
 without touching the linux-modules-$kver package.
 Purging this package restores the stock driver at the next boot.
EOF
  cat > "$s/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
KVER=$kver
MOD=/lib/modules/\$KVER/updates/drm/amd/amdgpu/amdgpu.ko.zst
if [ -d /lib/modules/\$KVER ] && command -v depmod >/dev/null; then depmod -a "\$KVER" || true; fi
if command -v update-initramfs >/dev/null; then update-initramfs -u -k "\$KVER" >/dev/null 2>&1 || true; fi
if command -v modinfo >/dev/null && [ -f "\$MOD" ]; then
  VM=\$(modinfo -F vermagic "\$MOD" 2>/dev/null | awk '{print \$1}')
  [ "\$VM" = "\$KVER" ] || echo "rvocs-kfd-p2p: WARNING vermagic \$VM != \$KVER" >&2
fi
if [ "\$(uname -r)" = "\$KVER" ]; then
  echo "rvocs-kfd-p2p: patched amdgpu staged for the running kernel; reboot to activate."
fi
exit 0
EOF
  cat > "$s/DEBIAN/postrm" <<EOF
#!/bin/sh
set -e
KVER=$kver
if [ -d /lib/modules/\$KVER ] && command -v depmod >/dev/null; then depmod -a "\$KVER" || true; fi
if command -v update-initramfs >/dev/null; then update-initramfs -u -k "\$KVER" >/dev/null 2>&1 || true; fi
exit 0
EOF
  chmod 755 "$s/DEBIAN/postinst" "$s/DEBIAN/postrm"
  # one version per package name in dist/ (the repo only ever serves the newest)
  find "$OUTDIR" -maxdepth 1 -name "${PKG}-modules-${kver}_*.deb" -delete 2>/dev/null || true
  dpkg-deb --root-owner-group -b "$s" "$OUTDIR/${PKG}-modules-${kver}_${DEBVER}_${ARCH}.deb" >/dev/null
  built+=("${PKG}-modules-${kver}_${DEBVER}_${ARCH}.deb")
  log "deb: ${PKG}-modules-${kver}_${DEBVER}_${ARCH}.deb"
}

build_follow_deb(){
  local pkg=$PKG-follow s=$STAGE/follow
  mkdir -p "$s/DEBIAN" "$s/usr/share/rvocs-kernel" "$s/etc/apt/apt.conf.d"
  install -m 755 "$SELF/follow-hook.sh" "$s/usr/share/rvocs-kernel/abi-follow.sh"
  cat > "$s/etc/apt/apt.conf.d/99-rvocs-kernel-follow" <<'EOF'
// RVOCs kernel module follow-up: after every dpkg transaction, make sure each
// installed kernel has its matching rvocs-kfd-p2p module package.
DPkg::Post-Invoke { "if [ -x /usr/share/rvocs-kernel/abi-follow.sh ]; then /usr/share/rvocs-kernel/abi-follow.sh || true; fi"; };
EOF
  local isz; isz=$(du -sk "$s" | cut -f1)
  cat > "$s/DEBIAN/control" <<EOF
Package: $pkg
Version: $DEBVER
Architecture: all
Maintainer: $MAINTAINER
Installed-Size: $isz
Depends: apt, dpkg
Section: kernel
Priority: optional
Homepage: $HOMEPAGE
Description: RVOCs kernel patch follow-up (install once, stay patched)
 Installs an apt hook that installs rvocs-kfd-p2p-modules-<kver> for every
 installed kernel. Install this package once: from then on, kernel upgrades
 pull the matching patched amdgpu module automatically as soon as the repo
 publishes it. Purge to stop following (installed module packages stay).
EOF
  cat > "$s/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
echo "rvocs-kfd-p2p-follow: hook installed; module packages for installed kernels are synced on the next apt run."
exit 0
EOF
  cat > "$s/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if [ "$1" = purge ]; then
  echo "rvocs-kfd-p2p-follow: hook removed. Installed rvocs-kfd-p2p-modules-* packages remain;"
  echo "  remove them with: apt purge 'rvocs-kfd-p2p-modules-*'"
fi
exit 0
EOF
  chmod 755 "$s/DEBIAN/postinst" "$s/DEBIAN/postrm"
  find "$OUTDIR" -maxdepth 1 -name "${pkg}_*.deb" -delete 2>/dev/null || true
  dpkg-deb --root-owner-group -b "$s" "$OUTDIR/${pkg}_${DEBVER}_all.deb" >/dev/null
  built+=("${pkg}_${DEBVER}_all.deb")
  log "deb: ${pkg}_${DEBVER}_all.deb"
}

kip=0
while read -r k; do
  [ -n "$k" ] || continue
  build_module_deb "$k" || kip=1
done < <(abi_kvers "$ABIS")
build_follow_deb

# ---- manifest: what went into this release ----
{
  echo "# rvocs-kfd-p2p $DEBVER ($(date -u +%Y-%m-%dT%H:%M:%SZ))"
  echo "# series: $SERIES  arch: $ARCH  os: $(os_name)"
  for f in ${built[@]+"${built[@]}"}; do
    printf '%s  %s\n' "$(md5of "$OUTDIR/$f")" "$f"
  done
} > "$OUTDIR/SHA256SUMS"
log "manifest: $OUTDIR/SHA256SUMS"
rm -rf "$STAGE"
[ "$kip" = 0 ] || { log "WARN: some ABIs had no artifact and were skipped"; exit 1; }

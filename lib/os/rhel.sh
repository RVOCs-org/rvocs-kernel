# lib/os/rhel.sh — RHEL family implementation of the lib/os interface.
# NOTE: framework-complete but untested (no RHEL host validated yet); keep
# behaviour parallel to lib/os/debian.sh when touching either file.

os_name(){ echo "RHEL family (${PRETTY_NAME:-unknown})"; }
os_pkg_format(){ echo rpm; }
os_kernel_pkg(){ echo "kernel-core-$1"; }
os_moddir(){ echo "/lib/modules/$1/kernel/drivers/gpu/drm/amd/amdgpu"; }
os_updates_dir(){ echo "/lib/modules/$1/extra/amdgpu"; }

os_ensure_headers(){
  local k=$1 SUDO=""
  [ -d "/lib/modules/$k/build" ] && return 0
  command -v dnf >/dev/null || { echo "dnf missing; cannot install kernel-devel-$k" >&2; return 1; }
  [ "$(id -u)" != 0 ] && SUDO=sudo
  $SUDO dnf install -y -q "kernel-devel-$k" >&2
}

os_refresh_module_deps(){
  local k
  for k in "$@"; do
    command -v depmod >/dev/null && depmod -a "$k" || true
    command -v dracut >/dev/null && dracut -f --kver "$k" >/dev/null 2>&1 || true
  done
}

os_fetch_ksrc(){
  local work=$1 kver=$2
  local SRPM KNAME
  command -v dnf >/dev/null || { echo "dnf required on RHEL family" >&2; return 1; }
  ( cd "$work" && dnf download --source kernel >/dev/null 2>&1 ) \
    || { echo "dnf download --source kernel failed (enable source repo)" >&2; return 1; }
  SRPM=$(ls "$work"/kernel-*.src.rpm | head -1)
  tar -xf "$SRPM" -C "$work" linux-*.tar.xz 2>/dev/null \
    || rpm2cpio "$SRPM" | cpio -idm --quiet './linux-*.tar.xz'
  KNAME=ksrc-$kver; rm -rf "$work/src/$KNAME"; mkdir -p "$work/src"
  tar -xf "$work"/linux-*.tar.xz -C "$work/src" --wildcards '*/drivers/gpu/drm/amd/*' || return 1
  mv "$work/src"/linux-* "$work/src/$KNAME" || return 1
  echo "$kver" > "$work/src/SRCVER"
  echo "$work/src/$KNAME"
}

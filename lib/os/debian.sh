# lib/os/debian.sh — Debian / Ubuntu implementation of the lib/os interface.
# Covers ports.ubuntu.com riscv64 (amdgpu=m, amdgpu.ko.zst, updates/ shadowing).

os_name(){ echo "Debian family (${PRETTY_NAME:-unknown})"; }
os_pkg_format(){ echo deb; }
os_kernel_pkg(){ echo "linux-image-$1"; }
os_moddir(){ echo "/lib/modules/$1/kernel/drivers/gpu/drm/amd/amdgpu"; }
os_updates_dir(){ echo "/lib/modules/$1/updates/drm/amd/amdgpu"; }

os_ensure_headers(){
  local k=$1 SUDO=""
  [ -d "/lib/modules/$k/build" ] && return 0
  command -v apt-get >/dev/null || { echo "apt-get missing; cannot install linux-headers-$k" >&2; return 1; }
  [ "$(id -u)" != 0 ] && SUDO=sudo
  $SUDO apt-get install -y -qq "linux-headers-$k" >&2
}

os_refresh_module_deps(){
  local k
  for k in "$@"; do
    command -v depmod >/dev/null && depmod -a "$k" || true
    if command -v update-initramfs >/dev/null; then
      update-initramfs -u -k "$k" >/dev/null 2>&1 || true
    elif command -v dracut >/dev/null; then
      dracut -f --kver "$k" >/dev/null 2>&1 || true
    fi
  done
}

# Extract only drivers/gpu/drm/amd/* from the distro's linux-source deb: the
# amdgpu subtree builds out-of-tree against /lib/modules/<kver>/build.
os_fetch_ksrc(){
  local work=$1 kver=$2 override=${3:-}
  local BASE ABI SRCVER DEB TAR KNAME
  BASE=${kver%%-*}; ABI=$(echo "$kver" | awk -F- '{print $2}')
  SRCVER=$(apt-cache madison "linux-source-$BASE" 2>/dev/null | awk '{print $3}' \
    | grep -E "^${BASE}-${ABI}\." | head -1 || true)
  [ -n "$override" ] && SRCVER=$override
  [ -n "${SRCVER:-}" ] || SRCVER=$(apt-cache policy "linux-source-$BASE" 2>/dev/null | awk '/Candidate:/{print $2}')
  [ -n "${SRCVER:-}" ] && [ "$SRCVER" != "(none)" ] \
    || { echo "linux-source-$BASE (ABI $ABI) not in apt cache — run 'sudo apt update' or pass --srcver" >&2; return 1; }
  DEB=$(ls "$work"/linux-source-"${BASE}"_"$SRCVER"_*.deb 2>/dev/null | head -1 || true)
  if [ -z "${DEB:-}" ]; then
    ( cd "$work" && apt-get download "linux-source-$BASE=$SRCVER" >&2 ) || return 1
    DEB=$(ls "$work"/linux-source-"${BASE}"_"$SRCVER"_*.deb | head -1)
  fi
  rm -rf "$work/pkg" "$work/src"; dpkg-deb -x "$DEB" "$work/pkg" || return 1
  TAR=$(find "$work/pkg/usr/src" -name 'linux-source-*.tar.*' | head -1)
  [ -n "$TAR" ] || { echo "source tarball not found in $DEB" >&2; return 1; }
  mkdir -p "$work/src"; KNAME=ksrc-$BASE
  tar -xf "$TAR" -C "$work/src" --wildcards '*/drivers/gpu/drm/amd/*' || return 1
  rm -rf "$work/src/$KNAME"; mv "$work/src"/linux-source-* "$work/src/$KNAME" || return 1
  # os_fetch_ksrc runs inside $( ), so a global assignment would die in the
  # subshell — hand the resolved version back through a file instead.
  echo "$SRCVER" > "$work/src/SRCVER"
  echo "$work/src/$KNAME"
}

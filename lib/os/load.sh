# lib/os/load.sh — distro abstraction loader (sourced, never executed).
#
# Every lib/os/<id>.sh implements the same interface; adding a distro is adding
# one file and nothing else in lib/ or kb/ changes. See docs/OS-PORTING.md.
#
#   os_name                      human readable distro name
#   os_pkg_format                deb | rpm
#   os_kernel_pkg <kver>         package that owns the kernel image
#   os_ensure_headers <kver>     make /lib/modules/<kver>/build exist (headers)
#   os_fetch_ksrc <work> <kver> <srcver-override>
#                                extract the kernel source subtree for <kver> into
#                                <work>/src/ksrc-<base>, echo its path, and set
#                                OS_SRCVER to the resolved source package version
#   os_moddir <kver>             dir holding the in-tree amdgpu.ko[.zst]
#   os_updates_dir <kver>        dir for a replacement module (shadows in-tree)
#   os_refresh_module_deps <kver>...  depmod + initramfs refresh for each kernel

OS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

os_load(){
  local id like f
  if [ -r /etc/os-release ]; then . /etc/os-release; fi
  id=${ID:-unknown}; like=${ID_LIKE:-}
  f=$OS_DIR/$id.sh
  if [ -f "$f" ]; then . "$f"; return 0; fi
  for like in ${like:-}; do
    f=$OS_DIR/$like.sh
    [ -f "$f" ] && { . "$f"; return 0; }
  done
  die "no OS support for '$id' — implement lib/os/$id.sh (see docs/OS-PORTING.md)"
}

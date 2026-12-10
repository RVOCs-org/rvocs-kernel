#!/bin/sh
# /usr/share/rvocs-kernel/abi-follow.sh
#
# Keep every installed kernel supplied with its matching patched module package.
#
# Invocation paths:
#   (no args)   called from /etc/apt/apt.conf.d/99-rvocs-kernel-follow
#               (DPkg::Post-Invoke). At that moment the *outer* apt still holds
#               /var/lib/dpkg/lock-frontend, so we must NOT install from here —
#               we re-exec detached and return immediately.
#   --sync      the detached worker: waits for the lock, then installs.
#
# Model: package-per-ABI (kmod style). The hook only installs, never removes.
set -u
PKG=rvocs-kfd-p2p-modules
LOG=/var/log/rvocs-kernel-follow.log

# Recursion/loop guard: the nested apt must not spawn another worker.
[ "${RVOCS_FOLLOW_ACTIVE:-0}" = 1 ] && exit 0
command -v apt-get >/dev/null 2>&1 || exit 0

log(){ printf '%s %s\n' "$(date -Is)" "$*" >>"$LOG" 2>/dev/null || true; }

if [ "${1:-}" != "--sync" ]; then
  # Detach so the install happens after the outer apt released its lock.
  if command -v systemd-run >/dev/null 2>&1; then
    systemd-run --quiet --no-block --collect --unit="rvocs-kfd-follow-$$" \
      "$0" --sync >/dev/null 2>&1 && exit 0
  fi
  setsid nohup "$0" --sync >>"$LOG" 2>&1 &
  exit 0
fi

installed(){ dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q 'install ok installed'; }
candidate(){ apt-cache policy "$1" 2>/dev/null | awk '/Candidate:/{print $2}' | grep -qv '^(none)$'; }

missing=""
for k in $(ls -1 /lib/modules 2>/dev/null); do
  installed "linux-image-$k" || continue          # only distro-known kernels
  installed "$PKG-$k" && continue
  missing="$missing $PKG-$k"
done
[ -n "$missing" ] || exit 0

# A brand-new ABI may not be visible in the local package lists yet: refresh once.
first=$(echo "$missing" | awk '{print $1}')
if ! candidate "$first"; then
  apt-get update -qq -o DPkg::Lock::Timeout=600 >/dev/null 2>&1 || true
fi

want=""
for p in $missing; do candidate "$p" && want="$want $p"; done
if [ -z "$want" ]; then
  log "no module package published for:$missing (kernel newer than the repo?)"
  echo "rvocs-kfd-p2p: no patched module published yet for:$missing" >&2
  exit 0
fi

log "installing:$want"
if RVOCS_FOLLOW_ACTIVE=1 DEBIAN_FRONTEND=noninteractive \
   apt-get install -y -qq --no-install-recommends \
     -o DPkg::Lock::Timeout=600 $want >>"$LOG" 2>&1; then
  log "installed:$want"
else
  log "FAILED:$want (see $LOG)"
  echo "rvocs-kfd-p2p: failed to install:$want (see $LOG)" >&2
fi
exit 0

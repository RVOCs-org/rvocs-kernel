#!/bin/bash
# Generate the signed APT repository (suite layout) from the .deb set produced
# by `kb pack`. Served by any static host that keeps directory structure —
# GitHub Pages (gh-pages branch) or an internal nginx mirror.
#
#   bash scripts/mkrepo.sh                 # -> apt/
#   bash scripts/mkrepo.sh --unsigned      # local testing only
#
# Layout:
#   apt/pool/main/<pkg>/<pkg>_<ver>_<arch>.deb
#   apt/dists/stable/main/binary-<arch>/{Packages,Packages.gz}
#   apt/dists/stable/{Release,InRelease,Release.gpg}
#   apt/repo.key                           client keyring material
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/lib/common.sh"

UNSIGNED=0; DIST=""
while [ $# -gt 0 ]; do case "$1" in
  --unsigned) UNSIGNED=1; shift ;;
  -*) die "mkrepo: unknown flag '$1'" ;;
  *)  DIST=$1; shift ;;
esac; done
DIST=${DIST:-$ROOT/dist}
REPO=${REPO:-$ROOT/apt}
SUITE=${SUITE:-stable}
COMP=${COMP:-main}
ARCHES=${ARCHES:-$(cfg arch)}
GPGKEY=${RVOCS_GPG_KEY:-}

command -v apt-ftparchive >/dev/null || die "apt-ftparchive missing (apt-get install -y apt-utils)"
[ -d "$DIST" ] || die "no dist/ dir: run 'kb pack' first"
conf=$ROOT/pack/apt/release.conf
pool="pool/$COMP"

mkdir -p "$REPO"
# keep the pool, rebuild every index: a published ABI must stay fetchable
for deb in "$DIST"/*.deb; do
  [ -e "$deb" ] || die "no .deb files under $DIST"
  pkg=$(dpkg-deb -f "$deb" Package)
  arch=$(dpkg-deb -f "$deb" Architecture)
  case " $ARCHES all " in *" $arch "*) ;; *) log "skip $pkg ($arch)"; continue ;; esac
  mkdir -p "$REPO/$pool/$pkg"
  find "$REPO/$pool/$pkg" -maxdepth 1 -name '*.deb' ! -name "$(basename "$deb")" -delete
  cp -f "$deb" "$REPO/$pool/$pkg/"
done

rm -rf "$REPO/dists"
for arch in $ARCHES; do
  d=$REPO/dists/$SUITE/$COMP/binary-$arch
  mkdir -p "$d"
  ( cd "$REPO" && apt-ftparchive packages "$pool" ) > "$d/.Packages.all"
  # keep native + arch:all stanzas; match without relying on a trailing newline
  awk -v a="$arch" 'BEGIN{RS="";ORS="\n\n"} $0 ~ ("\nArchitecture: (" a "|all)") {print}' \
    "$d/.Packages.all" > "$d/Packages"
  rm -f "$d/.Packages.all"
  gzip -kf9 "$d/Packages"
  log "index: dists/$SUITE/$COMP/binary-$arch/Packages ($(grep -c '^Package:' "$d/Packages" || true) pkgs)"
done

( cd "$REPO" && apt-ftparchive \
    -o "APT::FTPArchive::Release::Architectures=$ARCHES" \
    -c "$conf" release "dists/$SUITE" ) > "$REPO/dists/$SUITE/Release"

if [ "$UNSIGNED" = 1 ]; then
  log "WARN: unsigned repository (--unsigned); apt needs [trusted=yes] to use it"
else
  [ -n "$GPGKEY" ] || GPGKEY=$(gpg --list-secret-keys --with-colons 2>/dev/null | awk -F: '/^sec:/{print $5; exit}')
  [ -n "$GPGKEY" ] || die "no GPG secret key (set RVOCS_GPG_KEY=<fpr>, or use --unsigned)"
  gpg --batch --yes --local-user "$GPGKEY" --clearsign -o "$REPO/dists/$SUITE/InRelease" "$REPO/dists/$SUITE/Release"
  gpg --batch --yes --local-user "$GPGKEY" -abs -o "$REPO/dists/$SUITE/Release.gpg" "$REPO/dists/$SUITE/Release"
  gpg --armor --export "$GPGKEY" > "$REPO/repo.key"
  log "signed: dists/$SUITE/{InRelease,Release.gpg}  key: repo.key"
fi

cat > "$REPO/README.txt" <<EOF
RVOCs kernel repository (suite: $SUITE, component: $COMP, arch: $ARCHES)
Generated: $(date -u +%Y-%m-%dT%H:%M:%SZ)

Client setup (once):

  curl -fsSL <BASE_URL>/repo.key | sudo gpg --dearmor -o /usr/share/keyrings/rvocs-kernel.gpg
  echo "deb [signed-by=/usr/share/keyrings/rvocs-kernel.gpg] <BASE_URL> $SUITE $COMP" \\
    | sudo tee /etc/apt/sources.list.d/rvocs-kernel.list
  sudo apt update
  sudo apt install rvocs-kfd-p2p-follow      # install once; kernel upgrades follow

<BASE_URL> examples:
  https://<org>.github.io/rvocs-kernel       (gh-pages)
  http://10.10.128.101/rvocs-kernel          (internal nginx mirror)
EOF
log "repo: $REPO  (suite $SUITE, arches: $ARCHES)"

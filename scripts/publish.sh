#!/bin/bash
# Publish: gh-pages branch carries the APT repository (suite layout, the only
# apt channel); the GitHub Release is a version snapshot for traceability
# (debs + SHA256SUMS + per-ABI build-info), never an apt source.
#
#   scripts/publish.sh --version 0.1.0-2 --tag v0.1.0-2   # pack + repo + publish
#   scripts/publish.sh --version 0.1.0-2 --build          # rebuild .ko first
#   scripts/publish.sh --publish-only --version 0.1.0-2   # reuse dist/ apt/
#   scripts/publish.sh --dry-run ...
#
# Requirements: origin remote (git). Release upload needs `gh` CLI or GITHUB_TOKEN.
# The GPG signing key stays on the build host (~/.gnupg); it never goes into CI.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
. "$ROOT/lib/common.sh"

DEBVER=""; TAG=""; BUILD=0; PUBLISH_ONLY=0; DRY=0
SERIES=${SERIES:-amdkfd-indirect-link}
BRANCH=${GH_PAGES_BRANCH:-gh-pages}
while [ $# -gt 0 ]; do case "$1" in
  --version) DEBVER=$2; shift 2 ;;
  --tag)     TAG=$2; shift 2 ;;
  --series)  SERIES=$2; shift 2 ;;
  --build)   BUILD=1; shift ;;
  --publish-only) PUBLISH_ONLY=1; shift ;;
  --dry-run) DRY=1; shift ;;
  *) die "publish: unknown arg '$1'" ;;
esac; done
[ -n "$DEBVER" ] || DEBVER=$(git -C "$ROOT" describe --tags --always 2>/dev/null || echo 0.1.0-1)
[ -n "$TAG" ] || TAG="v$DEBVER"
REMOTE_URL=$(git -C "$ROOT" remote get-url origin)
# Reads may go through a mirror (e.g. gh-proxy via url.*.insteadOf); pushes may
# need an authenticated direct URL. GH_PUSH_URL overrides the write endpoint only
# and is never written to disk — export it for the duration of the run.
PUSH_URL=${GH_PUSH_URL:-$REMOTE_URL}
SLUG=$(printf '%s' "$REMOTE_URL" | sed -E 's#\.git$##' | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#')
OWNER=${SLUG%%/*}
NAME=${SLUG##*/}
PAGES_URL="https://$OWNER.github.io/$NAME"
log "publish: version=$DEBVER tag=$TAG repo=$SLUG branch=$BRANCH pages=$PAGES_URL"

# ---- 1. artifacts -----------------------------------------------------------
if [ "$PUBLISH_ONLY" = 0 ]; then
  if [ "$BUILD" = 1 ]; then
    log "step: build all ABIs"
    ( cd "$ROOT" && ./kb module build --series "$SERIES" --abi all )
  fi
  log "step: pack"
  ( cd "$ROOT" && ./kb pack --series "$SERIES" --version "$DEBVER" )
  log "step: repo"
  ( cd "$ROOT" && ./kb repo make )
fi
[ -f "$ROOT/apt/dists/stable/InRelease" ] || die "missing apt/dists/stable/InRelease (run 'kb repo make')"
ls "$ROOT"/dist/*.deb >/dev/null 2>&1 || die "missing dist/*.deb (run 'kb pack')"

# ---- 2. gh-pages: the APT channel ------------------------------------------
# Some hosts cannot reach github.com:443 for git, but api.github.com works
# (filtered networks). PAGES_PUSH=auto picks whichever path is available; the
# api path needs GITHUB_TOKEN and no local clone.
HOW=${PAGES_PUSH:-auto}
if [ "$HOW" = auto ]; then
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    HOW=api                     # token present: API needs no git credentials
  elif curl -m 8 -sS -o /dev/null https://github.com/ 2>/dev/null; then
    HOW=git
  else
    HOW=api
  fi
fi
log "gh-pages: method=$HOW"
PUB=$ROOT/.publish/gh-pages
if [ "$DRY" = 1 ]; then
  log "DRY: would publish apt/ to $SLUG@$BRANCH via $HOW"
elif [ "$HOW" = api ]; then
  [ -n "${GITHUB_TOKEN:-}" ] || die "PAGES_PUSH=api needs GITHUB_TOKEN"
  python3 "$ROOT/scripts/pages_api.py" pages "$ROOT/apt" "$SLUG" "$BRANCH"
else
  mkdir -p "$ROOT/.publish"
  if [ -d "$PUB/.git" ]; then
    git -C "$PUB" fetch -q origin "$BRANCH"
    git -C "$PUB" checkout -q "$BRANCH"
    git -C "$PUB" reset -q --hard "origin/$BRANCH"
  elif git -C "$ROOT" ls-remote --heads origin "$BRANCH" 2>/dev/null | grep -q .; then
    git clone -q --branch "$BRANCH" --single-branch "$REMOTE_URL" "$PUB"
  else
    git init -q "$PUB"
    git -C "$PUB" remote add origin "$REMOTE_URL"
    git -C "$PUB" checkout -q --orphan "$BRANCH"
    git -C "$PUB" rm -rq --cached . 2>/dev/null || true
  fi
  rsync -a --delete --exclude .git "$ROOT/apt/" "$PUB/"
  {
    echo "# rvocs-kernel APT repository"
    echo
    echo "Served by GitHub Pages from this branch. Version \`$DEBVER\`, generated"
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) by \`scripts/publish.sh\`. Do not edit by hand."
    echo
    echo "Client setup: see \`README.txt\` in this branch, or \`docs/RELEASE.md\`."
  } > "$PUB/README.md"
  git -C "$PUB" add -A
  if git -C "$PUB" diff --cached --quiet; then
    log "gh-pages: no changes"
  else
    git -C "$PUB" -c user.name="${GIT_AUTHOR_NAME:-rvocs-bot}" \
                 -c user.email="${GIT_AUTHOR_EMAIL:-kernel@rvocs.org}" \
                 commit -qm "publish $DEBVER"
    git -C "$PUB" push -q "$PUSH_URL" "HEAD:refs/heads/$BRANCH"
    log "gh-pages: pushed $DEBVER"
  fi
fi

# ---- 3. Release: version snapshot for traceability (not an apt source) -----
SNAP=()
for f in "$ROOT"/dist/*.deb "$ROOT/dist/SHA256SUMS"; do [ -e "$f" ] && SNAP+=("$f"); done
for f in "$ROOT"/work/*/out/build-info.txt; do
  [ -e "$f" ] || continue
  cp -f "$f" "$ROOT/dist/build-info-$(basename "$(dirname "$(dirname "$f")")").txt" 2>/dev/null || true
  SNAP+=("$ROOT/dist/build-info-$(basename "$(dirname "$(dirname "$f")")").txt")
done
NOTES="rvocs-kfd-p2p $DEBVER — version snapshot (debs + SHA256SUMS + per-ABI build-info).

APT source (this is the only apt channel):
  $PAGES_URL  suite stable, component main

This release is an archive: use it to re-materialise a past version, not as an apt source."

MANIFEST=$ROOT/dist/MANIFEST-$TAG.txt
{
  echo "# rvocs-kfd-p2p $DEBVER snapshot  $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "# packaging manifests only cover dist/*.deb; this one covers every uploaded asset"
  for f in "${SNAP[@]}"; do
    printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "$(basename "$f")"
  done
} > "$MANIFEST"
SNAP+=("$MANIFEST")

if [ "$DRY" = 1 ]; then
  log "DRY: would create/upload Release $TAG with ${#SNAP[@]} assets:"
  printf '  %s\n' "${SNAP[@]##*/}" >&2
elif command -v gh >/dev/null 2>&1; then
  gh release view "$TAG" >/dev/null 2>&1 || gh release create "$TAG" --title "$TAG" --notes "$NOTES"
  gh release upload "$TAG" "${SNAP[@]}" --clobber
  log "release: $TAG uploaded (gh, ${#SNAP[@]} assets)"
else
  [ -n "${GITHUB_TOKEN:-}" ] || die "need GITHUB_TOKEN (or gh CLI) for the Release upload"
  python3 "$ROOT/scripts/pages_api.py" release "$SLUG" "$TAG" "$NOTES" "${SNAP[@]}"
  log "release: $TAG uploaded (api, ${#SNAP[@]} assets)"
fi

log "done. enable GitHub Pages: Settings → Pages → branch '$BRANCH'"

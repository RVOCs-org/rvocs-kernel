# Shared helpers for the kb dispatcher (sourced, not executed).
ROOT=${KB_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
KVER=${KVER:-$(uname -r)}
KB_WORK=${KB_WORK:-$ROOT/work}
SERIES_ROOT=$ROOT/series
die(){ echo "ERROR: $*" >&2; exit 1; }
log(){ printf '%s\n' "$*" >&2; }
md5of(){ md5sum "$1" | cut -d' ' -f1; }
series_dirs(){ find "$SERIES_ROOT" -name meta.yaml -printf '%h\n' 2>/dev/null | sort; }
strip_val(){ sed 's/[[:space:]]#.*$//' | tr -d "\"'"; }
meta(){ sed -n "s/^$2:[[:space:]]*//p" "$1/meta.yaml" | head -1 | strip_val; }
meta_nested(){ sed -n "s/^  $2:[[:space:]]*//p" "$1/meta.yaml" | head -1 | strip_val; }
patch_count(){ local f=$1/patches/series; [ -f "$f" ] && grep -cvE '^[[:space:]]*(#|$)' "$f" || echo 0; }
resolve_series(){
  local q=$1 d id
  [ -d "$q" ] && { (cd "$q" && pwd); return; }
  for d in $(series_dirs); do
    id=$(meta "$d" id)
    [ "$id" = "$q" ] && { printf '%s\n' "$d"; return; }
    [ "$(basename "$d")" = "$q" ] && { printf '%s\n' "$d"; return; }
  done
  die "unknown series '$q' (kb list)"
}

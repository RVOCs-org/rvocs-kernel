# Shared helpers for the kb dispatcher (sourced, not executed).
ROOT=${KB_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
KVER=${KVER:-$(uname -r)}
KB_WORK=${KB_WORK:-$ROOT/work}
SERIES_ROOT=$ROOT/series
ABIS_FILE=${ABIS_FILE:-$ROOT/config/abis.yaml}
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

# ---- ABI registry (config/abis.yaml) --------------------------------------
# cfg <key>            top-level scalar
# abi_pairs            "abi srcver" lines, srcver empty = resolve at build time
# abis_all             abi numbers, one per line
# abi_kver <abi>       full uname -r string for that ABI
# abi_srcver <kver>    pinned linux-source version for that ABI ("" = auto)
cfg(){ [ -f "$ABIS_FILE" ] && sed -n "s/^$1:[[:space:]]*//p" "$ABIS_FILE" | head -1 | strip_val; }
abi_pairs(){
  [ -f "$ABIS_FILE" ] || return 0
  awk '
    /^[[:space:]]*-[[:space:]]*abi:/ {
      if (a != "") print a, b
      a = $0; sub(/^[[:space:]]*-[[:space:]]*abi:[[:space:]]*/, "", a); sub(/[[:space:]]+$/, "", a)
      b = ""; next
    }
    /^[[:space:]]*srcver:/ {
      b = $0; sub(/^[[:space:]]*srcver:[[:space:]]*/, "", b); gsub(/"/, "", b)
      sub(/[[:space:]]*#.*/, "", b); sub(/[[:space:]]+$/, "", b); next
    }
    END { if (a != "") print a, b }
  ' "$ABIS_FILE"
}
abis_all(){ abi_pairs | awk 'NF{print $1}'; }
abi_kver(){ echo "$(cfg kver_base)-$1-$(cfg flavor)"; }
# abi_kvers all|current|31,34  -> full kver strings, one per line
abi_kvers(){
  local abis=${1:-current} a
  case "$abis" in
    all)    while read -r a; do [ -n "$a" ] && abi_kver "$a"; done < <(abis_all) ;;
    current|"") echo "$KVER" ;;
    *)      for a in ${abis//,/ }; do abi_kver "$a"; done ;;
  esac
}
abi_srcver(){
  local k=$1 a s
  while read -r a s; do
    [ -n "$a" ] && [ "$(abi_kver "$a")" = "$k" ] && { echo "$s"; return 0; }
  done < <(abi_pairs)
  return 0
}

# ---- OS abstraction (lib/os/) --------------------------------------------
. "$ROOT/lib/os/load.sh"

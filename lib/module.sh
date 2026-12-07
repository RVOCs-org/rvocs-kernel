# Module-delivery pipeline: delegates to the per-series toolchain imported under
# series/<line>/<id>/scripts. Step 3 hoists this toolchain into lib/module/ when
# the second series appears; until then delegation keeps behaviour identical to
# the implementation validated earlier as rvocs-kfd-p2p (now archived in favour of this repo).
module_tool(){ local d=$1; echo "$d/scripts/$2.sh"; }
kb_module(){
  local action=$1 d=$2; shift 2
  local tool; tool=$(module_tool "$d" "$action")
  [ -f "$tool" ] || die "series has no $action toolchain: $tool"
  case "$action" in
    build)
      log "module build: series=$(basename "$d") kver=$KVER work=$KB_WORK"
      ( cd "$d" && WORK="$KB_WORK" KVER="$KVER" bash "$tool" "$@" )
      local ko="$KB_WORK/out/amdgpu_p2p.ko.zst"
      [ -f "$ko" ] && log "artifact: $ko ($(md5of "$ko"))" || log "WARN: expected artifact missing: $ko"
      ;;
    install|verify|restore)
      log "module $action: series=$(basename "$d") kver=$KVER"
      if [ "$(id -u)" = 0 ]; then ( cd "$d" && KVER="$KVER" bash "$tool" "$@" )
      else ( cd "$d" && KVER="$KVER" sudo bash "$tool" "$@" ); fi
      ;;
    *) die "unknown module action '$action' (build|install|verify|restore)" ;;
  esac
}

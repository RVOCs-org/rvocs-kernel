# Module-delivery pipeline: delegates to the per-series toolchain imported under
# series/<line>/<id>/scripts. Step 3 hoists this toolchain into lib/module/ when
# the second series appears; until then delegation keeps behaviour identical to
# the implementation validated earlier as rvocs-kfd-p2p (now archived in favour of this repo).
module_tool(){ local d=$1; echo "$d/scripts/$2.sh"; }

# `--abi all|current|31,34,...` resolution lives in lib/common.sh (abi_kvers),
# shared by the build pipeline and the packaging layer.

kb_module(){
  local action=$1 d=$2; shift 2
  local tool; tool=$(module_tool "$d" "$action")
  [ -f "$tool" ] || die "series has no $action toolchain: $tool"
  case "$action" in
    build)
      local abis="" rest=() kvers=() k vargs kver_args fail=0
      while [ $# -gt 0 ]; do case "$1" in
        --abi) abis=$2; shift 2 ;;
        *) rest+=("$1"); shift ;;
      esac; done
      mapfile -t kvers < <(abi_kvers "${abis:-current}")
      [ "${#kvers[@]}" -gt 0 ] || die "build: no ABI selected (config/abis.yaml)"
      os_load
      for k in "${kvers[@]}"; do
        vargs=(); local sv; sv=$(abi_srcver "$k"); [ -n "$sv" ] && vargs+=(--srcver "$sv")
        log "module build: series=$(basename "$d") kver=$k work=$KB_WORK/$k"
        if ! os_ensure_headers "$k"; then log "SKIP $k: no kernel build tree"; fail=1; continue; fi
        if ( cd "$d" && WORK="$KB_WORK/$k" KVER="$k" bash "$tool" \
             ${rest[@]+"${rest[@]}"} --kernel "$k" ${vargs[@]+"${vargs[@]}"} ); then
          local ko="$KB_WORK/$k/out/amdgpu_p2p.ko.zst"
          [ -f "$ko" ] && log "artifact: $ko ($(md5of "$ko") $(stat -c%s "$ko") B)" \
            || { log "WARN: expected artifact missing: $ko"; fail=1; }
        else
          log "FAIL $k (log: $KB_WORK/$k/logs/build.log)"; fail=1
        fi
      done
      return $fail
      ;;
    install|verify|restore)
      log "module $action: series=$(basename "$d") kver=$KVER"
      if [ "$(id -u)" = 0 ]; then ( cd "$d" && KVER="$KVER" bash "$tool" "$@" )
      else ( cd "$d" && KVER="$KVER" sudo bash "$tool" "$@" ); fi
      ;;
    *) die "unknown module action '$action' (build|install|verify|restore)" ;;
  esac
}

#!/bin/bash
args=("$@")
out=()
script=""
for ((i=0;i<${#args[@]};i++)); do
  a="${args[$i]}"
  if [[ "$a" == *.tcl && -f "$a" && -z "$script" ]]; then
    script="$a"
    tmp="/tmp/or_dbg_$$.tcl"
    printf 'set_debug_level CTS "tech char" 1\nsource %s\n' "$a" > "$tmp"
    out+=("$tmp")
  else
    out+=("$a")
  fi
done
/OpenROAD-flow-scripts/tools/install/OpenROAD/bin/openroad "${out[@]}"

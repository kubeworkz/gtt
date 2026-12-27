#!/usr/bin/env bash
# ASAP5 flow wrapper. Runs Yosys synthesis and/or OpenROAD PnR in Docker.
#
# Usage:
#   flow/run.sh demo                      # run the built-in smoke test
#   flow/run.sh synth [extra.v ...]       # synthesize TOP from rtl/ (+ extra files)
#   flow/run.sh pnr   [extra.v ...]       # synthesize + OpenROAD PnR
#   flow/run.sh route [extra.v ...]       # PnR only, reuse flow/out/synth.v
#
# Environment:
#   TOP=tensix_tile       top module (default tensix_tile)
#   CHPARAM="TILE=8"      yosys chparam overrides for TOP (comma separated)
#   CLOCK_PORT=clk        clock port
#   CLOCK_PERIOD=2.0      clock period in ns
#   UTIL=0.40             core utilization
#   MACRO_PLACE_TCL=...   Tcl file for macro placement
#   DO_CTS=0|1            clock tree synthesis switch (default 1)
#   IMAGE=openroad/orfs:latest   Docker image with Yosys + OpenROAD
#   RTL_GLOB              override the default RTL file list (bash glob)
#
# The first run pulls the image if it is missing. Output goes to flow/out/.
set -euo pipefail
# Stop Git Bash/MSYS from rewriting container paths such as /work.
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
ROOT_DOCKER="$ROOT"
case "$ROOT" in
    /[a-zA-Z]/*) ROOT_DOCKER="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")" ;;
esac

IMAGE="${IMAGE:-openroad/orfs:latest}"
YOSYS="${YOSYS:-/OpenROAD-flow-scripts/tools/install/yosys/bin/yosys}"
OPENROAD="${OPENROAD:-/OpenROAD-flow-scripts/tools/install/OpenROAD/bin/openroad}"
PLAT_REL="pdk/asap5_platform"
OUT_REL="${OUT_DIR:-flow/out}"
TOP="${TOP:-tensix_tile}"
CLOCK_PORT="${CLOCK_PORT:-clk}"
CLOCK_PERIOD="${CLOCK_PERIOD:-2.0}"
UTIL="${UTIL:-0.40}"
MODE="${1:-demo}"
shift || true
EXTRA_FILES=("$@")

dock() {
    docker run --rm \
        -v "$ROOT_DOCKER":/work \
        -w /work \
        -e NETLIST="${NETLIST:-$OUT_REL/synth.v}" \
        -e TOP="$TOP" \
        -e PLATFORM_DIR="$PLAT_REL" \
        -e OUT_DIR="$OUT_REL" \
        -e CLOCK_PORT="$CLOCK_PORT" \
        -e CLOCK_PERIOD="$CLOCK_PERIOD" \
        -e UTIL="$UTIL" \
        -e MACRO_PLACE_TCL="${MACRO_PLACE_TCL:-}" \
        -e DO_CTS="${DO_CTS:-1}" \
        "$IMAGE" "$@"
}

collect_rtl() {
    local files=()
    if [[ -n "${RTL_GLOB:-}" ]]; then
        files=($RTL_GLOB)
    else
        while IFS= read -r f; do files+=("$f"); done < <(
            find rtl -type f \( -name '*.v' -o -name '*.sv' -o -name '*.vh' -o -name '*.svh' \) \
                 ! -name '*.vh' ! -name '*.svh' 2>/dev/null | sort
        )
        if [[ -f third_party/picorv32/picorv32.v ]]; then
            files+=("third_party/picorv32/picorv32.v")
        fi
    fi
    if [[ ${#EXTRA_FILES[@]} -gt 0 ]]; then
        files+=("${EXTRA_FILES[@]}")
    fi
    printf '%s\n' "${files[@]}"
}

run_synth() {
    mkdir -p "$ROOT/$OUT_REL"
    local -a files
    mapfile -t files < <(collect_rtl)
    if [[ ${#files[@]} -eq 0 ]]; then
        echo "ERROR: no RTL files found (put Verilog under rtl/ or pass files)" >&2
        exit 1
    fi
    # Add black-box declarations only when the RTL does not already define the macro.
    local bb=()
    for m in sram_1024x32 sram_512x32; do
        if ! grep -l -E "^\s*module\s+$m\b" "${files[@]}" >/dev/null 2>&1; then
            bb+=("flow/blackbox/$m.v")
        fi
    done
    local chp=""
    if [[ -n "${CHPARAM:-}" ]]; then
        local -a kv
        IFS=',' read -r -a kv <<< "$CHPARAM"
        chp="chparam"
        for item in "${kv[@]}"; do
            chp+=" -set ${item/=/ }"
        done
        chp+=" $TOP;"
    fi
    local read_cmd="read_verilog -sv -DSYNTHESIS ${files[*]} ${bb[*]}"
    local script="$OUT_REL/synth.ys"
    cat > "$ROOT/$script" <<EOF
read_liberty -lib $PLAT_REL/lib/asap5_cells_tt.lib
$read_cmd
$chp
hierarchy -check -top $TOP
synth -top $TOP -flatten
dfflibmap -liberty $PLAT_REL/lib/asap5_cells_tt.lib
abc -liberty $PLAT_REL/lib/asap5_cells_tt.lib
hilomap -hicell TIEHI_ASAP5_65t_R Y -locell TIELO_ASAP5_65t_R Y
opt_clean -purge
stat -liberty $PLAT_REL/lib/asap5_cells_tt.lib
check -assert
write_verilog -noattr $OUT_REL/synth.v
EOF
    echo "== synthesis: $TOP =="
    dock "$YOSYS" -q -l "$OUT_REL/synth.log" -s "$script"
    tail -n 40 "$ROOT/$OUT_REL/synth.log"
    echo "== netlist: $OUT_REL/synth.v =="
}

run_pnr() {
    echo "== OpenROAD PnR: $TOP =="
    dock "$OPENROAD" -exit -no_init "flow/openroad.tcl" 2>&1 | tee "$ROOT/$OUT_REL/openroad.log" | tail -n 60
    if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
        echo "OpenROAD failed; see $OUT_REL/openroad.log" >&2
        exit 1
    fi
}

case "$MODE" in
    demo)
        TOP=demo CLOCK_PORT=clk CLOCK_PERIOD=2.0 UTIL=0.35 \
        RTL_GLOB="flow/demo/demo.v" bash "$HERE/run.sh" _demo_files
        ;;
    _demo_files)
        run_synth
        run_pnr
        ;;
    synth)
        run_synth
        ;;
    pnr)
        run_synth
        run_pnr
        ;;
    route)
        run_pnr
        ;;
    *)
        echo "usage: $0 {demo|synth|pnr|route} [extra.v ...]" >&2
        exit 2
        ;;
esac

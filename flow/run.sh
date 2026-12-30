#!/usr/bin/env bash
# Placeholder flow wrapper (ASAP5 default, ASAP7 7 nm, GT2N 2 nm).
# Runs Yosys synthesis and/or OpenROAD PnR in Docker. Prototype data is not
# valid for sign-off or tape-out.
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

# Optional configuration file (e.g. CFG=flow/configs/tile8_mem.env) with
# TOP, CHPARAM, CLOCK_PERIOD, UTIL, OUT_DIR, MACRO_PLACE_TCL, ...
# It is sourced before the defaults so its values take effect everywhere.
if [[ -n "${CFG:-}" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ROOT/$CFG"
    set +a
fi

IMAGE="${IMAGE:-openroad/orfs:latest}"
YOSYS="${YOSYS:-/OpenROAD-flow-scripts/tools/install/yosys/bin/yosys}"
OPENROAD="${OPENROAD:-/OpenROAD-flow-scripts/tools/install/OpenROAD/bin/openroad}"
PLAT_REL="${PLATFORM_DIR:-pdk/asap5_platform}"
PLATFORM_TYPE="${PLATFORM_TYPE:-asap5}"
if [[ "$PLATFORM_TYPE" == "asap7" ]]; then
    echo "== 7 nm PLACEHOLDER flow (ASAP7-derived); NOT valid for ASAP5 sign-off =="
elif [[ "$PLATFORM_TYPE" == "gt2n" ]]; then
    echo "== 2 nm PLACEHOLDER flow (GT2N-derived from ORFS image); NOT valid for sign-off or tape-out =="
fi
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
        -e PLATFORM_TYPE="$PLATFORM_TYPE" \
        -e OUT_DIR="$OUT_REL" \
        -e CLOCK_PORT="$CLOCK_PORT" \
        -e CLOCK_PERIOD="$CLOCK_PERIOD" \
        -e UTIL="$UTIL" \
        -e MACRO_PLACE_TCL="${MACRO_PLACE_TCL:-}" \
        -e EXTRA_LEF="${EXTRA_LEF:-}" \
        -e EXTRA_LIB="${EXTRA_LIB:-}" \
        -e STOP_AFTER="${STOP_AFTER:-}" \
        -e DO_CTS="${DO_CTS:-1}" \
        -e DO_FILL="${DO_FILL:-1}" \
        -e FILL_AFTER_ROUTE="${FILL_AFTER_ROUTE:-0}" \
        -e GPL_DENSITY="${GPL_DENSITY:-0.65}" \
        -e THREADS="${THREADS:-4}" \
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
    if [[ -n "${BLACKBOX_MODULES:-}" ]]; then
        local -a bbmods=()
        read -r -a bbmods <<< "$BLACKBOX_MODULES"
        local keep=()
        local f m skip
        for f in "${files[@]}"; do
            skip=0
            for m in "${bbmods[@]}"; do
                [[ -n "$m" && "$f" == "rtl/$m.v" ]] && skip=1
            done
            [[ $skip -eq 1 ]] || keep+=("$f")
        done
        files=("${keep[@]}")
        for m in "${bbmods[@]}"; do
            [[ -n "$m" ]] && files+=("flow/blackbox/$m.v")
        done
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
    local defs=""
    for d in ${SYNTH_DEFINES:-}; do
        defs+=" -D$d"
    done
    local read_cmd="read_verilog -sv -DSYNTHESIS$defs ${files[*]} ${bb[*]}"
    local abcopt=""
    if [[ -n "${ABC_SCRIPT:-}" ]]; then
        abcopt="-script \"$ABC_SCRIPT\""
    fi
    local script="$OUT_REL/synth.ys"
    if [[ "$PLATFORM_TYPE" == "asap7" ]]; then
        cat > "$ROOT/$script" <<EOF
# 7 nm PLACEHOLDER DATA -- ASAP7-derived prototype; NOT valid for ASAP5 sign-off.
read_liberty -lib $PLAT_REL/lib/NLDM/asap7sc7p5t_AO_RVT_TT_nldm_211120.lib.gz
read_liberty -lib $PLAT_REL/lib/NLDM/asap7sc7p5t_INVBUF_RVT_TT_nldm_220122.lib.gz
read_liberty -lib $PLAT_REL/lib/NLDM/asap7sc7p5t_OA_RVT_TT_nldm_211120.lib.gz
read_liberty -lib $PLAT_REL/lib/NLDM/asap7sc7p5t_SIMPLE_RVT_TT_nldm_211120.lib.gz
read_liberty -lib $PLAT_REL/lib/NLDM/asap7sc7p5t_SEQ_RVT_TT_nldm_220123.lib
$read_cmd
$chp
hierarchy -check -top $TOP
synth -top $TOP -flatten -noabc ${SYNTH_OPTS:-}
dfflibmap -liberty $PLAT_REL/lib/NLDM/asap7sc7p5t_SEQ_RVT_TT_nldm_220123.lib
techmap -map flow/tools/asap7_gate_map.v
opt_clean -purge
hilomap -hicell TIEHIx1_ASAP7_75t_R H -locell TIELOx1_ASAP7_75t_R L
opt_clean -purge
stat
check -assert
write_verilog -noattr $OUT_REL/synth.v
EOF
    elif [[ "$PLATFORM_TYPE" == "gt2n" ]]; then
        cat > "$ROOT/$script" <<EOF
# 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT valid for sign-off or tape-out.
read_liberty -lib $PLAT_REL/lib/gt2_6t_w31_lvt_tt_0p7v25c.lib
$read_cmd
$chp
hierarchy -check -top $TOP
synth -top $TOP -flatten -noabc ${SYNTH_OPTS:-}
dfflibmap -liberty $PLAT_REL/lib/gt2_6t_w31_lvt_tt_0p7v25c.lib
abc -liberty $PLAT_REL/lib/gt2_6t_w31_lvt_tt_0p7v25c.lib $abcopt
hilomap -hicell gt2_6t_tiehigh_w31_lvt Y -locell gt2_6t_tielow_w31_lvt Y
opt_clean -purge
stat -liberty $PLAT_REL/lib/gt2_6t_w31_lvt_tt_0p7v25c.lib
check -assert
write_verilog -noattr $OUT_REL/synth.v
EOF
    else
        cat > "$ROOT/$script" <<EOF
read_liberty -lib $PLAT_REL/lib/asap5_cells_tt.lib
$read_cmd
$chp
hierarchy -check -top $TOP
synth -top $TOP -flatten ${SYNTH_OPTS:-}
dfflibmap -liberty $PLAT_REL/lib/asap5_cells_tt.lib
abc -liberty $PLAT_REL/lib/asap5_cells_tt.lib $abcopt
hilomap -hicell TIEHI_ASAP5_65t_R Y -locell TIELO_ASAP5_65t_R Y
opt_clean -purge
stat -liberty $PLAT_REL/lib/asap5_cells_tt.lib
check -assert
write_verilog -noattr $OUT_REL/synth.v
EOF
    fi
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

run_gds() {
    if [[ "${STOP_AFTER:-}" == "placement" ]]; then
        echo "== GDS merge skipped (STOP_AFTER=placement) =="
        return 0
    fi
    if [[ -n "${EXTRA_LEF:-}" ]]; then
        echo "ERROR: GDS merge does not support EXTRA_LEF block macros" >&2
        exit 1
    fi
    echo "== GDS merge (klayout): $TOP =="
    if [[ ! -s "$ROOT/$OUT_REL/routed.def" ]]; then
        echo "ERROR: $OUT_REL/routed.def not found" >&2
        exit 1
    fi
    dock bash -lc "/opt/orfs-python/bin/python3 flow/tools/def2gds.py \
        --in-def=$OUT_REL/routed.def --out-file=$OUT_REL/final.gds" \
        2>&1 | tee "$ROOT/$OUT_REL/gds.log" | tail -n 25
    if [[ ${PIPESTATUS[0]} -ne 0 || ! -s "$ROOT/$OUT_REL/final.gds" ]]; then
        echo "ERROR: GDS merge failed; see $OUT_REL/gds.log" >&2
        exit 1
    fi
    if [[ "$PLATFORM_TYPE" == "gt2n" ]]; then
        echo "== GT2N macro BPR rail check =="
        dock bash -lc "/opt/orfs-python/bin/python3 flow/tools/check_gt2n_bpr.py $OUT_REL/final.gds" \
            2>&1 | tee -a "$ROOT/$OUT_REL/gds.log" | tail -n 30
        if [[ ${PIPESTATUS[0]} -ne 0 ]]; then
            echo "ERROR: GT2N macro BPR rail check failed; see $OUT_REL/gds.log" >&2
            exit 1
        fi
        echo "== BPR check: $OUT_REL/final.gds =="
    fi
    echo "== GDS: $OUT_REL/final.gds =="
}

case "$MODE" in
    demo)
        TOP=demo CLOCK_PORT=clk CLOCK_PERIOD=2.0 UTIL=0.35 \
        RTL_GLOB="flow/demo/demo.v" bash "$HERE/run.sh" _demo_files
        ;;
    _demo_files)
        run_synth
        run_pnr
        run_gds
        ;;
    synth)
        run_synth
        ;;
    pnr)
        run_synth
        run_pnr
        run_gds
        ;;
    route)
        run_pnr
        run_gds
        ;;
    *)
        echo "usage: $0 {demo|synth|pnr|route} [extra.v ...]" >&2
        exit 2
        ;;
esac

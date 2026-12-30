#!/usr/bin/env bash
# Check that GDS merge fails fast when EXTRA_LEF is set.
# A fake docker confirms that def2gds.py never starts.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="flow/out_gds_guard_test"
rm -rf "$ROOT/$TMP"
mkdir -p "$ROOT/$TMP/bin" "$ROOT/$TMP/out"
trap 'rm -rf "$ROOT/$TMP"' EXIT

cat > "$ROOT/$TMP/bin/docker" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DOCKER_CALL_LOG"
exit 0
EOF
chmod +x "$ROOT/$TMP/bin/docker"

cat > "$ROOT/$TMP/cfg.env" <<EOF
TOP=demo
CLOCK_PORT=clk
CLOCK_PERIOD=2.0
UTIL=0.35
OUT_DIR=$TMP/out
EXTRA_LEF=flow/blackbox/asap5_block_macros.lef
EOF

export DOCKER_CALL_LOG="$ROOT/$TMP/docker_calls.log"
: > "$DOCKER_CALL_LOG"
set +e
CFG="$TMP/cfg.env" PATH="$ROOT/$TMP/bin:$PATH" \
    bash "$ROOT/flow/run.sh" route > "$ROOT/$TMP/run.log" 2>&1
rc=$?
set -e

if [[ $rc -eq 0 ]]; then
    echo "FAIL: route did not fail when EXTRA_LEF was set"
    cat "$ROOT/$TMP/run.log"
    exit 1
fi
if ! grep -q "ERROR: GDS merge does not support EXTRA_LEF block macros" \
        "$ROOT/$TMP/run.log"; then
    echo "FAIL: missing GDS merge guard message"
    cat "$ROOT/$TMP/run.log"
    exit 1
fi
if grep -q "def2gds.py" "$DOCKER_CALL_LOG"; then
    echo "FAIL: def2gds.py started despite EXTRA_LEF"
    cat "$DOCKER_CALL_LOG"
    exit 1
fi
if [[ "$(wc -l < "$DOCKER_CALL_LOG")" -ne 1 ]] || \
        ! grep -q "flow/openroad.tcl" "$DOCKER_CALL_LOG"; then
    echo "FAIL: expected only the OpenROAD PnR container call"
    cat "$DOCKER_CALL_LOG"
    exit 1
fi
echo "PASS: GDS merge failed before def2gds.py when EXTRA_LEF is set"

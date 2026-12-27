#!/usr/bin/env bash
# Run the toy counter design through the custom ASAP5 placeholder ORFS platform.
# Usage: flow/run_flow_test.sh [make targets...]   (default: finish)
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
TARGETS="${*:-finish}"
# Convert C:/Users/... to a docker-friendly path
REPO_D="$(cd "$REPO" && pwd -W 2>/dev/null || echo "$REPO")"

MSYS_NO_PATHCONV=1 docker run --rm -e TARGETS="$TARGETS" -v "${REPO_D}:/work" \
  -w /OpenROAD-flow-scripts/flow openroad/orfs:latest bash -lc '
  set -e
  export PATH=/OpenROAD-flow-scripts/tools/install/OpenROAD/bin:/OpenROAD-flow-scripts/tools/install/yosys/bin:/opt/orfs-python/bin:$PATH
  make \
    DESIGN_CONFIG=/work/flow/test/config.mk \
    PLATFORM=asap5 \
    PLATFORM_DIR=/work/flow/platforms/asap5 \
    DESIGN_HOME=/work/flow \
    WORK_HOME=/work/flow/work \
    $TARGETS
'

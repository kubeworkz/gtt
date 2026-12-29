#!/usr/bin/env bash
# Run the persistent negative test for flow/tools/check_gt2n_bpr.py.
set -euo pipefail
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DOCKER="$ROOT"
case "$ROOT" in
    /[a-zA-Z]/*) ROOT_DOCKER="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")" ;;
esac
GDS_REL="${1:-flow/out_gt2n_proto/final.gds}"
docker run --rm -v "$ROOT_DOCKER:/work" -w /work openroad/orfs:latest \
    /opt/orfs-python/bin/python3 flow/tools/test_check_gt2n_bpr.py "$GDS_REL"

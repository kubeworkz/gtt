#!/usr/bin/env bash
# Run the PR #34 GT2N DRC deck on a GT2N final GDS in one command.
#
# 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT valid for sign-off,
# tape-out, or fabrication. This deck is not an official ICV deck. It checks
# GT2N front-end rules only; it does not cover M2-M13 signal routing.
#
# Usage:
#   flow/run_gt2n_drc.sh [final.gds]
# Default GDS: flow/out_gt2n_tile8/final.gds
# Report: <gds dir>/pr34_drc.lyrdb
set -euo pipefail
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL="*"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_DOCKER="$ROOT"
case "$ROOT" in
    /[a-zA-Z]/*) ROOT_DOCKER="$(cd "$ROOT" && pwd -W 2>/dev/null || echo "$ROOT")" ;;
esac

DECK_URL="https://raw.githubusercontent.com/aloshdenny/GT2N/openchar/experimental/openchar/flow/gt2n_fe.drc"
KLAYOUT_URL="https://klayout.org/downloads/Ubuntu-26/klayout_0.30.13-1_amd64.deb"
IMAGE="${IMAGE:-openroad/orfs:latest}"

GDS_REL="${1:-flow/out_gt2n_tile8/final.gds}"
if [[ ! -s "$ROOT/$GDS_REL" ]]; then
    echo "ERROR: missing GDS: $GDS_REL" >&2
    exit 1
fi
OUT_REL="$(dirname "$GDS_REL")/pr34_drc.lyrdb"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
TMP_DOCKER="$(cd "$TMP" && pwd -W 2>/dev/null || echo "$TMP")"

echo "== 2 nm PLACEHOLDER DATA: PR #34 GT2N DRC (NOT valid for sign-off or tape-out) =="
echo "== download PR #34 deck and KLayout =="
curl -fsSL "$DECK_URL" -o "$TMP_DOCKER/gt2n_fe.drc"
curl -fsSL "$KLAYOUT_URL" -o "$TMP_DOCKER/klayout.deb"

echo "== run deck on $GDS_REL =="
docker run --rm -v "$ROOT_DOCKER":/work -v "$TMP_DOCKER":/pr34 "$IMAGE" bash -lc \
    'dpkg-deb -x /pr34/klayout.deb /tmp/klayout_pkg &&
     export LD_LIBRARY_PATH=/tmp/klayout_pkg/usr/lib/klayout:$LD_LIBRARY_PATH &&
     export QT_QPA_PLATFORM=offscreen &&
     /tmp/klayout_pkg/usr/bin/klayout -b -r /pr34/gt2n_fe.drc \
         -rd input=/work/'"$GDS_REL"' -rd report=/pr34/drc.lyrdb'

if [[ ! -s "$TMP_DOCKER/drc.lyrdb" ]]; then
    echo "ERROR: KLayout wrote no report" >&2
    exit 1
fi
cp "$TMP_DOCKER/drc.lyrdb" "$ROOT/$OUT_REL"

echo "== hits by rule =="
grep -o "<category>'[^']*'" "$ROOT/$OUT_REL" | sort | uniq -c || true
echo "== report: $OUT_REL =="

#!/usr/bin/env bash
# Compile and run the noc_router testbench.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
iverilog -g2012 -o build/tb_noc_router rtl/noc_router.v tb/tb_noc_router.v
vvp build/tb_noc_router

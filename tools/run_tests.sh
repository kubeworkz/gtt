#!/usr/bin/env bash
# Regenerate firmware/vectors and run every simulation testbench.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build

python tools/gen_vectors.py
python tools/gen_fw.py --tile 8 --chip
python tools/gen_fw.py --tile 32 --suffix _t32
python tools/gen_fw.py --tile 64 --suffix _t64
python tools/gen_fw.py --tile 32 --l1-aw 19 --l1-kib 1536 --suffix _l1big --chip-l1big
python tools/gen_rv64_prog.py

RTL="third_party/picorv32/picorv32.v rtl/macros/sram_1024x32.v rtl/macros/sram_512x32.v rtl/macros/sram_64x16_1w1r.v rtl/macros/sram_64x32_1w5r.v rtl/macros/sram_4096x32_nr.v rtl/macros/sram_dst_4096x32.v rtl/noc_router.v rtl/l1_arbiter.v rtl/unpacker.v rtl/packer.v rtl/riscv_core.v rtl/fpu_matmul.v rtl/sfpu.v rtl/tile_ctrl.v rtl/tensix_tile.v"

echo "== tb_gt2n_tile_smoke =="
iverilog -g2012 -I rtl -o build/tb_gt2n_tile_smoke \
  flow/phys_top/gt2n_tile_smoke.v rtl/macros/sram_1024x32.v \
  rtl/macros/sram_512x32.v rtl/macros/sram_64x16_1w1r.v \
  rtl/macros/sram_64x32_1w5r.v tb/tb_gt2n_tile_smoke.v
vvp build/tb_gt2n_tile_smoke | grep -E "PASS|FAIL"

echo "== tb_fpu =="
iverilog -g2012 -I rtl -o build/tb_fpu rtl/fpu_matmul.v tb/tb_fpu.v
vvp build/tb_fpu | grep -E "PASS|FAIL|MISMATCH"

echo "== tb_fpu_fp32 =="
iverilog -g2012 -I rtl -o build/tb_fpu_fp32 rtl/unpacker.v rtl/fpu_matmul.v tb/tb_fpu_fp32.v
vvp build/tb_fpu_fp32 | grep -E "PASS|FAIL|MISMATCH"

echo "== tb_rv64_host (RV64 core through the host cache hierarchy) =="
iverilog -g2012 -I rtl -o build/tb_rv64_host \
  rtl/cache_level.v rtl/big_riscv_host.v rtl/rv64_core.v rtl/rv64_host.v \
  tb/tb_rv64_host.v
vvp build/tb_rv64_host | grep -E "PASS|FAIL"

echo "== tb_chip_rv64 (chip grid hosts running rv64_core through their caches) =="
iverilog -g2012 -I rtl -o build/tb_chip_rv64 $RTL \
  rtl/cache_level.v rtl/big_riscv_host.v rtl/rv64_core.v rtl/rv64_host.v \
  rtl/dram_core.v rtl/eth_core.v rtl/chip_node.v rtl/chip_top.v \
  tb/tb_chip_rv64.v
vvp build/tb_chip_rv64 | grep -E "PASS|FAIL"

echo "== tb_chip_grx930 (chip grid hosts running grx930 boot firmware) =="
iverilog -g2012 -I rtl -o build/tb_chip_grx930 $RTL \
  rtl/cache_level.v rtl/big_riscv_host.v rtl/rv64_core.v \
  rtl/dram_core.v rtl/eth_core.v rtl/chip_node.v rtl/chip_top.v \
  tb/tb_chip_grx930.v
vvp build/tb_chip_grx930 | grep -E "PASS|FAIL"

echo "== tb_chip_grx930_phase1 (chip grid hosts running grx930 phase1 firmware) =="
iverilog -g2012 -I rtl -o build/tb_chip_grx930_phase1 $RTL \
  rtl/cache_level.v rtl/big_riscv_host.v rtl/rv64_core.v \
  rtl/dram_core.v rtl/eth_core.v rtl/chip_node.v rtl/chip_top.v \
  tb/tb_chip_grx930_phase1.v
vvp build/tb_chip_grx930_phase1 | grep -E "PASS|FAIL"

echo "== tb_chip_grx930_phase2 (chip grid hosts running grx930 phase2 firmware) =="
iverilog -g2012 -I rtl -o build/tb_chip_grx930_phase2 $RTL \
  rtl/cache_level.v rtl/big_riscv_host.v rtl/rv64_core.v \
  rtl/dram_core.v rtl/eth_core.v rtl/chip_node.v rtl/chip_top.v \
  tb/tb_chip_grx930_phase2.v
vvp build/tb_chip_grx930_phase2 | grep -E "PASS|FAIL"

echo "== tb_sfpu =="
iverilog -g2012 -I rtl -o build/tb_sfpu rtl/sfpu.v tb/tb_sfpu.v
vvp build/tb_sfpu | grep -E "PASS|FAIL|DONE"

echo "== tb_noc_router =="
bash tools/run_router_test.sh | tail -n 1

echo "== tb_tile (TILE=8) =="
iverilog -g2012 -I rtl -o build/tb_tile $RTL tb/tb_tile.v
vvp build/tb_tile | grep -E "PASS|FAIL|L1|TX|RX"

echo "== tb_tile_mem (TILE=8, MEM_MACRO=1, lanes=1) =="
iverilog -g2012 -I rtl -o build/tb_tile_mem $RTL tb/tb_tile_mem.v
vvp build/tb_tile_mem | grep -E "PASS|FAIL|L1|TX|RX"

echo "== tb_tile32 (TILE=32) =="
iverilog -g2012 -I rtl -o build/tb_tile32 $RTL tb/tb_tile32.v
vvp build/tb_tile32 | grep -E "PASS|FAIL|L1|TX|RX"

echo "== tb_tile64 (TILE=64, 16 FPU lanes, 64 SFPU lanes, MEM_MACRO=1) =="
iverilog -g2012 -I rtl -o build/tb_tile64 $RTL tb/tb_tile64.v
vvp build/tb_tile64 | grep -E "PASS|FAIL|L1|TX|RX"

echo "== tb_tile_l1big (TILE=32, 1536 KiB L1, optional single-tile test) =="
iverilog -g2012 -I rtl -DL1_SINGLE_MACRO -o build/tb_tile_l1big $RTL \
  rtl/macros/sram_393216x32.v rtl/l1_arbiter_big.v tb/tb_tile_l1big.v
vvp build/tb_tile_l1big | grep -E "PASS|FAIL|L1"

echo "== tb_chip (2x2 tile chip grid) =="
iverilog -g2012 -I rtl -o build/tb_chip $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip.v
vvp build/tb_chip | grep -E "PASS|FAIL"

echo "== tb_chip_l1big (2x2 tile / 4x4 cell chip grid, 1536 KiB L1 per tile, optional) =="
iverilog -g2012 -I rtl -DL1_SINGLE_MACRO -o build/tb_chip_l1big $RTL \
  rtl/macros/sram_393216x32.v rtl/l1_arbiter_big.v \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip_l1big.v
vvp build/tb_chip_l1big | grep -E "PASS|FAIL"

echo "== tb_chip8x8 (6x6 tile / 8x8 cell chip grid) =="
iverilog -g2012 -I rtl -o build/tb_chip8x8 $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip8x8.v
vvp build/tb_chip8x8 | grep -E "PASS|FAIL"

echo "== tb_chip8x8_boot (full-chip boot and reset) =="
iverilog -g2012 -I rtl -o build/tb_chip8x8_boot $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip8x8_boot.v
vvp build/tb_chip8x8_boot | grep -E "PASS|FAIL"

echo "== tb_chip8x8_traffic (6x6 tile all-to-all NoC traffic) =="
iverilog -g2012 -I rtl -o build/tb_chip8x8_traffic $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip8x8_traffic.v
vvp build/tb_chip8x8_traffic | grep -E "PASS|FAIL"

echo "== tb_chip10x10 (8x8 tile / 10x10 cell chip grid) =="
iverilog -g2012 -I rtl -o build/tb_chip10x10 $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip10x10.v
vvp build/tb_chip10x10 | grep -E "PASS|FAIL"

echo "== tb_chip14x14 (12x12 tile / 14x14 cell chip grid) =="
iverilog -g2012 -I rtl -o build/tb_chip14x14 $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip14x14.v
vvp build/tb_chip14x14 | grep -E "PASS|FAIL"

echo "== tb_chip16x16 (14x14 tile / 16x16 cell chip grid) =="
iverilog -g2012 -I rtl -o build/tb_chip16x16 $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip16x16.v
vvp build/tb_chip16x16 | grep -E "PASS|FAIL"

echo "== tb_chip_blackhole (14x10 tile / 17x12 cell full Blackhole die grid) =="
iverilog -g2012 -I rtl -o build/tb_chip_blackhole $RTL \
  rtl/rv64_core.v rtl/cache_level.v rtl/big_riscv_host.v rtl/dram_core.v rtl/eth_core.v \
  rtl/chip_node.v rtl/chip_top.v tb/tb_chip_blackhole.v
vvp build/tb_chip_blackhole | grep -E "PASS|FAIL"

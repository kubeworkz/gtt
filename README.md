# Clean-room Tensix-style tile for ASAP5

This repository is a clean-room, scaled replica of a Tenstorrent Tensix-style
compute tile, written to be simulated and taken through an open-source
RTL-to-GDS flow with the ASAP5 predictive 5 nm PDK.

It is **not** Tenstorrent RTL and it is **not** affiliated with Tenstorrent.
The ASAP5 PDK is a research/benchmarking PDK and cannot be fabricated.

## What is in the tile (`rtl/tensix_tile.v`)

```
                 +------------------------------------------------------+
 NoC0 N/E/S/W <->| 2 x noc_router (5-port, XY torus, flit FIFOs)         |<-> NoC1 N/E/S/W
                 |   local 0 -> BRISC       local 1 -> NCRISC            |
                 |        v                                             |
                 |  tile_ctrl  (MMIO regs, engine start/done, FIFOs)    |
                 +------------------------------------------------------+
   5 x PicoRV32 cores (RV32I + MUL/DIV, 2 KiB IMEM, 8 KiB D-scratch each):
     BRISC  : NoC0 TX and RX (4-flit packet)          NCRISC : NoC1 RX and TX
     TRISC0 : unpacks A -> SrcA, B -> SrcB           TRISC1 : FPU then SFPU
     TRISC2 : starts 4 packers (Dst -> L1)
                 +------------------------------------------------------+
                 | 2 x unpacker  : L1 -> SrcA / SrcB (BF16, FP16, INT8, fp32) |
                 | FPU           : Dst = SrcA x SrcB (bf16 or fp32 -> fp32) |
                 | SFPU          : unary op on Dst (fp32) + 128-bit vector path |
                 | 4 x packer    : Dst -> L1 (bf16 pairs)               |
                 | L1            : 4 banks x sram_1024x32 = 16 KiB      |
                 | D-scratch     : 2 x sram_1024x32 = 8 KiB             |
                 |                 per core (5 cores)                   |
                 | SrcA / SrcB   : TILE*TILE 32-bit words each (flops)  |
                 | Dst           : TILE*TILE fp32       (flops)         |
                 +------------------------------------------------------+
```

Parameters on `tensix_tile`: `TILE` (rows = cols, default 32 = Blackhole
tile size), `FPU_LANES` (dot-product lanes per cycle, default 4),
`SFPU_LANES` (SIMD lanes per beat, default 32), `TILE_X`, `TILE_Y`
(router coordinates), `L1_AW` (12), `BANK_AW` (10), `XW`/`YW` (NoC
coordinate width, default 4).

The matrix engine has native fp32 input support: `FPU_CFG` bit0 selects
bf16 or fp32 SrcA/SrcB words, and unpacker format 3 loads one fp32 element
per L1 word. The SFPU has the wide element-wise path on Dst and a separate
128-bit vector path (4 x fp32 lanes) with its own `VEC128_*` registers.

With `MEM_MACRO=1`, SrcA, SrcB and Dst each use one `sram_64x32_1w5r`
macro (32-bit words) for TILE <= 8. For TILE > 8 (the scaled-up TILE=64
configuration) SrcA and SrcB each use one `sram_4096x32_nr` macro with
`FPU_LANES` read ports, and Dst uses one `sram_dst_4096x32` macro with a
wide SFPU read/write port and 4 packer read ports.

The real Blackhole tile has 1536 KiB of L1. Here L1 is scaled down to 16 KiB
(4 banks of `sram_1024x32`) for TILE=8/32, or 64 KiB (16 banks of
`sram_1024x32`, `L1_AW=14`) for the scaled TILE=64 tile. The optional
single-tile test `tb_tile_l1big.v` models the full 1536 KiB Blackhole L1
size with one `sram_393216x32` macro (393216 words) and `L1_AW=19`. The
optional chip test `tb_chip_l1big.v` uses the same 1536 KiB L1 on every
tile of a 2x2 tile grid (compile with `-DL1_SINGLE_MACRO`). The default
chip tests keep the 16 KiB L1. Each core
has its own 2 KiB instruction SRAM macro (`sram_512x32`) and an 8 KiB
D-scratch memory starting just above L1: byte addresses
`0x0000_4000..0x0000_5FFF` for `L1_AW=12` (two banks of `sram_1024x32`),
`0x0001_0000..0x0001_1FFF` for `L1_AW=14`, and
`0x0020_0000..0x0020_1FFF` for `L1_AW=19`. The PicoRV32 cores have the
M extension enabled (multiply and divide). These macro types are black
boxes for synthesis and have behavioural models for simulation. BRISC is
wired to the NoC0 local port and NCRISC is wired to the NoC1 local port
through separate MMIO FIFO register banks.

The scaled-up TILE=64 configuration (`tb_tile64.v`) uses `TILE=64`,
`FPU_LANES=16`, `SFPU_LANES=64`, `MEM_MACRO=1`, `L1_AW=14`, `BANK_AW=10`:
4096-element matrices, 64 KiB L1, SRAM-backed SrcA/SrcB/Dst, and L1
landing zones at words 8192..8205 (A at 0..2047, B at 2048..4095, C at
4096..6143).

## Chip-level grid (`rtl/chip_top.v`)

`chip_top` is a small scaled model of the Blackhole chip grid. The start
grid is 4x4 torus cells (`GRID_X=2`, `GRID_Y=2` Tensix tiles). The NoC
coordinates are 4 bits per axis (`XW=4`, `YW=4`), so a grid can grow up to
16x16 torus cells (14x14 Tensix tiles):

```
        x=0       x=1       x=2       x=3
 y=0    empty     ETH       ETH       empty
 y=1    DRAM      Tensix    Tensix    host 0
 y=2    DRAM      Tensix    Tensix    host 1
 y=3    empty     empty     empty     empty
```

- Tensix tiles sit in the middle and connect through both NoC0 and NoC1.
- DRAM cores model a NoC0 endpoint with a small local memory.
- Ethernet cores model a NoC0 endpoint with a receive counter.
- Big RISC-V host models sit on free perimeter cells. `NHOSTS` selects how
  many are active (default 2; 16 on the 8x8 cell grid). Host 0 is at
  `(GRID_X+1,1)` and host 1 is at `(GRID_X+1,2)`. With `NHOSTS=16` the hosts
  form four clusters of four around the east and bottom edges. Each host
  has a 64-bit memory request port and a cache hierarchy with the slide
  sizes: L1 I-cache 32 KiB 2-way, L1 D-cache 32 KiB 4-way, L2 128 KiB
  8-way, L3 2 MiB 16-way, 64-byte lines. Each host models cache tags,
  valid bits and cache hits and misses, plus stored line data in the
  cache model. Each level keeps its own line data; a lower-level hit
  fills the upper level from its stored line, and a backing memory read
  fills L3, L2 and L1. Invalidations are modelled too. The hosts also have a NoC0 endpoint that can transmit and
  receive packets. `rv64_host.v` connects a clean-room RV64 core
  (`rv64_core.v`, RV64I plus MUL/DIV) to the host cache hierarchy:
  instruction fetches go through L1I/L2/L3 and data loads/stores through
  L1D/L2/L3. `tb_rv64_host.v` runs a small RV64 program through it. Every
  chip grid host also has `rv64_core` attached. The `host_core_run` bit
  selects the request source for each host: 1 makes the core run from reset
  through the host cache hierarchy (the external `host_req`/`host_rsp` port
  stays idle); 0 holds the core in reset and lets the external port drive
  the caches. The existing chip tests set `host_core_run` to 0;
  `tb_chip_rv64.v` sets it to 1 on both hosts of the 2x2 tile chip grid.
- Empty cells are pass-through router nodes. Peripheral cells attach to
  the NoC0 local port; NoC1 passes through them.
- Peripheral NoC0 endpoints can send responses. A request payload is
  `{reply_dst[7:0], body[23:0]}`, where `reply_dst = {dst_y[3:0],
  dst_x[3:0]}`. The endpoint sends one response flit
  `{tag[3:0], body[23:0]}` to `reply_dst` with tag `4'hD` (DRAM), `4'hE`
  (Ethernet) or `4'hF` (host). The hosts also accept transmit packets on
  their `host_noc_tx_*` ports (8-bit destination).
- `tb_chip.v` runs chip firmware that sends a 4-word NoC0 packet and a
  4-word NoC1 packet between two Tensix tiles, echoes both back, sends
  request flits to a DRAM core, an Ethernet core and both hosts, and checks
  the 4 responses. It also sends 2-flit packets from host 0 to tile (1,2)
  and from host 1 to tile (2,2), and checks both host cache hierarchies.
- `tb_chip8x8.v` runs the same current tile model on a larger 8x8 torus
  cell grid (`GRID_X=6`, `GRID_Y=6`, 36 Tensix tiles) and checks the long
  paths: source tile (6,6) to sink tile (1,1) with echo on NoC0 and NoC1,
  request/response to DRAM (0,6), ETH (6,0) and hosts (7,1)/(7,2), and
  host-to-tile packets to (1,6) and (6,1).
- `tb_chip_l1big.v` runs the same checks on the 2x2 tile chip grid with a
  1536 KiB L1 per tile (`L1_AW=19`, `-DL1_SINGLE_MACRO`): every tile and
  core is checked for the large L1 and the 8 KiB D-scratch at
  `0x0020_0000`.
- `tb_chip10x10.v` runs the same checks on a 10x10 torus cell grid
  (`GRID_X=8`, `GRID_Y=8`, 64 Tensix tiles), with grid sizing checks.
- `tb_chip14x14.v` runs the same checks on a 14x14 torus cell grid
  (`GRID_X=12`, `GRID_Y=12`, 144 Tensix tiles), with grid sizing checks.
- `tb_chip16x16.v` runs the same checks on the largest 4-bit grid: 16x16
  torus cells (`GRID_X=14`, `GRID_Y=14`, 196 Tensix tiles).
- `tb_chip_blackhole.v` runs the same checks on the full Blackhole die
  tile count: 14x10 Tensix tiles (140 tiles) on a 17x12 cell torus
  (`GRID_X=14`, `GRID_Y=10`, `GRID_EXTRA_X=1`) with 5-bit X and 4-bit Y
  NoC coordinates. It also sets `NHOSTS=16` in the same four clusters of
  four, checks cache reads and writes on all 16 hosts, and checks host
  request/response flits between hosts 0..7 and hosts 8..15. The final
  PASS line prints only after all checks pass: `PASS: tb_chip_blackhole
  all checks passed (113 cycles after reset, 16 hosts)`. The tile count
  matches the full Blackhole die; it is still a clean-room model, not
  Blackhole RTL.

## Repository layout

| Path | Contents |
| --- | --- |
| `rtl/tensix_tile.v` | tile top level |
| `rtl/chip_top.v` | chip-level grid top (Tensix, DRAM, ETH, up to 16 hosts) |
| `rtl/chip_node.v` | NoC node wrapper for DRAM/ETH/host/idle cells |
| `rtl/dram_core.v`, `rtl/eth_core.v` | DRAM and Ethernet endpoint models |
| `rtl/big_riscv_host.v`, `rtl/cache_level.v` | big RISC-V host and cache hierarchy models |
| `rtl/rv64_core.v`, `rtl/rv64_host.v` | clean-room RV64I+M core and host wrapper that runs instructions through the cache hierarchy |
| `rtl/riscv_core.v` | PicoRV32 wrapper (MUL/DIV, 2 KiB IMEM, 8 KiB D-scratch, L1 data port, MMIO port) |
| `rtl/l1_arbiter.v` | 11-master, 4-bank round-robin L1 arbiter |
| `rtl/unpacker.v`, `rtl/packer.v` | L1 <-> Src/Dst DMA engines |
| `rtl/fpu_matmul.v` | bf16 or fp32 dot-product engine into fp32 Dst |
| `rtl/sfpu.v` | wide element-wise vector unit on Dst plus 128-bit vector path |
| `rtl/tile_ctrl.v` | control register map, done flags, NoC0 and NoC1 FIFOs |
| `rtl/noc_router.v` | 5-port torus XY packet router |
| `rtl/include/bf16_fp32.vh` | bf16/fp32/fixed-point functions |
| `rtl/macros/` | behavioural SRAM macro models (including 4096-word Src and Dst macros for TILE=64, and the 393216-word `sram_393216x32` L1 macro for `tb_tile_l1big`) |
| `rtl/l1_arbiter_big.v` | single-port round-robin arbiter for the optional 1536 KiB L1 macro (`tb_tile_l1big` only) |
| `third_party/picorv32/` | PicoRV32 core (upstream, ISC licence) |
| `tools/rv32as.py`, `tools/gen_fw.py` | small RV32I assembler + firmware |
| `tools/gen_vectors.py` | reference vectors (numpy) for the testbenches |
| `firmware/` | generated firmware hex files (TILE=8 and TILE=32) |
| `tb/` | self-checking testbenches |
| `pdk/asap5/` | upstream ASAP5 PDK r0.4 (OA database, models, docs) |
| `pdk/asap5_platform/` | placeholder LEF/LIB abstracts (see its README) |
| `flow/` | Yosys/OpenROAD wrapper scripts, demo design, outputs |
| `docs/` | architecture notes, register map, flow status |

## Simulation

Requires Icarus Verilog 11 and Python 3 with numpy.

```bash
bash tools/run_tests.sh
```

The test script also generates the chip firmware (`firmware/chip_src.hex`,
`firmware/chip_sink.hex`, `firmware/chip_idle.hex` and the `chip8_*`
files for the 8x8 cell grid test), the TILE=64 tile firmware
(`firmware/*_t64.hex`), and the 1536 KiB L1 tile firmware
(`firmware/*_l1big.hex`).

or run one test manually, for example the full-size tile test:

```bash
iverilog -g2012 -I rtl -o build/tb_tile32 \
  third_party/picorv32/picorv32.v rtl/macros/*.v rtl/*.v tb/tb_tile32.v
vvp build/tb_tile32
```

Testbenches:

| Testbench | What it checks |
| --- | --- |
| `tb_noc_router.v` | 2x2 torus, single/multi-flit packets, XY order, torus wrap, two sources, random backpressure |
| `tb_fpu.v` | TILE=4, 2 lanes matmul against numpy fp32 (bf16 and native fp32 paths) |
| `tb_fpu_fp32.v` | unpacker format 3 (native fp32) into the fp32 matrix engine |
| `tb_sfpu.v` | TILE=8, 8 lanes: RELU, EXP, SQRT, SIN, GELU, NEG, ABS against numpy with tolerances, plus 128-bit vector path NEG |
| `tb_tile.v` | TILE=8 full tile: 5 firmware cores, L1 preload, unpack, matmul, GELU, pack, NoC0 and NoC1 loop-back, MUL/DIV, D-scratch and 128-bit vector path check |
| `tb_tile32.v` | TILE=32 full-size tile with 32 SFPU lanes: same flow (1024 outputs checked) |
| `tb_tile64.v` | scaled-up TILE=64 tile: 16 FPU lanes, 64 SFPU lanes, SRAM-backed SrcA/SrcB/Dst (`MEM_MACRO=1`), 64 KiB 16-bank L1, same flow (4096 outputs checked) |
| `tb_tile_l1big.v` | optional single-tile test with a 1536 KiB L1 (Blackhole size): TILE=32, `L1_AW=19`, one `sram_393216x32` macro and `l1_arbiter_big` (compile with `-DL1_SINGLE_MACRO`); same flow as `tb_tile32`, D-scratch at `0x0020_0000`, writes and reads back the last L1 word (`0x17FFFC`), and checks that `0x180000` reads 0 |
| `tb_chip.v` | 2x2 tile chip grid: tile-to-tile NoC0 and NoC1 paths with echo, DRAM/ETH/host request-response traffic, host-to-tile packets, host cache hierarchy |
| `tb_rv64_host.v` | RV64 core (`rv64_core.v`) on the host cache hierarchy: runs `firmware/rv64_host_prog.hex` (ALU, loads/stores, byte access, branch loop, JAL/JALR), checks register and backing memory results, and checks instruction fetches and data accesses use L1I/L1D/L2/L3 (including an L1I eviction that refills from an L2 hit) |
| `tb_chip_rv64.v` | 2x2 tile chip grid with `host_core_run=2'b11`, so the RV64 core on both hosts runs `firmware/rv64_host_prog.hex` through the caches; checks register results, backing memory data and L1I/L1D/L2/L3 hits and misses |
| `tb_chip_grx930.v` | 2x2 tile chip grid with `host_core_run=2'b11`, so both hosts run the unchanged grx930 C930 boot image `firmware/grx930_boot.hex` through the caches; the test supplies the boot handoff vector at `0x4000_0FF4` (word 510) and an EBREAK stop stub, then checks the boot registers and L1I/L1D/L2/L3 access counts |
| `tb_chip_grx930_phase1.v` | 2x2 tile chip grid with `host_core_run=2'b11`, so both hosts run the unchanged grx930 C930 phase-1 firmware `firmware/grx930_phase1_fw.hex` through the caches; `HOST_SOC_MAP=1` maps the SoC page at `0x4000_0000` to `0x0001_0000` in host memory (`HOST_MEM_AW=14`), and the test checks the phase-1 registers, mapped command word, status word and L1I/L1D/L2/L3 access counts |
| `tb_chip_grx930_phase2.v` | 2x2 tile chip grid with the same `HOST_SOC_MAP=1` map, so both hosts run the unchanged grx930 C930 phase-2 firmware `firmware/grx930_phase2_fw.hex` through the caches; checks the phase-2 registers, result mask/count words, status word and L1I/L1D/L2/L3 access counts |
| `tb_chip_l1big.v` | optional 2x2 tile chip test with a 1536 KiB L1 per tile (`L1_AW=19`, `-DL1_SINGLE_MACRO`): same checks as `tb_chip`, plus checks that all 4 tiles have 393216-word L1 macros, every core has two 1024-word D-scratch banks (8 KiB), the last L1 word (`0x17FFFC`) reads back, and the first word above 1536 KiB reads 0 |
| `tb_chip8x8.v` | 8x8 torus cell grid (6x6 tiles) with 4-bit NoC coordinates: long tile-to-tile paths with echo, endpoint request/response, host-to-tile packets |
| `tb_chip8x8_traffic.v` | 8x8 torus cell grid (6x6 tiles, 16 hosts): all-to-all NoC0 traffic: every tile sends 2-flit packets to all 35 other tiles (1260 packets, 2520 flits); checks every tile for lost, reordered or duplicate flits; then hosts 0..7 send request flits to hosts 8..15 and check 8 replies |
| `tb_chip8x8_boot.v` | 8x8 torus cell grid (6x6 tiles, 16 hosts in four clusters of four) boot and reset: all 36 tiles boot and write a signature, all 16 hosts use their caches, then a second reset checks tile state and all host cache/NoC state clear, all tiles reboot, and all host backing memory is kept |
| `tb_chip10x10.v` | 10x10 torus cell grid (8x8 tiles) with grid sizing checks and the same packet, endpoint and host checks |
| `tb_chip14x14.v` | 14x14 torus cell grid (12x12 tiles) with grid sizing checks and the same packet, endpoint and host checks |
| `tb_chip16x16.v` | 16x16 torus cell grid (14x14 tiles, largest 4-bit grid) with grid sizing checks and the same packet, endpoint and host checks |
| `tb_chip_blackhole.v` | 17x12 torus cell grid (14x10 tiles, 140 tiles, full Blackhole die tile count) with 5-bit X and 4-bit Y coordinates and 16 hosts in four clusters of four: grid sizing/tile-count checks, the same packet and endpoint checks, cache reads and writes on all 16 hosts, host request/response flits between hosts 0..7 and hosts 8..15, and the 16-host final PASS line |

## FPGA/ASIC synthesis and ASAP5 flow

`pdk/asap5` (upstream r0.4) has **no LEF/LIB/GDS**. `pdk/asap5_platform/`
contains synthetic placeholder abstracts (tech LEF, 15 cells, two SRAM macros)
so Yosys and OpenROAD can run. See `pdk/asap5_platform/README.md` and
`docs/asap5_flow.md`.

```bash
flow/run.sh demo      # Yosys + OpenROAD smoke test with both SRAM macros
flow/run.sh synth     # synthesise tensix_tile (see docs/asap5_flow.md)
flow/run.sh pnr       # synthesise + OpenROAD PnR
```

## Known limitations

- Detailed routing (TritonRoute) does not complete with the placeholder
  LEF/via geometry, so no GDS is produced yet. Placement, CTS, timing/area
  reports and global routing run.
- Full-tile synthesis with the placeholder library is not yet practical:
  the SFPU fixed-point datapath is large. See `docs/asap5_flow.md` for
  block-level results and the current status.
- Router is flit-routed with per-flit XY destination (head/tail bits are
  carried and FIFOs keep packet order); there is no head-flit path
  reservation across routers. Torus wrap rule works for the 2x2 mesh.
- Core data accesses to L1, D-scratch and MMIO are word-only. Denormal floating-point
  inputs/results are flushed to zero. fp32 matrix inputs are rounded to nearest even
  per product; the 128-bit vector path supports the same unary opcodes as the SFPU. SFPU non-linear ops are approximations
  (see tolerances in `rtl/include/bf16_fp32.vh`).
- `TILE` must be a multiple of 4 and of `SFPU_LANES`; `FPU_LANES` must
  divide `TILE`.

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
                 |        | local port of NoC0                          |
                 |        v                                             |
                 |  tile_ctrl  (MMIO regs, engine start/done, FIFOs)    |
                 +------------------------------------------------------+
   5 x PicoRV32 control cores (2 KiB IMEM macro each), roles per firmware:
     BRISC  : L1 -> NoC0 TX (4-flit packet)          NCRISC : NoC0 RX -> L1
     TRISC0 : unpacks A -> SrcA, B -> SrcB           TRISC1 : FPU then SFPU
     TRISC2 : starts 4 packers (Dst -> L1)
                 +------------------------------------------------------+
                 | 2 x unpacker  : L1 -> SrcA / SrcB (BF16, FP16, INT8) |
                 | FPU           : Dst = SrcA x SrcB (bf16 -> fp32)     |
                 | SFPU          : element-wise unary op on Dst (fp32)  |
                 | 4 x packer    : Dst -> L1 (bf16 pairs)               |
                 | L1            : 4 banks x sram_1024x32 = 16 KiB      |
                 | SrcA / SrcB   : TILE*TILE bf16 each (flops)          |
                 | Dst           : TILE*TILE fp32       (flops)         |
                 +------------------------------------------------------+
```

Parameters on `tensix_tile`: `TILE` (rows = cols, default 32 = Blackhole
tile size), `FPU_LANES` (dot-product lanes per cycle, default 4),
`SFPU_LANES` (SIMD lanes per beat, default 32), `TILE_X`, `TILE_Y`
(router coordinates), `L1_AW` (12), `BANK_AW` (10).

The real Blackhole tile has 1536 KiB of L1. Here L1 is scaled down to 16 KiB
and split into four single-port SRAM macro banks (`sram_1024x32`). Each core
has its own 2 KiB instruction SRAM macro (`sram_512x32`). Both macro types
are black boxes for synthesis and have behavioural models for simulation.

## Repository layout

| Path | Contents |
| --- | --- |
| `rtl/tensix_tile.v` | tile top level |
| `rtl/riscv_core.v` | PicoRV32 wrapper (IMEM, L1 data port, MMIO port) |
| `rtl/l1_arbiter.v` | 11-master, 4-bank round-robin L1 arbiter |
| `rtl/unpacker.v`, `rtl/packer.v` | L1 <-> Src/Dst DMA engines |
| `rtl/fpu_matmul.v` | bf16 x bf16 dot-product engine into fp32 Dst |
| `rtl/sfpu.v` | 32-lane (parameterised) element-wise vector unit |
| `rtl/tile_ctrl.v` | control register map, done flags, NoC0 FIFOs |
| `rtl/noc_router.v` | 5-port torus XY packet router |
| `rtl/include/bf16_fp32.vh` | bf16/fp32/fixed-point functions |
| `rtl/macros/` | behavioural SRAM macro models |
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
| `tb_fpu.v` | TILE=4, 2 lanes matmul against numpy fp32 |
| `tb_sfpu.v` | TILE=8, 8 lanes: RELU, EXP, SQRT, SIN, GELU, NEG, ABS against numpy with tolerances |
| `tb_tile.v` | TILE=8 full tile: 5 firmware cores, L1 preload, unpack, matmul, GELU, pack, NoC TX and RX |
| `tb_tile32.v` | TILE=32 full-size tile with 32 SFPU lanes: same flow (1024 outputs checked) |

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
- Only NoC0's local port is wired to the tile control FIFOs (NoC1 routes
  neighbour traffic only).
- Core data accesses to L1/MMIO are word-only. Denormal floating-point
  inputs/results are flushed to zero. SFPU non-linear ops are approximations
  (see tolerances in `rtl/include/bf16_fp32.vh`).
- `TILE` must be a multiple of 4 and of `SFPU_LANES`; `FPU_LANES` must
  divide `TILE`.

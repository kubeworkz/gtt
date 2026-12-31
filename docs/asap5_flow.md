# ASAP5 physical flow: what works and what does not

## 1. What the upstream ASAP5 PDK contains

Source: `pdk/asap5` (shallow clone of
The-OpenROAD-Project/asap5, commit 97962f3, `asap5PDK_r0p4`).

It contains only:

- Cadence OA layout/schematic databases for 4 standard cells
  (`INVx1`, `NAND2xp5`, `NOR2xp33`, `DFFHQNx1`, suffix `_ASAP5_65t_R`) and
  2 SRAM bitcells,
- HSPICE transistor models under `models/hspice/`,
- Calibre rule/deck skeletons and documentation.

It has **no LEF, no Liberty, no GDS, no Calibre DRC/LVS decks**. The README
in `pdk/asap5` says the standard cell library for synthesis and P&R is
still to be released.

## 2. Placeholder platform (`pdk/asap5_platform`)

Because no abstract views exist, `flow/tools/gen_platform.py` generates
clean-room placeholder abstracts:

- `lef/asap5_tech.lef`: M1-M6 routing layers (routing pitch 0.064 um,
  M6 0.096 um), V1-V5 cuts, on-grid default vias, site `asap5_sc`
  (0.256 x 0.896 um). All pin, width and cut shapes are aligned to the
  routing grid so TritonRoute pin access works.
- `lef/asap5_cells.lef` + `lib/asap5_cells_tt.lib`: 16 synthetic cells
  (INV, BUFx2, NAND2, NOR2, AND2, OR2, XOR2, XNOR2, MUX2, AOI21, OAI21,
  DFF, TIEHI, TIELO, FILLx1, FILLx2), NLDM timing, area and capacitance.
- `macros/lef/asap5_sram_macros.lef` + `macros/lib/asap5_sram_tt.lib`:
  black-box macros `sram_1024x32` (22 x 22 um), `sram_512x32`
  (16 x 22 um), `sram_64x16_1w1r` (12 x 12 um, async read, 1 write /
  1 read) and `sram_64x32_1w5r` (12 x 46 um, async read, 1 write /
  5 read ports).

These views are **synthetic**. They are not extracted from the ASAP5 OA
database and must not be used for sign-off.

A separate prototype folder, `pdk/asap7_platform`, holds unmodified ASAP7 RVT
LEF, Liberty and GDS views copied from the `openroad/orfs:latest` image. It is
clearly labeled 7 nm placeholder data and is not valid for ASAP5 sign-off. The
`pdk/asap5_platform` folder and the full-tile configuration are unchanged.
The separate prototype configuration is `flow/configs/asap7_proto.env`
(see section 5a).

A separate prototype folder, `pdk/gt2n_platform`, holds a selected GT2N
`w31_lvt` TT standard-cell view set copied from the `openroad/orfs:latest`
image. It is clearly labeled 2 nm estimated predictive data, not foundry data,
and is not valid for sign-off or tape-out. The `pdk/asap5_platform` and `pdk/asap7_platform`
folders and the full-tile configuration are unchanged. The separate
prototype configuration is `flow/configs/gt2n_proto.env` (see section 5b).

## 3. Flow wrapper (`flow/run.sh`)

Runs inside Docker (`openroad/orfs:latest`, which has Yosys and OpenROAD).

```bash
flow/run.sh demo                         # smoke test (demo with both SRAM macros)
flow/run.sh synth                        # Yosys synthesis of TOP (default tensix_tile)
CFG=flow/configs/tile8_mem.env flow/run.sh synth # full 5-core reduced tile synth
CFG=flow/configs/tile64_mem.env flow/run.sh synth # scaled TILE=64 tile synth (ASAP5)
CFG=flow/configs/gt2n_tile64_mem.env flow/run.sh synth # scaled TILE=64 tile synth (GT2N)
CFG=flow/configs/tile64_phys_smoke.env flow/run.sh pnr # TILE=64 macro smoke route + GDS (ASAP5)
CFG=flow/configs/gt2n_tile64_phys_smoke.env flow/run.sh pnr # TILE=64 macro smoke route + GDS (GT2N)
CFG=flow/configs/tile8_phys_smoke.env flow/run.sh pnr # small physical-topology route + GDS
flow/run.sh route                        # OpenROAD only, reuses flow/out/synth.v
```

Environment / config: `TOP`, `CHPARAM` (comma separated `NAME=VALUE`),
`CLOCK_PORT`, `CLOCK_PERIOD`, `UTIL`, `OUT_DIR`, `MACRO_PLACE_TCL`,
`BLACKBOX_MODULES`, `SYNTH_DEFINES`, `EXTRA_LEF`, `EXTRA_LIB`, `STOP_AFTER`,
`DO_CTS`, `DO_FILL`, `THREADS`, `SYNTH_OPTS`, `ABC_SCRIPT`, `RTL_GLOB`,
`IMAGE`.

`flow/run.sh` sources an optional config file first (`CFG=<file>`).
`run.sh pnr` runs synthesis (with a light ABC script if `ABC_SCRIPT` is
set), OpenROAD place/route, then `flow/tools/def2gds.py` (klayout pya) to
build the GDS from `routed.def` and the platform LEF files.

## 4. Full 5-core tile configuration (`flow/configs/tile8_mem.env`)

Dedicated synthesis and floorplan configuration for `tensix_tile`. The
netlist keeps all 5 PicoRV32 cores and both 5-port NoC routers. Only the
matrix size, lane count and tile memory style are reduced:

- `TILE=8`, `FPU_LANES=1`, `SFPU_LANES=1`, `MEM_MACRO=1`.
- `MEM_MACRO=1` replaces the SrcA, SrcB and Dst flop arrays with SRAM
  macros: one `sram_64x32_1w5r` each for SrcA, SrcB and Dst (32-bit
  words; Dst: 1 write port shared by FPU/SFPU, 5 async read ports: 4
  packers + SFPU; SrcA/SrcB use read port 0 with `FPU_LANES=1`). The L1
  scratchpad stays 4 x `sram_1024x32` and each core keeps
  its `sram_512x32` instruction macro. Each core also has an 8 KiB
  D-scratch made of 2 x `sram_1024x32` (10 extra macros for the tile), and
  the PicoRV32 cores have MUL/DIV enabled.
- NoC0's local port is wired to BRISC (core 0) and NoC1's local port is
  wired to NCRISC (core 1) through the tile control FIFO registers.
- `SYNTH_OPTS="-noshare -noabc"` and
  `ABC_SCRIPT="+strash;&get -n;&nf {D};&put"`: the light ABC script
  skips the default `&dch/&nf` delay passes, which do not finish in
  reasonable time on this design.
- `UTIL=0.30`, `THREADS=6`. Macros are placed automatically in a
  bottom-left row by `flow/openroad.tcl` (4 um spacing), with rows under
  macros cut.

The SFPU lane (`rtl/include/bf16_fp32.vh`, `sfpu_lane`) uses a compact
fixed-point implementation with piecewise-linear tables (EXP 8 segments,
SIN quarter-wave 8 segments, SQRT 16 segments, GELU 12 segments), 32-bit
Q16.16 conversions and 32-bit datapaths (no 64-bit shifters).

## 4a. Scaled TILE=64 configurations (ASAP5 and GT2N)

Two configurations synthesize the scaled-up 5-core `tensix_tile`:

- `flow/configs/tile64_mem.env` (ASAP5, `OUT_DIR=flow/out_tile64`).
- `flow/configs/gt2n_tile64_mem.env` (GT2N, `OUT_DIR=flow/out_gt2n_tile64`).
  All 2 nm GT2N data is estimated predictive data, not foundry data, and
  is not valid for sign-off, tape-out, or fabrication.

Both use `CHPARAM="TILE=64,FPU_LANES=16,SFPU_LANES=64,L1_AW=14,BANK_AW=10,MEM_MACRO=1"`,
matching `tb/tb_tile64.v`. SrcA and SrcB each instantiate one
`sram_4096x32_nr` macro (`AW=12`, `NR=16` read ports), and Dst instantiates
one `sram_dst_4096x32` macro (`AW=12`, `LANES=64`). L1 uses 16 x
`sram_1024x32` banks (64 KiB).

The two 4096-word macro models have `SYNTHESIS` black-box stubs. The stubs
use the TILE=64 port widths (AW=12, NR=16 and AW=12, LANES=64), and the
`SYNTHESIS` generate branches in `tensix_tile.v` instantiate the macros
without parameter overrides so the Yosys netlist stays readable by
OpenROAD. Yosys hierarchy check with the TILE=64 parameters links 2 x
`sram_4096x32_nr` and 1 x `sram_dst_4096x32` as black-box instances, plus
26 x `sram_1024x32` and 5 x `sram_512x32`.

Estimated macro LEF, Liberty and GDS views for both macros now exist in
both platforms:

- ASAP5 (`pdk/asap5_platform`): `sram_4096x32_nr` is 96 x 96 um and
  `sram_dst_4096x32` is 150 x 150 um with M3 signal pins aligned to routing
  tracks. `pdk/asap5_platform/gds/asap5_sram_macros.gds` holds the matching
  estimated macro GDS view (built by `flow/tools/gen_asap5_macros_gds.py`).
- GT2N (`pdk/gt2n_platform`): the views are estimated predictive 2 nm data,
  not foundry data and not valid for sign-off, tape-out, or fabrication.
  `sram_4096x32_nr` is 256.788 x 85.680 um and `sram_dst_4096x32` is
  50.190 x 184.464 um. M4 signal pins use every second track so the default
  via pad fits between pins. The macro files were regenerated with
  `flow/tools/gen_gt2n_macros.py` and `MANIFEST.sha256` was updated.

The full ASAP5 `tile64_mem.env` synthesis was retried with the new macro
views. On the local Docker container it stopped in Yosys `synth` step 26.21
(`TECHMAP`) after about 10 minutes at about 3.4 GiB memory (the container
limit is 4.8 GiB), so the local memory limit was the blocker.

The same flow then finished on the remote Ubuntu 24.04 arm64 server (16
CPUs, 30 GiB RAM) with Yosys 0.33. It took 2033 s CPU time (about 34 minutes)
and 8.8 GiB peak memory, reported 0 check problems, and wrote a 125 MB
`flow/out_tile64/synth.v`. The netlist has 1,090,534 cells: 26 `sram_1024x32`,
5 `sram_512x32`, 2 `sram_4096x32_nr`, 1 `sram_dst_4096x32`, 14,069 DFFs and
ASAP5 standard cells, with chip area 593107.55 um^2 (macro area unknown).

A full PnR attempt then used this netlist with `tile64_mem.env`
(`flow/run.sh route`). OpenROAD read the netlist and macro views, placed all
34 macros in one bottom row, and finished global placement after about 18
minutes (1,090,534 cells, final HPWL 11,709,702.90 um, 30% utilization).
Detailed placement legalization then did not finish. After about 30 minutes
total and 8 legalization iterations it still had 870,711 violations and
329,435 illegal cells, at about 1 minute per iteration. Memory stayed at
about 2.6-3.0 GiB (below the 4.8 GiB limit) and CPU use was about 1-2 cores.
The run was stopped before CTS, global route, detailed route, and GDS merge,
so there is no `routed.def` or `final.gds` for the full TILE=64 tile.

Options to get full TILE=64 PnR to finish:

1. Run OpenROAD on an x86 server with many fast cores and more memory. The
   ARM64 server cannot run the x86 OpenROAD image.
2. Improve the floorplan and macro placement. All 34 macros sit in one bottom
   row, and spreading them may make legalization easier.
3. Reduce the cell count, for example with block-level synthesis, black
   boxes for FPU/SFPU blocks, or a smaller tile for full PnR.
4. Keep using the TILE=64 smoke configs for macro placement and routing
   checks, and use TILE=8 or TILE=32 for full-tile PnR.

An optional macro placement experiment, `flow/macro_place/tile64_spread.tcl`,
places the 34 TILE=64 macros on a 6x6 grid across the floorplan. Enable it
with:

```bash
CFG=flow/configs/tile64_mem.env MACRO_PLACE_TCL=flow/macro_place/tile64_spread.tcl bash flow/run.sh route
```

In a TILE=64 test it finished global placement with final HPWL 12,159,971.59
um, but legalization still had 822,113 violations after 20 iterations and
about 16 minutes. It did not speed up legalization.

A second optional experiment, `flow/macro_place/tile64_edges.tcl`, places the
three large macros at corners and the 31 small macros along the four core
edges. Enable it with:

```bash
CFG=flow/configs/tile64_mem.env MACRO_PLACE_TCL=flow/macro_place/tile64_edges.tcl bash flow/run.sh route
```

In a TILE=64 test it finished global placement with final HPWL 13,568,529.66
um, but legalization still had 778,345 violations after 20 iterations. This
was only about 5% lower than the interior grid run, so it did not
meaningfully speed up legalization.

### Reduced-cell TILE=64 black-box experiment

A separate experiment checks whether TILE=64 detailed placement legalization
finishes when FPU and SFPU are black-box blocks:

- `flow/configs/tile64_bb_mem.env` uses `BLACKBOX_MODULES="fpu_matmul sfpu"`,
  `SYNTH_DEFINES="BLACKBOX_FPU_SFPU"`, and `EXTRA_LEF` / `EXTRA_LIB` pointing
  to `flow/blackbox/asap5_block_macros.lef` and
  `flow/blackbox/asap5_block_tt.lib`.
- `flow/blackbox/fpu_matmul.v` and `flow/blackbox/sfpu.v` are generated
  black-box stubs with the TILE=64 port widths. `rtl/tensix_tile.v` uses a
  single instantiation with no parameter override when `BLACKBOX_FPU_SFPU` is
  defined.
- `flow/tools/gen_asap5_block_macros.py` reads the port declarations from
  `rtl/fpu_matmul.v` and `rtl/sfpu.v`, evaluates their widths for TILE=64, and
  generates the stubs plus the synthetic block macro LEF/LIB views:
  `fpu_matmul` 232 x 232 um and `sfpu` 681.2 x 681.2 um. The
  sizes use ASAP5 synthesis area: `fpu_matmul` (TILE=64, LANES=16) alone
  synthesized to 101,593 cells and 53,524.67 um^2 (67 s, 570 MB peak). The
  SFPU area is the full-netlist difference: 593,107.55 - 53,524.67 -
  75,332.15 = 464,251 um^2. A local SFPU block synthesis was stopped during
  optimization, so this difference is the SFPU area estimate.
- `flow/out_tile64_bb/synth.v` has 102,617 cells: 102,581 standard cells
  (75,332.15 um^2), 1 `fpu_matmul`, 1 `sfpu`, 26 `sram_1024x32`,
  5 `sram_512x32`, 2 `sram_4096x32_nr` and 1 `sram_dst_4096x32`. This is
  10.6x fewer cells than the full netlist's 1,090,534 cells.
- `flow/macro_place/tile64_bb.tcl` places `sfpu` at the bottom-left corner,
  `fpu_matmul` at the bottom-right corner, the large SRAM macros at corners
  and left edge, and the 31 small SRAM macros in one row along the top edge.
  The config sets `MACRO_PLACE_TCL` to this script.
- Run placement-only from a fresh checkout with:

```bash
STOP_AFTER=placement CFG=flow/configs/tile64_bb_mem.env bash flow/run.sh pnr
```

  `pnr` synthesizes the black-box netlist first, then places it and writes
  `placed.def`. After a separate `flow/run.sh synth` you can use `route`
  instead of `pnr` to reuse `flow/out_tile64_bb/synth.v`.

Observed result: global placement finished and detailed placement legalization
finished. The negotiation legalizer ran 1,399 iterations (runtime 977.34 s)
and hit the 1,000-iteration phase-2 limit with 253 violations in 115 illegal
cells. Diamond recovery then recovered all 115/115 stuck cells.
`check_placement -verbose` reported no problems, and
`flow/out_tile64_bb/placed.def` was written. Legalized HPWL was
11,004,439.1 um (4% above the 10,589,547.9 um pre-legalization HPWL).

A follow-up run resumed from `placed.def` and ran CTS, fillers, global route,
and detailed route without GDS merge:

- CTS finished. It created 15 clock buffers for the macro clock net and
  1,944 for the register clock net, with 36 and 13,796 sinks. Post-CTS
  detailed placement hit the 1,000-iteration phase-2 limit with 148 illegal
  cells. Diamond recovery recovered 148/148 stuck cells in 525.18 s.
- Filler placement finished and placed 3,250,488 filler instances.
- Global route finished in 15:44. It routed 111,726 nets with 0 congestion,
  531,463 vias, and 11,944,211 um wire. It wrote
  `flow/out_tile64_bb/routes.guide`.
- Detailed route stopped at 50% of its first optimization iteration with
  28,626 violations after 14:50 and about 3.1 GiB memory. No `routed.def` or
  `5_route_drc.rpt` exists for this experiment.

A second follow-up run resumed from `placed.def` with fillers deferred until
after detailed route:

- CTS and post-CTS detailed placement finished again. Diamond recovery
  recovered 148/148 stuck cells in 488.63 s, and the run wrote
  `flow/out_tile64_bb/cts_placed.def`.
- Global route finished in 15:12. It routed 111,726 nets with 0 congestion,
  530,943 vias, and 11,945,484 um wire. It wrote
  `flow/out_tile64_bb/routes_nofill.guide`.
- Detailed route stopped at 60% of its first optimization iteration with
  31,632 violations after 16:27 and about 3.4 GiB memory. No `routed.def` or
  `5_route_drc.rpt` exists for this run.

#### Fanout repair experiment

`flow/out_tile64_bb/openroad_fanout_fix.tcl` runs `repair_design` before
placement and then places, routes, and writes timing, skew, and power reports.
It has an optional `dont_touch` filter. The filter limits
`repair_design -pre_placement` to the 12 named high-fanout nets (`rst`,
`_025191_`, `_000000_[0]`..`_000009_[0]`).

The normal-repair run (`flow/out_tile64_bb_fanout_drv/`) uses the same script
without the filter. Its pre-placement DRV pass found 162 fanout violations
and inserted 1,219 buffers in 468 nets. CTS created 1,944 clock buffers.
Global route finished with 0 congestion, 112,945 nets, 539,024 vias, and
12,010,742 um wire. Detailed route finished with 0 DRC violations. The run
wrote `routed.def` (360 MB) and `routed.v` (139 MB), with `EXIT=0`.

Filtered placement at `GPL_DENSITY=0.65` (`flow/out_tile64_bb_fanout_filter/`)
inserted 1,060 buffers in 12 nets, but detailed placement failed with 229
illegal cells in 115 overlap pairs. `check_placement` reported DPL-0033 and
the run exited with `EXIT=1`. Most of the failed cells are original MUX, DFF,
and AND cells in one cluster near x≈797–816 um, y≈1201–1285 um; only 6 are
inserted buffers.

Filtered placement at `GPL_DENSITY=0.50`
(`flow/out_tile64_bb_fanout_filter_d50/`) passed:

- Repair inserted 1,060 buffers in 12 nets. Global placement finished at
  iteration 495 with HPWL 10,786,815.47 um. The legalizer converged at
  iteration 70 in 20.20 s with legalized HPWL 10,899,457.9 um.
  `check_placement` passed, and the run wrote `placed.def` and `gpl.def` with
  `EXIT=0`.
- A route run resumed from `placed.def` with fillers deferred until after
  detailed route. CTS created 1,904 clock buffers and wrote
  `cts_placed.def`.
- Global route finished in 9:27 with 0 congestion, 112,745 routed nets, and
  11,693,047 um wire.
- Detailed route finished in 5,278.50 s (about 1 h 28 min) with 0 violations
  after 13 optimization iterations (iteration 0: 47,117 violations;
  iteration 13: 0). Filler placement then placed 3,257,380 fillers.
- `5_route_drc.rpt` is 0 bytes, and the run wrote `routed.def` (349 MB) and
  `routed.v` (139 MB) with `EXIT=0`. Reports were written to
  `flow/out_tile64_bb_fanout_filter_d50/reports/`.

Route report comparison, density-0.50 filtered route vs. normal-repair
route:

| Item | Density-0.50 filtered route | Normal-repair route |
|---|---|---|
| Worst setup path slack | +0.73 ns (MET) | +0.74 ns (MET) |
| Worst hold path slack | +0.01 ns (MET) | +0.01 ns (MET) |
| `wns max` / `tns max` | 0.00 / 0.00 | 0.00 / 0.00 |
| Setup skew | -0.01 ns | -0.01 ns |
| Clock source latency | 0.14 ns | 0.15 ns |
| Clock target latency | -0.15 ns | -0.16 ns |
| Total power | 8.41e-03 W | 8.42e-03 W |
| Clock power | 5.69e-03 W (67.6%) | 5.69e-03 W (67.6%) |
| Combinational power | 1.74e-03 W | 1.77e-03 W |
| Sequential power | 9.86e-04 W | 9.55e-04 W |
| Leakage power | 1.79e-03 W | 1.79e-03 W |

Both runs meet timing with almost the same slack. The filtered route has
0.01 ns less setup margin, the same hold margin, and the same skew. Total
power is 0.01 mW lower in the filtered route. The normal-repair route buffers
many fanout nets, so its worst setup path passes through buffers `fanout756`,
`fanout754`, and `max_cap755`. The filtered route repairs only the 12 named
nets, so its worst setup path still drives fanout 86 directly on
`_187816_/Q`. This costs 0.01 ns, but it does not cause a violation. Both
power reports contain warning `STA-2402` (register activity did not converge
after 50 passes), so the power numbers are estimates only. These are
ASAP5 placeholder platform data based on the ASAP7-derived 7 nm placeholder
views, not foundry data, and are not valid for sign-off, tape-out, or
fabrication.

GDS merge was not run. `flow/tools/def2gds.py` was not changed for the block
macros, so full GDS merge for this experiment is not supported.
`flow/run.sh` fails fast when `EXTRA_LEF` is set and GDS merge starts, so it
cannot write a GDS without the block macro shapes. The `STOP_AFTER=placement`
run skips the GDS merge and still works. Run
`bash flow/test_gds_extra_lef_guard.sh` to check the guard with a fake docker;
it confirms that `def2gds.py` never starts. The default `tile64_mem.env` and
`openroad.tcl` auto macro placement are unchanged. The block macro views are
synthetic placeholder estimates and are not valid for sign-off, tape-out, or
fabrication.

Small physical-topology smoke tests place and route the macros:

- `flow/configs/tile64_phys_smoke.env` (ASAP5) and
  `flow/configs/gt2n_tile64_phys_smoke.env` (GT2N) use
  `flow/phys_top/tile64_phys_smoke.v`. This is a small top with 2 x
  `sram_4096x32_nr` and 1 x `sram_dst_4096x32`, clock and write-enable
  connections and one output bit per macro. It is not the full tile
  netlist.
- ASAP5 smoke run: all 3 macros placed (150 x 150 at 4,4; 96 x 96 at
  158,4; 96 x 96 at 258,4), detailed route finished with 0 violations
  (`FLOW_DETAILED_ROUTE=1`), and `flow/out_tile64_phys_smoke/final.gds`
  was written with one top cell.
- GT2N smoke run: all 3 macros placed (50.190 x 184.464 at 4.032,4.032;
  256.788 x 85.680 at 56.238,4.032; 256.788 x 85.680 at 4.032,190.512),
  detailed route finished with 0 violations (`FLOW_DETAILED_ROUTE=1`),
  and `flow/out_gt2n_tile64_phys_smoke/final.gds` was written with one top
  cell. The GT2N BPR check passed: 3 macro instances, 6 rails (3 vdd,
  3 vss), 2272 top-level BPR shapes, 0 vdd/vss shorting shapes.

## 5. Small physical-topology configuration (`flow/configs/tile8_phys_smoke.env`)

This configuration is **not the full tile netlist**. It uses
`flow/phys_top/tile_phys_smoke.v` (top `tile_phys_smoke`), a small
read/write wrapper around the three reduced-tile SRAM macros
(2 x `sram_64x16_1w1r` + 1 x `sram_64x32_1w5r`, 429 standard cells);
note this small smoke wrapper keeps its own 16-bit Src macros.
It exists only to exercise the macro floorplan, placeholder pin/via
geometry, TritonRoute detailed routing and GDS generation on the ASAP5
flow, because the full 84,860-cell tile is too large for OpenROAD PnR in
reasonable time on this machine. It is clearly labeled in the file name,
the config comment, the top module comment and the output directory
`flow/out_tile8_phys_smoke/`.

## 5a. Separate 7 nm ASAP7-derived prototype configuration (`flow/configs/asap7_proto.env`)

This separate configuration uses `pdk/asap7_platform` for LEF, Liberty and
GDS views. It is clearly labeled 7 nm placeholder data and is not valid for
ASAP5 sign-off. It does not change `pdk/asap5_platform` or
`flow/configs/tile8_mem.env`.

- `PLATFORM_TYPE=asap7`, `PLATFORM_DIR=pdk/asap7_platform`.
- `TOP=asap7_proto_top` (`flow/phys_top/asap7_proto_top.v`), a small top
  that instantiates the four tile SRAM macros (`sram_1024x32`, `sram_512x32`,
  2 x `sram_64x16_1w1r`, `sram_64x32_1w5r`) plus standard-cell logic
  (765 cells after synthesis).
- `OUT_DIR=flow/out_asap7_proto`, `UTIL=0.18`, `THREADS=4`.
- Run: `CFG=flow/configs/asap7_proto.env flow/run.sh pnr`.
- The prototype platform has synthetic 7 nm placeholder SRAM macro views,
  generated by `flow/tools/gen_asap7_macros.py`:
  `pdk/asap7_platform/macros/lef/asap7_sram_macros_placeholder.lef`,
  `pdk/asap7_platform/macros/lib/asap7_sram_macros_placeholder_tt.lib` and
  `pdk/asap7_platform/gds/asap7_sram_macros_placeholder.gds`. They are not
  extracted from ASAP7 or ASAP5 and are not valid for sign-off.
- `flow/run.sh` uses the ASAP7 NLDM Liberty files, the ASAP7 gate map
  `flow/tools/asap7_gate_map.v`, and passes `PLATFORM_TYPE=asap7` to
  OpenROAD. `flow/openroad.tcl` reads the ASAP7 tech/cell/macro LEF and the
  five NLDM cell Liberty files plus the placeholder macro Liberty file, uses
  site `asap7sc7p5t`, `flow/platforms/asap7/make_tracks.tcl`, and ASAP7
  CTS/filler cells. `flow/tools/def2gds.py` copies standard-cell shapes from
  `pdk/asap7_platform/gds/asap7sc7p5t_28_R_220121a.gds` and macro shapes from
  `pdk/asap7_platform/gds/asap7_sram_macros_placeholder.gds`.
- Observed prototype run: synthesis 765 cells (141 `AND2x2`, 351 `XOR2x1`,
  102 `INVx1`, 70 `OR2x2`, 48 `DFFHQNx1`, 48 `TIELOx1`, 1 x `sram_1024x32`,
  1 x `sram_512x32`, 2 x `sram_64x16_1w1r`, 1 x `sram_64x32_1w5r`); routed
  DEF and `final.gds` written; detailed route complete
  (`FLOW_DETAILED_ROUTE=1`, 0 violations, 6,719 vias, 14,985 um wire).
  KLayout inspection of `final.gds`: one top cell `asap7_proto_top`, 23
  cells, 34 layers, top size 103.343 x 103.343 um; macro shapes present:
  `sram_1024x32` 160 shapes, `sram_512x32` 158, `sram_64x16_1w1r` 98,
  `sram_64x32_1w5r` 466; macro instances are 1 x `sram_1024x32`,
  1 x `sram_512x32`, 2 x `sram_64x16_1w1r` and 1 x `sram_64x32_1w5r`.

## 5b. Separate 2 nm GT2N-derived prototype configuration (`flow/configs/gt2n_proto.env`)

This separate configuration is a small 2 nm GT2N estimated predictive
prototype. It uses the GT2N platform views from the `openroad/orfs:latest`
image, copied into `pdk/gt2n_platform`, plus estimated predictive SRAM macro
views for the four tile macros. All 2 nm data is clearly labeled estimated
predictive data, not foundry data, and is not valid for sign-off, tape-out,
or fabrication. It does not change
`pdk/asap5_platform`, `pdk/asap7_platform`, or `flow/configs/tile8_mem.env`.

- `PLATFORM_TYPE=gt2n`, `PLATFORM_DIR=pdk/gt2n_platform`.
- `TOP=gt2n_proto_top` (`flow/phys_top/gt2n_proto_top.v`), a small top that
  instantiates the four tile SRAM macros (5 instances: `sram_1024x32`,
  `sram_512x32`, two `sram_64x16_1w1r` and one `sram_64x32_1w5r`) and a
  small XOR logic cone.
- `OUT_DIR=flow/out_gt2n_proto`, `UTIL=0.16`, `THREADS=4`.
- `RTL_GLOB` includes `flow/phys_top/gt2n_proto_top.v`,
  `rtl/macros/sram_64x16_1w1r.v` and `rtl/macros/sram_64x32_1w5r.v`; the
  other two macro declarations come from `flow/blackbox/`.
- Run: `CFG=flow/configs/gt2n_proto.env flow/run.sh pnr`.
- Reduced-tile smoke run: `CFG=flow/configs/gt2n_tile_smoke.env flow/run.sh pnr`
  uses `flow/phys_top/gt2n_tile_smoke.v`, a small reduced-tile block with a
  reset state machine, address/data registers, and controlled reads/writes
  around the same five SRAM macro instances.
- The larger GT2N tile target is the full 5-core `tensix_tile`
  configuration: `flow/configs/gt2n_tile8_mem.env` mirrors `tile8_mem.env`
  on the GT2N estimated predictive platform with `TOP=tensix_tile` and
  `CHPARAM="TILE=8,FPU_LANES=1,SFPU_LANES=1,MEM_MACRO=1"`. See the observed
  full-tile result below.
- Separate 12-macro experiment (not the larger tile target):
  `CFG=flow/configs/gt2n_exp12macro.env flow/run.sh pnr` uses
  `flow/phys_top/gt2n_tile_large.v`, a 12-macro block with the full tile
  macro mix (4 L1, 5 IMEM, 2 Src, 1 Dst) plus a reset state machine,
  address/data registers, and an accumulator. It is a separate experiment,
  not the full 5-core `tensix_tile` netlist.
- Platform views: standard-cell `lef/gt2_tech.lef`,
  `lef/gt2_6t_w31_lvt.lef`, `lib/gt2_6t_w31_lvt_tt_0p7v25c.lib`,
  `gds/gt2_6t_std_cells_w31_lvt.gds` (single flavor `w31_lvt`, TT, 0.7 V,
  25 C, 72 cells), plus estimated predictive SRAM macro views
  `macros/lef/gt2n_sram_macros_placeholder.lef`,
  `macros/lib/gt2n_sram_macros_placeholder_tt.lib` and
  `gds/gt2n_sram_macros_placeholder.gds` generated by
  `flow/tools/gen_gt2n_macros.py`. The generator now takes macro size and
  timing from published GT2N-based 2 nm SRAM inputs instead of made-up
  numbers: Wang et al., "A Process-Aware Hybrid Si/IGO Monolithic-3D 6T SRAM
  with BEOL Pass-Gates for the 2 nm Node", arXiv:2608.22741 (2026), Figs.
  1-2 and 13 (GT2N Si-HD bitcell about 0.0172 um^2, bitline 281 ohm and
  42 aF per cell, wordline 308 ohm and 143 aF per cell), plus the GT2N
  `gt2_6t_inv_x1_w31_lvt` Liberty table (FO4 about 7.2 ps, input cap about
  1.88 fF) and an open analytical Elmore RC, 128-row array-folding and
  CACTI-style array-efficiency model. The macro views are estimates, not
  characterized silicon or foundry data. The macro files on disk are still
  the earlier placeholder versions until this generator is rerun. Existing
  small-run results below used the earlier synthetic placeholder macro sizes
  and timing; regenerate the views with `flow/tools/gen_gt2n_macros.py`
  before new runs.
  `flow/platforms/gt2n/gt2n_gds.lyt` is the GT2N KLayout tech file;
  `flow/platforms/gt2n/setRC.tcl` holds the GT2N wire RC estimates.
- `flow/run.sh` uses the GT2N Liberty file with Yosys `dfflibmap`, `abc` and
  `hilomap` to `gt2_6t_tiehigh_w31_lvt` / `gt2_6t_tielow_w31_lvt`. OpenROAD
  reads the GT2N standard-cell and estimated predictive SRAM macro LEF/Liberty
  views, uses
  site `gt2_6t` (0.042 x 0.144 um), pins on M2/M3, routing layers M2-M5,
  fillers `gt2_6t_filler_w31_lvt`, and GT2N wire RC estimates. The GT2N macro
  auto-placement uses two rows on the GT2N site, row and M4 track grids.
- The GT2N branch sources `flow/platforms/gt2n/global_connect.tcl`,
  `tapcell.tcl`, and `pdn.tcl`. It inserts `gt2_6t_tapbspdn_w31_lvt`
  tap/endcap cells and a simple backside grid: BPR followpins, BM1/BM2
  stripes, BPR-BM1 and BM1-BM2 connections, and BM2 power pins. The
  SRAM macros have BPR `vdd`/`vss` rails and M4 signal pins. A final
  `global_connect` after CTS and filler placement updates the `vdd`/`vss`
  connections. The `vdd`/`vss` SPECIALNETS in `routed.def` use wildcard
  connections `( * vdd )` and `( * vss )`, so all instance power pins are
  connected, including CTS buffers, fillers, and tap/endcap cells.
- `flow/tools/def2gds.py` copies standard-cell shapes from
  `pdk/gt2n_platform/gds/gt2_6t_std_cells_w31_lvt.gds` and   SRAM macro shapes from `pdk/gt2n_platform/gds/gt2n_sram_macros_placeholder.gds`. It
  also adds one top-level BPR bridge strip per macro rail y band in the GT2N
  branch (5 strips for proto/smoke, 6 for the 12-macro experiment). Each
  strip spans one macro rail y band and joins the fixed macro BPR `vdd`/`vss`
  rails to the existing BPR followpins on the same row boundary (same net).
  This fixes the earlier floating macro BPR rails without changing frontside
  routing.
- Observed prototype run: synthesis exit 0, 267 GT2N standard cells (6
  `gt2_6t_inv_x1_w31_lvt`, 218 `gt2_6t_xnor2_x1_w31_lvt`, 38
  `gt2_6t_xor2_x1_w31_lvt`; standard-cell area 10.911 um^2) plus 5 macro
  instances. Route exit 0 (`FLOW_DETAILED_ROUTE=1`, 0 violations, 3,363
  signal vias, 4,024 um wire). KLayout inspection of `final.gds`: one top
  cell `gt2n_proto_top`, 18 cells, 38 layers, top size 27.06 x 27.06 um;
  the four macro masters are present with 5 instances, plus 735 tap/endcap
  instances and 40,836 filler instances. Top-level backside grid shapes are
  present on BPR, BM1, and BM2, plus the 5 top-level BPR bridge strips (166
  top-level BPR shapes total). OpenROAD DRT still logs `DRT-0122` for the BPR
  cell pins because TritonRoute skips layers marked `LEF58_BACKSIDE` while
  routing frontside signals. This is not a missing power grid: the BPR pins
  are connected by the tap/endcap cells, the BPR/BM1/BM2 grid and the macro
  BPR bridge strips.
- Macro BPR connectivity check on the new `final.gds` (KLayout `pya`): all 10
  macro BPR rails (top `vdd` and bottom `vss` for each of 5 macros) overlap a
  top-level BPR grid shape. No top-level BPR shape overlaps both `vdd` and
  `vss` macro rails. The BPR grid overlaps BV0 cuts that overlap BM1, and BM1
  overlaps BV1 cuts that overlap BM2. This proves each macro rail is
  physically connected to the BPR/BM1/BM2 backside grid. The same rail and
  short checks are scripted in `flow/tools/check_gt2n_bpr.py`; `flow/run.sh`
  runs them after every GT2N GDS merge and fails the run if they fail.
- Reduced-tile smoke run (`flow/out_gt2n_tile_smoke`): synthesis 648 cells
  (643 standard cells including 83 `gt2_6t_dffasync_x1_w31_lvt`, plus 5 macro
  instances; standard-cell area 31.643 um^2). Detailed route exit 0
  (`FLOW_DETAILED_ROUTE=1`, 0 violations, 6,452 vias, 5,224 um wire) with
  final design area 463 um^2 at 70% utilization. `final.gds` has one top cell
  `gt2n_tile_smoke`, 32 cells, 36 layers, and top size 29.716 x 29.716 um;
  it has 5 macro instances, 1,000 tap/endcap instances, and 57,872 filler
  instances. The BPR check passed: 5 macro instances, 10 rails, 184 top-level
  BPR shapes, 0 `vdd`/`vss` shorting shapes. PR #34 DRC on this `final.gds`
  reports only `SDCON.2`: 649 hits total (642 `gt2n_tile_smoke`, 3
  `gt2_6t_inv_x6_w31_lvt`, 2 `gt2_6t_inv_x8_w31_lvt:m0`, 1
  `gt2_6t_inv_x10_w31_lvt`, 1 `gt2_6t_nor3_x1_w31_lvt`). No other rules fire
  and the bridge strips and placeholder macros add no hits.
- Separate 12-macro experiment (`flow/out_gt2n_tile_large`, config
  `flow/configs/gt2n_exp12macro.env`): synthesis 990
  cells (978 standard cells including 99 `gt2_6t_dffasync_x1_w31_lvt`, plus
  12 macro instances; standard-cell area 46.346 um^2). Detailed route exit 0
  (`FLOW_DETAILED_ROUTE=1`, 0 violations, 10,706 vias, 15,694 um wire); core
  area 2,544.394 um^2, final design area 2,110 um^2 at 83% utilization.
  `final.gds` has one top cell `gt2n_tile_large`, 30 cells, and size
  54.5175 x 54.5175 um; it has 12 macro instances, 840 endcaps and 3,315
  tapcells, and 304,371 filler instances. The GDS merge added 6 top-level
  BPR bridge strips. The BPR check passed: 12 macro instances, 24 rails
  (12 `vdd`, 12 `vss`), 427 top-level BPR shapes, 0 `vdd`/`vss` shorting
  shapes. PR #34 DRC on this `final.gds` reports only `SDCON.2`: 1,221 hits
  total (1,210 `gt2n_tile_large`, 5 `gt2_6t_inv_x12_w31_lvt:r0`, 3
  `gt2_6t_inv_x10_w31_lvt`, 1 `gt2_6t_buf_x4_w31_lvt:m90`, 1
  `gt2_6t_ao21_x1_w31_lvt:r0`, 1 `gt2_6t_inv_x12_w31_lvt:m90`). No other
  rules fire and the SRAM macros add no hits.
- Full 5-core GT2N tile target (`flow/configs/gt2n_tile8_mem.env`): synthesis
  produced 128,861 cells (including 12 macro instances; standard-cell area
  4,455.678 um^2). PnR was stopped during detailed route at 40% with 13,774
  violations and about 4.1 GB container memory. This full-tile run did not
  finish, so it has no final GDS, BPR check, or PR #34 DRC result.

### GT2N PR #34 KLayout DRC check

I ran the KLayout DRC deck from GT2N PR #34
(`experimental/openchar/flow/gt2n_fe.drc`, branch `aloshdenny:openchar`) on
`flow/out_gt2n_proto/final.gds` with KLayout 0.30.13. This is the transcribed
front-end + M0/V0/M1 deck; it is not the official ICV deck.

- Rule hits: only `SDCON.2` (SDCON tip-to-tip spacing >= 20 nm), with 492
  hits: 489 items reported under `gt2n_proto_top`, 2 under
  `gt2_6t_inv_x6_w31_lvt`, and 1 under `gt2_6t_buf_x4_w31_lvt:m0`.
- All other rules in the deck report 0 hits. The SRAM macro views did
  not add hits under this deck.
- PR #34 DRC was rerun on the new `final.gds` with the 5 BPR bridge strips:
  it still reports only `SDCON.2` with 492 hits (489 `gt2n_proto_top`, 2
  `gt2_6t_inv_x6_w31_lvt`, 1 `gt2_6t_buf_x4_w31_lvt:m0`). The bridge strips
  add no hits.
- The PR author describes `SDCON.2` as a same-net false positive of the
  transcription on shipped cells. This prototype does not use
  `gt2_6t_mux2_x1`, but `SDCON.2` still fires on the used cells.

One-command run: `flow/run_gt2n_drc.sh` downloads the PR #34 deck and
KLayout 0.30.13, runs the deck on `flow/out_gt2n_tile8/final.gds`, copies the
report to `<gds dir>/pr34_drc.lyrdb`, and prints the hits per rule. Pass
another GDS as the first argument (for example
`flow/run_gt2n_drc.sh flow/out_gt2n_tile_smoke/final.gds`). All 2 nm GT2N
data here is estimated predictive data, not foundry data, and is not valid for
sign-off, tape-out, or fabrication. The deck limits below still apply.

Deck coverage limits:

- It does not check M2-M13 signal routing. The prototype M2-M5 routing is
  not checked.
- It does not check the backside grid layers BM1, BM2, BM3, BM4, BV0-BV4 or
  BRDL. Only limited BPR/VBPR interactions are checked.
- It does not transcribe layer-must-not-bend rules, `DUMMY.5`, Vt implant
  rules, or all other ICV runset rules.
- It does not check connectivity, LVS, antenna, density, or full foundry
  sign-off. The deck is not verified against the official ICV deck.

## 6. GDS generation

`flow/tools/def2gds.py` reads `routed.def` with the tech/cell/macro LEF
files and the KLayout tech file selected by `--platform-type` and
`--platform-dir` (`flow/platforms/asap5/asap5_gds.lyt`,
`flow/platforms/asap7/asap7_gds.lyt` or
`flow/platforms/gt2n/gt2n_gds.lyt`). It first reads the DEF to create the
hierarchy and via cells. For `asap5`, it re-reads the cell and macro LEF
files with `skip_duplicate_macros=True` to attach the synthetic LEF pin,
rail and obstruction shapes to the standard-cell and SRAM macro cells. For
`asap7`, it copies standard-cell shapes from the platform cell GDS and
estimated predictive SRAM macro shapes from the platform macro GDS. For `gt2n`, it copies
standard-cell   shapes from the platform GT2N cell GDS and estimated predictive SRAM macro
  shapes from the platform macro GDS, then adds top-level BPR bridge strips that
connect the macro BPR rails to the BPR followpins. It removes cells that
are not used under the top cell, checks that the GDS has only one top cell,
and writes `final.gds`. The GDS therefore includes the cell shapes, any
macro shapes, the `VIA_*` via cells and the routing shapes, with one top
cell. It is run inside the Docker image with
`/opt/orfs-python/bin/python3`.

## 7. Observed results

| Run | Result |
| --- | --- |
| `flow/run.sh demo` | exit 0. Demo with both SRAM macros; detailed route completes (`FLOW_DETAILED_ROUTE=1`, 0 violations) and `def2gds.py` writes a GDS with standard cells, via cells and macros. |
| Simulation tests (`tools/run_tests.sh`: `tb_fpu`, `tb_fpu_fp32`, `tb_sfpu`, `tb_noc_router`, `tb_tile`, `tb_tile_mem`, `tb_tile32`) | All pass with the compact SFPU, native fp32 matrix input, 128-bit vector path and the full 5-core `MEM_MACRO` tile configuration. |
| `CFG=flow/configs/tile8_mem.env flow/run.sh synth` | exit 0. Full 5-core tile netlist in `flow/out_tile8/synth.v`: 84,860 cells, chip area 60,631.01 um^2, 4 x `sram_1024x32`, 5 x `sram_512x32`, 2 x `sram_64x16_1w1r`, 1 x `sram_64x32_1w5r`. Log: `flow/out_tile8/synth.log`. |
| `CFG=flow/configs/tile8_phys_smoke.env flow/run.sh pnr` | exit 0. Small physical-topology top (429 cells + 3 tile SRAM macros): CTS, detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations, 12,506 um wire, 2,752 vias), `flow/out_tile8_phys_smoke/routed.def` and `final.gds` written. KLayout inspection: one top cell `tile_phys_smoke`, 19 cells, 14 layers, top size 62.523 x 62.523 um; LEF shapes present in standard cells (for example `INVx1` 9 shapes, `DFFHQNx1` 11) and macros (`sram_64x16_1w1r` 99 shapes, `sram_64x32_1w5r` 467 shapes), plus 2,752 via-cell instances. Log: `flow/out_tile8_phys_smoke/openroad.log`. |
| `CFG=flow/configs/gt2n_proto.env flow/run.sh pnr` | exit 0. Small 2 nm GT2N estimated predictive prototype that instantiates the four tile SRAM macros (5 instances) with the earlier synthetic placeholder macro views plus 267 standard-cell XOR logic cells: detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations, 3,363 vias, 4,024 um wire), `flow/out_gt2n_proto/final.gds` written (one top cell `gt2n_proto_top`, 18 cells, 38 layers, 27.06 x 27.06 um; 735 tap/endcap and 40,836 filler instances; 5 top-level BPR bridge strips connect all 10 macro BPR rails to the BPR/BM1/BM2 grid). PR #34 DRC on `final.gds`: 492 `SDCON.2` hits, no other rules, no macro hits. |
| `CFG=flow/configs/gt2n_tile_smoke.env flow/run.sh pnr` | exit 0. Small 2 nm GT2N reduced-tile block with 83 flip-flops and read/write control around 5 earlier-placeholder SRAM macro instances: 643 standard cells + 5 macros, detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations, 6,452 vias, 5,224 um wire), `flow/out_gt2n_tile_smoke/final.gds` written (one top cell `gt2n_tile_smoke`, 32 cells, 36 layers, 29.716 x 29.716 um; 1,000 tap/endcap and 57,872 filler instances). BPR check PASS. PR #34 DRC: 649 `SDCON.2` hits, no other rules, no macro hits. |
| `CFG=flow/configs/gt2n_exp12macro.env flow/run.sh pnr` | exit 0. Separate 2 nm GT2N 12-macro experiment (not the larger tile target) with 12 earlier-placeholder SRAM macros (full tile macro mix) and 978 standard cells including 99 flip-flops: synthesis standard-cell area 46.346 um^2; detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations, 10,706 vias, 15,694 um wire); `flow/out_gt2n_tile_large/final.gds` written (one top cell `gt2n_tile_large`, 30 cells, 54.5175 x 54.5175 um; 840 endcaps, 3,315 tapcells, 304,371 fillers; 6 BPR bridge strips). BPR check PASS (12 macros, 24 rails, 427 top BPR shapes, 0 shorting shapes). PR #34 DRC: 1,221 `SDCON.2` hits, no other rules, no macro hits. |
| Full tile PnR (`tile8_mem.env` through OpenROAD detailed route/GDS) | **Not completed.** The 84,860-cell netlist is too large for detailed placement/routing in reasonable time on this host. The full-tile macro floorplan is defined in the config; routing and GDS are verified with the clearly labeled physical-topology smoke configuration above. |
| Larger GT2N tile target: full 5-core GT2N tile attempt (`gt2n_tile8_mem.env`) | **Not completed.** The larger GT2N tile target is the full 5-core tile. Synthesis produced 128,861 cells and 12 macros; PnR was stopped during detailed route at 40% with 13,774 violations and about 4.1 GB container memory. No final GDS, BPR check, or PR #34 DRC result for the full tile. |
| `CFG=flow/configs/tile64_phys_smoke.env flow/run.sh pnr` | exit 0. Small ASAP5 TILE=64 macro smoke top (2 x `sram_4096x32_nr`, 1 x `sram_dst_4096x32`): all 3 macros placed, detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations), `flow/out_tile64_phys_smoke/final.gds` written with one top cell. |
| `CFG=flow/configs/gt2n_tile64_phys_smoke.env flow/run.sh pnr` | exit 0. Small GT2N estimated predictive TILE=64 macro smoke top (2 x `sram_4096x32_nr`, 1 x `sram_dst_4096x32`): all 3 macros placed, detailed route complete (`FLOW_DETAILED_ROUTE=1`, 0 violations), `flow/out_gt2n_tile64_phys_smoke/final.gds` written with one top cell; BPR check PASS (3 macros, 6 rails, 0 shorting shapes). |

## 8. Synthesis notes

- RTL is Verilog-2001 (`rtl/*.v`) plus `third_party/picorv32/picorv32.v`.
  Files under `rtl/` are read with `-sv -DSYNTHESIS`. With `SYNTHESIS`
  defined, `rtl/macros/sram_*.v` become black-box modules; Yosys links
  them to the LEF/LIB macros of the same name.
- `flow/run.sh` reads all `rtl/**/*.v` automatically, plus PicoRV32.
- Always pass `-noabc` to Yosys `synth` for this design or set
  `ABC_SCRIPT`; the default `synth` ABC pass stalls on the tile.
- `gen_platform.py` had an extra closing brace in the SRAM Liberty output
  (`OUT_TIMING`), which made OpenROAD reject the macro LIB; it is fixed
  and the platform files were regenerated.

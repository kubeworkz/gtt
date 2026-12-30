# ASAP5 placeholder platform for OpenROAD

## What the public ASAP5 PDK actually contains

The cloned `pdk/asap5` repo (`asap5PDK_r0p4`, commit 97962f3) ships only:

- Cadence OA layout/schematic databases for 4 standard cells
  (`INVx1`, `NAND2xp5`, `NOR2xp33`, `DFFHQNx1`, suffix `_ASAP5_65t_R`) and
  2 SRAM bitcells,
- HSPICE transistor models (`models/hspice/...`),
- Calibre rule/deck skeletons and docs.

It has **no LEF, no Liberty, no GDS, no Calibre DRC/LVS decks, and no
place-and-route abstracts**. So no open RTL-to-GDS flow can use the OA database
directly.

## What is here

`flow/tools/gen_platform.py` generates clean-room placeholder abstracts from
published ASAP5 numbers (16 nm gate, 40 nm CGP, 5 nm node, 0.70 V supply).
All shapes are on the routing grid (DBU 1000, M1-M5 pitch 0.064 um, M6 pitch
0.096 um, width 0.032 um / 0.048 um, cut 0.016 um / 0.008 um, pin 0.128 um,
site `asap5_sc` 0.256 x 0.896 um, rail height 0.064 um):

| File | Contents |
| --- | --- |
| `lef/asap5_tech.lef` | 6 routing layers M1-M6, cut layers V1-V5, 5 default vias, site `asap5_sc` |
| `lef/asap5_cells.lef` | 16 synthetic cells: INV, BUFx2, NAND2, NOR2, AND2, OR2, XOR2, XNOR2, MUX2, AOI21, OAI21, DFF, TIEHI, TIELO, FILLx1/x2 |
| `lib/asap5_cells_tt.lib` | NLDM timing, area and capacitance for those cells (TT, 25 C, 0.70 V) |
| `macros/lef/asap5_sram_macros.lef` | Block macros `sram_1024x32` (22 x 22 um), `sram_512x32` (16 x 22 um), `sram_64x16_1w1r` (12 x 12 um), `sram_64x32_1w5r` (12 x 46 um), and estimated predictive TILE=64 macros `sram_4096x32_nr` (96 x 96 um) and `sram_dst_4096x32` (150 x 150 um) |
| `macros/lib/asap5_sram_tt.lib` | Liberty models for those macros (setup/hold for sync macros and write pins, combinational arcs for async-read macros) |
| `gds/asap5_sram_macros.gds` | Estimated macro GDS view with the same outline, pin, rail and obstruction shapes as the macro LEF, built by `flow/tools/gen_asap5_macros_gds.py` |

The SRAM macro names and ports match the RTL black boxes in `rtl/macros/`:

- `sram_1024x32` / `sram_512x32`: `clk, en, we, addr[..], wdata[31:0], rdata[31:0]`
- `sram_64x16_1w1r`: `clk, wen, waddr[5:0], wdata[15:0], raddr[5:0], rdata[15:0]` (async read)
- `sram_64x32_1w5r`: `clk, wen, waddr[5:0], wdata[31:0], raddr0..4[5:0], rdata0..4[31:0]` (async read)
- `sram_4096x32_nr`: `clk, wen, waddr[11:0], wdata[31:0], raddr[191:0], rdata[511:0]` (16 read ports, async read)
- `sram_dst_4096x32`: `clk, fpu_we, fpu_widx[11:0], fpu_wdata[31:0], sfpu_we, sfpu_wbase[11:0], sfpu_wdata[2047:0], raddr0..3[11:0], rdata0..3[31:0], sfpu_rbase[11:0], sfpu_rdata[2047:0]` (wide SFPU port and 4 single read ports, async read)

**These files are placeholders.** Cell sizes, delays and macro sizes are not
extracted from the ASAP5 OA library. Use them to bring up and benchmark the
flow, never for sign-off or tape-out.

## Usage

From the repo root (needs Docker with `openroad/orfs:latest`, which contains
Yosys 0.68 and OpenROAD 26Q4):

```bash
flow/run.sh demo                                      # smoke test: Yosys + OpenROAD on flow/demo/demo.v
CFG=flow/configs/tile8_mem.env flow/run.sh synth      # full 5-core reduced tile synthesis
CFG=flow/configs/tile8_phys_smoke.env flow/run.sh pnr # labeled small physical-topology route + GDS
CFG=flow/configs/tile64_phys_smoke.env flow/run.sh pnr # TILE=64 macro smoke route + GDS
flow/run.sh synth                                     # default tile synthesis
```

`flow/run.sh synth` puts every Verilog file under `rtl/` and
`third_party/picorv32/picorv32.v` into Yosys, maps to the placeholder cell
library, inserts TIE cells, writes `<OUT_DIR>/synth.v`. Black-box declarations
for the SRAM macros are added automatically when the RTL does not define them.
The `CFG=flow/configs/tile8_mem.env` configuration sets
`TILE=8, FPU_LANES=1, SFPU_LANES=1, MEM_MACRO=1`; it keeps the full 5-core,
2-router tile netlist (84,860 cells after synthesis).
The `CFG=flow/configs/tile8_phys_smoke.env` configuration is a separate,
clearly labeled small physical-topology top (`tile_phys_smoke`) with the three
tile SRAM macros and 429 cells. It is used to verify floorplan, pin/via
geometry, detailed routing and GDS generation; it is not the full tile netlist.

`flow/run.sh pnr` runs OpenROAD: floorplan, macro placement (optional
`MACRO_PLACE_TCL`, otherwise automatic bottom-left row of all block macros),
pin placement, global placement, detailed placement, optional CTS
(`DO_CTS=1`), optional fillers (`DO_FILL=1`), global route, TritonRoute
detailed route, timing/area/power reports, then `routed.def` and `routed.v`.
After that `flow/tools/def2gds.py` writes `final.gds` from `routed.def` and
the platform LEF files. It attaches the LEF pin, rail and obstruction shapes to
the standard-cell and SRAM macro cells, removes unused LEF cells, and writes a
GDS with one top cell, the LEF cell and macro shapes, the `VIA_*` cells and
the routing shapes.

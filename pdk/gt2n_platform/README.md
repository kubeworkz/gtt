# GT2N-derived 2 nm estimated predictive platform (prototype only)

**WARNING: This is 2 nm ESTIMATED PREDICTIVE DATA derived from GT2N and
published SRAM model inputs. It is NOT foundry data. It is NOT a commercial
foundry PDK. It is NOT valid for sign-off, tape-out, or fabrication.**

This folder is a separate prototype platform. It does not replace or change
`pdk/asap5_platform` or `pdk/asap7_platform`. Those folders are untouched.

## Why this folder exists

To test a small 2 nm-style physical flow, this folder holds selected GT2N
standard-cell views copied from the GT2N platform inside the
`openroad/orfs:latest` Docker image
(`/OpenROAD-flow-scripts/flow/platforms/gt2n`), plus estimated predictive
SRAM macro views for the six tile macros. GT2N is a
predictive academic 2 nm GAAFET process with a backside power delivery network
(BSPDN). It is not a commercial foundry 2 nm process.

The original GT2N PDK is from https://github.com/azadnaeemi/GT2N
(BSD-3-Clause). The ORFS platform also includes local Vt implant layers and a
tap-cell split. Keep the upstream license and attribution with any copy.

## Contents

| Path | What it is |
| --- | --- |
| `lef/gt2_tech.lef` | 2 nm predictive GT2N technology LEF (M0-M13, BPR/BM1/BM2 and cut layers). |
| `lef/gt2_6t_w31_lvt.lef` | 2 nm predictive GT2N standard-cell LEF for the `w31_lvt` flavor, 72 cells, site `gt2_6t` (0.042 x 0.144 um). |
| `lib/gt2_6t_w31_lvt_tt_0p7v25c.lib` | 2 nm predictive GT2N Liberty file for `w31_lvt`, TT, 0.7 V, 25 C. |
| `gds/gt2_6t_std_cells_w31_lvt.gds` | 2 nm predictive GT2N standard-cell GDS for `w31_lvt`, 72 cells. |
| `macros/lef/gt2n_sram_macros_placeholder.lef` | 2 nm estimated predictive SRAM macro LEF for `sram_1024x32`, `sram_512x32`, `sram_64x16_1w1r`, `sram_64x32_1w5r`, `sram_4096x32_nr` and `sram_dst_4096x32` (M4 signal pins, BPR power rails, M1/M2/M3 obstructions). |
| `macros/lib/gt2n_sram_macros_placeholder_tt.lib` | 2 nm estimated predictive SRAM macro Liberty models for those six macros (area and timing from published GT2N-based SRAM inputs, TT, 0.7 V, 25 C; not foundry data). |
| `gds/gt2n_sram_macros_placeholder.gds` | 2 nm estimated predictive SRAM macro GDS with six macro cells; shapes match the estimated macro LEF. |
| `LICENSE` | Upstream BSD-3-Clause license copied with the GT2N platform files. |
| `NOTICE_2NM_PLACEHOLDER.txt` | Short label that must stay with this folder (file name kept for existing scripts; text says estimated predictive data). |
| `MANIFEST.sha256` | SHA-256 checksums of the platform files, including the generated estimated predictive macro views. |

The standard-cell views are a selected single flavor (`w31_lvt`, TT corner)
of the GT2N platform. They are not the full multi-width/multi-Vt set.

The six SRAM macro views are **estimated predictive 2 nm views** generated
by `flow/tools/gen_gt2n_macros.py`. They are not extracted from GT2N, a
foundry, or an SRAM compiler. Their names and ports match the tile RTL macros
so the prototype flow can test the tile macros. Their size and timing come
from published GT2N-based 2 nm SRAM data and an open analytical RC model, not
from made-up numbers or foundry data:

- Bitcell area and shape: GT2N-based 2 nm 6T SRAM data in Wang et al.,
  "A Process-Aware Hybrid Si/IGO Monolithic-3D 6T SRAM with BEOL Pass-Gates
  for the 2 nm Node", arXiv:2608.22741 (2026), Figs. 1-2 and 13. The GT2N
  Si-HD bitcell is about 0.0172 um^2; the Si-HP cell is 84 nm x 224 nm. The
  model uses the Si-HD area with the Si-HP aspect ratio.
- Bitline and wordline RC: 281 ohm/cell and 42 aF/cell (bitline), 308 ohm/cell
  and 143 aF/cell (wordline), Si-HD values in Fig. 13.
- Logic delay: GT2N `gt2_6t_inv_x1_w31_lvt` Liberty table (FO4 about 7.2 ps,
  input cap about 1.88 fF).
- Array model: 128-row folding, CACTI-style array efficiency (0.65 for large
  arrays, 0.40 for small arrays), 2 extra transistors per read port over the
  6T cell, Elmore RC timing, and setup/hold derived from FO4 and access time.

All macro numbers are estimates, not characterized silicon or foundry data.
The generated macro files on disk include the estimated predictive model
sizes and timing. The TILE=64 macros `sram_4096x32_nr` (256.788 x 85.680 um)
and `sram_dst_4096x32` (50.190 x 184.464 um) use M4 pins every second track so
the default via pad fits between pins. Run `flow/tools/gen_gt2n_macros.py` to
regenerate the views, then run `sha256sum -c MANIFEST.sha256` from this folder
after updating the macro checksums in `MANIFEST.sha256`.

The copied upstream view files stay byte-for-byte upstream. `MANIFEST.sha256`
also covers the generated estimated predictive macro views. This README,
`NOTICE_2NM_PLACEHOLDER.txt`, the GT2N config, top, flow scripts, and KLayout
tech file label the 2 nm data as estimated predictive data, not foundry data.

## Prototype flow configuration

The default `flow/run.sh` and the tile configurations still use
`pdk/asap5_platform`. The separate configuration
`flow/configs/gt2n_proto.env` uses this folder for a small top
`gt2n_proto_top` (`flow/phys_top/gt2n_proto_top.v`). The top instantiates
four of the six tile SRAM macros (five instances) and a small XOR logic cone:

```bash
CFG=flow/configs/gt2n_proto.env flow/run.sh pnr
CFG=flow/configs/gt2n_tile_smoke.env flow/run.sh pnr
CFG=flow/configs/gt2n_exp12macro.env flow/run.sh pnr
CFG=flow/configs/gt2n_tile64_phys_smoke.env flow/run.sh pnr
```

The second configuration, `flow/configs/gt2n_tile_smoke.env`, uses
`flow/phys_top/gt2n_tile_smoke.v`. It is a small reduced-tile block with a
reset state machine, address/data registers, and read/write control around the
same five SRAM macro instances. It tests flip-flops, the clock
tree, and real macro control pins before scaling to a larger tile.

The third configuration, `flow/configs/gt2n_exp12macro.env`, is a separate
experiment, not the larger tile target. It uses `flow/phys_top/gt2n_tile_large.v`,
a 12-macro block with the full tile macro mix (4 x `sram_1024x32`,
5 x `sram_512x32`, 2 x `sram_64x16_1w1r`, 1 x `sram_64x32_1w5r` = 12 macros)
around a reset state machine, address/data registers, and an accumulator.
It is not the full 5-core `tensix_tile` netlist. The larger GT2N tile target
is the full 5-core tile in `flow/configs/gt2n_tile8_mem.env`.

Output goes to `flow/out_gt2n_proto/`. OpenROAD reads the standard-cell and
estimated predictive macro LEF/Liberty views. `flow/tools/def2gds.py` copies
standard cell shapes from `gds/gt2_6t_std_cells_w31_lvt.gds` and SRAM macro
shapes from `gds/gt2n_sram_macros_placeholder.gds` into the DEF cells. For
GT2N it also adds one top-level BPR bridge strip per macro rail y band in the
GDS merge step (5 strips for proto/smoke, 6 for the 12-macro experiment).
Each strip joins a fixed macro BPR rail y band (bottom `vss` rail and top
`vdd` rail across the placed macros) to the existing BPR followpins on the
same row boundary, which use the same net. The KLayout technology file is
`flow/platforms/gt2n/gt2n_gds.lyt`.

Note: the macro views on disk are the regenerated six-macro estimated
predictive views. The small-run results below were produced with the earlier
macro models and have not been rerun; rerun new PnR, BPR, or DRC checks to get
updated numbers.

The GT2N OpenROAD branch also sources `flow/platforms/gt2n/global_connect.tcl`,
`tapcell.tcl`, and `pdn.tcl`. It inserts `gt2_6t_tapbspdn_w31_lvt` tap/endcap
cells and builds a simple backside grid with BPR followpins and BM1/BM2
stripes. It runs `global_connect` again after CTS and filler placement, so the
`vdd`/`vss` SPECIALNETS cover all instance power pins (CTS buffers, fillers,
and tap/endcap cells) through wildcard connections.

Observed prototype run: synthesis produced 267 GT2N standard cells (6
`gt2_6t_inv_x1_w31_lvt`, 218 `gt2_6t_xnor2_x1_w31_lvt`, 38
`gt2_6t_xor2_x1_w31_lvt`; standard-cell area 10.911 um^2) plus five macro
instances. Detailed route finished with 0 violations, 3,363 vias and 4,024 um
wire. `final.gds` has one top cell `gt2n_proto_top`, 18 cells, 38 layers and
size 27.06 x 27.06 um. It includes four of the six macro masters (five
instances), 735 tap/endcap instances and 40,836 filler instances. The GDS merge adds 5
top-level BPR bridge strips, for 166 top-level BPR shapes total. KLayout
geometry checks show that all 10 macro BPR rails (top `vdd` and bottom `vss`
for the 5 macros) overlap a top-level BPR grid shape, with no `vdd`/`vss`
rail overlap; the BPR grid connects through BV0 cuts to BM1 and through BV1
cuts to BM2. `flow/tools/check_gt2n_bpr.py` repeats the rail overlap and short
checks, and `flow/run.sh` runs it after every GT2N GDS merge.
 PR #34 KLayout DRC on this `final.gds` reports only 492
`SDCON.2` hits (489 `gt2n_proto_top`, 2 `gt2_6t_inv_x6_w31_lvt`, 1
`gt2_6t_buf_x4_w31_lvt:m0`); the bridge strips and SRAM macros add no hits. OpenROAD DRT still logs `DRT-0122` because TritonRoute skips backside
layers for frontside signal routing; the BPR pins are connected by the grid.

Observed reduced-tile run (`flow/out_gt2n_tile_smoke`): synthesis produced
648 cells (643 standard cells including 83 `gt2_6t_dffasync_x1_w31_lvt`, plus
5 macro instances; standard-cell area 31.643 um^2). Detailed route finished
with 0 violations, 6,452 vias and 5,224 um wire. `final.gds` has one top cell
`gt2n_tile_smoke`, 32 cells, 36 layers and size 29.716 x 29.716 um; it has 5
macro instances, 1,000 tap/endcap instances and 57,872 filler instances. The
BPR check passed with 5 macros, 10 rails, 184 top-level BPR shapes and 0
`vdd`/`vss` shorting shapes. PR #34 DRC reports only `SDCON.2`: 649 hits
total (642 `gt2n_tile_smoke`, 3 `gt2_6t_inv_x6_w31_lvt`, 2
`gt2_6t_inv_x8_w31_lvt:m0`, 1 `gt2_6t_inv_x10_w31_lvt`, 1
`gt2_6t_nor3_x1_w31_lvt`). No other rules fire and the SRAM macros add no hits.

Observed 12-macro experiment run (`flow/out_gt2n_tile_large`, config
`flow/configs/gt2n_exp12macro.env`): synthesis produced
990 cells (978 standard cells including 99 `gt2_6t_dffasync_x1_w31_lvt`, plus
12 macro instances; standard-cell area 46.346 um^2). Detailed route finished
with 0 violations, 10,706 vias and 15,694 um wire; core area 2,544.394 um^2
and final design area 2,110 um^2 at 83% utilization. `final.gds` has one top
cell `gt2n_tile_large`, 30 cells and size 54.5175 x 54.5175 um; it has 12
macro instances, 840 endcaps, 3,315 tapcells and 304,371 filler instances.
The GDS merge added 6 top-level BPR bridge strips. The BPR check passed with
12 macros, 24 rails, 427 top-level BPR shapes and 0 `vdd`/`vss` shorting
shapes. PR #34 DRC reports only `SDCON.2`: 1,221 hits total (1,210
`gt2n_tile_large`, 5 `gt2_6t_inv_x12_w31_lvt:r0`, 3
`gt2_6t_inv_x10_w31_lvt`, 1 `gt2_6t_buf_x4_w31_lvt:m90`, 1
`gt2_6t_ao21_x1_w31_lvt:r0`, 1 `gt2_6t_inv_x12_w31_lvt:m90`). No other rules
fire and the SRAM macros add no hits.

The larger GT2N tile target is the full 5-core tile configuration
(`flow/configs/gt2n_tile8_mem.env`). It synthesized to 128,861 cells and
12 macros, but PnR was stopped during detailed route at 40% with 13,774
violations and about 4.1 GB container memory. It has no final GDS, BPR
check, or DRC result.

Observed TILE=64 macro smoke run (`flow/out_gt2n_tile64_phys_smoke`, config
`flow/configs/gt2n_tile64_phys_smoke.env`): the small `tile64_phys_smoke` top
with 2 x `sram_4096x32_nr` and 1 x `sram_dst_4096x32` placed all 3 macros,
finished detailed route with 0 violations (`FLOW_DETAILED_ROUTE=1`), and
wrote one-top-cell `final.gds`. The BPR check passed with 3 macro instances,
6 rails (3 vdd, 3 vss), 2272 top-level BPR shapes and 0 shorting shapes.

## PR #34 DRC check

Run the PR #34 GT2N front-end DRC deck on a GT2N `final.gds` with one
command:

```bash
flow/run_gt2n_drc.sh                                  # flow/out_gt2n_tile8/final.gds
flow/run_gt2n_drc.sh flow/out_gt2n_tile_smoke/final.gds
```

The script downloads the deck and KLayout 0.30.13 into a temp folder, runs
the deck, copies the report to `<gds dir>/pr34_drc.lyrdb`, and prints the
hits per rule. All 2 nm GT2N data in this folder is estimated predictive data,
not foundry data, and is not valid for sign-off, tape-out, or fabrication.
The deck is not the
official ICV deck. It checks front-end rules only; it does not check M2-M13
signal routing, most backside grid layers, connectivity, LVS, antenna, or
density.

## Current limits

- All 2 nm data here is estimated predictive data for a research prototype.
  It is not foundry data and is not valid for sign-off, tape-out, or
  fabrication. The SRAM macro views are model estimates, not measured or
  characterized silicon.
- The SRAM macro views are estimated predictive models for the tile macro
  names and ports. They are not real GT2N SRAM macros and do not come from an
  SRAM compiler. Their M4 signal pins and BPR power rails are model geometry.
- The prototype includes tap/endcap cells and a simple BPR/BM1/BM2 backside
  grid. The macro BPR rail connection is made by simple top-level BPR bridge
  strips in `def2gds.py`, not by a full foundry BSPDN or macro-specific PDN
  grid.
- This folder is used by `flow/configs/gt2n_proto.env`, `flow/configs/gt2n_tile_smoke.env`, the separate 12-macro experiment `flow/configs/gt2n_exp12macro.env`, and the full-tile target `flow/configs/gt2n_tile8_mem.env`.

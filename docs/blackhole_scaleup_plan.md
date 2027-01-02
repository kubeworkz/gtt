# Plan: scale the clean-room tile model toward a full Blackhole-style chip

This plan is for the clean-room, scaled Tensix-style model in this repo. It is
not Tenstorrent RTL, and it does not use Tenstorrent data. All ASAP5, ASAP7
and GT2N physical data here is placeholder or estimated predictive data. It is
not foundry data and is not valid for sign-off, tape-out or fabrication.

The goal is a larger and more complete clean-room model, not a fabricable
Blackhole chip. A real chip needs real specifications, real RTL and a real
foundry PDK.

## 1. Gaps in the RTL

What the repo has now:

- One tile with 5 PicoRV32 cores, one matrix engine, one vector unit and two
  5-port NoC routers.
- TILE=32 tile size, 16 KiB of L1 in the chip tests, or 64 KiB in the
  scaled TILE=64 tile. An optional single-tile test, `tb_tile_l1big`,
  models the 1536 KiB Blackhole L1 size with one `sram_393216x32` macro
  (`L1_AW=19`, `-DL1_SINGLE_MACRO`). The optional chip test
  `tb_chip_l1big` uses the same 1536 KiB L1 on all tiles of a 2x2 grid
  and checks the L1 and 8 KiB D-scratch sizing. Default chip tests stay at
  16 KiB.
- A chip grid with Tensix tiles, simple DRAM and Ethernet endpoints, and up
  to 16 host models (`NHOSTS=16` gives four clusters of four on the 8x8
  cell grid). Each host models cache tags, valid bits and cache hits and
  misses, plus stored line data in the cache model. A clean-room
  RV64I+M core (`rv64_core.v`) is connected to the host cache hierarchy in
  `rv64_host.v` and tested by `tb_rv64_host`. Every `chip_top` host cell
  also has `rv64_core` attached; `host_core_run`=1 lets the core run
  through the caches, and `host_core_run`=0 keeps the external request
  port active for the existing chip tests. `tb_chip_rv64` tests 2 hosts
  running instructions on the 2x2 tile grid. The hosts are still not full
  RV64 systems (no privileged mode, interrupts or MMU).

What is missing for a Blackhole-style chip:

- More tile features: more memory ports, more matrix formats, and more of
  the real instruction and control set. The 1536 KiB L1 model is only in
  the optional single-tile test and the optional 2x2-grid chip test, not
  in the default chip tests.
- A fuller host: add privileged and system instructions, interrupts and
  an MMU, and make the RV64 core drive the chip hosts by default. Core
  attachment on every chip host and the 16 hosts in four clusters of four
  are done.
- More accurate DRAM, Ethernet and PCIe endpoints, and a real clock and reset
  structure for the whole chip.
- Fabricable SRAM macros. The current macros are behaviour models for
  simulation and black boxes for synthesis.

Work steps:

1. Pick the target chip size and tile count for the model. Record it in
   `docs/architecture.md`.
2. List the missing tile and host features in a table, with a priority for
   each.
3. Add the high-priority features one at a time, with a test for each.

## 2. Gaps in simulation

What the repo has now:

- Self-checking testbenches for one tile, a 2x2 tile grid and larger grids up
  to 16x16 cells (14x14 tiles).
- 4-bit NoC coordinates, which allow up to a 16x16 cell torus (14x14 tiles).
- A 14x10 tile grid (140 tiles, full Blackhole die tile count) on a 17x12
  cell torus with 5-bit X and 4-bit Y coordinates: `tb_chip_blackhole`.
  It also has 16 hosts in four clusters of four, checks cache reads and
  writes on all 16 hosts, and checks host request/response flits between
  hosts 0..7 and hosts 8..15. Its final PASS line prints only after the
  16-host checks pass: `PASS: tb_chip_blackhole all checks passed (113
  cycles after reset, 16 hosts)`.
- A many-to-many traffic test on the 8x8 cell grid (6x6 tiles): all 36 tiles
  send 2-flit packets to all 35 other tiles.
- A boot and reset test on the 8x8 cell grid (6x6 tiles and 16 hosts in four
  clusters of four): all tiles boot, all hosts use their caches, then a
  second reset checks state clears and all tiles reboot.
- A many-to-many traffic test on the 8x8 cell grid that also sends host
  request/response flits between all 16 hosts after the tile traffic.
- A regression script that runs all tests and checks the results.

Work steps:

1. Add a grid-size parameter to a testbench and run the largest grid that fits
   in memory and time. `tb_chip16x16` does this for 14x14 tiles (16x16 cells,
   the largest 4-bit grid). It passed on the server in 20m04s; it is slow for
   the default local regression.
2. Add a traffic test that sends packets between many tile pairs and checks
   for lost or reordered packets. Done: `tb_chip8x8_traffic` passes on the
   server in 8m53s (10825 cycles) for 36 tiles, 1260 packets and 2520 flits.
3. Add a simple boot and reset test for the whole grid. Done:
   `tb_chip8x8_boot` passes on the server for 36 tiles and 16 hosts in four
   clusters of four.
4. Add the new tests to `tools/run_tests.sh`.

## 3. Gaps in the physical flow

What the repo has now:

- A placeholder ASAP5 platform, plus ASAP7 placeholder and GT2N estimated
  predictive platforms. None is valid for sign-off.
- Synthesis of the full 5-core tile.
- Full tile PnR never finished: detailed placement or detailed route stopped
  on the full TILE=8 and TILE=64 netlists.
- A reduced-cell TILE=64 block-macro route finished with 0 DRC violations on
  the ASAP5 placeholder platform. No GDS merge for that block-macro run.
- Small smoke tests place, route and write GDS.

What is missing:

- A real PDK with complete LEF, Liberty and GDS views and DRC/LVS decks.
- A flow that finishes a full tile, then many tiles, then the chip top level.
- A chip floorplan, top-level NoC routing, clock tree, power grid and IO.
- Enough compute for multi-tile and full-chip runs.

Work steps:

1. Keep the block-level flow. Finish the reduced-cell TILE=64 route through
   GDS merge by adding block macro shapes to `def2gds.py`.
2. Improve the full-tile floorplan and macro placement, and try the full tile
   on a larger x86 machine.
3. Split the tile into blocks and route each block. Join the blocks at the top
   level.
4. Try a small multi-tile block, then grow the tile count.
5. Only use a real PDK for sign-off data. Until then, label all results as
   placeholder or estimated predictive data.

## 4. What we can do now, ranked

Ranked from easiest and most useful to hardest.

| Rank | Task | Area | Why it is ranked here |
| --- | --- | --- | --- |
| 1 | Simulate a larger grid (done: 14x14 tiles on 16x16 cells, with sizing checks) | Simulation | The largest 4-bit grid measured on the server: all checks passed in 20m04s. |
| 2 | Add a many-to-many traffic test on a large grid (done: 36 tiles, 1260 packets, 2520 flits, no loss or reorder) | Simulation | Uses the current tile and router RTL. Checks the NoC under load. |
| 3 | Finish GDS merge for the reduced-cell TILE=64 block-macro route | Physical flow | The route already has 0 DRC. The merge needs block macro shapes in `def2gds.py`. |
| 4 | Add a full-chip boot and reset test (done: 36 tiles and 16 hosts, boot/reset/reboot checks pass) | Simulation | Needs a small reset and boot model, but no new RTL blocks. |
| 5 | Add high-priority tile features (larger L1, more formats) | RTL | 1536 KiB L1 model is done in the optional `tb_tile_l1big` single-tile test; chip tests stay at 16 KiB. More formats still need RTL and tests. |
| 6 | Add more hosts and a fuller host model | RTL | Done in part: 16 hosts, real cache data, a tested RV64I+M core and `rv64_core` attached to every chip host (`host_core_run`, `tb_chip_rv64`). Still to do: privileged features, interrupts, an MMU and letting the core drive chip hosts by default. |
| 7 | Retry full-tile PnR on a larger x86 machine | Physical flow | Needs more memory and cores. Still uses placeholder data. |
| 8 | Route a small multi-tile block | Physical flow | Needs a new floorplan, top-level routing and more compute. |
| 9 | Full-chip physical design with a real PDK | Physical flow | Needs a real PDK, real macro views, foundry decks and much more compute. |

Do items 1 to 4 first. They need no new PDK and no large compute. Item 9 is
blocked until a real PDK and foundry data are available.

#!/usr/bin/env python3
"""DEF -> GDS for the placeholder platforms (klayout pya).

Platform selection:
  --platform-type  asap5 (default), asap7, or gt2n
  --platform-dir   platform folder with lef/, lib/, macros/ and gds/
  (defaults come from PLATFORM_TYPE / PLATFORM_DIR, else asap5 defaults)

All LEF, KLayout tech and GDS paths are derived from these options. There are
no hardcoded fallback paths. Liberty is read by OpenROAD (flow/openroad.tcl)
from the same PLATFORM_DIR / PLATFORM_TYPE; def2gds does not read Liberty.

asap5 (default):
  Read the DEF with the ASAP5 placeholder tech/cell/macro LEFs. Then re-read
  the LEF files with skip_duplicate_macros=True to attach the synthetic pin,
  rail and obstruction shapes to the standard-cell and SRAM macro cells.

asap7 (7 nm ASAP7-derived placeholder prototype):
  Read the DEF with the ASAP7 tech/cell/macro LEFs. Then copy the standard-cell
  shapes from the platform cell GDS and the SRAM macro shapes from the platform
  placeholder macro GDS into the cells used by the DEF. This is 7 nm
  placeholder data and is not valid for ASAP5 sign-off.

gt2n (2 nm GT2N-derived placeholder prototype):
  Read the DEF with the GT2N tech/cell/macro LEFs. Then copy the standard-cell
  shapes from the platform GT2N cell GDS and the placeholder SRAM macro shapes
  from the platform macro GDS into the cells used by the DEF. This is 2 nm
  placeholder data and is not valid for sign-off or tape-out.

All modes keep only cells used under the top cell and write one top cell.
"""
import argparse
import os
import sys
from pathlib import Path

import pya

FLOW_DIR = Path(__file__).resolve().parents[1]
ROOT = FLOW_DIR.parent

ASAP7_TECH_LEF_NAME = "asap7_tech_1x_201209.lef"
ASAP7_CELL_LEF_NAME = "asap7sc7p5t_28_R_1x_220121a.lef"
ASAP7_MACRO_LEF_NAME = "asap7_sram_macros_placeholder.lef"
ASAP7_GDS_NAME = "asap7sc7p5t_28_R_220121a.gds"
ASAP7_MACRO_GDS_NAME = "asap7_sram_macros_placeholder.gds"

ASAP5_TECH_LEF_NAME = "asap5_tech.lef"
ASAP5_CELL_LEF_NAME = "asap5_cells.lef"
ASAP5_MACRO_LEF_NAME = "asap5_sram_macros.lef"

GT2N_TECH_LEF_NAME = "gt2_tech.lef"
GT2N_CELL_LEF_NAME = "gt2_6t_w31_lvt.lef"
GT2N_MACRO_LEF_NAME = "gt2n_sram_macros_placeholder.lef"
GT2N_GDS_NAME = "gt2_6t_std_cells_w31_lvt.gds"
GT2N_MACRO_GDS_NAME = "gt2n_sram_macros_placeholder.gds"


def cell_shape_count(layout, cell):
    n = 0
    for li in layout.layer_indexes():
        for _ in cell.each_shape(li):
            n += 1
    return n


def copy_gds_shapes(ly, gds_libs):
    """Copy shapes (same layer/datatype) from GDS cell names into ly cells."""
    copied_shapes = 0
    copied_cells = 0
    for gds_lib in gds_libs:
        src_layout = pya.Layout()
        src_layout.read(str(gds_lib))
        for cell in list(ly.each_cell()):
            src = src_layout.cell(cell.name)
            if src is None:
                continue
            n = 0
            for src_li in src_layout.layer_indexes():
                info = src_layout.get_info(src_li)
                dst_li = ly.layer(info)
                for shape in src.shapes(src_li).each():
                    cell.shapes(dst_li).insert(shape)
                    n += 1
            if n:
                copied_cells += 1
                copied_shapes += n
    return copied_cells, copied_shapes


def connect_gt2n_macro_bpr_rails(ly, top):
    """Add top-level BPR strips that join fixed macro BPR rails to the grid.

    The placeholder SRAM BPR vdd/vss pins sit on the same row-boundary y bands
    as the top-level BPR followpins, but cut_rows leaves those followpins only
    in the free row area. Each strip spans from the leftmost macro rail on that
    y band to the rightmost existing BPR followpin on the same band. Both use
    the same row-rail net (bottom rail vss, top rail vdd).
    """
    bpr_li = ly.find_layer(pya.LayerInfo(8, 0))
    if bpr_li is None:
        raise RuntimeError("GT2N BPR layer 8/0 is missing")
    grid_boxes = []
    for shape in top.shapes(bpr_li).each():
        b = shape.bbox()
        grid_boxes.append((b.left, b.bottom, b.right, b.top))
    if not grid_boxes:
        raise RuntimeError("GT2N top-level BPR followpins are missing")

    macro_boxes = []
    for inst in top.each_inst():
        cell = inst.cell
        if not cell.name.startswith("sram_"):
            continue
        for shape in cell.shapes(bpr_li).each():
            b = shape.bbox().transformed(inst.trans)
            macro_boxes.append((b.left, b.bottom, b.right, b.top))
    if not macro_boxes:
        raise RuntimeError("GT2N placeholder macro BPR rails are missing")

    def same_y(a, b):
        return not (a[3] <= b[1] or b[3] <= a[1])

    groups = {}
    for box in macro_boxes:
        # Match exact rail y bounds; all macro rails use the same 0.032 um width.
        groups.setdefault((box[1], box[3]), []).append(box)

    added = []
    for (y0, y1), rboxes in sorted(groups.items()):
        gboxes = [g for g in grid_boxes
                  if same_y((0, y0, 0, y1), (0, g[1], 0, g[3]))]
        if not gboxes:
            raise RuntimeError(
                f"no GT2N BPR followpin on macro rail y band {y0}..{y1}")
        boxes = rboxes + gboxes
        x0 = min(b[0] for b in boxes)
        x1 = max(b[2] for b in boxes)
        top.shapes(bpr_li).insert(pya.Box(x0, y0, x1, y1))
        added.append((x0, y0, x1, y1))
    return added


def fail_missing(label, path):
    if not Path(path).is_file():
        print(f"ERROR: missing {label}: {path}", file=sys.stderr)
        return True
    return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--in-def", required=True)
    ap.add_argument("--out-file", required=True)
    ap.add_argument("--platform-type",
                    default=os.environ.get("PLATFORM_TYPE", "asap5"))
    ap.add_argument("--platform-dir",
                    default=os.environ.get("PLATFORM_DIR", "pdk/asap5_platform"))
    args = ap.parse_args()

    ptype = args.platform_type
    pdir = Path(args.platform_dir)
    if not pdir.is_absolute():
        pdir = ROOT / pdir
    pdir = pdir.resolve()
    tech_file = FLOW_DIR / "platforms" / ptype / f"{ptype}_gds.lyt"

    gds_libs = []
    if ptype == "gt2n":
        lefs = [
            pdir / "lef" / GT2N_TECH_LEF_NAME,
            pdir / "lef" / GT2N_CELL_LEF_NAME,
            pdir / "macros" / "lef" / GT2N_MACRO_LEF_NAME,
        ]
        gds_libs = [
            pdir / "gds" / GT2N_GDS_NAME,
            pdir / "gds" / GT2N_MACRO_GDS_NAME,
        ]
        dbu = 0.0005
        print("2 nm PLACEHOLDER DATA: GT2N-derived prototype GDS merge "
              "(NOT valid for sign-off or tape-out)")
    elif ptype == "asap7":
        lefs = [
            pdir / "lef" / ASAP7_TECH_LEF_NAME,
            pdir / "lef" / ASAP7_CELL_LEF_NAME,
            pdir / "macros" / "lef" / ASAP7_MACRO_LEF_NAME,
        ]
        macro_lef = lefs[2]
        gds_libs = [
            pdir / "gds" / ASAP7_GDS_NAME,
            pdir / "gds" / ASAP7_MACRO_GDS_NAME,
        ]
        dbu = 0.00025
        print("7 nm PLACEHOLDER DATA: ASAP7-derived prototype GDS merge "
              "(NOT valid for ASAP5 sign-off)")
    elif ptype == "asap5":
        tech_lef = pdir / "lef" / ASAP5_TECH_LEF_NAME
        cell_lef = pdir / "lef" / ASAP5_CELL_LEF_NAME
        macro_lef = pdir / "macros" / "lef" / ASAP5_MACRO_LEF_NAME
        lefs = [tech_lef, cell_lef, macro_lef]
        dbu = 0.001
    else:
        print(f"ERROR: unsupported platform type: {ptype}", file=sys.stderr)
        return 1

    print(f"platform type: {ptype}; platform dir: {pdir}")
    print(f"tech file: {tech_file}")
    for lef in lefs:
        print(f"LEF: {lef}")
    for lib in gds_libs:
        print(f"GDS library: {lib}")

    missing = False
    missing |= fail_missing("tech file", tech_file)
    for lef in lefs:
        missing |= fail_missing("LEF file", lef)
    for lib in gds_libs:
        missing |= fail_missing("GDS library", lib)
    if missing:
        return 1

    tech = pya.Technology()
    tech.load(str(tech_file))
    opt = tech.load_layout_options
    opt.lefdef_config.lef_files = [str(p) for p in lefs]
    ly = pya.Layout()
    ly.dbu = dbu
    ly.read(args.in_def, opt)
    top = ly.top_cell()
    print(f"after DEF: top cell: {top.name if top else None}; "
          f"cells: {sum(1 for _ in ly.each_cell())}")
    if top is None:
        print("ERROR: no top cell in DEF", file=sys.stderr)
        return 1

    if ptype in ("asap7", "gt2n"):
        copied_cells, copied_shapes = copy_gds_shapes(ly, gds_libs)
        print(f"after GDS copy: copied cells: {copied_cells}; "
              f"copied shapes: {copied_shapes}; "
              f"cells: {sum(1 for _ in ly.each_cell())}")
        missing_cells = []
        for cell in ly.each_cell():
            if cell.cell_index() == top.cell_index():
                continue
            if cell_shape_count(ly, cell) == 0:
                missing_cells.append(cell.name)
        if copied_cells == 0 or copied_shapes == 0 or missing_cells:
            print(f"ERROR: GDS cell shapes missing: copied={copied_cells}/"
                  f"{copied_shapes}; empty cells={missing_cells[:10]}",
                  file=sys.stderr)
            return 1
        if ptype == "gt2n":
            bridges = connect_gt2n_macro_bpr_rails(ly, top)
            print(f"after macro BPR bridges: added {len(bridges)} "
                  f"top-level BPR strips")
            for x0, y0, x1, y1 in bridges:
                print(f"  BPR bridge ({x0:g},{y0:g})-({x1:g},{y1:g}) dbu")
    else:
        cell_shapes = cell_shape_count(ly, ly.cell("INVx1_ASAP5_65t_R"))
        print(f"after DEF: INVx1 shapes: {cell_shapes}")

        # Attach LEF geometry to the cells created by the DEF read. The LEF
        # reader skips duplicate macro names; the existing cells keep their
        # placement references and gain the pin/rail/obstruction shapes.
        opt2 = tech.load_layout_options
        opt2.lefdef_config.lef_files = [str(cell_lef), str(macro_lef)]
        opt2.lefdef_config.skip_duplicate_macros = True
        ly.read(str(tech_lef), opt2)

        cell_shapes = cell_shape_count(ly, ly.cell("INVx1_ASAP5_65t_R"))
        macro_names = ["sram_1024x32", "sram_512x32", "sram_64x16_1w1r",
                       "sram_64x32_1w5r", "sram_4096x32_nr",
                       "sram_dst_4096x32"]
        macro_counts = {}
        for mn in macro_names:
            cell = ly.cell(mn)
            if cell is not None:
                macro_counts[mn] = cell_shape_count(ly, cell)
        print(f"after LEF: cells: {sum(1 for _ in ly.each_cell())}; "
              f"INVx1 shapes: {cell_shapes}; macros: {macro_counts}")
        if cell_shapes == 0 or not macro_counts or any(
                v == 0 for v in macro_counts.values()):
            print("ERROR: LEF cell/macro shapes were not attached",
                  file=sys.stderr)
            return 1

    # Remove LEF/GDS cells that are not used under the top cell so the GDS
    # has exactly one top cell.
    used = set()
    stack = [top.cell_index()]
    while stack:
        ci = stack.pop()
        if ci in used:
            continue
        used.add(ci)
        for inst in ly.cell(ci).each_inst():
            stack.append(inst.cell_index)
    for cell in list(ly.each_cell()):
        ci = cell.cell_index()
        if ci not in used:
            ly.delete_cell(ci)
    tops = list(ly.each_top_cell())
    print(f"after prune: cells: {sum(1 for _ in ly.each_cell())}; "
          f"top cells: {len(tops)} "
          f"({ly.cell(tops[0]).name if len(tops) == 1 else 'multiple'})")
    if len(tops) != 1 or tops[0] != top.cell_index():
        print("ERROR: GDS does not have exactly one top cell", file=sys.stderr)
        return 1

    ly.write(args.out_file, tech.save_layout_options)
    print(f"wrote {args.out_file}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

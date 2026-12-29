#!/usr/bin/env python3
"""Negative tests for flow/tools/check_gt2n_bpr.py.

Uses temporary GDS copies; does not change the input final.gds.
Run inside the ORFS image:
  /opt/orfs-python/bin/python3 flow/tools/test_check_gt2n_bpr.py
"""
import subprocess
import sys
import tempfile
from pathlib import Path

import pya

DEFAULT_GDS = "flow/out_gt2n_proto/final.gds"
CHECK = Path(__file__).resolve().with_name("check_gt2n_bpr.py")


def run_check(gds_path):
    return subprocess.run(
        [sys.executable, str(CHECK), str(gds_path)],
        capture_output=True, text=True
    )


def main():
    src = Path(sys.argv[1] if len(sys.argv) > 1 else DEFAULT_GDS)
    if not src.is_file():
        print("ERROR: missing input GDS: %s" % src, file=sys.stderr)
        return 1

    ly = pya.Layout()
    ly.read(str(src))
    top = ly.top_cell()
    bpr_li = ly.find_layer(pya.LayerInfo(8, 0))
    if top is None or bpr_li is None:
        print("ERROR: missing top cell or BPR layer", file=sys.stderr)
        return 1

    macro_rails = []
    for inst in top.each_inst():
        if not inst.cell.name.startswith("sram_"):
            continue
        boxes = [shape.bbox().transformed(inst.trans)
                 for shape in inst.cell.shapes(bpr_li).each()]
        boxes.sort(key=lambda b: (b.bottom, b.top, b.left))
        if len(boxes) == 2:
            macro_rails.append((boxes[0], boxes[1]))
            break
    if not macro_rails:
        print("ERROR: no macro with 2 BPR rails found", file=sys.stderr)
        return 1
    vss_rail, vdd_rail = macro_rails[0]

    with tempfile.TemporaryDirectory() as tmp:
        # 1. Remove every top-level BPR shape that overlaps one macro rail.
        bad_rail = Path(tmp) / "bad_rail.gds"
        ly_rail = pya.Layout()
        ly_rail.read(str(src))
        top_r = ly_rail.top_cell()
        bpr_r = ly_rail.find_layer(pya.LayerInfo(8, 0))
        shapes_r = top_r.shapes(bpr_r)
        for shape in list(shapes_r.each()):
            b = shape.bbox()
            if not (b.right <= vss_rail.left or b.left >= vss_rail.right or
                    b.top <= vss_rail.bottom or b.bottom >= vss_rail.top):
                shapes_r.erase(shape)
        ly_rail.write(str(bad_rail))
        res_rail = run_check(bad_rail)
        rail_ok = (res_rail.returncode == 1 and
                   "no top-level BPR overlap" in res_rail.stdout)
        print("negative rail-overlap test:", "PASS" if rail_ok else "FAIL")

        # 2. Add one top-level BPR shape touching both vdd and vss rails.
        bad_short = Path(tmp) / "bad_short.gds"
        ly_short = pya.Layout()
        ly_short.read(str(src))
        top_s = ly_short.top_cell()
        bpr_s = ly_short.find_layer(pya.LayerInfo(8, 0))
        top_s.shapes(bpr_s).insert(pya.Box(
            min(vdd_rail.left, vss_rail.left),
            min(vdd_rail.bottom, vss_rail.bottom),
            max(vdd_rail.right, vss_rail.right),
            max(vdd_rail.top, vss_rail.top)))
        ly_short.write(str(bad_short))
        res_short = run_check(bad_short)
        short_ok = (res_short.returncode == 1 and
                    "touches vdd and vss" in res_short.stdout)
        print("negative vdd/vss short test:", "PASS" if short_ok else "FAIL")

    if rail_ok and short_ok:
        print("RESULT: PASS")
        return 0
    print(res_rail.stdout)
    print(res_short.stdout)
    print("RESULT: FAIL")
    return 1


if __name__ == "__main__":
    sys.exit(main())

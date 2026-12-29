#!/usr/bin/env python3
"""Check GT2N placeholder macro BPR rail connections in final.gds.

2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT valid for sign-off,
tape-out, or fabrication.

Checks:
1. Every placeholder SRAM macro has a top vdd BPR rail and a bottom vss rail.
2. Every macro rail overlaps at least one top-level BPR grid/bridge shape.
3. No top-level BPR shape overlaps both a vdd and a vss macro rail.
"""
import sys
from pathlib import Path

import pya

DEFAULT_GDS = "flow/out_gt2n_proto/final.gds"


def check(gds_path):
    path = Path(gds_path)
    if not path.is_file():
        print("ERROR: missing GDS file: %s" % path, file=sys.stderr)
        return 1

    ly = pya.Layout()
    ly.read(str(path))
    top = ly.top_cell()
    if top is None:
        print("ERROR: no top cell in %s" % path, file=sys.stderr)
        return 1

    bpr_li = ly.find_layer(pya.LayerInfo(8, 0))
    if bpr_li is None:
        print("ERROR: GT2N BPR layer 8/0 is missing", file=sys.stderr)
        return 1

    top_shapes = list(top.shapes(bpr_li).each())
    top_bpr = pya.Region(top.shapes(bpr_li))
    if not top_shapes:
        print("ERROR: no top-level BPR shapes in %s" % path, file=sys.stderr)
        return 1

    vdd_regs = []
    vss_regs = []
    failures = []
    macro_count = 0

    for inst in top.each_inst():
        if not inst.cell.name.startswith("sram_"):
            continue
        macro_count += 1
        label = "%s#%d" % (inst.cell.name, macro_count)
        boxes = [shape.bbox().transformed(inst.trans)
                 for shape in inst.cell.shapes(bpr_li).each()]
        boxes.sort(key=lambda b: (b.bottom, b.top, b.left))
        if len(boxes) != 2:
            failures.append("%s: expected 2 BPR rails, got %d" %
                            (label, len(boxes)))
            continue

        bot, toprail = boxes[0], boxes[1]
        vss_regs.append((label, pya.Region(bot)))
        vdd_regs.append((label, pya.Region(toprail)))
        for rail_name, box in (("vss", bot), ("vdd", toprail)):
            overlap = (pya.Region(box) & top_bpr).area()
            if overlap <= 0:
                failures.append(
                    "%s %s rail box=(%d,%d,%d,%d): no top-level BPR overlap" %
                    (label, rail_name, box.left, box.bottom, box.right,
                     box.top))

    if macro_count == 0:
        failures.append("no sram_* macro instances found")

    shorts = 0
    for shape in top_shapes:
        box = shape.bbox()
        reg = pya.Region(box)
        hits_vdd = any((reg & rail).area() > 0 for _, rail in vdd_regs)
        hits_vss = any((reg & rail).area() > 0 for _, rail in vss_regs)
        if hits_vdd and hits_vss:
            shorts += 1
            failures.append(
                "top-level BPR shape box=(%d,%d,%d,%d) touches vdd and vss" %
                (box.left, box.bottom, box.right, box.top))

    print("GT2N BPR check: %s" % path)
    print("  macro instances: %d" % macro_count)
    print("  macro rails: vdd=%d vss=%d" % (len(vdd_regs), len(vss_regs)))
    print("  top-level BPR shapes: %d" % len(top_shapes))
    print("  vdd/vss shorting shapes: %d" % shorts)
    for item in failures:
        print("  FAIL: %s" % item)
    if failures:
        print("RESULT: FAIL")
        return 1
    print("RESULT: PASS")
    return 0


def main():
    gds = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_GDS
    return check(gds)


if __name__ == "__main__":
    sys.exit(main())

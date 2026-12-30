#!/usr/bin/env python3
"""Build the estimated ASAP5 SRAM macro GDS view from the macro LEF.

Placeholder ASAP5 platform data only. These are synthetic macro views for the
clean-room flow; they are not extracted from the ASAP5 OA library and are not
valid for sign-off or tape-out.

Reads pdk/asap5_platform/macros/lef/asap5_sram_macros.lef and writes
pdk/asap5_platform/gds/asap5_sram_macros.gds with one cell per macro, its
outline, pins, power rails and obstructions on the ASAP5 GDS layer map.

Run: python flow/tools/gen_asap5_macros_gds.py
"""
from pathlib import Path

import pya

FLOW = Path(__file__).resolve().parents[1]
ROOT = FLOW.parent
PLAT = ROOT / "pdk" / "asap5_platform"
LEF_IN = PLAT / "macros" / "lef" / "asap5_sram_macros.lef"
GDS_OUT = PLAT / "gds" / "asap5_sram_macros.gds"

# ASAP5 GDS layer map from flow/platforms/asap5/asap5_gds.lyt.
LAYERS = {
    "M1": (11, 0), "M2": (13, 0), "M3": (15, 0),
    "M4": (17, 0), "M5": (19, 0), "M6": (21, 0),
    "V1": (12, 0), "V2": (14, 0), "V3": (16, 0),
    "V4": (18, 0), "V5": (20, 0),
}
OUTLINE_LAYER = (235, 0)
DBU = 0.001


def parse_lef(path):
    macros = []
    cur = None
    pin = None
    last_layer = None
    in_obs = False
    for raw in path.read_text().splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("MACRO "):
            cur = {"name": line.split()[1], "size": (0.0, 0.0),
                   "pins": [], "obs": []}
            pin = None
            in_obs = False
        elif cur is None:
            continue
        elif line.startswith("SIZE "):
            parts = line.replace(";", "").split()
            cur["size"] = (float(parts[1]), float(parts[3]))
        elif line.startswith("PIN "):
            pin = {"name": line.split()[1], "rects": []}
            cur["pins"].append(pin)
            in_obs = False
        elif line == "OBS":
            pin = None
            in_obs = True
        elif line.startswith("LAYER "):
            last_layer = line.split()[1]
        elif line.startswith("RECT ") and (pin is not None or in_obs):
            parts = line.replace(";", "").split()
            box = tuple(float(v) for v in parts[1:5])
            if in_obs:
                cur["obs"].append((last_layer, box))
            else:
                pin["rects"].append((last_layer, box))
        elif line.startswith("END ") and pin is not None:
            pin = None
        elif line == "END LIBRARY":
            break
        elif line.startswith("END ") and cur is not None:
            token = line.split()[1]
            if token == cur["name"]:
                macros.append(cur)
                cur = None
    return macros


def main():
    macros = parse_lef(LEF_IN)
    ly = pya.Layout()
    ly.dbu = DBU
    U = lambda v: int(round(v / DBU))

    def li(layer_spec):
        return ly.layer(pya.LayerInfo(layer_spec[0], layer_spec[1]))

    for m in macros:
        cell = ly.create_cell(m["name"])
        sx, sy = m["size"]
        cell.shapes(li(OUTLINE_LAYER)).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(li(OUTLINE_LAYER)).insert(
            pya.Text("ASAP5_PLACEHOLDER_" + m["name"],
                     pya.Trans(pya.Trans.R0, U(sx / 2.0), U(sy / 2.0))))
        for pin in m["pins"]:
            for layer, (x0, y0, x1, y1) in pin["rects"]:
                if layer not in LAYERS:
                    continue
                cell.shapes(li(LAYERS[layer])).insert(
                    pya.Box(U(x0), U(y0), U(x1), U(y1)))
        for layer, (x0, y0, x1, y1) in m["obs"]:
            if layer not in LAYERS:
                continue
            cell.shapes(li(LAYERS[layer])).insert(
                pya.Box(U(x0), U(y0), U(x1), U(y1)))
    GDS_OUT.parent.mkdir(parents=True, exist_ok=True)
    ly.write(str(GDS_OUT))
    print("wrote", GDS_OUT, "macros:", len(macros))


if __name__ == "__main__":
    main()

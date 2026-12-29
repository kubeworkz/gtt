#!/usr/bin/env python3
"""Generate 2 nm placeholder SRAM macro LEF/Liberty/GDS for pdk/gt2n_platform.

2 nm PLACEHOLDER DATA -- GT2N-derived prototype only.
These macro views are synthetic. They are NOT foundry views and are NOT valid
for sign-off, tape-out, or fabrication. They match the tile RTL macro names
and ports so the GT2N prototype flow can test the tile macros.

Run (inside openroad/orfs:latest):
  /opt/orfs-python/bin/python3 flow/tools/gen_gt2n_macros.py
"""
import math
from pathlib import Path

import pya

FLOW = Path(__file__).resolve().parents[1]
ROOT = FLOW.parent
PLAT = ROOT / "pdk" / "gt2n_platform"
LEF_OUT = PLAT / "macros" / "lef" / "gt2n_sram_macros_placeholder.lef"
LIB_OUT = PLAT / "macros" / "lib" / "gt2n_sram_macros_placeholder_tt.lib"
GDS_OUT = PLAT / "gds" / "gt2n_sram_macros_placeholder.gds"

# Layout in um. Synthetic 2 nm-scale placeholder sizes, on the GT2N site
# (0.042 x 0.144 um), M4 track (0.042 um) and row-height grids.
# Heights are odd multiples of 1.008 um so the top and bottom BPR rails sit on
# opposite row-boundary nets (bottom vss, top vdd).
SRAMS = [
    {"name": "sram_1024x32", "depth": 1024, "width": 32, "size": (4.032, 5.040),
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 10), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_512x32", "depth": 512, "width": 32, "size": (3.024, 5.040),
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 9), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_64x16_1w1r", "depth": 64, "width": 16, "size": (2.016, 3.024),
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 16), ("raddr", 6)],
     "outs": [("rdata", 16)], "read": "comb"},
    {"name": "sram_64x32_1w5r", "depth": 64, "width": 32, "size": (2.016, 13.104),
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 32),
             ("raddr0", 6), ("raddr1", 6), ("raddr2", 6), ("raddr3", 6), ("raddr4", 6)],
     "outs": [("rdata0", 32), ("rdata1", 32), ("rdata2", 32),
              ("rdata3", 32), ("rdata4", 32)],
     "read": "comb"},
]

LEF_HEADER = """# 2 nm PLACEHOLDER DATA -- SRAM macro LEF for the GT2N-derived prototype.
# NOT foundry data. NOT valid for sign-off, tape-out, or fabrication.
# Synthetic abstracts for the tile macro names and ports.
VERSION 5.8 ;
BUSBITCHARS "[]" ;
DIVIDERCHAR "/" ;

"""

LIB_HEADER = """/* 2 nm PLACEHOLDER DATA -- SRAM macro Liberty for the GT2N-derived prototype.
   NOT foundry data. NOT valid for sign-off, tape-out, or fabrication.
   Synthetic timing and area models for the tile macro names and ports. */
library (gt2n_sram_macros_placeholder_tt) {
  comment : "2 nm PLACEHOLDER SRAM macro library (GT2N-derived prototype; NOT for sign-off)";
  delay_model : table_lookup;
  time_unit : "1ps";
  voltage_unit : "1V";
  current_unit : "1mA";
  leakage_power_unit : "1uW";
  pulling_resistance_unit : "1ohm";
  capacitive_load_unit (1, pf);
  nom_process : 1;
  nom_temperature : 25;
  nom_voltage : 0.7;
  default_operating_conditions : 0p7v25c;
  voltage_map(vdd, 0.7);
  voltage_map(vss, 0.0);
  operating_conditions (0p7v25c) {
    process : 1;
    temperature : 25;
    voltage : 0.7;
  }
"""

BUS_DECL = """  type (bus{N}) {{
    base_type : array;
    data_type : bit;
    bit_width : {N};
    bit_from : {TOP};
    bit_to : 0;
    downto : true;
  }}
"""

LIB_TEMPLATES = """  lu_table_template (delay_template_2x2) {
    variable_1 : input_net_transition;
    variable_2 : total_output_net_capacitance;
    index_1 ("5, 100");
    index_2 ("0.001, 0.050");
  }
  lu_table_template (constraint_template_2x2) {
    variable_1 : related_pin_transition;
    variable_2 : constrained_pin_transition;
    index_1 ("5, 100");
    index_2 ("5, 100");
  }
"""

IN_CONSTRAINTS = """      timing () {
        related_pin : "clk";
        timing_type : setup_rising;
        rise_constraint (constraint_template_2x2) {
          values ("20, 26", "23, 29");
        }
        fall_constraint (constraint_template_2x2) {
          values ("20, 26", "23, 29");
        }
      }
      timing () {
        related_pin : "clk";
        timing_type : hold_rising;
        rise_constraint (constraint_template_2x2) {
          values ("5, 7", "6, 8");
        }
        fall_constraint (constraint_template_2x2) {
          values ("5, 7", "6, 8");
        }
      }"""

OUT_TIMING = """      timing () {{
        related_pin : "{rel}";
        timing_type : {ttype};
        cell_rise (delay_template_2x2) {{
          values ("{r0}, {r1}", "{r2}, {r3}");
        }}
        cell_fall (delay_template_2x2) {{
          values ("{f0}, {f1}", "{f2}, {f3}");
        }}
        rise_transition (delay_template_2x2) {{
          values ("18, 28", "21, 33");
        }}
        fall_transition (delay_template_2x2) {{
          values ("17, 27", "20, 32");
        }}
      }}"""


def fmt(x):
    return f"{x:.4f}"


def flat_pins(m):
    pins = []
    for nm, bits in m["ins"]:
        if bits == 1:
            pins.append((nm, "INPUT"))
        else:
            for i in range(bits):
                pins.append((f"{nm}[{i}]", "INPUT"))
    for nm, bits in m["outs"]:
        if bits == 1:
            pins.append((nm, "OUTPUT"))
        else:
            for i in range(bits):
                pins.append((f"{nm}[{i}]", "OUTPUT"))
    return pins


M4_PITCH = 0.042
PIN_LEN = 0.042
M4_PIN_HEIGHT = 0.021
M4_PIN_HALF = M4_PIN_HEIGHT / 2.0
PIN_MARGIN = 0.210


def spread_tracks(k0, k1, n):
    if n == 0:
        return []
    assert n <= (k1 - k0 + 1), "too many pins for available tracks"
    ks = []
    for i in range(n):
        k = int(round(k0 + (k1 - k0) * i / max(1, n - 1)))
        if ks and k <= ks[-1]:
            k = ks[-1] + 1
        assert k <= k1, "pin track overflow"
        ks.append(k)
    return ks


def pin_boxes(m):
    """Return (name, direction, layer, x0, y0, x1, y1) for each signal pin."""
    sx, sy = m["size"]
    pins = flat_pins(m)
    ins = [p for p, d in pins if d == "INPUT"]
    outs = [p for p, d in pins if d == "OUTPUT"]
    res = []
    ky0 = int(math.ceil(PIN_MARGIN / M4_PITCH))
    ky1 = int(math.floor((sy - PIN_MARGIN) / M4_PITCH))
    for pname, k in zip(ins, spread_tracks(ky0, ky1, len(ins))):
        y = M4_PITCH * k
        res.append((pname, "INPUT", "M4", 0.0, y - M4_PIN_HALF,
                    PIN_LEN, y + M4_PIN_HALF))
    for pname, k in zip(outs, spread_tracks(ky0, ky1, len(outs))):
        y = M4_PITCH * k
        res.append((pname, "OUTPUT", "M4", sx - PIN_LEN, y - M4_PIN_HALF,
                    sx, y + M4_PIN_HALF))
    return res


def gen_lef():
    out = [LEF_HEADER]
    for m in SRAMS:
        name = m["name"]
        sx, sy = m["size"]
        out.append(f"# 2 nm placeholder macro: {name}")
        out.append(f"MACRO {name}")
        out.append("  CLASS BLOCK ;")
        out.append(f"  FOREIGN {name} 0 0 ;")
        out.append("  ORIGIN 0 0 ;")
        out.append(f"  SIZE {fmt(sx)} BY {fmt(sy)} ;")
        out.append("  SYMMETRY X Y R90 ;")
        for pname, direction, layer, x0, y0, x1, y1 in pin_boxes(m):
            out.append(f"  PIN {pname}")
            out.append(f"    DIRECTION {direction} ;")
            out.append("    USE SIGNAL ;")
            out.append("    PORT")
            out.append(f"      LAYER {layer} ;")
            out.append(f"      RECT {fmt(x0)} {fmt(y0)} {fmt(x1)} {fmt(y1)} ;")
            out.append("    END")
            out.append(f"  END {pname}")
        out.append("  PIN vdd")
        out.append("    DIRECTION INOUT ;")
        out.append("    USE POWER ;")
        out.append("    PORT")
        out.append("      LAYER BPR ;")
        out.append(f"      RECT 0.0000 {fmt(sy - 0.016)} {fmt(sx)} {fmt(sy + 0.016)} ;")
        out.append("    END")
        out.append("  END vdd")
        out.append("  PIN vss")
        out.append("    DIRECTION INOUT ;")
        out.append("    USE GROUND ;")
        out.append("    PORT")
        out.append("      LAYER BPR ;")
        out.append(f"      RECT 0.0000 -0.0160 {fmt(sx)} 0.0160 ;")
        out.append("    END")
        out.append("  END vss")
        out.append("  OBS")
        out.append(f"    LAYER M1 ; RECT 0.0000 0.0000 {fmt(sx)} {fmt(sy)} ;")
        out.append(f"    LAYER M2 ; RECT 0.0000 0.0000 {fmt(sx)} {fmt(sy)} ;")
        out.append(f"    LAYER M3 ; RECT 0.0000 0.0000 {fmt(sx)} {fmt(sy)} ;")
        out.append("  END")
        out.append(f"END {name}")
        out.append("")
    out.append("END LIBRARY\n")
    LEF_OUT.parent.mkdir(parents=True, exist_ok=True)
    LEF_OUT.write_text("\n".join(out))


def gen_lib():
    out = [LIB_HEADER]
    widths = sorted({b for m in SRAMS for _, b in m["ins"] + m["outs"] if b > 1})
    for bw in widths:
        out.append(BUS_DECL.format(N=bw, TOP=bw - 1))
    out.append(LIB_TEMPLATES)
    for m in SRAMS:
        name = m["name"]
        sx, sy = m["size"]
        async_read = (m["read"] == "comb")
        out.append(f"  cell ({name}) {{")
        out.append(f"    area : {sx * sy:.3f};")
        out.append("    dont_use : true;")
        out.append("    dont_touch : true;")
        for nm, bits in m["ins"]:
            if bits == 1:
                if nm == "clk":
                    out.append("""    pin (clk) {
      direction : input;
      clock : true;
      capacitance : 0.003;
      max_transition : 200.0;
    }""")
                else:
                    setup = IN_CONSTRAINTS if not async_read or nm == "wen" else ""
                    out.append(f"""    pin ({nm}) {{
      direction : input;
      capacitance : 0.001;
      max_transition : 200.0;""" + setup + "\n    }")
            else:
                setup = IN_CONSTRAINTS if (not async_read or nm in ("waddr", "wdata")) else ""
                out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : input;
      capacitance : 0.001;
      max_transition : 200.0;""" + setup + "\n    }")
        for nm, bits in m["outs"]:
            if async_read:
                suffix = nm.replace("rdata", "")
                rel = "raddr" + suffix
                tb = OUT_TIMING.format(rel=rel, ttype="combinational",
                                       r0=30, r1=45, r2=33, r3=50,
                                       f0=28, f1=43, f2=31, f3=48)
            else:
                tb = OUT_TIMING.format(rel="clk", ttype="rising_edge",
                                       r0=60, r1=80, r2=65, r3=86,
                                       f0=57, f1=77, f2=62, f3=83)
            out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : output;
      max_capacitance : 0.050;
      max_transition : 200.0;""" + tb + "\n    }")
        out.append("  }")
    out.append("}\n")
    LIB_OUT.parent.mkdir(parents=True, exist_ok=True)
    LIB_OUT.write_text("\n".join(out))


def gen_gds():
    dbu = 0.0005
    ly = pya.Layout()
    ly.dbu = dbu
    U = lambda v: int(round(v / dbu))

    def li(layer, dt=0):
        return ly.layer(pya.LayerInfo(layer, dt))

    l_boundary = li(235, 250)
    l_m1 = li(25, 0)
    l_m2 = li(30, 0)
    l_m3 = li(35, 0)
    l_m4 = li(40, 0)
    l_m4_pin = li(40, 251)
    l_bpr = li(8, 0)
    l_bpr_pin = li(8, 251)

    for m in SRAMS:
        cell = ly.create_cell(m["name"])
        sx, sy = m["size"]
        # Cell boundary and placeholder label on the GT2N boundary layer.
        cell.shapes(l_boundary).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_boundary).insert(
            pya.Text("2NM_PLACEHOLDER_GT2N_" + m["name"],
                     pya.Trans(pya.Trans.R0, U(sx / 2.0), U(sy / 2.0))))
        # M1/M2/M3 obstructions, as in the LEF OBS.
        cell.shapes(l_m1).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_m2).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_m3).insert(pya.Box(0, 0, U(sx), U(sy)))
        # M4/M3 signal pins on the metal layer and the GT2N pin datatype.
        for _, _, _, x0, y0, x1, y1 in pin_boxes(m):
            box = pya.Box(U(x0), U(y0), U(x1), U(y1))
            cell.shapes(l_m4).insert(box)
            cell.shapes(l_m4_pin).insert(box)
        # BPR power rails: top vdd, bottom vss.
        for lyr in (l_bpr, l_bpr_pin):
            cell.shapes(lyr).insert(
                pya.Box(0, U(sy - 0.016), U(sx), U(sy + 0.016)))
            cell.shapes(lyr).insert(
                pya.Box(0, U(-0.016), U(sx), U(0.016)))

    GDS_OUT.parent.mkdir(parents=True, exist_ok=True)
    ly.write(str(GDS_OUT))


def main():
    gen_lef()
    gen_lib()
    gen_gds()
    print("wrote", LEF_OUT)
    print("wrote", LIB_OUT)
    print("wrote", GDS_OUT)


if __name__ == "__main__":
    main()

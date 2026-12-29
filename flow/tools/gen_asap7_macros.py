#!/usr/bin/env python3
"""Generate 7 nm placeholder SRAM macro LEF/Liberty/GDS for pdk/asap7_platform.

7 nm PLACEHOLDER DATA -- ASAP7-derived prototype only.
These macro views are synthetic. They are NOT ASAP5 views and are NOT valid
for ASAP5 sign-off, tape-out or fabrication. They match the tile RTL macro
names and ports so the ASAP7 prototype flow can test the tile macros.

Run (inside openroad/orfs:latest):
  /opt/orfs-python/bin/python3 flow/tools/gen_asap7_macros.py
"""
from pathlib import Path

import pya

FLOW = Path(__file__).resolve().parents[1]
ROOT = FLOW.parent
PLAT = ROOT / "pdk" / "asap7_platform"
LEF_OUT = PLAT / "macros" / "lef" / "asap7_sram_macros_placeholder.lef"
LIB_OUT = PLAT / "macros" / "lib" / "asap7_sram_macros_placeholder_tt.lib"
GDS_OUT = PLAT / "gds" / "asap7_sram_macros_placeholder.gds"

# Layout in um. Same logical tile macros as the ASAP5 placeholder platform.
SRAMS = [
    {"name": "sram_1024x32", "depth": 1024, "width": 32, "size": (22.0, 22.0),
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 10), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_512x32", "depth": 512, "width": 32, "size": (16.0, 22.0),
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 9), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_64x16_1w1r", "depth": 64, "width": 16, "size": (12.0, 12.0),
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 16), ("raddr", 6)],
     "outs": [("rdata", 16)], "read": "comb"},
    {"name": "sram_64x32_1w5r", "depth": 64, "width": 32, "size": (12.0, 46.0),
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 32),
             ("raddr0", 6), ("raddr1", 6), ("raddr2", 6), ("raddr3", 6), ("raddr4", 6)],
     "outs": [("rdata0", 32), ("rdata1", 32), ("rdata2", 32), ("rdata3", 32), ("rdata4", 32)],
     "read": "comb"},
]

LEF_HEADER = """# 7 nm PLACEHOLDER DATA -- SRAM macro LEF for the ASAP7-derived prototype.
# NOT ASAP5 data. NOT valid for ASAP5 sign-off, tape-out or fabrication.
# These are synthetic abstracts for the tile macro names and ports.
VERSION 5.8 ;
BUSBITCHARS "[]" ;
DIVIDERCHAR "/" ;

"""

LIB_HEADER = """/* 7 nm PLACEHOLDER DATA -- SRAM macro Liberty for the ASAP7-derived prototype.
   NOT ASAP5 data. NOT valid for ASAP5 sign-off, tape-out or fabrication.
   Synthetic timing and area models for the tile macro names and ports. */
library (asap7_sram_macros_placeholder_tt) {
  comment : "7 nm PLACEHOLDER SRAM macro library (ASAP7-derived prototype; NOT ASAP5; NOT for sign-off)";
  delay_model : table_lookup;
  time_unit : "1ps";
  voltage_unit : "1V";
  current_unit : "1mA";
  leakage_power_unit : "1pW";
  pulling_resistance_unit : "1kohm";
  capacitive_load_unit (1, ff);
  nom_process : 1;
  nom_temperature : 25;
  nom_voltage : 0.7;
  operating_conditions (tt) {
    process : 1;
    temperature : 25;
    voltage : 0.7;
  }
  default_operating_conditions : tt;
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
    index_2 ("1, 50");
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
          values ("60, 70", "65, 75");
        }
        fall_constraint (constraint_template_2x2) {
          values ("60, 70", "65, 75");
        }
      }
      timing () {
        related_pin : "clk";
        timing_type : hold_rising;
        rise_constraint (constraint_template_2x2) {
          values ("15, 17", "16, 18");
        }
        fall_constraint (constraint_template_2x2) {
          values ("15, 17", "16, 18");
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
          values ("50, 80", "58, 92");
        }}
        fall_transition (delay_template_2x2) {{
          values ("48, 78", "56, 90");
        }}
      }}"""


def fmt(x):
    return f"{x:.3f}"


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


M4_PITCH = 0.048
M4_PIN_Y0 = 0.044   # pin center y = 0.044 + k*0.048; aligns with M4 tracks at macro y=4.0
M4_PIN_W = 0.036
M4_PIN_H = 0.024


def pin_positions(m):
    sx, sy = m["size"]
    pins = flat_pins(m)
    ins = [p for p, d in pins if d == "INPUT"]
    outs = [p for p, d in pins if d == "OUTPUT"]
    k0 = int(__import__("math").ceil((0.60 - M4_PIN_Y0) / M4_PITCH))
    k1 = int(__import__("math").floor((sy - 0.60 - M4_PIN_Y0) / M4_PITCH))
    res = []
    for side, names, x in (("in", ins, 0.0), ("out", outs, sx - M4_PIN_W)):
        n = len(names)
        for i, pname in enumerate(names):
            k = int(round(k0 + (k1 - k0) * i / max(1, n - 1)))
            y = M4_PIN_Y0 + M4_PITCH * k
            res.append((pname, "INPUT" if side == "in" else "OUTPUT", x, y))
    return res


def gen_lef():
    out = [LEF_HEADER]
    for m in SRAMS:
        name = m["name"]
        sx, sy = m["size"]
        out.append(f"# 7 nm placeholder macro: {name}")
        out.append(f"MACRO {name}")
        out.append("  CLASS BLOCK ;")
        out.append(f"  FOREIGN {name} 0 0 ;")
        out.append("  ORIGIN 0 0 ;")
        out.append(f"  SIZE {fmt(sx)} BY {fmt(sy)} ;")
        out.append("  SYMMETRY X Y R90 ;")
        for pname, direction, x, y in pin_positions(m):
            out.append(f"  PIN {pname}")
            out.append(f"    DIRECTION {direction} ;")
            out.append("    USE SIGNAL ;")
            out.append("    PORT")
            out.append("      LAYER M4 ;")
            out.append(f"      RECT {fmt(x)} {fmt(y - M4_PIN_H / 2)} "
                       f"{fmt(x + M4_PIN_W)} {fmt(y + M4_PIN_H / 2)} ;")
            out.append("    END")
            out.append(f"  END {pname}")
        out.append("  PIN VDD")
        out.append("    DIRECTION INOUT ;")
        out.append("    USE POWER ;")
        out.append("    PORT")
        out.append("      LAYER M4 ;")
        out.append(f"      RECT 1.000 {fmt(sy - 0.500)} {fmt(sx - 1.000)} {fmt(sy - 0.250)} ;")
        out.append("    END")
        out.append("  END VDD")
        out.append("  PIN VSS")
        out.append("    DIRECTION INOUT ;")
        out.append("    USE GROUND ;")
        out.append("    PORT")
        out.append("      LAYER M4 ;")
        out.append(f"      RECT 1.000 0.250 {fmt(sx - 1.000)} 0.500 ;")
        out.append("    END")
        out.append("  END VSS")
        out.append("  OBS")
        out.append(f"    LAYER M1 ; RECT 0.000 0.000 {fmt(sx)} {fmt(sy)} ;")
        out.append(f"    LAYER M2 ; RECT 0.000 0.000 {fmt(sx)} {fmt(sy)} ;")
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
      capacitance : 3.0;
      max_transition : 200.0;
    }""")
                else:
                    setup = IN_CONSTRAINTS if not async_read or nm == "wen" else ""
                    out.append(f"""    pin ({nm}) {{
      direction : input;
      capacitance : 1.0;
      max_transition : 200.0;""" + setup + "\n    }")
            else:
                setup = IN_CONSTRAINTS if (not async_read or nm in ("waddr", "wdata")) else ""
                out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : input;
      capacitance : 0.8;
      max_transition : 200.0;""" + setup + "\n    }")
        for nm, bits in m["outs"]:
            if async_read:
                suffix = nm.replace("rdata", "")
                rel = "raddr" + suffix
                tb = OUT_TIMING.format(rel=rel, ttype="combinational",
                                       r0=90, r1=140, r2=100, r3=160,
                                       f0=85, f1=135, f2=95, f3=150)
            else:
                tb = OUT_TIMING.format(rel="clk", ttype="rising_edge",
                                       r0=180, r1=240, r2=195, r3=260,
                                       f0=170, f1=230, f2=185, f3=250)
            out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : output;
      max_capacitance : 50.0;
      max_transition : 200.0;""" + tb + "\n    }")
        out.append("  }")
    out.append("}\n")
    LIB_OUT.parent.mkdir(parents=True, exist_ok=True)
    LIB_OUT.write_text("\n".join(out))


def gen_gds():
    dbu = 0.00025
    ly = pya.Layout()
    ly.dbu = dbu
    U = lambda v: int(round(v / dbu))

    def li(layer, dt=0):
        return ly.layer(pya.LayerInfo(layer, dt))

    l_boundary = li(100, 0)
    l_m1 = li(19, 0)
    l_m2 = li(20, 0)
    l_m4 = li(40, 0)
    l_m4_pin = li(40, 251)

    for m in SRAMS:
        cell = ly.create_cell(m["name"])
        sx, sy = m["size"]
        # Cell boundary (ASAP7 BOUNDARY layer) and placeholder label.
        cell.shapes(l_boundary).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_boundary).insert(
            pya.Text("7NM_PLACEHOLDER_" + m["name"],
                     pya.Trans(pya.Trans.R0, U(sx / 2.0), U(sy / 2.0))))
        # M1/M2 obstructions, as in the LEF OBS.
        cell.shapes(l_m1).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_m2).insert(pya.Box(0, 0, U(sx), U(sy)))
        # M4 signal pins on the metal layer and the ASAP7 pin datatype.
        for _, _, x, y in pin_positions(m):
            box = pya.Box(U(x), U(y - M4_PIN_H / 2),
                          U(x + M4_PIN_W), U(y + M4_PIN_H / 2))
            cell.shapes(l_m4).insert(box)
            cell.shapes(l_m4_pin).insert(box)
        # M4 power rails.
        cell.shapes(l_m4).insert(
            pya.Box(U(1.0), U(sy - 0.500), U(sx - 1.0), U(sy - 0.250)))
        cell.shapes(l_m4).insert(
            pya.Box(U(1.0), U(0.250), U(sx - 1.0), U(0.500)))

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

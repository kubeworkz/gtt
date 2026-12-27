#!/usr/bin/env python3
"""Generate placeholder ASAP5 LEF/LIB abstracts for the OpenROAD flow.

IMPORTANT: The public ASAP5 r0p4 repository (pdk/asap5) contains only Cadence
OA layout/schematic databases, SPICE models and Calibre rule files.  It has NO
LEF, LIB or GDS views.  The files generated here are *clean-room placeholders*
sized from published ASAP5 numbers (CGP 40 nm, 16 nm gate, M1-M5 26 nm pitch,
13 nm width, VDD 0.7 V) so that Yosys + OpenROAD can run a bring-up flow.
They are NOT extracted from the ASAP5 OA library and must not be used for
sign-off or tape-out.

Run:  python flow/tools/gen_platform.py
"""
from pathlib import Path

FLOW = Path(__file__).resolve().parents[1]
ROOT = FLOW.parent
PLAT = ROOT / "pdk" / "asap5_platform"

# ---------------------------------------------------------------- geometry
DBU = 1000                       # database units per micron
SITE_W = 0.2                     # um  (placeholder, ~5 CPP)
CELL_H = 0.884                   # um  (34 tracks at 26 nm pitch)
RAIL_H = 0.052                   # um  power rail height on M1 (2 tracks)
PIN = 0.026                      # um  square signal pin on M2
PITCH = 0.026                    # um  M1-M5 / V1-V5 pitch
WIDTH = 0.013                    # um  M1-M5 / V1-V5 width
PITCH_M6 = 0.040                 # um  M6 pitch
WIDTH_M6 = 0.020                 # um  M6 width
VDD = 0.70


def fmt(x):
    return f"{x:.3f}"


# ---------------------------------------------------------------- cells
# (name, width in sites, function, inputs, output(s), style)
CELLS = [
    ("INVx1_ASAP5_65t_R",    1, "!A",             ["A"],        "Y", "inv"),
    ("BUFx2_ASAP5_65t_R",    2, "A",              ["A"],        "Y", "buf"),
    ("NAND2xp5_ASAP5_65t_R", 2, "!(A&B)",         ["A", "B"],   "Y", "nand"),
    ("NOR2xp33_ASAP5_65t_R", 2, "!(A|B)",         ["A", "B"],   "Y", "nor"),
    ("AND2x1_ASAP5_65t_R",   2, "A&B",            ["A", "B"],   "Y", "and"),
    ("OR2x1_ASAP5_65t_R",    2, "A|B",            ["A", "B"],   "Y", "or"),
    ("XOR2x1_ASAP5_65t_R",   3, "A^B",            ["A", "B"],   "Y", "xor"),
    ("XNOR2x1_ASAP5_65t_R",  3, "!(A^B)",         ["A", "B"],   "Y", "xnor"),
    ("MUX2x1_ASAP5_65t_R",   3, "(!S&A)|(S&B)",   ["A", "B", "S"], "Y", "mux"),
    ("AOI21x1_ASAP5_65t_R",  2, "!((A&B)|C)",     ["A", "B", "C"], "Y", "aoi"),
    ("OAI21x1_ASAP5_65t_R",  2, "!((A|B)&C)",     ["A", "B", "C"], "Y", "oai"),
    ("TIEHI_ASAP5_65t_R",    1, "1",              [],           "Y", "tiehi"),
    ("TIELO_ASAP5_65t_R",    1, "0",              [],           "Y", "tielo"),
    ("FILLx1_ASAP5_65t_R",   1, None,             [],           None, "fill"),
    ("FILLx2_ASAP5_65t_R",   2, None,             [],           None, "fill"),
]
DFF = ("DFFHQNx1_ASAP5_65t_R", 8)

# base gate delay (ns) and sense per style
STYLE = {
    "inv":  (0.010, "negative_unate"),
    "buf":  (0.014, "positive_unate"),
    "nand": (0.014, "negative_unate"),
    "nor":  (0.016, "negative_unate"),
    "and":  (0.018, "positive_unate"),
    "or":   (0.020, "positive_unate"),
    "xor":  (0.026, "non_unate"),
    "xnor": (0.028, "non_unate"),
    "mux":  (0.022, "non_unate"),
    "aoi":  (0.017, "negative_unate"),
    "oai":  (0.019, "negative_unate"),
    "tiehi": (0.0, "positive_unate"),
    "tielo": (0.0, "positive_unate"),
}


def signal_pins(width, inputs, output):
    """Place signal pins on M2 inside the cell. Returns {name: (x, y)}."""
    names = list(inputs) + ([output] if output else [])
    res = {}
    x0, x1 = 0.06, width - 0.06
    y_in, y_out = 0.32, 0.58
    nin = len(inputs)
    for i, n in enumerate(inputs):
        if nin == 1:
            x = (x0 + x1) / 2
        else:
            x = x0 + (x1 - x0) * i / (nin - 1)
        res[n] = (x, y_in)
    if output:
        res[output] = ((x0 + x1) / 2, y_out)
    return res


# ---------------------------------------------------------------- tech LEF
def gen_tech_lef():
    out = []
    w = out.append
    w("VERSION 5.8 ;")
    w('BUSBITCHARS "[]" ;')
    w('DIVIDERCHAR "/" ;')
    w("")
    w("UNITS")
    w("  DATABASE MICRONS %d ;" % DBU)
    w("END UNITS")
    w("MANUFACTURINGGRID 0.001 ;")
    w("")
    # 6 routing layers.  M1-M5 follow ASAP5 published 26 nm pitch / 13 nm width.
    layers = [
        ("M1", "HORIZONTAL", PITCH, WIDTH),
        ("M2", "VERTICAL",   PITCH, WIDTH),
        ("M3", "HORIZONTAL", PITCH, WIDTH),
        ("M4", "VERTICAL",   PITCH, WIDTH),
        ("M5", "HORIZONTAL", PITCH, WIDTH),
        ("M6", "VERTICAL",   PITCH_M6, WIDTH_M6),
    ]
    for name, d, pitch, width in layers:
        w("LAYER %s" % name)
        w("  TYPE ROUTING ;")
        w("  DIRECTION %s ;" % d)
        w("  PITCH %s ;" % fmt(pitch))
        w("  WIDTH %s ;" % fmt(width))
        w("  SPACING %s ;" % fmt(width))
        w("  AREA 0.0004 ;")
        w("END %s" % name)
        w("")
    for i in range(1, 6):
        w("LAYER V%d" % i)
        w("  TYPE CUT ;")
        w("  WIDTH %s ;" % fmt(WIDTH))
        w("  SPACING %s ;" % fmt(WIDTH))
        w("END V%d" % i)
        w("")
    # default vias (enclosure = half width)
    for i in range(1, 6):
        mlo, mhi = "M%d" % i, "M%d" % (i + 1)
        enc_lo = WIDTH / 2
        enc_hi = WIDTH / 2
        w("VIA VIA%d DEFAULT" % i)
        if i % 2 == 1:   # M1 horizontal, V1 -> M2 vertical
            w("  LAYER %s ; RECT %s %s %s %s ;" % (mlo, fmt(-0.019), fmt(-enc_lo), fmt(0.019), fmt(enc_lo)))
            w("  LAYER V%d ; RECT %s %s %s %s ;" % (i, fmt(-WIDTH / 2), fmt(-WIDTH / 2), fmt(WIDTH / 2), fmt(WIDTH / 2)))
            w("  LAYER %s ; RECT %s %s %s %s ;" % (mhi, fmt(-enc_hi), fmt(-0.019), fmt(enc_hi), fmt(0.019)))
        else:
            w("  LAYER %s ; RECT %s %s %s %s ;" % (mlo, fmt(-enc_lo), fmt(-0.019), fmt(enc_lo), fmt(0.019)))
            w("  LAYER V%d ; RECT %s %s %s %s ;" % (i, fmt(-WIDTH / 2), fmt(-WIDTH / 2), fmt(WIDTH / 2), fmt(WIDTH / 2)))
            w("  LAYER %s ; RECT %s %s %s %s ;" % (mhi, fmt(-0.019), fmt(-enc_hi), fmt(0.019), fmt(enc_hi)))
        w("END VIA%d" % i)
        w("")
    w("SITE asap5_sc")
    w("  CLASS CORE ;")
    w("  SYMMETRY Y ;")
    w("  SIZE %s BY %s ;" % (fmt(SITE_W), fmt(CELL_H)))
    w("END asap5_sc")
    w("")
    w("END LIBRARY")
    (PLAT / "lef" / "asap5_tech.lef").write_text("\n".join(out) + "\n")


# ---------------------------------------------------------------- cell LEF
def gen_cells_lef():
    out = []
    w = out.append
    w("VERSION 5.8 ;")
    w('BUSBITCHARS "[]" ;')
    w('DIVIDERCHAR "/" ;')
    w("")
    all_cells = [(n, wd, fn, ins, o, st) for (n, wd, fn, ins, o, st) in CELLS]
    for name, wd, fn, ins, o, st in all_cells:
        width = wd * SITE_W
        w("MACRO %s" % name)
        w("  CLASS CORE ;")
        w("  FOREIGN %s 0 0 ;" % name)
        w("  ORIGIN 0 0 ;")
        w("  SIZE %s BY %s ;" % (fmt(width), fmt(CELL_H)))
        w("  SYMMETRY Y ;")
        w("  SITE asap5_sc ;")
        # power rails
        w("  PIN VDD")
        w("    DIRECTION INOUT ;")
        w("    USE POWER ;")
        w("    SHAPE ABUTMENT ;")
        w("    PORT")
        w("      LAYER M1 ;")
        w("      RECT 0.000 %s %s %s ;" % (fmt(CELL_H - RAIL_H), fmt(width), fmt(CELL_H)))
        w("    END")
        w("  END VDD")
        w("  PIN VSS")
        w("    DIRECTION INOUT ;")
        w("    USE GROUND ;")
        w("    SHAPE ABUTMENT ;")
        w("    PORT")
        w("      LAYER M1 ;")
        w("      RECT 0.000 0.000 %s %s ;" % (fmt(width), fmt(RAIL_H)))
        w("    END")
        w("  END VSS")
        pins = signal_pins(width, ins, o)
        for pname, (x, y) in pins.items():
            direction = "OUTPUT" if pname == o else "INPUT"
            w("  PIN %s" % pname)
            w("    DIRECTION %s ;" % direction)
            w("    USE %s ;" % ("SIGNAL"))
            w("    PORT")
            w("      LAYER M2 ;")
            w("      RECT %s %s %s %s ;" % (fmt(x - PIN / 2), fmt(y - PIN / 2), fmt(x + PIN / 2), fmt(y + PIN / 2)))
            w("    END")
            w("  END %s" % pname)
        w("END %s" % name)
        w("")
    # DFF
    name, wd = DFF
    width = wd * SITE_W
    w("MACRO %s" % name)
    w("  CLASS CORE ;")
    w("  FOREIGN %s 0 0 ;" % name)
    w("  ORIGIN 0 0 ;")
    w("  SIZE %s BY %s ;" % (fmt(width), fmt(CELL_H)))
    w("  SYMMETRY Y ;")
    w("  SITE asap5_sc ;")
    w("  PIN VDD")
    w("    DIRECTION INOUT ;")
    w("    USE POWER ;")
    w("    SHAPE ABUTMENT ;")
    w("    PORT")
    w("      LAYER M1 ;")
    w("      RECT 0.000 %s %s %s ;" % (fmt(CELL_H - RAIL_H), fmt(width), fmt(CELL_H)))
    w("    END")
    w("  END VDD")
    w("  PIN VSS")
    w("    DIRECTION INOUT ;")
    w("    USE GROUND ;")
    w("    SHAPE ABUTMENT ;")
    w("    PORT")
    w("      LAYER M1 ;")
    w("      RECT 0.000 0.000 %s %s ;" % (fmt(width), fmt(RAIL_H)))
    w("    END")
    w("  END VSS")
    for pname, x, y, direction in [("D", 0.30, 0.32, "INPUT"), ("CK", 0.60, 0.32, "INPUT"),
                                   ("Q", 1.00, 0.58, "OUTPUT")]:
        w("  PIN %s" % pname)
        w("    DIRECTION %s ;" % direction)
        w("    USE SIGNAL ;")
        w("    PORT")
        w("      LAYER M2 ;")
        w("      RECT %s %s %s %s ;" % (fmt(x - PIN / 2), fmt(y - PIN / 2), fmt(x + PIN / 2), fmt(y + PIN / 2)))
        w("    END")
        w("  END %s" % pname)
    w("END %s" % name)
    w("")
    w("END LIBRARY")
    (PLAT / "lef" / "asap5_cells.lef").write_text("\n".join(out) + "\n")


# ---------------------------------------------------------------- cell LIB
def timing_block(indent, related_pin, sense, base, extra=0.0):
    s = " " * indent
    r = []
    a = base + extra
    # rise values (fast corner of the 2x2 table: low load, slow input)
    cr = (a, a * 1.9, a * 1.35, a * 2.6)
    cf = (a * 1.05, a * 2.0, a * 1.42, a * 2.75)
    rr = (a * 0.65, a * 1.05, a * 0.8, a * 1.35)
    rf = (a * 0.7, a * 1.1, a * 0.86, a * 1.42)
    def tab(nm, v):
        return (f"{s}  {nm} (delay_template_2x2) {{\n"
                f"{s}    values (\"{v[0]:.4f}, {v[1]:.4f}\",\n"
                f"{s}            \"{v[2]:.4f}, {v[3]:.4f}\");\n"
                f"{s}  }}")
    r.append(f"{s}timing () {{")
    r.append(f'{s}  related_pin : "{related_pin}";')
    r.append(f"{s}  timing_sense : {sense};")
    r.append(tab("cell_rise", cr))
    r.append(tab("cell_fall", cf))
    r.append(tab("rise_transition", rr))
    r.append(tab("fall_transition", rf))
    r.append(f"{s}}}")
    return "\n".join(r)


LIB_HEADER = f"""library (asap5_cells_tt) {{
  delay_model : table_lookup;
  time_unit : "1ns";
  voltage_unit : "1V";
  current_unit : "1mA";
  leakage_power_unit : "1nW";
  pulling_resistance_unit : "1kohm";
  capacitive_load_unit (1, pf);
  nom_process : 5;
  nom_temperature : 25;
  nom_voltage : {VDD};
  slew_upper_threshold_pct_rise : 80;
  slew_lower_threshold_pct_rise : 20;
  slew_upper_threshold_pct_fall : 80;
  slew_lower_threshold_pct_fall : 20;
  input_threshold_pct_rise : 50;
  input_threshold_pct_fall : 50;
  output_threshold_pct_rise : 50;
  output_threshold_pct_fall : 50;

  operating_conditions (tt) {{
    process : 1;
    temperature : 25;
    voltage : {VDD};
  }}
  default_operating_conditions : tt;

  lu_table_template (delay_template_2x2) {{
    variable_1 : input_net_transition;
    variable_2 : total_output_net_capacitance;
    index_1 ("0.005, 0.100");
    index_2 ("0.001, 0.050");
  }}
  lu_table_template (constraint_template_2x2) {{
    variable_1 : related_pin_transition;
    variable_2 : constrained_pin_transition;
    index_1 ("0.005, 0.100");
    index_2 ("0.005, 0.100");
  }}
"""


def gen_cells_lib():
    out = [LIB_HEADER]
    def cap_for(name):
        return 0.0012
    for name, wd, fn, ins, o, st in CELLS:
        if st == "fill":
            continue
        area = wd * SITE_W * CELL_H
        base, sense = STYLE[st]
        out.append(f"  cell ({name}) {{")
        out.append(f"    area : {area:.4f};")
        out.append(f"    cell_leakage_power : {area * 20:.2f};")
        for p in ins:
            out.append(f"    pin ({p}) {{")
            out.append("      direction : input;")
            out.append(f"      capacitance : {cap_for(p):.5f};")
            out.append("      max_transition : 0.20;")
            out.append("    }")
        if o:
            out.append(f"    pin ({o}) {{")
            out.append("      direction : output;")
            out.append(f'      function : "{fn}";')
            out.append("      max_capacitance : 0.050;")
            out.append("      max_transition : 0.20;")
            if ins:
                for i, p in enumerate(ins):
                    out.append(timing_block(6, p, sense, base, extra=0.002 * i))
            out.append("    }")
        out.append("  }")
    # DFF
    name, wd = DFF
    area = wd * SITE_W * CELL_H
    out.append(f"""  cell ({name}) {{
    area : {area:.4f};
    cell_leakage_power : {area * 30:.2f};
    ff (IQ, IQN) {{
      clocked_on : "CK";
      next_state : "D";
    }}
    pin (CK) {{
      direction : input;
      clock : true;
      capacitance : 0.0015;
      max_transition : 0.20;
    }}
    pin (D) {{
      direction : input;
      capacitance : 0.0010;
      max_transition : 0.20;
      timing () {{
        related_pin : "CK";
        timing_type : setup_rising;
        rise_constraint (constraint_template_2x2) {{
          values ("0.0400, 0.0500", "0.0450, 0.0550");
        }}
        fall_constraint (constraint_template_2x2) {{
          values ("0.0400, 0.0500", "0.0450, 0.0550");
        }}
      }}
      timing () {{
        related_pin : "CK";
        timing_type : hold_rising;
        rise_constraint (constraint_template_2x2) {{
          values ("0.0100, 0.0120", "0.0110, 0.0130");
        }}
        fall_constraint (constraint_template_2x2) {{
          values ("0.0100, 0.0120", "0.0110, 0.0130");
        }}
      }}
    }}
    pin (Q) {{
      direction : output;
      function : "IQ";
      max_capacitance : 0.050;
      max_transition : 0.20;
      timing () {{
        related_pin : "CK";
        timing_type : rising_edge;
        cell_rise (delay_template_2x2) {{
          values ("0.0400, 0.0900", "0.0500, 0.1200");
        }}
        cell_fall (delay_template_2x2) {{
          values ("0.0380, 0.0850", "0.0480, 0.1150");
        }}
        rise_transition (delay_template_2x2) {{
          values ("0.0200, 0.0400", "0.0280, 0.0550");
        }}
        fall_transition (delay_template_2x2) {{
          values ("0.0190, 0.0380", "0.0270, 0.0520");
        }}
      }}
    }}
  }}""")
    out.append("}")
    (PLAT / "lib" / "asap5_cells_tt.lib").write_text("\n".join(out) + "\n")


# ---------------------------------------------------------------- SRAM macros
# Module names MUST match the RTL black-box module names used by synthesis.
SRAMS = [
    # name, depth(words), width(bits), size_x, size_y
    ("sram_1024x32", 1024, 32, 22.0, 22.0),
    ("sram_512x32",   512, 32, 16.0, 22.0),
]


def sram_pins(name, depth, width, sx, sy):
    aw = (depth - 1).bit_length()
    ins = ["clk", "en", "we"] + [f"addr[{i}]" for i in range(aw)] + [f"wdata[{i}]" for i in range(width)]
    outs = [f"rdata[{i}]" for i in range(width)]
    pins = {}
    n = len(ins)
    for i, p in enumerate(ins):
        y = 0.6 + (sy - 1.2) * i / max(1, n - 1)
        pins[p] = (0.25, y, 0.25, y, "INPUT", "M3")
    n = len(outs)
    for i, p in enumerate(outs):
        y = 0.6 + (sy - 1.2) * i / max(1, n - 1)
        pins[p] = (sx - 0.25, y, sx - 0.25, y, "OUTPUT", "M3")
    return aw, ins, outs, pins


def gen_macro_lef():
    out = []
    w = out.append
    w("VERSION 5.8 ;")
    w('BUSBITCHARS "[]" ;')
    w('DIVIDERCHAR "/" ;')
    w("")
    for name, depth, width, sx, sy in SRAMS:
        aw, ins, outs, pins = sram_pins(name, depth, width, sx, sy)
        w("MACRO %s" % name)
        w("  CLASS BLOCK ;")
        w("  FOREIGN %s 0 0 ;" % name)
        w("  ORIGIN 0 0 ;")
        w("  SIZE %s BY %s ;" % (fmt(sx), fmt(sy)))
        w("  SYMMETRY X Y R90 ;")
        for pname, (x, y, px, py, direction, layer) in pins.items():
            w("  PIN %s" % pname)
            w("    DIRECTION %s ;" % direction)
            w("    USE SIGNAL ;")
            w("    PORT")
            w("      LAYER %s ;" % layer)
            w("      RECT %s %s %s %s ;" % (fmt(x - 0.10), fmt(y - 0.10), fmt(x + 0.10), fmt(y + 0.10)))
            w("    END")
            w("  END %s" % pname)
        w("  PIN VDD")
        w("    DIRECTION INOUT ;")
        w("    USE POWER ;")
        w("    PORT")
        w("      LAYER M4 ;")
        w("      RECT %s %s %s %s ;" % (fmt(1.0), fmt(sy - 0.4), fmt(sx - 1.0), fmt(sy - 0.2)))
        w("    END")
        w("  END VDD")
        w("  PIN VSS")
        w("    DIRECTION INOUT ;")
        w("    USE GROUND ;")
        w("    PORT")
        w("      LAYER M4 ;")
        w("      RECT %s %s %s %s ;" % (fmt(1.0), fmt(0.2), fmt(sx - 1.0), fmt(0.4)))
        w("    END")
        w("  END VSS")
        w("  OBS")
        w("    LAYER M1 ; RECT 0.000 0.000 %s %s ;" % (fmt(sx), fmt(sy)))
        w("    LAYER M2 ; RECT 0.000 0.000 %s %s ;" % (fmt(sx), fmt(sy)))
        w("  END")
        w("END %s" % name)
        w("")
    w("END LIBRARY")
    (PLAT / "macros" / "lef" / "asap5_sram_macros.lef").write_text("\n".join(out) + "\n")


MACRO_LIB_HEADER = f"""library (asap5_sram_tt) {{
  delay_model : table_lookup;
  time_unit : "1ns";
  voltage_unit : "1V";
  current_unit : "1mA";
  leakage_power_unit : "1nW";
  pulling_resistance_unit : "1kohm";
  capacitive_load_unit (1, pf);
  nom_process : 5;
  nom_temperature : 25;
  nom_voltage : {VDD};
  operating_conditions (tt) {{
    process : 1;
    temperature : 25;
    voltage : {VDD};
  }}
  default_operating_conditions : tt;
  type (bus32) {{
    base_type : array;
    data_type : bit;
    bit_width : 32;
    bit_from : 31;
    bit_to : 0;
    downto : true;
  }}
  type (bus10) {{
    base_type : array;
    data_type : bit;
    bit_width : 10;
    bit_from : 9;
    bit_to : 0;
    downto : true;
  }}
  type (bus9) {{
    base_type : array;
    data_type : bit;
    bit_width : 9;
    bit_from : 8;
    bit_to : 0;
    downto : true;
  }}
  lu_table_template (delay_template_2x2) {{
    variable_1 : input_net_transition;
    variable_2 : total_output_net_capacitance;
    index_1 ("0.005, 0.100");
    index_2 ("0.001, 0.050");
  }}
  lu_table_template (constraint_template_2x2) {{
    variable_1 : related_pin_transition;
    variable_2 : constrained_pin_transition;
    index_1 ("0.005, 0.100");
    index_2 ("0.005, 0.100");
  }}
"""


IN_CONSTRAINTS = """
      timing () {
        related_pin : "clk";
        timing_type : setup_rising;
        rise_constraint (constraint_template_2x2) {
          values ("0.0600, 0.0700", "0.0650, 0.0750");
        }
        fall_constraint (constraint_template_2x2) {
          values ("0.0600, 0.0700", "0.0650, 0.0750");
        }
      }
      timing () {
        related_pin : "clk";
        timing_type : hold_rising;
        rise_constraint (constraint_template_2x2) {
          values ("0.0150, 0.0170", "0.0160, 0.0180");
        }
        fall_constraint (constraint_template_2x2) {
          values ("0.0150, 0.0170", "0.0160, 0.0180");
        }
      }"""


def gen_macro_lib():
    out = [MACRO_LIB_HEADER]
    def bus_decl(names, bw):
        res = []
        for p in names:
            if p == "clk":
                res.append("""    pin (clk) {
      direction : input;
      clock : true;
      capacitance : 0.0030;
      max_transition : 0.20;
    }""")
            elif p in ("en", "we"):
                res.append(f"""    pin ({p}) {{
      direction : input;
      capacitance : 0.0010;
      max_transition : 0.20;""" + IN_CONSTRAINTS + "    }")
        return res
    for name, depth, width, sx, sy in SRAMS:
        aw, ins, outs, pins = sram_pins(name, depth, width, sx, sy)
        area = sx * sy
        bus = "bus10" if aw == 10 else "bus9"
        out.append(f"  cell ({name}) {{")
        out.append(f"    area : {area:.3f};")
        out.append("    dont_use : true;")
        out.append("    dont_touch : true;")
        out.extend(bus_decl(ins, aw))
        out.append(f"""    bus (addr) {{
      bus_type : {bus};
      direction : input;
      capacitance : 0.0008;
      max_transition : 0.20;""" + IN_CONSTRAINTS + "    }")
        out.append(f"""    bus (wdata) {{
      bus_type : bus32;
      direction : input;
      capacitance : 0.0008;
      max_transition : 0.20;""" + IN_CONSTRAINTS + "    }")
        out.append(f"""    bus (rdata) {{
      bus_type : bus32;
      direction : output;
      max_capacitance : 0.050;
      max_transition : 0.20;
      timing () {{
        related_pin : "clk";
        timing_type : rising_edge;
        cell_rise (delay_template_2x2) {{
          values ("0.1800, 0.2400", "0.1950, 0.2600");
        }}
        cell_fall (delay_template_2x2) {{
          values ("0.1700, 0.2300", "0.1850, 0.2500");
        }}
        rise_transition (delay_template_2x2) {{
          values ("0.0500, 0.0800", "0.0580, 0.0920");
        }}
        fall_transition (delay_template_2x2) {{
          values ("0.0480, 0.0780", "0.0560, 0.0900");
        }}
      }}
    }}""")
        out.append("  }")
    out.append("}")
    (PLAT / "macros" / "lib" / "asap5_sram_tt.lib").write_text(chr(10).join(out) + chr(10))


def main():
    (PLAT / "lef").mkdir(parents=True, exist_ok=True)
    (PLAT / "lib").mkdir(parents=True, exist_ok=True)
    (PLAT / "macros" / "lef").mkdir(parents=True, exist_ok=True)
    (PLAT / "macros" / "lib").mkdir(parents=True, exist_ok=True)
    gen_tech_lef()
    gen_cells_lef()
    gen_cells_lib()
    gen_macro_lef()
    gen_macro_lib()
    print("wrote platform files under", PLAT)


if __name__ == "__main__":
    main()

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
DBU = 1000                       # database units per micron (1 nm grid; all shapes on grid)
SITE_W = 0.256                   # um  (4 M2 tracks at 64 nm pitch)
CELL_H = 0.896                   # um  (14 M1 tracks at 64 nm pitch)
RAIL_H = 0.064                   # um  power rail height on M1 (1 track)
PIN = 0.128                      # um  square signal pin on M2 (2 tracks)
PITCH = 0.064                    # um  M1-M5 pitch (placeholder, relaxed from the published
                                 #     26 nm pitch so vias and pin access are DRC-clean)
WIDTH = 0.032                    # um  M1-M5 width
CUT = 0.016                      # um  V1-V5 cut width
PITCH_M6 = 0.096                 # um  M6 pitch
WIDTH_M6 = 0.048                 # um  M6 width
VIA_PAD = 0.016                  # um  half-size of the default-via metal pad (M1-M5)
VIA_CUT = 0.008                  # um  half-size of the default-via cut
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


def _track(k):
    """Coordinate of routing track k (track 0 is at PITCH/2)."""
    return PITCH / 2 + PITCH * k


def signal_pins(width, inputs, output):
    """Place signal pins centred on M2/M3 track intersections.

    Returns {name: (x, y)}.  Pins are 26 nm squares centred on a track
    intersection so OpenROAD's detailed router always finds an access point.
    """
    names = list(inputs) + ([output] if output else [])
    res = {}
    # keep the whole pin (PIN/2) at least PITCH/2 from the cell edge
    kmin = 1
    while _track(kmin) - PIN / 2 < PITCH / 2:
        kmin += 1
    kmax = kmin
    while _track(kmax + 1) + PIN / 2 <= width - PITCH / 2:
        kmax += 1
    y_in = _track(9)    # 0.608 um
    y_out = _track(4)   # 0.288 um
    nin = len(inputs)
    for i, n in enumerate(inputs):
        if nin == 1:
            k = (kmin + kmax) // 2
        else:
            k = kmin + (kmax - kmin) * i // (nin - 1)
        res[n] = (_track(k), y_in)
    if output:
        k = (kmin + kmax) // 2
        if output in res:
            k = kmin
            res[names[0]] = (_track(kmax), y_in)
        res[output] = (_track(k), y_out)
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
    # 6 routing layers, interleaved with their cut layers (M1,V1,M2,V2,...).
    # M1-M5 follow the published ASAP5 26 nm pitch / 13 nm width.
    layers = [
        ("M1", "HORIZONTAL", PITCH, WIDTH),
        ("M2", "VERTICAL",   PITCH, WIDTH),
        ("M3", "HORIZONTAL", PITCH, WIDTH),
        ("M4", "VERTICAL",   PITCH, WIDTH),
        ("M5", "HORIZONTAL", PITCH, WIDTH),
        ("M6", "VERTICAL",   PITCH_M6, WIDTH_M6),
    ]
    for idx, (name, d, pitch, width) in enumerate(layers):
        w("LAYER %s" % name)
        w("  TYPE ROUTING ;")
        w("  DIRECTION %s ;" % d)
        w("  PITCH %s ;" % fmt(pitch))
        w("  WIDTH %s ;" % fmt(width))
        w("  SPACING %s ;" % fmt(width))
        w("  AREA 0.0010 ;")
        w("  OFFSET %s %s ;" % (fmt(pitch / 2), fmt(pitch / 2)))
        w("END %s" % name)
        w("")
        if idx < 5:
            w("LAYER V%d" % (idx + 1))
            w("  TYPE CUT ;")
            w("  WIDTH %s ;" % fmt(CUT))
            w("  SPACING %s ;" % fmt(CUT))
            w("END V%d" % (idx + 1))
            w("")
    # Default vias: metal pad = wire width (never violates spacing to a
    # neighbour on the adjacent track), cut = half the wire width, on the 1 nm
    # manufacturing grid.  Layer order is metal, square default vias.
    pad = VIA_PAD         # 0.016 (pad is 0.032 = min width)
    cut = VIA_CUT         # 0.008 (cut is 0.016 = min cut width)
    for i in range(1, 6):
        mlo, mhi = "M%d" % i, "M%d" % (i + 1)
        pad_hi = WIDTH_M6 / 2 if mhi == "M6" else pad
        w("VIA VIA%d DEFAULT" % i)
        w("  LAYER %s ; RECT %s %s %s %s ;" % (mlo, fmt(-pad), fmt(-pad), fmt(pad), fmt(pad)))
        w("  LAYER V%d ; RECT %s %s %s %s ;" % (i, fmt(-cut), fmt(-cut), fmt(cut), fmt(cut)))
        w("  LAYER %s ; RECT %s %s %s %s ;" % (mhi, fmt(-pad_hi), fmt(-pad_hi), fmt(pad_hi), fmt(pad_hi)))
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
    for pname, x, y, direction in [("D", _track(4), _track(11), "INPUT"),
                                   ("CK", _track(12), _track(11), "INPUT"),
                                   ("Q", _track(28), _track(23), "OUTPUT")]:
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
# Macro names and signal pins MUST match the RTL black-box modules:
#   rtl/macros/sram_1024x32.v, sram_512x32.v, sram_64x16_1w1r.v, sram_64x32_1w5r.v
# "read" is "clk" for a clocked-read single-port SRAM or "comb" for an
# asynchronous-read register-file macro (raddr -> rdata combinational).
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
    # Estimated predictive views for the TILE=64 macros (larger placeholder
    # sizes and track-aligned fine-pitch M3 pins).
    {"name": "sram_4096x32_nr", "depth": 4096, "width": 32, "size": (96.0, 96.0),
     "ins": [("clk", 1), ("wen", 1), ("waddr", 12), ("wdata", 32), ("raddr", 192)],
     "outs": [("rdata", 512)], "read": "comb", "pin_h": 0.032, "pin_w": 0.128},
    {"name": "sram_dst_4096x32", "depth": 4096, "width": 32, "size": (150.0, 150.0),
     "ins": [("clk", 1), ("fpu_we", 1), ("fpu_widx", 12), ("fpu_wdata", 32),
             ("sfpu_we", 1), ("sfpu_wbase", 12), ("sfpu_wdata", 2048),
             ("raddr0", 12), ("raddr1", 12), ("raddr2", 12), ("raddr3", 12),
             ("sfpu_rbase", 12)],
     "outs": [("rdata0", 32), ("rdata1", 32), ("rdata2", 32), ("rdata3", 32),
              ("sfpu_rdata", 2048)], "read": "comb", "pin_h": 0.032, "pin_w": 0.128},
]
MACRO_PIN = 0.180       # square signal pin on M3


def sram_flat_pins(m):
    """Flat list of (pin_name, dir) preserving bus bit order."""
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


def gen_macro_lef():
    out = []
    w = out.append
    w("VERSION 5.8 ;")
    w('BUSBITCHARS "[]" ;')
    w('DIVIDERCHAR "/" ;')
    w("")
    for m in SRAMS:
        name = m["name"]
        sx, sy = m["size"]
        pins = sram_flat_pins(m)
        ins = [p for p, d in pins if d == "INPUT"]
        outs = [p for p, d in pins if d == "OUTPUT"]
        w("MACRO %s" % name)
        w("  CLASS BLOCK ;")
        w("  FOREIGN %s 0 0 ;" % name)
        w("  ORIGIN 0 0 ;")
        w("  SIZE %s BY %s ;" % (fmt(sx), fmt(sy)))
        w("  SYMMETRY X Y R90 ;")
        pin_h = m.get("pin_h", MACRO_PIN)
        pin_w = m.get("pin_w", MACRO_PIN)
        for side, names, x in (("in", ins, 0.60), ("out", outs, sx - 0.60)):
            n = len(names)
            if "pin_h" in m:
                # Place fine-pitch pins on M3 routing tracks so the detailed
                # router can access them on the routing grid.
                k0 = int(__import__("math").ceil(
                    (0.80 + PIN / 2 - PITCH / 2) / PITCH))
                k1 = int(__import__("math").floor(
                    (sy - 0.80 - PIN / 2 - PITCH / 2) / PITCH))
                assert n <= (k1 - k0 + 1), "macro pin track overflow"
                ks = []
                for i in range(n):
                    k = int(round(k0 + (k1 - k0) * i / max(1, n - 1)))
                    if ks and k <= ks[-1]:
                        k = ks[-1] + 1
                    assert k <= k1, "macro pin track overflow"
                    ks.append(k)
                ys = [PITCH / 2 + PITCH * k for k in ks]
            else:
                ys = [0.80 + (sy - 1.60) * i / max(1, n - 1)
                      for i in range(n)]
            for pname, y in zip(names, ys):
                w("  PIN %s" % pname)
                w("    DIRECTION %s ;" % ("INPUT" if side == "in" else "OUTPUT"))
                w("    USE SIGNAL ;")
                w("    PORT")
                w("      LAYER M3 ;")
                w("      RECT %s %s %s %s ;" % (
                    fmt(x - pin_w / 2), fmt(y - pin_h / 2),
                    fmt(x + pin_w / 2), fmt(y + pin_h / 2)))
                w("    END")
                w("  END %s" % pname)
        w("  PIN VDD")
        w("    DIRECTION INOUT ;")
        w("    USE POWER ;")
        w("    PORT")
        w("      LAYER M4 ;")
        w("      RECT %s %s %s %s ;" % (fmt(1.0), fmt(sy - 0.5), fmt(sx - 1.0), fmt(sy - 0.25)))
        w("    END")
        w("  END VDD")
        w("  PIN VSS")
        w("    DIRECTION INOUT ;")
        w("    USE GROUND ;")
        w("    PORT")
        w("      LAYER M4 ;")
        w("      RECT %s %s %s %s ;" % (fmt(1.0), fmt(0.25), fmt(sx - 1.0), fmt(0.5)))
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

LIB_TEMPLATES = """
  lu_table_template (delay_template_2x2) {
    variable_1 : input_net_transition;
    variable_2 : total_output_net_capacitance;
    index_1 ("0.005, 0.100");
    index_2 ("0.001, 0.050");
  }
  lu_table_template (constraint_template_2x2) {
    variable_1 : related_pin_transition;
    variable_2 : constrained_pin_transition;
    index_1 ("0.005, 0.100");
    index_2 ("0.005, 0.100");
  }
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

OUT_TIMING = """
      timing () {{
        related_pin : "{rel}";
        timing_type : {ttype};
        cell_rise (delay_template_2x2) {{
          values ("{r0}, {r1}", "{r2}, {r3}");
        }}
        cell_fall (delay_template_2x2) {{
          values ("{f0}, {f1}", "{f2}, {f3}");
        }}
        rise_transition (delay_template_2x2) {{
          values ("0.0500, 0.0800", "0.0580, 0.0920");
        }}
        fall_transition (delay_template_2x2) {{
          values ("0.0480, 0.0780", "0.0560, 0.0900");
        }}
      }}"""


def gen_macro_lib():
    out = [MACRO_LIB_HEADER]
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
      capacitance : 0.0030;
      max_transition : 0.20;
    }""")
                else:
                    setup = IN_CONSTRAINTS if (not async_read or nm in (
                        "wen", "fpu_we", "sfpu_we")) else ""
                    out.append(f"""    pin ({nm}) {{
      direction : input;
      capacitance : 0.0010;
      max_transition : 0.20;""" + setup + "\n    }")
            else:
                setup = IN_CONSTRAINTS if (not async_read or nm in (
                    "waddr", "wdata", "fpu_widx", "fpu_wdata",
                    "sfpu_wbase", "sfpu_wdata")) else ""
                out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : input;
      capacitance : 0.0008;
      max_transition : 0.20;""" + setup + "\n    }")
        for nm, bits in m["outs"]:
            if async_read:
                if nm == "sfpu_rdata":
                    rel = "sfpu_rbase"
                elif nm.startswith("rdata"):
                    rel = "raddr" + nm[len("rdata"):]
                else:
                    rel = "raddr" + nm.replace("rdata", "")
                tb = OUT_TIMING.format(rel=rel, ttype="combinational",
                                       r0="0.0900", r1="0.1400", r2="0.1000", r3="0.1600",
                                       f0="0.0850", f1="0.1350", f2="0.0950", f3="0.1500")
            else:
                tb = OUT_TIMING.format(rel="clk", ttype="rising_edge",
                                       r0="0.1800", r1="0.2400", r2="0.1950", r3="0.2600",
                                       f0="0.1700", f1="0.2300", f2="0.1850", f3="0.2500")
            out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : output;
      max_capacitance : 0.050;
      max_transition : 0.20;""" + tb + "\n    }")
        out.append("  }")
    out.append("}")
    (PLAT / "macros" / "lib" / "asap5_sram_tt.lib").write_text("\n".join(out) + "\n")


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

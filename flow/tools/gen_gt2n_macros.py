#!/usr/bin/env python3
"""Generate 2 nm estimated predictive SRAM macro LEF/Liberty/GDS for pdk/gt2n_platform.

2 nm ESTIMATED PREDICTIVE DATA -- GT2N-derived prototype only.
NOT foundry data. NOT valid for sign-off, tape-out, or fabrication.
These macro views are estimates from published GT2N-based 2 nm SRAM data and
an open analytical SRAM model, not synthetic sizes picked by hand. They match
the tile RTL macro names and ports so the GT2N prototype flow can test the
tile macros.

Model inputs:
- Bitcell area and shape: GT2N-based 2 nm 6T SRAM data in Wang et al.,
  "A Process-Aware Hybrid Si/IGO Monolithic-3D 6T SRAM with BEOL Pass-Gates
  for the 2 nm Node", arXiv:2608.22741 (2026), Figs. 1 and 2, and D. Jang et
  al., GT2N, ISCAS 2026. The GT2N Si-HD bitcell is about 0.0172 um^2 and the
  Si-HP cell is 84 nm x 224 nm (0.01882 um^2). Using the Si-HP aspect ratio
  with the Si-HD area gives about 80.3 nm x 214.2 nm per 6T bitcell.
- Bitcell parasitics: Wang et al. Fig. 13, GT2N Si-HD values: bitline
  281 ohm/cell and 42 aF/cell; wordline 308 ohm/cell and 143 aF/cell.
- Logic delay: GT2N w31_lvt Liberty inv_x1 (Cin 0.4694 fF). FO4 at 2 ps input
  slew is about 7.2 ps. Input pin cap uses 4 x inv_x1 Cin (about 1.88 fF).
- Array folding and efficiency: subarrays of 128 rows (the paper evaluates
  128 x 256 subarrays; rows are folded at 128 to keep the macro shape near
  square), and a CACTI-style array efficiency of 0.65 for 4096 bits or more
  and 0.40 for smaller macros. Multi-read-port cells assume 2 extra
  transistors per read port over the 6T cell (16T for 1W5R).
- Timing: Elmore WL and BL RC delay with the per-cell values above, plus
  2 x FO4 for sense/output and one FO4 per folded row block. Setup uses
  max(3 x FO4, 10% of access) and hold uses max(FO4, 5% of access).
  Output load slope uses the GT2N inv_x4 Liberty table (about 845 ps/pF).
- Macro size rounds width to the 0.042 um GT2N site and height to an odd
  multiple of 1.008 um, so top and bottom BPR rails sit on opposite
  row-boundary nets (bottom vss, top vdd).

All numbers are estimates, not characterized silicon or foundry data.

Run (inside openroad/orfs:latest):
  /opt/orfs-python/bin/python3 flow/tools/gen_gt2n_macros.py [--out-dir DIR]
"""
import argparse
import math
from pathlib import Path

import pya

FLOW = Path(__file__).resolve().parents[1]
ROOT = FLOW.parent
PLAT = ROOT / "pdk" / "gt2n_platform"
LEF_REL = Path("macros") / "lef" / "gt2n_sram_macros_placeholder.lef"
LIB_REL = Path("macros") / "lib" / "gt2n_sram_macros_placeholder_tt.lib"
GDS_REL = Path("gds") / "gt2n_sram_macros_placeholder.gds"
LEF_OUT = PLAT / LEF_REL
LIB_OUT = PLAT / LIB_REL
GDS_OUT = PLAT / GDS_REL

# Published / open-model inputs (see module docstring).
BITCELL_AREA_6T = 0.01721  # um^2, GT2N Si-HD baseline (arXiv:2608.22741)
BITCELL_ASPECT = 224.0 / 84.0  # height / width, GT2N Si-HP cell in Fig. 2
BL_R_OHM = 281.0  # ohm/cell, Si-HD, Fig. 13
BL_C_AF = 42.0  # aF/cell, Si-HD, Fig. 13
WL_R_OHM = 308.0  # ohm/cell, Si-HD, Fig. 13
WL_C_AF = 143.0  # aF/cell, Si-HD, Fig. 13
FO4_PS = 7.2  # ps, GT2N inv_x1 Liberty FO4
INV_CIN_PF = 0.0004694  # pF, GT2N inv_x1 input cap
PIN_CAP_PF = 4.0 * INV_CIN_PF  # 4 x inv_x1 input cap
CLK_CAP_PF = 8.0 * INV_CIN_PF  # 8 x inv_x1 input cap
OUT_LOAD_SLOPE_PS_PER_PF = 845.0  # ps/pF, GT2N inv_x4 Liberty slope
SUBARRAY_ROWS = 128
EFF_LARGE = 0.65  # bits >= 4096
EFF_SMALL = 0.40
SITE_W = 0.042
ROW_BOUNDARY = 1.008  # 7 x 0.144 um site row height
MIN_MACRO_W = 3.0
M4_PITCH = 0.042
PIN_MARGIN = 0.210

SRAMS = [
    {"name": "sram_1024x32", "depth": 1024, "width": 32, "extra_read_ports": 0,
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 10), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_512x32", "depth": 512, "width": 32, "extra_read_ports": 0,
     "ins": [("clk", 1), ("en", 1), ("we", 1), ("addr", 9), ("wdata", 32)],
     "outs": [("rdata", 32)], "read": "clk"},
    {"name": "sram_64x16_1w1r", "depth": 64, "width": 16, "extra_read_ports": 1,
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 16), ("raddr", 6)],
     "outs": [("rdata", 16)], "read": "comb"},
    {"name": "sram_64x32_1w5r", "depth": 64, "width": 32, "extra_read_ports": 5,
     "ins": [("clk", 1), ("wen", 1), ("waddr", 6), ("wdata", 32),
             ("raddr0", 6), ("raddr1", 6), ("raddr2", 6), ("raddr3", 6), ("raddr4", 6)],
     "outs": [("rdata0", 32), ("rdata1", 32), ("rdata2", 32),
              ("rdata3", 32), ("rdata4", 32)],
     "read": "comb"},
    {"name": "sram_4096x32_nr", "depth": 4096, "width": 32, "extra_read_ports": 16,
     "ins": [("clk", 1), ("wen", 1), ("waddr", 12), ("wdata", 32), ("raddr", 192)],
     "outs": [("rdata", 512)], "read": "comb"},
    {"name": "sram_dst_4096x32", "depth": 4096, "width": 32, "extra_read_ports": 5,
     "ins": [("clk", 1), ("fpu_we", 1), ("fpu_widx", 12), ("fpu_wdata", 32),
             ("sfpu_we", 1), ("sfpu_wbase", 12), ("sfpu_wdata", 2048),
             ("raddr0", 12), ("raddr1", 12), ("raddr2", 12), ("raddr3", 12),
             ("sfpu_rbase", 12)],
     "outs": [("rdata0", 32), ("rdata1", 32), ("rdata2", 32), ("rdata3", 32),
              ("sfpu_rdata", 2048)], "read": "comb"},
]


def floor_to(x, step):
    return math.floor(x / step + 1e-9) * step


def model_macro(m):
    """Estimate macro size and timing from published GT2N SRAM inputs."""
    depth, width = m["depth"], m["width"]
    # 6T single-port cell plus 2T per extra read port (8T-style read port).
    cell_area = BITCELL_AREA_6T * (6.0 + 2.0 * m["extra_read_ports"]) / 6.0
    cell_w = math.sqrt(cell_area / BITCELL_ASPECT)
    cell_h = cell_w * BITCELL_ASPECT
    rows = min(depth, SUBARRAY_ROWS)
    blocks = int(math.ceil(depth / rows))
    array_w = blocks * width * cell_w
    array_h = rows * cell_h
    bits = depth * width
    eff = EFF_LARGE if bits >= 4096 else EFF_SMALL
    area = array_w * array_h / eff
    scale = math.sqrt(1.0 / eff)
    sx = max(array_w * scale, MIN_MACRO_W)
    sy = area / sx
    sx = math.ceil(sx / SITE_W - 1e-9) * SITE_W
    # Odd multiple of row boundary: bottom vss and top vdd rails on opposite nets.
    n_bound = int(math.ceil(sy / ROW_BOUNDARY - 1e-9))
    if n_bound % 2 == 0:
        n_bound += 1
    sy = n_bound * ROW_BOUNDARY
    # Make sure the left and right edges have enough M4 pin tracks for all
    # bus bits. If needed, make the macro taller and keep the same area.
    nin = sum(bits for _, bits in m["ins"])
    nout = sum(bits for _, bits in m["outs"])
    ky0 = int(math.ceil(PIN_MARGIN / M4_PITCH))
    need = max(nin, nout)
    # Use every second M4 track so the default via pad fits between pins.
    min_h = (ky0 + 2 * (need - 1)) * M4_PITCH + PIN_MARGIN
    if sy < min_h:
        sy = min_h
        n_bound = int(math.ceil(sy / ROW_BOUNDARY - 1e-9))
        if n_bound % 2 == 0:
            n_bound += 1
        sy = n_bound * ROW_BOUNDARY
        sx = max(math.ceil((area / sy) / SITE_W - 1e-9) * SITE_W,
                 MIN_MACRO_W)
    m["size"] = (sx, sy)

    # Timing in ps. Distributed RC Elmore: 0.5 * R * C * n^2.
    t_wl = 0.5 * WL_R_OHM * WL_C_AF * 1e-6 * width * width
    t_bl = 0.5 * BL_R_OHM * BL_C_AF * 1e-6 * rows * rows
    t_dec = FO4_PS * math.log2(blocks) if blocks > 1 else 0.0
    t_acc = t_wl + t_bl + 2.0 * FO4_PS + t_dec
    m["access_ps"] = t_acc
    m["setup_ps"] = max(3.0 * FO4_PS, 0.10 * t_acc)
    m["hold_ps"] = max(FO4_PS, 0.05 * t_acc)
    return m


for _m in SRAMS:
    model_macro(_m)

LEF_HEADER = """# 2 nm ESTIMATED PREDICTIVE DATA -- SRAM macro LEF for the GT2N-derived prototype.
# NOT foundry data. NOT valid for sign-off, tape-out, or fabrication.
# Estimated abstracts from published GT2N 2 nm SRAM and analytical model inputs.
VERSION 5.8 ;
BUSBITCHARS "[]" ;
DIVIDERCHAR "/" ;

"""

LIB_HEADER = """/* 2 nm ESTIMATED PREDICTIVE DATA -- SRAM macro Liberty for the GT2N-derived prototype.
   NOT foundry data. NOT valid for sign-off, tape-out, or fabrication.
   Estimated timing and area models from published GT2N 2 nm SRAM inputs. */
library (gt2n_sram_macros_estimated_tt) {
  comment : "2 nm ESTIMATED PREDICTIVE SRAM macro library (GT2N-derived model; NOT for sign-off)";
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

def in_constraints(m):
    s = m["setup_ps"]
    h = m["hold_ps"]
    return """      timing () {
        related_pin : "clk";
        timing_type : setup_rising;
        rise_constraint (constraint_template_2x2) {
          values ("%.2f, %.2f", "%.2f, %.2f");
        }
        fall_constraint (constraint_template_2x2) {
          values ("%.2f, %.2f", "%.2f, %.2f");
        }
      }
      timing () {
        related_pin : "clk";
        timing_type : hold_rising;
        rise_constraint (constraint_template_2x2) {
          values ("%.2f, %.2f", "%.2f, %.2f");
        }
        fall_constraint (constraint_template_2x2) {
          values ("%.2f, %.2f", "%.2f, %.2f");
        }
      }""" % (s, 1.3 * s, 1.15 * s, 1.5 * s,
              s, 1.3 * s, 1.15 * s, 1.5 * s,
              h, 1.25 * h, 1.2 * h, 1.45 * h,
              h, 1.25 * h, 1.2 * h, 1.45 * h)


def out_timing(m, rel, ttype):
    base = m["access_ps"]
    d_load = OUT_LOAD_SLOPE_PS_PER_PF * (0.050 - 0.001)
    r0, r1 = base, base + d_load
    r2, r3 = 1.05 * r0, 1.05 * r1
    f0, f1 = 0.95 * r0, 0.95 * r1
    f2, f3 = 0.95 * r2, 0.95 * r3
    tr0, tr1 = 0.30 * r0, 0.30 * r1
    tr2, tr3 = 0.30 * r2, 0.30 * r3
    tf0, tf1 = 0.29 * f0, 0.29 * f1
    tf2, tf3 = 0.29 * f2, 0.29 * f3
    return """      timing () {{
        related_pin : "{rel}";
        timing_type : {ttype};
        cell_rise (delay_template_2x2) {{
          values ("{r0:.2f}, {r1:.2f}", "{r2:.2f}, {r3:.2f}");
        }}
        cell_fall (delay_template_2x2) {{
          values ("{f0:.2f}, {f1:.2f}", "{f2:.2f}, {f3:.2f}");
        }}
        rise_transition (delay_template_2x2) {{
          values ("{tr0:.2f}, {tr1:.2f}", "{tr2:.2f}, {tr3:.2f}");
        }}
        fall_transition (delay_template_2x2) {{
          values ("{tf0:.2f}, {tf1:.2f}", "{tf2:.2f}, {tf3:.2f}");
        }}
      }}""".format(rel=rel, ttype=ttype,
                   r0=r0, r1=r1, r2=r2, r3=r3,
                   f0=f0, f1=f1, f2=f2, f3=f3,
                   tr0=tr0, tr1=tr1, tr2=tr2, tr3=tr3,
                   tf0=tf0, tf1=tf1, tf2=tf2, tf3=tf3)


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


PIN_LEN = 0.042
M4_PIN_HEIGHT = 0.021
M4_PIN_HALF = M4_PIN_HEIGHT / 2.0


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
        out.append(f"# 2 nm estimated predictive macro: {name}")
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
                    out.append("    pin (clk) {\n      direction : input;\n"
                               "      clock : true;\n"
                               "      capacitance : %.6f;\n"
                               "      max_transition : 200.0;\n    }" % CLK_CAP_PF)
                else:
                    setup = in_constraints(m) if (not async_read or nm in (
                        "wen", "fpu_we", "sfpu_we")) else ""
                    out.append(f"""    pin ({nm}) {{
      direction : input;
      capacitance : {PIN_CAP_PF:.6f};
      max_transition : 200.0;""" + setup + "\n    }")
            else:
                setup = in_constraints(m) if (not async_read or nm in (
                    "waddr", "wdata", "fpu_widx", "fpu_wdata",
                    "sfpu_wbase", "sfpu_wdata")) else ""
                out.append(f"""    bus ({nm}) {{
      bus_type : bus{bits};
      direction : input;
      capacitance : {PIN_CAP_PF:.6f};
      max_transition : 200.0;""" + setup + "\n    }")
        for nm, bits in m["outs"]:
            if async_read:
                if nm == "sfpu_rdata":
                    rel = "sfpu_rbase"
                elif nm.startswith("rdata"):
                    rel = "raddr" + nm[len("rdata"):]
                else:
                    rel = "raddr" + nm.replace("rdata", "")
                tb = out_timing(m, rel, "combinational")
            else:
                tb = out_timing(m, "clk", "rising_edge")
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
        # Cell boundary and estimated-predictive label on the GT2N boundary layer.
        cell.shapes(l_boundary).insert(pya.Box(0, 0, U(sx), U(sy)))
        cell.shapes(l_boundary).insert(
            pya.Text("2NM_ESTIMATED_PREDICTIVE_GT2N_" + m["name"],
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
    global LEF_OUT, LIB_OUT, GDS_OUT
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out-dir", default=str(PLAT),
                    help="output platform folder (default: pdk/gt2n_platform)")
    args = ap.parse_args()
    out = Path(args.out_dir)
    LEF_OUT = out / LEF_REL
    LIB_OUT = out / LIB_REL
    GDS_OUT = out / GDS_REL
    for m in SRAMS:
        print("%s: %.3f x %.3f um, access %.1f ps, setup %.1f ps, hold %.1f ps" %
              (m["name"], m["size"][0], m["size"][1], m["access_ps"],
               m["setup_ps"], m["hold_ps"]))
    gen_lef()
    gen_lib()
    gen_gds()
    print("wrote", LEF_OUT)
    print("wrote", LIB_OUT)
    print("wrote", GDS_OUT)


if __name__ == "__main__":
    main()

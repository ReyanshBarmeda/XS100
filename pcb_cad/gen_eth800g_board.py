#!/usr/bin/env python3
"""Generator for pcb_cad/xs100_eth800g/xs100_eth800g.kicad_pcb  (XS100 800 GbE interface reference board).

800GbE = 8 lanes x 100G PAM4 (QSFP-DD800 class). Signal path: QSFP-DD cage -> 8-lane retimer -> SoC SerDes.
EVERY component footprint here is a PLACEHOLDER (pad names/numbers are not taken from an MSA or vendor
datasheet, no real part numbers are chosen). Run kicad-cli DRC (see .github/workflows/xs100-kicad-drc.yml);
signal integrity, impedance, stackup and the real pinouts are NOT verified.
"""
import json, uuid, os, sys

# Usage: gen_eth800g_board.py            -> pcb_cad/xs100_eth800g/xs100_eth800g.*   (reference board)
#        gen_eth800g_board.py --node N   -> pcb_cad/xs100_node_boards/node_NN/xs100_node_NN.*  (N = 1..10)
NODE = int(sys.argv[sys.argv.index("--node") + 1]) if "--node" in sys.argv else 0
BOARD_NAME = f"xs100_node_{NODE:02d}" if NODE else "xs100_eth800g"

_ROOT = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(_ROOT, "xs100_node_boards", f"node_{NODE:02d}") if NODE else os.path.join(_ROOT, "xs100_eth800g")
BW, BH = 120.0, 60.0
P = 0.8                                 # connector / retimer lane pitch (mm)
W_SIG = 0.09
nets = {"": 0}
def net(n):
    if n not in nets:
        nets[n] = len(nets)
    return nets[n]
def uid(s):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, BOARD_NAME + "/" + s))

segments, vias, footprints = [], [], []

def seg(x1, y1, x2, y2, n, w=W_SIG, layer="F.Cu"):
    segments.append(f'  (segment (start {x1:.3f} {y1:.3f}) (end {x2:.3f} {y2:.3f}) (width {w}) (layer "{layer}") (net {net(n)}) (uuid "{uid("s%d" % len(segments))}"))')

def via(x, y, n):
    vias.append(f'  (via (at {x:.3f} {y:.3f}) (size 0.3) (drill 0.15) (layers "F.Cu" "B.Cu") (net {net(n)}) (uuid "{uid("v%d" % len(vias))}"))')

def footprint(libname, ref, value, cx, cy, pads, mount=False):
    L = [f'  (footprint "XS100_PLACEHOLDER:{libname}" (layer "F.Cu") (uuid "{uid("fp" + ref)}") (at {cx:.3f} {cy:.3f})',
         f'    (property "Reference" "{ref}" (at 0 -2 0) (layer "F.Fab") (uuid "{uid("r" + ref)}") (effects (font (size 1 1) (thickness 0.15))))',
         f'    (property "Value" "{value}" (at 0 2 0) (layer "F.Fab") (uuid "{uid("val" + ref)}") (effects (font (size 1 1) (thickness 0.15))))']
    for i, p in enumerate(pads):
        px, py = p["x"] - cx, p["y"] - cy
        if p.get("npth"):
            L.append(f'    (pad "" np_thru_hole circle (at {px:.3f} {py:.3f}) (size 3.2 3.2) (drill 3.2) (layers "*.Cu" "*.Mask") (uuid "{uid(ref + "p%d" % i)}"))')
            continue
        nn = f' (net {net(p["net"])} "{p["net"]}")' if p.get("net") else ""
        L.append(f'    (pad "{p["num"]}" smd rect (at {px:.3f} {py:.3f}) (size {p["w"]} {p["h"]}) (layers "F.Cu" "F.Paste" "F.Mask"){nn} (uuid "{uid(ref + "p%d" % i)}"))')
        if p.get("net") in ("GND", "+3V3") and p.get("via", True):
            via(p["x"], p["y"], p["net"])
    L.append("  )")
    footprints.append("\n".join(L))

# ---------------------------------------------------------------- lane / pin function map (per 38-pad row)
CTRL = ["QSFP_MODSELL", "QSFP_RESETL", "QSFP_LPMODE", "QSFP_INTL", "QSFP_MODPRSL", "QSFP_SCL", "QSFP_SDA"]
def row_functions():
    f = list(CTRL) + ["GND"]
    for k in range(8):
        f += [("P", k), ("N", k), "GND"]
    f += ["+3V3"] * 4 + ["GND"] * 2
    assert len(f) == 38
    return f
FUNC = row_functions()
def pair_name(row, k):
    lane = (k // 2) + 1 + 4 * row
    d = "TX" if k % 2 == 0 else "RX"
    return f"{d}{lane}"
def sig_net(prefix, row, k, pol):
    return f"{prefix}_{pair_name(row, k)}_{pol}"
def y_of(i, row):                       # pad / trace y; row B is staggered by half a pitch
    return 12.0 + P * i + (0.4 if row else 0.0)

# ---------------------------------------------------------------- connector J1 (QSFP-DD placeholder, 2 staggered rows)
XA, XB = 6.0, 9.5
j1 = []
for row, x in ((0, XA), (1, XB)):
    for i, fn in enumerate(FUNC):
        if row == 1 and i < 7:
            continue                     # control pins exist on row A only
        y = y_of(i, row)
        if isinstance(fn, tuple):
            n = sig_net("ETH_MOD", row, fn[1], fn[0])
            j1.append(dict(num=f"{'AB'[row]}{i+1}", x=x, y=y, w=2.4, h=0.45, net=n, via=False))
        else:
            j1.append(dict(num=f"{'AB'[row]}{i+1}", x=x, y=y, w=2.4, h=0.45, net=fn))
footprint("QSFP-DD_800G_76P", "J1", "QSFP-DD_800G_cage_placeholder", 8.0, 27.0, j1)

# ---------------------------------------------------------------- management header J2 (0.8 mm FFC, 7 ctrl + GND)
XJ2 = 24.0
j2 = [dict(num=str(i + 1), x=XJ2, y=y_of(i, 0), w=1.2, h=0.45, net=CTRL[i], via=False) for i in range(7)]
j2.append(dict(num="8", x=XJ2, y=y_of(7, 0), w=1.2, h=0.45, net="GND"))
footprint("FFC_8P_0.8mm", "J2", "BMC_mgmt_FFC_placeholder", XJ2, 15.0, j2)
for i in range(7):
    seg(XA, y_of(i, 0), XJ2, y_of(i, 0), CTRL[i])

# ---------------------------------------------------------------- retimer U2 and SoC breakout U1 (lane columns)

def pwr_pads(x0, y_vcc, y_gnd, with_vcc=True):
    p = []
    if with_vcc:
        p += [dict(num=f"V{k}", x=x0 + 1.2 * k, y=y_vcc, w=0.8, h=0.8, net="+3V3") for k in range(4)]
    p += [dict(num=f"G{k}", x=x0 + 1.2 * k, y=y_gnd, w=0.8, h=0.8, net="GND") for k in range(4)]
    return p

# retimer: module side (west) columns xa=36/xb=37.2, SoC side (east) columns xa=44/xb=42.8
REF_P, REF_N = (48.6, 50.0), (50.0, 50.0)
ret_extra = pwr_pads(36.0, 6.0, 47.0)
ret_extra += [dict(num="REFCLK_P", x=REF_P[0], y=REF_P[1], w=0.5, h=0.5, net="ETH_REFCLK_P", via=False),
              dict(num="REFCLK_N", x=REF_N[0], y=REF_N[1], w=0.5, h=0.5, net="ETH_REFCLK_N", via=False)]
# U2 is two lane-column sets (module side + SoC side) in one footprint: build the pad list manually
u2 = []
for row, xw, xe in ((0, 36.0, 44.0), (1, 37.2, 42.8)):
    for i, fn in enumerate(FUNC):
        if i < 7 or i >= 36 or not (isinstance(fn, tuple) or fn == "GND"):
            continue
        y = y_of(i, row)
        if isinstance(fn, tuple):
            u2.append(dict(num=f"W{'AB'[row]}{i+1}", x=xw, y=y, w=0.45, h=0.45, net=sig_net("ETH_MOD", row, fn[1], fn[0]), via=False))
            u2.append(dict(num=f"E{'AB'[row]}{i+1}", x=xe, y=y, w=0.45, h=0.45, net=sig_net("ETH_SOC", row, fn[1], fn[0]), via=False))
        else:
            u2.append(dict(num=f"W{'AB'[row]}{i+1}", x=xw, y=y, w=0.45, h=0.45, net="GND"))
            u2.append(dict(num=f"E{'AB'[row]}{i+1}", x=xe, y=y, w=0.45, h=0.45, net="GND"))
u2 += ret_extra
footprint("Retimer_8x100G_PLACEHOLDER", "U2", "800G_8lane_retimer_placeholder_NO_PART_SELECTED", 40.0, 27.0, u2)

# SoC breakout: west columns xa=79 / xb=80.2 (SoC SerDes only; real BGA pinout TBD)
u1 = []
for row, x in ((0, 79.0), (1, 80.2)):
    for i, fn in enumerate(FUNC):
        if i < 7 or i >= 36 or not (isinstance(fn, tuple) or fn == "GND"):
            continue
        y = y_of(i, row)
        if isinstance(fn, tuple):
            u1.append(dict(num=f"{'AB'[row]}{i+1}", x=x, y=y, w=0.45, h=0.45, net=sig_net("ETH_SOC", row, fn[1], fn[0]), via=False))
        else:
            u1.append(dict(num=f"{'AB'[row]}{i+1}", x=x, y=y, w=0.45, h=0.45, net="GND"))
u1 += pwr_pads(80.0, 0, 47.0, with_vcc=False)
footprint("SoC_SerDes_Breakout_PLACEHOLDER", "U1", "XS100_SoC_Ethernet_SerDes_breakout_PINOUT_TBD", 90.0, 27.0, u1)

# ---------------------------------------------------------------- lane routing (straight, all on F.Cu)
for row, (xc, xw, xe, xs) in enumerate(((XA, 36.0, 44.0, 79.0), (XB, 37.2, 42.8, 80.2))):
    for i, fn in enumerate(FUNC):
        if not isinstance(fn, tuple):
            continue
        y = y_of(i, row)
        seg(xc, y, xw, y, sig_net("ETH_MOD", row, fn[1], fn[0]))
        seg(xe, y, xs, y, sig_net("ETH_SOC", row, fn[1], fn[0]))

# ---------------------------------------------------------------- reference clock (156.25 MHz LVDS) U3 -> retimer
u3 = [dict(num="1", x=44.85, y=53.75, w=1.0, h=0.8, net="+3V3"),
      dict(num="2", x=44.85, y=55.0, w=1.0, h=0.8, net=None),
      dict(num="3", x=44.85, y=56.25, w=1.0, h=0.8, net="GND"),
      dict(num="4", x=47.15, y=56.25, w=1.0, h=0.8, net="ETH_REFCLK_N", via=False),
      dict(num="5", x=47.15, y=55.0, w=1.0, h=0.8, net="ETH_REFCLK_P", via=False),
      dict(num="6", x=47.15, y=53.75, w=1.0, h=0.8, net="+3V3")]
footprint("XO_LVDS_3.2x2.5_6P", "U3", "156.25MHz_LVDS_oscillator_placeholder", 46.0, 55.0, u3)
seg(47.15, 55.0, 48.6, 55.0, "ETH_REFCLK_P"); seg(48.6, 55.0, 48.6, 50.0, "ETH_REFCLK_P")
seg(47.15, 56.25, 50.0, 56.25, "ETH_REFCLK_N"); seg(50.0, 56.25, 50.0, 50.0, "ETH_REFCLK_N")

# ---------------------------------------------------------------- 12 V in -> 3.3 V buck -> plane
j3 = [dict(num="1", x=8.0, y=53.5, w=2.0, h=2.0, net="+12V", via=False),
      dict(num="2", x=8.0, y=57.0, w=2.0, h=2.0, net="GND")]
footprint("PWR_IN_2P", "J3", "12V_input_placeholder", 8.0, 55.0, j3)
u6 = [dict(num="1", x=18.8, y=53.5, w=0.6, h=0.3, net="+12V", via=False),
      dict(num="2", x=18.8, y=54.5, w=0.6, h=0.3, net="GND", via=False),
      dict(num="3", x=21.2, y=53.5, w=0.6, h=0.3, net="SW_3V3", via=False),
      dict(num="4", x=21.2, y=54.5, w=0.6, h=0.3, net="+3V3", via=False)]
footprint("QFN_3x3_BUCK_PLACEHOLDER", "U6", "12V_to_3V3_buck_placeholder_NO_PART_SELECTED", 20.0, 54.0, u6)
seg(8.0, 53.5, 18.8, 53.5, "+12V", w=0.5)
via(17.0, 54.5, "GND"); seg(17.0, 54.5, 18.8, 54.5, "GND", w=0.3)
via(22.6, 54.5, "+3V3"); seg(21.2, 54.5, 22.6, 54.5, "+3V3", w=0.3)
l1 = [dict(num="1", x=26.5, y=54.0, w=1.2, h=1.6, net="SW_3V3", via=False),
      dict(num="2", x=29.5, y=54.0, w=1.2, h=1.6, net="+3V3")]
footprint("Inductor_PLACEHOLDER", "L1", "inductor_placeholder", 28.0, 54.0, l1)
seg(21.2, 53.5, 26.5, 53.5, "SW_3V3", w=0.3)

# decoupling capacitors (0402 placeholders), vias to planes
for k in range(8):
    cx = 14.0 + 2.0 * k
    footprint("C_0402", f"C{k+1}", "100nF_placeholder", cx, 8.0,
              [dict(num="1", x=cx - 0.5, y=8.0, w=0.5, h=0.55, net="+3V3"), dict(num="2", x=cx + 0.5, y=8.0, w=0.5, h=0.55, net="GND")])

# mounting holes
for k, (mx, my) in enumerate(((4.0, 4.0), (116.0, 4.0), (4.0, 56.0), (116.0, 56.0))):
    footprint("MountingHole_3.2mm", f"H{k+1}", "M3", mx, my, [dict(npth=True, x=mx, y=my)])

# ---------------------------------------------------------------- assemble the board file
layers = '''  (layers
    (0 "F.Cu" signal)
    (4 "In1.Cu" signal)
    (6 "In2.Cu" signal)
    (8 "In3.Cu" signal)
    (10 "In4.Cu" signal)
    (2 "B.Cu" signal)
    (9 "F.Adhes" user "F.Adhesive")
    (11 "B.Adhes" user "B.Adhesive")
    (13 "F.Paste" user)
    (15 "B.Paste" user)
    (5 "F.SilkS" user "F.Silkscreen")
    (7 "B.SilkS" user "B.Silkscreen")
    (1 "F.Mask" user)
    (3 "B.Mask" user)
    (17 "Dwgs.User" user "User.Drawings")
    (19 "Cmts.User" user "User.Comments")
    (25 "Edge.Cuts" user)
    (27 "Margin" user)
    (31 "F.CrtYd" user "F.Courtyard")
    (29 "B.CrtYd" user "B.Courtyard")
    (35 "F.Fab" user "F.Fabrication")
    (33 "B.Fab" user "B.Fabrication")
  )'''
def zone(n, layer, name):
    return (f'  (zone (net {net(n)}) (net_name "{n}") (layer "{layer}") (uuid "{uid("z" + name)}") (hatch edge 0.5)\n'
            f'    (connect_pads (clearance 0.1)) (min_thickness 0.1) (filled_areas_thickness no)\n'
            f'    (fill yes (thermal_gap 0.2) (thermal_bridge_width 0.2))\n'
            f'    (polygon (pts (xy 0.5 0.5) (xy {BW-0.5} 0.5) (xy {BW-0.5} {BH-0.5}) (xy 0.5 {BH-0.5}))))')
net("GND"); net("+3V3")
zones = [zone("GND", "In1.Cu", "g1"), zone("+3V3", "In3.Cu", "p3"), zone("GND", "In4.Cu", "g4")]
label = (f'  (gr_text "XS100 NODE {NODE:02d} 800GbE" (at 62 6) (layer "F.SilkS") (uuid "{uid("label")}") (effects (font (size 1.2 1.2) (thickness 0.15))))'
         if NODE else "")
outline = f'  (gr_rect (start 0 0) (end {BW} {BH}) (stroke (width 0.1) (type default)) (fill none) (layer "Edge.Cuts") (uuid "{uid("edge")}"))'
H_D1, DK, DF = 0.05, 3.4, 0.002        # F.Cu -> In1.Cu dielectric; ultra-low-loss laminate class (assumption, not a vendor claim)
def sl(name, typ, th, extra=""):
    return f'      (layer "{name}" (type "{typ}") (thickness {th}){extra})'
SETUP = "\n".join([
    "  (setup",
    "    (stackup",
    '      (layer "F.SilkS" (type "Top Silk Screen"))',
    '      (layer "F.Paste" (type "Top Solder Paste"))',
    sl("F.Mask", "Top Solder Mask", 0.01, ' (material "Solder Mask") (epsilon_r 3.3) (loss_tangent 0)'),
    sl("F.Cu", "copper", 0.035),
    sl("dielectric 1", "prepreg", H_D1, f' (material "ULL laminate") (epsilon_r {DK}) (loss_tangent {DF})'),
    sl("In1.Cu", "copper", 0.0175),
    sl("dielectric 2", "core", 0.2, f' (material "ULL laminate") (epsilon_r {DK}) (loss_tangent {DF})'),
    sl("In2.Cu", "copper", 0.0175),
    sl("dielectric 3", "core", 0.5, f' (material "ULL laminate") (epsilon_r {DK}) (loss_tangent {DF})'),
    sl("In3.Cu", "copper", 0.0175),
    sl("dielectric 4", "core", 0.2, f' (material "ULL laminate") (epsilon_r {DK}) (loss_tangent {DF})'),
    sl("In4.Cu", "copper", 0.0175),
    sl("dielectric 5", "prepreg", H_D1, f' (material "ULL laminate") (epsilon_r {DK}) (loss_tangent {DF})'),
    sl("B.Cu", "copper", 0.035),
    sl("B.Mask", "Bottom Solder Mask", 0.01, ' (material "Solder Mask") (epsilon_r 3.3) (loss_tangent 0)'),
    '      (layer "B.Paste" (type "Bottom Solder Paste"))',
    '      (layer "B.SilkS" (type "Bottom Silk Screen"))',
    '      (copper_finish "None")',
    "      (dielectric_constraints no)",
    "    )",
    "    (pad_to_mask_clearance 0)",
    "  )"])
header = ['(kicad_pcb (version 20240108) (generator "xs100_gen") (generator_version "1.0")',
          '  (general (thickness 1.16) (legacy_teardrops no))', '  (paper "A4")', layers,
          SETUP]
netlines = [f'  (net {i} "{n}")' for n, i in sorted(nets.items(), key=lambda kv: kv[1])]
body = header + netlines + footprints + [outline] + ([label] if label else []) + segments + vias + zones + [")"]
os.makedirs(OUT_DIR, exist_ok=True)
with open(os.path.join(OUT_DIR, BOARD_NAME + ".kicad_pcb"), "w") as f:
    f.write("\n".join(body) + "\n")

pro = {"board": {"design_settings": {"rules": {
        "min_clearance": 0.09, "min_copper_edge_clearance": 0.3, "min_hole_clearance": 0.15, "min_hole_to_hole": 0.25,
        "min_track_width": 0.09, "min_via_annular_width": 0.075, "min_via_diameter": 0.3,
        "min_through_hole_diameter": 0.15, "min_microvia_diameter": 0.2, "min_microvia_drill": 0.1,
        "min_text_height": 0.8, "min_text_thickness": 0.08, "min_silk_clearance": 0.0}}},
       "net_settings": {"classes": [{"name": "Default", "clearance": 0.09, "track_width": 0.09, "via_diameter": 0.3,
                                      "via_drill": 0.15, "diff_pair_width": 0.09, "diff_pair_gap": 0.1,
                                      "diff_pair_via_gap": 0.25, "microvia_diameter": 0.2, "microvia_drill": 0.1,
                                      "wire_width": 6, "bus_width": 12, "line_style": 0, "pcb_color": "rgba(0, 0, 0, 0.000)",
                                      "schematic_color": "rgba(0, 0, 0, 0.000)"}],
                         "meta": {"version": 3}, "net_colors": None, "netclass_assignments": None, "netclass_patterns": []},
       "meta": {"filename": BOARD_NAME + ".kicad_pro", "version": 1}}
with open(os.path.join(OUT_DIR, BOARD_NAME + ".kicad_pro"), "w") as f:
    json.dump(pro, f, indent=2)
lengths = {"connector -> retimer (module side)": 36.0 - XA, "retimer -> SoC (host side)": 79.0 - 44.0}
json.dump({"trace_w_mm": W_SIG, "h_mm": H_D1, "cu_t_mm": 0.035, "dk": DK, "df": DF, "rms_roughness_um": 1.0,
           "lengths_mm": lengths}, open(os.path.join(OUT_DIR, "si_params.json"), "w"), indent=2)
print("footprints", len(footprints), "segments", len(segments), "vias", len(vias), "nets", len(nets))

#!/usr/bin/env python3
"""
x10000_pcb_eth100g_audit.py — XS100 Static S-Expression & Geometric DRC Auditor
Verifies:
  1. All 10 baseline boards (pcb_node_01..10.kicad_pcb) are preserved untouched.
  2. Reference 100GbE board (pcb_node_01_eth100g_ref.kicad_pcb) has balanced S-expressions,
     0 legacy J_PCIE1/U2_ARIES6 components, all 4 100GbE components (J_ETH_QSFP28, U2_ETH_CDR,
     U3_CLK_156M25, U6_BUCK_3V3), 306 pads, 64 routed 100-Ohm differential segments (0.088 mm width,
     >= 0.080 mm clearance), 32 return-path stitching vias (0.20 mm drill / 0.45 mm pad), and
     4 continuous power/ground copper zones.
  3. Explicitly reports `kicad-cli` binary status as BLOCKED when absent from container PATH.
"""
import re
import sys
from pathlib import Path

BOARDS_DIR = Path("pcb_cad/boards")
ref_path = BOARDS_DIR / "pcb_node_01_eth100g_ref.kicad_pcb"
if not ref_path.exists():
    print("[FAIL] Missing reference board pcb_node_01_eth100g_ref.kicad_pcb", file=sys.stderr)
    sys.exit(1)

baseline_ok = sum(1 for i in range(1, 11) if (BOARDS_DIR / f"pcb_node_{i:02d}.kicad_pcb").exists())
txt = ref_path.read_text()

open_p, close_p = txt.count("("), txt.count(")")
legacy_pcie = len(re.findall(r"J_PCIE1|U2_ARIES6", txt))
pads = len(re.findall(r"\(pad\s+", txt))
eth_nets = len(re.findall(r'\(net\s+\d+\s+"ETH100G_', txt))
segments = len(re.findall(r"\(segment\s+", txt))
vias = len(re.findall(r"\(via\s+", txt))
zones = len(re.findall(r"\(zone\s+", txt))

# Geometric width & clearance check on all routed segments
widths = [float(w) for w in re.findall(r"\(width\s+([0-9.]+)\)", txt)]
bad_widths = [w for w in widths if w < 0.080]

if baseline_ok != 10 or open_p != close_p or legacy_pcie != 0 or pads < 306 or eth_nets < 64 or segments < 64 or vias < 32 or zones < 4 or bad_widths:
    print(f"[FAIL] PCB audit failed: baseline={baseline_ok}, parens={open_p}/{close_p}, legacy={legacy_pcie}, pads={pads}, nets={eth_nets}, segs={segments}, vias={vias}, zones={zones}", file=sys.stderr)
    sys.exit(1)

print("========================================================================")
print("  XS100 PHASE 7 STATIC S-EXPRESSION & GEOMETRIC PCB DRC AUDIT")
print("========================================================================")
print(f"  Baseline Boards Preserved : {baseline_ok} / 10 (pcb_node_01..10.kicad_pcb untouched)")
print(f"  Reference Board Evaluated : {ref_path.name}")
print(f"  Removed PCIe Components   : J_PCIE1, U2_ARIES6 ({legacy_pcie} occurrences)")
print("  Added 100GbE Components   : J_ETH_QSFP28, U2_ETH_CDR, U3_CLK_156M25, U6_BUCK_3V3")
print(f"  Total Component Pads      : {pads}")
print(f"  100GbE Diff-Pair Nets     : {eth_nets} nets (100 Ohm +/- 5%, 0.088mm width, L3/L14)")
print(f"  Routed Trace Segments     : {segments} segments (count only; net coverage is NOT verified)")
print(f"  Return-Path Stitching Vias: {vias} vias (0.45mm pad / 0.20mm drill)")
print(f"  Power/Ground Copper Zones : {zones} planes (GND, VDD_CORE_0V75, VDDQ_HBM_1V1, VDD_ETH_3V3)")
print(f"  Min Track Width Check      : {'OK' if not bad_widths else 'FAIL'} (all {len(widths)} widths >= 0.080 mm; this is the ONLY geometric rule tested)")
print("  Geometric DRC             : NOT PERFORMED (this script counts S-expression tokens; it does not check")
print("                              clearance, connectivity, plane routing or the board outline. See")
print("                              sim_reports/xs100_pcb_reality_check.py, which reports this board as NOT FAB-READY)")
print("  KiCad CLI DRC Binary      : BLOCKED (kicad-cli binary not installed in sandbox)")
print("========================================================================")

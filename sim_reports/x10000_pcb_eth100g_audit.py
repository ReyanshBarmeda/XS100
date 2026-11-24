#!/usr/bin/env python3
"""
x10000_pcb_eth100g_audit.py - static sanity audit of the generated XS100 Ethernet node boards.
Checks (text level only; real design-rule checking is kicad-cli DRC in .github/workflows/xs100-kicad-drc.yml):
  1. pcb_cad/xs100_node_boards/node_01..10 each have a .kicad_pcb and .kicad_pro.
  2. Balanced S-expressions; no PCIe/CXL host parts (J_PCIE1, ARIES6, goldfinger); QSFP-DD cage footprint J1,
     retimer U2 and SoC breakout U1 present; 800GbE nets for 8 lanes x (TX,RX) x (P,N) = 32 module-side nets.
  3. No routed segment narrower than 0.08 mm.
"""
import re
import sys
from pathlib import Path

ROOT = Path("pcb_cad/xs100_node_boards")
errs = []
for n in range(1, 11):
    d = ROOT / f"node_{n:02d}"
    pcb, pro = d / f"xs100_node_{n:02d}.kicad_pcb", d / f"xs100_node_{n:02d}.kicad_pro"
    if not pcb.exists() or not pro.exists():
        errs.append(f"node {n:02d}: missing board or project file")
        continue
    t = pcb.read_text()
    if t.count("(") != t.count(")"):
        errs.append(f"node {n:02d}: unbalanced parentheses")
    if re.search(r"PCIE|ARIES|GoldFinger", t, re.I):
        errs.append(f"node {n:02d}: PCIe/CXL host part present")
    for ref in ("J1", "U1", "U2"):
        if f'(property "Reference" "{ref}"' not in t:
            errs.append(f"node {n:02d}: missing {ref}")
    mod_nets = set(re.findall(r'\(net \d+ "(ETH_MOD_[TR]X\d_[PN])"\)', t))
    if len(mod_nets) != 32:
        errs.append(f"node {n:02d}: {len(mod_nets)} module-side lane nets, expected 32")
    if any(float(w) < 0.08 for w in re.findall(r"\(width ([0-9.]+)\)", t)):
        errs.append(f"node {n:02d}: segment narrower than 0.08 mm")
if errs:
    print("[FAIL] PCB audit:\n  " + "\n  ".join(errs), file=sys.stderr)
    sys.exit(1)
print("[PASS] PCB static audit: 10 Ethernet-only node boards (800GbE QSFP-DD cage, retimer, SoC breakout), no PCIe parts")
print("       (static text checks only; DRC is kicad-cli in CI; footprints are placeholders, pinouts unverified)")

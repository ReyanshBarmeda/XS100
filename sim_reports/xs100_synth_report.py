#!/usr/bin/env python3
"""Summarise a Yosys+ABC run: cell count, area (um^2, sky130_fd_sc_hd), ABC critical-path delay and logic levels.
Numbers are for a 130 nm open PDK at the typical corner: useful for gate counts and relative depth, NOT for a
modern-node frequency claim."""
import re, sys
log, stat, name = sys.argv[1], sys.argv[2], sys.argv[3]
txt = open(log, errors="replace").read()
print(f"== {name} ==")
for m in re.finditer(r"ABC:.*?(Delay\s*=\s*[\d.]+\s*ps).*", txt):
    print("  ", m.group(0).strip()[:200])
for m in re.finditer(r"ABC: WireLoad.*", txt):
    print("  ", m.group(0).strip()[:200])
try:
    st = open(stat, errors="replace").read()
    for line in st.splitlines():
        if re.search(r"Number of cells|Chip area|cells$|flop|dfxtp|dfrtp", line):
            print("  ", line.strip())
except OSError as e:
    print("   no stat file:", e)
for m in re.finditer(r"(Longest topological path.*|Delay\s*=.*)", txt):
    print("  ", m.group(0).strip()[:200])
errs = [l for l in txt.splitlines() if "ERROR" in l]
if errs:
    print("   yosys errors:", *errs[:5], sep="\n     ")

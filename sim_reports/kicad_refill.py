#!/usr/bin/env python3
"""Fill all copper zones of a .kicad_pcb with KiCad's pcbnew python API and save to a new file (for DRC)."""
import sys, pcbnew
src, dst = sys.argv[1], sys.argv[2]
b = pcbnew.LoadBoard(src)
pcbnew.ZONE_FILLER(b).Fill(b.Zones())
pcbnew.SaveBoard(dst, b)
print(f"filled {len(list(b.Zones()))} zones -> {dst}")

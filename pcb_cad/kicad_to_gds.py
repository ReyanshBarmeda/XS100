#!/usr/bin/env python3
"""Convert the XS100 KiCad boards into one GDSII footprint layout of the whole 10-board system.

Reads: pcb_cad/xs100_node_boards/node_01..10, pcb_cad/xs100_eth800g, pcb_cad/gb300_10slot_copper_backplane.
Writes: pcb_cad/gds/xs100_system_footprint.gds   (1 GDS user unit = 1 um; KiCad mm -> um; KiCad y axis flipped)

This is a PCB *footprint* view (board outlines, pads, tracks, vias, reference labels), not chip silicon.
The boards in the repo are placeholder-level designs (footprints are named *_PLACEHOLDER, SoC pinout TBD).
The way the boards are arranged in the TOP cell is a drawing layout only, not a mechanical assembly.

Layers (layer, datatype): 1 Edge.Cuts | 2 F.Cu track | 3 B.Cu track | 4 F.Cu pad | 5 B.Cu pad | 6 via
                          7 reference / board text | 8 footprint pad bounding box | 9 footprint origin marker
usage: python3 pcb_cad/kicad_to_gds.py        (needs: pip install gdstk)
"""
import math, os, re, sys
import gdstk

ROOT = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(ROOT, "gds", "xs100_system_footprint.gds")
UM = 1000.0  # mm -> um

def parse(text):
    toks = re.findall(r'\(|\)|"(?:[^"\\]|\\.)*"|[^\s()]+', text)
    pos = 0
    def node():
        nonlocal pos
        pos += 1
        out = []
        while toks[pos] != ")":
            if toks[pos] == "(":
                out.append(node())
            else:
                t = toks[pos]; out.append(t[1:-1] if t.startswith('"') else t); pos += 1
        pos += 1
        return out
    assert toks[0] == "("
    return node()

def find(n, key):
    return [c for c in n if isinstance(c, list) and c and c[0] == key]
def first(n, key):
    r = find(n, key); return r[0] if r else None
def fl(x): return float(x)

def at_of(n):
    a = first(n, "at")
    if not a: return 0.0, 0.0, 0.0
    return fl(a[1]), fl(a[2]), fl(a[3]) if len(a) > 3 else 0.0

def rot(x, y, deg):
    r = math.radians(deg); c, s = math.cos(r), math.sin(r)
    return x * c - y * s, x * s + y * c

def P(x, y):  # KiCad mm (y down) -> GDS um (y up)
    return (x * UM, -y * UM)

def board_cell(name, path, lib):
    tree = parse(open(path).read())
    cell = lib.new_cell(name)
    st = {"outline": 0, "pads": 0, "tracks": 0, "vias": 0, "fps": 0}
    for g in find(tree, "gr_rect"):
        if first(g, "layer")[1] != "Edge.Cuts": continue
        s, e = first(g, "start"), first(g, "end")
        cell.add(gdstk.rectangle(P(fl(s[1]), fl(s[2])), P(fl(e[1]), fl(e[2])), layer=1, datatype=0)); st["outline"] += 1
    for g in find(tree, "gr_line"):
        if first(g, "layer")[1] != "Edge.Cuts": continue
        s, e = first(g, "start"), first(g, "end")
        cell.add(gdstk.FlexPath([P(fl(s[1]), fl(s[2])), P(fl(e[1]), fl(e[2]))], 100, layer=1, datatype=0)); st["outline"] += 1
    for sgm in find(tree, "segment"):
        layer = first(sgm, "layer")[1]
        if layer not in ("F.Cu", "B.Cu"): continue
        s, e, w = first(sgm, "start"), first(sgm, "end"), fl(first(sgm, "width")[1])
        cell.add(gdstk.FlexPath([P(fl(s[1]), fl(s[2])), P(fl(e[1]), fl(e[2]))], w * UM,
                                layer=2 if layer == "F.Cu" else 3, datatype=0)); st["tracks"] += 1
    for v in find(tree, "via"):
        x, y, _ = at_of(v); d = fl(first(v, "size")[1])
        cell.add(gdstk.ellipse(P(x, y), d * UM / 2, layer=6, datatype=0)); st["vias"] += 1
    for fp in find(tree, "footprint"):
        fname = fp[1]; fx, fy, fr = at_of(fp); st["fps"] += 1
        ref = "?"
        for pr in find(fp, "property"):
            if pr[1] == "Reference": ref = pr[2]
        xs, ys = [], []
        for pad in find(fp, "pad"):
            px, py, pr_ = at_of(pad)
            rx, ry = rot(px, py, fr); gx, gy = fx + rx, fy + ry
            sz = first(pad, "size"); w, h = fl(sz[1]), fl(sz[2])
            if (fr + pr_) % 180 == 90: w, h = h, w
            layers = first(pad, "layers")[1:]
            lay = 4 if "F.Cu" in layers or "*.Cu" in layers else 5 if "B.Cu" in layers else None
            if lay is None: continue
            shape = pad[3]
            if shape in ("circle", "oval"):
                cell.add(gdstk.ellipse(P(gx, gy), (w * UM / 2, h * UM / 2), layer=lay, datatype=0))
            else:
                cell.add(gdstk.rectangle(P(gx - w / 2, gy - h / 2), P(gx + w / 2, gy + h / 2), layer=lay, datatype=0))
            xs += [gx - w / 2, gx + w / 2]; ys += [gy - h / 2, gy + h / 2]; st["pads"] += 1
        if xs:
            cell.add(gdstk.rectangle(P(min(xs), min(ys)), P(max(xs), max(ys)), layer=8, datatype=0))
            lx, ly = (min(xs) + max(xs)) / 2, min(ys)
        else:  # no pads in the file (e.g. backplane slot connectors): origin marker only, no invented size
            cell.add(gdstk.rectangle(P(fx - 0.5, fy - 0.5), P(fx + 0.5, fy + 0.5), layer=9, datatype=0))
            lx, ly = fx, fy
        cell.add(*gdstk.text(f"{ref} {fname.split(':')[-1]}", 1200, P(lx, ly - 1.5), layer=7, datatype=0))
    return cell, st

def main():
    lib = gdstk.Library("XS100_SYSTEM_FOOTPRINT", unit=1e-6, precision=1e-9)
    boards = []
    for i in range(1, 11):
        boards.append((f"NODE_{i:02d}", f"xs100_node_boards/node_{i:02d}/xs100_node_{i:02d}.kicad_pcb"))
    boards.append(("ETH800G", "xs100_eth800g/xs100_eth800g.kicad_pcb"))
    boards.append(("BACKPLANE_10SLOT", "gb300_10slot_copper_backplane.kicad_pcb"))
    cells, stats = {}, {}
    for name, rel in boards:
        cells[name], stats[name] = board_cell(name, os.path.join(ROOT, rel), lib)
    top = lib.new_cell("XS100_SYSTEM_10BOARD")
    gap = 20.0 * UM
    # backplane on top (420 x 140 mm), then two rows of 5 node boards (120 x 60 mm), then the 800G board
    top.add(gdstk.Reference(cells["BACKPLANE_10SLOT"], (0, 0)))
    top.add(*gdstk.text("BACKPLANE_10SLOT 420x140 mm", 6000, (0, 8000), layer=7, datatype=0))
    y = -(140 * UM) - gap
    for r in range(2):
        for c in range(5):
            n = f"NODE_{r*5+c+1:02d}"
            ox, oy = c * (120 * UM + gap), y - r * (60 * UM + gap) - 0
            top.add(gdstk.Reference(cells[n], (ox, oy + 0)))
            top.add(*gdstk.text(f"{n} 120x60 mm", 4000, (ox, oy + 4000), layer=7, datatype=0))
    ox = 5 * (120 * UM + gap)
    top.add(gdstk.Reference(cells["ETH800G"], (ox, y)))
    top.add(*gdstk.text("ETH800G 120x60 mm", 4000, (ox, y + 4000), layer=7, datatype=0))
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    lib.write_gds(OUT)
    for n, s in stats.items():
        print(f"{n:<18} outline={s['outline']} footprints={s['fps']} pads={s['pads']} tracks={s['tracks']} vias={s['vias']}")
    bb = top.bounding_box()
    print(f"wrote {OUT}  top-cell bbox {(bb[1][0]-bb[0][0])/UM:.0f} x {(bb[1][1]-bb[0][1])/UM:.0f} mm")

if __name__ == "__main__":
    main()

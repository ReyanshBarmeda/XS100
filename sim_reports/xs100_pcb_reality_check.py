#!/usr/bin/env python3
"""
xs100_pcb_reality_check.py - honest structural check of KiCad .kicad_pcb files.

It MEASURES the board (it prints no fixed PASS). It is NOT a substitute for KiCad DRC, SI/PI
simulation or a fab CAM review. A board only counts as "fab-ready" when kicad-cli DRC and the
fab's CAM both pass; this script can only show a board is NOT ready.

usage: python xs100_pcb_reality_check.py <file.kicad_pcb> [more files ...]
exit code: 0 = no structural blockers found, 1 = blockers found (board is not fab-ready)
"""
import re
import sys
from pathlib import Path


def tokenize(text):
    return re.findall(r'\(|\)|"(?:[^"\\]|\\.)*"|[^\s()"]+', text)


def parse(tokens):
    stack, cur = [], []
    for t in tokens:
        if t == "(":
            stack.append(cur)
            cur = []
        elif t == ")":
            done = cur
            cur = stack.pop() if stack else []
            cur.append(done)
        else:
            cur.append(t.strip('"') if t.startswith('"') else t)
    return cur


def find_all(node, head):
    out = []
    if isinstance(node, list):
        if node and node[0] == head:
            out.append(node)
        for c in node:
            if isinstance(c, list):
                out.extend(find_all(c, head))
    return out


def prop(fp, key):
    for p in find_all(fp, "property"):
        if len(p) >= 3 and p[1] == key:
            return p[2]
    return ""


def check(path):
    text = Path(path).read_text(encoding="utf-8", errors="replace")
    blockers, notes = [], []
    if text.count("(") != text.count(")"):
        blockers.append("unbalanced parentheses - KiCad cannot open this file")
        return blockers, notes, {}
    tree = parse(tokenize(text))
    root = tree[0] if tree and isinstance(tree[0], list) else tree

    footprints = find_all(root, "footprint")
    segments = find_all(root, "segment")
    vias = find_all(root, "via")
    zones = find_all(root, "zone")
    net_decl = {}
    for n in root:
        if isinstance(n, list) and n and n[0] == "net" and len(n) >= 3:
            net_decl[n[1]] = n[2]

    # pads per net
    pads_by_net = {}
    total_pads = 0
    for fp in footprints:
        for pad in find_all(fp, "pad"):
            total_pads += 1
            for n in find_all(pad, "net"):
                if len(n) >= 2:
                    pads_by_net[n[1]] = pads_by_net.get(n[1], 0) + 1
    seg_nets = set()
    for s in segments:
        for n in find_all(s, "net"):
            if len(n) >= 2:
                seg_nets.add(n[1])

    used = {k: v for k, v in net_decl.items() if k != "0" and v}
    no_pads = [v for k, v in used.items() if pads_by_net.get(k, 0) == 0]
    one_pad = [v for k, v in used.items() if pads_by_net.get(k, 0) == 1]
    unrouted = [v for k, v in used.items() if pads_by_net.get(k, 0) >= 2 and k not in seg_nets]

    # footprint pad count vs the ball/pin count the footprint NAME claims
    for fp in footprints:
        name = fp[1] if len(fp) > 1 else "?"
        ref = prop(fp, "Reference")
        npads = len(find_all(fp, "pad"))
        m = re.search(r"(\d{2,5})Ball|(\d{2,5})FCCSP|FCCSP_(\d{2,5})|QFN_?(\d{2,3})", name)
        claimed = next((int(g) for g in (m.groups() if m else ()) if g), None)
        if claimed and npads < claimed:
            blockers.append("%s (%s) claims %d balls/pins but has only %d pads" % (ref, name, claimed, npads))
        elif npads == 0:
            blockers.append("%s (%s) has 0 pads - not placeable or solderable" % (ref, name))

    edge = [n for n in find_all(root, "layer") if len(n) > 1 and n[1] == "Edge.Cuts"]
    outline = [g for g in root if isinstance(g, list) and g and g[0] in ("gr_line", "gr_rect", "gr_arc", "gr_poly")
               and any(isinstance(c, list) and c and c[0] == "layer" and c[1] == "Edge.Cuts" for c in g)]
    if not outline:
        blockers.append("no board outline on Edge.Cuts - a fab cannot cut this board")

    if no_pads:
        blockers.append("%d declared nets touch no pad at all (e.g. %s)" % (len(no_pads), ", ".join(no_pads[:3])))
    if one_pad:
        blockers.append("%d nets have only 1 pad, so they connect to nothing (e.g. %s)" % (len(one_pad), ", ".join(one_pad[:3])))
    if unrouted:
        blockers.append("%d nets have 2+ pads but no routed track (e.g. %s)" % (len(unrouted), ", ".join(unrouted[:3])))

    size_ok = len(footprints) >= 30 and len(segments) >= 500
    if not size_ok:
        notes.append("only %d footprints and %d track segments; a real board of this class has hundreds of parts and thousands of tracks"
                     % (len(footprints), len(segments)))
    notes.append("no passive/decoupling parts" if not any(
        re.match(r"^[CRL]\d", prop(fp, "Reference")) for fp in footprints) else "passives present")

    stats = {"footprints": len(footprints), "pads": total_pads, "nets": len(used), "segments": len(segments),
             "vias": len(vias), "zones": len(zones)}
    return blockers, notes, stats


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    worst = 0
    for p in argv[1:]:
        blockers, notes, stats = check(p)
        print("=" * 72)
        print("FILE:", p)
        print("MEASURED:", ", ".join("%s=%s" % kv for kv in stats.items()) or "(unreadable)")
        for n in notes:
            print("  NOTE   :", n)
        for b in blockers:
            print("  BLOCKER:", b)
        verdict = "NOT FAB-READY (%d structural blockers)" % len(blockers) if blockers else \
            "no structural blockers found - still needs kicad-cli DRC and fab CAM review"
        print("VERDICT:", verdict)
        worst = max(worst, 1 if blockers else 0)
    print("=" * 72)
    print("This script checks structure only. It does not check clearances, impedance or signal integrity.")
    return worst


if __name__ == "__main__":
    sys.exit(main(sys.argv))

#!/usr/bin/env python3
"""Summarise a kicad-cli DRC JSON report: counts by type/severity plus the first N items (with location)."""
import collections, json, sys
path = sys.argv[1]
nshow = int(sys.argv[2]) if len(sys.argv) > 2 and sys.argv[2].isdigit() else 0
try:
    d = json.load(open(path))
except Exception as e:
    print(f"  no report ({e})"); sys.exit(0)
c = collections.Counter()
items = []
for key in ("violations", "unconnected_items", "schematic_parity"):
    for v in d.get(key, []):
        c[(key, v.get("type"), v.get("severity"))] += 1
        items.append((key, v))
print("  clean" if not c else "  " + str(sum(c.values())) + " items")
for (k, t, s), cnt in c.most_common(15):
    print(f"    {cnt:5d} x {k}/{t} [{s}]")
if "--fail-on-error" in sys.argv:
    errs = sum(n for (k, t, sev), n in c.items() if sev == "error")
    if errs:
        print(f"  FAIL: {errs} DRC error(s)"); sys.exit(1)
for k, v in items[:nshow]:
    where = "; ".join(f"{i.get('description','?')[:70]} @({i['pos']['x']:.2f},{i['pos']['y']:.2f})" for i in v.get("items", []) if "pos" in i)
    print(f"      - {v.get('type')}: {v.get('description','')[:80]} | {where}")

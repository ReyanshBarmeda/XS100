#!/usr/bin/env python3
"""Analytical signal-integrity estimate for the XS100 800GbE board traces (microstrip over a GND plane).

Reads pcb_cad/xs100_eth800g/si_params.json (written by gen_eth800g_board.py): trace width, dielectric height,
Dk, Df, copper thickness, routed lengths. Uses Hammerstad-Jensen microstrip impedance and standard conductor
(with Hammerstad roughness) + dielectric loss formulas at the 112G-PAM4 Nyquist frequency (~28 GHz).
This is a closed-form ESTIMATE, not a field-solver or channel simulation: it ignores vias, connector, package,
fibre-weave skew and crosstalk. Compare the printed channel loss to the budget from the retimer / module vendor.
Exit code 1 if the single-ended impedance is outside 50 ohm +/- 5 %% (so 2x = 100 ohm differential, loosely coupled).
"""
import json, math, os, sys

here = os.path.dirname(os.path.abspath(__file__))
p = json.load(open(os.path.join(here, "..", "pcb_cad", "xs100_eth800g", "si_params.json")))
w, h, t, er, tand = p["trace_w_mm"], p["h_mm"], p["cu_t_mm"], p["dk"], p["df"]
rq = p.get("rms_roughness_um", 1.0) * 1e-6
f = 28e9

# effective width for finite thickness
weff = w + (t / math.pi) * (1 + math.log(2 * h / t))
u = weff / h
ee = (er + 1) / 2 + (er - 1) / 2 * (1 + 12 / u) ** -0.5 + (0.04 * (1 - u) ** 2 if u < 1 else 0)
if u <= 1:
    z0 = 60 / math.sqrt(ee) * math.log(8 / u + u / 4)
else:
    z0 = 120 * math.pi / (math.sqrt(ee) * (u + 1.393 + 0.667 * math.log(u + 1.444)))

mu0, sigma, c = 4e-7 * math.pi, 5.8e7, 2.998e8
delta = 1 / math.sqrt(math.pi * f * mu0 * sigma)
rs = 1 / (sigma * delta)
k_rough = 1 + (2 / math.pi) * math.atan(1.4 * (rq / delta) ** 2)
a_c = 8.686 * k_rough * rs / (z0 * weff * 1e-3) / 1000.0          # dB per mm
a_d = 8.686 * math.pi * f * math.sqrt(ee) / c * (er / ee) * ((ee - 1) / (er - 1)) * tand / 1000.0   # dB per mm
a = a_c + a_d
print(f"stackup: trace w={w} mm, Cu t={t} mm, dielectric h={h} mm, Dk={er}, Df={tand}")
print(f"Z0 (single-ended) = {z0:.1f} ohm, eps_eff = {ee:.2f}  -> differential (loosely coupled) ~ {2*z0:.0f} ohm")
print(f"@{f/1e9:.0f} GHz: skin depth {delta*1e6:.2f} um, roughness factor {k_rough:.2f}")
print(f"loss: conductor {a_c:.3f} + dielectric {a_d:.3f} = {a:.3f} dB/mm  ({a*25.4:.2f} dB/inch)")
for name, L in p["lengths_mm"].items():
    print(f"  {name:28s} {L:5.1f} mm -> {a*L:5.2f} dB")
tot = sum(p["lengths_mm"].values())
print(f"  total routed length {tot:.1f} mm -> {a*tot:.2f} dB trace loss at Nyquist (excl. vias, connector, package)")
print("Compare to the retimer/module vendor channel-loss budget; this estimate does not include those terms.")
if abs(z0 - 50) > 2.5:
    print(f"FAIL: single-ended Z0 {z0:.1f} ohm is outside 50 +/- 5 %")
    sys.exit(1)

#!/usr/bin/env python3
"""Build and run every XS100 SystemVerilog testbench under Verilator (second simulator, next to iverilog).

The testbench list, tops, sources and -P overrides are taken from `make -n iverilog-sim`, so the two simulators
always run the same set. A testbench passes only if its executable exits 0 and prints a PASS/VERIFIED line and no
FAIL line. Verilator >= 5.03x is required: RTL ports use default values (`input logic x = '1`), which 5.020 rejects.

usage: xs100_verilator_sim.py [--jobs N] [--timeout SEC] [--makeflags "VAR=val ..."] [--only substr,substr]
Simulation proves logic only: no timing, area or power claim.
"""
import argparse, concurrent.futures as cf, os, re, shlex, shutil, subprocess, sys, tempfile, time

ap = argparse.ArgumentParser()
ap.add_argument("--jobs", type=int, default=2)
ap.add_argument("--timeout", type=int, default=900)
ap.add_argument("--makeflags", default="")
ap.add_argument("--only", default="")
ap.add_argument("--logdir", default="verilator_logs")
a = ap.parse_args()

if not shutil.which("verilator"):
    print("[BLOCKED] verilator not found in PATH"); sys.exit(127)
dry = subprocess.run(["make", "-n", "iverilog-sim"], capture_output=True, text=True, check=True).stdout
jobs = []
for line in dry.splitlines():
    if not line.startswith("iverilog "):
        continue
    t = shlex.split(line.split("&&")[0])
    top = t[t.index("-s") + 1]
    srcs = [x for x in t if x.endswith(".sv")]
    gens = ["-G" + x[2:].split(".", 1)[1] for x in t if x.startswith("-P")]
    jobs.append((top, srcs, gens))
if a.only:
    jobs = [j for j in jobs if any(k in j[0] for k in a.only.split(","))]
if not jobs:
    print("[FAIL] no testbenches found in `make -n iverilog-sim`"); sys.exit(1)

work = tempfile.mkdtemp(prefix="xs100_vl_")
os.makedirs(a.logdir, exist_ok=True)

def run(job):
    top, srcs, gens = job
    d = f"{work}/{top}"
    cmd = ["verilator", "--binary", "--timing", "-Wno-fatal", "-j", "1"]
    if a.makeflags:
        cmd += ["-MAKEFLAGS", a.makeflags]
    cmd += ["--top-module", top, "--Mdir", d, "-o", "simx"] + gens + srcs
    full = shlex.join(cmd) + f" && {d}/simx"
    t0 = time.time()
    log = f"{a.logdir}/{top}.log"
    with open(log, "w") as f:
        try:
            rc = subprocess.run(["timeout", "-k", "5", str(a.timeout), "bash", "-c", full],
                                stdout=f, stderr=subprocess.STDOUT).returncode
        except OSError as e:
            rc = 125; f.write(str(e))
    txt = open(log, errors="replace").read()
    has_pass = re.search(r"\[(TB )?PASS\]|\bPASS\b|VERIFIED", txt) is not None
    has_fail = re.search(r"\[FAIL|%Error|%Fatal", txt) is not None
    ok = rc == 0 and has_pass and not has_fail
    print(f"{'PASS' if ok else 'FAIL'} {top:<48} rc={rc} {time.time()-t0:.0f}s", flush=True)
    return ok

with cf.ThreadPoolExecutor(a.jobs) as ex:
    res = list(ex.map(run, jobs))
n_ok = sum(res)
print(f"verilator: {n_ok}/{len(res)} testbenches passed")
sys.exit(0 if n_ok == len(res) else 1)

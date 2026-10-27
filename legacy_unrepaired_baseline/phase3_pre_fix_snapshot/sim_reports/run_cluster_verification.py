#!/usr/bin/env python3
"""
X10000 Verification Runner (Phases 1-9)
Runs structural SV linting, Phase 7 Reference PCB audit, C++ RTL-mirror verification,
and the Phase 8 100GbE X10K-ETH runtime verification suite, while reporting honest
BLOCKED status when external EDA binaries (iverilog, verilator, yosys, kicad-cli) are absent.
"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

def run_cmd(cmd, cwd=ROOT):
    print(f"\n$ {' '.join(cmd)}")
    res = subprocess.run(cmd, cwd=cwd, text=True, capture_output=True)
    if res.stdout:
        print(res.stdout.rstrip())
    if res.stderr:
        print(res.stderr.rstrip(), file=sys.stderr)
    print(f"--> Exit Code: {res.returncode}")
    return res.returncode

def main():
    rc = 0
    rc |= run_cmd(["make", "all"])
    rc |= run_cmd(["python3", "sim_reports/x10000_sv_linter.py"])
    rc |= run_cmd(["python3", "sim_reports/x10000_pcb_eth100g_audit.py"])
    rc |= run_cmd(["./sim_reports/x10000_phase2_3_rtl_verifier"])
    rc |= run_cmd(["./sim_reports/x10000_cycle_accurate_rtl_sim"])
    rc |= run_cmd(["./firmware_driver/rv10k_self_test_bin"])
    rc |= run_cmd(["./firmware_driver/rv10k_eth100g_runtime_test"])

    iverilog = shutil.which("iverilog")
    verilator = shutil.which("verilator")
    yosys = shutil.which("yosys")
    kicad_cli = shutil.which("kicad-cli")
    print("\n========================================================================")
    print("  HDL & EDA TOOLCHAIN AVAILABILITY CHECK")
    print("========================================================================")
    print(f"  iverilog  : {iverilog or 'NOT INSTALLED (Genuine SV simulation BLOCKED)'}")
    print(f"  verilator : {verilator or 'NOT INSTALLED (Verilator lint/sim BLOCKED)'}")
    print(f"  yosys     : {yosys or 'NOT INSTALLED (ASIC gate-level synthesis BLOCKED)'}")
    print(f"  kicad-cli : {kicad_cli or 'NOT INSTALLED (KiCad CLI DRC BLOCKED)'}")
    print("========================================================================")
    return rc

if __name__ == "__main__":
    sys.exit(main())

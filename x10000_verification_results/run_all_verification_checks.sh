#!/usr/bin/env bash
# Reproducible Verification Runner for X10000 Repository
set -u
echo "=== 1. Tool Availability Check ==="
for tool in verilator iverilog vvp yosys verible-verilog-lint kicad-cli python3 gcc g++ clang make; do
  if command -v "$tool" >/dev/null 2>&1; then
    echo "  [AVAILABLE] $tool: $($tool --version 2>&1 | head -n 1)"
  else
    echo "  [BLOCKED]   $tool: not installed"
  fi
done

echo "=== 2. Whole-Repository SystemVerilog Structural & Dependency Lint ==="
python3 sim_reports/x10000_sv_linter.py

echo "=== 3. Static Synthesis & Hardware Feasibility Audit ==="
python3 sim_reports/x10000_synth_feasibility_audit.py

echo "=== 4. Reference 100GbE PCB Structural Audit ==="
python3 sim_reports/x10000_pcb_eth100g_audit.py

echo "=== 5. Build & Execute C++17 RTL-Mirror and C11 Software-Model Harnesses ==="
make clean && make all
./sim_reports/reproduce_baseline_defects
./sim_reports/x10000_phase2_3_rtl_verifier
./sim_reports/x10000_cycle_accurate_rtl_sim
./firmware_driver/rv10k_self_test_bin
./firmware_driver/rv10k_eth100g_runtime_test

echo "=== 6. Attempt Genuine HDL Simulation & Synthesis Targets ==="
make verilator-lint || true
make iverilog-sim || true
make yosys-synth || true
make kicad-drc || true

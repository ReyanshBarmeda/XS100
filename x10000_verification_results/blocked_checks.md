# XS100 — Blocked EDA Checks & Exact External Execution Commands

Because this execution environment does not have `verilator`, `iverilog`, `vvp`, `yosys`, or `kicad-cli` installed (`exit code 127`), the following hardware verification steps are **BLOCKED** and must be executed on an external EDA workstation or CI runner:

## 1. SystemVerilog RTL Compilation & Lint (`BLOCKED: verilator missing`)
```bash
verilator --lint-only -Wall -Wno-DECLFILENAME --top-module rv10k_10board_cluster_top \
  rtl/include/rv10k_pkg.sv rtl/include/x10000_pkg.sv \
  rtl/core/*.sv rtl/cluster/*.sv rtl/memory/*.sv rtl/interconnect/*.sv rtl/power/*.sv rtl/soc/*.sv rtl/top/*.sv
```

## 2. SystemVerilog RTL Simulation of All 17 Testbenches (`BLOCKED: iverilog / vvp missing`)
```bash
for tb in rtl/tb/tb_*.sv; do
  name=$(basename "$tb" .sv)
  iverilog -g2012 -o "sim_reports/${name}.vvp" \
    rtl/include/rv10k_pkg.sv rtl/include/x10000_pkg.sv \
    rtl/core/*.sv rtl/cluster/*.sv rtl/memory/*.sv rtl/interconnect/*.sv rtl/power/*.sv rtl/soc/*.sv rtl/top/*.sv \
    "$tb"
  vvp "sim_reports/${name}.vvp"
done
```

## 3. RTL Gate-Level Synthesis Check (`BLOCKED: yosys missing`)
```bash
yosys -p "read_verilog -sv rtl/include/rv10k_pkg.sv rtl/core/rv10k_riscv_alu_fpu.sv; synth -top rv10k_riscv_alu_fpu; stat"
```

## 4. KiCad 8.0 Geometric Design Rule Check (`BLOCKED: kicad-cli missing`)
```bash
kicad-cli pcb drc --output sim_reports/eth100g_drc.rpt pcb_design/ethernet_100g_subsystem/x10000_eth100g_card.kicad_pcb
```

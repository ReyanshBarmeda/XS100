# =============================================================================
# File: asic_constraints_and_sim/rv10k_riscv_n3e_timing.sdc
# Description: Synopsys Design Constraints (TSMC N3E · 0.78V Nominal)
# =============================================================================
create_clock -name clk_riscv_core  -period 0.416 [get_ports clk]
create_clock -name clk_hbm3e_phy   -period 0.434 [get_ports clk_hbm_2300m]
create_clock -name clk_cxl3_flit   -period 1.000 [get_ports clk_1ghz_flit]
set_clock_uncertainty 0.018 [all_clocks]
set_max_transition    0.045 [current_design]

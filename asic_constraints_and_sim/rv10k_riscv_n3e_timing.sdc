# =============================================================================
# File: asic_constraints_and_sim/rv10k_riscv_n3e_timing.sdc
# Description: Synopsys Design Constraints (TSMC N3E · 0.78V Nominal)
#              Covers Core/SoC Clocks, HBM3E PHY Clock, CXL 3.0 Flit Clock, and
#              100GbE QSFP28 Dual-Clock Asynchronous CDC (`clk_eth_390m625` <-> `clk_core_2g85`)
# =============================================================================
create_clock -name clk_riscv_core  -period 0.416 [get_ports -quiet {clk refclk_100m_p master_refclk_100m_p}]
create_clock -name clk_core_2g85   -period 0.350 [get_ports -quiet clk_core_2g85]
create_clock -name clk_hbm3e_phy   -period 0.434 [get_ports -quiet clk_hbm_2300m]
create_clock -name clk_cxl3_flit   -period 1.000 [get_ports -quiet clk_1ghz_flit]
create_clock -name clk_eth_390m625 -period 2.560 [get_ports -quiet {clk_eth_390m625 eth_clk_i node0_eth_clk_i}]

set_clock_groups -asynchronous \
  -group [get_clocks -quiet {clk_riscv_core clk_core_2g85 clk_hbm3e_phy clk_cxl3_flit}] \
  -group [get_clocks -quiet {clk_eth_390m625}]

set_clock_uncertainty 0.018 [all_clocks]
set_max_transition    0.045 [current_design]

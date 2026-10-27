# X10000 — Phases 5–9: PCIe-to-100GbE Architecture Migration, Reference PCB Plan & Software Stack

## 1. Phase 5 & 6: 100 GbE Hardware Interface & RTL (`rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`)
- **Standard**: IEEE 802.3bm / 802.3bj `100GBASE-SR4` / `100GBASE-CR4` / `100GBASE-KR4` (4 lanes × `25.78125 GBd` NRZ = `103.125 Gbit/s` raw, `100.0 Gbit/s` effective after 64B/66B PCS).
- **FEC & PCS**: Clause 91 Reed-Solomon `RS(528,514)` FEC + Clause 82 64B/66B PCS alignment markers (`390.625 MHz × 256-bit` internal datapath) + IEEE 802.3x / 802.1Qbb PFC XOFF assertion at 75% RX buffer occupancy.
- **Ring-Buffer DMA & CSR Map**: Supports `X10K_PKT_DISCOVER_REQ/RSP`, `X10K_PKT_DMA_WRITE`, `X10K_PKT_DMA_READ/RSP`, `X10K_PKT_DMA_ACK`, and `X10K_PKT_KERNEL_LAUNCH/DONE`, plus memory-mapped CSRs `0x0000` (`ETH_NODE_INFO`) through `0x0050` (`ERR_FEC_CRC_COUNT`).
- **SystemVerilog Testbench**: `rtl/tb/tb_rv10k_eth100g_mac_pcs_dma.sv`.

## 2. Phase 7: Single Reference Board PCB Migration (`pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb`)
- **Single-Board First Policy**: Preserves `pcb_node_01.kicad_pcb` .. `pcb_node_10.kicad_pcb` untouched and implements the 100 GbE migration on a single reference board (`pcb_node_01_eth100g_ref.kicad_pcb`) first.
- **BOM & Placement Delta**:
  - **Removed**: `J_PCIE1` (PCIe Gen6 x16 edge fingers) and `U2_ARIES6` (Astera Labs Aries PCIe 6.0 Retimer).
  - **Added**: `J_ETH_QSFP28` (`QSFP28_100GbE_SFF8665_38Pin` at `(42.0, 92.0)`), `U2_ETH_CDR` (`Macom_MATA_37644_100G_CDR_Retimer` at `(78.0, 88.0)`), `U3_CLK_156M25` (`SiT9365_156M25_UltraLowJitter_LVDS` at `(62.0, 92.0)`), and `U6_BUCK_3V3` (`MPS_MPM3632_3V3_5A_QSFP` at `(42.0, 72.0)`).
  - **High-Speed Routing**: 100Ω ± 5% differential stripline (`0.088 mm` trace width, `0.165 mm` pair gap on `L3_In1.Cu` and `L14_In10.Cu`, `326` total pads, `0` dangling nets).

## 3. Phase 8: `X10K-ETH` Software Runtime & End-to-End Verification (`firmware_driver/rv10k_eth100g_runtime_test.c`)
- Verifies broadcast board discovery across all 10 boards (`NODE_01`..`NODE_10`), packetized HBM3E DMA write with Hamming(72,64) SEC-DED ECC, intentional FCS CRC-32 corruption + automatic `X10K_PKT_DMA_NACK_RETX` retransmission recovery, 10-board concurrent kernel dispatch (`X10K_PKT_KERNEL_LAUNCH_REQ` -> `X10K_PKT_KERNEL_DONE_IRQ`), and bit-exact FP32 DMA readback (`Exit Code: 0`).

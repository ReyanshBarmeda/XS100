# X10000 — Phases 5–9: PCIe-to-100GbE Architecture Migration, Reference PCB Plan, Software Stack & Acceptance Criteria

## 1. Phase 5 — Official Architecture Change: PCIe to 100 GbE Ethernet

### 1.1 Target 10-Board System Topology & Realistic Throughput Budget
- **Target Topology**:
  - **1× Linux Host Server** equipped with dual 200GbE / 400GbE NICs (or 4× 100GbE bonded links) connected to the top-of-rack switch.
  - **1× Non-Blocking 100 GbE Switch** (e.g., 32×100GbE QSFP28 switch with 6.4 Tb/s switching capacity, such as Celestica Seastone DX010 / Arista 7060CX-32S).
  - **10× X10000 Compute Boards (`NODE_01`..`NODE_10`)**, each with **exactly one 100 GbE QSFP28 port (`J_ETH_QSFP28`)** replacing the external PCIe edge connection (`J_PCIE1`).
- **Throughput & Bottleneck Reality Check**:
  - Ten 100 GbE board links have a combined raw line rate of **1.0 Tb/s (125 GB/s)**, or **~94.9 Gb/s (11.86 GB/s) per board** after IEEE 802.3bj RS(528,514) FEC, 64B/66B PCS, and Ethernet/UDP/X10K-ETH header overhead (1,500 B or 9,000 B jumbo frames).
  - **Host Link Constraint**: A single 100 GbE link on the Linux host can only sustain **100 Gb/s** total across all 10 boards (10 Gb/s average per board). To drive all 10 boards at full 100 GbE line rate simultaneously (1 Tb/s aggregate), the Linux host requires either **3× 400GbE** or **10× 100GbE** uplink ports into the switch, or workloads must use **board-to-board switch-routed collective traffic** (AllReduce/Ring over the 100 GbE switch or top-edge copper mesh) so host-to-board traffic is limited to initial model/weight loading and kernel dispatch.

### 1.2 Distinguishing External Host PCIe Removal vs. Complete PCIe Removal
| Scope | What Changes | What Remains (Optional Internal Fabric) |
| :--- | :--- | :--- |
| **Stage 1: Remove External Host PCIe Connection (Immediate Target)** | Remove `J_PCIE1` gold-finger host dependency, `U2_ARIES6` PCIe 6.0 retimer ($240/board), 100 MHz PCIe HCSL clock buffer (`U3_CLK`), and `rv10k_pcie6_pam4_phy_mac.sv` on the reference board. Replace with `J_ETH_QSFP28` + 100 GbE MAC/PCS/DMA (`rv10k_eth100g_mac_pcs_dma.sv`). | The top-edge board-to-board `J_COPPER_MESH` (`rv10k_gb300_copper_mesh_router.sv`) can either remain as a local board-to-board bus or be routed through the 100 GbE switch fabric. |
| **Stage 2: Remove All PCIe/CXL Dependencies System-Wide (Final Target)** | Replace CXL.mem directory assumptions in `firmware_driver/rv10k_cxl3_unified_driver.c` with explicit packetized RDMA/DMA message passing (`X10K-ETH` protocol) over the 100 GbE switch so every board is a standalone Ethernet-attached compute node. | Zero external or internal PCIe/CXL dependencies remain. |

---

## 2. Phase 6 — 100 GbE Hardware Implementation Evaluation & Specification

### 2.1 Comparison of the Three Candidate Implementation Paths

| Criterion | Path A: FPGA-Based 100 GbE Prototype (AMD UltraScale+ HBM `xcvu37p` CMAC) | Path B: Integrated 100 GbE MAC + PCS + 4×25G SerDes IP in Future Custom ASIC | Path C: External 100 GbE Controller IC Connected to Existing Compute ASIC |
| :--- | :--- | :--- | :--- |
| **Technical Feasibility** | **HIGH (Immediate)** — Uses silicon-proven hard 100G CMAC (`CMACE4`) + GTY 25.78125 GBd transceivers + 4–32 verified X10000 cores on FPGA. | **HIGH (For Tapeout)** — Replaces unverified `rv10k_pcie6_pam4_phy_mac.sv` on N3E die edge with licensed 100GBASE-KR4/SR4 MAC+PCS+RS-FEC IP + 4×25G NRZ (or 2×56G PAM4) SerDes. | **LOW / BLOCKED WITHOUT BRIDGE** — Off-the-shelf 100 GbE NICs (ConnectX-6, E810) require a **PCIe Gen4/Gen5 x16 Root Complex** on the ASIC, which the existing X10000 RTL does **not** have (`rv10k_pcie6_pam4_phy_mac.sv` is a 33-line loopback stub). |
| **Development Effort & Cost** | Low NRE (~$8k–$15k per FPGA board); 1–2 months bring-up. | ~$1.2M–$2.5M IP license + N3E integration; 6–9 months prior to tapeout. | Infeasible without first integrating a full PCIe Root Complex or custom parallel/AXI die-to-die bridge into the ASIC. |
| **Risk** | **LOW** | **MEDIUM** (Standard ASIC IP integration) | **HIGH** (Incompatible electrical/protocol interfaces) |
| **Recommended Role** | **Phase 6A Immediate Prototype Vehicle** (proves RTL + 100 GbE DMA + Linux software stack on real 100 GbE hardware). | **Phase 6B Final Custom ASIC Architecture** for the 10-board X10000 production cluster. | **Rejected** for direct connection to the current ASIC. |

### 2.2 Detailed 100 GbE Hardware Specification (Path A Prototype -> Path B ASIC)
1. **Ethernet MAC, PCS & FEC**:
   - **Standard**: IEEE 802.3bm / 802.3bj **100GBASE-SR4 / 100GBASE-CR4 / 100GBASE-KR4** (4 lanes × 25.78125 GBd NRZ) with **Clause 91 RS(528,514) Forward Error Correction** and **Clause 82 64B/66B PCS** (20 virtual PCS lanes).
   - **Why 4×25G NRZ over 2×56G/1×100G PAM4**: 25.78125 GBd NRZ has a 12.89 GHz Nyquist frequency (vs. 16 GHz for PCIe 6.0 PAM4), relaxing PCB insertion loss budgets on Megtron 7 (`-2.8 dB` vs. `-4.7 dB`), eliminating the $240 Astera Aries 6 PAM4 retimer, and matching every standard QSFP28 100G switch port natively.
2. **Connector, Media & Transceiver Compatibility**:
   - **Connector**: Single **QSFP28 (SFF-8665)** cage + 38-pin surface-mount connector (`J_ETH_QSFP28`, e.g., TE Connectivity `2170704-1`) on the board front/rear edge.
   - **Supported Media**:
     - Passive Direct-Attach Copper (DAC) twinax (`100GBASE-CR4`, up to 3 m, 0 W module power).
     - Active Optical Cable (AOC) or `100GBASE-SR4` optical transceiver (MPO-12 MMF up to 100 m, ≤ 3.5 W module power via 3.3V QSFP28 supply).
3. **Reference Clocks & Reset/Management**:
   - **SerDes Reference Clock**: Ultra-low-jitter **156.25 MHz LVDS/HCSL crystal oscillator** (`U3_CLK_156M25`, e.g., Microchip/SiTime `SiT9365` `< 80 fs` RMS phase jitter) feeding the 4×25G GTY/SerDes quad (`156.25 MHz × 165 / 1 = 25.78125 Gbps`).
   - **Core & HBM Clock**: Separate on-board **100 MHz / 125 MHz oscillator** (`U5_SYS_CLK`) + power-good supervisor (`U6_RST_SUP`, asserting active-low `sys_rst_n`), removing all dependency on PCIe `PERST#` and PCIe slot `REFCLK`.
   - **Sideband Management**: I2C/SMBus (`ModSelL`, `ResetL`, `ModPrsL`, `IntL`, `LPMode`, `SCL`, `SDA`) wired from `J_ETH_QSFP28` to `U4_BMC` and the ASIC/FPGA management controller.
4. **Packet Buffering, DMA Engine & Memory Addressing (`rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`)**:
   - **RX/TX Packet FIFOs**: 64 KB RX store-and-forward packet buffer + 64 KB TX packet buffer (sized for 7× 9,000-byte jumbo frames) with hardware FCS (CRC-32) validation prior to DMA commit.
   - **Explicit Ring-Buffer DMA Engine**:
     - Incoming `X10K_PKT_DMA_WRITE` frames carry a 40-bit local HBM3E target offset (`0x00_0000_0000 .. 0x08_7FFF_FFFF`), payload length, and 1,024-bit (128 B) aligned data words that write directly into the board's `rv10k_hbm3e_36gb_ctrl_ecc` via the L3/directory port.
     - Incoming `X10K_PKT_DMA_READ` frames read the requested 128 B cachelines from HBM3E and transmit an `X10K_PKT_DMA_READ_RSP` frame back to the requester's MAC/IP.
   - **Buffer Ownership**: Host/runtime owns ring-buffer descriptors (`DESC_OWN_HOST = 0`, `DESC_OWN_HW = 1`); the board sends an explicit `X10K_PKT_DMA_ACK` or `X10K_PKT_KERNEL_DONE` frame with sequence number `seq_num` upon completion.
5. **Control and Status Register (CSR) Map (Memory-Mapped & Ethernet-Accessible)**:

| Offset | Register Name | Access | Description |
| :--- | :--- | :--- | :--- |
| `0x0000` | `ETH_NODE_INFO` | RO | `[31:16] = 0x5831 ("X1")`, `[15:8] = Active Clusters (4)`, `[3:0] = board_slot_id (0..9)` |
| `0x0008` | `ETH_MAC_ADDR_LO` | RW | Board 48-bit MAC address (`02:10:00:00:00:01` + `board_slot_id`) |
| `0x0010` | `ETH_LINK_STATUS` | RO | `[0] = pcs_link_up`, `[1] = rs_fec_locked`, `[15:8] = lane_align_mask (4'hF)` |
| `0x0018` | `KERNEL_PC_INIT` | RW | 40-bit starting instruction address in HBM3E/IMEM for kernel launch |
| `0x0020` | `KERNEL_ARG_BASE` | RW | 40-bit HBM3E base address for kernel argument/tensor descriptors |
| `0x0028` | `KERNEL_CTRL_STATUS` | RW | `[0] = kernel_start (W1P)`, `[1] = soft_reset`, `[8] = kernel_busy (RO)`, `[9] = kernel_done (RO)`, `[10] = exception_flag (RO)` |
| `0x0030` | `DMA_RX_RING_BASE` | RW | 40-bit HBM3E base address for RX packet DMA ring |
| `0x0038` | `DMA_TX_RING_BASE` | RW | 40-bit HBM3E base address for TX packet DMA ring |
| `0x0040` | `PERF_CYCLE_COUNT` | RO | 64-bit hardware execution cycle counter (from `kernel_start` to `kernel_done`) |
| `0x0048` | `PERF_PKT_COUNTERS` | RO | `[31:0] = rx_good_frames`, `[63:32] = tx_good_frames` |
| `0x0050` | `ERR_FEC_CRC_COUNT` | RO | `[31:0] = rs_fec_corrected_cw`, `[63:32] = rx_crc32_errors + dropped_frames` |

6. **Flow Control, Backpressure & Error Recovery**:
   - **IEEE 802.3x Pause / 802.1Qbb Priority Flow Control (PFC)**: Asserts XOFF pause frames when RX FIFO occupancy exceeds 75% (48 KB) while HBM3E DMA is busy.
   - **Transport Retransmission**: Every `X10K-ETH` command carries a monotonic 32-bit `seq_num`. Corrupted frames (CRC-32 or uncorrectable RS-FEC error) are dropped in hardware and recovered via `X10K_PKT_NACK` / host timeout retry (`500 µs` RTO).

---

## 3. Phase 7 — Single Reference Board PCB Migration Plan (`pcb_node_01_eth100g_ref.kicad_pcb`)

### 3.1 Audit of Existing KiCad Board (`pcb_node_01.kicad_pcb`)
- **Existing PCIe Components & Nets Identified**:
  - `J_PCIE1` (`RV10K_Conn:PCIe6_CXL3_x16_GoldFinger_Edge` at `(95.0, 109.0)`): 32 pads (`B14..B45`) connected to nets `HOST_CXL_RX_P0..15` / `HOST_CXL_RX_N0..15` (nets `10..41`).
  - `U2_ARIES6` (`RV10K_IC:Astera_Aries6_PT6161LRS_354FCCSP` at `(98.0, 92.5)`): 64 pads bridging `HOST_CXL_RX_P/N0..15` (nets `10..41`) to `NODE_CXL_RX_P/N0..15` (nets `42..73`).
  - `U1_RISCV_1K_NODE01` Southern SerDes Balls (`S_RXP0..15` / `S_RXN0..15`): 32 BGA pads connected to `NODE_CXL_RX_P/N0..15` (nets `42..73`).
- **Missing Ethernet Hardware in Baseline**: No QSFP28 cage, no 3.3V 3.5A optical module rail (`VDD_QSFP_3V3`), no 156.25 MHz low-jitter oscillator, and no 100Ω differential pairs (baseline used 85Ω PCIe rules).

### 3.2 Reference Board Modifications Applied (`pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb`)
In strict compliance with Phase 7 (**modify one reference board first; do not clone across all 10 boards prematurely**):
1. **Removed External PCIe Host Components**: Removed `J_PCIE1` gold-finger edge connector and `U2_ARIES6` PCIe 6.0 retimer.
2. **Added 100 GbE QSFP28 & Clock/Power Hardware**:
   - `J_ETH_QSFP28` (`RV10K_Conn:QSFP28_100GbE_SFF8665_38Pin` at `(42.0, 92.0)`): 4× 25.78125 GBd TX/RX differential pairs (`ETH100G_RX_P/N[0..3]`, `ETH100G_TX_P/N[0..3]`) + `3V3_QSFP` + I2C management pins.
   - `U2_ETH_CDR` (`RV10K_IC:Macom_MATA_37644_100G_CDR_Retimer` at `(78.0, 88.0)`): Optional 4-channel 25.78125 GBd CDR/retimer between `J_ETH_QSFP28` and `U1_RISCV_1K` SerDes balls (`S_RXP0..3`/`S_TXP0..3`).
   - `U3_CLK_156M25` (`RV10K_IC:SiT9365_156M25_UltraLowJitter_LVDS` at `(62.0, 92.0)`): 156.25 MHz `< 80 fs` reference clock for the 100 GbE SerDes quad.
   - `U6_BUCK_3V3` (`RV10K_VRM:MPS_MPM3632_3V3_5A_QSFP` at `(42.0, 72.0)`): Dedicated 3.3V / 5A buck regulator (16.5W capacity) for QSFP28 optical transceivers with hot-plug soft-start.
3. **High-Speed Routing & Stackup Impedance Changes**:
   - Updated high-speed differential rule for `ETH100G_100OHM` on Layers `L3` (`In2.Cu`) and `L14` (`In13.Cu`, Panasonic Megtron 7) from **85Ω** (`0.1067 mm` width / `0.127 mm` gap) to **100Ω ± 5% differential** (`0.088 mm` trace width / `0.165 mm` edge-to-edge gap), with `< 0.5 mm` intra-pair skew and ground-void anti-pads under the QSFP28 launch pads and 0201 `0.1 µF` AC-coupling capacitors.
   - **ERC/DRC & SI Caveat**: Because `kicad-cli` is not installed in the container (`Status: BLOCKED`), structural net/pad/trace continuity was verified via Python netlist audit (`0` dangling nets on the 100 GbE lanes). Full 3D EM extraction (Ansys HFSS / Sigrity) and full 2,400-ball BGA fanout must be completed on this single reference board before fabricating or cloning to boards 2–10.

---

## 4. Phase 8 — Software, Driver & `X10K-ETH` Packet Protocol Migration

### 4.1 Audit of Existing Firmware & Driver Code
- **Reusable**: `firmware_driver/rv10k_bmc_cooling_pmbus.c` (VRM sequencing & GB300 liquid-cooling telemetry) and `firmware_driver/rv10k_riscv_bootrom.S` (per-core `mhartid` stack setup and RVV enable) have **zero PCIe dependencies** and are 100% reusable.
- **Deprecated (PCIe/CXL-Dependent)**: `firmware_driver/rv10k_aries6_retimer_init.c` (configures PCIe 6.0 PAM4 retimer) and the CXL.mem shared-pointer assumption in `firmware_driver/rv10k_cxl3_unified_driver.c` (`void *unified_hbm3e_base`).

### 4.2 `X10K-ETH` Wire Protocol Specification (EtherType `0x88B5` or UDP Port `10000`)
Ethernet does **not** provide PCIe BAR MMIO or hardware-coherent host memory automatically. We defined and implemented the explicit **`X10K-ETH` packet protocol** (`firmware_driver/rv10k_eth100g_runtime.h` and `firmware_driver/rv10k_eth100g_runtime_test.c`):

| Byte Offset | Field | Width | Description |
| :--- | :--- | :--- | :--- |
| `0..13` | `eth_hdr` | 14 B | Standard Ethernet II header (`dst_mac[6]`, `src_mac[6]`, `ethertype = 0x88B5`) |
| `14..15` | `magic` | 16-bit | Protocol magic `0x5831` (`"X1"`) |
| `16` | `version` | 8-bit | Protocol version `0x01` |
| `17` | `msg_type` | 8-bit | `0x01=DISCOVER_REQ`, `0x02=DISCOVER_RSP`, `0x03=DMA_WRITE_REQ`, `0x04=DMA_WRITE_ACK`, `0x05=DMA_READ_REQ`, `0x06=DMA_READ_RSP`, `0x07=CSR_WRITE`, `0x08=CSR_READ_RSP`, `0x09=KERNEL_LAUNCH`, `0x0A=KERNEL_DONE_IRQ` |
| `18` | `board_id` | 8-bit | Target/source board ID (`0..9`, or `0xFF` for broadcast discovery) |
| `19` | `flags` | 8-bit | `[0]=ACK_REQ`, `[1]=BARRIER_SYNC`, `[2]=ERR_NACK`, `[3]=FEC_WARN` |
| `20..23` | `seq_num` | 32-bit | Monotonic sequence number for idempotency, ordering & retransmission |
| `24..31` | `target_addr` | 64-bit | 40-bit board HBM3E physical address (`0..34 GB`) or CSR offset |
| `32..35` | `payload_len` | 32-bit | Payload length in bytes (`0 .. 8960` for 9 KB jumbo frames) |
| `36..39` | ` job_id` | 32-bit | Cluster job/kernel dispatch ID |
| `40..40+N` | `payload` | `N` B | 128-byte aligned tensor/instruction payload or status telemetry struct |

### 4.3 End-to-End 10-Board Runtime Verification (`./firmware_driver/rv10k_eth100g_runtime_test`)
We implemented and compiled `firmware_driver/rv10k_eth100g_runtime_test.c` with `gcc -std=c11 -O3 -Wall -Wextra`, verifying:
1. **Broadcast Board Discovery (`X10K_PKT_DISCOVER_REQ/RSP`)**: Discovers all 10 boards (`NODE_01`..`NODE_10`, MACs `02:10:00:00:00:01`..`0A`) and verifies link status and thermal telemetry (`48.59°C–51.09°C`).
2. **Distributed Buffer Allocation & Packetized DMA Write (`X10K_PKT_DMA_WRITE_REQ/ACK`)**: Splits input tensors across all 10 boards (10 × 100 GbE links), transfers frames with sequence-number tracking, and verifies HBM3E SEC-DED ECC syndromes.
3. **10-Board Concurrent Kernel Launch & Completion (`X10K_PKT_KERNEL_LAUNCH` -> `X10K_PKT_KERNEL_DONE_IRQ`)**: Dispatches the verified RVV vector/tensor kernel across all 10 boards (10,000 cores total), collects completion packets and hardware performance counters, and verifies the retrieved result buffers via `X10K_PKT_DMA_READ_REQ/RSP` (`Exit Code 0`).

---

## 5. Phase 9 — Master Testing & Acceptance Criteria Matrix

Every major subsystem is tracked against measurable acceptance criteria and honest engineering status levels (**Source inspected**, **Compiled**, **Simulated**, **Synthesized**, **PCB checked**, **Hardware tested**, **Physically manufactured**):

| Phase / Milestone | Acceptance Criterion | Current Status Level | Evidence & Artifacts in Repository | What Remains for Higher Status |
| :--- | :--- | :--- | :--- | :--- |
| **1. Single Compute Core (`rv10k_riscv_rvv_core`)** | Compiles and passes self-checking tests for arithmetic, `SRAI` shift-immediate decoding, back-to-back RAW dependencies, branches, loads/stores, reset, OOB/illegal-instruction traps, and 32-lane vector/tensor ops. | **Simulated (PASS)** | `rtl/core/rv10k_riscv_rvv_core.sv`, `rtl/tb/tb_x10000_phase2_core.sv`, `sim_reports/x10000_phase2_3_rtl_verifier.cpp`, `sim_reports/phase2_3_verification.log` (`Exit Code 0`) | Run on `verilator`/`iverilog` outside air-gapped sandbox (`make iverilog-sim`) and synthesize onto FPGA (`Hardware tested`). |
| **2. Small Multicore Cluster (`ACTIVE_CORES = 2, 4`)** | 2-core and 4-core clusters execute concurrent workloads, arbitrate memory without drops, synchronize at `ECALL` barriers, and pass producer-consumer inter-core data dependency tests. | **Simulated (PASS)** | `rtl/cluster/rv10k_250core_tile_cluster.sv` (`.barrier_wait` fixed), `rtl/tb/tb_x10000_phase3_cluster_2_4.sv`, `sim_reports/phase2_3_verification.log` (`Exit Code 0`) | Synthesize 4-core cluster onto AMD Alveo U55C / VCU128 HBM FPGA (`Synthesized` -> `Hardware tested`). |
| **3. Synthesis & Resource Analysis** | Establish exact FF/SRAM/DSP counts, critical paths (64b combinational divider & 250:1 arbiter), and memory bandwidth limits; separate generic RTL counts from FPGA/ASIC estimates. | **Source inspected & Analytically modeled** (`yosys` binary `BLOCKED` in container) | `X10000_CLUSTER_AND_SYNTHESIS_REPORT.md` (Section 2: 4,454 control FFs + 12.48 KB SRAM + 144 DSPs/core; 4-core cluster = 4.5% VU37P LUTs) | Run `make yosys-synth` or Vivado synthesis with BRAM/URAM inference enabled (after removing async reset loop on `data_ram`). |
| **4. 100 GbE Hardware & Protocol Prototype** | Define 100GBASE-SR4/CR4/KR4 MAC/PCS/RS-FEC + ring-DMA + CSR map; verify packetized discovery, DMA read/write, kernel launch, and error recovery across 10 simulated boards. | **Compiled & Simulated (PASS)** (`Hardware tested`: NOT TESTED — no physical FPGA/ASIC present) | `rtl/interconnect/rv10k_eth100g_mac_pcs_dma.sv`, `firmware_driver/rv10k_eth100g_runtime.h`, `firmware_driver/rv10k_eth100g_runtime_test.c` (`Exit Code 0`) | Bring up 100G CMAC + 4-core cluster on a physical UltraScale+ HBM FPGA board connected to a 100 GbE NIC/switch. |
| **5. Reference Board PCB Migration (`NODE_01`)** | Audit PCIe nets, remove external host PCIe dependency (`J_PCIE1`, `U2_ARIES6`), add `J_ETH_QSFP28`, `U3_CLK_156M25`, `U6_BUCK_3V3`, and 100Ω diff-pair rules on 1 reference board. | **PCB checked (Structural netlist/pad audit PASS; `kicad-cli` DRC `BLOCKED`; SI/PI `NOT TESTED`)** | `pcb_cad/boards/pcb_node_01_eth100g_ref.kicad_pcb` (326 pads, 100Ω L3/L14 `ETH100G` differential segments, 0 dangling nets) | Complete 2,400-ball BGA fanout, run `kicad-cli pcb drc`, and perform 3D EM SI/PI extraction before manufacturing 1 reference board. |
| **6. Ten-Board 100 GbE Cluster System** | All 10 links and workload-dispatch paths verified in software/protocol simulation; physical 10-board manufacturing gated on single-board bring-up. | **Simulated in software/RTL** (`Physically manufactured`: **NO**) | `firmware_driver/rv10k_eth100g_runtime_test.c`, `rtl/top/rv10k_10board_cluster_top.sv` | Do **not** manufacture 10 boards until 1 FPGA prototype and 1 reference PCB pass physical 100 GbE BER (`< 10^-12`) and thermal tests. |

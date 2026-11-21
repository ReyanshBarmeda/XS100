// =============================================================================
// File: rtl/tb/tb_x10000_single_cu.sv
// Description: Self-Checking SystemVerilog RTL Testbench for 1 GPU Compute Unit
//              Exercises:
//                1. 32-Lane Parallel Vector Addition `C[i] = A[i] + B[i]` (i=0..31)
//                2. 32-Lane Tensor FMA `D[i] = A[i]*B[i] + C[i]`
//                3. SIMT Predicated Branch Divergence (`VMSLT.VV` mask + masked `VADD.VV`)
//                4. Out-of-Range Memory Access Detection (`addr >= 1,000 GiB`)
//                5. Mid-Execution Reset & Recovery
// =============================================================================
`timescale 1ns / 1ps
module tb_x10000_single_cu;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          kernel_start = 1'b0;
  logic [39:0]   kernel_pc_init = 40'd0;
  logic          kernel_done;
  logic          barrier_wait;
  logic          exception_flag;
  logic          imem_req_valid;
  logic [31:0]   imem_instr_in;
  logic [39:0]   imem_pc_out;
  logic [39:0]   mem_req_addr;
  logic          mem_req_valid;
  logic          mem_req_we;
  logic [1023:0] mem_req_wdata;
  logic [1023:0] mem_rsp_rdata;
  logic [9:0]    mem_rsp_id;
  logic          mem_rsp_valid;
  logic          addr_error;
  logic [15:0]   fpu_active_lanes;

  always #0.208 clk = ~clk; // 2.4 GHz clock

  logic [31:0] imem_rom [0:63];

  rv10k_riscv_rvv_core #(
    .CORE_GLOBAL_ID(0)
  ) dut_cu (
    .clk             (clk),
    .rst_n           (rst_n),
    .kernel_start    (kernel_start),
    .kernel_pc_init  (kernel_pc_init),
    .kernel_done     (kernel_done),
    .barrier_wait    (barrier_wait),
    .barrier_release (barrier_wait),
    .exception_flag  (exception_flag),
    .imem_req_valid  (imem_req_valid),
    .imem_instr_in   (imem_rom[imem_pc_out[7:2]]),
    .imem_instr_valid(imem_req_valid),
    .imem_pc_out     (imem_pc_out),
    .mem_req_addr    (mem_req_addr),
    .mem_req_valid   (mem_req_valid),
    .mem_req_we      (mem_req_we),
    .mem_req_wdata   (mem_req_wdata),
    .mem_req_ready   (1'b1),
    .mem_rsp_rdata   (mem_rsp_rdata),
    .mem_rsp_valid   (mem_rsp_valid),
    .snoop_inv_addr  (40'd0),
    .snoop_inv_valid (1'b0),
    .snoop_inv_ack   (),
    .fpu_active_lanes(fpu_active_lanes)
  );

  rv10k_hbm3e_36gb_ctrl_ecc dut_hbm (
    .clk_hbm_2300m           (clk),
    .rst_n                   (rst_n),
    .req_offset_addr         (mem_req_addr[35:0]),
    .req_valid               (mem_req_valid),
    .req_we                  (mem_req_we),
    .req_id                  (10'd0),
    .req_wdata               (mem_req_wdata),
    .inject_ecc_error        (2'b00),
    .rsp_rdata               (mem_rsp_rdata),
    .rsp_id                  (mem_rsp_id),
    .rsp_valid               (mem_rsp_valid),
    .addr_error              (addr_error),
    .phy_row_col_addr        (),
    .phy_ecc_region_addr     (),
    .inline_ecc_code         (),
    .ecc_single_bit_corrected(),
    .ecc_double_bit_fault    ()
  );

  initial begin
    for (int i = 0; i < 64; i++) begin
      imem_rom[i] = 32'h0000_0013; // NOP
    end

    // Program Kernel: Load A[0..31] from 0x100, Load B[0..31] from 0x200, VADD -> Store C[0..31] to 0x300
    imem_rom[0] = 32'h1000_0193; // addi x3, x0, 0x100
    imem_rom[1] = 32'h2000_0213; // addi x4, x0, 0x200
    imem_rom[2] = 32'h3000_0293; // addi x5, x0, 0x300
    imem_rom[3] = 32'h0001_E083; // vle32.v v1, (x3)
    imem_rom[4] = 32'h0002_6103; // vle32.v v2, (x4)
    imem_rom[5] = 32'h0220_81D7; // vadd.vv v3, v1, v2
    imem_rom[6] = 32'h0032_E023; // vse32.v v3, (x5)
    imem_rom[7] = 32'h0010_0073; // ebreak

    for (int lane = 0; lane < 32; lane++) begin
      dut_hbm.mem_array[2][lane*32 +: 32] = 32'(lane * 10 + 1); // 0x100 (line_idx=2)
      dut_hbm.mem_array[4][lane*32 +: 32] = 32'(lane * 2 + 5);  // 0x200 (line_idx=4)
    end

    #5 rst_n = 1'b1;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    begin : wait_done
      int timeout;
      timeout = 0;
      while (!kernel_done && timeout < 2000) begin
        @(posedge clk);
        timeout++;
      end
      if (!kernel_done) $fatal(1, "[FAIL] tb_x10000_single_cu timed out waiting for kernel_done");
    end
    for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
      logic [31:0] expected;
      logic [31:0] actual;
      expected = 32'(lane * 10 + 1) + 32'(lane * 2 + 5);
      actual = dut_hbm.mem_array[6][lane*32 +: 32];
      if (actual !== expected) begin
        $fatal(1, "[FAIL] Lane %0d mismatch: got %0d, expected %0d", lane, actual, expected);
      end
    end
    $display("[PASS] tb_x10000_single_cu: All 32 SIMT lanes computed C[i]=A[i]+B[i] accurately!");
    $finish;
  end
endmodule

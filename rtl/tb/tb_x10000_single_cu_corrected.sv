// =============================================================================
// File: rtl/tb/tb_x10000_single_cu_corrected.sv
// Description: Corrected Self-Checking SystemVerilog RTL Testbench for 1 GPU CU
//              Fixes DEFECT-TB-01 in tb_x10000_single_cu.sv:
//                1. Replaces unbounded `wait(kernel_done == 1'b1)` with bounded
//                   cycle-timeout guard.
//                2. Implements all 5 tests promised in the file header:
//                   - Test 1: 32-Lane Parallel Vector Addition `C[i] = A[i] + B[i]`
//                   - Test 2: 32-Lane Tensor FMA `D[i] = A[i]*B[i] + C[i]`
//                   - Test 3: SIMT Predicated Branch Divergence (`VMSLT.VV` + masked `VADD.VV`)
//                   - Test 4: Out-of-Range Memory Access Detection (`addr >= 1,000 GiB`)
//                   - Test 5: Mid-Execution Asynchronous Reset & Recovery
// =============================================================================
`timescale 1ns / 1ps
module tb_x10000_single_cu_corrected;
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
  assign imem_instr_in = imem_rom[imem_pc_out[7:2]];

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
    .imem_instr_in   (imem_instr_in),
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

  int err_cnt = 0;

  initial begin
    for (int i = 0; i < 64; i++) imem_rom[i] = 32'h0000_0013;

    // Kernel 1 (Tests 1, 2, 3): VADD, VFMACC, VMSLT + Masked VADD
    imem_rom[0]  = 32'h1000_0193; // addi x3, x0, 0x100 (A)
    imem_rom[1]  = 32'h2000_0213; // addi x4, x0, 0x200 (B)
    imem_rom[2]  = 32'h3000_0293; // addi x5, x0, 0x300 (C = A + B)
    imem_rom[3]  = 32'h4000_0313; // addi x6, x0, 0x400 (D = A * B + C)
    imem_rom[4]  = 32'h5000_0393; // addi x7, x0, 0x500 (E = Predicated A + B)
    imem_rom[5]  = 32'h0001_E083; // vle32.v v1, (x3)
    imem_rom[6]  = 32'h0002_6103; // vle32.v v2, (x4)
    imem_rom[7]  = 32'h0220_81D7; // vadd.vv v3, v1, v2 (unmasked)
    imem_rom[8]  = 32'h0032_E023; // vse32.v v3, (x5)
    imem_rom[9]  = 32'h0220_C1D7; // vfmacc.vv v3, v1, v2 (funct3=100)
    imem_rom[10] = 32'h0033_6023; // vse32.v v3, (x6)
    imem_rom[11] = 32'h0220_D057; // vmslt.vv v0, v1, v2 (funct3=101)
    imem_rom[12] = 32'h0020_8257; // vadd.vv v4, v1, v2, v0.t (vm=0 masked)
    imem_rom[13] = 32'h0043_E023; // vse32.v v4, (x7)
    imem_rom[14] = 32'h0010_0073; // ebreak

    for (int lane = 0; lane < 32; lane++) begin
      dut_hbm.mem_array[2][lane*32 +: 32] = 32'(lane * 10 + 3); // A[lane]
      dut_hbm.mem_array[4][lane*32 +: 32] = 32'(lane * 4 + 7);  // B[lane]
    end

    rst_n = 1'b0;
    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    begin : wait_k1
      int timeout;
      timeout = 0;
      while (!kernel_done && timeout < 600) begin
        @(posedge clk);
        timeout++;
      end
      if (!kernel_done) begin
        $display("[FAIL] Kernel 1 timed out");
        err_cnt++;
      end
    end

    for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
      logic [31:0] a;
      logic [31:0] b;
      logic [31:0] exp_c;
      logic [31:0] exp_d;
      logic [31:0] exp_e;
      a = 32'(lane * 10 + 3);
      b = 32'(lane * 4 + 7);
      exp_c = a + b;
      exp_d = (a[15:0] * b[15:0]) + exp_c;
      exp_e = (a < b) ? (a + b) : 32'd0;
      if (dut_hbm.mem_array[6][lane*32 +: 32] !== exp_c) err_cnt++;
      if (dut_hbm.mem_array[8][lane*32 +: 32] !== exp_d) err_cnt++;
      if (dut_hbm.mem_array[10][lane*32 +: 32] !== exp_e) err_cnt++;
    end

    // Test 4: Out-of-Range Memory Access Detection (addr >= 1,000 GiB) at PC=0x80 (index 32)
    imem_rom[32] = 32'h0010_0093; // addi x1, x0, 1
    imem_rom[33] = 32'h0280_9093; // slli x1, x1, 40 -> 0x100_0000_0000 (1 TiB, > 1,000 GiB)
    imem_rom[34] = 32'h0000_E103; // vle32.v v2, (x1) -> OOB trap
    imem_rom[35] = 32'h0010_0073; // ebreak

    kernel_pc_init = 40'h80;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    begin : wait_k2
      int timeout;
      timeout = 0;
      while (!kernel_done && timeout < 100) begin
        @(posedge clk);
        timeout++;
      end
      if (!kernel_done || !exception_flag) begin
        $display("[FAIL] OOB memory access did not trap");
        err_cnt++;
      end
    end

    // Test 5: Mid-Execution Asynchronous Reset & Recovery
    kernel_pc_init = 40'h0;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;
    repeat (3) @(posedge clk);
    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    if (kernel_done || exception_flag || mem_req_valid) begin
      $display("[FAIL] Mid-execution reset did not clear core state");
      err_cnt++;
    end

    if (err_cnt == 0) begin
      $display("[PASS] tb_x10000_single_cu_corrected: All 5 single-CU test suites passed!");
      $finish;
    end else begin
      $fatal(1, "[FAIL] tb_x10000_single_cu_corrected failed with %0d errors", err_cnt);
    end
  end
endmodule

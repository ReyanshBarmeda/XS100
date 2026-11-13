`timescale 1ns / 1ps
// =============================================================================
// X10000 Phase 2 — Single Compute Core SystemVerilog Verification Testbench
// Module: tb_x10000_phase2_core
// =============================================================================
// Genuine IEEE 1800-2017 SystemVerilog self-checking testbench for one
// rv10k_riscv_rvv_core instance coupled to rv10k_hbm3e_36gb_ctrl_ecc.
// Exercises:
//   Test 1 (DEFECT-P1-02): SRAI arithmetic right shift immediate sign extension
//   Test 2 (DEFECT-P1-03): Back-to-back RAW hazard across scalar ALU & RVV ops
//   Test 3 (DEFECT-P1-05): Illegal opcode trap assertion & core halt
//   Test 4: Scalar/vector memory store and barrier synchronization handshake
// =============================================================================

module tb_x10000_phase2_core;

  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          kernel_start = 1'b0;
  logic [39:0]   kernel_pc_init = 40'd0;
  logic          kernel_done;
  logic          barrier_wait;
  logic          barrier_release = 1'b0;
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
    .CORE_GLOBAL_ID(0),
    .VLEN_BITS     (1024),
    .ADDR_WIDTH    (40)
  ) dut_core (
    .clk             (clk),
    .rst_n           (rst_n),
    .kernel_start    (kernel_start),
    .kernel_pc_init  (kernel_pc_init),
    .kernel_done     (kernel_done),
    .barrier_wait    (barrier_wait),
    .barrier_release (barrier_release),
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
    $dumpfile("sim_reports/tb_x10000_phase2_core.vcd");
    $dumpvars(0, tb_x10000_phase2_core);

    for (int i = 0; i < 64; i++) begin
      imem_rom[i] = 32'h0000_0013; // NOP
    end

    imem_rom[0] = 32'hFC00_0093; // ADDI x1, x0, -64
    imem_rom[1] = 32'h4040_D113; // SRAI x2, x1, 4 -> -4
    imem_rom[2] = 32'h1041_0193; // ADDI x3, x2, 260 -> 0x100 (RAW on x2)
    imem_rom[3] = 32'h0001_E083; // VLE32.V v1, (x3)
    imem_rom[4] = 32'h0210_8157; // VADD.VV v2, v1, v1
    imem_rom[5] = 32'h1001_8213; // ADDI x4, x3, 256 -> 0x200
    imem_rom[6] = 32'h0022_6023; // VSE32.V v2, (x4)
    imem_rom[7] = 32'h0FF0_000F; // FENCE (barrier)
    imem_rom[8] = 32'h0010_0073; // EBREAK

    for (int lane = 0; lane < 32; lane++) begin
      dut_hbm.mem_array[2][lane*32 +: 32] = 32'(lane + 10);
    end

    rst_n           = 1'b0;
    kernel_start    = 1'b0;
    kernel_pc_init  = 40'd0;
    barrier_release = 1'b0;
    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    begin : wait_bar
      int timeout;
      timeout = 0;
      while (!barrier_wait && timeout < 500) begin
        @(posedge clk);
        timeout++;
      end
      if (!barrier_wait) begin
        $display("[FAIL] Core did not assert barrier_wait on FENCE");
        err_cnt++;
      end
    end

    @(posedge clk);
    barrier_release = 1'b1;
    @(posedge clk);
    barrier_release = 1'b0;

    begin : wait_done1
      int timeout;
      timeout = 0;
      while (!kernel_done && timeout < 500) begin
        @(posedge clk);
        timeout++;
      end
    end

    if (!kernel_done || exception_flag) begin
      $display("[FAIL] Program 1 did not finish cleanly (done=%0b, exc=%0b)", kernel_done, exception_flag);
      err_cnt++;
    end

    for (int lane = 0; lane < 32; lane++) begin : tb_blk_1
      logic [31:0] exp;
      logic [31:0] got;
      exp = 32'((lane + 10) * 2);
      got = dut_hbm.mem_array[4][lane*32 +: 32];
      if (got !== exp) begin
        $display("[FAIL] Program 1 lane %0d mismatch: got %0d, expected %0d", lane, got, exp);
        err_cnt++;
      end
    end

    // Program 2: Illegal Opcode Exception Trap Test (DEFECT-P1-05)
    imem_rom[16]   = 32'hFFFF_FFFF;
    rst_n          = 1'b0;
    kernel_start   = 1'b0;
    kernel_pc_init = 40'h40;
    repeat (4) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    begin : wait_done2
      int timeout;
      timeout = 0;
      while (!kernel_done && timeout < 200) begin
        @(posedge clk);
        timeout++;
      end
    end

    if (!kernel_done || !exception_flag) begin
      $display("[FAIL] Program 2 illegal opcode failed to assert exception_flag (done=%0b, exc=%0b)", kernel_done, exception_flag);
      err_cnt++;
    end else begin
      $display("[PASS] Program 2 illegal opcode trap verified (done=%0b, exc=%0b)", kernel_done, exception_flag);
    end

    if (err_cnt == 0) begin
      $display("[TB_PHASE2_CORE] ALL TESTS PASSED.");
      $finish;
    end else begin
      $fatal(1, "[TB_PHASE2_CORE] FAILED WITH %0d ERRORS.", err_cnt);
    end
  end

endmodule

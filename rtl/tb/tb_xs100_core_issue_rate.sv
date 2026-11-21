`timescale 1ns / 1ps
// Core issue-rate + BF16 kernel test: one rv10k_riscv_rvv_core + HBM3E controller.
// Runs vle32 x2, then 64 chained BF16 vdot2 -> FP32 accumulates, vse32, ebreak.
// Checks (1) vdot2 issues back-to-back at 1 per cycle, (2) results bit-exact vs sim_reports/bf16_ref.py.
module tb_xs100_core_issue_rate;
  localparam int NVDOT = 64;

  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic          kernel_start = 1'b0;
  logic          kernel_done;
  logic          barrier_wait;
  logic          exception_flag;
  logic          imem_req_valid;
  logic [31:0]   imem_instr_in;
  logic [39:0]   imem_pc_out;
  logic [39:0]   mem_req_addr;
  logic          mem_req_valid, mem_req_we;
  logic [1023:0] mem_req_wdata, mem_rsp_rdata;
  logic [9:0]    mem_rsp_id;
  logic          mem_rsp_valid, addr_error;
  logic [15:0]   fpu_active_lanes;

  always #0.208 clk = ~clk;

  logic [31:0] imem_rom [0:127];
  assign imem_instr_in = imem_rom[imem_pc_out[8:2]];
  logic [31:0] kvec [0:95];

  rv10k_riscv_rvv_core #(.CORE_GLOBAL_ID(0), .VLEN_BITS(1024), .ADDR_WIDTH(40)) dut_core (
    .clk(clk), .rst_n(rst_n), .kernel_start(kernel_start), .kernel_pc_init(40'd0),
    .kernel_done(kernel_done), .barrier_wait(barrier_wait), .barrier_release(1'b0),
    .exception_flag(exception_flag), .imem_req_valid(imem_req_valid), .imem_instr_in(imem_instr_in),
    .imem_instr_valid(imem_req_valid), .imem_pc_out(imem_pc_out),
    .mem_req_addr(mem_req_addr), .mem_req_valid(mem_req_valid), .mem_req_we(mem_req_we),
    .mem_req_wdata(mem_req_wdata), .mem_req_ready(1'b1), .mem_rsp_rdata(mem_rsp_rdata),
    .mem_rsp_valid(mem_rsp_valid), .snoop_inv_addr(40'd0), .snoop_inv_valid(1'b0),
    .snoop_inv_ack(), .fpu_active_lanes(fpu_active_lanes)
  );

  rv10k_hbm3e_36gb_ctrl_ecc dut_hbm (
    .clk_hbm_2300m(clk), .rst_n(rst_n), .req_offset_addr(mem_req_addr[36:0]),
    .req_valid(mem_req_valid), .req_we(mem_req_we), .req_id(10'd0), .req_wdata(mem_req_wdata),
    .inject_ecc_error(2'b00), .rsp_rdata(mem_rsp_rdata), .rsp_id(mem_rsp_id),
    .rsp_valid(mem_rsp_valid), .addr_error(addr_error), .phy_row_col_addr(),
    .phy_ecc_region_addr(), .inline_ecc_code(), .ecc_single_bit_corrected(), .ecc_double_bit_fault()
  );

  integer cyc, first_vdot, last_vdot, n_vdot, first_load, errs, i;
  logic [31:0] vdot_instr, got;

  // cycle counters sampled on the clock edge
  always @(posedge clk) begin
    if (!rst_n) begin
      cyc = 0; first_vdot = -1; last_vdot = -1; n_vdot = 0; first_load = -1;
    end else begin
      cyc = cyc + 1;
      if (dut_core.state_q == 3'd2 && dut_core.opcode == 7'h03 && first_load < 0) first_load = cyc;
      if (dut_core.is_vec_op && dut_core.ir_q[31] && dut_core.funct3 == 3'b110) begin
        if (first_vdot < 0) first_vdot = cyc;
        last_vdot = cyc;
        n_vdot = n_vdot + 1;
      end
    end
  end

  initial begin
    $readmemh("sim_reports/bf16_kernel_vectors.hex", kvec);
    for (i = 0; i < 128; i = i + 1) imem_rom[i] = 32'h0000_0013;
    imem_rom[0] = 32'h1000_0193; // addi x3, x0, 0x100
    imem_rom[1] = 32'h1800_0213; // addi x4, x0, 0x180
    imem_rom[2] = 32'h5000_0293; // addi x5, x0, 0x500
    imem_rom[3] = 32'h0001_E083; // vle32.v v1, (x3)
    imem_rom[4] = 32'h0002_6103; // vle32.v v2, (x4)
    // vdot2.bf16 v3, v1, v2 : bit31=1 (BF16), vm=1, rs2=2, rs1=1, funct3=110, rd=3, opcode OP-V
    vdot_instr = (32'd1 << 31) | (32'd1 << 25) | (32'd2 << 20) | (32'd1 << 15) | (32'd6 << 12) | (32'd3 << 7) | 32'h57;
    for (i = 0; i < NVDOT; i = i + 1) imem_rom[5 + i] = vdot_instr;
    imem_rom[5 + NVDOT]     = 32'h0032_E023; // vse32.v v3, (x5)
    imem_rom[5 + NVDOT + 1] = 32'h0010_0073; // ebreak

    for (i = 0; i < 32; i = i + 1) begin
      dut_hbm.mem_array[2][i*32 +: 32] = kvec[i];
      dut_hbm.mem_array[3][i*32 +: 32] = kvec[32 + i];
    end

    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);
    kernel_start = 1'b1;
    @(posedge clk);
    kernel_start = 1'b0;

    i = 0;
    while (!kernel_done && i < 3000) begin @(posedge clk); i = i + 1; end
    if (!kernel_done || exception_flag) $fatal(1, "[FAIL] core issue-rate kernel did not finish cleanly (done=%0b exc=%0b)", kernel_done, exception_flag);

    errs = 0;
    for (i = 0; i < 32; i = i + 1) begin
      got = dut_hbm.mem_array[10][i*32 +: 32];
      if (got !== kvec[64 + i]) begin
        errs = errs + 1;
        if (errs <= 5) $display("[MISMATCH] lane %0d got=%h exp=%h", i, got, kvec[64 + i]);
      end
    end
    if (errs != 0) $fatal(1, "[FAIL] BF16 kernel: %0d / 32 lanes mismatched vs Python reference", errs);

    $display("[PERF] %0d vdot2 issued in %0d cycles (first@%0d last@%0d) = %0d FLOP/cycle/core; first load @%0d, kernel total %0d cycles",
             n_vdot, last_vdot - first_vdot + 1, first_vdot, last_vdot,
             (n_vdot * 128) / (last_vdot - first_vdot + 1), first_load, cyc);
    if (n_vdot != NVDOT) $fatal(1, "[FAIL] expected %0d vdot2 executes, saw %0d", NVDOT, n_vdot);
    if (last_vdot - first_vdot + 1 != NVDOT) $fatal(1, "[FAIL] vdot2 not issued back-to-back (%0d cycles for %0d ops)", last_vdot - first_vdot + 1, NVDOT);
    $display("[PASS] tb_xs100_core_issue_rate: %0d chained BF16 vdot2 bit-exact, issued 1/cycle (128 FLOP/cycle/core)", NVDOT);
    $finish;
  end
endmodule

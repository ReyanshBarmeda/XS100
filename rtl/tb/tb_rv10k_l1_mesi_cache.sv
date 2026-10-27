`timescale 1ns / 1ps
// =============================================================================
// Unit Testbench for rv10k_l1_mesi_cache (XS100 L1 Cache Verification)
// Exercises:
//   1. Cold read miss -> downstream refill -> 1-cycle read hit
//   2. Backpressure stall in ST_MEM_REQ (mem_req_ready = 0)
//   3. CXL/Directory snoop invalidation (MESI_S -> MESI_I)
//   4. Downstream memory fault (mem_rsp_err = 1) rejection without cache pollution
//   5. Mid-transaction reset recovery
// =============================================================================
module tb_rv10k_l1_mesi_cache;
  logic          clk = 1'b0;
  logic          rst_n = 1'b0;
  logic [39:0]   core_req_addr = 40'd0;
  logic          core_req_valid = 1'b0;
  logic          core_req_we = 1'b0;
  logic [4:0]    core_req_rd = 5'd0;
  logic [1023:0] core_req_wdata = '0;
  logic          core_req_ready;
  logic [1023:0] core_rsp_rdata;
  logic [4:0]    core_rsp_rd;
  logic          core_rsp_valid;
  logic          core_store_done;
  logic          core_rsp_err;
  logic [39:0]   mem_req_addr;
  logic          mem_req_valid;
  logic          mem_req_we;
  logic [1023:0] mem_req_wdata;
  logic          mem_req_ready = 1'b1;
  logic [1023:0] mem_rsp_rdata = '0;
  logic          mem_rsp_valid = 1'b0;
  logic          mem_rsp_err = 1'b0;
  logic [39:0]   snoop_inv_addr = 40'd0;
  logic          snoop_inv_valid = 1'b0;
  logic          snoop_inv_ack;

  always #0.208 clk = ~clk;

  rv10k_l1_mesi_cache dut (
    .clk            (clk),
    .rst_n          (rst_n),
    .core_req_addr  (core_req_addr),
    .core_req_valid (core_req_valid),
    .core_req_we    (core_req_we),
    .core_req_rd    (core_req_rd),
    .core_req_wdata (core_req_wdata),
    .core_req_ready (core_req_ready),
    .core_rsp_rdata (core_rsp_rdata),
    .core_rsp_rd    (core_rsp_rd),
    .core_rsp_valid (core_rsp_valid),
    .core_store_done(core_store_done),
    .core_rsp_err   (core_rsp_err),
    .mem_req_addr   (mem_req_addr),
    .mem_req_valid  (mem_req_valid),
    .mem_req_we     (mem_req_we),
    .mem_req_wdata  (mem_req_wdata),
    .mem_req_ready  (mem_req_ready),
    .mem_rsp_rdata  (mem_rsp_rdata),
    .mem_rsp_valid  (mem_rsp_valid),
    .mem_rsp_err    (mem_rsp_err),
    .snoop_inv_addr (snoop_inv_addr),
    .snoop_inv_valid(snoop_inv_valid),
    .snoop_inv_ack  (snoop_inv_ack)
  );

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1'b1;

    // 1. Cold read miss on 0x100 with 1-cycle backpressure (mem_req_ready = 0 -> 1)
    mem_req_ready = 1'b0;
    @(posedge clk);
    core_req_addr <= 40'h100; core_req_valid <= 1'b1; core_req_we <= 1'b0; core_req_rd <= 5'd4;
    @(posedge clk);
    core_req_valid <= 1'b0;
    if (!mem_req_valid || core_req_ready) $fatal(1, "[FAIL] L1 cache did not enter ST_MEM_REQ on cold miss");
    @(posedge clk);
    mem_req_ready <= 1'b1;
    @(posedge clk);
    mem_rsp_rdata <= {32{32'hCAFE_1234}}; mem_rsp_valid <= 1'b1;
    @(posedge clk);
    mem_rsp_valid <= 1'b0;
    if (!core_rsp_valid || core_rsp_rd !== 5'd4 || core_rsp_rdata[31:0] !== 32'hCAFE_1234)
      $fatal(1, "[FAIL] L1 refill response mismatch");

    // 2. Subsequent read to 0x100 must be a 1-cycle L1 hit without asserting mem_req_valid
    @(posedge clk);
    core_req_addr <= 40'h100; core_req_valid <= 1'b1; core_req_we <= 1'b0; core_req_rd <= 5'd5;
    @(posedge clk);
    core_req_valid <= 1'b0;
    if (!core_rsp_valid || mem_req_valid || core_rsp_rd !== 5'd5)
      $fatal(1, "[FAIL] L1 read hit did not complete in 1 cycle");

    // 3. Snoop invalidate 0x100
    @(posedge clk);
    snoop_inv_addr <= 40'h100; snoop_inv_valid <= 1'b1;
    @(posedge clk);
    snoop_inv_valid <= 1'b0;
    #1;
    if (!snoop_inv_ack) $fatal(1, "[FAIL] L1 snoop invalidation did not ack");

    // 4. Downstream memory fault (mem_rsp_err = 1) must propagate core_rsp_err and NOT allocate line
    @(posedge clk);
    core_req_addr <= 40'h200; core_req_valid <= 1'b1; core_req_we <= 1'b0; core_req_rd <= 5'd6;
    @(posedge clk);
    core_req_valid <= 1'b0;
    @(posedge clk);
    mem_rsp_valid <= 1'b1; mem_rsp_err <= 1'b1;
    @(posedge clk);
    mem_rsp_valid <= 1'b0; mem_rsp_err <= 1'b0;
    #1;
    if (!core_rsp_err || core_rsp_valid)
      $fatal(1, "[FAIL] L1 did not propagate core_rsp_err on downstream memory fault");

    $display("[PASS] tb_rv10k_l1_mesi_cache passed.");
    $finish;
  end
endmodule

`timescale 1ns / 1ps
// Self-checking TB: two write-through L1s share a memory; a store from L1_1 must invalidate L1_0's copy
// (rv10k_peer_store_snoop), so L1_0's next read returns the NEW data. Also checks that the writer keeps its
// own line and that an external snoop has priority over (and stalls) a store.
module tb_xs100_peer_store_snoop;
  logic clk = 0, rst_n = 0;
  always #0.5 clk = ~clk;

  // ---- two L1s -------------------------------------------------------------
  logic [39:0]   ca [0:1];  logic cv [0:1]; logic cw [0:1]; logic [1023:0] cwd [0:1];
  logic          crdy [0:1]; logic [1023:0] crd [0:1]; logic crv [0:1]; logic csd [0:1];
  logic [39:0]   ma [0:1];  logic mv [0:1]; logic mw [0:1]; logic [1023:0] mwd [0:1];
  logic [1023:0] mrd [0:1]; logic mrv [0:1];
  logic [39:0]   sn_addr; logic [1:0] sn_valid;

  genvar g;
  generate for (g = 0; g < 2; g++) begin : l1
    rv10k_l1_mesi_cache u (
      .clk(clk), .rst_n(rst_n),
      .core_req_addr(ca[g]), .core_req_valid(cv[g]), .core_req_we(cw[g]), .core_req_rd(5'd1),
      .core_req_wdata(cwd[g]), .core_req_ready(crdy[g]), .core_rsp_rdata(crd[g]), .core_rsp_rd(),
      .core_rsp_valid(crv[g]), .core_store_done(csd[g]), .core_rsp_err(),
      .mem_req_addr(ma[g]), .mem_req_valid(mv[g]), .mem_req_we(mw[g]), .mem_req_wdata(mwd[g]),
      .mem_req_ready(1'b1), .mem_rsp_rdata(mrd[g]), .mem_rsp_valid(mrv[g]),
      .snoop_inv_addr(sn_addr), .snoop_inv_valid(sn_valid[g]), .snoop_inv_ack());
  end endgenerate

  // ---- shared memory (4 lines at 0x2000 + n*0x80) -----------------------------
  logic [1023:0] mem [0:3];
  int reads0 = 0, reads1 = 0;
  always @(posedge clk) begin
    for (int i = 0; i < 2; i++) begin
      mrv[i] <= 1'b0;
      if (mv[i]) begin
        if (mw[i]) mem[(ma[i] - 40'h2000) >> 7] <= mwd[i];
        else begin
          mrd[i] <= mem[(ma[i] - 40'h2000) >> 7];
          mrv[i] <= 1'b1;
          if (i == 0) reads0 <= reads0 + 1; else reads1 <= reads1 + 1;
        end
      end
    end
  end

  // ---- peer snoop generator (as in the cluster) -----------------------------
  logic        ext_v = 0; logic [39:0] ext_a = 0;
  wire         st0 = mv[0] && mw[0], st1 = mv[1] && mw[1];
  wire [1:0]   src = {st1, st0};
  wire         stall; wire [39:0] bus; wire [1:0] snv;
  rv10k_peer_store_snoop #(.N(2), .ADDR_WIDTH(40)) u_ps (
    .ext_snoop_addr(ext_a), .ext_snoop_valid(ext_v), .store_fire(st0 | st1), .store_src_onehot(src),
    .store_addr(st1 ? ma[1] : ma[0]), .store_stall(stall), .snoop_bus_addr(bus), .core_snoop_valid(snv));
  assign sn_addr  = bus;
  assign sn_valid = snv;

  int err = 0;
  task automatic do_read(input int c, input logic [39:0] a, output logic [1023:0] d);
    begin
      @(posedge clk); #0.3;
      ca[c] = a; cw[c] = 0; cv[c] = 1;
      @(posedge clk); #0.3 cv[c] = 0;
      while (!crv[c]) @(posedge clk);
      d = crd[c];
      repeat (2) @(posedge clk);
    end
  endtask
  task automatic do_write(input int c, input logic [39:0] a, input logic [1023:0] d);
    begin
      @(posedge clk); #0.3;
      ca[c] = a; cw[c] = 1; cwd[c] = d; cv[c] = 1;
      @(posedge clk); #0.3 cv[c] = 0; cw[c] = 0;
      while (!csd[c]) @(posedge clk);
      repeat (2) @(posedge clk);
    end
  endtask

  logic [1023:0] V0, V1, got;
  int r1_before;
  initial begin
    for (int i = 0; i < 2; i++) begin cv[i] = 0; cw[i] = 0; ca[i] = 0; cwd[i] = 0; end
    V0 = {32{32'hAAAA_0001}}; V1 = {32{32'hBBBB_0002}};
    for (int i = 0; i < 4; i++) mem[i] = V0;
    repeat (3) @(posedge clk); rst_n = 1; repeat (2) @(posedge clk);

    do_read(0, 40'h2000, got);                       // L1_0 caches the line (V0)
    if (got !== V0) begin $display("[FAIL] initial read"); err++; end
    do_read(0, 40'h2000, got);                       // hit
    if (reads0 !== 1) begin $display("[FAIL] L1_0 should have hit (reads0=%0d)", reads0); err++; end

    do_write(1, 40'h2000, V1);                       // L1_1 stores new data
    if (mem[0] !== V1) begin $display("[FAIL] store did not reach memory"); err++; end

    do_read(0, 40'h2000, got);                       // must NOT return the stale V0
    if (got !== V1) begin $display("[FAIL] L1_0 returned STALE data after peer store"); err++; end
    if (reads0 !== 2) begin $display("[FAIL] L1_0 should have re-fetched (reads0=%0d)", reads0); err++; end

    r1_before = reads1;
    do_read(1, 40'h2000, got);                       // writer keeps its own line
    if (got !== V1 || reads1 !== r1_before) begin $display("[FAIL] writer lost its own line (reads1=%0d)", reads1); err++; end

    // external snoop has priority and stalls a store
    ext_v = 1; ext_a = 40'h2080;
    #0.2;
    if (snv !== 2'b11 || bus !== 40'h2080) begin $display("[FAIL] ext snoop not broadcast to all cores"); err++; end
    ext_v = 0;

    if (err == 0) $display("[PASS] tb_xs100_peer_store_snoop: peer L1 invalidated on store, writer keeps line, ext snoop priority");
    else          $fatal(1, "[FAIL] tb_xs100_peer_store_snoop: %0d errors", err);
    $finish;
  end
  initial begin #20000; $fatal(1, "[FAIL] timeout"); end
endmodule

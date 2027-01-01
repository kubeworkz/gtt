// l1_arbiter_big.v - arbiter for the optional 1536 KiB single-macro L1.
//
// N masters share one single-port sram_393216x32 macro (1536 KiB, 19-bit
// word address). One master is granted per cycle in round-robin order, so
// masters that hit different addresses are served in different cycles.
// A read returns rvalid + rdata one cycle after gnt (gnt is combinational in
// the request cycle). A write completes in the cycle of gnt (no rvalid).
// Addresses at 1536 KiB and above are handled by the macro: read data is 0
// and writes are ignored.
//
// The default chip and tile tests use l1_arbiter.v (4 banks of
// sram_1024x32 = 16 KiB). This module is selected with -DL1_SINGLE_MACRO.
module l1_arbiter_big #(
    parameter N     = 11,
    parameter L1_AW = 19
) (
    input  wire                 clk,
    input  wire                 rst,
    input  wire [N-1:0]         req,
    input  wire [N-1:0]         we,
    input  wire [N*L1_AW-1:0]   addr,
    input  wire [N*32-1:0]      wdata,
    output wire [N-1:0]         gnt,
    output wire [N*32-1:0]      rdata,
    output wire [N-1:0]         rvalid
);
    reg  [3:0]          rr;
    reg  [N-1:0]        gnt_r;
    reg  [3:0]          win;
    reg  [N-1:0]        hi;
    reg  [N-1:0]        cand;
    integer m;

    reg                 ram_en;
    reg                 ram_we;
    reg  [L1_AW-1:0]    ram_addr;
    reg  [31:0]         ram_wdata;
    wire [31:0]         ram_rdata;

    reg                 pend_valid;
    reg                 pend_we;
    reg  [3:0]          pend_master;

    always @* begin
        hi   = req & ({N{1'b1}} << rr);
        cand = (hi != {N{1'b0}}) ? hi : req;
        win  = 4'd0;
        for (m = N-1; m >= 0; m = m - 1)
            if (cand[m]) win = m;
        gnt_r = {N{1'b0}};
        for (m = 0; m < N; m = m + 1)
            if (cand[m] && (win == m)) gnt_r[m] = 1'b1;
        ram_en    = |req;
        ram_we    = 1'b0;
        ram_addr  = {L1_AW{1'b0}};
        ram_wdata = 32'd0;
        for (m = 0; m < N; m = m + 1) begin
            if (gnt_r[m]) begin
                ram_we    = we[m];
                ram_addr  = addr[m*L1_AW +: L1_AW];
                ram_wdata = wdata[m*32 +: 32];
            end
        end
    end

    assign gnt = gnt_r;

    sram_393216x32 u_ram (
        .clk(clk), .en(ram_en), .we(ram_we),
        .addr(ram_addr), .wdata(ram_wdata), .rdata(ram_rdata)
    );

    always @(posedge clk) begin
        if (rst) begin
            rr          <= 4'd0;
            pend_valid  <= 1'b0;
            pend_we     <= 1'b0;
            pend_master <= 4'd0;
        end else begin
            pend_valid  <= |req;
            pend_we     <= ram_we;
            pend_master <= win;
            if (|req) begin
                if (win == N-1) rr <= 4'd0;
                else            rr <= win + 4'd1;
            end
        end
    end

    genvar gm;
    generate
        for (gm = 0; gm < N; gm = gm + 1) begin : g_out
            assign rvalid[gm] = pend_valid && !pend_we &&
                                (pend_master == gm);
            assign rdata[gm*32 +: 32] = rvalid[gm] ? ram_rdata : 32'd0;
        end
    endgenerate
endmodule

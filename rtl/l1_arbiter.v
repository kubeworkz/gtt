// l1_arbiter.v - multi-bank L1 scratchpad arbiter.
//
// N masters share BANKS single-port SRAM banks (sram_1024x32 each).
// Word address mapping: bank = addr[L1_AW-1 : BANK_AW], row = addr[BANK_AW-1:0].
// Each bank runs its own round-robin arbiter, so masters that hit different
// banks are served in the same cycle. A read returns rvalid + rdata one cycle
// after gnt (gnt is combinational in the request cycle). A write completes in
// the cycle of gnt (no rvalid).
module l1_arbiter #(
    parameter N       = 11,
    parameter L1_AW   = 12,
    parameter BANK_AW = 10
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
    localparam BANKS = 1 << (L1_AW - BANK_AW);
    localparam BSW   = L1_AW - BANK_AW;

    reg  [3:0]        rr [0:BANKS-1];
    reg  [BANKS*N-1:0] bgnt;
    reg  [BANKS*4-1:0] bwin;
    reg  [BANKS-1:0]   bend;
    reg  [BANKS-1:0]   bwe_vec;
    reg  [BANKS-1:0]   pend_valid;
    reg  [BANKS-1:0]   pend_we;
    reg  [BANKS*4-1:0] pend_master;
    wire [31:0]        bank_rdata [0:BANKS-1];

    integer b, m;
    reg [N-1:0] hit;
    reg [N-1:0] hi;
    reg [N-1:0] cand;
    reg [3:0]   win;
    reg [N-1:0] mask_hi;

    always @* begin
        bgnt = {BANKS*N{1'b0}};
        bwin = {BANKS*4{1'b0}};
        bend = {BANKS{1'b0}};
        for (b = 0; b < BANKS; b = b + 1) begin
            // Bank hit mask: master m requests this bank (all indices static).
            for (m = 0; m < N; m = m + 1)
                hit[m] = req[m] && ((addr[m*L1_AW + BANK_AW +: BSW]) == b);
            // Round robin starting at rr[b]: prefer requests at index >= rr[b].
            mask_hi = {N{1'b1}} << rr[b];
            hi      = hit & mask_hi;
            cand    = (hi != {N{1'b0}}) ? hi : hit;
            win     = 4'd0;
            for (m = N-1; m >= 0; m = m - 1)
                if (cand[m]) win = m;
            for (m = 0; m < N; m = m + 1)
                bgnt[b*N + m] = cand[m] && (win == m);
            bwin[b*4 +: 4] = win;
            bend[b]        = |hit;
        end
        bwe_vec = {BANKS{1'b0}};
        for (b = 0; b < BANKS; b = b + 1)
            for (m = 0; m < N; m = m + 1)
                if (bgnt[b*N + m]) bwe_vec[b] = we[m];
    end

    genvar gb, gm;
    generate
        for (gb = 0; gb < BANKS; gb = gb + 1) begin : g_bank
            wire [N-1:0] bg = bgnt[gb*N +: N];
            reg          bwe;
            reg  [BANK_AW-1:0] brow;
            reg  [31:0]  bwdata;
            always @* begin
                bwe = 1'b0; brow = {BANK_AW{1'b0}}; bwdata = 32'd0;
                for (m = 0; m < N; m = m + 1) begin
                    if (bg[m]) begin
                        bwe    = we[m];
                        brow   = addr[m*L1_AW +: BANK_AW];
                        bwdata = wdata[m*32 +: 32];
                    end
                end
            end
            sram_1024x32 u_sram (
                .clk(clk), .en(bend[gb]), .we(bwe),
                .addr(brow), .wdata(bwdata), .rdata(bank_rdata[gb])
            );
        end

        for (gm = 0; gm < N; gm = gm + 1) begin : g_out
            wire [BANKS-1:0] gbits;
            wire [31:0] cand [0:BANKS];
            wire [31:0] acc  [0:BANKS];
            wire [BANKS:0] vbits;
            for (gb = 0; gb < BANKS; gb = gb + 1) begin : g_cand
                assign gbits[gb] = bgnt[gb*N + gm];
                assign cand[gb]  = (pend_valid[gb] && !pend_we[gb] &&
                                    (pend_master[gb*4 +: 4] == gm))
                                   ? bank_rdata[gb] : 32'd0;
                assign vbits[gb] = pend_valid[gb] && !pend_we[gb] &&
                                   (pend_master[gb*4 +: 4] == gm);
            end
            assign cand[BANKS] = 32'd0;
            assign acc[0] = 32'd0;
            for (gb = 0; gb < BANKS; gb = gb + 1) begin : g_or
                assign acc[gb+1] = acc[gb] | cand[gb];
            end
            assign vbits[BANKS] = 1'b0;
            assign gnt[gm] = |gbits;
            assign rdata[gm*32 +: 32] = acc[BANKS];
            assign rvalid[gm] = |vbits[BANKS-1:0];
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) begin
            pend_valid  <= {BANKS{1'b0}};
            pend_we     <= {BANKS{1'b0}};
            pend_master <= {BANKS*4{1'b0}};
            for (b = 0; b < BANKS; b = b + 1) rr[b] <= 4'd0;
        end else begin
            for (b = 0; b < BANKS; b = b + 1) begin
                pend_valid[b]       <= bend[b];
                pend_we[b]          <= bwe_vec[b];
                pend_master[b*4 +: 4] <= bwin[b*4 +: 4];
                if (bend[b]) begin
                    if (bwin[b*4 +: 4] == N-1) rr[b] <= 4'd0;
                    else                       rr[b] <= bwin[b*4 +: 4] + 4'd1;
                end
            end
        end
    end
endmodule

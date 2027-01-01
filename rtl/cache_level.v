// cache_level.v - small behavioural set-associative cache model.
//
// Clean-room model used by big_riscv_host for its L1I, L1D, L2 and L3
// levels. Each cache has 64-byte lines. The model stores valid bits, tags
// and line data at the full slide capacities. A lookup returns the stored
// line and the addressed 8-byte word on a hit. A fill copies a full line
// into the victim way, and an invalidate clears matching valid bits.
// Lookup is combinational; fill and invalidate take effect on the clock
// edge. Victim choice is the first invalid way, otherwise a per-set
// round-robin pointer.
module cache_level #(
    parameter ADDR_W     = 64,
    parameter WAYS       = 4,
    parameter SETS       = 128,
    parameter LINE_BYTES = 64,
    parameter WORD_BYTES = 8
) (
    input  wire                     clk,
    input  wire                     rst,
    // combinational lookup
    input  wire [ADDR_W-1:0]        lookup_addr,
    output reg                      lookup_hit,
    output reg [WORD_BYTES*8-1:0]   lookup_rdata,
    output reg [LINE_BYTES*8-1:0]   lookup_line,
    // line fill (posedge)
    input  wire                     fill_en,
    input  wire [ADDR_W-1:0]        fill_addr,
    input  wire [LINE_BYTES*8-1:0]  fill_data,
    // invalidate matching line (posedge)
    input  wire                     inv_en,
    input  wire [ADDR_W-1:0]        inv_addr
);
    localparam LINEW = LINE_BYTES / WORD_BYTES;
    localparam WB    = $clog2(WORD_BYTES);
    localparam LB    = $clog2(LINE_BYTES);
    localparam WW    = (LINEW <= 2) ? 1 : $clog2(LINEW);
    localparam SETB  = $clog2(SETS);
    localparam TAGW  = ADDR_W - LB - SETB;
    localparam LINES = WAYS * SETS;
    localparam WAYB  = (WAYS <= 2) ? 1 : (WAYS <= 4) ? 2 : (WAYS <= 8) ? 3 : 4;
    localparam DW    = LINE_BYTES * 8;
    localparam WORDW = WORD_BYTES * 8;

    reg [LINES-1:0] valid;
    reg [TAGW-1:0]  tag  [0:LINES-1];
    // Line data is one wide vector so simulator elaboration stays fast.
    reg [LINES*DW-1:0] data;
    reg [WAYB-1:0]  rr   [0:SETS-1];

    // ------------------------------------------------------------ lookup
    always @* begin : lookup_blk
        integer li;
        integer line;
        reg [SETB-1:0] s;
        reg [TAGW-1:0] t;
        reg [WW-1:0]   w;
        s = lookup_addr[LB +: SETB];
        t = lookup_addr[LB+SETB +: TAGW];
        w = lookup_addr[WB +: WW];
        lookup_hit   = 1'b0;
        lookup_rdata = {WORDW{1'b0}};
        lookup_line  = {DW{1'b0}};
        for (li = 0; li < WAYS; li = li + 1) begin
            line = s * WAYS + li;
            if (valid[line] && (tag[line] == t)) begin
                lookup_hit   = 1'b1;
                lookup_line  = data[line * DW +: DW];
                lookup_rdata = data[line * DW + w * WORDW +: WORDW];
            end
        end
    end

    // ------------------------------------------------------- fill / inv
    always @(posedge clk) begin : seq_blk
        integer i;
        integer line;
        integer way;
        reg [SETB-1:0] s;
        reg [TAGW-1:0] t;
        reg found;
        if (rst) begin
            valid <= {LINES{1'b0}};
            for (i = 0; i < SETS; i = i + 1)
                rr[i] <= {WAYB{1'b0}};
        end else begin
            if (fill_en) begin
                s = fill_addr[LB +: SETB];
                t = fill_addr[LB+SETB +: TAGW];
                found = 1'b0;
                way = 0;
                for (i = 0; i < WAYS; i = i + 1) begin
                    line = s * WAYS + i;
                    if (!found && !valid[line]) begin
                        found = 1'b1;
                        way = i;
                    end
                end
                if (!found)
                    way = rr[s];
                line = s * WAYS + way;
                valid[line] <= 1'b1;
                tag[line]   <= t;
                data[line * DW +: DW] <= fill_data;
                if (way == WAYS-1)
                    rr[s] <= {WAYB{1'b0}};
                else
                    rr[s] <= way + 1;
            end
            if (inv_en) begin
                s = inv_addr[LB +: SETB];
                t = inv_addr[LB+SETB +: TAGW];
                for (i = 0; i < WAYS; i = i + 1) begin
                    line = s * WAYS + i;
                    if (valid[line] && (tag[line] == t))
                        valid[line] <= 1'b0;
                end
            end
        end
    end
endmodule

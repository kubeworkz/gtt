// cache_level.v - small behavioural set-associative cache tag model.
//
// Clean-room model used by big_riscv_host for its L1I, L1D, L2 and L3
// levels. Each cache has 64-byte lines. The model tracks valid bits, tags,
// fills and invalidations at the full slide capacities. Data storage is
// abstracted by the host's shared backing memory (writes are write-through
// and invalidate matching tags), so a lookup only reports hit or miss.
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
    // combinational tag lookup
    input  wire [ADDR_W-1:0]        lookup_addr,
    output reg                      lookup_hit,
    // line fill (posedge)
    input  wire                     fill_en,
    input  wire [ADDR_W-1:0]        fill_addr,
    // invalidate matching line (posedge)
    input  wire                     inv_en,
    input  wire [ADDR_W-1:0]        inv_addr
);
    localparam LINEW = LINE_BYTES / WORD_BYTES;
    localparam WB    = $clog2(WORD_BYTES);
    localparam LB    = $clog2(LINE_BYTES);
    localparam SETB  = $clog2(SETS);
    localparam TAGW  = ADDR_W - LB - SETB;
    localparam LINES = WAYS * SETS;
    localparam WAYB  = (WAYS <= 2) ? 1 : (WAYS <= 4) ? 2 : (WAYS <= 8) ? 3 : 4;

    reg [LINES-1:0] valid;
    reg [TAGW-1:0]  tag [0:LINES-1];
    reg [WAYB-1:0]  rr  [0:SETS-1];

    // ------------------------------------------------------------ lookup
    always @* begin : lookup_blk
        integer li;
        integer line;
        reg [SETB-1:0] s;
        reg [TAGW-1:0] t;
        s = lookup_addr[LB +: SETB];
        t = lookup_addr[LB+SETB +: TAGW];
        lookup_hit = 1'b0;
        for (li = 0; li < WAYS; li = li + 1) begin
            line = s * WAYS + li;
            if (valid[line] && (tag[line] == t))
                lookup_hit = 1'b1;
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

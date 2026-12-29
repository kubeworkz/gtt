// packer.v - clean-room Tensix-style packer (Dst register file -> L1).
//
// Packer p (0..PACKERS-1) owns rows [p*TILE/PACKERS .. (p+1)*TILE/PACKERS-1]
// of the Dst register file (fp32). It converts each element to bf16 (round to
// nearest even), packs two bf16 values per 32-bit L1 word (little-endian:
// low half = even element) and writes the words to L1 starting at base_addr.
// PACKERS must divide TILE and TILE*TILE/PACKERS must be even.
module packer #(
    parameter TILE     = 32,
    parameter PACKERS  = 4,
    parameter L1_AW    = 12,
    parameter DST_AW   = 10
) (
    input  wire                 clk,
    input  wire                 rst,
    input  wire                 start,
    input  wire [L1_AW-1:0]     base_addr,
    input  wire [1:0]           pidx,
    output reg                  busy,
    output reg                  done,
    // Dst read port (combinational)
    output reg  [DST_AW-1:0]    rd_idx,
    input  wire [31:0]          rd_data,
    // L1 write master
    output wire                 l1_req,
    output wire                 l1_we,
    output wire [L1_AW-1:0]     l1_addr,
    output wire [31:0]          l1_wdata,
    input  wire                 l1_gnt
);
`include "include/bf16_fp32.vh"

    localparam ROWS  = TILE / PACKERS;
    localparam ELEMS = ROWS * TILE;
    localparam WORDS = ELEMS / 2;

    localparam S_IDLE = 2'd0;
    localparam S_RD0  = 2'd1;
    localparam S_RD1  = 2'd2;
    localparam S_WR   = 2'd3;

    reg [1:0]  state;
    reg [15:0] base;      // first Dst element index of this packer
    reg [13:0] w;         // output word counter
    reg [31:0] d0, d1;

    assign l1_req   = (state == S_WR);
    assign l1_we    = 1'b1;
    assign l1_addr  = base_addr + w[L1_AW-1:0];
    assign l1_wdata = {fp32_to_bf16(d1), fp32_to_bf16(d0)};

    always @* begin
        rd_idx = {DST_AW{1'b0}};
        if (state == S_RD0)      rd_idx = base + (w * 2);
        else if (state == S_RD1) rd_idx = base + (w * 2) + 1;
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            busy  <= 1'b0;
            done  <= 1'b0;
            base  <= 16'd0;
            w     <= 14'd0;
            d0    <= 32'd0;
            d1    <= 32'd0;
        end else begin
            done <= 1'b0;
            case (state)
            S_IDLE: begin
                if (start) begin
                    busy  <= 1'b1;
                    base  <= pidx * (ROWS * TILE);
                    w     <= 14'd0;
                    state <= S_RD0;
                end
            end
            S_RD0: begin
                d0    <= rd_data;
                state <= S_RD1;
            end
            S_RD1: begin
                d1    <= rd_data;
                state <= S_WR;
            end
            S_WR: begin
                if (l1_gnt) begin
                    if (w == WORDS-1) begin
                        state <= S_IDLE;
                        busy  <= 1'b0;
                        done  <= 1'b1;
                    end else begin
                        w     <= w + 14'd1;
                        state <= S_RD0;
                    end
                end
            end
            default: state <= S_IDLE;
            endcase
        end
    end
endmodule

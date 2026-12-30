// fpu_matmul.v - clean-room Tensix-style matrix engine (FPU).
//
// Computes Dst = SrcA x SrcB for TILE x TILE tiles.
//   fp32_in = 0: SrcA/SrcB elements are bf16 in bits [15:0] of each 32-bit word
//   fp32_in = 1: SrcA/SrcB elements are native fp32 (full 32-bit words)
//   SrcA[i][k] = src_a[i*TILE + k]   (row-major)
//   SrcB[k][j] = src_b[k*TILE + j]   (row-major)
//   Dst[i][j]  = sum_k SrcA[i][k] * SrcB[k][j]   (fp32, row-major)
//
// LANES products are formed per cycle (LANES must divide TILE).
// bf16 x bf16 is exact in fp32; fp32 x fp32 is rounded to nearest even.
// Products are accumulated in fp32 order k = 0,1,2,...  One output element
// is written when its k loop ends.
// Latency: TILE*TILE*(TILE/LANES) cycles.
//
// SrcA/SrcB/Dst read ports are combinational (the tile holds them in flops);
// the Dst write port is one element per cycle.
module fpu_matmul #(
    parameter TILE       = 32,
    parameter LANES      = 4,
    parameter SRC_AW     = 10,      // 2*log2(TILE)
    parameter DST_AW     = 10
) (
    input  wire                     clk,
    input  wire                     rst,
    input  wire                     start,
    input  wire                     fp32_in,
    output reg                      busy,
    output reg                      done,
    // SrcA read ports (32-bit words: fp32 or bf16 in bits [15:0])
    output wire [LANES*SRC_AW-1:0]  sa_idx,
    input  wire [LANES*32-1:0]      sa_rdata,
    // SrcB read ports (32-bit words: fp32 or bf16 in bits [15:0])
    output wire [LANES*SRC_AW-1:0]  sb_idx,
    input  wire [LANES*32-1:0]      sb_rdata,
    // Dst write port
    output reg                      dst_we,
    output reg  [DST_AW-1:0]        dst_widx,
    output reg  [31:0]              dst_wdata
);
`include "include/bf16_fp32.vh"

    localparam S_IDLE = 1'b0;
    localparam S_RUN  = 1'b1;

    reg              state;
    reg  [6:0]       i, j, k;
    reg  [31:0]      acc;

    wire [LANES*32-1:0] prod;
    wire [31:0]         sum_chain [0:LANES];

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl = gl + 1) begin : g_lane
            wire [5:0] kl = k + gl;
            wire       lane_valid = (kl < TILE);
            assign sa_idx[gl*SRC_AW +: SRC_AW] = lane_valid ? (i * TILE + kl) : {SRC_AW{1'b0}};
            assign sb_idx[gl*SRC_AW +: SRC_AW] = lane_valid ? (kl * TILE + j) : {SRC_AW{1'b0}};
            assign prod[gl*32 +: 32] = lane_valid
                ? (fp32_in
                   ? fp32_mul(sa_rdata[gl*32 +: 32], sb_rdata[gl*32 +: 32])
                   : bf16_mul_fp32(sa_rdata[gl*32 +: 16], sb_rdata[gl*32 +: 16]))
                : 32'd0;
        end
        assign sum_chain[0] = acc;
        for (gl = 0; gl < LANES; gl = gl + 1) begin : g_add
            assign sum_chain[gl+1] = fp32_add(sum_chain[gl], prod[gl*32 +: 32]);
        end
    endgenerate

    wire [6:0] k_next   = k + LANES;
    wire       last_k   = (k_next >= TILE);
    wire       last_ij  = (i == TILE-1) && (j == TILE-1);

    always @* begin
        dst_we    = 1'b0;
        dst_widx  = {DST_AW{1'b0}};
        dst_wdata = 32'd0;
        if (state == S_RUN && last_k) begin
            dst_we    = 1'b1;
            dst_widx  = i * TILE + j;
            dst_wdata = sum_chain[LANES];
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            busy  <= 1'b0;
            done  <= 1'b0;
            i <= 7'd0; j <= 7'd0; k <= 7'd0;
            acc <= 32'd0;
        end else begin
            done <= 1'b0;
            case (state)
            S_IDLE: begin
                if (start) begin
                    busy  <= 1'b1;
                    state <= S_RUN;
                    i <= 7'd0; j <= 7'd0; k <= 7'd0;
                    acc <= 32'd0;
                end
            end
            S_RUN: begin
                if (last_k) begin
                    k   <= 7'd0;
                    acc <= 32'd0;
                    if (j == TILE-1) begin
                        j <= 7'd0;
                        if (i == TILE-1) begin
                            state <= S_IDLE;
                            busy  <= 1'b0;
                            done  <= 1'b1;
                        end else begin
                            i <= i + 7'd1;
                        end
                    end else begin
                        j <= j + 7'd1;
                    end
                end else begin
                    k   <= k_next;
                    acc <= sum_chain[LANES];
                end
            end
            endcase
        end
    end
endmodule

// sfpu.v - clean-room Tensix-style vector unit (SFPU).
//
// Applies a unary element-wise op to every element of the Dst register file
// (TILE rows x TILE columns of fp32), in place. Each row is processed in
// TILE/LANES beats of LANES elements (LANES must divide TILE).
// Default LANES = 32: one 32-lane SIMD beat per Dst row.
//
// Opcodes: 0 RELU, 1 EXP, 2 SQRT, 3 SIN, 4 GELU, 5 NEG, 6 ABS
//
// The tile's Dst file is read combinationally: rbase selects the first element
// of the beat, rdata holds LANES consecutive fp32 elements. wdata is written
// back at wbase (== rbase) on the clock edge when we is high.
// Latency: TILE * (TILE/LANES) + 1 cycles.
module sfpu #(
    parameter TILE   = 32,
    parameter LANES  = 32,
    parameter DST_AW = 10
) (
    input  wire                   clk,
    input  wire                   rst,
    input  wire                   start,
    input  wire [2:0]             op,
    output reg                    busy,
    output reg                    done,
    output wire [DST_AW-1:0]      rbase,
    input  wire [LANES*32-1:0]    rdata,
    output wire                   we,
    output wire [DST_AW-1:0]      wbase,
    output wire [LANES*32-1:0]    wdata
);
`include "include/bf16_fp32.vh"

    localparam S_IDLE = 1'b0;
    localparam S_RUN  = 1'b1;
    localparam CHUNKS = TILE / LANES;

    reg              state;
    reg  [2:0]       op_r;
    reg  [6:0]       row;
    reg  [6:0]       chunk;

    wire [11:0] base_c = row * TILE + chunk * LANES;
    assign rbase = base_c[DST_AW-1:0];
    assign wbase = base_c[DST_AW-1:0];
    assign we    = (state == S_RUN);

    genvar gl;
    generate
        for (gl = 0; gl < LANES; gl = gl + 1) begin : g_lane
            assign wdata[gl*32 +: 32] = sfpu_lane(op_r, rdata[gl*32 +: 32]);
        end
    endgenerate

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            busy  <= 1'b0;
            done  <= 1'b0;
            op_r  <= 3'd0;
            row   <= 7'd0;
            chunk <= 7'd0;
        end else begin
            done <= 1'b0;
            case (state)
            S_IDLE: begin
                if (start) begin
                    busy  <= 1'b1;
                    op_r  <= op;
                    row   <= 7'd0;
                    chunk <= 7'd0;
                    state <= S_RUN;
                end
            end
            S_RUN: begin
                if (chunk == CHUNKS-1) begin
                    chunk <= 7'd0;
                    if (row == TILE-1) begin
                        state <= S_IDLE;
                        busy  <= 1'b0;
                        done  <= 1'b1;
                    end else begin
                        row <= row + 7'd1;
                    end
                end else begin
                    chunk <= chunk + 7'd1;
                end
            end
            endcase
        end
    end
endmodule

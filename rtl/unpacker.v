// unpacker.v - clean-room Tensix-style unpacker (L1 -> Src register file).
//
// Reads a TILE x TILE tile from L1 SRAM (word base address = base_addr) and
// writes it element by element into the Src register file as bf16.
// Formats (fmt):
//   0: two bf16 elements per 32-bit L1 word   (payload = {elem1, elem0})
//   1: two fp16 elements per word, converted to bf16 (round to nearest even)
//   2: four signed int8 elements per word, converted to bf16
// Element order is row-major: element k is written to Src index k.
// Latency: (TILE*TILE/ELEMS_PER_WORD) * (2 + ELEMS_PER_WORD) cycles approx.
module unpacker #(
    parameter TILE   = 32,
    parameter L1_AW  = 12,
    parameter SRC_AW = 10
) (
    input  wire                clk,
    input  wire                rst,
    input  wire                start,
    input  wire [L1_AW-1:0]    base_addr,
    input  wire [1:0]          fmt,
    output reg                 busy,
    output reg                 done,
    // L1 read master
    output wire                l1_req,
    output wire [L1_AW-1:0]    l1_addr,
    input  wire                l1_gnt,
    input  wire [31:0]         l1_rdata,
    input  wire                l1_rvalid,
    // Src register file write port
    output reg                 wr_en,
    output reg  [SRC_AW-1:0]   wr_idx,
    output reg  [15:0]         wr_data
);
`include "include/bf16_fp32.vh"

    localparam NELEMS = TILE * TILE;
    localparam S_IDLE = 2'd0;
    localparam S_REQ  = 2'd1;
    localparam S_WAIT = 2'd2;
    localparam S_EMIT = 2'd3;

    reg [1:0]  state;
    reg [1:0]  fmt_r;
    reg [11:0] cnt;         // word counter
    reg [11:0] total_words;
    reg [2:0]  epw;         // elements per word
    reg [1:0]  emit_i;
    reg [31:0] word_r;

    wire [15:0] e16 = (word_r >> (emit_i * 16));
    wire [7:0]  e8  = (word_r >> (emit_i * 8));
    reg  [15:0] conv;

    always @* begin
        case (fmt_r)
        2'd1:    conv = fp16_to_bf16(e16);
        2'd2:    conv = int8_to_bf16(e8);
        default: conv = e16;
        endcase
    end

    assign l1_req  = (state == S_REQ);
    assign l1_addr = base_addr + {{(L1_AW-12){1'b0}}, cnt};

    always @* begin
        wr_en   = (state == S_EMIT);
        wr_idx  = cnt * epw + emit_i;
        wr_data = conv;
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            busy  <= 1'b0;
            done  <= 1'b0;
            fmt_r <= 2'd0;
            cnt   <= 12'd0;
            total_words <= 12'd0;
            epw   <= 3'd2;
            emit_i <= 2'd0;
            word_r <= 32'd0;
        end else begin
            done <= 1'b0;
            case (state)
            S_IDLE: begin
                if (start) begin
                    busy  <= 1'b1;
                    fmt_r <= fmt;
                    cnt   <= 12'd0;
                    epw   <= (fmt == 2'd2) ? 3'd4 : 3'd2;
                    total_words <= (fmt == 2'd2) ? (NELEMS/4) : (NELEMS/2);
                    emit_i <= 2'd0;
                    state <= S_REQ;
                end
            end
            S_REQ: begin
                if (l1_gnt) state <= S_WAIT;
            end
            S_WAIT: begin
                if (l1_rvalid) begin
                    word_r <= l1_rdata;
                    emit_i <= 2'd0;
                    state  <= S_EMIT;
                end
            end
            S_EMIT: begin
                if ({1'b0, emit_i} == epw - 3'd1) begin
                    emit_i <= 2'd0;
                    if (cnt == total_words - 12'd1) begin
                        state <= S_IDLE;
                        busy  <= 1'b0;
                        done  <= 1'b1;
                    end else begin
                        cnt   <= cnt + 12'd1;
                        state <= S_REQ;
                    end
                end else begin
                    emit_i <= emit_i + 2'd1;
                end
            end
            default: state <= S_IDLE;
            endcase
        end
    end
endmodule

// tile_ctrl.v - tile control registers, engine handshakes and NoC0/NoC1 FIFOs.
//
// Memory mapped on byte addresses 0xFF0000xx (word offsets shown):
//   0x00 SCRATCH (rw)           0x70 FPU_CMD  (w: bit0 = start matmul)
//   0x10 U0_SRC (L1 word base)  0x74 FPU_BUSY (r)
//   0x14 U0_CFG (fmt[1:0])      0x78 FPU_DONE (r)
//   0x18 U0_START (w)           0x80 SFPU_OP  (rw, op[2:0])
//   0x1C U0_BUSY  (r)           0x84 SFPU_START (w)
//   (U1 at 0x20..0x2C)          0x88 SFPU_BUSY / 0x8C SFPU_DONE (r)
//   0x7C FPU_CFG (rw: bit0 = 1 for native fp32 SrcA/SrcB, 0 for bf16)
//   0x90..0x9C VEC128_D0..D3 (rw, 128-bit vector register words 0..3)
//   0xA0 VEC128_OP (rw, op[2:0])  0xA4 VEC128_START (w)
//   0xA8 VEC128_BUSY (r)          0xAC VEC128_DONE (r)
//   PK0 at 0x30: +0 DST, +4 CFG, +8 START, +C BUSY
//   PK1 at 0x40, PK2 at 0x50, PK3 at 0x60 (same layout)
//   NoC0 (local port wired to BRISC, core 0):
//   0xB0 NOC0_RX_STATUS (r bit0 = data available)
//   0xB4 NOC0_RX_DATA   (r, pops one flit payload)
//   0xB8 NOC0_TX_STATUS (r bit0 = space available)
//   0xBC NOC0_TX_DST    (w: [XW-1:0] dst_x, [XW+:YW] dst_y; arms head flit)
//   0xC0 NOC0_TX_DATA   (w: pushes payload flit, head=if armed, tail=0)
//   0xC4 NOC0_TX_TAIL   (w: pushes payload flit, tail=1, disarms head)
//   NoC1 (local port wired to NCRISC, core 1):
//   0xE0 NOC1_RX_STATUS (r bit0 = data available)
//   0xE4 NOC1_RX_DATA   (r, pops one flit payload)
//   0xE8 NOC1_TX_STATUS (r bit0 = space available)
//   0xEC NOC1_TX_DST    (w: [XW-1:0] dst_x, [XW+:YW] dst_y; arms head flit)
//   0xF0 NOC1_TX_DATA   (w: pushes payload flit, head=if armed, tail=0)
//   0xF4 NOC1_TX_TAIL   (w: pushes payload flit, tail=1, disarms head)
//   0xD0 GLOBAL_BUSY    (r: {p3,p2,p1,p0,sfpu,fpu,u1,u0})
//   0xD4 GLOBAL_DONE    (r, same bit layout; latched, cleared on engine start)
//   0xD8 STAGE          (rw1s: writing 1s sets stage bits [4:0])
//
// Any of the 5 cores may read any register. Writes are processed in core
// index order (at most one core writes the same register in practice).
module tile_ctrl #(
    parameter L1_AW = 12,
    parameter XW    = 4,
    parameter YW    = 4
) (
    input  wire                 clk,
    input  wire                 rst,
    // 5 core control ports
    input  wire [4:0]           rd_en,
    input  wire [5*8-1:0]       rd_addr,
    output wire [5*32-1:0]      rd_data,
    input  wire [4:0]           wr_en,
    input  wire [5*8-1:0]       wr_addr,
    input  wire [5*32-1:0]      wr_data,
    // engine status
    input  wire [1:0]           u_busy,
    input  wire                 fpu_busy,
    input  wire                 sfpu_busy,
    input  wire [3:0]           p_busy,
    // engine configuration / start
    output wire [2*L1_AW-1:0]   u_base,
    output wire [3:0]           u_cfg,
    output reg  [1:0]           u_start,
    output wire [4*L1_AW-1:0]   p_base,
    output wire [7:0]           p_cfg,
    output reg  [3:0]           p_start,
    output reg                  fpu_start,
    output reg                  sfpu_start,
    output reg  [2:0]           sfpu_op,
    // matrix engine input format: 0 = bf16, 1 = native fp32
    output reg                  fpu_fp32,
    // 128-bit SFPU vector path (4 x fp32 lanes)
    output reg                  v128_start,
    output reg  [2:0]           v128_op,
    output wire [127:0]         v128_in,
    input  wire [127:0]         v128_out,
    input  wire                 v128_busy,
    input  wire                 v128_done,
    // NoC0 (index 0) and NoC1 (index 1) router local ports
    input  wire [1:0]           rx_valid,
    input  wire [2*32-1:0]      rx_data,
    output wire [1:0]           rx_ready,
    output wire [1:0]           tx_valid,
    output wire [2*(34+XW+YW)-1:0] tx_flit,
    input  wire [1:0]           tx_ready
);
    localparam FLIT_W = 34 + XW + YW;
    localparam DST_W  = XW + YW;
    reg [31:0]       scratch;
    reg [4:0]        stage;
    reg [L1_AW-1:0]  u_base_r [0:1];
    reg [1:0]        u_cfg_r  [0:1];
    reg [L1_AW-1:0]  p_base_r [0:3];
    reg [1:0]        p_cfg_r  [0:3];
    reg [7:0]        done;
    reg [7:0]        prev_busy;
    reg [127:0]      v128_data;
    reg              v128_done_r;

    // Per-router TX state and FIFOs (port 0 = NoC0, port 1 = NoC1).
    reg [DST_W-1:0]  tx_dst  [0:1];
    reg              tx_head [0:1];
    reg [31:0]       rxf  [0:7];
    reg [1:0]        rx_rp [0:1], rx_wp [0:1];
    reg [2:0]        rx_cnt [0:1];
    reg [FLIT_W-1:0] txf  [0:7];
    reg [1:0]        tx_rp [0:1], tx_wp [0:1];
    reg [2:0]        tx_cnt [0:1];

    wire [7:0] eng_busy = {p_busy[3], p_busy[2], p_busy[1], p_busy[0],
                           sfpu_busy, fpu_busy, u_busy[1], u_busy[0]};

    assign u_base = {u_base_r[1], u_base_r[0]};
    assign u_cfg  = {u_cfg_r[1], u_cfg_r[0]};
    assign p_base = {p_base_r[3], p_base_r[2], p_base_r[1], p_base_r[0]};
    assign p_cfg  = {p_cfg_r[3], p_cfg_r[2], p_cfg_r[1], p_cfg_r[0]};
    assign v128_in = v128_data;

    wire [1:0] rx_push = rx_valid & rx_ready;
    wire [1:0] tx_pop  = tx_valid & tx_ready;

    genvar gn;
    generate
        for (gn = 0; gn < 2; gn = gn + 1) begin : g_fifo
            assign rx_ready[gn] = (rx_cnt[gn] < 3'd4);
            assign tx_valid[gn] = (tx_cnt[gn] != 3'd0);
            assign tx_flit[gn*FLIT_W +: FLIT_W] = txf[gn*4 + tx_rp[gn]];
        end
    endgenerate

    // ---------------------------------------------------------------- reads
    function [31:0] rd_mux;
        input [7:0] a;
        begin
            rd_mux = 32'd0;
            case (a)
            8'h00: rd_mux = scratch;
            8'h10: rd_mux = u_base_r[0];
            8'h14: rd_mux = {30'd0, u_cfg_r[0]};
            8'h1C: rd_mux = {31'd0, u_busy[0]};
            8'h20: rd_mux = u_base_r[1];
            8'h24: rd_mux = {30'd0, u_cfg_r[1]};
            8'h2C: rd_mux = {31'd0, u_busy[1]};
            8'h30: rd_mux = p_base_r[0];
            8'h34: rd_mux = {30'd0, p_cfg_r[0]};
            8'h3C: rd_mux = {31'd0, p_busy[0]};
            8'h40: rd_mux = p_base_r[1];
            8'h44: rd_mux = {30'd0, p_cfg_r[1]};
            8'h4C: rd_mux = {31'd0, p_busy[1]};
            8'h50: rd_mux = p_base_r[2];
            8'h54: rd_mux = {30'd0, p_cfg_r[2]};
            8'h5C: rd_mux = {31'd0, p_busy[2]};
            8'h60: rd_mux = p_base_r[3];
            8'h64: rd_mux = {30'd0, p_cfg_r[3]};
            8'h6C: rd_mux = {31'd0, p_busy[3]};
            8'h74: rd_mux = {31'd0, fpu_busy};
            8'h78: rd_mux = {31'd0, done[2]};
            8'h7C: rd_mux = {31'd0, fpu_fp32};
            8'h80: rd_mux = {29'd0, sfpu_op};
            8'h88: rd_mux = {31'd0, sfpu_busy};
            8'h8C: rd_mux = {31'd0, done[3]};
            8'h90: rd_mux = v128_data[31:0];
            8'h94: rd_mux = v128_data[63:32];
            8'h98: rd_mux = v128_data[95:64];
            8'h9C: rd_mux = v128_data[127:96];
            8'hA0: rd_mux = {29'd0, v128_op};
            8'hA8: rd_mux = {31'd0, v128_busy};
            8'hAC: rd_mux = {31'd0, v128_done_r};
            8'hD0: rd_mux = {24'd0, eng_busy};
            8'hD4: rd_mux = {24'd0, done};
            8'hD8: rd_mux = {27'd0, stage};
            default: rd_mux = 32'd0;
            endcase
        end
    endfunction

    genvar gk;
    generate
        for (gk = 0; gk < 5; gk = gk + 1) begin : g_rd
            wire [7:0] a;
            reg [31:0] v;
            assign a = rd_addr[gk*8 +: 8];
            always @* begin
                v = rd_mux(a);
                case (a)
                8'hB0: v = {31'd0, (rx_cnt[0] != 3'd0)};
                8'hB4: v = (rx_cnt[0] != 3'd0) ? rxf[rx_rp[0]] : 32'd0;
                8'hB8: v = {31'd0, (tx_cnt[0] < 3'd4)};
                8'hBC: v = {{(32-DST_W){1'b0}}, tx_dst[0]};
                8'hE0: v = {31'd0, (rx_cnt[1] != 3'd0)};
                8'hE4: v = (rx_cnt[1] != 3'd0) ? rxf[4 + rx_rp[1]] : 32'd0;
                8'hE8: v = {31'd0, (tx_cnt[1] < 3'd4)};
                8'hEC: v = {{(32-DST_W){1'b0}}, tx_dst[1]};
                default: ;
                endcase
            end
            assign rd_data[gk*32 +: 32] = rd_en[gk] ? v : 32'd0;
        end
    endgenerate

    // --------------------------------------------- combinational FIFO events
    reg [1:0]      rx_pop;
    reg [1:0]      tx_push;
    reg [1:0]      tx_push_tail;
    reg [2*FLIT_W-1:0] tx_push_flit;
    integer    k;

    always @* begin
        rx_pop = 2'b00;
        for (k = 0; k < 5; k = k + 1) begin
            if (rd_en[k] && (rd_addr[k*8 +: 8] == 8'hB4) && (rx_cnt[0] != 3'd0))
                rx_pop[0] = 1'b1;
            if (rd_en[k] && (rd_addr[k*8 +: 8] == 8'hE4) && (rx_cnt[1] != 3'd0))
                rx_pop[1] = 1'b1;
        end

        tx_push      = 2'b00;
        tx_push_tail = 2'b00;
        tx_push_flit = {2*FLIT_W{1'b0}};
        for (k = 0; k < 5; k = k + 1) begin
            if (wr_en[k]) begin
                if ((wr_addr[k*8 +: 8] == 8'hC0) && (tx_cnt[0] < 3'd4)) begin
                    tx_push[0] = 1'b1;
                    tx_push_tail[0] = 1'b0;
                    tx_push_flit[0 +: FLIT_W] = {tx_head[0], 1'b0,
                        tx_dst[0][XW-1:0], tx_dst[0][XW +: YW], wr_data[k*32 +: 32]};
                end else if ((wr_addr[k*8 +: 8] == 8'hC4) && (tx_cnt[0] < 3'd4)) begin
                    tx_push[0] = 1'b1;
                    tx_push_tail[0] = 1'b1;
                    tx_push_flit[0 +: FLIT_W] = {tx_head[0], 1'b1,
                        tx_dst[0][XW-1:0], tx_dst[0][XW +: YW], wr_data[k*32 +: 32]};
                end else if ((wr_addr[k*8 +: 8] == 8'hF0) && (tx_cnt[1] < 3'd4)) begin
                    tx_push[1] = 1'b1;
                    tx_push_tail[1] = 1'b0;
                    tx_push_flit[FLIT_W +: FLIT_W] = {tx_head[1], 1'b0,
                        tx_dst[1][XW-1:0], tx_dst[1][XW +: YW], wr_data[k*32 +: 32]};
                end else if ((wr_addr[k*8 +: 8] == 8'hF4) && (tx_cnt[1] < 3'd4)) begin
                    tx_push[1] = 1'b1;
                    tx_push_tail[1] = 1'b1;
                    tx_push_flit[FLIT_W +: FLIT_W] = {tx_head[1], 1'b1,
                        tx_dst[1][XW-1:0], tx_dst[1][XW +: YW], wr_data[k*32 +: 32]};
                end
            end
        end
    end

    // ------------------------------------------------ per-router FIFO state
    generate
        for (gn = 0; gn < 2; gn = gn + 1) begin : g_noc_state
            integer kk;
            always @(posedge clk) begin
                if (rst) begin
                    tx_dst[gn]  <= {DST_W{1'b0}};
                    tx_head[gn] <= 1'b0;
                    rx_rp[gn]   <= 2'd0;
                    rx_wp[gn]   <= 2'd0;
                    rx_cnt[gn]  <= 3'd0;
                    tx_rp[gn]   <= 2'd0;
                    tx_wp[gn]   <= 2'd0;
                    tx_cnt[gn]  <= 3'd0;
                end else begin
                    // RX FIFO
                    if (rx_push[gn]) begin
                        rxf[gn*4 + rx_wp[gn]] <= rx_data[gn*32 +: 32];
                        rx_wp[gn] <= rx_wp[gn] + 2'd1;
                    end
                    if (rx_pop[gn]) rx_rp[gn] <= rx_rp[gn] + 2'd1;
                    case ({rx_push[gn], rx_pop[gn]})
                    2'b10: rx_cnt[gn] <= rx_cnt[gn] + 3'd1;
                    2'b01: rx_cnt[gn] <= rx_cnt[gn] - 3'd1;
                    default: ;
                    endcase

                    // TX FIFO
                    if (tx_push[gn]) begin
                        txf[gn*4 + tx_wp[gn]] <= tx_push_flit[gn*FLIT_W +: FLIT_W];
                        tx_wp[gn] <= tx_wp[gn] + 2'd1;
                    end
                    if (tx_pop[gn]) tx_rp[gn] <= tx_rp[gn] + 2'd1;
                    case ({tx_push[gn], tx_pop[gn]})
                    2'b10: tx_cnt[gn] <= tx_cnt[gn] + 3'd1;
                    2'b01: tx_cnt[gn] <= tx_cnt[gn] - 3'd1;
                    default: ;
                    endcase
                    if (tx_push[gn] && tx_push_tail[gn]) tx_head[gn] <= 1'b0;

                    // TX destination register write (arms the head flit)
                    for (kk = 0; kk < 5; kk = kk + 1) begin
                        if (wr_en[kk]) begin
                            if ((gn == 0) && (wr_addr[kk*8 +: 8] == 8'hBC)) begin
                                tx_dst[gn]  <= wr_data[kk*32 +: DST_W];
                                tx_head[gn] <= 1'b1;
                            end
                            if ((gn == 1) && (wr_addr[kk*8 +: 8] == 8'hEC)) begin
                                tx_dst[gn]  <= wr_data[kk*32 +: DST_W];
                                tx_head[gn] <= 1'b1;
                            end
                        end
                    end
                end
            end
        end
    endgenerate

    integer b;
    always @(posedge clk) begin
        if (rst) begin
            scratch   <= 32'd0;
            stage     <= 5'd0;
            done      <= 8'd0;
            prev_busy <= 8'd0;
            u_base_r[0] <= {L1_AW{1'b0}}; u_cfg_r[0] <= 2'd0;
            u_base_r[1] <= {L1_AW{1'b0}}; u_cfg_r[1] <= 2'd0;
            p_base_r[0] <= {L1_AW{1'b0}}; p_cfg_r[0] <= 2'd0;
            p_base_r[1] <= {L1_AW{1'b0}}; p_cfg_r[1] <= 2'd0;
            p_base_r[2] <= {L1_AW{1'b0}}; p_cfg_r[2] <= 2'd0;
            p_base_r[3] <= {L1_AW{1'b0}}; p_cfg_r[3] <= 2'd0;
            u_start   <= 2'd0;
            p_start   <= 4'd0;
            fpu_start <= 1'b0;
            sfpu_start <= 1'b0;
            sfpu_op   <= 3'd0;
            fpu_fp32  <= 1'b0;
            v128_start <= 1'b0;
            v128_op    <= 3'd0;
            v128_data  <= 128'd0;
            v128_done_r <= 1'b0;
        end else begin
            // default one-cycle start pulses
            u_start    <= 2'd0;
            p_start    <= 4'd0;
            fpu_start  <= 1'b0;
            sfpu_start <= 1'b0;
            v128_start <= 1'b0;

            // 128-bit SFPU vector path writeback
            if (v128_done) begin
                v128_data   <= v128_out;
                v128_done_r <= 1'b1;
            end

            // completion flags: set when an engine's busy bit falls
            for (b = 0; b < 8; b = b + 1) begin
                if (prev_busy[b] && !eng_busy[b]) done[b] <= 1'b1;
                prev_busy[b] <= eng_busy[b];
            end

            // register writes
            for (k = 0; k < 5; k = k + 1) begin
                if (wr_en[k]) begin
                    case (wr_addr[k*8 +: 8])
                    8'h00: scratch <= wr_data[k*32 +: 32];
                    8'h10: u_base_r[0] <= wr_data[k*32 +: L1_AW];
                    8'h14: u_cfg_r[0]  <= wr_data[k*32 +: 2];
                    8'h18: begin
                        if (wr_data[k*32]) begin
                            u_start[0] <= 1'b1;
                            done[0]    <= 1'b0;
                        end
                    end
                    8'h20: u_base_r[1] <= wr_data[k*32 +: L1_AW];
                    8'h24: u_cfg_r[1]  <= wr_data[k*32 +: 2];
                    8'h28: begin
                        if (wr_data[k*32]) begin
                            u_start[1] <= 1'b1;
                            done[1]    <= 1'b0;
                        end
                    end
                    8'h30: p_base_r[0] <= wr_data[k*32 +: L1_AW];
                    8'h34: p_cfg_r[0]  <= wr_data[k*32 +: 2];
                    8'h38: begin
                        if (wr_data[k*32]) begin
                            p_start[0] <= 1'b1;
                            done[4]    <= 1'b0;
                        end
                    end
                    8'h40: p_base_r[1] <= wr_data[k*32 +: L1_AW];
                    8'h44: p_cfg_r[1]  <= wr_data[k*32 +: 2];
                    8'h48: begin
                        if (wr_data[k*32]) begin
                            p_start[1] <= 1'b1;
                            done[5]    <= 1'b0;
                        end
                    end
                    8'h50: p_base_r[2] <= wr_data[k*32 +: L1_AW];
                    8'h54: p_cfg_r[2]  <= wr_data[k*32 +: 2];
                    8'h58: begin
                        if (wr_data[k*32]) begin
                            p_start[2] <= 1'b1;
                            done[6]    <= 1'b0;
                        end
                    end
                    8'h60: p_base_r[3] <= wr_data[k*32 +: L1_AW];
                    8'h64: p_cfg_r[3]  <= wr_data[k*32 +: 2];
                    8'h68: begin
                        if (wr_data[k*32]) begin
                            p_start[3] <= 1'b1;
                            done[7]    <= 1'b0;
                        end
                    end
                    8'h70: begin
                        if (wr_data[k*32]) begin
                            fpu_start <= 1'b1;
                            done[2]   <= 1'b0;
                        end
                    end
                    8'h7C: fpu_fp32 <= wr_data[k*32];
                    8'h80: sfpu_op <= wr_data[k*32 +: 3];
                    8'h84: begin
                        if (wr_data[k*32]) begin
                            sfpu_start <= 1'b1;
                            done[3]    <= 1'b0;
                        end
                    end
                    8'h90: v128_data[31:0]   <= wr_data[k*32 +: 32];
                    8'h94: v128_data[63:32]  <= wr_data[k*32 +: 32];
                    8'h98: v128_data[95:64]  <= wr_data[k*32 +: 32];
                    8'h9C: v128_data[127:96] <= wr_data[k*32 +: 32];
                    8'hA0: v128_op <= wr_data[k*32 +: 3];
                    8'hA4: begin
                        if (wr_data[k*32]) begin
                            v128_start  <= 1'b1;
                            v128_done_r <= 1'b0;
                        end
                    end
                    8'hD8: stage <= stage | wr_data[k*32 +: 5];
                    default: ;
                    endcase
                end
            end
        end
    end
endmodule

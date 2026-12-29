// tile_ctrl.v - tile control registers, engine handshakes and NoC0 FIFOs.
//
// Memory mapped on byte addresses 0xFF0000xx (word offsets shown):
//   0x00 SCRATCH (rw)           0x70 FPU_CMD  (w: bit0 = start matmul)
//   0x10 U0_SRC (L1 word base)  0x74 FPU_BUSY (r)
//   0x14 U0_CFG (fmt[1:0])      0x78 FPU_DONE (r)
//   0x18 U0_START (w)           0x80 SFPU_OP  (rw, op[2:0])
//   0x1C U0_BUSY  (r)           0x84 SFPU_START (w)
//   (U1 at 0x20..0x2C)          0x88 SFPU_BUSY / 0x8C SFPU_DONE (r)
//   PK0 at 0x30: +0 DST, +4 CFG, +8 START, +C BUSY
//   PK1 at 0x40, PK2 at 0x50, PK3 at 0x60 (same layout)
//   0xB0 NOC0_RX_STATUS (r bit0 = data available)
//   0xB4 NOC0_RX_DATA   (r, pops one flit payload)
//   0xB8 NOC0_TX_STATUS (r bit0 = space available)
//   0xBC NOC0_TX_DST    (w: [1:0] dst_x, [3:2] dst_y; arms head flit)
//   0xC0 NOC0_TX_DATA   (w: pushes payload flit, head=if armed, tail=0)
//   0xC4 NOC0_TX_TAIL   (w: pushes payload flit, tail=1, disarms head)
//   0xD0 GLOBAL_BUSY    (r: {p3,p2,p1,p0,sfpu,fpu,u1,u0})
//   0xD4 GLOBAL_DONE    (r, same bit layout; latched, cleared on engine start)
//   0xD8 STAGE          (rw1s: writing 1s sets stage bits [4:0])
//
// Any of the 5 cores may read any register. Writes are processed in core
// index order (at most one core writes the same register in practice).
module tile_ctrl #(
    parameter L1_AW = 12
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
    // NoC0 router local port
    input  wire                 rx_valid,
    input  wire [31:0]          rx_data,
    output wire                 rx_ready,
    output wire                 tx_valid,
    output wire [37:0]          tx_flit,
    input  wire                 tx_ready
);
    reg [31:0]       scratch;
    reg [4:0]        stage;
    reg [L1_AW-1:0]  u_base_r [0:1];
    reg [1:0]        u_cfg_r  [0:1];
    reg [L1_AW-1:0]  p_base_r [0:3];
    reg [1:0]        p_cfg_r  [0:3];
    reg [7:0]        done;
    reg [7:0]        prev_busy;
    reg [3:0]        tx_dst;
    reg              tx_head;

    // FIFOs
    reg [31:0] rxf [0:3];
    reg [1:0]  rx_rp, rx_wp;
    reg [2:0]  rx_cnt;
    reg [37:0] txf [0:3];
    reg [1:0]  tx_rp, tx_wp;
    reg [2:0]  tx_cnt;

    wire [7:0] eng_busy = {p_busy[3], p_busy[2], p_busy[1], p_busy[0],
                           sfpu_busy, fpu_busy, u_busy[1], u_busy[0]};

    assign u_base = {u_base_r[1], u_base_r[0]};
    assign u_cfg  = {u_cfg_r[1], u_cfg_r[0]};
    assign p_base = {p_base_r[3], p_base_r[2], p_base_r[1], p_base_r[0]};
    assign p_cfg  = {p_cfg_r[3], p_cfg_r[2], p_cfg_r[1], p_cfg_r[0]};

    assign rx_ready = (rx_cnt < 3'd4);
    wire   rx_push  = rx_valid && rx_ready;
    assign tx_valid = (tx_cnt != 3'd0);
    assign tx_flit  = txf[tx_rp];

    wire [3:0] rx_dst = tx_dst;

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
            8'h80: rd_mux = {29'd0, sfpu_op};
            8'h88: rd_mux = {31'd0, sfpu_busy};
            8'h8C: rd_mux = {31'd0, done[3]};
            8'hB0: rd_mux = {31'd0, (rx_cnt != 3'd0)};
            8'hB4: rd_mux = (rx_cnt != 3'd0) ? rxf[rx_rp] : 32'd0;
            8'hB8: rd_mux = {31'd0, (tx_cnt < 3'd4)};
            8'hBC: rd_mux = {28'd0, tx_dst};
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
            assign rd_data[gk*32 +: 32] = rd_en[gk] ? rd_mux(rd_addr[gk*8 +: 8]) : 32'd0;
        end
    endgenerate

    // --------------------------------------------- combinational FIFO events
    reg        rx_pop;
    reg        tx_push;
    reg [37:0] tx_push_flit;
    reg        tx_push_tail;
    integer    k;

    always @* begin
        rx_pop = 1'b0;
        for (k = 0; k < 5; k = k + 1)
            if (rd_en[k] && (rd_addr[k*8 +: 8] == 8'hB4) && (rx_cnt != 3'd0))
                rx_pop = 1'b1;

        tx_push      = 1'b0;
        tx_push_flit = 38'd0;
        tx_push_tail = 1'b0;
        for (k = 0; k < 5; k = k + 1) begin
            if (wr_en[k] && (tx_cnt < 3'd4)) begin
                if (wr_addr[k*8 +: 8] == 8'hC0) begin
                    tx_push      = 1'b1;
                    tx_push_tail = 1'b0;
                    tx_push_flit = {tx_head, 1'b0, tx_dst[1:0], tx_dst[3:2], wr_data[k*32 +: 32]};
                end else if (wr_addr[k*8 +: 8] == 8'hC4) begin
                    tx_push      = 1'b1;
                    tx_push_tail = 1'b1;
                    tx_push_flit = {tx_head, 1'b1, tx_dst[1:0], tx_dst[3:2], wr_data[k*32 +: 32]};
                end
            end
        end
    end

    wire tx_pop = tx_valid && tx_ready;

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
            tx_dst    <= 4'd0;
            tx_head   <= 1'b0;
            rx_rp <= 2'd0; rx_wp <= 2'd0; rx_cnt <= 3'd0;
            tx_rp <= 2'd0; tx_wp <= 2'd0; tx_cnt <= 3'd0;
        end else begin
            // default one-cycle start pulses
            u_start    <= 2'd0;
            p_start    <= 4'd0;
            fpu_start  <= 1'b0;
            sfpu_start <= 1'b0;

            // completion flags: set when an engine's busy bit falls
            for (b = 0; b < 8; b = b + 1) begin
                if (prev_busy[b] && !eng_busy[b]) done[b] <= 1'b1;
                prev_busy[b] <= eng_busy[b];
            end

            // RX FIFO
            if (rx_push) begin
                rxf[rx_wp] <= rx_data;
                rx_wp      <= rx_wp + 2'd1;
            end
            if (rx_pop) rx_rp <= rx_rp + 2'd1;
            case ({rx_push, rx_pop})
            2'b10: rx_cnt <= rx_cnt + 3'd1;
            2'b01: rx_cnt <= rx_cnt - 3'd1;
            default: ;
            endcase

            // TX FIFO
            if (tx_push) begin
                txf[tx_wp] <= tx_push_flit;
                tx_wp      <= tx_wp + 2'd1;
            end
            if (tx_pop) tx_rp <= tx_rp + 2'd1;
            case ({tx_push, tx_pop})
            2'b10: tx_cnt <= tx_cnt + 3'd1;
            2'b01: tx_cnt <= tx_cnt - 3'd1;
            default: ;
            endcase
            if (tx_push && tx_push_tail) tx_head <= 1'b0;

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
                    8'h80: sfpu_op <= wr_data[k*32 +: 3];
                    8'h84: begin
                        if (wr_data[k*32]) begin
                            sfpu_start <= 1'b1;
                            done[3]    <= 1'b0;
                        end
                    end
                    8'hBC: begin
                        tx_dst  <= wr_data[k*32 +: 4];
                        tx_head <= 1'b1;
                    end
                    8'hD8: stage <= stage | wr_data[k*32 +: 5];
                    default: ;
                    endcase
                end
            end
        end
    end

    // rx_dst is kept only to document the TX_DST field layout
    wire _unused_ok = &{1'b0, rx_dst, 1'b0};
endmodule

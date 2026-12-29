// gt2n_tile_large.v - separate 12-macro GT2N experiment block.
//
// 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT foundry data and NOT
// valid for sign-off, tape-out, or fabrication. This is NOT the full
// tensix_tile netlist and NOT the larger GT2N tile target. It is a separate
// experiment that uses the full tile macro mix (4 x L1, 5 x IMEM, 2 x Src,
// 1 x Dst = 12 SRAM macros) around a small FSM and accumulator to exercise a
// 12-macro floorplan, routing, and BPR grid.
module gt2n_tile_large (
    input         clk,
    input         rst_n,
    input         en,
    input         we,
    input  [9:0]  addr,
    input  [31:0] wdata,
    output [31:0] rdata
);
    localparam [1:0] ST_IDLE  = 2'd0;
    localparam [1:0] ST_WRITE = 2'd1;
    localparam [1:0] ST_READ  = 2'd2;

    reg [1:0]  state;
    reg [9:0]  addr_q;
    reg [31:0] wdata_q;
    reg [5:0]  raddr;
    reg [15:0] lfsr;
    reg [31:0] acc;

    wire wr_en = (state == ST_WRITE);
    wire rd_en = (state == ST_READ);
    wire macro_en = wr_en | rd_en;

    wire [31:0] w32 = wdata_q ^ {22'd0, addr_q};
    wire [15:0] w16 = wdata_q[15:0] ^ {10'd0, addr_q[5:0]};

    wire [31:0] l1_q0, l1_q1, l1_q2, l1_q3;
    wire [31:0] im_q0, im_q1, im_q2, im_q3, im_q4;
    wire [15:0] sa_q, sb_q;
    wire [31:0] d0, d1, d2, d3, d4;

    wire [5:0] src_addr = raddr;
    wire [5:0] dst_addr = raddr ^ addr_q[5:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= ST_IDLE;
            addr_q  <= 10'd0;
            wdata_q <= 32'd0;
            raddr   <= 6'd0;
            lfsr    <= 16'hACE1;
            acc     <= 32'd0;
        end else begin
            case (state)
                ST_IDLE: begin
                    if (en) begin
                        addr_q  <= addr;
                        wdata_q <= wdata;
                        state   <= we ? ST_WRITE : ST_READ;
                    end
                end
                ST_WRITE: begin
                    raddr <= raddr + 6'd1;
                    state <= ST_READ;
                end
                ST_READ: begin
                    acc   <= acc
                             ^ l1_q0 ^ l1_q1 ^ l1_q2 ^ l1_q3
                             ^ im_q0 ^ im_q1 ^ im_q2 ^ im_q3 ^ im_q4
                             ^ {16'd0, sa_q} ^ {16'd0, sb_q}
                             ^ d0 ^ d1 ^ d2 ^ d3 ^ d4
                             ^ {16'd0, lfsr};
                    lfsr  <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};
                    raddr <= raddr + 6'd1;
                    state <= ST_IDLE;
                end
                default: state <= ST_IDLE;
            endcase
        end
    end

    assign rdata = acc;

    // 4 x L1 banks (1024 x 32)
    sram_1024x32 a_l1_0 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q), .wdata(w32), .rdata(l1_q0)
    );
    sram_1024x32 a_l1_1 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q ^ 10'h155), .wdata(w32 ^ 32'h1111_1111), .rdata(l1_q1)
    );
    sram_1024x32 a_l1_2 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q ^ 10'h2AA), .wdata(w32 ^ 32'h2222_2222), .rdata(l1_q2)
    );
    sram_1024x32 a_l1_3 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q ^ 10'h3FF), .wdata(w32 ^ 32'h3333_3333), .rdata(l1_q3)
    );

    // 5 x IMEM (512 x 32)
    sram_512x32 b_im_0 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q[8:0]), .wdata(w32), .rdata(im_q0)
    );
    sram_512x32 b_im_1 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q[8:0] ^ 9'h055), .wdata(w32 ^ 32'h4444_4444), .rdata(im_q1)
    );
    sram_512x32 b_im_2 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q[8:0] ^ 9'h0AA), .wdata(w32 ^ 32'h5555_5555), .rdata(im_q2)
    );
    sram_512x32 b_im_3 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q[8:0] ^ 9'h0F0), .wdata(w32 ^ 32'h6666_6666), .rdata(im_q3)
    );
    sram_512x32 b_im_4 (
        .clk(clk), .en(macro_en), .we(wr_en),
        .addr(addr_q[8:0] ^ 9'h1FF), .wdata(w32 ^ 32'h7777_7777), .rdata(im_q4)
    );

    // 2 x Src operands (64 x 16)
    sram_64x16_1w1r c_src_a (
        .clk(clk), .wen(wr_en), .waddr(addr_q[5:0]), .wdata(w16),
        .raddr(src_addr), .rdata(sa_q)
    );
    sram_64x16_1w1r c_src_b (
        .clk(clk), .wen(wr_en), .waddr(addr_q[5:0] ^ 6'h15), .wdata(w16 ^ 16'hA5A5),
        .raddr(src_addr ^ 6'h2A), .rdata(sb_q)
    );

    // 1 x Dst (64 x 32, 5 read ports)
    sram_64x32_1w5r d_dst (
        .clk(clk), .wen(wr_en), .waddr(addr_q[5:0]), .wdata(w32),
        .raddr0(dst_addr),      .rdata0(d0),
        .raddr1(dst_addr ^ 6'h05), .rdata1(d1),
        .raddr2(dst_addr ^ 6'h0A), .rdata2(d2),
        .raddr3(dst_addr ^ 6'h1F), .rdata3(d3),
        .raddr4(dst_addr ^ 0),   .rdata4(d4)
    );
endmodule

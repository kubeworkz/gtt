// gt2n_tile_smoke.v - small GT2N reduced-tile block with registers and real
// read/write control around the placeholder SRAM macros.
//
// 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT foundry data and NOT
// valid for sign-off, tape-out, or fabrication. This is NOT the full
// tensix_tile. It is a small reduced-tile block used to test sequential logic,
// clock tree synthesis, macro control pins, and backside power connectivity.
module gt2n_tile_smoke (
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
    reg [31:0] acc;

    wire [31:0] l1_q;
    wire [31:0] im_q;
    wire [15:0] sa_q;
    wire [15:0] sb_q;
    wire [31:0] d0, d1, d2, d3, d4;

    wire wr_en = (state == ST_WRITE);
    wire rd_en = (state == ST_READ);
    wire macro_en = wr_en | rd_en;

    wire [15:0] w16 = wdata_q[15:0] ^ {10'd0, addr_q[5:0]};
    wire [31:0] w32 = wdata_q ^ {26'd0, addr_q[5:0]};

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= ST_IDLE;
            addr_q  <= 10'd0;
            wdata_q <= 32'd0;
            raddr   <= 6'd0;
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
                    acc   <= acc ^ l1_q ^ im_q
                             ^ d0 ^ d1 ^ d2 ^ d3 ^ d4
                             ^ {16'd0, sa_q} ^ {16'd0, sb_q};
                    raddr <= raddr + 6'd1;
                    state <= ST_IDLE;
                end
                default: state <= ST_IDLE;
            endcase
        end
    end

    assign rdata = acc;

    sram_1024x32 u_l1 (
        .clk   (clk),
        .en    (macro_en),
        .we    (wr_en),
        .addr  (addr_q),
        .wdata (wdata_q),
        .rdata (l1_q)
    );

    sram_512x32 u_im (
        .clk   (clk),
        .en    (macro_en),
        .we    (wr_en),
        .addr  (addr_q[8:0]),
        .wdata (wdata_q),
        .rdata (im_q)
    );

    sram_64x16_1w1r u_src_a (
        .clk   (clk),
        .wen   (wr_en),
        .waddr (addr_q[5:0]),
        .wdata (w16),
        .raddr (raddr),
        .rdata (sa_q)
    );

    sram_64x16_1w1r u_src_b (
        .clk   (clk),
        .wen   (wr_en),
        .waddr (addr_q[5:0]),
        .wdata (w16),
        .raddr (raddr ^ 6'h15),
        .rdata (sb_q)
    );

    sram_64x32_1w5r u_dst (
        .clk    (clk),
        .wen    (wr_en),
        .waddr  (addr_q[5:0]),
        .wdata  (w32),
        .raddr0 (raddr),
        .raddr1 (raddr ^ 6'h05),
        .raddr2 (raddr ^ 6'h0A),
        .raddr3 (raddr ^ 6'h1F),
        .raddr4 (raddr ^ 6'h2A),
        .rdata0 (d0),
        .rdata1 (d1),
        .rdata2 (d2),
        .rdata3 (d3),
        .rdata4 (d4)
    );
endmodule

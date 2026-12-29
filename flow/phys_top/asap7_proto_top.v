// asap7_proto_top.v - small prototype top for the 7 nm ASAP7 placeholder flow.
//
// 7 nm PLACEHOLDER DATA -- ASAP7-derived prototype; NOT valid for ASAP5
// sign-off. This is NOT the full tensix_tile and NOT an ASAP5 design.
// It instantiates the four tile SRAM macros with placeholder views in
// pdk/asap7_platform/macros and a small amount of standard-cell logic. It is
// used to test the tile macro LEF/Liberty/GDS views in the prototype flow.
module asap7_proto_top (
    input         clk,
    input         rst,
    input         en,
    input         we,
    input  [9:0]  addr,
    input  [31:0] wdata,
    output [31:0] y
);
    wire [31:0] l1_q;
    wire [31:0] im_q;
    wire [15:0] sa_q;
    wire [15:0] sb_q;
    wire [31:0] d0, d1, d2, d3, d4;
    reg  [31:0] acc;
    reg  [15:0] mix;

    always @(posedge clk) begin
        if (rst) begin
            acc <= 32'd0;
            mix <= 16'd0;
        end else begin
            acc <= acc ^ l1_q ^ im_q ^ {16'd0, sa_q ^ sb_q}
                   ^ d0 ^ d1 ^ d2 ^ d3 ^ d4 ^ wdata;
            mix <= mix + {sa_q[14:0], sb_q[0]} ^ wdata[15:0];
        end
    end

    assign y = acc ^ {16'd0, mix};

    sram_1024x32 u_l1 (
        .clk   (clk),
        .en    (en),
        .we    (we),
        .addr  (addr),
        .wdata (wdata),
        .rdata (l1_q)
    );

    sram_512x32 u_im (
        .clk   (clk),
        .en    (en),
        .we    (we),
        .addr  (addr[8:0]),
        .wdata (wdata),
        .rdata (im_q)
    );

    sram_64x16_1w1r u_src_a (
        .clk   (clk),
        .wen   (we),
        .waddr (addr[5:0]),
        .wdata (wdata[15:0]),
        .raddr (addr[5:0]),
        .rdata (sa_q)
    );

    sram_64x16_1w1r u_src_b (
        .clk   (clk),
        .wen   (we),
        .waddr (addr[5:0]),
        .wdata (wdata[15:0]),
        .raddr (addr[5:0] ^ 6'h15),
        .rdata (sb_q)
    );

    sram_64x32_1w5r u_dst (
        .clk    (clk),
        .wen    (we),
        .waddr  (addr[5:0]),
        .wdata  (wdata),
        .raddr0 (addr[5:0] ^ 6'h00),
        .raddr1 (addr[5:0] ^ 6'h05),
        .raddr2 (addr[5:0] ^ 6'h0A),
        .raddr3 (addr[5:0] ^ 6'h1F),
        .raddr4 (addr[5:0] ^ 6'h2A),
        .rdata0 (d0),
        .rdata1 (d1),
        .rdata2 (d2),
        .rdata3 (d3),
        .rdata4 (d4)
    );
endmodule

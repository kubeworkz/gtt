// tile_phys_smoke.v - small physical-topology smoke top for the ASAP5 flow.
//
// This is NOT the full tensix_tile netlist. It has only the three reduced-tile
// SRAM macros (SrcA, SrcB, Dst) and a small amount of read/write logic. It is
// used to verify macro placement, placeholder pin/via geometry, detailed
// routing and GDS generation without the full tile logic.
module tile_phys_smoke (
    input         clk,
    input         rst,
    input         we,
    input  [5:0]  addr,
    input  [15:0] wdata16,
    input  [31:0] wdata32,
    output [31:0] rdata
);
    wire [15:0] sa_rd;
    wire [15:0] sb_rd;
    wire [31:0] d0, d1, d2, d3, d4;
    reg  [5:0]  raddr;
    reg  [15:0] w16;
    reg  [31:0] w32;
    reg  [31:0] acc;

    always @(posedge clk) begin
        if (rst) begin
            raddr <= 6'd0;
            w16   <= 16'd0;
            w32   <= 32'd0;
            acc   <= 32'd0;
        end else begin
            raddr <= raddr + 6'd1;
            w16   <= wdata16 ^ {10'd0, raddr};
            w32   <= wdata32 ^ {26'd0, raddr};
            acc   <= acc ^ d0 ^ d1 ^ d2 ^ d3 ^ d4 ^ {16'd0, sa_rd ^ sb_rd};
        end
    end

    sram_64x16_1w1r u_src_a (
        .clk   (clk),
        .wen   (we),
        .waddr (addr),
        .wdata (w16),
        .raddr (raddr),
        .rdata (sa_rd)
    );

    sram_64x16_1w1r u_src_b (
        .clk   (clk),
        .wen   (we),
        .waddr (addr),
        .wdata (w16),
        .raddr (raddr ^ 6'h15),
        .rdata (sb_rd)
    );

    sram_64x32_1w5r u_dst (
        .clk    (clk),
        .wen    (we),
        .waddr  (addr),
        .wdata  (w32),
        .raddr0 (raddr),
        .rdata0 (d0),
        .raddr1 (raddr ^ 6'h05),
        .rdata1 (d1),
        .raddr2 (raddr ^ 6'h0A),
        .rdata2 (d2),
        .raddr3 (raddr ^ 6'h1F),
        .rdata3 (d3),
        .raddr4 (addr),
        .rdata4 (d4)
    );

    assign rdata = acc ^ {16'd0, sa_rd} ^ w32;
endmodule

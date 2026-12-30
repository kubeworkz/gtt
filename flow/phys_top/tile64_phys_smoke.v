// tile64_phys_smoke.v - small physical-topology smoke top for TILE=64 macros.
//
// This is NOT the full tensix_tile netlist. It instantiates the three TILE=64
// SRAM macros (SrcA, SrcB with sram_4096x32_nr and Dst with
// sram_dst_4096x32) with a small amount of control logic. Only clock, write
// enable and one output bit per macro are connected, so place and route only
// tests the macro geometry, placement, pin access and a small set of real
// connections without routing thousands of wide-bus pins.
module tile64_phys_smoke (
    input         clk,
    input         rst,
    input         we,
    output [31:0] rdata
);
    wire [511:0] sa_rd, sb_rd;
    wire [31:0] d0;
    reg  [31:0] acc;

    always @(posedge clk) begin
        if (rst)
            acc <= 32'd0;
        else
            acc <= {acc[30:0], acc[31] ^ we ^ d0[0] ^ sa_rd[0] ^ sb_rd[0]};
    end

    sram_4096x32_nr u_src_a (
        .clk   (clk),
        .wen   (we),
        .waddr (),
        .wdata (),
        .raddr (),
        .rdata (sa_rd)
    );

    sram_4096x32_nr u_src_b (
        .clk   (clk),
        .wen   (we),
        .waddr (),
        .wdata (),
        .raddr (),
        .rdata (sb_rd)
    );

    sram_dst_4096x32 u_dst (
        .clk        (clk),
        .fpu_we     (we),
        .fpu_widx   (),
        .fpu_wdata  (),
        .sfpu_we    (),
        .sfpu_wbase (),
        .sfpu_wdata (),
        .raddr0     (),
        .raddr1     (),
        .raddr2     (),
        .raddr3     (),
        .rdata0     (d0),
        .rdata1     (),
        .rdata2     (),
        .rdata3     (),
        .sfpu_rbase (),
        .sfpu_rdata ()
    );

    assign rdata = acc;
endmodule

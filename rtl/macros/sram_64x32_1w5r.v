// sram_64x32_1w5r.v - Dst SRAM macro (64 words x 32 bits).
// One synchronous write port, five asynchronous (combinational) read ports:
// ports 0..3 for the four packers, port 4 for the SFPU.
// With SYNTHESIS defined it is an empty module: Yosys treats it as a black
// box and OpenROAD links it to the LEF/LIB macro `sram_64x32_1w5r`.
`ifdef SYNTHESIS
module sram_64x32_1w5r (
    input         clk,
    input         wen,
    input  [5:0]  waddr,
    input  [31:0] wdata,
    input  [5:0]  raddr0,
    input  [5:0]  raddr1,
    input  [5:0]  raddr2,
    input  [5:0]  raddr3,
    input  [5:0]  raddr4,
    output [31:0] rdata0,
    output [31:0] rdata1,
    output [31:0] rdata2,
    output [31:0] rdata3,
    output [31:0] rdata4
);
endmodule
`else
module sram_64x32_1w5r (
    input         clk,
    input         wen,
    input  [5:0]  waddr,
    input  [31:0] wdata,
    input  [5:0]  raddr0,
    input  [5:0]  raddr1,
    input  [5:0]  raddr2,
    input  [5:0]  raddr3,
    input  [5:0]  raddr4,
    output [31:0] rdata0,
    output [31:0] rdata1,
    output [31:0] rdata2,
    output [31:0] rdata3,
    output [31:0] rdata4
);
    reg [31:0] mem [0:63];
    always @(posedge clk) begin
        if (wen) mem[waddr] <= wdata;
    end
    assign rdata0 = mem[raddr0];
    assign rdata1 = mem[raddr1];
    assign rdata2 = mem[raddr2];
    assign rdata3 = mem[raddr3];
    assign rdata4 = mem[raddr4];
endmodule
`endif

// sram_64x16_1w1r.v - SrcA/SrcB SRAM macro (64 words x 16 bits).
// One synchronous write port, one asynchronous (combinational) read port.
// With SYNTHESIS defined it is an empty module: Yosys treats it as a black
// box and OpenROAD links it to the LEF/LIB macro `sram_64x16_1w1r`.
`ifdef SYNTHESIS
module sram_64x16_1w1r (
    input         clk,
    input         wen,
    input  [5:0]  waddr,
    input  [15:0] wdata,
    input  [5:0]  raddr,
    output [15:0] rdata
);
endmodule
`else
module sram_64x16_1w1r (
    input         clk,
    input         wen,
    input  [5:0]  waddr,
    input  [15:0] wdata,
    input  [5:0]  raddr,
    output [15:0] rdata
);
    reg [15:0] mem [0:63];
    always @(posedge clk) begin
        if (wen) mem[waddr] <= wdata;
    end
    assign rdata = mem[raddr];
endmodule
`endif

// sram_4096x32_nr.v - parameterised 1-write, NR-read-port SRAM macro model.
//
// Used for the TILE=64 SRAM-backed SrcA/SrcB files (NR = FPU_LANES).
// One synchronous write port and NR asynchronous (combinational) read ports.
// With SYNTHESIS defined it is an empty module: Yosys treats it as a black
// box and OpenROAD links it to the matching LEF/LIB macro.
`ifdef SYNTHESIS
module sram_4096x32_nr #(
    parameter AW = 12,
    parameter NR = 16
) (
    input  wire              clk,
    input  wire              wen,
    input  wire [AW-1:0]     waddr,
    input  wire [31:0]       wdata,
    input  wire [NR*AW-1:0]  raddr,
    output wire [NR*32-1:0]  rdata
);
endmodule
`else
module sram_4096x32_nr #(
    parameter AW = 12,
    parameter NR = 16
) (
    input  wire              clk,
    input  wire              wen,
    input  wire [AW-1:0]     waddr,
    input  wire [31:0]       wdata,
    input  wire [NR*AW-1:0]  raddr,
    output wire [NR*32-1:0]  rdata
);
    reg [31:0] mem [0:(1<<AW)-1];

    always @(posedge clk) begin
        if (wen) mem[waddr] <= wdata;
    end

    genvar gr;
    generate
        for (gr = 0; gr < NR; gr = gr + 1) begin : g_rd
            assign rdata[gr*32 +: 32] = mem[raddr[gr*AW +: AW]];
        end
    endgenerate
endmodule
`endif

// sram_dst_4096x32.v - Dst SRAM macro model for the TILE=64 tile.
//
// One single-element FPU write port, one wide SFPU write port (LANES
// consecutive fp32 elements), four asynchronous packer read ports and one
// wide SFPU read port (LANES consecutive fp32 elements starting at
// sfpu_rbase).
// With SYNTHESIS defined it is an empty module: Yosys treats it as a black
// box and OpenROAD links it to the matching LEF/LIB macro.
`ifdef SYNTHESIS
module sram_dst_4096x32 #(
    parameter AW    = 12,
    parameter LANES = 64
) (
    input  wire                    clk,
    input  wire                    fpu_we,
    input  wire [AW-1:0]           fpu_widx,
    input  wire [31:0]             fpu_wdata,
    input  wire                    sfpu_we,
    input  wire [AW-1:0]           sfpu_wbase,
    input  wire [LANES*32-1:0]     sfpu_wdata,
    input  wire [AW-1:0]           raddr0,
    input  wire [AW-1:0]           raddr1,
    input  wire [AW-1:0]           raddr2,
    input  wire [AW-1:0]           raddr3,
    output wire [31:0]             rdata0,
    output wire [31:0]             rdata1,
    output wire [31:0]             rdata2,
    output wire [31:0]             rdata3,
    input  wire [AW-1:0]           sfpu_rbase,
    output wire [LANES*32-1:0]     sfpu_rdata
);
endmodule
`else
module sram_dst_4096x32 #(
    parameter AW    = 12,
    parameter LANES = 64
) (
    input  wire                    clk,
    input  wire                    fpu_we,
    input  wire [AW-1:0]           fpu_widx,
    input  wire [31:0]             fpu_wdata,
    input  wire                    sfpu_we,
    input  wire [AW-1:0]           sfpu_wbase,
    input  wire [LANES*32-1:0]     sfpu_wdata,
    input  wire [AW-1:0]           raddr0,
    input  wire [AW-1:0]           raddr1,
    input  wire [AW-1:0]           raddr2,
    input  wire [AW-1:0]           raddr3,
    output wire [31:0]             rdata0,
    output wire [31:0]             rdata1,
    output wire [31:0]             rdata2,
    output wire [31:0]             rdata3,
    input  wire [AW-1:0]           sfpu_rbase,
    output wire [LANES*32-1:0]     sfpu_rdata
);
    reg [31:0] mem [0:(1<<AW)-1];
    integer i;

    always @(posedge clk) begin
        if (fpu_we) mem[fpu_widx] <= fpu_wdata;
        if (sfpu_we) begin
            for (i = 0; i < LANES; i = i + 1)
                mem[sfpu_wbase + i] <= sfpu_wdata[i*32 +: 32];
        end
    end

    assign rdata0 = mem[raddr0];
    assign rdata1 = mem[raddr1];
    assign rdata2 = mem[raddr2];
    assign rdata3 = mem[raddr3];

    genvar gr;
    generate
        for (gr = 0; gr < LANES; gr = gr + 1) begin : g_sfpu_rd
            assign sfpu_rdata[gr*32 +: 32] = mem[sfpu_rbase + gr];
        end
    endgenerate
endmodule
`endif

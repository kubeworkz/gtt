// sram_512x32.v - per-core instruction SRAM macro (512 words x 32 bits).
// Behavioural model for simulation. With SYNTHESIS defined it is an empty
// module: Yosys treats it as a black box and maps it to the LEF/LIB macro
// `sram_512x32` in pdk/asap5_platform.
`ifdef SYNTHESIS
module sram_512x32 (
    input         clk,
    input         en,
    input         we,
    input  [8:0]  addr,
    input  [31:0] wdata,
    output [31:0] rdata
);
endmodule
`else
module sram_512x32 (
    input         clk,
    input         en,
    input         we,
    input  [8:0]  addr,
    input  [31:0] wdata,
    output reg [31:0] rdata
);
    reg [31:0] mem [0:511];
    always @(posedge clk) begin
        if (en) begin
            if (we) mem[addr] <= wdata;
            else    rdata <= mem[addr];
        end
    end
endmodule
`endif

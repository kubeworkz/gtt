// sram_1024x32.v - L1 bank SRAM macro (1024 words x 32 bits).
// Behavioural model for simulation. With SYNTHESIS defined it is an empty
// module: Yosys treats it as a black box and maps it to the LEF/LIB macro
// `sram_1024x32` in pdk/asap5_platform.
`ifdef SYNTHESIS
module sram_1024x32 (
    input         clk,
    input         en,
    input         we,
    input  [9:0]  addr,
    input  [31:0] wdata,
    output [31:0] rdata
);
endmodule
`else
module sram_1024x32 (
    input         clk,
    input         en,
    input         we,
    input  [9:0]  addr,
    input  [31:0] wdata,
    output reg [31:0] rdata
);
    reg [31:0] mem [0:1023];
    always @(posedge clk) begin
        if (en) begin
            if (we) mem[addr] <= wdata;
            else    rdata <= mem[addr];
        end
    end
endmodule
`endif

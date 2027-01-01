// sram_393216x32.v - L1 macro model for the 1536 KiB Blackhole L1 size.
//
// 393216 words x 32 bits = 1536 KiB, single port, 19-bit word address.
// Behavioural model for simulation only. The 19-bit address window is
// 2 MiB (524288 words); addresses at 393216 and above are outside the
// 1536 KiB L1: a read returns 0 and a write is ignored.
module sram_393216x32 #(
    parameter DEPTH = 393216
) (
    input         clk,
    input         en,
    input         we,
    input  [18:0] addr,
    input  [31:0] wdata,
    output reg [31:0] rdata
);
    reg [31:0] mem [0:DEPTH-1];

    initial rdata = 32'd0;

    always @(posedge clk) begin
        if (en) begin
            if (addr < DEPTH) begin
                if (we) mem[addr] <= wdata;
                else    rdata <= mem[addr];
            end else if (!we) begin
                rdata <= 32'd0;
            end
        end
    end
endmodule

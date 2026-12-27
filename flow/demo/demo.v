// Small smoke-test design for the ASAP5 placeholder flow.
// Instantiates both SRAM black-box macros and some standard-cell logic.
module demo (
    input         clk,
    input         we,
    input  [9:0]  addr,
    input  [31:0] wdata,
    output [31:0] rdata
);
    wire [31:0] l1_rdata;
    wire [31:0] im_rdata;
    reg  [31:0] acc;
    reg  [31:0] last;

    sram_1024x32 u_l1 (
        .clk   (clk),
        .en    (1'b1),
        .we    (we),
        .addr  (addr),
        .wdata (wdata),
        .rdata (l1_rdata)
    );

    sram_512x32 u_im (
        .clk   (clk),
        .en    (1'b1),
        .we    (1'b0),
        .addr  (addr[8:0]),
        .wdata (32'h0),
        .rdata (im_rdata)
    );

    always @(posedge clk) begin
        last <= l1_rdata ^ im_rdata;
        acc  <= acc + {last[0], last[31:1]} + wdata;
    end

    assign rdata = acc ^ last ^ {22'b0, addr};
endmodule

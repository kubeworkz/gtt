// Toy design for bring-up of the ASAP5 placeholder ORFS platform.
module counter (
    input  wire       clk,
    input  wire       reset,
    input  wire       en,
    output reg  [7:0] count
);
    always @(posedge clk) begin
        if (reset)
            count <= 8'd0;
        else if (en)
            count <= count + 8'd1;
    end
endmodule

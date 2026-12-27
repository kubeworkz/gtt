// Synthesis black-box declaration for the per-core instruction SRAM macro.
// Keep the port list in sync with the behavioural model in rtl/ and with
// flow/platforms/asap5/macros/{lef,lib} (macro name must be sram_512x32).
(* blackbox *)
module sram_512x32 (
    input         clk,
    input         en,
    input         we,
    input  [8:0]  addr,
    input  [31:0] wdata,
    output [31:0] rdata
);
endmodule

// chip_node.v - NoC node wrapper for non-Tensix chip grid cells.
//
// Holds two 5-port torus routers (NoC0, NoC1) with the same external
// N/E/S/W port layout as tensix_tile. The NoC0 local port connects to the
// cell endpoint (DRAM core, Ethernet core, host or idle tie-off). The NoC1
// local port is tied off, so NoC1 only passes traffic through the cell.
module chip_node #(
    parameter XW    = 2,
    parameter YW    = 2,
    parameter DW    = 32,
    parameter GW    = 4,
    parameter GH    = 4,
    parameter DEPTH = 4,
    parameter X     = 0,
    parameter Y     = 0
) (
    input  wire                 clk,
    input  wire                 rst,
    // NoC0 router ports: directions N, E, S, W (index 0..3)
    output wire [4*(34+XW+YW)-1:0] noc0_out_flit,
    output wire [3:0]           noc0_out_valid,
    input  wire [3:0]           noc0_out_ready,
    input  wire [4*(34+XW+YW)-1:0] noc0_in_flit,
    input  wire [3:0]           noc0_in_valid,
    output wire [3:0]           noc0_in_ready,
    // NoC1 router ports
    output wire [4*(34+XW+YW)-1:0] noc1_out_flit,
    output wire [3:0]           noc1_out_valid,
    input  wire [3:0]           noc1_out_ready,
    input  wire [4*(34+XW+YW)-1:0] noc1_in_flit,
    input  wire [3:0]           noc1_in_valid,
    output wire [3:0]           noc1_in_ready,
    // NoC0 local endpoint interface
    input  wire                 local0_tx_valid,
    input  wire [33+XW+YW:0]    local0_tx_flit,
    output wire                 local0_tx_ready,
    output wire                 local0_rx_valid,
    output wire [33+XW+YW:0]    local0_rx_flit,
    input  wire                 local0_rx_ready
);
    localparam FLIT_W = 34 + XW + YW;

    // ---------------------------------------------------------- NoC0 router
    wire [4:0]          r0_in_valid, r0_in_ready, r0_out_valid, r0_out_ready;
    wire [5*FLIT_W-1:0] r0_in_flit, r0_out_flit;

    assign r0_in_valid[0]          = local0_tx_valid;
    assign r0_in_flit[0 +: FLIT_W] = local0_tx_flit;
    assign local0_tx_ready         = r0_in_ready[0];
    assign local0_rx_valid         = r0_out_valid[0];
    assign local0_rx_flit          = r0_out_flit[0 +: FLIT_W];
    assign r0_out_ready[0]         = local0_rx_ready;

    genvar gd;
    generate
        for (gd = 0; gd < 4; gd = gd + 1) begin : g_noc0
            assign r0_in_valid[gd+1] = noc0_in_valid[gd];
            assign r0_in_flit[(gd+1)*FLIT_W +: FLIT_W] = noc0_in_flit[gd*FLIT_W +: FLIT_W];
            assign noc0_in_ready[gd] = r0_in_ready[gd+1];
            assign noc0_out_valid[gd] = r0_out_valid[gd+1];
            assign noc0_out_flit[gd*FLIT_W +: FLIT_W] = r0_out_flit[(gd+1)*FLIT_W +: FLIT_W];
            assign r0_out_ready[gd+1] = noc0_out_ready[gd];
        end
    endgenerate

    noc_router #(.XW(XW), .YW(YW), .DW(DW), .MX(GW), .MY(GH), .DEPTH(DEPTH), .X(X), .Y(Y)) u_noc0 (
        .clk(clk), .rst(rst),
        .in_valid(r0_in_valid), .in_ready(r0_in_ready), .in_flit(r0_in_flit),
        .out_valid(r0_out_valid), .out_ready(r0_out_ready), .out_flit(r0_out_flit)
    );

    // ---------------------------------------------------------- NoC1 router
    wire [4:0]          r1_in_valid, r1_in_ready, r1_out_valid, r1_out_ready;
    wire [5*FLIT_W-1:0] r1_in_flit, r1_out_flit;

    assign r1_in_valid[0]          = 1'b0;
    assign r1_in_flit[0 +: FLIT_W] = {FLIT_W{1'b0}};
    assign r1_out_ready[0]         = 1'b1;

    generate
        for (gd = 0; gd < 4; gd = gd + 1) begin : g_noc1
            assign r1_in_valid[gd+1] = noc1_in_valid[gd];
            assign r1_in_flit[(gd+1)*FLIT_W +: FLIT_W] = noc1_in_flit[gd*FLIT_W +: FLIT_W];
            assign noc1_in_ready[gd] = r1_in_ready[gd+1];
            assign noc1_out_valid[gd] = r1_out_valid[gd+1];
            assign noc1_out_flit[gd*FLIT_W +: FLIT_W] = r1_out_flit[(gd+1)*FLIT_W +: FLIT_W];
            assign r1_out_ready[gd+1] = noc1_out_ready[gd];
        end
    endgenerate

    noc_router #(.XW(XW), .YW(YW), .DW(DW), .MX(GW), .MY(GH), .DEPTH(DEPTH), .X(X), .Y(Y)) u_noc1 (
        .clk(clk), .rst(rst),
        .in_valid(r1_in_valid), .in_ready(r1_in_ready), .in_flit(r1_in_flit),
        .out_valid(r1_out_valid), .out_ready(r1_out_ready), .out_flit(r1_out_flit)
    );
endmodule

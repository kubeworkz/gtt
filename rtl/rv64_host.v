// rv64_host.v - big host model with a real RV64 core on the cache hierarchy.
//
// Clean-room host model: rv64_core drives the memory request port of
// big_riscv_host (L1I, L1D, L2, L3, backing memory and NoC endpoint).
// Instruction fetches use the ifetch path through L1I/L2/L3; data loads
// and stores use the L1D/L2/L3 path.
module rv64_host #(
    parameter ADDR_W = 64,
    parameter L1I_KB = 32,
    parameter L1D_KB = 32,
    parameter L2_KB  = 128,
    parameter L3_KB  = 2048,
    parameter MEM_AW = 12,
    parameter XW     = 4,
    parameter YW     = 4
) (
    input  wire                 clk,
    input  wire                 rst,
    // NoC endpoint (router local port); receives flits
    input  wire                 noc_rx_valid,
    input  wire [33+XW+YW:0]    noc_rx_flit,
    output wire                 noc_rx_ready,
    output wire                 noc_tx_valid,
    output wire [33+XW+YW:0]    noc_tx_flit,
    input  wire                 noc_tx_ready,
    // host packet transmit request into the NoC endpoint
    input  wire                 tx_valid,
    output wire                 tx_ready,
    input  wire [XW+YW-1:0]     tx_dst,
    input  wire [31:0]          tx_payload,
    input  wire                 tx_last,
    // core status
    output wire                 core_halted
);
    wire        req_valid, req_ready, req_ifetch, req_we;
    wire [63:0] req_addr, req_wdata;
    wire        rsp_valid;
    wire [63:0] rsp_rdata;

    rv64_core u_core (
        .clk(clk), .rst(rst),
        .req_valid(req_valid), .req_ready(req_ready),
        .req_ifetch(req_ifetch), .req_we(req_we),
        .req_addr(req_addr), .req_wdata(req_wdata),
        .rsp_valid(rsp_valid), .rsp_rdata(rsp_rdata),
        .halted(core_halted)
    );

    big_riscv_host #(
        .ADDR_W(ADDR_W), .L1I_KB(L1I_KB), .L1D_KB(L1D_KB),
        .L2_KB(L2_KB), .L3_KB(L3_KB), .MEM_AW(MEM_AW),
        .XW(XW), .YW(YW)
    ) u_host (
        .clk(clk), .rst(rst),
        .req_valid(req_valid), .req_ready(req_ready),
        .req_ifetch(req_ifetch), .req_we(req_we),
        .req_addr(req_addr), .req_wdata(req_wdata),
        .rsp_valid(rsp_valid), .rsp_rdata(rsp_rdata),
        .noc_rx_valid(noc_rx_valid), .noc_rx_flit(noc_rx_flit),
        .noc_rx_ready(noc_rx_ready),
        .noc_tx_valid(noc_tx_valid), .noc_tx_flit(noc_tx_flit),
        .noc_tx_ready(noc_tx_ready),
        .tx_valid(tx_valid), .tx_ready(tx_ready),
        .tx_dst(tx_dst), .tx_payload(tx_payload), .tx_last(tx_last),
        .l1i_hits(), .l1i_misses(), .l1d_hits(), .l1d_misses(),
        .l2_hits(), .l2_misses(), .l3_hits(), .l3_misses(),
        .noc_rx_count(), .noc_last_payload()
    );
endmodule

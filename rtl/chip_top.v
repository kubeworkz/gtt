// chip_top.v - clean-room scaled model of the Blackhole chip grid.
//
// Grid of GRID_X x GRID_Y Tensix tiles (default 2x2) laid out on a
// (GRID_X+2+GRID_EXTRA_X) x (GRID_Y+2) torus of XW/YW-bit router cells
// (default 4-bit coordinates, up to 16x16 cells). GRID_EXTRA_X adds empty
// cell columns on the east edge (use 1 with GRID_X=14, GRID_Y=10, XW=5, YW=4
// for the 17x12 cell Blackhole die layout with 140 tiles):
//   - Tensix tiles in the middle (x = 1..GRID_X, y = 1..GRID_Y)
//   - DRAM cores on the west edge (x = 0, one per tile row)
//   - Ethernet cores on the north edge (y = 0, one per tile column)
//   - up to NHOSTS big RISC-V hosts on free perimeter cells, in order:
//     east edge y=1..GRID_Y, bottom row x=GRID_X+1..0, then top
//     corners (0,0) and (GRID_X+1,0). Host 0 is at (GRID_X+1,1) and
//     host 1 is at (GRID_X+1,2). NHOSTS=16 gives four clusters of four.
//   - all other cells are pass-through router nodes
// Both NoC0 and NoC1 route tile-to-tile across the torus. Peripheral
// endpoints attach to the NoC0 local port of their cell; NoC1 passes
// through their routers.
module chip_top #(
    parameter TILE       = 8,
    parameter FPU_LANES  = 4,
    parameter SFPU_LANES = 8,
    parameter L1_AW      = 12,
    parameter BANK_AW    = 10,
    parameter MEM_MACRO  = 0,
    parameter GRID_X     = 2,
    parameter GRID_Y     = 2,
    parameter GRID_EXTRA_X = 0,
    parameter NHOSTS     = 2,
    parameter HOST_MEM_AW = 13,
    parameter HOST_SOC_MAP = 0,
    parameter XW         = 4,
    parameter YW         = 4
) (
    input  wire                 clk,
    input  wire                 rst,
    // host model memory request ports: NHOSTS hosts
    input  wire [NHOSTS-1:0]         host_req_valid,
    output wire [NHOSTS-1:0]         host_req_ready,
    input  wire [NHOSTS-1:0]         host_req_ifetch,
    input  wire [NHOSTS-1:0]         host_req_we,
    input  wire [NHOSTS*64-1:0]      host_req_addr,
    input  wire [NHOSTS*64-1:0]      host_req_wdata,
    output wire [NHOSTS-1:0]         host_rsp_valid,
    output wire [NHOSTS*64-1:0]      host_rsp_rdata,
    // host core run enable: 1 = rv64_core drives the host cache hierarchy,
    // 0 = the external host_req/host_rsp port drives it (core held in reset)
    input  wire [NHOSTS-1:0]         host_core_run,
    // host model packet transmit ports: NHOSTS hosts
    input  wire [NHOSTS-1:0]         host_noc_tx_valid,
    output wire [NHOSTS-1:0]         host_noc_tx_ready,
    input  wire [NHOSTS*(XW+YW)-1:0] host_noc_tx_dst,
    input  wire [NHOSTS*32-1:0]      host_noc_tx_payload,
    input  wire [NHOSTS-1:0]         host_noc_tx_last
);
    localparam FLIT_W = 34 + XW + YW;
    localparam GW     = GRID_X + 2 + GRID_EXTRA_X;
    localparam GH     = GRID_Y + 2;

    localparam KIND_EMPTY = 0;
    localparam KIND_TILE  = 1;
    localparam KIND_DRAM  = 2;
    localparam KIND_ETH   = 3;
    localparam KIND_HOST  = 4;

    // Host slot for a free perimeter cell, or -1 if the cell is not in the
    // host perimeter list. Slots 0..NHOSTS-1 become host instances.
    function integer host_slot;
        input integer x;
        input integer y;
        begin
            if ((x == GRID_X + 1) && (y >= 1) && (y <= GRID_Y))
                host_slot = y - 1;
            else if ((y == GRID_Y + 1) && (x >= 0) && (x <= GRID_X + 1))
                host_slot = GRID_Y + (GRID_X + 1 - x);
            else if ((x == 0) && (y == 0))
                host_slot = GRID_Y + GRID_X + 2;
            else if ((x == GRID_X + 1) && (y == 0))
                host_slot = GRID_Y + GRID_X + 3;
            else
                host_slot = -1;
        end
    endfunction

    function integer cell_kind;
        input integer x;
        input integer y;
        integer hs;
        begin
            hs = host_slot(x, y);
            if ((x >= 1) && (x <= GRID_X) && (y >= 1) && (y <= GRID_Y))
                cell_kind = KIND_TILE;
            else if ((x == 0) && (y >= 1) && (y <= GRID_Y))
                cell_kind = KIND_DRAM;
            else if ((y == 0) && (x >= 1) && (x <= GRID_X))
                cell_kind = KIND_ETH;
            else if ((hs >= 0) && (hs < NHOSTS))
                cell_kind = KIND_HOST;
            else
                cell_kind = KIND_EMPTY;
        end
    endfunction

    // ----------------------------------------------------- cell NoC buses
    wire [GW*GH*4*FLIT_W-1:0] c0_out_flit, c0_in_flit, c1_out_flit, c1_in_flit;
    wire [GW*GH*4-1:0]        c0_out_valid, c0_out_ready, c0_in_valid, c0_in_ready;
    wire [GW*GH*4-1:0]        c1_out_valid, c1_out_ready, c1_in_valid, c1_in_ready;

    genvar gx, gy;
    generate
        for (gy = 0; gy < GH; gy = gy + 1) begin : g_wrow
            for (gx = 0; gx < GW; gx = gx + 1) begin : g_wcol
                localparam integer CID = gy * GW + gx;
                localparam integer XE  = (gx == GW-1) ? 0 : (gx + 1);
                localparam integer XW_ = (gx == 0) ? (GW - 1) : (gx - 1);
                localparam integer YS  = (gy == GH-1) ? 0 : (gy + 1);
                localparam integer YN  = (gy == 0) ? (GH - 1) : (gy - 1);
                localparam integer CE  = gy * GW + XE;
                localparam integer CW  = gy * GW + XW_;
                localparam integer CS  = YS * GW + gx;
                localparam integer CN  = YN * GW + gx;

                // E out (1) -> neighbour W in (3)
                assign c0_in_flit[(CE*4+3)*FLIT_W +: FLIT_W] = c0_out_flit[(CID*4+1)*FLIT_W +: FLIT_W];
                assign c0_in_valid[CE*4+3] = c0_out_valid[CID*4+1];
                assign c0_out_ready[CID*4+1] = c0_in_ready[CE*4+3];
                assign c1_in_flit[(CE*4+3)*FLIT_W +: FLIT_W] = c1_out_flit[(CID*4+1)*FLIT_W +: FLIT_W];
                assign c1_in_valid[CE*4+3] = c1_out_valid[CID*4+1];
                assign c1_out_ready[CID*4+1] = c1_in_ready[CE*4+3];
                // W out (3) -> neighbour E in (1)
                assign c0_in_flit[(CW*4+1)*FLIT_W +: FLIT_W] = c0_out_flit[(CID*4+3)*FLIT_W +: FLIT_W];
                assign c0_in_valid[CW*4+1] = c0_out_valid[CID*4+3];
                assign c0_out_ready[CID*4+3] = c0_in_ready[CW*4+1];
                assign c1_in_flit[(CW*4+1)*FLIT_W +: FLIT_W] = c1_out_flit[(CID*4+3)*FLIT_W +: FLIT_W];
                assign c1_in_valid[CW*4+1] = c1_out_valid[CID*4+3];
                assign c1_out_ready[CID*4+3] = c1_in_ready[CW*4+1];
                // S out (2) -> neighbour N in (0)
                assign c0_in_flit[(CS*4+0)*FLIT_W +: FLIT_W] = c0_out_flit[(CID*4+2)*FLIT_W +: FLIT_W];
                assign c0_in_valid[CS*4+0] = c0_out_valid[CID*4+2];
                assign c0_out_ready[CID*4+2] = c0_in_ready[CS*4+0];
                assign c1_in_flit[(CS*4+0)*FLIT_W +: FLIT_W] = c1_out_flit[(CID*4+2)*FLIT_W +: FLIT_W];
                assign c1_in_valid[CS*4+0] = c1_out_valid[CID*4+2];
                assign c1_out_ready[CID*4+2] = c1_in_ready[CS*4+0];
                // N out (0) -> neighbour S in (2)
                assign c0_in_flit[(CN*4+2)*FLIT_W +: FLIT_W] = c0_out_flit[(CID*4+0)*FLIT_W +: FLIT_W];
                assign c0_in_valid[CN*4+2] = c0_out_valid[CID*4+0];
                assign c0_out_ready[CID*4+0] = c0_in_ready[CN*4+2];
                assign c1_in_flit[(CN*4+2)*FLIT_W +: FLIT_W] = c1_out_flit[(CID*4+0)*FLIT_W +: FLIT_W];
                assign c1_in_valid[CN*4+2] = c1_out_valid[CID*4+0];
                assign c1_out_ready[CID*4+0] = c1_in_ready[CN*4+2];
            end
        end
    endgenerate

    // ----------------------------------------------------------- cells
    generate
        for (gy = 0; gy < GH; gy = gy + 1) begin : g_row
            for (gx = 0; gx < GW; gx = gx + 1) begin : g_col
                localparam integer CID  = gy * GW + gx;
                localparam integer KIND = cell_kind(gx, gy);
                localparam integer HIDX = (KIND == KIND_HOST) ? host_slot(gx, gy) : 0;

                if (KIND == KIND_TILE) begin : g_tile
                    tensix_tile #(
                        .TILE(TILE), .FPU_LANES(FPU_LANES), .SFPU_LANES(SFPU_LANES),
                        .TILE_X(gx), .TILE_Y(gy), .L1_AW(L1_AW), .BANK_AW(BANK_AW),
                        .MEM_MACRO(MEM_MACRO), .XW(XW), .YW(YW)
                    ) u_tile (
                        .clk(clk), .rst(rst),
                        .noc0_out_flit(c0_out_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc0_out_valid(c0_out_valid[CID*4 +: 4]),
                        .noc0_out_ready(c0_out_ready[CID*4 +: 4]),
                        .noc0_in_flit(c0_in_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc0_in_valid(c0_in_valid[CID*4 +: 4]),
                        .noc0_in_ready(c0_in_ready[CID*4 +: 4]),
                        .noc1_out_flit(c1_out_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc1_out_valid(c1_out_valid[CID*4 +: 4]),
                        .noc1_out_ready(c1_out_ready[CID*4 +: 4]),
                        .noc1_in_flit(c1_in_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc1_in_valid(c1_in_valid[CID*4 +: 4]),
                        .noc1_in_ready(c1_in_ready[CID*4 +: 4])
                    );
                end else begin : g_node
                    wire ep_tx_valid, ep_tx_ready, ep_rx_valid, ep_rx_ready;
                    wire [FLIT_W-1:0] ep_tx_flit, ep_rx_flit;

                    chip_node #(
                        .XW(XW), .YW(YW), .DW(32), .GW(GW), .GH(GH),
                        .DEPTH(4), .X(gx), .Y(gy)
                    ) u_node (
                        .clk(clk), .rst(rst),
                        .noc0_out_flit(c0_out_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc0_out_valid(c0_out_valid[CID*4 +: 4]),
                        .noc0_out_ready(c0_out_ready[CID*4 +: 4]),
                        .noc0_in_flit(c0_in_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc0_in_valid(c0_in_valid[CID*4 +: 4]),
                        .noc0_in_ready(c0_in_ready[CID*4 +: 4]),
                        .noc1_out_flit(c1_out_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc1_out_valid(c1_out_valid[CID*4 +: 4]),
                        .noc1_out_ready(c1_out_ready[CID*4 +: 4]),
                        .noc1_in_flit(c1_in_flit[CID*4*FLIT_W +: 4*FLIT_W]),
                        .noc1_in_valid(c1_in_valid[CID*4 +: 4]),
                        .noc1_in_ready(c1_in_ready[CID*4 +: 4]),
                        .local0_tx_valid(ep_tx_valid),
                        .local0_tx_flit(ep_tx_flit),
                        .local0_tx_ready(ep_tx_ready),
                        .local0_rx_valid(ep_rx_valid),
                        .local0_rx_flit(ep_rx_flit),
                        .local0_rx_ready(ep_rx_ready)
                    );

                    if (KIND == KIND_DRAM) begin : g_dram
                        dram_core #(.MEM_AW(8), .XW(XW), .YW(YW)) u_dram (
                            .clk(clk), .rst(rst),
                            .noc_rx_valid(ep_rx_valid), .noc_rx_flit(ep_rx_flit),
                            .noc_rx_ready(ep_rx_ready),
                            .noc_tx_valid(ep_tx_valid), .noc_tx_flit(ep_tx_flit),
                            .noc_tx_ready(ep_tx_ready)
                        );
                    end else if (KIND == KIND_ETH) begin : g_eth
                        eth_core #(.XW(XW), .YW(YW)) u_eth (
                            .clk(clk), .rst(rst),
                            .noc_rx_valid(ep_rx_valid), .noc_rx_flit(ep_rx_flit),
                            .noc_rx_ready(ep_rx_ready),
                            .noc_tx_valid(ep_tx_valid), .noc_tx_flit(ep_tx_flit),
                            .noc_tx_ready(ep_tx_ready)
                        );
                    end else if (KIND == KIND_HOST) begin : g_host
                        // Each chip host has the RV64 core attached. The
                        // host_core_run bit selects the request source:
                        //   1: rv64_core fetches and loads/stores through the
                        //      host cache hierarchy; external req/rsp idle
                        //   0: external host_req/host_rsp drives the caches;
                        //      the core stays in reset
                        wire core_req_valid, core_req_ifetch, core_req_we;
                        wire [63:0] core_req_addr, core_req_wdata;
                        wire core_ready;
                        wire host_ready;
                        wire host_rsp_valid_i;
                        wire [63:0] host_rsp_rdata_i;
                        wire core_halted_i;

                        rv64_core u_core (
                            .clk(clk), .rst(rst | ~host_core_run[HIDX]),
                            .req_valid(core_req_valid), .req_ready(core_ready),
                            .req_ifetch(core_req_ifetch), .req_we(core_req_we),
                            .req_addr(core_req_addr), .req_wdata(core_req_wdata),
                            .rsp_valid(host_core_run[HIDX] && host_rsp_valid_i),
                            .rsp_rdata(host_rsp_rdata_i),
                            .halted(core_halted_i)
                        );

                        big_riscv_host #(.ADDR_W(64), .MEM_AW(HOST_MEM_AW),
                                         .SOC_MAP(HOST_SOC_MAP),
                                         .XW(XW), .YW(YW)) u_host (
                            .clk(clk), .rst(rst),
                            .req_valid(host_core_run[HIDX] ? core_req_valid
                                                           : host_req_valid[HIDX]),
                            .req_ready(host_ready),
                            .req_ifetch(host_core_run[HIDX] ? core_req_ifetch
                                                            : host_req_ifetch[HIDX]),
                            .req_we(host_core_run[HIDX] ? core_req_we
                                                        : host_req_we[HIDX]),
                            .req_addr(host_core_run[HIDX] ? core_req_addr
                                                          : host_req_addr[HIDX*64 +: 64]),
                            .req_wdata(host_core_run[HIDX] ? core_req_wdata
                                                           : host_req_wdata[HIDX*64 +: 64]),
                            .rsp_valid(host_rsp_valid_i),
                            .rsp_rdata(host_rsp_rdata_i),
                            .noc_rx_valid(ep_rx_valid), .noc_rx_flit(ep_rx_flit),
                            .noc_rx_ready(ep_rx_ready),
                            .noc_tx_valid(ep_tx_valid), .noc_tx_flit(ep_tx_flit),
                            .noc_tx_ready(ep_tx_ready),
                            .tx_valid(host_noc_tx_valid[HIDX]),
                            .tx_ready(host_noc_tx_ready[HIDX]),
                            .tx_dst(host_noc_tx_dst[HIDX*(XW+YW) +: (XW+YW)]),
                            .tx_payload(host_noc_tx_payload[HIDX*32 +: 32]),
                            .tx_last(host_noc_tx_last[HIDX]),
                            .l1i_hits(), .l1i_misses(), .l1d_hits(), .l1d_misses(),
                            .l2_hits(), .l2_misses(), .l3_hits(), .l3_misses(),
                            .noc_rx_count(), .noc_last_payload()
                        );

                        assign core_ready   = host_core_run[HIDX] ? host_ready : 1'b0;
                        assign host_req_ready[HIDX] = host_core_run[HIDX] ? 1'b0
                                                                         : host_ready;
                        assign host_rsp_valid[HIDX] = host_core_run[HIDX] ? 1'b0
                                                                         : host_rsp_valid_i;
                        assign host_rsp_rdata[HIDX*64 +: 64] = host_rsp_rdata_i;
                    end else begin : g_empty
                        assign ep_tx_valid = 1'b0;
                        assign ep_tx_flit  = {FLIT_W{1'b0}};
                        assign ep_rx_ready = 1'b1;
                    end
                end
            end
        end
    endgenerate
endmodule

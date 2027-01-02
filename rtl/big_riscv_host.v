// big_riscv_host.v - model of a big 64-bit RISC-V host with cache hierarchy.
//
// Clean-room scaled model, not a full RV64 CPU. It provides:
//   - a 64-bit memory request port (read/write/ifetch)
//   - L1 I-cache 32 KiB 2-way, L1 D-cache 32 KiB 4-way,
//     L2 128 KiB 8-way, L3 2 MiB 16-way (64-byte lines)
//   - a small coherent backing memory model and a NoC endpoint that
//     can transmit and receive flits
//
// Reads walk L1 -> L2 -> L3 -> backing memory. Each level has real line
// data storage: a lower-level hit returns the stored line and fills the
// upper level with that line; a backing memory read fills L3, L2 and L1.
// Writes go through to backing memory and invalidate matching lines in
// L1D/L2/L3. A reset clears valid bits and data tags but keeps the cached
// line contents and backing memory.
module big_riscv_host #(
    parameter ADDR_W = 64,
    parameter L1I_KB = 32,
    parameter L1D_KB = 32,
    parameter L2_KB  = 128,
    parameter L3_KB  = 2048,
    parameter MEM_AW = 10,
    // Optional SoC address map: map the 64 KiB page at 0x4000_0000 to
    // 0x0001_0000 in the host backing memory. Use with MEM_AW >= 14 so the
    // mapped window does not overlap the low memory page.
    parameter SOC_MAP = 0,
    parameter XW     = 4,
    parameter YW     = 4
) (
    input  wire                 clk,
    input  wire                 rst,
    // host memory request port
    input  wire                 req_valid,
    output wire                 req_ready,
    input  wire                 req_ifetch,
    input  wire                 req_we,
    input  wire [ADDR_W-1:0]    req_addr,
    input  wire [63:0]          req_wdata,
    output reg                  rsp_valid,
    output reg  [63:0]          rsp_rdata,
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
    input  wire [XW+YW-1:0]     tx_dst,     // [XW-1:0] dst_x, [XW+:YW] dst_y
    input  wire [31:0]          tx_payload,
    input  wire                 tx_last,
    // model status
    output reg  [31:0]          l1i_hits,
    output reg  [31:0]          l1i_misses,
    output reg  [31:0]          l1d_hits,
    output reg  [31:0]          l1d_misses,
    output reg  [31:0]          l2_hits,
    output reg  [31:0]          l2_misses,
    output reg  [31:0]          l3_hits,
    output reg  [31:0]          l3_misses,
    output reg  [31:0]          noc_rx_count,
    output reg  [31:0]          noc_last_payload
);
    localparam LINE_B = 64;
    localparam DW     = LINE_B * 8;
    localparam LINEW  = LINE_B / 8;
    localparam FLIT_W = 34 + XW + YW;
    localparam RQ_W   = XW + YW;
    localparam BODY_W = 32 - RQ_W;
    localparam L1I_SETS = (L1I_KB * 1024) / (LINE_B * 2);
    localparam L1D_SETS = (L1D_KB * 1024) / (LINE_B * 4);
    localparam L2_SETS  = (L2_KB  * 1024) / (LINE_B * 8);
    localparam L3_SETS  = (L3_KB  * 1024) / (LINE_B * 16);

    localparam S_IDLE  = 3'd0;
    localparam S_L1    = 3'd1;
    localparam S_L2    = 3'd2;
    localparam S_L3    = 3'd3;
    localparam S_BACK  = 3'd4;
    localparam S_WRITE = 3'd5;

    reg [2:0]        state;
    reg [ADDR_W-1:0] q_addr;
    reg              q_ifetch;
    reg              q_we;
    reg [63:0]       q_wdata;
    reg              tx_head;
    reg              tx_in_packet;
    reg              resp_pending;
    reg [RQ_W-1:0]   resp_dst;
    reg [31:0]       resp_payload;
    reg [63:0]       backing_mem [0:(1<<MEM_AW)-1];

    localparam [ADDR_W-1:0] MAP_BASE = 64'h0000_0000_0001_0000;
    function [ADDR_W-1:0] translate_addr;
        input [ADDR_W-1:0] a;
        begin
            if (SOC_MAP && (a[ADDR_W-1:16] == 48'h0000_0000_4000))
                translate_addr = MAP_BASE | {{(ADDR_W-16){1'b0}}, a[15:0]};
            else
                translate_addr = a;
        end
    endfunction

    wire [MEM_AW-1:0] bword = q_addr[3 +: MEM_AW];

    // Full line at the current address, read from backing memory.
    function [DW-1:0] back_line;
        input [ADDR_W-1:0] a;
        integer k;
        reg [MEM_AW-1:0] base;
        begin
            base = {a[6 +: MEM_AW-3], 3'b000};
            for (k = 0; k < LINEW; k = k + 1)
                back_line[k*64 +: 64] = backing_mem[base + k];
        end
    endfunction

    // ------------------------------------------------------- cache levels
    wire l1i_hit, l1d_hit, l2_hit, l3_hit;
    wire [63:0] l1i_rdata, l1d_rdata, l2_rdata, l3_rdata;
    wire [DW-1:0] l1i_line, l1d_line, l2_line, l3_line;
    wire [DW-1:0] back_data = back_line(q_addr);
    wire fill_any = ((state == S_L2) && l2_hit) ||
                    ((state == S_L3) && l3_hit) ||
                    (state == S_BACK);
    wire l1i_fill = fill_any && q_ifetch;
    wire l1d_fill = fill_any && !q_ifetch && !q_we;
    wire l2_fill  = ((state == S_L3) && l3_hit) || (state == S_BACK);
    wire l3_fill  = (state == S_BACK);
    wire inv_any  = (state == S_WRITE);
    // Fill sources: L1 gets the line from the level that hit (or backing),
    // L2 gets the line from L3 (or backing), L3 gets the backing line.
    wire [DW-1:0] l1_fill_data = (state == S_L2) ? l2_line :
                                 (state == S_L3) ? l3_line : back_data;
    wire [DW-1:0] l2_fill_data = (state == S_L3) ? l3_line : back_data;
    wire [DW-1:0] l3_fill_data = back_data;

    cache_level #(.ADDR_W(ADDR_W), .WAYS(2), .SETS(L1I_SETS),
                  .LINE_BYTES(LINE_B), .WORD_BYTES(8)) u_l1i (
        .clk(clk), .rst(rst),
        .lookup_addr(q_addr), .lookup_hit(l1i_hit),
        .lookup_rdata(l1i_rdata), .lookup_line(l1i_line),
        .fill_en(l1i_fill), .fill_addr(q_addr), .fill_data(l1_fill_data),
        .inv_en(1'b0), .inv_addr(q_addr)
    );
    cache_level #(.ADDR_W(ADDR_W), .WAYS(4), .SETS(L1D_SETS),
                  .LINE_BYTES(LINE_B), .WORD_BYTES(8)) u_l1d (
        .clk(clk), .rst(rst),
        .lookup_addr(q_addr), .lookup_hit(l1d_hit),
        .lookup_rdata(l1d_rdata), .lookup_line(l1d_line),
        .fill_en(l1d_fill), .fill_addr(q_addr), .fill_data(l1_fill_data),
        .inv_en(inv_any), .inv_addr(q_addr)
    );
    cache_level #(.ADDR_W(ADDR_W), .WAYS(8), .SETS(L2_SETS),
                  .LINE_BYTES(LINE_B), .WORD_BYTES(8)) u_l2 (
        .clk(clk), .rst(rst),
        .lookup_addr(q_addr), .lookup_hit(l2_hit),
        .lookup_rdata(l2_rdata), .lookup_line(l2_line),
        .fill_en(l2_fill), .fill_addr(q_addr), .fill_data(l2_fill_data),
        .inv_en(inv_any), .inv_addr(q_addr)
    );
    cache_level #(.ADDR_W(ADDR_W), .WAYS(16), .SETS(L3_SETS),
                  .LINE_BYTES(LINE_B), .WORD_BYTES(8)) u_l3 (
        .clk(clk), .rst(rst),
        .lookup_addr(q_addr), .lookup_hit(l3_hit),
        .lookup_rdata(l3_rdata), .lookup_line(l3_line),
        .fill_en(l3_fill), .fill_addr(q_addr), .fill_data(l3_fill_data),
        .inv_en(inv_any), .inv_addr(q_addr)
    );

    assign req_ready    = (state == S_IDLE);
    // NoC endpoint: reply to requests with tag 4'hF; response has priority
    // unless a host multi-flit packet is in progress.
    wire use_resp = resp_pending && !tx_in_packet;
    assign noc_rx_ready = !resp_pending && !tx_in_packet;
    assign noc_tx_valid = use_resp ? 1'b1 : tx_valid;
    assign noc_tx_flit  = use_resp
        ? {1'b1, 1'b1, resp_dst[XW-1:0], resp_dst[XW +: YW], resp_payload}
        : {tx_head, tx_last, tx_dst[XW-1:0], tx_dst[XW +: YW], tx_payload};
    assign tx_ready     = !use_resp && noc_tx_ready;

    // ---------------------------------------------------------- FSM
    always @(posedge clk) begin
        if (rst) begin
            state            <= S_IDLE;
            q_addr           <= {ADDR_W{1'b0}};
            q_ifetch         <= 1'b0;
            q_we             <= 1'b0;
            q_wdata          <= 64'd0;
            rsp_valid        <= 1'b0;
            rsp_rdata        <= 64'd0;
            l1i_hits         <= 32'd0;
            l1i_misses       <= 32'd0;
            l1d_hits         <= 32'd0;
            l1d_misses       <= 32'd0;
            l2_hits          <= 32'd0;
            l2_misses        <= 32'd0;
            l3_hits          <= 32'd0;
            l3_misses        <= 32'd0;
            noc_rx_count     <= 32'd0;
            noc_last_payload <= 32'd0;
            tx_head          <= 1'b1;
            tx_in_packet     <= 1'b0;
            resp_pending     <= 1'b0;
            resp_dst         <= {RQ_W{1'b0}};
            resp_payload     <= 32'd0;
        end else begin
            rsp_valid <= 1'b0;
            if (resp_pending && !tx_in_packet && noc_tx_ready)
                resp_pending <= 1'b0;
            if (tx_valid && tx_ready) begin
                tx_head      <= tx_last ? 1'b1 : 1'b0;
                tx_in_packet <= !tx_last;
            end
            if (noc_rx_valid && noc_rx_ready) begin
                noc_rx_count     <= noc_rx_count + 1'b1;
                noc_last_payload <= noc_rx_flit[31:0];
                resp_dst         <= noc_rx_flit[32-RQ_W +: RQ_W];
                resp_payload     <= {{(RQ_W-4){1'b0}}, 4'hF,
                                     noc_rx_flit[BODY_W-1:0]};
                resp_pending     <= 1'b1;
            end
            case (state)
            S_IDLE: begin
                if (req_valid) begin
                    q_addr   <= translate_addr(req_addr);
                    q_ifetch <= req_ifetch;
                    q_we     <= req_we;
                    q_wdata  <= req_wdata;
                    state    <= S_L1;
                end
            end
            S_L1: begin
                if (q_we) begin
                    state <= S_WRITE;
                end else if (q_ifetch) begin
                    if (l1i_hit) begin
                        rsp_rdata  <= l1i_rdata;
                        rsp_valid  <= 1'b1;
                        l1i_hits   <= l1i_hits + 1'b1;
                        state      <= S_IDLE;
                    end else begin
                        l1i_misses <= l1i_misses + 1'b1;
                        state      <= S_L2;
                    end
                end else begin
                    if (l1d_hit) begin
                        rsp_rdata  <= l1d_rdata;
                        rsp_valid  <= 1'b1;
                        l1d_hits   <= l1d_hits + 1'b1;
                        state      <= S_IDLE;
                    end else begin
                        l1d_misses <= l1d_misses + 1'b1;
                        state      <= S_L2;
                    end
                end
            end
            S_L2: begin
                if (l2_hit) begin
                    rsp_rdata <= l2_rdata;
                    rsp_valid <= 1'b1;
                    l2_hits   <= l2_hits + 1'b1;
                    state     <= S_IDLE;
                end else begin
                    l2_misses <= l2_misses + 1'b1;
                    state     <= S_L3;
                end
            end
            S_L3: begin
                if (l3_hit) begin
                    rsp_rdata <= l3_rdata;
                    rsp_valid <= 1'b1;
                    l3_hits   <= l3_hits + 1'b1;
                    state     <= S_IDLE;
                end else begin
                    l3_misses <= l3_misses + 1'b1;
                    state     <= S_BACK;
                end
            end
            S_BACK: begin
                rsp_rdata <= backing_mem[bword];
                rsp_valid <= 1'b1;
                state     <= S_IDLE;
            end
            S_WRITE: begin
                backing_mem[bword] <= q_wdata;
                rsp_rdata <= q_wdata;
                rsp_valid <= 1'b1;
                state     <= S_IDLE;
            end
            default: state <= S_IDLE;
            endcase
        end
    end
endmodule

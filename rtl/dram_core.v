// dram_core.v - modelled DRAM core with a NoC endpoint and local memory.
//
// Clean-room scaled model. A request flit payload is
//   {reply_dst[3:0], body[27:0]}
// where reply_dst = {dst_y[1:0], dst_x[1:0]}. The core writes the request
// payload into the next word of its local memory and sends one response
// flit back to reply_dst with payload {4'hD, body}. One request is
// outstanding at a time.
module dram_core #(
    parameter MEM_AW = 8
) (
    input  wire        clk,
    input  wire        rst,
    // NoC endpoint (router local port)
    input  wire        noc_rx_valid,
    input  wire [37:0] noc_rx_flit,
    output wire        noc_rx_ready,
    output wire        noc_tx_valid,
    output wire [37:0] noc_tx_flit,
    input  wire        noc_tx_ready
);
    reg [31:0] mem [0:(1<<MEM_AW)-1];
    reg [MEM_AW-1:0] wr_ptr;
    reg [31:0] rx_count;
    reg        resp_pending;
    reg [3:0]  resp_dst;
    reg [31:0] resp_payload;

    assign noc_rx_ready = !resp_pending;
    assign noc_tx_valid = resp_pending;
    assign noc_tx_flit  = {1'b1, 1'b1, resp_dst[1:0], resp_dst[3:2], resp_payload};

    always @(posedge clk) begin
        if (rst) begin
            wr_ptr       <= {MEM_AW{1'b0}};
            rx_count     <= 32'd0;
            resp_pending <= 1'b0;
            resp_dst     <= 4'd0;
            resp_payload <= 32'd0;
        end else begin
            if (resp_pending && noc_tx_ready)
                resp_pending <= 1'b0;
            if (noc_rx_valid && noc_rx_ready) begin
                mem[wr_ptr]  <= noc_rx_flit[31:0];
                wr_ptr       <= wr_ptr + 1'b1;
                rx_count     <= rx_count + 1'b1;
                resp_dst     <= noc_rx_flit[31:28];
                resp_payload <= {4'hD, noc_rx_flit[27:0]};
                resp_pending <= 1'b1;
            end
        end
    end
endmodule

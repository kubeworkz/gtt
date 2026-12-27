// noc_router.v - 5-port packet router, XY routing on a 2D torus.
//
// Clean-room replica block for the Tensix-style tile project.
// Verilog-2001, synthesizable.
//
// Flit layout (FLIT_W = DW + 2 + XW + YW):
//   [FLIT_W-1]        head
//   [FLIT_W-2]        tail
//   [DW+YW +: XW]     dst_x
//   [DW    +: YW]     dst_y
//   [DW-1:0]          payload
//
// Port index: 0 = LOCAL, 1 = N (toward y-1), 2 = E (x+1), 3 = S (y+1), 4 = W (x-1).
// Each input port has a DEPTH-entry synchronous FIFO. Every flit carries its own
// destination, so all flits route independently; FIFOs keep head/tail in order
// per input port (wormhole-style forwarding, per-flit XY route).

module noc_router #(
    parameter XW = 2,
    parameter YW = 2,
    parameter DW = 32,
    parameter MX = 2,
    parameter MY = 2,
    parameter DEPTH = 4,
    parameter X = 0,
    parameter Y = 0
) (
    input  wire                        clk,
    input  wire                        rst,
    input  wire [4:0]                  in_valid,
    output wire [4:0]                  in_ready,
    input  wire [5*(DW+2+XW+YW)-1:0]   in_flit,
    output reg  [4:0]                  out_valid,
    input  wire [4:0]                  out_ready,
    output reg  [5*(DW+2+XW+YW)-1:0]   out_flit
);

    localparam FLIT_W = DW + 2 + XW + YW;
    localparam PTR_W  = (DEPTH <= 2) ? 1 : (DEPTH <= 4) ? 2 : (DEPTH <= 8) ? 3 : 4;
    localparam CNT_W  = PTR_W + 1;
    localparam [XW-1:0] OWN_X = X;
    localparam [YW-1:0] OWN_Y = Y;

    reg [FLIT_W-1:0] fifo   [0:5*DEPTH-1];
    reg [PTR_W-1:0]  wr_ptr [0:4];
    reg [PTR_W-1:0]  rd_ptr [0:4];
    reg [CNT_W-1:0]  count  [0:4];
    reg [2:0]        rr_ptr [0:4];

    wire [FLIT_W-1:0] head_flit [0:4];
    wire [2:0]        route     [0:4];
    reg  [4:0]        win_valid;
    reg  [2:0]        win_idx   [0:4];
    reg  [4:0]        pop;

    integer p;
    integer q;
    integer k;
    integer idx;
    integer found;

    // Destination output port for a flit (torus XY).
    function [2:0] route_of;
        input [FLIT_W-1:0] f;
        reg [XW-1:0] dx;
        reg [YW-1:0] dy;
        begin
            dx = f[DW+YW +: XW];
            dy = f[DW    +: YW];
            if (dx != OWN_X)
                route_of = (dx > OWN_X) ? 3'd2 : 3'd4;
            else if (dy != OWN_Y)
                route_of = (dy > OWN_Y) ? 3'd3 : 3'd1;
            else
                route_of = 3'd0;
        end
    endfunction

    genvar gp;
    generate
        for (gp = 0; gp < 5; gp = gp + 1) begin : g_head
            assign head_flit[gp] = fifo[gp*DEPTH + rd_ptr[gp]];
            assign in_ready[gp]  = (count[gp] < DEPTH);
            assign route[gp]     = route_of(head_flit[gp]);
        end
    endgenerate

    // Round-robin output arbitration. Each input FIFO targets one output port.
    always @* begin
        win_valid = 5'b00000;
        for (q = 0; q < 5; q = q + 1)
            win_idx[q] = 3'd0;
        for (q = 0; q < 5; q = q + 1) begin
            found = 0;
            for (k = 1; k <= 5; k = k + 1) begin
                idx = rr_ptr[q] + k;
                if (idx >= 5)
                    idx = idx - 5;
                if (!found && (count[idx] != 0) && (route[idx] == q)) begin
                    found          = 1;
                    win_valid[q]   = 1'b1;
                    win_idx[q]     = idx[2:0];
                end
            end
        end
    end

    // Output flit selection.
    always @* begin
        out_valid = win_valid;
        out_flit  = {(5*FLIT_W){1'b0}};
        for (q = 0; q < 5; q = q + 1) begin
            if (win_valid[q])
                out_flit[q*FLIT_W +: FLIT_W] = head_flit[win_idx[q]];
        end
    end

    // Pop an input FIFO when its head flit is accepted on its output port.
    always @* begin
        pop = 5'b00000;
        for (p = 0; p < 5; p = p + 1) begin
            if ((count[p] != 0) && win_valid[route[p]] &&
                (win_idx[route[p]] == p) && out_ready[route[p]])
                pop[p] = 1'b1;
        end
    end

    integer i;
    always @(posedge clk) begin
        if (rst) begin
            for (i = 0; i < 5; i = i + 1) begin
                wr_ptr[i] <= {PTR_W{1'b0}};
                rd_ptr[i] <= {PTR_W{1'b0}};
                count[i]  <= {CNT_W{1'b0}};
                rr_ptr[i] <= 3'd0;
            end
        end else begin
            for (i = 0; i < 5; i = i + 1) begin
                if (in_valid[i] && in_ready[i]) begin
                    fifo[i*DEPTH + wr_ptr[i]] <= in_flit[i*FLIT_W +: FLIT_W];
                    wr_ptr[i] <= (wr_ptr[i] == DEPTH-1) ? {PTR_W{1'b0}}
                                                        : (wr_ptr[i] + 1'b1);
                end
                if (pop[i]) begin
                    rd_ptr[i] <= (rd_ptr[i] == DEPTH-1) ? {PTR_W{1'b0}}
                                                        : (rd_ptr[i] + 1'b1);
                end
                case ({(in_valid[i] && in_ready[i]), pop[i]})
                    2'b10:   count[i] <= count[i] + 1'b1;
                    2'b01:   count[i] <= count[i] - 1'b1;
                    default: count[i] <= count[i];
                endcase
            end
            for (i = 0; i < 5; i = i + 1) begin
                if (win_valid[i] && out_ready[i])
                    rr_ptr[i] <= win_idx[i];
            end
        end
    end

endmodule

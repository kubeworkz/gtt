// tb_fpu_fp32.v - unpacker format 3 (native fp32) + fpu_matmul fp32 path.
// TILE=4, LANES=2. Loads fp32 A and B tiles from L1 words, unpacks them into
// the 32-bit Src files with unpacker fmt=3, runs the fp32 matrix engine and
// checks Dst against numpy fp32 vectors.
`timescale 1ns/1ps
module tb_fpu_fp32;
    localparam TILE = 4;
    localparam LANES = 2;
    localparam N = TILE * TILE;
    localparam SRC_AW = 4;
    localparam DST_AW = 4;
    localparam L1_AW = 4;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg [31:0] l1a [0:N-1];
    reg [31:0] l1b [0:N-1];
    reg [31:0] exp_c [0:N-1];

    // unpacker A
    reg ua_start = 1'b0;
    wire ua_busy, ua_done, ua_req;
    wire [L1_AW-1:0] ua_addr;
    wire ua_gnt = ua_req;
    reg ua_rvalid = 1'b0;
    reg [31:0] ua_rdata = 32'd0;
    wire ua_wr_en;
    wire [SRC_AW-1:0] ua_wr_idx;
    wire [31:0] ua_wr_data;

    // unpacker B
    reg ub_start = 1'b0;
    wire ub_busy, ub_done, ub_req;
    wire [L1_AW-1:0] ub_addr;
    wire ub_gnt = ub_req;
    reg ub_rvalid = 1'b0;
    reg [31:0] ub_rdata = 32'd0;
    wire ub_wr_en;
    wire [SRC_AW-1:0] ub_wr_idx;
    wire [31:0] ub_wr_data;

    reg [31:0] src_a [0:N-1];
    reg [31:0] src_b [0:N-1];

    always @(posedge clk) begin
        ua_rvalid <= ua_req && ua_gnt;
        ub_rvalid <= ub_req && ub_gnt;
        if (ua_req && ua_gnt) ua_rdata <= l1a[ua_addr];
        if (ub_req && ub_gnt) ub_rdata <= l1b[ub_addr];
        if (ua_wr_en) src_a[ua_wr_idx] <= ua_wr_data;
        if (ub_wr_en) src_b[ub_wr_idx] <= ub_wr_data;
    end

    unpacker #(.TILE(TILE), .L1_AW(L1_AW), .SRC_AW(SRC_AW)) u_unpack_a (
        .clk(clk), .rst(rst), .start(ua_start), .base_addr({L1_AW{1'b0}}),
        .fmt(2'd3), .busy(ua_busy), .done(ua_done),
        .l1_req(ua_req), .l1_addr(ua_addr), .l1_gnt(ua_gnt),
        .l1_rdata(ua_rdata), .l1_rvalid(ua_rvalid),
        .wr_en(ua_wr_en), .wr_idx(ua_wr_idx), .wr_data(ua_wr_data)
    );

    unpacker #(.TILE(TILE), .L1_AW(L1_AW), .SRC_AW(SRC_AW)) u_unpack_b (
        .clk(clk), .rst(rst), .start(ub_start), .base_addr({L1_AW{1'b0}}),
        .fmt(2'd3), .busy(ub_busy), .done(ub_done),
        .l1_req(ub_req), .l1_addr(ub_addr), .l1_gnt(ub_gnt),
        .l1_rdata(ub_rdata), .l1_rvalid(ub_rvalid),
        .wr_en(ub_wr_en), .wr_idx(ub_wr_idx), .wr_data(ub_wr_data)
    );

    // fp32 matrix engine
    reg start = 1'b0;
    wire busy, done;
    wire [LANES*SRC_AW-1:0] sa_idx, sb_idx;
    reg  [LANES*32-1:0] sa_rdata, sb_rdata;
    wire dst_we;
    wire [DST_AW-1:0] dst_widx;
    wire [31:0] dst_wdata;
    reg [31:0] dst [0:N-1];

    integer i, l, errs;
    real got, want, diff;

    always @* begin
        for (l = 0; l < LANES; l = l + 1) begin
            sa_rdata[l*32 +: 32] = src_a[sa_idx[l*SRC_AW +: SRC_AW]];
            sb_rdata[l*32 +: 32] = src_b[sb_idx[l*SRC_AW +: SRC_AW]];
        end
    end

    always @(posedge clk)
        if (dst_we) dst[dst_widx] <= dst_wdata;

    fpu_matmul #(.TILE(TILE), .LANES(LANES), .SRC_AW(SRC_AW), .DST_AW(DST_AW)) u_fpu (
        .clk(clk), .rst(rst), .start(start), .fp32_in(1'b1),
        .busy(busy), .done(done),
        .sa_idx(sa_idx), .sa_rdata(sa_rdata),
        .sb_idx(sb_idx), .sb_rdata(sb_rdata),
        .dst_we(dst_we), .dst_widx(dst_widx), .dst_wdata(dst_wdata)
    );

    function real f2r;
        input [31:0] x;
        begin
            if (x[30:23] == 8'd0) f2r = 0.0;
            else f2r = $bitstoreal({x[31], ({3'd0, x[30:23]} + 11'd896), x[22:0], 29'd0});
        end
    endfunction

    initial begin
        $readmemh("sim/vectors/fpu32_a.hex", l1a);
        $readmemh("sim/vectors/fpu32_b.hex", l1b);
        $readmemh("sim/vectors/fpu32_c.hex", exp_c);
        for (i = 0; i < N; i = i + 1) begin
            src_a[i] = 32'd0; src_b[i] = 32'd0; dst[i] = 32'd0;
        end
        repeat (4) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        @(negedge clk);

        ua_start = 1'b1;
        ub_start = 1'b1;
        @(negedge clk);
        ua_start = 1'b0;
        ub_start = 1'b0;
        while (!(ua_done && ub_done)) @(negedge clk);

        @(negedge clk);
        start = 1'b1;
        @(negedge clk);
        start = 1'b0;
        wait (done == 1'b1);
        @(negedge clk);

        errs = 0;
        for (i = 0; i < N; i = i + 1) begin
            got = f2r(dst[i]);
            want = f2r(exp_c[i]);
            diff = got - want;
            if (diff < 0) diff = -diff;
            if (diff > 1.0e-5 * (want < 0 ? -want : want) + 1.0e-9) begin
                $display("MISMATCH idx %0d: got %08h (%f) want %08h (%f)",
                         i, dst[i], got, exp_c[i], want);
                errs = errs + 1;
            end
        end
        if (errs == 0)
            $display("PASS: tb_fpu_fp32 unpack fmt=3 + fp32 matmul (%0d elements)", N);
        else
            $display("FAIL: tb_fpu_fp32 %0d mismatches", errs);
        $finish;
    end
endmodule

// tb_fpu.v - self-checking testbench for fpu_matmul (TILE=4, LANES=2).
// Runs the bf16 input path and the native fp32 input path.
`timescale 1ns/1ps
module tb_fpu;
    localparam TILE = 4;
    localparam LANES = 2;
    localparam N = TILE * TILE;
    localparam SRC_AW = 4;
    localparam DST_AW = 4;

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg start = 1'b0;
    reg fp32_in = 1'b0;
    wire busy, done;
    wire [LANES*SRC_AW-1:0] sa_idx, sb_idx;
    reg  [LANES*32-1:0] sa_rdata, sb_rdata;
    wire dst_we;
    wire [DST_AW-1:0] dst_widx;
    wire [31:0] dst_wdata;

    reg [31:0] src_a [0:N-1];
    reg [31:0] src_b [0:N-1];
    reg [31:0] dst   [0:N-1];
    reg [31:0] exp_c [0:N-1];
    reg [31:0] mem_a [0:N-1];
    reg [31:0] mem_b [0:N-1];

    integer i, l, errs, total_errs;
    real got, want, diff;

    always #5 clk = ~clk;

    // combinational read ports of the 32-bit register files
    always @* begin
        for (l = 0; l < LANES; l = l + 1) begin
            sa_rdata[l*32 +: 32] = src_a[sa_idx[l*SRC_AW +: SRC_AW]];
            sb_rdata[l*32 +: 32] = src_b[sb_idx[l*SRC_AW +: SRC_AW]];
        end
    end

    always @(posedge clk)
        if (dst_we) dst[dst_widx] <= dst_wdata;

    fpu_matmul #(.TILE(TILE), .LANES(LANES), .SRC_AW(SRC_AW), .DST_AW(DST_AW)) dut (
        .clk(clk), .rst(rst), .start(start), .fp32_in(fp32_in),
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

    task run_matmul;
        input mode;
        begin
            if (mode) begin
                $readmemh("sim/vectors/fpu32_a.hex", mem_a);
                $readmemh("sim/vectors/fpu32_b.hex", mem_b);
                $readmemh("sim/vectors/fpu32_c.hex", exp_c);
                for (i = 0; i < N; i = i + 1) begin
                    src_a[i] = mem_a[i];
                    src_b[i] = mem_b[i];
                end
            end else begin
                $readmemh("sim/vectors/fpu_a.hex", mem_a);
                $readmemh("sim/vectors/fpu_b.hex", mem_b);
                $readmemh("sim/vectors/fpu_c.hex", exp_c);
                for (i = 0; i < N; i = i + 1) begin
                    src_a[i] = {16'd0, mem_a[i][15:0]};
                    src_b[i] = {16'd0, mem_b[i][15:0]};
                end
            end
            fp32_in = mode;
            @(posedge clk);
            start = 1'b1;
            @(posedge clk);
            start = 1'b0;
            wait (done == 1'b1);
            @(posedge clk);

            errs = 0;
            for (i = 0; i < N; i = i + 1) begin
                got = f2r(dst[i]);
                want = f2r(exp_c[i]);
                diff = got - want;
                if (diff < 0) diff = -diff;
                if (diff > 1.0e-5 * (want < 0 ? -want : want) + 1.0e-9) begin
                    $display("MISMATCH %0s idx %0d: got %08h (%f) want %08h (%f)",
                             mode ? "fp32" : "bf16", i, dst[i], got, exp_c[i], want);
                    errs = errs + 1;
                end
            end
            if (errs == 0)
                $display("PASS: tb_fpu %0s path (%0d elements)", mode ? "fp32" : "bf16", N);
            else
                $display("FAIL: tb_fpu %0s path %0d mismatches", mode ? "fp32" : "bf16", errs);
            total_errs = total_errs + errs;
        end
    endtask

    initial begin
        for (i = 0; i < N; i = i + 1) begin
            src_a[i] = 32'd0; src_b[i] = 32'd0; dst[i] = 32'd0;
        end
        total_errs = 0;
        repeat (4) @(posedge clk);
        rst = 1'b0;
        @(posedge clk);
        run_matmul(1'b0);
        run_matmul(1'b1);
        if (total_errs == 0)
            $display("PASS: tb_fpu all checks passed (bf16 and fp32)");
        else
            $display("FAIL: tb_fpu %0d errors", total_errs);
        $finish;
    end
endmodule

// tb_sfpu.v - self-checking testbench for sfpu (TILE=8, LANES=8).
`timescale 1ns/1ps
module tb_sfpu;
    localparam TILE = 8;
    localparam LANES = 8;
    localparam N = TILE * TILE;
    localparam DST_AW = 6;

    reg clk = 1'b0;
    reg rst = 1'b1;
    reg start = 1'b0;
    reg [2:0] op = 3'd0;
    wire busy, done;
    wire [DST_AW-1:0] rbase, wbase;
    wire [LANES*32-1:0] wdata;
    reg  [LANES*32-1:0] rdata;
    wire we;
    reg           v_start = 1'b0;
    reg  [2:0]    v_op = 3'd0;
    reg  [127:0]  v_in = 128'd0;
    wire [127:0]  v_out;
    wire          v_busy, v_done;

    reg [31:0] dst [0:N-1];
    reg [31:0] inp [0:15];
    reg [31:0] exp0 [0:15];
    reg [31:0] exp1 [0:15];
    reg [31:0] exp2 [0:15];
    reg [31:0] exp3 [0:15];
    reg [31:0] exp4 [0:15];
    reg [31:0] exp5 [0:15];
    reg [31:0] exp6 [0:15];

    integer l, i, o, errs;
    real got, want, diff, tol_a, tol_r;

    always #5 clk = ~clk;

    always @* begin
        for (l = 0; l < LANES; l = l + 1)
            rdata[l*32 +: 32] = dst[rbase + l];
    end

    always @(posedge clk) begin
        if (we)
            for (l = 0; l < LANES; l = l + 1)
                dst[wbase + l] <= wdata[l*32 +: 32];
    end

    sfpu #(.TILE(TILE), .LANES(LANES), .DST_AW(DST_AW)) dut (
        .clk(clk), .rst(rst), .start(start), .op(op), .busy(busy), .done(done),
        .rbase(rbase), .rdata(rdata), .we(we), .wbase(wbase), .wdata(wdata),
        .v_start(v_start), .v_op(v_op), .v_in(v_in), .v_out(v_out),
        .v_busy(v_busy), .v_done(v_done)
    );

    function real f2r;
        input [31:0] x;
        begin
            if (x[30:23] == 8'd0) f2r = 0.0;
            else if (x[30:23] == 8'd255) f2r = 0.0;
            else f2r = $bitstoreal({x[31], ({3'd0, x[30:23]} + 11'd896), x[22:0], 29'd0});
        end
    endfunction

    function [31:0] expected;
        input [2:0] which;
        input integer k;
        begin
            case (which)
            3'd0: expected = exp0[k];
            3'd1: expected = exp1[k];
            3'd2: expected = exp2[k];
            3'd3: expected = exp3[k];
            3'd4: expected = exp4[k];
            3'd5: expected = exp5[k];
            default: expected = exp6[k];
            endcase
        end
    endfunction

    task run_op;
        input [2:0] which;
        reg [31:0] e;
        begin
            for (i = 0; i < N; i = i + 1)
                dst[i] = inp[i % 16];
            @(posedge clk);
            op = which;
            start = 1'b1;
            @(posedge clk);
            start = 1'b0;
            wait (done == 1'b1);
            @(posedge clk);
            errs = 0;
            for (i = 0; i < N; i = i + 1) begin
                e = expected(which, i % 16);
                if (e[30:23] == 8'hFF && e[22:0] != 23'd0) begin
                    // expect NaN
                    if (!(dst[i][30:23] == 8'hFF && dst[i][22:0] != 23'd0)) begin
                        $display("op %0d idx %0d: expected NaN, got %08h", which, i, dst[i]);
                        errs = errs + 1;
                    end
                end else begin
                    got = f2r(dst[i]);
                    want = f2r(e);
                    diff = got - want;
                    if (diff < 0) diff = -diff;
                    case (which)
                    3'd1: begin tol_a = 1.0e-3; tol_r = 5.0e-3; end
                    3'd2: begin tol_a = 1.0e-3; tol_r = 2.0e-3; end
                    3'd3: begin tol_a = 2.0e-2; tol_r = 2.0e-2; end
                    3'd4: begin tol_a = 3.0e-2; tol_r = 1.0e-2; end
                    default: begin tol_a = 1.0e-6; tol_r = 1.0e-6; end
                    endcase
                    if (diff > tol_a + tol_r * (want < 0 ? -want : want)) begin
                        $display("op %0d idx %0d: got %08h (%f) want %08h (%f)",
                                 which, i, dst[i], got, e, want);
                        errs = errs + 1;
                    end
                end
            end
            if (errs == 0) $display("PASS: sfpu op %0d", which);
            else           $display("FAIL: sfpu op %0d had %0d mismatches", which, errs);
        end
    endtask

    initial begin
        $readmemh("sim/vectors/sfpu_in.hex", inp);
        $readmemh("sim/vectors/sfpu_exp_0.hex", exp0);
        $readmemh("sim/vectors/sfpu_exp_1.hex", exp1);
        $readmemh("sim/vectors/sfpu_exp_2.hex", exp2);
        $readmemh("sim/vectors/sfpu_exp_3.hex", exp3);
        $readmemh("sim/vectors/sfpu_exp_4.hex", exp4);
        $readmemh("sim/vectors/sfpu_exp_5.hex", exp5);
        $readmemh("sim/vectors/sfpu_exp_6.hex", exp6);
        repeat (4) @(posedge clk);
        rst = 1'b0;
        @(posedge clk);
        for (o = 0; o < 7; o = o + 1)
            run_op(o[2:0]);

        // 128-bit vector path: NEG on 4 fp32 lanes
        @(negedge clk);
        v_in = {32'hC080_0000, 32'h3F00_0000, 32'hC000_0000, 32'h3F80_0000};
        v_op = 3'd5;
        v_start = 1'b1;
        @(negedge clk);
        v_start = 1'b0;
        wait (v_done == 1'b1);
        @(negedge clk);
        if (v_out !== {32'h4080_0000, 32'hBF00_0000, 32'h4000_0000, 32'hBF80_0000})
            $display("FAIL: sfpu 128-bit vector path got %032h", v_out);
        else
            $display("PASS: sfpu 128-bit vector path NEG (4 lanes)");
        $display("DONE: tb_sfpu");
        $finish;
    end
endmodule

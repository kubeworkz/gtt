`timescale 1ns/1ps
// tb_noc_router.v - self-checking testbench for noc_router on a 2x2 torus.
// Router ids: 0=(0,0), 1=(1,0), 2=(0,1), 3=(1,1).

module tb_noc_router;

    localparam XW = 2;
    localparam YW = 2;
    localparam DW = 32;
    localparam MX = 2;
    localparam MY = 2;
    localparam DEPTH = 4;
    localparam FW = DW + 2 + XW + YW;   // 38

    reg clk;
    reg rst;
    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Per-router port bundles (5 ports each).
    wire [4:0]      iv   [0:3];
    wire [5*FW-1:0] ifl  [0:3];
    wire [4:0]      ir   [0:3];
    wire [4:0]      ov   [0:3];
    wire [5*FW-1:0] ofl  [0:3];
    wire [4:0]      ordy [0:3];

    // Testbench drives/reads the LOCAL port (index 0) of each router.
    reg  [3:0]    loc_iv;
    reg  [FW-1:0] loc_flit [0:3];
    reg  [3:0]    loc_ordy;

    genvar gi;
    generate
        for (gi = 0; gi < 4; gi = gi + 1) begin : g_conn
            localparam integer RX = gi % 2;
            localparam integer RY = gi / 2;
            // 2x2 torus: east and west both go to the single neighbour in x.
            localparam integer XE = (gi % 2 == 0) ? (gi + 1) : (gi - 1);
            // 2x2 torus: north and south both go to the single neighbour in y.
            localparam integer YS = (gi < 2) ? (gi + 2) : (gi - 2);

            assign iv[gi][0]          = loc_iv[gi];
            assign ifl[gi][0 +: FW]   = loc_flit[gi];
            assign ordy[gi][0]        = loc_ordy[gi];

            // E out (2) -> neighbour W in (4)
            assign iv[XE][4]               = ov[gi][2];
            assign ifl[XE][4*FW +: FW]     = ofl[gi][2*FW +: FW];
            assign ordy[gi][2]             = ir[XE][4];

            // W out (4) -> neighbour E in (2)  (wrap link)
            assign iv[XE][2]               = ov[gi][4];
            assign ifl[XE][2*FW +: FW]     = ofl[gi][4*FW +: FW];
            assign ordy[gi][4]             = ir[XE][2];

            // S out (3) -> neighbour N in (1)
            assign iv[YS][1]               = ov[gi][3];
            assign ifl[YS][1*FW +: FW]     = ofl[gi][3*FW +: FW];
            assign ordy[gi][3]             = ir[YS][1];

            // N out (1) -> neighbour S in (3)  (wrap link)
            assign iv[YS][3]               = ov[gi][1];
            assign ifl[YS][3*FW +: FW]     = ofl[gi][1*FW +: FW];
            assign ordy[gi][1]             = ir[YS][3];

            noc_router #(
                .XW(XW), .YW(YW), .DW(DW), .MX(MX), .MY(MY),
                .DEPTH(DEPTH), .X(RX), .Y(RY)
            ) u_router (
                .clk(clk),
                .rst(rst),
                .in_valid(iv[gi]),
                .in_ready(ir[gi]),
                .in_flit(ifl[gi]),
                .out_valid(ov[gi]),
                .out_ready(ordy[gi]),
                .out_flit(ofl[gi])
            );
        end
    endgenerate

    // ------------------------------------------------------------------
    // Receive monitor: logs every flit ejected at each LOCAL port.
    // ------------------------------------------------------------------
    integer recv_cnt [0:3];
    reg [FW-1:0] recv_log [0:3][0:255];
    integer m;
    always @(posedge clk) begin
        if (rst) begin
            for (m = 0; m < 4; m = m + 1)
                recv_cnt[m] = 0;
        end else begin
            for (m = 0; m < 4; m = m + 1) begin
                if (ov[m][0] && ordy[m][0]) begin
                    recv_log[m][recv_cnt[m]] = ofl[m][0 +: FW];
                    recv_cnt[m] = recv_cnt[m] + 1;
                end
            end
        end
    end

    // Wrap-link monitors: router 1 (1,0) W out and router 2 (0,1) N out.
    reg saw_wrap_x;
    reg saw_wrap_y;
    always @(posedge clk) begin
        if (rst) begin
            saw_wrap_x <= 1'b0;
            saw_wrap_y <= 1'b0;
        end else begin
            if (ov[1][4] && ordy[1][4]) saw_wrap_x <= 1'b1;
            if (ov[2][1] && ordy[2][1]) saw_wrap_y <= 1'b1;
        end
    end

    function [FW-1:0] mkflit;
        input          head;
        input          tail;
        input [XW-1:0] dx;
        input [YW-1:0] dy;
        input [DW-1:0] payload;
        begin
            mkflit = {head, tail, dx, dy, payload};
        end
    endfunction

    integer errors;

    task check;
        input          cond;
        input [8*64-1:0] msg;
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("FAIL: %0s (t=%0t)", msg, $time);
            end
        end
    endtask

    task check_flit;
        input integer port;
        input integer index;
        input [FW-1:0] expected;
        begin
            if (recv_log[port][index] !== expected) begin
                errors = errors + 1;
                $display("FAIL: port %0d flit %0d got %h expected %h (t=%0t)",
                         port, index, recv_log[port][index], expected, $time);
            end
        end
    endtask

    task idle;
        input integer n;
        integer t;
        begin
            for (t = 0; t < n; t = t + 1)
                @(posedge clk);
        end
    endtask

    // Inject one flit at the LOCAL input of router 'port'.
    task automatic send_flit;
        input integer  port;
        input [FW-1:0] f;
        begin
            @(negedge clk);
            loc_flit[port] = f;
            loc_iv[port]   = 1'b1;
            @(posedge clk);
            while (!ir[port][0])
                @(posedge clk);
            @(negedge clk);
            loc_iv[port] = 1'b0;
        end
    endtask

    task automatic wait_recv;
        input integer port;
        input integer n;
        integer t;
        begin
            t = 0;
            while ((recv_cnt[port] < n) && (t < 20000)) begin
                @(negedge clk);
                t = t + 1;
            end
            if (t >= 20000) begin
                errors = errors + 1;
                $display("FAIL: timeout waiting for %0d flits on port %0d (have %0d) t=%0t",
                         n, port, recv_cnt[port], $time);
            end
        end
    endtask

    reg [FW-1:0] exp;
    reg [FW-1:0] exp5 [0:17];
    integer base0, base1, base2, base3;
    integer pk, fl, cy, seed;

    initial begin
        errors  = 0;
        seed    = 32'h1234_5678;
        rst     = 1'b1;
        loc_iv  = 4'b0000;
        loc_ordy = 4'b1111;
        for (m = 0; m < 4; m = m + 1)
            loc_flit[m] = {FW{1'b0}};

        repeat (4) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        idle(2);

        // --------------------------------------------------------------
        // Test 1: single-flit packet (0,0) -> (1,1)
        // --------------------------------------------------------------
        $display("Test 1: single flit (0,0) -> (1,1)");
        exp = mkflit(1'b1, 1'b1, 2'd1, 2'd1, 32'hA5A55A5A);
        send_flit(0, exp);
        wait_recv(3, 1);
        idle(10);
        check(recv_cnt[3] == 1, "T1 dst (1,1) got exactly 1 flit");
        check(recv_cnt[0] == 0, "T1 no flit at (0,0)");
        check(recv_cnt[1] == 0, "T1 no flit at (1,0)");
        check(recv_cnt[2] == 0, "T1 no flit at (0,1)");
        check_flit(3, 0, exp);

        // --------------------------------------------------------------
        // Test 2: 4-flit packet (0,0) -> (1,0), check head/tail order
        // --------------------------------------------------------------
        $display("Test 2: 4-flit packet (0,0) -> (1,0)");
        base1 = recv_cnt[1];
        for (fl = 0; fl < 4; fl = fl + 1) begin
            exp = mkflit(fl == 0, fl == 3, 2'd1, 2'd0, 32'hC0DE0000 + fl);
            send_flit(0, exp);
        end
        wait_recv(1, base1 + 4);
        idle(10);
        check(recv_cnt[1] == base1 + 4, "T2 dst (1,0) got 4 flits");
        check(recv_cnt[0] == 0, "T2 no flit at (0,0)");
        check(recv_cnt[2] == 0, "T2 no flit at (0,1)");
        check(recv_cnt[3] == 1, "T2 no extra flit at (1,1)");
        for (fl = 0; fl < 4; fl = fl + 1)
            check_flit(1, base1 + fl, mkflit(fl == 0, fl == 3, 2'd1, 2'd0, 32'hC0DE0000 + fl));

        // --------------------------------------------------------------
        // Test 3: torus wrap paths
        // --------------------------------------------------------------
        $display("Test 3: torus wrap paths");
        base0 = recv_cnt[0];
        exp = mkflit(1'b1, 1'b1, 2'd0, 2'd0, 32'h11111111);
        send_flit(1, exp);                       // (1,0) -> (0,0) via W wrap
        wait_recv(0, base0 + 1);
        idle(10);
        check(saw_wrap_x == 1'b1, "T3a (1,0)->(0,0) used W wrap link");
        check(recv_cnt[0] == base0 + 1, "T3a arrived at (0,0)");
        check_flit(0, base0, exp);

        base0 = recv_cnt[0];
        exp = mkflit(1'b1, 1'b1, 2'd0, 2'd0, 32'h22222222);
        send_flit(2, exp);                       // (0,1) -> (0,0) via N wrap
        wait_recv(0, base0 + 1);
        idle(10);
        check(saw_wrap_y == 1'b1, "T3b (0,1)->(0,0) used N wrap link");
        check(recv_cnt[0] == base0 + 1, "T3b arrived at (0,0)");
        check_flit(0, base0, exp);

        // --------------------------------------------------------------
        // Test 4: two packets injected at the same time
        // --------------------------------------------------------------
        $display("Test 4: simultaneous inject at two LOCAL ports");
        base0 = recv_cnt[0];
        base3 = recv_cnt[3];
        fork
            send_flit(0, mkflit(1'b1, 1'b1, 2'd1, 2'd1, 32'hAAAA5555));
            send_flit(3, mkflit(1'b1, 1'b1, 2'd0, 2'd0, 32'h5555AAAA));
        join
        wait_recv(3, base3 + 1);
        wait_recv(0, base0 + 1);
        idle(10);
        check(recv_cnt[3] == base3 + 1, "T4a arrived at (1,1)");
        check(recv_cnt[0] == base0 + 1, "T4b arrived at (0,0)");
        check_flit(3, base3, mkflit(1'b1, 1'b1, 2'd1, 2'd1, 32'hAAAA5555));
        check_flit(0, base0, mkflit(1'b1, 1'b1, 2'd0, 2'd0, 32'h5555AAAA));

        // --------------------------------------------------------------
        // Test 5: random backpressure, 6 packets x 3 flits (0,0) -> (1,1)
        // --------------------------------------------------------------
        $display("Test 5: random backpressure, 6 packets x 3 flits");
        base0 = recv_cnt[0];
        base1 = recv_cnt[1];
        base2 = recv_cnt[2];
        base3 = recv_cnt[3];
        for (pk = 0; pk < 6; pk = pk + 1) begin
            for (fl = 0; fl < 3; fl = fl + 1)
                exp5[pk*3 + fl] = mkflit(fl == 0, fl == 2, 2'd1, 2'd1,
                                         32'hB0000000 + (pk << 8) + fl);
        end
        fork
            begin : sender_blk
                integer p_, f_;
                for (p_ = 0; p_ < 6; p_ = p_ + 1)
                    for (f_ = 0; f_ < 3; f_ = f_ + 1)
                        send_flit(0, exp5[p_*3 + f_]);
            end
            begin : backpressure_blk
                for (cy = 0; cy < 400; cy = cy + 1) begin
                    @(negedge clk);
                    loc_ordy = $random(seed);
                end
                loc_ordy = 4'b1111;
            end
        join
        loc_ordy = 4'b1111;
        wait_recv(3, base3 + 18);
        idle(20);
        check(recv_cnt[3] == base3 + 18, "T5 all 18 flits arrived at (1,1)");
        check(recv_cnt[0] == base0, "T5 no flit at (0,0)");
        check(recv_cnt[1] == base1, "T5 no flit at (1,0)");
        check(recv_cnt[2] == base2, "T5 no flit at (0,1)");
        for (fl = 0; fl < 18; fl = fl + 1)
            check_flit(3, base3 + fl, exp5[fl]);

        idle(5);
        if (errors == 0)
            $display("PASS: all noc_router tests passed");
        else
            $display("FAIL: %0d errors", errors);
        $finish;
    end

endmodule

// tb_gt2n_tile_smoke.v - self-checking simulation for gt2n_tile_smoke.
//
// 2 nm PLACEHOLDER DATA -- GT2N-derived prototype; NOT valid for sign-off,
// tape-out, or fabrication.
//
// Checks:
// 1. Reset clears the output and returns the state machine to idle.
// 2. A write request updates all five SRAM macro models with the expected data.
// 3. A read request after the write produces the expected accumulated output.
// 4. A second reset clears the output while the clock is idle.
`timescale 1ns/1ps
module tb_gt2n_tile_smoke;
    localparam [1:0] ST_IDLE  = 2'd0;
    localparam [1:0] ST_WRITE = 2'd1;
    localparam [1:0] ST_READ  = 2'd2;
    localparam [31:0] W = 32'hA5A5_5A5A;
    localparam [15:0] W16 = W[15:0] ^ 16'h0002;
    localparam [31:0] W32 = W ^ 32'h0000_0002;

    reg         clk = 1'b0;
    reg         rst_n;
    reg         en;
    reg         we;
    reg  [9:0]  addr;
    reg  [31:0] wdata;
    wire [31:0] rdata;

    integer errors;
    integer i;

    always #5 clk = ~clk;

    gt2n_tile_smoke dut (
        .clk   (clk),
        .rst_n (rst_n),
        .en    (en),
        .we    (we),
        .addr  (addr),
        .wdata (wdata),
        .rdata (rdata)
    );

    task check32;
        input [31:0] got;
        input [31:0] want;
        input [8*64-1:0] label;
        begin
            if (got !== want) begin
                $display("FAIL %0s: got %h want %h", label, got, want);
                errors = errors + 1;
            end
        end
    endtask

    task check_state;
        input [1:0] want;
        input [8*64-1:0] label;
        begin
            if (dut.state !== want) begin
                $display("FAIL %0s: state %b want %b", label, dut.state, want);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        rst_n = 1'b0;
        en = 1'b0;
        we = 1'b0;
        addr = 10'd0;
        wdata = 32'd0;

        // Clear behavioral macro memory arrays for deterministic simulation.
        for (i = 0; i < 1024; i = i + 1)
            dut.u_l1.mem[i] = 32'd0;
        for (i = 0; i < 512; i = i + 1)
            dut.u_im.mem[i] = 32'd0;
        for (i = 0; i < 64; i = i + 1) begin
            dut.u_src_a.mem[i] = 16'd0;
            dut.u_src_b.mem[i] = 16'd0;
            dut.u_dst.mem[i] = 32'd0;
        end
        dut.u_l1.rdata = 32'd0;
        dut.u_im.rdata = 32'd0;

        // Reset check while rst_n is low.
        #2;
        check_state(ST_IDLE, "reset state");
        check32(rdata, 32'd0, "reset rdata");
        repeat (2) @(posedge clk);
        #1;
        check_state(ST_IDLE, "held reset state");
        check32(rdata, 32'd0, "held reset rdata");

        // Release reset and wait in idle.
        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);
        #1;
        check_state(ST_IDLE, "idle state");
        check32(rdata, 32'd0, "idle rdata");

        // Write transaction: addr = 2, data = W.
        @(negedge clk);
        en = 1'b1;
        we = 1'b1;
        addr = 10'd2;
        wdata = W;
        @(posedge clk);
        #1;
        check_state(ST_WRITE, "write capture state");
        @(negedge clk);
        en = 1'b0;
        we = 1'b0;
        addr = 10'd0;
        wdata = 32'd0;
        @(posedge clk);
        #1;
        check_state(ST_READ, "write state");
        check32(dut.u_l1.mem[2], W, "write u_l1");
        check32(dut.u_im.mem[2], W, "write u_im");
        check32({16'd0, dut.u_src_a.mem[2]}, {16'd0, W16}, "write u_src_a");
        check32({16'd0, dut.u_src_b.mem[2]}, {16'd0, W16}, "write u_src_b");
        check32(dut.u_dst.mem[2], W32, "write u_dst");
        @(posedge clk);
        #1;
        check_state(ST_IDLE, "write complete state");
        check32(rdata, 32'd0, "write transaction rdata");

        // Read transaction at addr = 2. The SRAM read ports use raddr = 2,
        // which matches the written address in u_src_a and u_dst.
        @(negedge clk);
        en = 1'b1;
        we = 1'b0;
        addr = 10'd2;
        wdata = 32'd0;
        @(posedge clk);
        #1;
        check_state(ST_READ, "read capture state");
        @(negedge clk);
        en = 1'b0;
        addr = 10'd0;
        @(posedge clk);
        #1;
        check_state(ST_IDLE, "read complete state");
        check32(rdata, 32'hA5A5_0000, "read rdata");

        // Second reset check: async reset clears the accumulated output.
        #2;
        rst_n = 1'b0;
        #1;
        check_state(ST_IDLE, "second reset state");
        check32(rdata, 32'd0, "second reset rdata");

        if (errors == 0) begin
            $display("PASS tb_gt2n_tile_smoke: reset, write, read");
            $finish;
        end else begin
            $display("FAIL tb_gt2n_tile_smoke: %0d errors", errors);
            $fatal(1);
        end
    end
endmodule

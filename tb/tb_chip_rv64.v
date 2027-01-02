// tb_chip_rv64.v - chip grid hosts with the RV64 core attached.
//
// Uses the 2x2 tile chip grid (4x4 cells, 2 hosts at (3,1) and (3,2)).
// host_core_run selects rv64_core on both hosts. Both hosts run
// firmware/rv64_host_prog.hex through their own L1I/L1D/L2/L3 cache
// hierarchy.
// Checks on both hosts:
//   - the core halts and register results are correct
//   - backing memory holds the stored data words
//   - instruction fetch and data accesses use L1I/L1D/L2/L3 (hits/misses)
// The tile cores run the idle firmware so they take no actions.
`timescale 1ns/1ps
module tb_chip_rv64;
    localparam TILE = 8;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 8;
    localparam GRID_X = 2;
    localparam GRID_Y = 2;
    localparam XW = 4;
    localparam YW = 4;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg  [1:0]      host_req_valid;
    wire [1:0]      host_req_ready;
    reg  [1:0]      host_req_ifetch;
    reg  [1:0]      host_req_we;
    reg  [127:0]    host_req_addr;
    reg  [127:0]    host_req_wdata;
    wire [1:0]      host_rsp_valid;
    wire [127:0]    host_rsp_rdata;
    reg  [1:0]      host_noc_tx_valid;
    wire [1:0]      host_noc_tx_ready;
    reg  [15:0]     host_noc_tx_dst;
    reg  [63:0]     host_noc_tx_payload;
    reg  [1:0]      host_noc_tx_last;

    chip_top #(
        .TILE(TILE), .FPU_LANES(FPU_LANES), .SFPU_LANES(SFPU_LANES),
        .L1_AW(12), .BANK_AW(10), .MEM_MACRO(0),
        .GRID_X(GRID_X), .GRID_Y(GRID_Y), .XW(XW), .YW(YW)
    ) dut (
        .clk(clk), .rst(rst),
        .host_req_valid(host_req_valid), .host_req_ready(host_req_ready),
        .host_req_ifetch(host_req_ifetch), .host_req_we(host_req_we),
        .host_req_addr(host_req_addr), .host_req_wdata(host_req_wdata),
        .host_rsp_valid(host_rsp_valid), .host_rsp_rdata(host_rsp_rdata),
        .host_noc_tx_valid(host_noc_tx_valid),
        .host_noc_tx_ready(host_noc_tx_ready),
        .host_noc_tx_dst(host_noc_tx_dst),
        .host_noc_tx_payload(host_noc_tx_payload),
        .host_noc_tx_last(host_noc_tx_last),
        .host_core_run(2'b11)
    );

    wire halted0 = dut.g_row[1].g_col[3].g_node.g_host.u_core.halted;
    wire halted1 = dut.g_row[2].g_col[3].g_node.g_host.u_core.halted;

    // Load the idle firmware into all 4 tiles (5 cores each).
    genvar gy, gx, gc;
    generate
        for (gy = 1; gy <= GRID_Y; gy = gy + 1) begin : g_idle_y
            for (gx = 1; gx <= GRID_X; gx = gx + 1) begin : g_idle_x
                for (gc = 0; gc < 5; gc = gc + 1) begin : g_idle_c
                    initial $readmemh("firmware/chip_idle.hex",
                        dut.g_row[gy].g_col[gx].g_tile.u_tile.g_core[gc].u_core.u_imem.mem);
                end
            end
        end
    endgenerate

    integer errors;
    integer timeout;
    integer h;

    task check_reg;
        input integer hi;
        input [4:0]   r;
        input [63:0]  want;
        reg [63:0] got;
        begin
            if (hi == 0)
                got = dut.g_row[1].g_col[3].g_node.g_host.u_core.regs[r];
            else
                got = dut.g_row[2].g_col[3].g_node.g_host.u_core.regs[r];
            if (got !== want) begin
                errors = errors + 1;
                $display("FAIL: host%0d x%0d = %h want %h", hi, r, got, want);
            end
        end
    endtask

    initial begin
        errors = 0;

        host_req_valid = 2'b00;
        host_req_ifetch = 2'b00;
        host_req_we = 2'b00;
        host_req_addr = 128'd0;
        host_req_wdata = 128'd0;
        host_noc_tx_valid = 2'b00;
        host_noc_tx_dst = 16'd0;
        host_noc_tx_payload = 64'd0;
        host_noc_tx_last = 2'b00;

        // Preload the same RV64 program into both host backing memories and
        // zero the two data words.
        $readmemh("firmware/rv64_host_prog.hex",
                  dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem);
        $readmemh("firmware/rv64_host_prog.hex",
                  dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem);
        dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[64] = 64'd0;
        dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[65] = 64'd0;
        dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[64] = 64'd0;
        dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[65] = 64'd0;

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        timeout = 0;
        while (!(halted0 && halted1) && (timeout < 40000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!(halted0 && halted1)) begin
            errors = errors + 1;
            $display("FAIL: rv64 chip hosts timeout after %0d cycles halted=%b%b",
                     timeout, halted1, halted0);
        end else begin
            $display("PASS: both rv64 chip hosts halted after %0d cycles", timeout);
        end

        for (h = 0; h < 2; h = h + 1) begin
            check_reg(h, 5'd3,  64'd8);
            check_reg(h, 5'd6,  64'd13);
            check_reg(h, 5'd9,  64'd4);
            check_reg(h, 5'd12, 64'h080D);
            check_reg(h, 5'd14, 64'd291);
            check_reg(h, 5'd20, 64'd1);
            check_reg(h, 5'd21, 64'd104);
        end
        if (errors == 0)
            $display("PASS: both chip hosts have the expected rv64 register results");

        begin : chk_hosts
            integer e;
            reg [63:0] d64, d65;
            reg [31:0] l1i_h, l1i_m, l1d_h, l1d_m, l2_h, l2_m, l3_m;
            e = errors;
            for (h = 0; h < 2; h = h + 1) begin
                if (h == 0) begin
                    d64 = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[64];
                    d65 = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[65];
                    l1i_h = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_hits;
                    l1i_m = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_misses;
                    l1d_h = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_hits;
                    l1d_m = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_misses;
                    l2_h  = dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_hits;
                    l2_m  = dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_misses;
                    l3_m  = dut.g_row[1].g_col[3].g_node.g_host.u_host.l3_misses;
                end else begin
                    d64 = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[64];
                    d65 = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[65];
                    l1i_h = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1i_hits;
                    l1i_m = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1i_misses;
                    l1d_h = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1d_hits;
                    l1d_m = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1d_misses;
                    l2_h  = dut.g_row[2].g_col[3].g_node.g_host.u_host.l2_hits;
                    l2_m  = dut.g_row[2].g_col[3].g_node.g_host.u_host.l2_misses;
                    l3_m  = dut.g_row[2].g_col[3].g_node.g_host.u_host.l3_misses;
                end
                if ((d64 !== 64'h080D) || (d65 !== 64'd4)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d backing data[64]=%h data[65]=%h want 080d / 4",
                             h, d64, d65);
                end
                if ((l1i_h == 0) || (l1i_m == 0) || (l2_h == 0) || (l2_m == 0) ||
                    (l1d_h == 0) || (l1d_m == 0) || (l3_m == 0)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d cache counters l1i %0d/%0d l2 %0d/%0d l3 %0d/%0d l1d %0d/%0d",
                             h, l1i_h, l1i_m, l2_h, l2_m, 32'd0, l3_m, l1d_h, l1d_m);
                end else begin
                    $display("PASS: host%0d rv64 execution through L1I/L1D/L2/L3 (l1i %0d/%0d l2 %0d/%0d l3 %0d/%0d l1d %0d/%0d)",
                             h, l1i_h, l1i_m, l2_h, l2_m, 32'd0, l3_m, l1d_h, l1d_m);
                end
            end
            if (errors == e)
                $display("PASS: both chip hosts stored data and used the cache hierarchy");
        end

        if (errors == 0)
            $display("PASS: tb_chip_rv64 all checks passed (%0d cycles after reset, 2 rv64 hosts)",
                     timeout);
        else
            $display("FAIL: tb_chip_rv64 %0d errors", errors);
        $finish;
    end
endmodule

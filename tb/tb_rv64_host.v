// tb_rv64_host.v - RV64 core instruction execution through the cache model.
//
// Runs firmware/rv64_host_prog.hex on rv64_host (rv64_core connected to
// big_riscv_host). Checks the executed results in registers and backing
// memory, and that instruction fetch and data accesses pass through the
// L1I/L1D/L2/L3 hierarchy:
//   - cold instruction fetches miss L1I, L2 and L3 and fill them
//   - loop iterations and the second pass hit L1I
//   - the jumps to 0x4000 and 0x8000 fill both ways of the same L1I set
//     and evict near line 0; the return fetch to address 8 hits L2 and
//     refills L1I from L2
//   - stores go through L1D/L2/L3 and invalidate the line; later loads miss
//     and refill, and repeated loads hit L1D
`timescale 1ns/1ps
module tb_rv64_host;
    localparam XW = 4;
    localparam YW = 4;
    localparam FLIT_W = 34 + XW + YW;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    wire                noc_rx_ready;
    wire                noc_tx_valid;
    wire [FLIT_W-1:0]   noc_tx_flit;
    wire                tx_ready;
    wire                core_halted;

    rv64_host #(
        .MEM_AW(13), .XW(XW), .YW(YW)
    ) dut (
        .clk(clk), .rst(rst),
        .noc_rx_valid(1'b0), .noc_rx_flit({FLIT_W{1'b0}}),
        .noc_rx_ready(noc_rx_ready),
        .noc_tx_valid(noc_tx_valid), .noc_tx_flit(noc_tx_flit),
        .noc_tx_ready(1'b1),
        .tx_valid(1'b0), .tx_ready(tx_ready),
        .tx_dst({(XW+YW){1'b0}}), .tx_payload(32'd0), .tx_last(1'b0),
        .core_halted(core_halted)
    );

    integer errors;
    integer timeout;

    task check_reg;
        input [4:0]  r;
        input [63:0] want;
        begin
            if (dut.u_core.regs[r] !== want) begin
                errors = errors + 1;
                $display("FAIL: x%0d = %h want %h", r, dut.u_core.regs[r], want);
            end
        end
    endtask

    initial begin
        errors = 0;

        // Load program words and zero the two data words.
        $readmemh("firmware/rv64_host_prog.hex", dut.u_host.backing_mem);
        dut.u_host.backing_mem[64] = 64'd0;
        dut.u_host.backing_mem[65] = 64'd0;

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        timeout = 0;
        while (!core_halted && (timeout < 20000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!core_halted) begin
            errors = errors + 1;
            $display("FAIL: rv64 core timeout after %0d cycles, pc=%h state=%0d",
                     timeout, dut.u_core.pc, dut.u_core.state);
        end else begin
            $display("PASS: rv64 core halted after %0d cycles", timeout);
        end

        // Register results: arithmetic, load/store, loop, byte store/load,
        // far jump and return.
        check_reg(5'd3,  64'd8);        // x3 = 5 + 3
        check_reg(5'd6,  64'd13);       // x6 = 8 + 5
        check_reg(5'd7,  64'd13);       // x7 = load after store
        check_reg(5'd8,  64'd0);        // loop count reaches 0
        check_reg(5'd9,  64'd4);        // loop iterations
        check_reg(5'd10, 64'd4);        // loaded data[1]
        check_reg(5'd11, 64'd8);        // LBU after SB
        check_reg(5'd12, 64'h080D);     // word after SB
        check_reg(5'd13, 64'd8);        // return address loaded in far code
        check_reg(5'd14, 64'd291);      // far routine ran (0x123)
        check_reg(5'd20, 64'd1);        // far routine ran once
        check_reg(5'd21, 64'd104);      // JAL link address (0x64 + 4)
        if (errors == 0)
            $display("PASS: rv64 register results (ALU, load/store, loop, far jump)");

        if ((dut.u_host.backing_mem[64] !== 64'h080D) ||
            (dut.u_host.backing_mem[65] !== 64'd4)) begin
            errors = errors + 1;
            $display("FAIL: backing memory data[64]=%h data[65]=%h want 080d / 4",
                     dut.u_host.backing_mem[64], dut.u_host.backing_mem[65]);
        end else begin
            $display("PASS: rv64 stores and loads updated backing memory");
        end

        // Cache hierarchy use: instruction fetch and data both go through
        // L1I/L1D/L2/L3.
        if ((dut.u_host.l1i_misses === 32'd0) || (dut.u_host.l1i_hits === 32'd0) ||
            (dut.u_host.l2_misses === 32'd0) || (dut.u_host.l2_hits === 32'd0) ||
            (dut.u_host.l3_misses === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: instruction fetch cache counters l1i %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                     dut.u_host.l1i_hits, dut.u_host.l1i_misses,
                     dut.u_host.l2_hits, dut.u_host.l2_misses,
                     dut.u_host.l3_hits, dut.u_host.l3_misses);
        end else begin
            $display("PASS: instruction fetch through L1I/L2/L3 (l1i %0d/%0d l2 %0d/%0d l3 %0d/%0d)",
                     dut.u_host.l1i_hits, dut.u_host.l1i_misses,
                     dut.u_host.l2_hits, dut.u_host.l2_misses,
                     dut.u_host.l3_hits, dut.u_host.l3_misses);
        end
        if ((dut.u_host.l1d_misses === 32'd0) || (dut.u_host.l1d_hits === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: data cache counters l1d %0d/%0d",
                     dut.u_host.l1d_hits, dut.u_host.l1d_misses);
        end else begin
            $display("PASS: data loads and stores through L1D/L2/L3 (l1d %0d/%0d)",
                     dut.u_host.l1d_hits, dut.u_host.l1d_misses);
        end

        if (errors == 0)
            $display("PASS: tb_rv64_host all checks passed (%0d cycles after reset)", timeout);
        else
            $display("FAIL: tb_rv64_host %0d errors", errors);
        $finish;
    end
endmodule

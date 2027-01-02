// tb_chip_grx930_phase2.v - chip grid hosts running grx930 phase2 firmware.
//
// Uses the 2x2 tile chip grid (4x4 cells, 2 hosts at (3,1) and (3,2)).
// host_core_run selects rv64_core on both hosts. Both hosts run the
// unchanged grx930 C930 four-core suite phase-2 image
// firmware/grx930_phase2_fw.hex through their own L1I/L1D/L2/L3 cache
// hierarchy.
//
// The test uses the same host memory map as the phase-1 test:
// HOST_MEM_AW=14 and HOST_SOC_MAP=1, which maps the 64 KiB page at
// 0x4000_0000 to 0x0001_0000 in host backing memory and leaves low memory
// unchanged. The phase-2 image works in low memory with clean zeroed RAM,
// reads four result arrays, writes four mask/count pairs at 0x300..0x31F,
// stores 0xDEADBEEF at 0xB300, and then loops at PC 0x1B8.
// The tile cores run the idle firmware so they take no actions.
`timescale 1ns/1ps
module tb_chip_grx930_phase2;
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
        .GRID_X(GRID_X), .GRID_Y(GRID_Y),
        .HOST_MEM_AW(14), .HOST_SOC_MAP(1), .XW(XW), .YW(YW)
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

    wire done0 = (dut.g_row[1].g_col[3].g_node.g_host.u_core.pc == 64'h1b8);
    wire done1 = (dut.g_row[2].g_col[3].g_node.g_host.u_core.pc == 64'h1b8);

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

    // Phase-2 image is 111 lines of four little-endian bytes. Pack pairs of
    // 32-bit instructions into 64-bit host memory words.
    reg [63:0] image [0:63];
    integer i;
    integer fd;
    integer rc;
    integer n;
    reg [7:0] b0, b1, b2, b3;
    reg [31:0] insn;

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

        for (i = 0; i < 64; i = i + 1)
            image[i] = 64'd0;
        fd = $fopen("firmware/grx930_phase2_fw.hex", "r");
        if (fd == 0) begin
            errors = errors + 1;
            $display("FAIL: cannot open firmware/grx930_phase2_fw.hex");
            $finish;
        end
        n = 0;
        while (!$feof(fd)) begin
            rc = $fscanf(fd, "%h %h %h %h", b0, b1, b2, b3);
            if (rc == 4) begin
                insn = {b3, b2, b1, b0};
                if ((n & 1) == 0)
                    image[n >> 1] = {32'd0, insn};
                else
                    image[n >> 1] = {insn, image[n >> 1][31:0]};
                n = n + 1;
            end
        end
        $fclose(fd);
        if (n != 111) begin
            errors = errors + 1;
            $display("FAIL: phase2 image has %0d instructions, want 111", n);
        end

        // Start with clean zeroed host memory, then copy the firmware.
        for (i = 0; i < (1 << 14); i = i + 1) begin
            dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[i] = 64'd0;
            dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[i] = 64'd0;
        end
        for (i = 0; i < 56; i = i + 1) begin
            dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[i] = image[i];
            dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[i] = image[i];
        end

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        timeout = 0;
        while (!(done0 && done1) && (timeout < 60000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!(done0 && done1)) begin
            errors = errors + 1;
            $display("FAIL: grx930 phase2 timeout after %0d cycles done=%b%b",
                     timeout, done1, done0);
        end else begin
            $display("PASS: both grx930 phase2 chip hosts reached the idle loop after %0d cycles", timeout);
        end

        for (h = 0; h < 2; h = h + 1) begin
            check_reg(h, 5'd10, 64'h0000000000000318);
            check_reg(h, 5'd11, 64'h000000000000b260);
            check_reg(h, 5'd12, 64'd12);
            check_reg(h, 5'd13, 64'd2);
            check_reg(h, 5'd14, 64'h0000000041000000);
            check_reg(h, 5'd15, 64'h000000000000b300);
            check_reg(h, 5'd16, 64'hffffffffdeadbeef);
            check_reg(h, 5'd20, 64'd2);
            check_reg(h, 5'd21, 64'd12);
            check_reg(h, 5'd22, 64'd12);
            check_reg(h, 5'd23, 64'd0);
            check_reg(h, 5'd24, 64'd0);
            check_reg(h, 5'd25, 64'd24);
        end
        if (errors == 0)
            $display("PASS: both chip hosts have the expected phase2 register results");

        begin : chk_hosts
            integer e;
            reg [63:0] code0, cmd0, m0, m1, m2, m3, status;
            reg [63:0] l1i_h, l1i_m, l1d_h, l1d_m, l2_m, l3_m;
            e = errors;
            for (h = 0; h < 2; h = h + 1) begin
                if (h == 0) begin
                    code0 = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[0];
                    cmd0  = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[8192];
                    m0    = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[96];
                    m1    = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[97];
                    m2    = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[98];
                    m3    = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[99];
                    status = dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[5728];
                    l1i_h = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_hits;
                    l1i_m = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_misses;
                    l1d_h = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_hits;
                    l1d_m = dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_misses;
                    l2_m  = dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_misses;
                    l3_m  = dut.g_row[1].g_col[3].g_node.g_host.u_host.l3_misses;
                end else begin
                    code0 = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[0];
                    cmd0  = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[8192];
                    m0    = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[96];
                    m1    = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[97];
                    m2    = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[98];
                    m3    = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[99];
                    status = dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[5728];
                    l1i_h = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1i_hits;
                    l1i_m = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1i_misses;
                    l1d_h = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1d_hits;
                    l1d_m = dut.g_row[2].g_col[3].g_node.g_host.u_host.l1d_misses;
                    l2_m  = dut.g_row[2].g_col[3].g_node.g_host.u_host.l2_misses;
                    l3_m  = dut.g_row[2].g_col[3].g_node.g_host.u_host.l3_misses;
                end
                if (code0 !== 64'hc005051300009537) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d low code word 0 = %h, mapped window overlapped code", h, code0);
                end
                if (cmd0 !== 64'd0) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d mapped SoC page changed: word 0 = %h", h, cmd0);
                end
                if ((m0 !== 64'h00000015001fffff) ||
                    (m1 !== 64'h0000000c00000000) ||
                    (m2 !== 64'h0000000f00000000) ||
                    (m3 !== 64'h0000001800000000)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d result words %h %h %h %h", h, m0, m1, m2, m3);
                end
                if (status !== 64'h00000000deadbeef) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d status word = %h want 00000000deadbeef", h, status);
                end
                if ((l1i_h == 0) || (l1i_m == 0) || (l1d_h == 0) || (l1d_m == 0) ||
                    (l2_m == 0) || (l3_m == 0)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d cache counters l1i %0d/%0d l1d %0d/%0d l2 miss %0d l3 miss %0d",
                             h, l1i_h, l1i_m, l1d_h, l1d_m, l2_m, l3_m);
                end else begin
                    $display("PASS: host%0d grx930 phase2 through L1I/L1D/L2/L3 (l1i %0d/%0d l1d %0d/%0d l2 miss %0d l3 miss %0d)",
                             h, l1i_h, l1i_m, l1d_h, l1d_m, l2_m, l3_m);
                end
            end
            if (errors == e)
                $display("PASS: both chip hosts ran phase2 firmware through the host caches with the mapped SoC page");
        end

        if (errors == 0)
            $display("PASS: tb_chip_grx930_phase2 all checks passed (%0d cycles after reset, 2 rv64 hosts)",
                     timeout);
        else
            $display("FAIL: tb_chip_grx930_phase2 %0d errors", errors);
        $finish;
    end
endmodule

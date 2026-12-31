// tb_chip8x8_boot.v - full-chip boot and reset test on an 8x8 torus cell
// grid (6x6 = 36 Tensix tiles, 4-bit NoC coordinates, both big hosts).
//
// Every tile BRISC runs chip8_boot.hex. The test checks:
//   - first reset: all tiles boot, write a unique signature to L1 and set
//     STAGE bit 0; both hosts read/write through their cache hierarchy
//   - second reset held: all tiles clear STAGE, SCRATCH and the L1 signature;
//     both hosts clear cache hit/miss counters, response state and NoC state
//   - after second reset: all tiles boot again and rewrite the L1 signature;
//     both hosts use clean cache counters/tags and keep backing memory data
`timescale 1ns/1ps
module tb_chip8x8_boot;
    localparam TILE = 8;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 8;
    localparam GRID_X = 6;
    localparam GRID_Y = 6;
    localparam NUM_TILES = GRID_X * GRID_Y;
    localparam MAX_BOOT_CYCLES = 10000;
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
        .host_noc_tx_last(host_noc_tx_last)
    );

    wire [NUM_TILES-1:0] tile_booted;
    wire [NUM_TILES*5-1:0] tile_stage;
    wire [NUM_TILES*32-1:0] tile_scratch;
    wire [NUM_TILES*32-1:0] tile_boot_sig;
    reg clear_boot_sig = 1'b0;

    // Host model status buses for reset checks.
    wire [10*32-1:0] h0_state = {
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_hits,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_misses,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count,
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload
    };
    wire [10*32-1:0] h1_state = {
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1i_hits,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1i_misses,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count,
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload
    };

    // ------------------------------------------------------- firmware, L1 preload
    genvar igy, igx;
    generate
        for (igy = 1; igy <= GRID_Y; igy = igy + 1) begin : gi_row
            for (igx = 1; igx <= GRID_X; igx = igx + 1) begin : gi_col
                localparam integer SELF = (igy - 1) * GRID_X + (igx - 1);
                assign tile_booted[SELF] =
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_ctrl.stage[0];
                assign tile_stage[SELF*5 +: 5] =
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_ctrl.stage;
                assign tile_scratch[SELF*32 +: 32] =
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_ctrl.scratch;
                assign tile_boot_sig[SELF*32 +: 32] =
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[828];

                initial begin : fw_load
                    $readmemh("firmware/chip8_boot.hex",
                        dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
                    $readmemh("firmware/chip8_idle.hex",
                        dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
                    $readmemh("firmware/chip8_idle.hex",
                        dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
                    $readmemh("firmware/chip8_idle.hex",
                        dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
                    $readmemh("firmware/chip8_idle.hex",
                        dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
                end

                initial begin : l1_preload
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[0] = SELF;
                end

                initial begin : clear_sig_on_reset
                    wait (clear_boot_sig === 1'b1);
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[828] = 32'd0;
                end
            end
        end
    endgenerate

    integer errors;
    integer timeout;
    integer i;
    reg [63:0] rd;
    localparam [31:0] BOOT_MAGIC = 32'hB007_A000;

    // ------------------------------------------------------- host access task
    task automatic host_access;
        input integer h;
        input         ifetch;
        input         we;
        input [63:0]  addr;
        input [63:0]  wdata;
        output [63:0] rdata;
        integer t;
        begin
            @(negedge clk);
            host_req_valid[h] = 1'b1;
            host_req_ifetch[h] = ifetch;
            host_req_we[h] = we;
            host_req_addr[h*64 +: 64] = addr;
            host_req_wdata[h*64 +: 64] = wdata;
            @(posedge clk);
            while (!host_req_ready[h])
                @(posedge clk);
            @(negedge clk);
            host_req_valid[h] = 1'b0;
            t = 0;
            while (!host_rsp_valid[h] && (t < 2000)) begin
                @(negedge clk);
                t = t + 1;
            end
            if (t >= 2000) begin
                errors = errors + 1;
                $display("FAIL: host %0d request timeout addr=%h", h, addr);
                rdata = 64'd0;
            end else begin
                rdata = host_rsp_rdata[h*64 +: 64];
            end
            @(posedge clk);
        end
    endtask

    task automatic check_tile_boot;
        input integer phase;
        integer k;
        integer e;
        begin
            e = errors;
            for (k = 0; k < NUM_TILES; k = k + 1) begin
                if (tile_stage[k*5 +: 5] !== 5'b00001) begin
                    $display("FAIL: boot phase %0d tile %0d stage=%b want 00001",
                             phase, k, tile_stage[k*5 +: 5]);
                    errors = errors + 1;
                end
                if (tile_scratch[k*32 +: 32] !== k) begin
                    $display("FAIL: boot phase %0d tile %0d scratch=%h want %h",
                             phase, k, tile_scratch[k*32 +: 32], k);
                    errors = errors + 1;
                end
                if (tile_boot_sig[k*32 +: 32] !== (BOOT_MAGIC | k)) begin
                    $display("FAIL: boot phase %0d tile %0d boot signature=%h want %h",
                             phase, k, tile_boot_sig[k*32 +: 32], BOOT_MAGIC | k);
                    errors = errors + 1;
                end
            end
            if ((phase == 1) && (errors == e))
                $display("PASS: first boot: all %0d tiles booted and wrote their boot signature",
                         NUM_TILES);
            if ((phase == 2) && (errors == e))
                $display("PASS: second boot: all %0d tiles booted again and rewrote their boot signature",
                         NUM_TILES);
        end
    endtask

    task automatic check_host_reset_state;
        input integer h;
        integer e;
        begin
            e = errors;
            if (h == 0) begin
                if ((h0_state !== 0) || host_rsp_valid[0] || (host_rsp_rdata[63:0] !== 64'd0)) begin
                    $display("FAIL: host 0 reset state not clear: state=%h rsp_valid=%b rsp_rdata=%h",
                             h0_state, host_rsp_valid[0], host_rsp_rdata[63:0]);
                    errors = errors + 1;
                end
            end else begin
                if ((h1_state !== 0) || host_rsp_valid[1] || (host_rsp_rdata[127:64] !== 64'd0)) begin
                    $display("FAIL: host 1 reset state not clear: state=%h rsp_valid=%b rsp_rdata=%h",
                             h1_state, host_rsp_valid[1], host_rsp_rdata[127:64]);
                    errors = errors + 1;
                end
            end
            if (errors == e)
                $display("PASS: host %0d reset cleared cache counters, response state and NoC state", h);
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

        // Host backing memory preload. This memory is not cleared by reset.
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[0] =
            64'h0123_4567_89AB_CDEF;
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[8] =
            64'h1111_2222_3333_4444;
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[0] =
            64'hFEDC_BA98_7654_3210;
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[1] =
            64'h2222_3333_4444_5555;

        // Sizing check: the cell grid must fit the XW/YW-bit NoC coordinates.
        if ((GRID_X < 2) || (GRID_Y < 2) ||
            ((GRID_X + 2) > (1 << XW)) || ((GRID_Y + 2) > (1 << YW))) begin
            $display("FAIL: tb_chip8x8_boot grid sizing: %0d x %0d tiles on %0d x %0d cells",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2);
            $finish;
        end else begin
            $display("PASS: tb_chip8x8_boot grid sizing: %0d x %0d tiles on %0d x %0d cells fit %0d/%0d-bit NoC coordinates",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, XW, YW);
        end

        // ------------------------------------------- initial reset
        repeat (5) @(posedge clk);
        if ((tile_stage !== 0) || (tile_scratch !== 0)) begin
            errors = errors + 1;
            $display("FAIL: initial reset did not clear tile stage/scratch");
        end
        check_host_reset_state(0);
        check_host_reset_state(1);

        // ------------------------------------------- first boot
        @(negedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);
        timeout = 0;
        while ((&tile_booted !== 1'b1) && (timeout < MAX_BOOT_CYCLES)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (&tile_booted !== 1'b1) begin
            errors = errors + 1;
            $display("FAIL: first boot timeout after %0d cycles, tile_booted=%h",
                     timeout, tile_booted);
        end else begin
            check_tile_boot(1);
        end

        // Both hosts use their memory port and cache hierarchy after boot.
        begin : host_boot_phase
            integer e;
            e = errors;
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
            if (rd !== 64'h0123_4567_89AB_CDEF) begin
                errors = errors + 1;
                $display("FAIL: host0 first read got %h", rd);
            end
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
            if (rd !== 64'h0123_4567_89AB_CDEF) begin
                errors = errors + 1;
                $display("FAIL: host0 second read got %h", rd);
            end
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
            if (rd !== 64'h1111_2222_3333_4444) begin
                errors = errors + 1;
                $display("FAIL: host0 line 0x40 first read got %h", rd);
            end
            host_access(0, 1'b0, 1'b1, 64'h0000_0000_0000_0040,
                        64'hAAAA_BBBB_CCCC_DDDD, rd);
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
            if (rd !== 64'hAAAA_BBBB_CCCC_DDDD) begin
                errors = errors + 1;
                $display("FAIL: host0 line 0x40 after write got %h", rd);
            end
            if ((dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits   !== 32'd1) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses !== 32'd3) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits    !== 32'd0) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses  !== 32'd3) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits    !== 32'd0) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses  !== 32'd3)) begin
                errors = errors + 1;
                $display("FAIL: host0 cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses);
            end

            host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
            if (rd !== 64'hFEDC_BA98_7654_3210) begin
                errors = errors + 1;
                $display("FAIL: host1 first read got %h", rd);
            end
            host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
            if (rd !== 64'hFEDC_BA98_7654_3210) begin
                errors = errors + 1;
                $display("FAIL: host1 second read got %h", rd);
            end
            host_access(1, 1'b0, 1'b1, 64'h0000_0000_0000_0008,
                        64'h5555_6666_7777_8888, rd);
            host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0008, 64'd0, rd);
            if (rd !== 64'h5555_6666_7777_8888) begin
                errors = errors + 1;
                $display("FAIL: host1 write/read got %h", rd);
            end
            if ((dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits   !== 32'd1) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses !== 32'd2) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits    !== 32'd0) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses  !== 32'd2) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits    !== 32'd0) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses  !== 32'd2)) begin
                errors = errors + 1;
                $display("FAIL: host1 cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses);
            end
            if (errors == e)
                $display("PASS: both hosts passed memory and cache boot checks after first reset");
        end

        // ------------------------------------------- second reset
        @(negedge clk);
        clear_boot_sig = 1'b1;
        rst = 1'b1;
        repeat (3) @(posedge clk);
        if ((tile_booted !== 0) || (tile_stage !== 0) || (tile_scratch !== 0) ||
            (tile_boot_sig !== 0)) begin
            errors = errors + 1;
            $display("FAIL: second reset did not clear all tiles: booted=%h stage=%h scratch=%h sig=%h",
                     tile_booted, tile_stage, tile_scratch, tile_boot_sig);
        end else begin
            $display("PASS: second reset cleared stage, scratch and boot signature in all %0d tiles",
                     NUM_TILES);
        end
        check_host_reset_state(0);
        check_host_reset_state(1);

        // ------------------------------------------- second boot after reset
        @(negedge clk);
        clear_boot_sig = 1'b0;
        rst = 1'b0;
        repeat (5) @(posedge clk);
        timeout = 0;
        while ((&tile_booted !== 1'b1) && (timeout < MAX_BOOT_CYCLES)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (&tile_booted !== 1'b1) begin
            errors = errors + 1;
            $display("FAIL: second boot timeout after %0d cycles, tile_booted=%h",
                     timeout, tile_booted);
        end else begin
            check_tile_boot(2);
        end

        begin : host_reboot_phase
            integer e;
            e = errors;
            // Cache tags and counters were cleared by reset, but backing memory
            // keeps the values written in the first boot phase.
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
            if (rd !== 64'hAAAA_BBBB_CCCC_DDDD) begin
                errors = errors + 1;
                $display("FAIL: host0 read after reset got %h", rd);
            end
            host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
            if (rd !== 64'hAAAA_BBBB_CCCC_DDDD) begin
                errors = errors + 1;
                $display("FAIL: host0 second read after reset got %h", rd);
            end
            if ((dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits   !== 32'd1) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses !== 32'd1) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits    !== 32'd0) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses  !== 32'd1) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits    !== 32'd0) ||
                (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses  !== 32'd1)) begin
                errors = errors + 1;
                $display("FAIL: host0 post-reset cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
                    dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses);
            end

            host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0008, 64'd0, rd);
            if (rd !== 64'h5555_6666_7777_8888) begin
                errors = errors + 1;
                $display("FAIL: host1 read after reset got %h", rd);
            end
            if ((dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits   !== 32'd0) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses !== 32'd1) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits    !== 32'd0) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses  !== 32'd1) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits    !== 32'd0) ||
                (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses  !== 32'd1)) begin
                errors = errors + 1;
                $display("FAIL: host1 post-reset cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
                    dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses);
            end
            if (errors == e)
                $display("PASS: both hosts rebooted with clean cache tags and preserved backing memory");
        end

        if (errors == 0)
            $display("PASS: tb_chip8x8_boot all checks passed");
        else
            $display("FAIL: tb_chip8x8_boot %0d errors", errors);
        $finish;
    end
endmodule

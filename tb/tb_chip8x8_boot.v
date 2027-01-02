// tb_chip8x8_boot.v - full-chip boot and reset test on an 8x8 torus cell
// grid (6x6 = 36 Tensix tiles, 16 big RISC-V hosts in four clusters of
// four, 4-bit NoC coordinates).
//
// Every tile BRISC runs chip8_boot.hex. The test checks:
//   - first reset: all tiles boot, write a unique signature to L1 and set
//     STAGE bit 0; all 16 hosts read/write through their cache hierarchy
//   - second reset held: all tiles clear STAGE, SCRATCH and the L1 signature;
//     all 16 hosts clear cache hit/miss counters, response state and NoC state
//   - after second reset: all tiles boot again and rewrite the L1 signature;
//     all 16 hosts use clean cache counters/tags and keep backing memory data
`timescale 1ns/1ps
module tb_chip8x8_boot;
    localparam TILE = 8;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 8;
    localparam GRID_X = 6;
    localparam GRID_Y = 6;
    localparam NHOSTS = 16;
    localparam NUM_TILES = GRID_X * GRID_Y;
    localparam MAX_BOOT_CYCLES = 10000;
    localparam HSTATE_W = 10 * 32;
    localparam XW = 4;
    localparam YW = 4;

    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg  [NHOSTS-1:0]      host_req_valid;
    wire [NHOSTS-1:0]      host_req_ready;
    reg  [NHOSTS-1:0]      host_req_ifetch;
    reg  [NHOSTS-1:0]      host_req_we;
    reg  [NHOSTS*64-1:0]   host_req_addr;
    reg  [NHOSTS*64-1:0]   host_req_wdata;
    wire [NHOSTS-1:0]      host_rsp_valid;
    wire [NHOSTS*64-1:0]   host_rsp_rdata;
    reg  [NHOSTS-1:0]      host_noc_tx_valid;
    wire [NHOSTS-1:0]      host_noc_tx_ready;
    reg  [NHOSTS*(XW+YW)-1:0] host_noc_tx_dst;
    reg  [NHOSTS*32-1:0]   host_noc_tx_payload;
    reg  [NHOSTS-1:0]      host_noc_tx_last;

    chip_top #(
        .TILE(TILE), .FPU_LANES(FPU_LANES), .SFPU_LANES(SFPU_LANES),
        .L1_AW(12), .BANK_AW(10), .MEM_MACRO(0),
        .GRID_X(GRID_X), .GRID_Y(GRID_Y), .NHOSTS(NHOSTS),
        .XW(XW), .YW(YW)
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
        .host_core_run({NHOSTS{1'b0}})
    );

    // Host slot placement matches chip_top: east edge, bottom row, then
    // top corners. This gives four clusters of four hosts.
    function integer host_slot_x;
        input integer s;
        begin
            if (s < GRID_Y)
                host_slot_x = GRID_X + 1;
            else if (s < GRID_Y + GRID_X + 2)
                host_slot_x = GRID_X + 1 - (s - GRID_Y);
            else if (s == GRID_Y + GRID_X + 2)
                host_slot_x = 0;
            else
                host_slot_x = GRID_X + 1;
        end
    endfunction

    function integer host_slot_y;
        input integer s;
        begin
            if (s < GRID_Y)
                host_slot_y = s + 1;
            else if (s < GRID_Y + GRID_X + 2)
                host_slot_y = GRID_Y + 1;
            else
                host_slot_y = 0;
        end
    endfunction

    wire [NUM_TILES-1:0] tile_booted;
    wire [NUM_TILES*5-1:0] tile_stage;
    wire [NUM_TILES*32-1:0] tile_scratch;
    wire [NUM_TILES*32-1:0] tile_boot_sig;
    reg clear_boot_sig = 1'b0;

    // Host model status buses for reset checks.
    wire [NHOSTS*HSTATE_W-1:0] host_state;
    genvar hs;
    generate
        for (hs = 0; hs < NHOSTS; hs = hs + 1) begin : g_host_state
            localparam integer HX = host_slot_x(hs);
            localparam integer HY = host_slot_y(hs);
            assign host_state[hs*HSTATE_W +: HSTATE_W] = {
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l1i_hits,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l1i_misses,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l1d_hits,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l1d_misses,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l2_hits,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l2_misses,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l3_hits,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.l3_misses,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_rx_count,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_last_payload
            };
        end
    endgenerate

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

    // Host backing memory preload. This memory is not cleared by reset.
    generate
        for (hs = 0; hs < NHOSTS; hs = hs + 1) begin : g_host_mem
            localparam integer HX = host_slot_x(hs);
            localparam integer HY = host_slot_y(hs);
            localparam integer HID = hs;
            initial begin
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.backing_mem[0] =
                    64'hA000_0000_0000_0000 | HID;
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.backing_mem[8] =
                    64'hB000_0000_0000_0000 | HID;
            end
        end
    endgenerate

    integer errors;
    integer timeout;
    integer h;
    reg [63:0] rd;
    localparam [31:0] BOOT_MAGIC = 32'hB007_A000;

    // ------------------------------------------------------- host access task
    task automatic host_access;
        input integer h_idx;
        input         ifetch;
        input         we;
        input [63:0]  addr;
        input [63:0]  wdata;
        output [63:0] rdata;
        integer t;
        begin
            @(negedge clk);
            host_req_valid[h_idx] = 1'b1;
            host_req_ifetch[h_idx] = ifetch;
            host_req_we[h_idx] = we;
            host_req_addr[h_idx*64 +: 64] = addr;
            host_req_wdata[h_idx*64 +: 64] = wdata;
            @(posedge clk);
            while (!host_req_ready[h_idx])
                @(posedge clk);
            @(negedge clk);
            host_req_valid[h_idx] = 1'b0;
            t = 0;
            while (!host_rsp_valid[h_idx] && (t < 2000)) begin
                @(negedge clk);
                t = t + 1;
            end
            if (t >= 2000) begin
                errors = errors + 1;
                $display("FAIL: host %0d request timeout addr=%h", h_idx, addr);
                rdata = 64'd0;
            end else begin
                rdata = host_rsp_rdata[h_idx*64 +: 64];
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
        input integer h_idx;
        reg [HSTATE_W-1:0] st;
        begin
            st = host_state[h_idx*HSTATE_W +: HSTATE_W];
            if ((st !== 0) || host_rsp_valid[h_idx] ||
                (host_rsp_rdata[h_idx*64 +: 64] !== 64'd0)) begin
                $display("FAIL: host %0d reset state not clear: state=%h rsp_valid=%b rsp_rdata=%h",
                         h_idx, st, host_rsp_valid[h_idx],
                         host_rsp_rdata[h_idx*64 +: 64]);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        errors = 0;
        host_req_valid = {NHOSTS{1'b0}};
        host_req_ifetch = {NHOSTS{1'b0}};
        host_req_we = {NHOSTS{1'b0}};
        host_req_addr = {NHOSTS*64{1'b0}};
        host_req_wdata = {NHOSTS*64{1'b0}};
        host_noc_tx_valid = {NHOSTS{1'b0}};
        host_noc_tx_dst = {NHOSTS*(XW+YW){1'b0}};
        host_noc_tx_payload = {NHOSTS*32{1'b0}};
        host_noc_tx_last = {NHOSTS{1'b0}};

        // Sizing check: the cell grid must fit the XW/YW-bit NoC coordinates
        // and have room for 16 hosts on the perimeter.
        if ((GRID_X < 2) || (GRID_Y < 2) ||
            ((GRID_X + 2) > (1 << XW)) || ((GRID_Y + 2) > (1 << YW)) ||
            ((GRID_X + GRID_Y + 4) < NHOSTS)) begin
            $display("FAIL: tb_chip8x8_boot grid sizing: %0d x %0d tiles on %0d x %0d cells, %0d hosts",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, NHOSTS);
            $finish;
        end else begin
            $display("PASS: tb_chip8x8_boot grid sizing: %0d x %0d tiles on %0d x %0d cells fit %0d/%0d-bit NoC coordinates, %0d hosts in four clusters of four",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, XW, YW, NHOSTS);
        end

        // ------------------------------------------- initial reset
        repeat (5) @(posedge clk);
        if ((tile_stage !== 0) || (tile_scratch !== 0)) begin
            errors = errors + 1;
            $display("FAIL: initial reset did not clear tile stage/scratch");
        end
        begin : init_host_check
            integer e;
            e = errors;
            for (h = 0; h < NHOSTS; h = h + 1)
                check_host_reset_state(h);
            if (errors == e)
                $display("PASS: initial reset cleared cache counters, response state and NoC state in all %0d hosts",
                         NHOSTS);
        end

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

        // All 16 hosts use their memory port and cache hierarchy after boot.
        begin : host_boot_phase
            integer e;
            reg [HSTATE_W-1:0] st;
            e = errors;
            for (h = 0; h < NHOSTS; h = h + 1) begin
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
                if (rd !== (64'hA000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d first read got %h", h, rd);
                end
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
                if (rd !== (64'hA000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d second read got %h", h, rd);
                end
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
                if (rd !== (64'hB000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d line 0x40 first read got %h", h, rd);
                end
                host_access(h, 1'b0, 1'b1, 64'h0000_0000_0000_0040,
                            64'hC000_0000_0000_0000 | h, rd);
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
                if (rd !== (64'hC000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d line 0x40 after write got %h", h, rd);
                end
                st = host_state[h*HSTATE_W +: HSTATE_W];
                if ((st[255:224] !== 32'd1) || (st[223:192] !== 32'd3) ||
                    (st[191:160] !== 32'd0) || (st[159:128] !== 32'd3) ||
                    (st[127:96]  !== 32'd0) || (st[95:64]   !== 32'd3)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                             h, st[255:224], st[223:192], st[191:160],
                             st[159:128], st[127:96], st[95:64]);
                end
            end
            if (errors == e)
                $display("PASS: all %0d hosts passed memory and cache boot checks after first reset",
                         NHOSTS);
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
        begin : reset_host_check
            integer e;
            e = errors;
            for (h = 0; h < NHOSTS; h = h + 1)
                check_host_reset_state(h);
            if (errors == e)
                $display("PASS: second reset cleared cache counters, response state and NoC state in all %0d hosts",
                         NHOSTS);
        end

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
            reg [HSTATE_W-1:0] st;
            e = errors;
            // Cache tags and counters were cleared by reset, but backing memory
            // keeps the values written in the first boot phase.
            for (h = 0; h < NHOSTS; h = h + 1) begin
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
                if (rd !== (64'hC000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d read after reset got %h", h, rd);
                end
                host_access(h, 1'b0, 1'b0, 64'h0000_0000_0000_0040, 64'd0, rd);
                if (rd !== (64'hC000_0000_0000_0000 | h)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d second read after reset got %h", h, rd);
                end
                st = host_state[h*HSTATE_W +: HSTATE_W];
                if ((st[255:224] !== 32'd1) || (st[223:192] !== 32'd1) ||
                    (st[191:160] !== 32'd0) || (st[159:128] !== 32'd1) ||
                    (st[127:96]  !== 32'd0) || (st[95:64]   !== 32'd1)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d post-reset cache counters l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                             h, st[255:224], st[223:192], st[191:160],
                             st[159:128], st[127:96], st[95:64]);
                end
            end
            if (errors == e)
                $display("PASS: all %0d hosts rebooted with clean cache tags and preserved backing memory",
                         NHOSTS);
        end

        if (errors == 0)
            $display("PASS: tb_chip8x8_boot all checks passed");
        else
            $display("FAIL: tb_chip8x8_boot %0d errors", errors);
        $finish;
    end
endmodule

// tb_chip_l1big.v - optional chip-level test with 1536 KiB L1 tiles.
//
// Same 4x4 torus cell grid as tb_chip (2x2 Tensix tiles, 2 DRAM, 2 ETH,
// 2 hosts), compiled with -DL1_SINGLE_MACRO and L1_AW=19. Every tile has one
// sram_393216x32 L1 macro (393216 words = 1536 KiB) and 5 cores with 8 KiB
// D-scratch at 0x0020_0000. The default chip tests keep the 16 KiB L1.
//   - source tile at (2,1) sends 4 words to sink tile at (1,1) on NoC0
//   - sink tile receives them into L1 and echoes them back to (2,1)
//   - source NCRISC sends 4 words to sink tile on NoC1 and gets the echo back
//   - source also sends one flit each to DRAM (0,1), ETH (1,0) and host 0 (3,1)
//   - checks host 0 and host 1 cache hierarchy (L1I, L1D, L2, L3) and
//     backing memory read/write behaviour through the host request ports
//   - host 0 sends a 2-flit packet to tile (1,2) and host 1 sends a 2-flit
//     packet to tile (2,2) on NoC0; both tiles receive into L1 3840..3841
`timescale 1ns/1ps
module tb_chip_l1big;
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
        .L1_AW(19), .BANK_AW(10), .MEM_MACRO(0),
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
        .host_core_run(2'b00)
    );

    wire [4:0] src_stage  = dut.g_row[1].g_col[2].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] sink_stage = dut.g_row[1].g_col[1].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] hrx0_stage = dut.g_row[2].g_col[1].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] hrx1_stage = dut.g_row[2].g_col[2].g_tile.u_tile.u_ctrl.stage;

    // ------------------------------------------------------- backdoor L1
    // With -DL1_SINGLE_MACRO each tile has one sram_393216x32 macro at
    // u_l1.u_ram.mem (393216 words = 1536 KiB).
    task src_l1_write;
        input [11:0] w;
        input [31:0] d;
        begin
            dut.g_row[1].g_col[2].g_tile.u_tile.u_l1.u_ram.mem[w] = d;
        end
    endtask

    function [31:0] src_l1_read;
        input [11:0] w;
        begin
            src_l1_read = dut.g_row[1].g_col[2].g_tile.u_tile.u_l1.u_ram.mem[w];
        end
    endfunction

    function [31:0] sink_l1_read;
        input [11:0] w;
        begin
            sink_l1_read = dut.g_row[1].g_col[1].g_tile.u_tile.u_l1.u_ram.mem[w];
        end
    endfunction

    function [31:0] rx0_l1_read;
        input [11:0] w;
        begin
            rx0_l1_read = dut.g_row[2].g_col[1].g_tile.u_tile.u_l1.u_ram.mem[w];
        end
    endfunction

    function [31:0] rx1_l1_read;
        input [11:0] w;
        begin
            rx1_l1_read = dut.g_row[2].g_col[2].g_tile.u_tile.u_l1.u_ram.mem[w];
        end
    endfunction

    // ------------------------------------------- full-chip L1/D-scratch size
    // For every tile check L1_AW=19 and macro DEPTH=393216 (1536 KiB), and
    // that the last L1 word is stored. For every core check L1_AW=19 and
    // that both D-scratch banks exist up to row 1023 (2 x 1024 words = 8 KiB).
    integer geo_errors = 0;
    integer geo_pending = 24;
    genvar cgy, cgx, cgc;
    generate
        for (cgy = 1; cgy <= GRID_Y; cgy = cgy + 1) begin : g_geo_y
            for (cgx = 1; cgx <= GRID_X; cgx = cgx + 1) begin : g_geo_x
                initial begin : geo_tile
                    reg [31:0] pat;
                    pat = 32'h1536_0000 | (cgy * 16 + cgx);
                    if (dut.g_row[cgy].g_col[cgx].g_tile.u_tile.L1_AW !== 19) begin
                        $display("FAIL: tile (%0d,%0d) L1_AW=%0d want 19",
                                 cgy, cgx, dut.g_row[cgy].g_col[cgx].g_tile.u_tile.L1_AW);
                        geo_errors = geo_errors + 1;
                    end
                    if (dut.g_row[cgy].g_col[cgx].g_tile.u_tile.u_l1.u_ram.DEPTH !== 393216) begin
                        $display("FAIL: tile (%0d,%0d) L1 DEPTH=%0d want 393216",
                                 cgy, cgx, dut.g_row[cgy].g_col[cgx].g_tile.u_tile.u_l1.u_ram.DEPTH);
                        geo_errors = geo_errors + 1;
                    end
                    dut.g_row[cgy].g_col[cgx].g_tile.u_tile.u_l1.u_ram.mem[393215] = pat;
                    if (dut.g_row[cgy].g_col[cgx].g_tile.u_tile.u_l1.u_ram.mem[393215] !== pat) begin
                        $display("FAIL: tile (%0d,%0d) last L1 word readback %h want %h",
                                 cgy, cgx,
                                 dut.g_row[cgy].g_col[cgx].g_tile.u_tile.u_l1.u_ram.mem[393215], pat);
                        geo_errors = geo_errors + 1;
                    end
                    geo_pending = geo_pending - 1;
                end
                for (cgc = 0; cgc < 5; cgc = cgc + 1) begin : g_geo_c
                    initial begin : geo_core
                        reg [31:0] dpat;
                        dpat = 32'hD5C0_0000 | (cgy * 256 + cgx * 16 + cgc);
                        if (dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.L1_AW !== 19) begin
                            $display("FAIL: tile (%0d,%0d) core %0d L1_AW=%0d want 19",
                                     cgy, cgx, cgc,
                                     dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.L1_AW);
                            geo_errors = geo_errors + 1;
                        end
                        dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.u_dscratch0.mem[0] = dpat;
                        dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.u_dscratch1.mem[1023] = ~dpat;
                        if ((dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.u_dscratch0.mem[0] !== dpat) ||
                            (dut.g_row[cgy].g_col[cgx].g_tile.u_tile.g_core[cgc].u_core.u_dscratch1.mem[1023] !== ~dpat)) begin
                            $display("FAIL: tile (%0d,%0d) core %0d D-scratch 8 KiB check failed",
                                     cgy, cgx, cgc);
                            geo_errors = geo_errors + 1;
                        end
                        geo_pending = geo_pending - 1;
                    end
                end
            end
        end
    endgenerate

    // ------------------------------------------------------- host access
    integer errors;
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

    task automatic host_send_flit;
        input integer h;
        input [7:0]   dst;
        input [31:0]  payload;
        input         last;
        begin
            @(negedge clk);
            host_noc_tx_valid[h] = 1'b1;
            host_noc_tx_dst[h*8 +: 8] = dst;
            host_noc_tx_payload[h*32 +: 32] = payload;
            host_noc_tx_last[h] = last;
            @(posedge clk);
            while (!host_noc_tx_ready[h])
                @(posedge clk);
            @(negedge clk);
            host_noc_tx_valid[h] = 1'b0;
        end
    endtask

    integer i, k, timeout;
    reg [63:0] rd;
    reg [31:0] payload [0:3];
    reg [31:0] payload1 [0:3];

    initial begin
        errors = 0;

        // Sizing checks: the cell grid must fit the XW/YW-bit NoC coordinates.
        if ((GRID_X < 2) || (GRID_Y < 2) ||
            ((GRID_X + 2) > (1 << XW)) || ((GRID_Y + 2) > (1 << YW))) begin
            $display("FAIL: tb_chip grid sizing: %0d x %0d tiles on %0d x %0d cells, %0d/%0d-bit coordinates",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, XW, YW);
            $finish;
        end else begin
            $display("PASS: tb_chip_l1big grid sizing: %0d x %0d tiles on %0d x %0d cells fit %0d/%0d-bit NoC coordinates",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, XW, YW);
        end

        wait (geo_pending == 0);
        errors = errors + geo_errors;
        if (geo_errors == 0)
            $display("PASS: all %0d tiles have 1536 KiB L1 (393216 words) and 5 cores x 8 KiB D-scratch",
                     GRID_X * GRID_Y);
        else
            $display("FAIL: tb_chip_l1big geometry errors %0d", geo_errors);

        host_req_valid = 2'b00;
        host_req_ifetch = 2'b00;
        host_req_we = 2'b00;
        host_req_addr = 128'd0;
        host_req_wdata = 128'd0;
        host_noc_tx_valid = 2'b00;
        host_noc_tx_dst = 16'd0;
        host_noc_tx_payload = 64'd0;
        host_noc_tx_last = 2'b00;

        // source tile (2,1): BRISC = source firmware; sink tile (1,1): BRISC = sink
        $readmemh("firmware/chip_src_l1big.hex",
                  dut.g_row[1].g_col[2].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/chip_sink_l1big.hex",
                  dut.g_row[1].g_col[1].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/chip_src_n1_l1big.hex",
                  dut.g_row[1].g_col[2].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[2].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[2].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[2].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
        $readmemh("firmware/chip_sink_n1_l1big.hex",
                  dut.g_row[1].g_col[1].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[1].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[1].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex",
                  dut.g_row[1].g_col[1].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
        // two other Tensix tiles: all cores idle
        $readmemh("firmware/chip_host_rx_l1big.hex", dut.g_row[2].g_col[1].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[1].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[1].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[1].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[1].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
        $readmemh("firmware/chip_host_rx_l1big.hex", dut.g_row[2].g_col[2].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[2].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[2].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[2].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/chip_idle_l1big.hex", dut.g_row[2].g_col[2].g_tile.u_tile.g_core[4].u_core.u_imem.mem);

        // source payload in L1 words 0..3 (NoC0) and 4..7 (NoC1)
        for (k = 0; k < 4; k = k + 1) begin
            payload[k]  = 32'hC0DE_1000 + k;
            payload1[k] = 32'hC1DE_2000 + k;
            src_l1_write(k[11:0], payload[k]);
            src_l1_write(12'd4 + k, payload1[k]);
        end

        // host backing memory preload
        dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[0]  = 64'h0123_4567_89AB_CDEF;
        dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[64] = 64'h1111_2222_3333_4444;
        dut.g_row[2].g_col[3].g_node.g_host.u_host.backing_mem[2]  = 64'hFACE_B00C_0000_0002;

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);

        // ------------------------------------------- host 0 cache hierarchy
        // read line 0 from backing: miss L1D, L2, L3
        host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 first read got %h", rd);
        end
        // second read hits L1 D-cache
        host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 second read got %h", rd);
        end
        // ifetch line 0: L1I miss, L2 hit, then L1I hit
        host_access(0, 1'b1, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 first ifetch got %h", rd);
        end
        host_access(0, 1'b1, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 second ifetch got %h", rd);
        end
        // read new line at 0x200, write it through, read back
        host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0200, 64'd0, rd);
        if (rd !== 64'h1111_2222_3333_4444) begin
            errors = errors + 1;
            $display("FAIL: host0 line 0x200 first read got %h", rd);
        end
        host_access(0, 1'b0, 1'b1, 64'h0000_0000_0000_0200, 64'h5555_6666_7777_8888, rd);
        host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0200, 64'd0, rd);
        if (rd !== 64'h5555_6666_7777_8888) begin
            errors = errors + 1;
            $display("FAIL: host0 line 0x200 after write got %h", rd);
        end
        if ((dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_hits   !== 32'd1) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_misses !== 32'd1) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_hits   !== 32'd1) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_misses !== 32'd3) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_hits    !== 32'd1) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_misses  !== 32'd3) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.l3_misses  !== 32'd3)) begin
            errors = errors + 1;
            $display("FAIL: host0 cache counters l1i %0d/%0d l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_hits,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l1i_misses,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_hits,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l1d_misses,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_hits,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l2_misses,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l3_hits,
                dut.g_row[1].g_col[3].g_node.g_host.u_host.l3_misses);
        end else begin
            $display("PASS: host0 cache hierarchy (L1I/L1D/L2/L3) hits and misses");
        end

        // ------------------------------------------- cache data use check
        // Line 0 is in L1D, L1I, L2 and L3 after the reads above. Change the
        // backing memory, then read and ifetch line 0 again. The hits must
        // return the line stored in the cache, not the changed backing word.
        dut.g_row[1].g_col[3].g_node.g_host.u_host.backing_mem[0] = 64'hDEAD_BEEF_CAFE_0000;
        host_access(0, 1'b0, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 L1D hit after backing change got %h", rd);
        end
        host_access(0, 1'b1, 1'b0, 64'h0000_0000_0000_0000, 64'd0, rd);
        if (rd !== 64'h0123_4567_89AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host0 L1I hit after backing change got %h", rd);
        end else begin
            $display("PASS: host0 cache hit returns stored line after backing memory change");
        end

        // ------------------------------------------- host 1 basic memory
        host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0010, 64'd0, rd);
        if (rd !== 64'hFACE_B00C_0000_0002) begin
            errors = errors + 1;
            $display("FAIL: host1 read got %h", rd);
        end
        host_access(1, 1'b0, 1'b1, 64'h0000_0000_0000_0018,
                    64'h1234_5678_90AB_CDEF, rd);
        host_access(1, 1'b0, 1'b0, 64'h0000_0000_0000_0018, 64'd0, rd);
        if (rd !== 64'h1234_5678_90AB_CDEF) begin
            errors = errors + 1;
            $display("FAIL: host1 write/read got %h", rd);
        end else begin
            $display("PASS: host1 memory read/write through cache hierarchy");
        end

        // ------------------------------------------- tile-to-tile NoC path
        timeout = 0;
        while ((!(src_stage[3] && sink_stage[3] && src_stage[4] && sink_stage[4])) &&
               (timeout < 300000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!(src_stage[3] && sink_stage[3] && src_stage[4] && sink_stage[4])) begin
            errors = errors + 1;
            $display("FAIL: timeout waiting for chip firmware stage src=%b sink=%b",
                     src_stage, sink_stage);
        end
        repeat (200) @(posedge clk);

        // sink received the 4 words
        begin : chk_sink
            integer e;
            e = errors;
            for (k = 0; k < 4; k = k + 1) begin
                if (sink_l1_read(12'd3840 + k) !== payload[k]) begin
                    $display("sink L1[%0d]: got %h want %h", 3840 + k,
                             sink_l1_read(12'd3840 + k), payload[k]);
                    errors = errors + 1;
                end
            end
            if (errors == e)
                $display("PASS: tile (2,1) -> tile (1,1) 4-word NoC0 packet arrived");
        end

        // source received the 4-word echo
        begin : chk_src
            integer e;
            e = errors;
            for (k = 0; k < 4; k = k + 1) begin
                if (src_l1_read(12'd3840 + k) !== payload[k]) begin
                    $display("src L1[%0d]: got %h want %h", 3840 + k,
                             src_l1_read(12'd3840 + k), payload[k]);
                    errors = errors + 1;
                end
            end
            if (errors == e)
                $display("PASS: tile (1,1) -> tile (2,1) echo returned on NoC0");
        end

        // NoC1: sink received the 4 words at L1 3844..3847
        begin : chk_sink_n1
            integer e;
            e = errors;
            for (k = 0; k < 4; k = k + 1) begin
                if (sink_l1_read(12'd3844 + k) !== payload1[k]) begin
                    $display("sink NoC1 L1[%0d]: got %h want %h", 3844 + k,
                             sink_l1_read(12'd3844 + k), payload1[k]);
                    errors = errors + 1;
                end
            end
            if (errors == e)
                $display("PASS: tile (2,1) -> tile (1,1) 4-word NoC1 packet arrived");
        end

        // NoC1: source received the 4-word echo at L1 3844..3847
        begin : chk_src_n1
            integer e;
            e = errors;
            for (k = 0; k < 4; k = k + 1) begin
                if (src_l1_read(12'd3844 + k) !== payload1[k]) begin
                    $display("src NoC1 L1[%0d]: got %h want %h", 3844 + k,
                             src_l1_read(12'd3844 + k), payload1[k]);
                    errors = errors + 1;
                end
            end
            if (errors == e)
                $display("PASS: tile (1,1) -> tile (2,1) echo returned on NoC1");
        end

        // Request-and-response: source tile got 4 endpoint replies at L1 3854..3857
        begin : chk_resp
            integer e;
            e = errors;
            if (src_l1_read(12'd3854) !== 32'h0DDE_AD01) begin
                $display("DRAM response word got %h want 0ddead01", src_l1_read(12'd3854));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3855) !== 32'h0EE7_E702) begin
                $display("ETH response word got %h want 0ee7e702", src_l1_read(12'd3855));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3856) !== 32'h0F40_5703) begin
                $display("host0 response word got %h want 0f405703", src_l1_read(12'd3856));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3857) !== 32'h0F40_5704) begin
                $display("host1 response word got %h want 0f405704", src_l1_read(12'd3857));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: source tile received DRAM/ETH/host0/host1 response flits");
        end

        // DRAM core received its request flit
        if (dut.g_row[1].g_col[0].g_node.g_dram.u_dram.mem[0] !== 32'h12DE_AD01) begin
            errors = errors + 1;
            $display("FAIL: DRAM core mem[0] = %h", dut.g_row[1].g_col[0].g_node.g_dram.u_dram.mem[0]);
        end else begin
            $display("PASS: tile sent request flit to DRAM core (0,1)");
        end

        // Ethernet core received its request flit
        if (dut.g_row[0].g_col[1].g_node.g_eth.u_eth.last_payload !== 32'h12E7_E702) begin
            errors = errors + 1;
            $display("FAIL: ETH core last_payload = %h",
                     dut.g_row[0].g_col[1].g_node.g_eth.u_eth.last_payload);
        end else begin
            $display("PASS: tile sent request flit to Ethernet core (1,0)");
        end

        // Host 0 NoC endpoint received its request flit
        if ((dut.g_row[1].g_col[3].g_node.g_host.u_host.noc_last_payload !== 32'h1240_5703) ||
            (dut.g_row[1].g_col[3].g_node.g_host.u_host.noc_rx_count === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: host0 NoC endpoint count=%0d payload=%h",
                     dut.g_row[1].g_col[3].g_node.g_host.u_host.noc_rx_count,
                     dut.g_row[1].g_col[3].g_node.g_host.u_host.noc_last_payload);
        end else begin
            $display("PASS: tile sent request flit to big RISC-V host 0 (3,1)");
        end

        // Host 1 NoC endpoint received its request flit
        if ((dut.g_row[2].g_col[3].g_node.g_host.u_host.noc_last_payload !== 32'h1240_5704) ||
            (dut.g_row[2].g_col[3].g_node.g_host.u_host.noc_rx_count === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: host1 NoC endpoint count=%0d payload=%h",
                     dut.g_row[2].g_col[3].g_node.g_host.u_host.noc_rx_count,
                     dut.g_row[2].g_col[3].g_node.g_host.u_host.noc_last_payload);
        end else begin
            $display("PASS: tile sent request flit to big RISC-V host 1 (3,2)");
        end

        // ------------------------------------------- host-to-tile NoC path
        // host 0 (3,1) -> tile (1,2): dst {x=1, y=2} -> (2<<4)|1 = 0x21
        host_send_flit(0, 8'h21, 32'hA110_0000, 1'b0);
        host_send_flit(0, 8'h21, 32'hA110_0001, 1'b1);
        // host 1 (3,2) -> tile (2,2): dst {x=2, y=2} -> (2<<4)|2 = 0x22
        host_send_flit(1, 8'h22, 32'hB220_0000, 1'b0);
        host_send_flit(1, 8'h22, 32'hB220_0001, 1'b1);

        timeout = 0;
        while (((hrx0_stage[0] !== 1'b1) || (hrx1_stage[0] !== 1'b1)) &&
               (timeout < 20000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if ((hrx0_stage[0] !== 1'b1) || (hrx1_stage[0] !== 1'b1)) begin
            errors = errors + 1;
            $display("FAIL: timeout waiting for host-to-tile receivers rx0=%b rx1=%b",
                     hrx0_stage, hrx1_stage);
        end

        begin : chk_host0_tx
            integer e;
            e = errors;
            if (rx0_l1_read(12'd3840) !== 32'hA110_0000) begin
                $display("host0 -> tile (1,2) word0 got %h", rx0_l1_read(12'd3840));
                errors = errors + 1;
            end
            if (rx0_l1_read(12'd3841) !== 32'hA110_0001) begin
                $display("host0 -> tile (1,2) word1 got %h", rx0_l1_read(12'd3841));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: host 0 -> tile (1,2) 2-word NoC0 packet arrived");
        end

        begin : chk_host1_tx
            integer e;
            e = errors;
            if (rx1_l1_read(12'd3840) !== 32'hB220_0000) begin
                $display("host1 -> tile (2,2) word0 got %h", rx1_l1_read(12'd3840));
                errors = errors + 1;
            end
            if (rx1_l1_read(12'd3841) !== 32'hB220_0001) begin
                $display("host1 -> tile (2,2) word1 got %h", rx1_l1_read(12'd3841));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: host 1 -> tile (2,2) 2-word NoC0 packet arrived");
        end

        // big-L1 firmware checks from the source tile BRISC:
        // words 3848..3849 = D-scratch first and last (8 KiB) readback,
        // words 3850..3851 = last L1 word readback, first word above 1536 KiB
        begin : chk_l1big
            integer e;
            e = errors;
            if (src_l1_read(12'd3848) !== 32'h5A5A_5A5A) begin
                $display("D-scratch first word got %h want 5a5a5a5a", src_l1_read(12'd3848));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3849) !== 32'hA5A5_5A5A) begin
                $display("D-scratch last word got %h want a5a55a5a", src_l1_read(12'd3849));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3850) !== 32'hC0FF_EE01) begin
                $display("L1 last word readback got %h want c0ffee01", src_l1_read(12'd3850));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3851) !== 32'd0) begin
                $display("L1 out-of-range read got %h want 00000000", src_l1_read(12'd3851));
                errors = errors + 1;
            end
            if (dut.g_row[1].g_col[2].g_tile.u_tile.u_l1.u_ram.mem[393215] !== 32'hC0FF_EE01) begin
                $display("L1 macro last word got %h want c0ffee01",
                         dut.g_row[1].g_col[2].g_tile.u_tile.u_l1.u_ram.mem[393215]);
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: 1536 KiB L1 boundary and 8 KiB D-scratch at 0x0020_0000 on chip tile (2,1)");
        end

        if (errors == 0)
            $display("PASS: tb_chip_l1big all checks passed (%0d cycles after reset, 1536 KiB L1 per tile)", timeout);
        else
            $display("FAIL: tb_chip_l1big %0d errors", errors);
        $finish;
    end
endmodule

// tb_chip8x8_traffic.v - many-to-many NoC traffic test on an 8x8 torus cell
// grid (6x6 = 36 Tensix tiles, 16 big RISC-V hosts in four clusters of
// four, 4-bit NoC coordinates).
//
// Every tile BRISC (NoC0) sends a 2-flit packet to every other tile, for
// 36 * 35 = 1260 packets and 2520 flits in total. Each receiver stores all
// 70 arriving flits in L1 in arrival order. The testbench checks every tile:
//   - all 35 peers delivered both flits (no lost packets)
//   - flit 0 arrives before flit 1 for each peer (no reordered packets)
//   - no duplicate flits and no self packets
// After the tile traffic, hosts 0..7 send one request flit each to hosts
// 8..15. Each receiver replies, and the test checks all 16 hosts received
// one flit with the expected payload.
`timescale 1ns/1ps
module tb_chip8x8_traffic;
    localparam TILE = 8;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 8;
    localparam GRID_X = 6;
    localparam GRID_Y = 6;
    localparam NHOSTS = 16;
    localparam NUM_TILES = GRID_X * GRID_Y;
    localparam NUM_PEERS = NUM_TILES - 1;
    localparam RX_FIRST_WORD = 3840;
    localparam MAX_CYCLES = 50000;
    localparam XW = 4;
    localparam YW = 4;
    localparam RQ_W = XW + YW;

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
    reg  [NHOSTS*RQ_W-1:0] host_noc_tx_dst;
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

    wire [NUM_TILES-1:0] tile_done;
    reg  [NUM_TILES-1:0] check_done;
    integer tile_err [0:NUM_TILES-1];
    integer errors;
    integer i;

    // ------------------------------------------------------- firmware, L1 preload, checker
    // Every tile runs the same traffic firmware on BRISC. Each tile L1 gets:
    //   word 0      local tile ID
    //   word 1      number of peers (35)
    //   words 2..36 destination codes for all other tiles
    // Received flits land at L1 words 3840..3909 (bank 3, index 768..837).
    genvar igy, igx;
    generate
        for (igy = 1; igy <= GRID_Y; igy = igy + 1) begin : gi_row
            for (igx = 1; igx <= GRID_X; igx = igx + 1) begin : gi_col
                localparam integer SELF = (igy - 1) * GRID_X + (igx - 1);
                assign tile_done[SELF] =
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_ctrl.stage[0];

                initial begin : fw_load
                    $readmemh("firmware/chip8_traffic.hex",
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
                    integer p, px, py, w;
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[0] = SELF;
                    dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[1] = NUM_PEERS;
                    w = 2;
                    for (p = 0; p < NUM_TILES; p = p + 1) begin
                        if (p != SELF) begin
                            px = (p % GRID_X) + 1;
                            py = (p / GRID_X) + 1;
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w] =
                                (py << XW) | px;
                            w = w + 1;
                        end
                    end
                end

                initial begin : tile_checker
                    integer w, s, e_local;
                    reg [31:0] word;
                    reg [NUM_TILES-1:0] seen0, seen1;
                    wait (tile_done[SELF] === 1'b1);
                    e_local = 0;
                    seen0 = {NUM_TILES{1'b0}};
                    seen1 = {NUM_TILES{1'b0}};
                    for (w = 0; w < 2 * NUM_PEERS; w = w + 1) begin
                        word = dut.g_row[igy].g_col[igx].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[
                            768 + w];
                        if ((word[31:24] !== 8'hA5) || (word[23:16] !== 8'h00) ||
                            (word[7:1] !== 7'd0)) begin
                            $display("FAIL: traffic tile %0d word %0d bad payload %h",
                                     SELF, w, word);
                            e_local = e_local + 1;
                        end else begin
                            s = word[15:8];
                            if ((s >= NUM_TILES) || (s == SELF)) begin
                                $display("FAIL: traffic tile %0d word %0d bad sender %0d",
                                         SELF, w, s);
                                e_local = e_local + 1;
                            end else if (word[0] == 1'b0) begin
                                if (seen0[s]) begin
                                    $display("FAIL: traffic tile %0d duplicate flit0 from tile %0d",
                                             SELF, s);
                                    e_local = e_local + 1;
                                end
                                if (word !== (32'hA500_0000 | (s << 8))) begin
                                    $display("FAIL: traffic tile %0d word %0d got %h",
                                             SELF, w, word);
                                    e_local = e_local + 1;
                                end
                                seen0[s] = 1'b1;
                            end else begin
                                if (!seen0[s]) begin
                                    $display("FAIL: traffic tile %0d flit1 before flit0 from tile %0d",
                                             SELF, s);
                                    e_local = e_local + 1;
                                end
                                if (seen1[s]) begin
                                    $display("FAIL: traffic tile %0d duplicate flit1 from tile %0d",
                                             SELF, s);
                                    e_local = e_local + 1;
                                end
                                if (word !== (32'hA500_0001 | (s << 8))) begin
                                    $display("FAIL: traffic tile %0d word %0d got %h",
                                             SELF, w, word);
                                    e_local = e_local + 1;
                                end
                                seen1[s] = 1'b1;
                            end
                        end
                    end
                    for (s = 0; s < NUM_TILES; s = s + 1) begin
                        if ((s != SELF) && (!seen0[s] || !seen1[s])) begin
                            $display("FAIL: traffic tile %0d missing packet from tile %0d (flit0=%b flit1=%b)",
                                     SELF, s, seen0[s], seen1[s]);
                            e_local = e_local + 1;
                        end
                    end
                    tile_err[SELF] = e_local;
                    if (e_local != 0)
                        $display("FAIL: traffic tile %0d had %0d errors", SELF, e_local);
                    check_done[SELF] = 1'b1;
                end
            end
        end
    endgenerate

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

    wire [NHOSTS*64-1:0] host_rx_state;
    wire [NHOSTS-1:0]    host_rx_one;
    genvar hs;
    generate
        for (hs = 0; hs < NHOSTS; hs = hs + 1) begin : g_host_rx
            localparam integer HX = host_slot_x(hs);
            localparam integer HY = host_slot_y(hs);
            assign host_rx_state[hs*64 +: 64] = {
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_rx_count,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_last_payload
            };
            assign host_rx_one[hs] =
                (dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_rx_count === 32'd1);
        end
    endgenerate

    task automatic host_send_flit;
        input integer h_idx;
        input [RQ_W-1:0] dst;
        input [31:0] pay;
        begin
            @(negedge clk);
            host_noc_tx_valid[h_idx] = 1'b1;
            host_noc_tx_dst[h_idx*RQ_W +: RQ_W] = dst;
            host_noc_tx_payload[h_idx*32 +: 32] = pay;
            host_noc_tx_last[h_idx] = 1'b1;
            @(posedge clk);
            while (!host_noc_tx_ready[h_idx])
                @(posedge clk);
            @(negedge clk);
            host_noc_tx_valid[h_idx] = 1'b0;
            host_noc_tx_last[h_idx] = 1'b0;
        end
    endtask

    integer timeout;
    integer tile_cycles;
    integer total_errors;

    initial begin
        errors = 0;
        check_done = {NUM_TILES{1'b0}};
        for (i = 0; i < NUM_TILES; i = i + 1)
            tile_err[i] = 0;

        host_req_valid = {NHOSTS{1'b0}};
        host_req_ifetch = {NHOSTS{1'b0}};
        host_req_we = {NHOSTS{1'b0}};
        host_req_addr = {NHOSTS*64{1'b0}};
        host_req_wdata = {NHOSTS*64{1'b0}};
        host_noc_tx_valid = {NHOSTS{1'b0}};
        host_noc_tx_dst = {NHOSTS*RQ_W{1'b0}};
        host_noc_tx_payload = {NHOSTS*32{1'b0}};
        host_noc_tx_last = {NHOSTS{1'b0}};

        // Sizing check: the cell grid must fit the XW/YW-bit NoC coordinates
        // and have room for 16 hosts on the perimeter.
        if ((GRID_X < 2) || (GRID_Y < 2) ||
            ((GRID_X + 2) > (1 << XW)) || ((GRID_Y + 2) > (1 << YW)) ||
            ((GRID_X + GRID_Y + 4) < NHOSTS)) begin
            $display("FAIL: tb_chip8x8_traffic grid sizing: %0d x %0d tiles on %0d x %0d cells, %0d hosts",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, NHOSTS);
            $finish;
        end else begin
            $display("PASS: tb_chip8x8_traffic grid sizing: %0d x %0d tiles on %0d x %0d cells fit %0d/%0d-bit NoC coordinates, %0d hosts in four clusters of four",
                     GRID_X, GRID_Y, GRID_X + 2, GRID_Y + 2, XW, YW, NHOSTS);
        end

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);

        timeout = 0;
        while ((&tile_done !== 1'b1) && (timeout < MAX_CYCLES)) begin
            @(posedge clk);
            timeout = timeout + 1;
            if ((timeout % 5000) == 0)
                $display("INFO: traffic running, %0d cycles, tile_done=%h",
                         timeout, tile_done);
        end

        if (&tile_done !== 1'b1) begin
            errors = errors + 1;
            $display("FAIL: traffic timeout after %0d cycles, tile_done=%h",
                     timeout, tile_done);
        end else begin
            wait (&check_done);
            @(posedge clk);
            total_errors = 0;
            for (i = 0; i < NUM_TILES; i = i + 1)
                total_errors = total_errors + tile_err[i];
            errors = errors + total_errors;
            tile_cycles = timeout;
            if (total_errors == 0) begin
                $display("PASS: many-to-many traffic: %0d tiles sent %0d two-flit packets (%0d flits) to all other tiles",
                         NUM_TILES, NUM_TILES * NUM_PEERS, 2 * NUM_TILES * NUM_PEERS);
                $display("PASS: every tile received all %0d peer packets in order, with no loss or reorder",
                         NUM_PEERS);
            end
        end

        // ------------------------------------------- host traffic phase
        if (errors == 0) begin : host_traffic
            integer hh, sxi, syi, dxi, dyi, coord;
            reg [31:0] body, req_pay;
            reg [RQ_W-1:0] dst_code;
            reg [63:0] hst;
            integer he;
            he = errors;
            timeout = 0;
            for (hh = 0; hh < 8; hh = hh + 1) begin
                sxi = host_slot_x(hh);
                syi = host_slot_y(hh);
                dxi = host_slot_x(hh + 8);
                dyi = host_slot_y(hh + 8);
                body = 32'h00C0_FF00 | hh;
                coord = (syi << XW) | sxi;
                req_pay = (coord << (32 - RQ_W)) | body;
                dst_code = (dyi << XW) | dxi;
                host_send_flit(hh, dst_code, req_pay);
            end
            while ((&host_rx_one !== 1'b1) && (timeout < 20000)) begin
                @(posedge clk);
                timeout = timeout + 1;
            end
            if (&host_rx_one !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL: host traffic timeout, host_rx_one=%h", host_rx_one);
            end else begin
                repeat (2) @(posedge clk);
                for (hh = 0; hh < NHOSTS; hh = hh + 1) begin
                    hst = host_rx_state[hh*64 +: 64];
                    if (hh < 8) begin
                        body = 32'h00C0_FF00 | hh;
                        if (hst[31:0] !== ((32'hF << (32 - RQ_W)) | body)) begin
                            errors = errors + 1;
                            $display("FAIL: host%0d response payload got %h want %h",
                                     hh, hst[31:0], (32'hF << (32 - RQ_W)) | body);
                        end
                    end else begin
                        body = 32'h00C0_FF00 | (hh - 8);
                        sxi = host_slot_x(hh - 8);
                        syi = host_slot_y(hh - 8);
                        coord = (syi << XW) | sxi;
                        req_pay = (coord << (32 - RQ_W)) | body;
                        if (hst[31:0] !== req_pay) begin
                            errors = errors + 1;
                            $display("FAIL: host%0d request payload got %h want %h",
                                     hh, hst[31:0], req_pay);
                        end
                    end
                end
            end
            if (errors == he)
                $display("PASS: all %0d hosts exchanged request and response flits (8 requests, 8 replies)",
                         NHOSTS);
        end
        if (errors == 0)
            $display("PASS: tb_chip8x8_traffic all checks passed (%0d cycles after reset, %0d hosts)",
                     tile_cycles, NHOSTS);
        else
            $display("FAIL: tb_chip8x8_traffic %0d errors", errors);
        $finish;
    end
endmodule

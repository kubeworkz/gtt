// tb_chip_blackhole.v - full Blackhole die grid test: 17x12 torus cells
// (14x10 Tensix tiles, 140 tiles) with 5-bit X and 4-bit Y NoC coordinates.
//
// Uses the current tile model:
//   - source tile (14,10) sends 4 words to sink tile (1,1) on NoC0 and NoC1;
//     the sink echoes both packets back across the grid
//   - source sends request flits to DRAM (0,10), ETH (14,0), host 0 (15,1)
//     and host 1 (15,2) and checks the 4 response flits
//   - host 0 sends a 2-flit packet to tile (1,10) and host 1 sends a 2-flit
//     packet to tile (14,1) on NoC0
//   - host 0 and host 1 cache hierarchy checks
//   - 16 big RISC-V hosts on the cell perimeter in four clusters of four:
//     all 16 hosts read/write through their cache hierarchy, and hosts 0..7
//     send request flits to hosts 8..15 that reply to the sender
`timescale 1ns/1ps
module tb_chip_blackhole;
    localparam TILE = 8;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 8;
    localparam GRID_X = 14;
    localparam GRID_Y = 10;
    localparam GRID_EXTRA_X = 1;
    localparam NHOSTS = 16;
    localparam XW = 5;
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
        .GRID_X(GRID_X), .GRID_Y(GRID_Y), .GRID_EXTRA_X(GRID_EXTRA_X),
        .NHOSTS(NHOSTS), .XW(XW), .YW(YW)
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

    // ------------------------------------------------------- firmware load
    // Source tile (14,10), sink tile (1,1), receiver tiles (14,1) and (1,10).
    // All other tiles and cores run the idle loop.
    genvar igy, igx;
    generate
        for (igy = 1; igy <= GRID_Y; igy = igy + 1) begin : gi_row
            for (igx = 1; igx <= GRID_X; igx = igx + 1) begin : gi_col
                if ((igy == GRID_Y) && (igx == GRID_X)) begin : g_src
                    initial begin
                        $readmemh("firmware/chipbh_src.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_src_n1.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
                    end
                end else if ((igy == 1) && (igx == 1)) begin : g_sink
                    initial begin
                        $readmemh("firmware/chipbh_sink.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_sink_n1.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
                    end
                end else if (((igy == GRID_Y) && (igx == 1)) ||
                             ((igy == 1) && (igx == GRID_X))) begin : g_rx
                    initial begin
                        $readmemh("firmware/chipbh_host_rx.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
                    end
                end else begin : g_idle
                    initial begin
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[0].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[1].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[2].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[3].u_core.u_imem.mem);
                        $readmemh("firmware/chipbh_idle.hex",
                            dut.g_row[igy].g_col[igx].g_tile.u_tile.g_core[4].u_core.u_imem.mem);
                    end
                end
            end
        end
    endgenerate


    wire [4:0] src_stage  = dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] sink_stage = dut.g_row[1].g_col[1].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] hrx0_stage = dut.g_row[GRID_Y].g_col[1].g_tile.u_tile.u_ctrl.stage;
    wire [4:0] hrx1_stage = dut.g_row[1].g_col[GRID_X].g_tile.u_tile.u_ctrl.stage;

    // ------------------------------------------------------- backdoor L1
    task src_l1_write;
        input [11:0] w;
        input [31:0] d;
        begin
            case (w[11:10])
            2'd0: dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w[9:0]] = d;
            2'd1: dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[1].u_sram.mem[w[9:0]] = d;
            2'd2: dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[2].u_sram.mem[w[9:0]] = d;
            default: dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[w[9:0]] = d;
            endcase
        end
    endtask

    function [31:0] src_l1_read;
        input [11:0] w;
        begin
            case (w[11:10])
            2'd0: src_l1_read = dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w[9:0]];
            2'd1: src_l1_read = dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[1].u_sram.mem[w[9:0]];
            2'd2: src_l1_read = dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[2].u_sram.mem[w[9:0]];
            default: src_l1_read = dut.g_row[GRID_Y].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[w[9:0]];
            endcase
        end
    endfunction

    function [31:0] sink_l1_read;
        input [11:0] w;
        begin
            case (w[11:10])
            2'd0: sink_l1_read = dut.g_row[1].g_col[1].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w[9:0]];
            2'd1: sink_l1_read = dut.g_row[1].g_col[1].g_tile.u_tile.u_l1.g_bank[1].u_sram.mem[w[9:0]];
            2'd2: sink_l1_read = dut.g_row[1].g_col[1].g_tile.u_tile.u_l1.g_bank[2].u_sram.mem[w[9:0]];
            default: sink_l1_read = dut.g_row[1].g_col[1].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[w[9:0]];
            endcase
        end
    endfunction

    function [31:0] rx0_l1_read;
        input [11:0] w;
        begin
            case (w[11:10])
            2'd0: rx0_l1_read = dut.g_row[GRID_Y].g_col[1].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w[9:0]];
            2'd1: rx0_l1_read = dut.g_row[GRID_Y].g_col[1].g_tile.u_tile.u_l1.g_bank[1].u_sram.mem[w[9:0]];
            2'd2: rx0_l1_read = dut.g_row[GRID_Y].g_col[1].g_tile.u_tile.u_l1.g_bank[2].u_sram.mem[w[9:0]];
            default: rx0_l1_read = dut.g_row[GRID_Y].g_col[1].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[w[9:0]];
            endcase
        end
    endfunction

    function [31:0] rx1_l1_read;
        input [11:0] w;
        begin
            case (w[11:10])
            2'd0: rx1_l1_read = dut.g_row[1].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[0].u_sram.mem[w[9:0]];
            2'd1: rx1_l1_read = dut.g_row[1].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[1].u_sram.mem[w[9:0]];
            2'd2: rx1_l1_read = dut.g_row[1].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[2].u_sram.mem[w[9:0]];
            default: rx1_l1_read = dut.g_row[1].g_col[GRID_X].g_tile.u_tile.u_l1.g_bank[3].u_sram.mem[w[9:0]];
            endcase
        end
    endfunction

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
    genvar hs;
    generate
        for (hs = 0; hs < NHOSTS; hs = hs + 1) begin : g_host_chk
            localparam integer HX = host_slot_x(hs);
            localparam integer HY = host_slot_y(hs);
            assign host_rx_state[hs*64 +: 64] = {
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_rx_count,
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.noc_last_payload
            };
            initial begin
                dut.g_row[HY].g_col[HX].g_node.g_host.u_host.backing_mem[128] =
                    64'hD00D_0000_0000_0000 | hs;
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
        input [RQ_W-1:0] dst;
        input [31:0]  payload;
        input         last;
        begin
            @(negedge clk);
            host_noc_tx_valid[h] = 1'b1;
            host_noc_tx_dst[h*RQ_W +: RQ_W] = dst;
            host_noc_tx_payload[h*32 +: 32] = payload;
            host_noc_tx_last[h] = last;
            @(posedge clk);
            while (!host_noc_tx_ready[h])
                @(posedge clk);
            @(negedge clk);
            host_noc_tx_valid[h] = 1'b0;
        end
    endtask

    integer i, k, timeout, hcl;
    reg [31:0] base_count [0:NHOSTS-1];
    reg [63:0] rd;
    reg [31:0] payload [0:3];
    reg [31:0] payload1 [0:3];

    initial begin
        errors = 0;

        // Sizing and tile-count checks: 14x10 = 140 tiles (full Blackhole die)
        // on a 17x12 cell torus, inside XW/YW-bit NoC coordinates.
        if ((GRID_X < 2) || (GRID_Y < 2) ||
            ((GRID_X + 2 + GRID_EXTRA_X) > (1 << XW)) ||
            ((GRID_Y + 2) > (1 << YW)) ||
            ((GRID_X * GRID_Y) != 140) ||
            ((GRID_Y + GRID_X + 4) < NHOSTS)) begin
            $display("FAIL: tb_chip_blackhole grid sizing: %0d x %0d tiles (%0d total) on %0d x %0d cells, %0d/%0d-bit coordinates, %0d hosts",
                     GRID_X, GRID_Y, GRID_X * GRID_Y,
                     GRID_X + 2 + GRID_EXTRA_X, GRID_Y + 2, XW, YW, NHOSTS);
            $finish;
        end else begin
            $display("PASS: tb_chip_blackhole grid sizing: %0d x %0d tiles (%0d total, full Blackhole die) on %0d x %0d cells fit %0d/%0d-bit NoC coordinates, %0d hosts in four clusters of four",
                     GRID_X, GRID_Y, GRID_X * GRID_Y,
                     GRID_X + 2 + GRID_EXTRA_X, GRID_Y + 2, XW, YW, NHOSTS);
        end

        host_req_valid = {NHOSTS{1'b0}};
        host_req_ifetch = {NHOSTS{1'b0}};
        host_req_we = {NHOSTS{1'b0}};
        host_req_addr = {NHOSTS*64{1'b0}};
        host_req_wdata = {NHOSTS*64{1'b0}};
        host_noc_tx_valid = {NHOSTS{1'b0}};
        host_noc_tx_dst = {NHOSTS*RQ_W{1'b0}};
        host_noc_tx_payload = {NHOSTS*32{1'b0}};
        host_noc_tx_last = {NHOSTS{1'b0}};

        // source payload in L1 words 0..3 (NoC0) and 4..7 (NoC1)
        for (k = 0; k < 4; k = k + 1) begin
            payload[k]  = 32'hC0DE_1000 + k;
            payload1[k] = 32'hC1DE_2000 + k;
            src_l1_write(k[11:0], payload[k]);
            src_l1_write(12'd4 + k, payload1[k]);
        end

        // host backing memory preload
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[0]  = 64'h0123_4567_89AB_CDEF;
        dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[64] = 64'h1111_2222_3333_4444;
        dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.backing_mem[2]  = 64'hFACE_B00C_0000_0002;

        repeat (5) @(posedge clk);
        @(negedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);

        // ------------------------------------------- host 0 cache hierarchy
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
        if ((dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_hits   !== 32'd1) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_misses !== 32'd1) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits   !== 32'd1) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses !== 32'd3) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits    !== 32'd1) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses  !== 32'd3) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses  !== 32'd3)) begin
            errors = errors + 1;
            $display("FAIL: host0 cache counters l1i %0d/%0d l1d %0d/%0d l2 %0d/%0d l3 %0d/%0d",
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_hits,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1i_misses,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_hits,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l1d_misses,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_hits,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l2_misses,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_hits,
                dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.l3_misses);
        end else begin
            $display("PASS: host0 cache hierarchy (L1I/L1D/L2/L3) hits and misses");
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

        // ------------------------------------------- all 16 hosts cache checks
        // Every host reads its own preloaded word at 0x400, then writes and
        // reads back a unique word at 0x408. Each host has its own backing
        // memory, so distinct values check the host slot mapping.
        begin : chk_all_hosts
            integer e;
            e = errors;
            for (hcl = 0; hcl < NHOSTS; hcl = hcl + 1) begin
                host_access(hcl, 1'b0, 1'b0, 64'h0000_0000_0000_0400, 64'd0, rd);
                if (rd !== (64'hD00D_0000_0000_0000 | hcl)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d read got %h want %h", hcl, rd,
                             64'hD00D_0000_0000_0000 | hcl);
                end
                host_access(hcl, 1'b0, 1'b1, 64'h0000_0000_0000_0408,
                            64'hA5A5_0000_0000_0000 | hcl, rd);
                host_access(hcl, 1'b0, 1'b0, 64'h0000_0000_0000_0408, 64'd0, rd);
                if (rd !== (64'hA5A5_0000_0000_0000 | hcl)) begin
                    errors = errors + 1;
                    $display("FAIL: host%0d write/read got %h want %h", hcl, rd,
                             64'hA5A5_0000_0000_0000 | hcl);
                end
            end
            if (errors == e)
                $display("PASS: all %0d hosts read/write through cache hierarchy with distinct backing data",
                         NHOSTS);
        end

        // ------------------------------------------- tile-to-tile NoC paths
        timeout = 0;
        while ((!(src_stage[3] && sink_stage[3] && src_stage[4] && sink_stage[4])) &&
               (timeout < 300000)) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (!(src_stage[3] && sink_stage[3] && src_stage[4] && sink_stage[4])) begin
            errors = errors + 1;
            $display("FAIL: timeout waiting for tb_chip_blackhole firmware stage src=%b sink=%b",
                     src_stage, sink_stage);
        end
        repeat (200) @(posedge clk);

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
                $display("PASS: tile (14,10) -> tile (1,1) 4-word NoC0 packet arrived");
        end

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
                $display("PASS: tile (1,1) -> tile (14,10) echo returned on NoC0");
        end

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
                $display("PASS: tile (14,10) -> tile (1,1) 4-word NoC1 packet arrived");
        end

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
                $display("PASS: tile (1,1) -> tile (14,10) echo returned on NoC1");
        end

        // Request-and-response: source tile got 4 endpoint replies
        begin : chk_resp
            integer e;
            e = errors;
            if (src_l1_read(12'd3854) !== 32'h06DE_AD01) begin
                $display("DRAM response word got %h want 06dead01", src_l1_read(12'd3854));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3855) !== 32'h0767_E702) begin
                $display("ETH response word got %h want 0767e702", src_l1_read(12'd3855));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3856) !== 32'h07C0_5703) begin
                $display("host0 response word got %h want 07c05703", src_l1_read(12'd3856));
                errors = errors + 1;
            end
            if (src_l1_read(12'd3857) !== 32'h07C0_5704) begin
                $display("host1 response word got %h want 07c05704", src_l1_read(12'd3857));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: source tile received DRAM/ETH/host0/host1 response flits");
        end

        // DRAM core (0,10) received its request flit
        if (dut.g_row[GRID_Y].g_col[0].g_node.g_dram.u_dram.mem[0] !== 32'hA75E_AD01) begin
            errors = errors + 1;
            $display("FAIL: DRAM core mem[0] = %h", dut.g_row[GRID_Y].g_col[0].g_node.g_dram.u_dram.mem[0]);
        end else begin
            $display("PASS: tile sent request flit to DRAM core (0,10)");
        end

        // Ethernet core (14,0) received its request flit
        if (dut.g_row[0].g_col[GRID_X].g_node.g_eth.u_eth.last_payload !== 32'hA767_E702) begin
            errors = errors + 1;
            $display("FAIL: ETH core last_payload = %h",
                     dut.g_row[0].g_col[GRID_X].g_node.g_eth.u_eth.last_payload);
        end else begin
            $display("PASS: tile sent request flit to Ethernet core (14,0)");
        end

        // Host 0 (15,1) NoC endpoint received its request flit
        if ((dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload !== 32'hA740_5703) ||
            (dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: host0 NoC endpoint count=%0d payload=%h",
                     dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count,
                     dut.g_row[1].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload);
        end else begin
            $display("PASS: tile sent request flit to big RISC-V host 0 (15,1)");
        end

        // Host 1 (15,2) NoC endpoint received its request flit
        if ((dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload !== 32'hA740_5704) ||
            (dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count === 32'd0)) begin
            errors = errors + 1;
            $display("FAIL: host1 NoC endpoint count=%0d payload=%h",
                     dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_rx_count,
                     dut.g_row[2].g_col[GRID_X+1].g_node.g_host.u_host.noc_last_payload);
        end else begin
            $display("PASS: tile sent request flit to big RISC-V host 1 (15,2)");
        end

        // ------------------------------------------- host-to-tile NoC paths
        // host 0 (15,1) -> tile (1,10): dst {x=1, y=10} -> (10<<5)|1 = 0x141
        host_send_flit(0, 9'h141, 32'hA110_0000, 1'b0);
        host_send_flit(0, 9'h141, 32'hA110_0001, 1'b1);
        // host 1 (15,2) -> tile (14,1): dst {x=14, y=1} -> (1<<5)|14 = 0x02E
        host_send_flit(1, 9'h02E, 32'hB220_0000, 1'b0);
        host_send_flit(1, 9'h02E, 32'hB220_0001, 1'b1);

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
                $display("host0 -> tile (1,10) word0 got %h", rx0_l1_read(12'd3840));
                errors = errors + 1;
            end
            if (rx0_l1_read(12'd3841) !== 32'hA110_0001) begin
                $display("host0 -> tile (1,10) word1 got %h", rx0_l1_read(12'd3841));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: host 0 -> tile (1,10) 2-word NoC0 packet arrived");
        end

        begin : chk_host1_tx
            integer e;
            e = errors;
            if (rx1_l1_read(12'd3840) !== 32'hB220_0000) begin
                $display("host1 -> tile (14,1) word0 got %h", rx1_l1_read(12'd3840));
                errors = errors + 1;
            end
            if (rx1_l1_read(12'd3841) !== 32'hB220_0001) begin
                $display("host1 -> tile (14,1) word1 got %h", rx1_l1_read(12'd3841));
                errors = errors + 1;
            end
            if (errors == e)
                $display("PASS: host 1 -> tile (14,1) 2-word NoC0 packet arrived");
        end

        // ------------------------------------------- host request/response
        // Hosts 0..7 send one request flit each to hosts 8..15. Each receiver
        // replies with tag 4'hF to the sender coordinate in the request.
        begin : host_exchange
            integer hh, sx, sy, dx, dy, coord, host_timeout;
            reg [31:0] body, req_pay, rsp_pay, mask;
            reg [RQ_W-1:0] dst_code;
            reg [63:0] hst;
            integer he;
            reg all_done;
            he = errors;
            mask = (32'h1 << (32 - RQ_W)) - 1;
            for (hh = 0; hh < NHOSTS; hh = hh + 1)
                base_count[hh] = host_rx_state[hh*64 + 32 +: 32];
            for (hh = 0; hh < 8; hh = hh + 1) begin
                sx = host_slot_x(hh);
                sy = host_slot_y(hh);
                dx = host_slot_x(hh + 8);
                dy = host_slot_y(hh + 8);
                body = 32'h00C0_FF00 | hh;
                coord = (sy << XW) | sx;
                req_pay = (coord << (32 - RQ_W)) | body;
                dst_code = (dy << XW) | dx;
                host_send_flit(hh, dst_code, req_pay, 1'b1);
            end
            host_timeout = 0;
            all_done = 1'b0;
            while (!all_done && (host_timeout < 20000)) begin
                @(posedge clk);
                host_timeout = host_timeout + 1;
                all_done = 1'b1;
                for (hh = 0; hh < NHOSTS; hh = hh + 1)
                    if (host_rx_state[hh*64 + 32 +: 32] !== base_count[hh] + 1)
                        all_done = 1'b0;
            end
            if (!all_done) begin
                errors = errors + 1;
                for (hh = 0; hh < NHOSTS; hh = hh + 1)
                    $display("FAIL: host%0d rx count got %0d want %0d", hh,
                             host_rx_state[hh*64 + 32 +: 32], base_count[hh] + 1);
            end else begin
                repeat (2) @(posedge clk);
                for (hh = 0; hh < NHOSTS; hh = hh + 1) begin
                    hst = host_rx_state[hh*64 +: 64];
                    if (hh < 8) begin
                        body = 32'h00C0_FF00 | hh;
                        rsp_pay = (32'hF << (32 - RQ_W)) | (body & mask);
                        if (hst[31:0] !== rsp_pay) begin
                            errors = errors + 1;
                            $display("FAIL: host%0d response payload got %h want %h",
                                     hh, hst[31:0], rsp_pay);
                        end
                    end else begin
                        body = 32'h00C0_FF00 | (hh - 8);
                        sx = host_slot_x(hh - 8);
                        sy = host_slot_y(hh - 8);
                        coord = (sy << XW) | sx;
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
            $display("PASS: tb_chip_blackhole all checks passed (%0d cycles after reset, %0d hosts)",
                     timeout, NHOSTS);
        else
            $display("FAIL: tb_chip_blackhole %0d errors", errors);
        $finish;
    end
endmodule

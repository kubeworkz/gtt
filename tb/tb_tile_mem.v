// tb_tile_mem.v - full-tile integration test with SRAM macros (MEM_MACRO=1):
// TILE=8, FPU_LANES=1, SFPU_LANES=1; SrcA/SrcB/Dst are sram_* macros.
//
// Flow exercised through the five firmware-driven cores:
//   TRISC0: unpack A (L1 words 0..31) -> SrcA, unpack B (L1 words 32..63) -> SrcB
//   TRISC1: FPU Dst = SrcA x SrcB, then SFPU GELU on Dst
//   TRISC2: 4 packers write Dst (bf16 pairs) to L1 words 64..95
//   BRISC : sends first 4 result words as a 4-flit NoC0 packet to tile (1,1)
//   NCRISC: receives 4 flits from NoC0 and stores them at L1 words 3840..3843
// The testbench injects the RX packet on the NoC0 W port and captures the TX
// packet on the NoC0 E port.
`timescale 1ns/1ps
module tb_tile_mem;
    localparam TILE = 8;
    localparam FPU_LANES = 1;
    localparam SFPU_LANES = 1;
    localparam MEM_MACRO = 1;
    localparam FLIT_W = 38;
    localparam N = TILE * TILE;

    reg clk = 1'b0;
    reg rst = 1'b1;

    reg  [4*FLIT_W-1:0] noc0_in_flit;
    reg  [3:0]          noc0_in_valid;
    wire [3:0]          noc0_in_ready;
    wire [4*FLIT_W-1:0] noc0_out_flit;
    wire [3:0]          noc0_out_valid;
    reg  [3:0]          noc0_out_ready;

    wire [4*FLIT_W-1:0] noc1_out_flit;
    wire [3:0]          noc1_out_valid;
    wire [3:0]          noc1_in_ready;

    reg [15:0] va [0:N-1];
    reg [15:0] vb [0:N-1];
    reg [15:0] vc [0:N-1];
    reg [31:0] exp_cw [0:N/2-1];
    reg [31:0] tx_flits [0:3];
    integer tx_cnt;
    integer i, k, errs, cycles, timeout;
    real got, want, diff;

    always #5 clk = ~clk;

    tensix_tile #(
        .TILE(TILE), .FPU_LANES(FPU_LANES), .SFPU_LANES(SFPU_LANES),
        .TILE_X(0), .TILE_Y(0), .L1_AW(12), .BANK_AW(10), .MEM_MACRO(MEM_MACRO)
    ) dut (
        .clk(clk), .rst(rst),
        .noc0_out_flit(noc0_out_flit), .noc0_out_valid(noc0_out_valid),
        .noc0_out_ready(noc0_out_ready),
        .noc0_in_flit(noc0_in_flit), .noc0_in_valid(noc0_in_valid),
        .noc0_in_ready(noc0_in_ready),
        .noc1_out_flit(noc1_out_flit), .noc1_out_valid(noc1_out_valid),
        .noc1_out_ready(4'hF),
        .noc1_in_flit({4*FLIT_W{1'b0}}), .noc1_in_valid(4'h0),
        .noc1_in_ready(noc1_in_ready)
    );

    // ------------------------------------------------------------ backdoor L1
    task l1_write;
        input [11:0] w;
        input [31:0] d;
        begin
            case (w[11:10])
            2'd0: dut.u_l1.g_bank[0].u_sram.mem[w[9:0]] = d;
            2'd1: dut.u_l1.g_bank[1].u_sram.mem[w[9:0]] = d;
            2'd2: dut.u_l1.g_bank[2].u_sram.mem[w[9:0]] = d;
            2'd3: dut.u_l1.g_bank[3].u_sram.mem[w[9:0]] = d;
            endcase
        end
    endtask

    function [31:0] l1_read;
        input [11:0] w;
        begin
            case (w[11:10])
            2'd0: l1_read = dut.u_l1.g_bank[0].u_sram.mem[w[9:0]];
            2'd1: l1_read = dut.u_l1.g_bank[1].u_sram.mem[w[9:0]];
            2'd2: l1_read = dut.u_l1.g_bank[2].u_sram.mem[w[9:0]];
            default: l1_read = dut.u_l1.g_bank[3].u_sram.mem[w[9:0]];
            endcase
        end
    endfunction

    function real bf2r;
        input [15:0] b;
        begin
            if (b[14:7] == 8'd0) bf2r = 0.0;
            else bf2r = $bitstoreal({b[15], ({3'b0, b[14:7]} + 11'd896), b[6:0], 45'd0});
        end
    endfunction

    // -------------------------------------------------------- TX capture (E)
    always @(posedge clk) begin
        if (!rst && noc0_out_valid[1] && noc0_out_ready[1]) begin
            if (tx_cnt < 4)
                tx_flits[tx_cnt] <= noc0_out_flit[1*FLIT_W +: 32];
            tx_cnt <= tx_cnt + 1;
        end
    end

    // -------------------------------------------------------- RX driver (W)
    reg [3:0] rx_valid_r;
    reg [4*FLIT_W-1:0] rx_flit_r;
    always @* begin
        noc0_in_valid = rx_valid_r;
        noc0_in_flit  = rx_flit_r;
    end

    initial begin
        noc0_out_ready = 4'hF;
        rx_valid_r = 4'h0;
        rx_flit_r  = {4*FLIT_W{1'b0}};
        tx_cnt = 0;
        for (i = 0; i < 4; i = i + 1) tx_flits[i] = 32'd0;

        $readmemh("firmware/brisc.hex",  dut.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/ncrisc.hex", dut.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/trisc0.hex", dut.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/trisc1.hex", dut.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/trisc2.hex", dut.g_core[4].u_core.u_imem.mem);

        $readmemh("sim/vectors/tile_a.hex", va);
        $readmemh("sim/vectors/tile_b.hex", vb);
        $readmemh("sim/vectors/tile_c.hex", vc);

        // L1 preload: A at words 0..N/2-1, B at words N/2..N-1, expected C words
        for (k = 0; k < N/2; k = k + 1) begin
            l1_write(k,            {va[2*k+1], va[2*k]});
            l1_write(N/2 + k,      {vb[2*k+1], vb[2*k]});
            exp_cw[k] = {vc[2*k+1], vc[2*k]};
        end

        repeat (20) @(posedge clk);
        rst = 1'b0;
        repeat (10) @(posedge clk);

        // inject 4-flit packet on NoC0 W port (index 3), dst (0,0)
        begin : inject
            integer f;
            reg [31:0] pl;
            for (f = 0; f < 4; f = f + 1) begin
                pl = 32'h1111_0000 + f;
                rx_valid_r = 4'b1000;
                rx_flit_r = {4*FLIT_W{1'b0}};
                rx_flit_r[3*FLIT_W +: FLIT_W] = {
                    (f == 0), (f == 3), 2'd0, 2'd0, pl
                };
                @(posedge clk);
                while (!noc0_in_ready[3]) @(posedge clk);
            end
            rx_valid_r = 4'b0000;
        end

        // wait for all five role bits in STAGE
        timeout = 0;
        while (dut.u_ctrl.stage != 5'h1F && timeout < 100000) begin
            @(posedge clk);
            timeout = timeout + 1;
        end
        if (dut.u_ctrl.stage != 5'h1F) begin
            $display("FAIL: timeout waiting for STAGE, stage=%b", dut.u_ctrl.stage);
            $display("      done=%b busy=%b", dut.u_ctrl.done, dut.u_ctrl.eng_busy);
            $finish;
        end
        repeat (20) @(posedge clk);

        // ------------------------------------------------------------ checks
        errs = 0;

        // 1. L1 result tile (words 64..95) vs expected bf16 GELU(C)
        for (k = 0; k < N/2; k = k + 1) begin
            begin : chk_c
                reg [31:0] w;
                w = l1_read(N + k);
                got = bf2r(w[15:0]);
                want = bf2r(exp_cw[k][15:0]);
                diff = got - want; if (diff < 0) diff = -diff;
                if (diff > 0.03 + 0.03 * (want < 0 ? -want : want)) begin
                    $display("L1 C[%0d] lo: got %h (%f) want %f", 2*k, w[15:0], got, want);
                    errs = errs + 1;
                end
                got = bf2r(w[31:16]);
                want = bf2r(exp_cw[k][31:16]);
                diff = got - want; if (diff < 0) diff = -diff;
                if (diff > 0.03 + 0.03 * (want < 0 ? -want : want)) begin
                    $display("L1 C[%0d] hi: got %h (%f) want %f", 2*k+1, w[31:16], got, want);
                    errs = errs + 1;
                end
            end
        end
        if (errs == 0) $display("PASS: L1 result tile matches GELU(C) within bf16 tolerance");

        // 2. TX packet (4 flits) == first 4 C words
        begin : chk_tx
            integer e0;
            e0 = errs;
            for (k = 0; k < 4; k = k + 1) begin
                if (tx_flits[k] !== l1_read(N + k)) begin
                    $display("TX flit %0d: got %h want %h", k, tx_flits[k], l1_read(N + k));
                    errs = errs + 1;
                end
            end
            if (errs == e0) $display("PASS: BRISC sent 4 result words on NoC0");
        end

        // 3. RX packet landed at L1 words 3840..3843
        begin : chk_rx
            integer e1;
            e1 = errs;
            for (k = 0; k < 4; k = k + 1) begin
                if (l1_read(3840 + k) !== (32'h1111_0000 + k)) begin
                    $display("RX word %0d: got %h want %h", k,
                             l1_read(3840 + k), 32'h1111_0000 + k);
                    errs = errs + 1;
                end
            end
            if (errs == e1) $display("PASS: NCRISC stored 4 NoC0 flits into L1");
        end

        if (errs == 0) $display("PASS: tb_tile_mem all checks passed (%0d cycles after reset)", timeout);
        else           $display("FAIL: tb_tile_mem %0d errors", errs);
        $finish;
    end
endmodule

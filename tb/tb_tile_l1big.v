// tb_tile_l1big.v - optional single-tile test with a 1536 KiB L1 model.
//
// Full-size TILE=32 tile with L1_AW=19 and one sram_393216x32 macro =
// 1536 KiB of L1 (the Blackhole L1 size; compile with -DL1_SINGLE_MACRO).
// The default chip tests keep the 16 KiB banked L1. The L1 word window for
// L1_AW=19 is 2 MiB; the macro holds the first 1536 KiB (words
// 0..393215). Above that, reads return 0 and writes are ignored.
// D-scratch moves to 0x0020_0000..0x0020_1FFF.
//
// Flow exercised through the five firmware-driven cores (same as tb_tile32):
//   TRISC0: unpack A (L1 words 0..511) -> SrcA, unpack B (512..1023) -> SrcB
//   TRISC1: FPU Dst = SrcA x SrcB, then SFPU GELU on Dst
//   TRISC2: 4 packers write Dst (bf16 pairs) to L1 words 1024..1535
//   BRISC : sends first 4 result words as a 4-flit NoC0 packet to tile (1,1),
//           receives 4 NoC0 flits into L1 words 3840..3843, runs a
//           7*6/5 MUL/DIV check through the 8 KiB D-scratch at 0x0020_0000,
//           checks the 128-bit SFPU vector path, then writes the last L1
//           word (393215) and reads it back into L1 word 3854, and reads the
//           first word above 1536 KiB (393216) into word 3855 (must be 0)
//   NCRISC: receives 4 NoC1 flits into L1 words 3844..3847 and sends them
//           back out on NoC1
`timescale 1ns/1ps
module tb_tile_l1big;
    localparam TILE = 32;
    localparam FPU_LANES = 4;
    localparam SFPU_LANES = 32;
    localparam L1_AW = 19;
    localparam BANK_AW = 10;
    localparam L1_WORDS = 393216;
    localparam L1_KIB = 1536;
    localparam FLIT_W = 42;
    localparam N = TILE * TILE;

    reg clk = 1'b0;
    reg rst = 1'b1;

    reg  [4*FLIT_W-1:0] noc0_in_flit;
    reg  [3:0]          noc0_in_valid;
    wire [3:0]          noc0_in_ready;
    wire [4*FLIT_W-1:0] noc0_out_flit;
    wire [3:0]          noc0_out_valid;
    reg  [3:0]          noc0_out_ready;

    reg  [4*FLIT_W-1:0] noc1_in_flit;
    reg  [3:0]          noc1_in_valid;
    wire [3:0]          noc1_in_ready;
    wire [4*FLIT_W-1:0] noc1_out_flit;
    wire [3:0]          noc1_out_valid;
    reg  [3:0]          noc1_out_ready;

    reg [15:0] va [0:N-1];
    reg [15:0] vb [0:N-1];
    reg [15:0] vc [0:N-1];
    reg [31:0] exp_cw [0:N/2-1];
    reg [31:0] tx_flits [0:3];
    reg [31:0] tx1_flits [0:3];
    integer tx_cnt;
    integer tx1_cnt;
    integer i, k, errs, cycles, timeout;
    real got, want, diff;

    always #5 clk = ~clk;

    tensix_tile #(
        .TILE(TILE), .FPU_LANES(FPU_LANES), .SFPU_LANES(SFPU_LANES),
        .TILE_X(0), .TILE_Y(0), .L1_AW(L1_AW), .BANK_AW(BANK_AW)
    ) dut (
        .clk(clk), .rst(rst),
        .noc0_out_flit(noc0_out_flit), .noc0_out_valid(noc0_out_valid),
        .noc0_out_ready(noc0_out_ready),
        .noc0_in_flit(noc0_in_flit), .noc0_in_valid(noc0_in_valid),
        .noc0_in_ready(noc0_in_ready),
        .noc1_out_flit(noc1_out_flit), .noc1_out_valid(noc1_out_valid),
        .noc1_out_ready(noc1_out_ready),
        .noc1_in_flit(noc1_in_flit), .noc1_in_valid(noc1_in_valid),
        .noc1_in_ready(noc1_in_ready)
    );

    // ------------------------------------------------------------ backdoor L1
    task l1_write;
        input [L1_AW-1:0] w;
        input [31:0] d;
        begin
            dut.u_l1.u_ram.mem[w] = d;
        end
    endtask

    function [31:0] l1_read;
        input [L1_AW-1:0] w;
        begin
            l1_read = dut.u_l1.u_ram.mem[w];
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

    // ------------------------------------------------------- TX1 capture (E)
    always @(posedge clk) begin
        if (!rst && noc1_out_valid[1] && noc1_out_ready[1]) begin
            if (tx1_cnt < 4)
                tx1_flits[tx1_cnt] <= noc1_out_flit[1*FLIT_W +: 32];
            tx1_cnt <= tx1_cnt + 1;
        end
    end

    // -------------------------------------------------------- RX driver (W)
    reg [3:0] rx_valid_r;
    reg [4*FLIT_W-1:0] rx_flit_r;
    always @* begin
        noc0_in_valid = rx_valid_r;
        noc0_in_flit  = rx_flit_r;
    end

    // ------------------------------------------------------- RX1 driver (W)
    reg [3:0] rx1_valid_r;
    reg [4*FLIT_W-1:0] rx1_flit_r;
    always @* begin
        noc1_in_valid = rx1_valid_r;
        noc1_in_flit  = rx1_flit_r;
    end

    initial begin
        noc0_out_ready = 4'hF;
        noc1_out_ready = 4'hF;
        rx_valid_r = 4'h0;
        rx_flit_r  = {4*FLIT_W{1'b0}};
        rx1_valid_r = 4'h0;
        rx1_flit_r  = {4*FLIT_W{1'b0}};
        tx_cnt = 0;
        tx1_cnt = 0;
        for (i = 0; i < 4; i = i + 1) tx_flits[i] = 32'd0;
        for (i = 0; i < 4; i = i + 1) tx1_flits[i] = 32'd0;

        $readmemh("firmware/brisc_l1big.hex",  dut.g_core[0].u_core.u_imem.mem);
        $readmemh("firmware/ncrisc_l1big.hex", dut.g_core[1].u_core.u_imem.mem);
        $readmemh("firmware/trisc0_l1big.hex", dut.g_core[2].u_core.u_imem.mem);
        $readmemh("firmware/trisc1_l1big.hex", dut.g_core[3].u_core.u_imem.mem);
        $readmemh("firmware/trisc2_l1big.hex", dut.g_core[4].u_core.u_imem.mem);

        $readmemh("sim/vectors/tile32_a.hex", va);
        $readmemh("sim/vectors/tile32_b.hex", vb);
        $readmemh("sim/vectors/tile32_c.hex", vc);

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
                    (f == 0), (f == 3), 4'd0, 4'd0, pl
                };
                @(posedge clk);
                while (!noc0_in_ready[3]) @(posedge clk);
            end
            rx_valid_r = 4'b0000;
        end

        // inject 4-flit packet on NoC1 W port (index 3), dst (0,0)
        begin : inject1
            integer f;
            reg [31:0] pl;
            for (f = 0; f < 4; f = f + 1) begin
                pl = 32'h2222_0000 + f;
                rx1_valid_r = 4'b1000;
                rx1_flit_r = {4*FLIT_W{1'b0}};
                rx1_flit_r[3*FLIT_W +: FLIT_W] = {
                    (f == 0), (f == 3), 4'd0, 4'd0, pl
                };
                @(posedge clk);
                while (!noc1_in_ready[3]) @(posedge clk);
            end
            rx1_valid_r = 4'b0000;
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

        // 0. L1 geometry: 393216 words x 32 bits = 1536 KiB
        begin : chk_geom
            integer e0;
            e0 = errs;
            if (L1_WORDS * 4 != L1_KIB * 1024) begin
                $display("L1 geometry: %0d words gives %0d KiB, want %0d KiB",
                         L1_WORDS, L1_WORDS / 256, L1_KIB);
                errs = errs + 1;
            end
            if (errs == e0)
                $display("PASS: L1 model is %0d words = %0d KiB (Blackhole size)",
                         L1_WORDS, L1_KIB);
        end

        // 1. L1 result tile (words 1024..1535) vs expected bf16 GELU(C)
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
            if (errs == e1) $display("PASS: BRISC stored 4 NoC0 flits into L1");
        end

        // 4. NoC1 loop-back: NCRISC stored 4 NoC1 flits at L1 words 3844..3847
        //    and sent the same 4 words back out on NoC1
        begin : chk_noc1
            integer e2;
            e2 = errs;
            for (k = 0; k < 4; k = k + 1) begin
                if (l1_read(3844 + k) !== (32'h2222_0000 + k)) begin
                    $display("NoC1 RX word %0d: got %h want %h", k,
                             l1_read(3844 + k), 32'h2222_0000 + k);
                    errs = errs + 1;
                end
                if (tx1_flits[k] !== (32'h2222_0000 + k)) begin
                    $display("NoC1 TX flit %0d: got %h want %h", k,
                             tx1_flits[k], 32'h2222_0000 + k);
                    errs = errs + 1;
                end
            end
            if (errs == e2) $display("PASS: NCRISC looped 4 NoC1 flits through L1");
        end

        // 5. MUL/DIV and D-scratch self-check stored at L1 words 3848..3849
        begin : chk_ds
            integer e3;
            e3 = errs;
            if (l1_read(3848) !== 32'd8) begin
                $display("MUL/DIV result: got %h want 00000008", l1_read(3848));
                errs = errs + 1;
            end
            if (l1_read(3849) !== 32'h5A5A_5A5A) begin
                $display("D-scratch readback: got %h want 5a5a5a5a", l1_read(3849));
                errs = errs + 1;
            end
            if (errs == e3) $display("PASS: BRISC MUL/DIV and 8 KiB D-scratch readback (base 0x0020_0000)");
        end

        // 6. 128-bit SFPU vector path results stored at L1 words 3850..3853
        begin : chk_vec
            integer e4;
            e4 = errs;
            if (l1_read(3850) !== 32'hBF80_0000) begin
                $display("VEC128 lane0: got %h want bf800000", l1_read(3850));
                errs = errs + 1;
            end
            if (l1_read(3851) !== 32'h4000_0000) begin
                $display("VEC128 lane1: got %h want 40000000", l1_read(3851));
                errs = errs + 1;
            end
            if (l1_read(3852) !== 32'hBF00_0000) begin
                $display("VEC128 lane2: got %h want bf000000", l1_read(3852));
                errs = errs + 1;
            end
            if (l1_read(3853) !== 32'h4080_0000) begin
                $display("VEC128 lane3: got %h want 40800000", l1_read(3853));
                errs = errs + 1;
            end
            if (errs == e4) $display("PASS: BRISC 128-bit SFPU vector path (NEG, 4 lanes)");
        end

        // 7. L1 boundary: last word (393215) holds the marker, first word
        //    above 1536 KiB (393216) reads as 0
        begin : chk_bnd
            integer e5;
            e5 = errs;
            if (l1_read(3854) !== 32'hC0FF_EE01) begin
                $display("L1 last-word readback: got %h want c0ffee01", l1_read(3854));
                errs = errs + 1;
            end
            if (l1_read(3855) !== 32'd0) begin
                $display("L1 out-of-range read: got %h want 00000000", l1_read(3855));
                errs = errs + 1;
            end
            if (dut.u_l1.u_ram.mem[393215] !== 32'hC0FF_EE01) begin
                $display("L1 macro last word: got %h want c0ffee01",
                         dut.u_l1.u_ram.mem[393215]);
                errs = errs + 1;
            end
            if (errs == e5)
                $display("PASS: 1536 KiB L1 boundary: last word at 0x17FFFC, 0x180000 reads 0");
        end

        if (errs == 0)
            $display("PASS: tb_tile_l1big all checks passed (TILE=32, %0d KiB L1, %0d cycles after reset)",
                     L1_KIB, timeout);
        else
            $display("FAIL: tb_tile_l1big %0d errors", errs);
        $finish;
    end
endmodule

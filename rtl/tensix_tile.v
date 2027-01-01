// tensix_tile.v - clean-room Tensix-style tile (scaled replica, one tile).
//
// Blocks:
//   - 5 x PicoRV32 control cores (RV32I + M): BRISC(0), NCRISC(1),
//     TRISC0(2), TRISC1(3), TRISC2(4); each core has an 8 KiB D-scratch
//   - 2 x unpacker  (L1 -> SrcA, L1 -> SrcB)
//   - FPU matrix engine (Dst = SrcA x SrcB, bf16 inputs, fp32 Dst)
//   - SFPU vector engine (element-wise activations on Dst)
//   - 4 x packer    (Dst -> L1, bf16 paired)
//   - L1 scratchpad: 4 banks x sram_1024x32 = 16 KiB, 11-master arbiter
//     (compile with -DL1_SINGLE_MACRO and L1_AW=19 for the 1536 KiB single
//     sram_393216x32 L1 model; see tb_tile_l1big.v)
//   - 2 x 5-port torus XY router (NoC0, NoC1); NoC0 local port is wired to
//     BRISC (core 0) and NoC1 local port is wired to NCRISC (core 1),
//     both through the tile control FIFO registers
//
// Storage:
//   MEM_MACRO=0 (default): SrcA, SrcB and Dst are flop arrays.
//   MEM_MACRO=1: SrcA, SrcB and Dst are SRAM macros.
//     TILE <= 8: sram_64x32_1w5r (requires FPU_LANES = 1, SFPU_LANES = 1).
//     TILE > 8:  sram_4096x32_nr for SrcA/SrcB (FPU_LANES read ports) and
//                sram_dst_4096x32 for Dst (SFPU_LANES wide read/write,
//                4 packer read ports). Use L1_AW=14 with 16 L1 banks for
//                TILE=64.
// SrcA/SrcB are 32-bit word files: bf16 in bits [15:0] (unpacker fmt 0..2)
// or native fp32 (unpacker fmt 3, FPU_CFG bit0 = 1).
// TILE=32 is the Blackhole tile size; the synthesis configuration uses a
// smaller TILE to fit the placeholder ASAP5 cell library. A scaled-up
// TILE=64 configuration is tested in tb_tile64.v.
module tensix_tile #(
    parameter TILE       = 32,
    parameter FPU_LANES  = 4,
    parameter SFPU_LANES = 32,
    parameter TILE_X     = 0,
    parameter TILE_Y     = 0,
    parameter L1_AW      = 12,
    parameter BANK_AW    = 10,
    parameter MEM_MACRO  = 0,
    parameter XW         = 4,
    parameter YW         = 4
) (
    input  wire                 clk,
    input  wire                 rst,
    // NoC0 router ports: directions N, E, S, W (index 0..3)
    output wire [4*(34+XW+YW)-1:0] noc0_out_flit,
    output wire [3:0]           noc0_out_valid,
    input  wire [3:0]           noc0_out_ready,
    input  wire [4*(34+XW+YW)-1:0] noc0_in_flit,
    input  wire [3:0]           noc0_in_valid,
    output wire [3:0]           noc0_in_ready,
    // NoC1 router ports
    output wire [4*(34+XW+YW)-1:0] noc1_out_flit,
    output wire [3:0]           noc1_out_valid,
    input  wire [3:0]           noc1_out_ready,
    input  wire [4*(34+XW+YW)-1:0] noc1_in_flit,
    input  wire [3:0]           noc1_in_valid,
    output wire [3:0]           noc1_in_ready
);
    localparam SRC_AW = 2 * $clog2(TILE);
    localparam DST_AW = 2 * $clog2(TILE);
    localparam NELEMS = TILE * TILE;
    localparam PACKERS = 4;
    localparam NCORES = 5;
    localparam NREQ = 11;
    localparam FLIT_W = 34 + XW + YW;

    // ------------------------------------------------------------ core nets
    wire [NCORES-1:0]          c_l1_req, c_l1_we, c_l1_gnt, c_l1_rvalid;
    wire [NCORES*L1_AW-1:0]    c_l1_addr;
    wire [NCORES*32-1:0]       c_l1_wdata, c_l1_rdata;
    wire [NCORES-1:0]          c_ctrl_rd, c_ctrl_we;
    wire [NCORES*8-1:0]        c_ctrl_raddr, c_ctrl_waddr;
    wire [NCORES*32-1:0]       c_ctrl_rdata, c_ctrl_wdata;
    wire [NCORES-1:0]          c_halted;

    // L1 arbiter request vectors
    wire [NREQ-1:0]            l1_req, l1_we, l1_gnt, l1_rvalid;
    wire [NREQ*L1_AW-1:0]      l1_addr;
    wire [NREQ*32-1:0]         l1_wdata, l1_rdata;

    // unpackers
    wire [1:0]                 u_busy, u_done, u_start;
    wire [2*L1_AW-1:0]         u_base;
    wire [3:0]                 u_cfg;
    wire [1:0]                 u_req, u_gnt, u_rvalid;
    wire [2*L1_AW-1:0]         u_l1_addr;
    wire [2*32-1:0]            u_l1_rdata;
    wire [1:0]                 u_wr_en;
    wire [2*SRC_AW-1:0]        u_wr_idx;
    wire [2*32-1:0]            u_wr_data;

    // packers
    wire [3:0]                 p_busy, p_done, p_start;
    wire [4*L1_AW-1:0]         p_base;
    wire [7:0]                 p_cfg;
    wire [3:0]                 p_req, p_gnt;
    wire [4*L1_AW-1:0]         p_l1_addr;
    wire [4*32-1:0]            p_l1_wdata;
    wire [4*DST_AW-1:0]        p_rd_idx;
    wire [4*32-1:0]            p_rd_data;

    // FPU
    wire                       fpu_busy, fpu_done, fpu_start;
    wire                       fpu_dst_we;
    wire [DST_AW-1:0]          fpu_dst_widx;
    wire [31:0]                fpu_dst_wdata;
    wire [FPU_LANES*SRC_AW-1:0] fpu_sa_idx, fpu_sb_idx;
    wire [FPU_LANES*32-1:0]    fpu_sa_rdata, fpu_sb_rdata;
    wire                       fpu_fp32;

    // 128-bit SFPU vector path
    wire                       vec128_start, vec128_busy, vec128_done;
    wire [2:0]                 vec128_op;
    wire [127:0]               vec128_in, vec128_out;

    // SFPU
    wire                       sfpu_busy, sfpu_done, sfpu_start;
    wire [2:0]                 sfpu_op;
    wire                       sfpu_we;
    wire [DST_AW-1:0]          sfpu_rbase, sfpu_wbase;
    wire [SFPU_LANES*32-1:0]   sfpu_rdata, sfpu_wdata;

    // register files (used when MEM_MACRO=0)
    reg  [31:0]                src_a [0:NELEMS-1];
    reg  [31:0]                src_b [0:NELEMS-1];
    reg  [31:0]                dst   [0:NELEMS-1];

    // SRAM macro read data (used when MEM_MACRO=1)
    wire [31:0]                src_a_m_rd, src_b_m_rd;
    wire [5*32-1:0]            dst_m_rd;
    // wide SRAM macro read data (MEM_MACRO=1 and TILE > 8)
    wire [FPU_LANES*32-1:0]    src_a_m_wide, src_b_m_wide;
    wire [SFPU_LANES*32-1:0]   dst_sfpu_wide;

    // NoC control bridges (index 0 = NoC0 to BRISC, index 1 = NoC1 to NCRISC)
    wire [1:0]                 ctrl_rx_valid, ctrl_rx_ready;
    wire [2*32-1:0]            ctrl_rx_data;
    wire [1:0]                 ctrl_tx_valid, ctrl_tx_ready;
    wire [2*FLIT_W-1:0]        ctrl_tx_flit;

    genvar gi, gl, gp, gd;
    integer dl;

    // ------------------------------------------------------------- 5 cores
    generate
        for (gi = 0; gi < NCORES; gi = gi + 1) begin : g_core
            riscv_core #(.IMEM_AW(9), .L1_AW(L1_AW)) u_core (
                .clk(clk), .rst(rst),
                .l1_req(c_l1_req[gi]), .l1_we(c_l1_we[gi]),
                .l1_addr(c_l1_addr[gi*L1_AW +: L1_AW]),
                .l1_wdata(c_l1_wdata[gi*32 +: 32]),
                .l1_gnt(c_l1_gnt[gi]),
                .l1_rdata(c_l1_rdata[gi*32 +: 32]),
                .l1_rvalid(c_l1_rvalid[gi]),
                .ctrl_rd(c_ctrl_rd[gi]), .ctrl_raddr(c_ctrl_raddr[gi*8 +: 8]),
                .ctrl_rdata(c_ctrl_rdata[gi*32 +: 32]),
                .ctrl_we(c_ctrl_we[gi]), .ctrl_waddr(c_ctrl_waddr[gi*8 +: 8]),
                .ctrl_wdata(c_ctrl_wdata[gi*32 +: 32]),
                .halted(c_halted[gi])
            );
            assign l1_req[gi]   = c_l1_req[gi];
            assign l1_we[gi]    = c_l1_we[gi];
            assign l1_addr[gi*L1_AW +: L1_AW] = c_l1_addr[gi*L1_AW +: L1_AW];
            assign l1_wdata[gi*32 +: 32]      = c_l1_wdata[gi*32 +: 32];
            assign c_l1_gnt[gi]    = l1_gnt[gi];
            assign c_l1_rvalid[gi] = l1_rvalid[gi];
            assign c_l1_rdata[gi*32 +: 32] = l1_rdata[gi*32 +: 32];
        end
    endgenerate

    // ---------------------------------------------------------- two unpackers
    generate
        for (gi = 0; gi < 2; gi = gi + 1) begin : g_unpack
            unpacker #(.TILE(TILE), .L1_AW(L1_AW), .SRC_AW(SRC_AW)) u_unpack (
                .clk(clk), .rst(rst),
                .start(u_start[gi]),
                .base_addr(u_base[gi*L1_AW +: L1_AW]),
                .fmt(u_cfg[gi*2 +: 2]),
                .busy(u_busy[gi]), .done(u_done[gi]),
                .l1_req(u_req[gi]),
                .l1_addr(u_l1_addr[gi*L1_AW +: L1_AW]),
                .l1_gnt(u_gnt[gi]),
                .l1_rdata(u_l1_rdata[gi*32 +: 32]),
                .l1_rvalid(u_rvalid[gi]),
                .wr_en(u_wr_en[gi]),
                .wr_idx(u_wr_idx[gi*SRC_AW +: SRC_AW]),
                .wr_data(u_wr_data[gi*32 +: 32])
            );
            assign l1_req[5+gi]   = u_req[gi];
            assign l1_we[5+gi]    = 1'b0;
            assign l1_addr[(5+gi)*L1_AW +: L1_AW] = u_l1_addr[gi*L1_AW +: L1_AW];
            assign l1_wdata[(5+gi)*32 +: 32]      = 32'd0;
            assign u_gnt[gi]      = l1_gnt[5+gi];
            assign u_rvalid[gi]   = l1_rvalid[5+gi];
            assign u_l1_rdata[gi*32 +: 32] = l1_rdata[(5+gi)*32 +: 32];
        end
    endgenerate

    // ----------------------------------------------------------- four packers
    generate
        for (gp = 0; gp < PACKERS; gp = gp + 1) begin : g_pack
            localparam [1:0] PID = gp;
            packer #(.TILE(TILE), .PACKERS(PACKERS), .L1_AW(L1_AW), .DST_AW(DST_AW)) u_pack (
                .clk(clk), .rst(rst),
                .start(p_start[gp]),
                .base_addr(p_base[gp*L1_AW +: L1_AW]),
                .pidx(PID),
                .busy(p_busy[gp]), .done(p_done[gp]),
                .rd_idx(p_rd_idx[gp*DST_AW +: DST_AW]),
                .rd_data(p_rd_data[gp*32 +: 32]),
                .l1_req(p_req[gp]), .l1_we(),
                .l1_addr(p_l1_addr[gp*L1_AW +: L1_AW]),
                .l1_wdata(p_l1_wdata[gp*32 +: 32]),
                .l1_gnt(p_gnt[gp])
            );
            assign l1_req[7+gp]   = p_req[gp];
            assign l1_we[7+gp]    = 1'b1;
            assign l1_addr[(7+gp)*L1_AW +: L1_AW] = p_l1_addr[gp*L1_AW +: L1_AW];
            assign l1_wdata[(7+gp)*32 +: 32]      = p_l1_wdata[gp*32 +: 32];
            assign p_gnt[gp]      = l1_gnt[7+gp];
            if (MEM_MACRO) begin : g_rd_macro
                assign p_rd_data[gp*32 +: 32] = dst_m_rd[gp*32 +: 32];
            end else begin : g_rd_ff
                assign p_rd_data[gp*32 +: 32] = dst[p_rd_idx[gp*DST_AW +: DST_AW]];
            end
        end
    endgenerate

    // ------------------------------------------------------------ L1
    // Default: 4 banks x sram_1024x32 = 16 KiB (l1_arbiter).
    // -DL1_SINGLE_MACRO: one sram_393216x32 = 1536 KiB (l1_arbiter_big),
    // used only by tb_tile_l1big with L1_AW=19.
`ifdef L1_SINGLE_MACRO
    l1_arbiter_big #(.N(NREQ), .L1_AW(L1_AW)) u_l1 (
        .clk(clk), .rst(rst),
        .req(l1_req), .we(l1_we), .addr(l1_addr), .wdata(l1_wdata),
        .gnt(l1_gnt), .rdata(l1_rdata), .rvalid(l1_rvalid)
    );
`else
    l1_arbiter #(.N(NREQ), .L1_AW(L1_AW), .BANK_AW(BANK_AW)) u_l1 (
        .clk(clk), .rst(rst),
        .req(l1_req), .we(l1_we), .addr(l1_addr), .wdata(l1_wdata),
        .gnt(l1_gnt), .rdata(l1_rdata), .rvalid(l1_rvalid)
    );
`endif

    // --------------------------------------------------- SrcA / SrcB files
    generate
        if (MEM_MACRO) begin : g_src_mem
            if (TILE <= 8) begin : g_m64
                sram_64x32_1w5r u_src_a (
                    .clk(clk), .wen(u_wr_en[0]),
                    .waddr({{(6-SRC_AW){1'b0}}, u_wr_idx[0 +: SRC_AW]}),
                    .wdata(u_wr_data[0 +: 32]),
                    .raddr0({{(6-SRC_AW){1'b0}}, fpu_sa_idx[0 +: SRC_AW]}),
                    .raddr1(6'd0), .raddr2(6'd0), .raddr3(6'd0), .raddr4(6'd0),
                    .rdata0(src_a_m_rd), .rdata1(), .rdata2(), .rdata3(), .rdata4()
                );
                sram_64x32_1w5r u_src_b (
                    .clk(clk), .wen(u_wr_en[1]),
                    .waddr({{(6-SRC_AW){1'b0}}, u_wr_idx[SRC_AW +: SRC_AW]}),
                    .wdata(u_wr_data[32 +: 32]),
                    .raddr0({{(6-SRC_AW){1'b0}}, fpu_sb_idx[0 +: SRC_AW]}),
                    .raddr1(6'd0), .raddr2(6'd0), .raddr3(6'd0), .raddr4(6'd0),
                    .rdata0(src_b_m_rd), .rdata1(), .rdata2(), .rdata3(), .rdata4()
                );
            end else begin : g_m4096
`ifdef SYNTHESIS
                sram_4096x32_nr u_src_a (
                    .clk(clk), .wen(u_wr_en[0]),
                    .waddr(u_wr_idx[0 +: SRC_AW]),
                    .wdata(u_wr_data[0 +: 32]),
                    .raddr(fpu_sa_idx),
                    .rdata(src_a_m_wide)
                );
                sram_4096x32_nr u_src_b (
                    .clk(clk), .wen(u_wr_en[1]),
                    .waddr(u_wr_idx[SRC_AW +: SRC_AW]),
                    .wdata(u_wr_data[32 +: 32]),
                    .raddr(fpu_sb_idx),
                    .rdata(src_b_m_wide)
                );
`else
                sram_4096x32_nr #(.AW(SRC_AW), .NR(FPU_LANES)) u_src_a (
                    .clk(clk), .wen(u_wr_en[0]),
                    .waddr(u_wr_idx[0 +: SRC_AW]),
                    .wdata(u_wr_data[0 +: 32]),
                    .raddr(fpu_sa_idx),
                    .rdata(src_a_m_wide)
                );
                sram_4096x32_nr #(.AW(SRC_AW), .NR(FPU_LANES)) u_src_b (
                    .clk(clk), .wen(u_wr_en[1]),
                    .waddr(u_wr_idx[SRC_AW +: SRC_AW]),
                    .wdata(u_wr_data[32 +: 32]),
                    .raddr(fpu_sb_idx),
                    .rdata(src_b_m_wide)
                );
`endif
            end
        end else begin : g_src_ff
            always @(posedge clk) begin
                if (u_wr_en[0]) src_a[u_wr_idx[0 +: SRC_AW]] <= u_wr_data[0 +: 32];
                if (u_wr_en[1]) src_b[u_wr_idx[SRC_AW +: SRC_AW]] <= u_wr_data[32 +: 32];
            end
        end
    endgenerate

    generate
        for (gl = 0; gl < FPU_LANES; gl = gl + 1) begin : g_src_rd
            if (MEM_MACRO) begin : g_m
                if (TILE <= 8) begin : g_small
                    if (gl == 0) begin : g0
                        assign fpu_sa_rdata[31:0] = src_a_m_rd;
                        assign fpu_sb_rdata[31:0] = src_b_m_rd;
                    end else begin : gn
                        assign fpu_sa_rdata[gl*32 +: 32] = 32'd0;
                        assign fpu_sb_rdata[gl*32 +: 32] = 32'd0;
                    end
                end else begin : g_wide
                    assign fpu_sa_rdata[gl*32 +: 32] = src_a_m_wide[gl*32 +: 32];
                    assign fpu_sb_rdata[gl*32 +: 32] = src_b_m_wide[gl*32 +: 32];
                end
            end else begin : g_f
                assign fpu_sa_rdata[gl*32 +: 32] =
                    src_a[fpu_sa_idx[gl*SRC_AW +: SRC_AW]];
                assign fpu_sb_rdata[gl*32 +: 32] =
                    src_b[fpu_sb_idx[gl*SRC_AW +: SRC_AW]];
            end
        end
    endgenerate

    // ------------------------------------------------------------- FPU
    // Reduced-cell TILE=64 experiment: BLACKBOX_FPU_SFPU selects generated
    // fixed-width stubs and drops the parameter override.
`ifdef BLACKBOX_FPU_SFPU
`define FPU_INST_PARAMS
`define SFPU_INST_PARAMS
`else
`define FPU_INST_PARAMS #(.TILE(TILE), .LANES(FPU_LANES), .SRC_AW(SRC_AW), .DST_AW(DST_AW))
`define SFPU_INST_PARAMS #(.TILE(TILE), .LANES(SFPU_LANES), .DST_AW(DST_AW))
`endif
    fpu_matmul `FPU_INST_PARAMS u_fpu (
        .clk(clk), .rst(rst), .start(fpu_start), .fp32_in(fpu_fp32),
        .busy(fpu_busy), .done(fpu_done),
        .sa_idx(fpu_sa_idx), .sa_rdata(fpu_sa_rdata),
        .sb_idx(fpu_sb_idx), .sb_rdata(fpu_sb_rdata),
        .dst_we(fpu_dst_we), .dst_widx(fpu_dst_widx), .dst_wdata(fpu_dst_wdata)
    );

    // ------------------------------------------------------------- SFPU
    sfpu `SFPU_INST_PARAMS u_sfpu (
        .clk(clk), .rst(rst), .start(sfpu_start), .op(sfpu_op),
        .busy(sfpu_busy), .done(sfpu_done),
        .rbase(sfpu_rbase), .rdata(sfpu_rdata),
        .we(sfpu_we), .wbase(sfpu_wbase), .wdata(sfpu_wdata),
        .v_start(vec128_start), .v_op(vec128_op), .v_in(vec128_in),
        .v_out(vec128_out), .v_busy(vec128_busy), .v_done(vec128_done)
    );
`undef FPU_INST_PARAMS
`undef SFPU_INST_PARAMS

    generate
        for (gl = 0; gl < SFPU_LANES; gl = gl + 1) begin : g_dst_rd
            if (MEM_MACRO) begin : g_m
                if (TILE <= 8) begin : g_small
                    if (gl == 0) begin : g0
                        assign sfpu_rdata[31:0] = dst_m_rd[4*32 +: 32];
                    end else begin : gn
                        assign sfpu_rdata[gl*32 +: 32] = 32'd0;
                    end
                end else begin : g_wide
                    assign sfpu_rdata[gl*32 +: 32] = dst_sfpu_wide[gl*32 +: 32];
                end
            end else begin : g_f
                assign sfpu_rdata[gl*32 +: 32] = dst[sfpu_rbase + gl];
            end
        end
    endgenerate

    // ---------------------------------------------------------- Dst storage
    generate
        if (MEM_MACRO) begin : g_dst_mem
            if (TILE <= 8) begin : g_m64
                // 1 write port (FPU or SFPU), 4 packer read ports + 1 SFPU read port
                sram_64x32_1w5r u_dst (
                    .clk(clk),
                    .wen(sfpu_we | fpu_dst_we),
                    .waddr(sfpu_we ? sfpu_wbase : fpu_dst_widx),
                    .wdata(sfpu_we ? sfpu_wdata[31:0] : fpu_dst_wdata),
                    .raddr0(p_rd_idx[0*DST_AW +: DST_AW]), .rdata0(dst_m_rd[0*32 +: 32]),
                    .raddr1(p_rd_idx[1*DST_AW +: DST_AW]), .rdata1(dst_m_rd[1*32 +: 32]),
                    .raddr2(p_rd_idx[2*DST_AW +: DST_AW]), .rdata2(dst_m_rd[2*32 +: 32]),
                    .raddr3(p_rd_idx[3*DST_AW +: DST_AW]), .rdata3(dst_m_rd[3*32 +: 32]),
                    .raddr4(sfpu_rbase), .rdata4(dst_m_rd[4*32 +: 32])
                );
            end else begin : g_m4096
`ifdef SYNTHESIS
                sram_dst_4096x32 u_dst (
                    .clk(clk),
                    .fpu_we(fpu_dst_we && !sfpu_we),
                    .fpu_widx(fpu_dst_widx),
                    .fpu_wdata(fpu_dst_wdata),
                    .sfpu_we(sfpu_we),
                    .sfpu_wbase(sfpu_wbase),
                    .sfpu_wdata(sfpu_wdata),
                    .raddr0(p_rd_idx[0*DST_AW +: DST_AW]), .rdata0(dst_m_rd[0*32 +: 32]),
                    .raddr1(p_rd_idx[1*DST_AW +: DST_AW]), .rdata1(dst_m_rd[1*32 +: 32]),
                    .raddr2(p_rd_idx[2*DST_AW +: DST_AW]), .rdata2(dst_m_rd[2*32 +: 32]),
                    .raddr3(p_rd_idx[3*DST_AW +: DST_AW]), .rdata3(dst_m_rd[3*32 +: 32]),
                    .sfpu_rbase(sfpu_rbase),
                    .sfpu_rdata(dst_sfpu_wide)
                );
`else
                sram_dst_4096x32 #(.AW(DST_AW), .LANES(SFPU_LANES)) u_dst (
                    .clk(clk),
                    .fpu_we(fpu_dst_we && !sfpu_we),
                    .fpu_widx(fpu_dst_widx),
                    .fpu_wdata(fpu_dst_wdata),
                    .sfpu_we(sfpu_we),
                    .sfpu_wbase(sfpu_wbase),
                    .sfpu_wdata(sfpu_wdata),
                    .raddr0(p_rd_idx[0*DST_AW +: DST_AW]), .rdata0(dst_m_rd[0*32 +: 32]),
                    .raddr1(p_rd_idx[1*DST_AW +: DST_AW]), .rdata1(dst_m_rd[1*32 +: 32]),
                    .raddr2(p_rd_idx[2*DST_AW +: DST_AW]), .rdata2(dst_m_rd[2*32 +: 32]),
                    .raddr3(p_rd_idx[3*DST_AW +: DST_AW]), .rdata3(dst_m_rd[3*32 +: 32]),
                    .sfpu_rbase(sfpu_rbase),
                    .sfpu_rdata(dst_sfpu_wide)
                );
`endif
            end
        end else begin : g_dst_ff
            always @(posedge clk) begin
                if (sfpu_we) begin
                    for (dl = 0; dl < SFPU_LANES; dl = dl + 1)
                        dst[sfpu_wbase + dl] <= sfpu_wdata[dl*32 +: 32];
                end else if (fpu_dst_we) begin
                    dst[fpu_dst_widx] <= fpu_dst_wdata;
                end
            end
        end
    endgenerate

    // --------------------------------------------------------- control regs
    tile_ctrl #(.L1_AW(L1_AW), .XW(XW), .YW(YW)) u_ctrl (
        .clk(clk), .rst(rst),
        .rd_en(c_ctrl_rd), .rd_addr(c_ctrl_raddr), .rd_data(c_ctrl_rdata),
        .wr_en(c_ctrl_we), .wr_addr(c_ctrl_waddr), .wr_data(c_ctrl_wdata),
        .u_busy(u_busy), .fpu_busy(fpu_busy), .sfpu_busy(sfpu_busy), .p_busy(p_busy),
        .u_base(u_base), .u_cfg(u_cfg), .u_start(u_start),
        .p_base(p_base), .p_cfg(p_cfg), .p_start(p_start),
        .fpu_start(fpu_start), .sfpu_start(sfpu_start), .sfpu_op(sfpu_op),
        .fpu_fp32(fpu_fp32),
        .v128_start(vec128_start), .v128_op(vec128_op), .v128_in(vec128_in),
        .v128_out(vec128_out), .v128_busy(vec128_busy), .v128_done(vec128_done),
        .rx_valid(ctrl_rx_valid), .rx_data(ctrl_rx_data), .rx_ready(ctrl_rx_ready),
        .tx_valid(ctrl_tx_valid), .tx_flit(ctrl_tx_flit), .tx_ready(ctrl_tx_ready)
    );

    // ---------------------------------------------------------- NoC0 router
    wire [4:0]             r0_in_valid, r0_out_valid, r0_in_ready, r0_out_ready;
    wire [5*FLIT_W-1:0]    r0_in_flit, r0_out_flit;

    assign r0_in_valid[0]          = ctrl_tx_valid[0];
    assign r0_in_flit[0 +: FLIT_W] = ctrl_tx_flit[0 +: FLIT_W];
    assign ctrl_tx_ready[0]        = r0_in_ready[0];
    assign ctrl_rx_valid[0]        = r0_out_valid[0];
    assign ctrl_rx_data[0 +: 32]   = r0_out_flit[0 +: 32];
    assign r0_out_ready[0]         = ctrl_rx_ready[0];

    generate
        for (gd = 0; gd < 4; gd = gd + 1) begin : g_noc0
            assign r0_in_valid[gd+1] = noc0_in_valid[gd];
            assign r0_in_flit[(gd+1)*FLIT_W +: FLIT_W] = noc0_in_flit[gd*FLIT_W +: FLIT_W];
            assign noc0_in_ready[gd] = r0_in_ready[gd+1];
            assign noc0_out_valid[gd] = r0_out_valid[gd+1];
            assign noc0_out_flit[gd*FLIT_W +: FLIT_W] = r0_out_flit[(gd+1)*FLIT_W +: FLIT_W];
            assign r0_out_ready[gd+1] = noc0_out_ready[gd];
        end
    endgenerate

    noc_router #(.XW(XW), .YW(YW), .DW(32), .MX(2), .MY(2), .DEPTH(4), .X(TILE_X), .Y(TILE_Y)) u_noc0 (
        .clk(clk), .rst(rst),
        .in_valid(r0_in_valid), .in_ready(r0_in_ready), .in_flit(r0_in_flit),
        .out_valid(r0_out_valid), .out_ready(r0_out_ready), .out_flit(r0_out_flit)
    );

    // ---------------------------------------------------------- NoC1 router
    wire [4:0]             r1_in_valid, r1_out_valid, r1_in_ready, r1_out_ready;
    wire [5*FLIT_W-1:0]    r1_in_flit, r1_out_flit;

    assign r1_in_valid[0]          = ctrl_tx_valid[1];
    assign r1_in_flit[0 +: FLIT_W] = ctrl_tx_flit[FLIT_W +: FLIT_W];
    assign ctrl_tx_ready[1]        = r1_in_ready[0];
    assign ctrl_rx_valid[1]        = r1_out_valid[0];
    assign ctrl_rx_data[32 +: 32]  = r1_out_flit[0 +: 32];
    assign r1_out_ready[0]         = ctrl_rx_ready[1];

    generate
        for (gd = 0; gd < 4; gd = gd + 1) begin : g_noc1
            assign r1_in_valid[gd+1] = noc1_in_valid[gd];
            assign r1_in_flit[(gd+1)*FLIT_W +: FLIT_W] = noc1_in_flit[gd*FLIT_W +: FLIT_W];
            assign noc1_in_ready[gd] = r1_in_ready[gd+1];
            assign noc1_out_valid[gd] = r1_out_valid[gd+1];
            assign noc1_out_flit[gd*FLIT_W +: FLIT_W] = r1_out_flit[(gd+1)*FLIT_W +: FLIT_W];
            assign r1_out_ready[gd+1] = noc1_out_ready[gd];
        end
    endgenerate

    noc_router #(.XW(XW), .YW(YW), .DW(32), .MX(2), .MY(2), .DEPTH(4), .X(TILE_X), .Y(TILE_Y)) u_noc1 (
        .clk(clk), .rst(rst),
        .in_valid(r1_in_valid), .in_ready(r1_in_ready), .in_flit(r1_in_flit),
        .out_valid(r1_out_valid), .out_ready(r1_out_ready), .out_flit(r1_out_flit)
    );
endmodule

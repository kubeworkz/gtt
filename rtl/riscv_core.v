// riscv_core.v - one control RISC-V core ("baby" core) of the tile.
//
// Wraps a PicoRV32 (RV32I + M extension) with:
//   - a local instruction SRAM macro (sram_512x32, 2 KiB) for fetches
//   - a local 8 KiB D-scratch memory (2 x sram_1024x32, single-port)
//   - a data port to the shared L1 scratchpad arbiter
//   - a MMIO port to the tile control registers (byte addresses 0xFF0000xx)
//
// Only word loads/stores are supported on L1, D-scratch and MMIO (lb/sb are
// not used by the firmware). Instruction fetch: 2 cycles per instruction
// (sync SRAM).
// PicoRV32 address layout:
//   0x0 .. (1<<(L1_AW+2))-1 -> L1 (word address = addr[L1_AW+1:2])
//     For L1_AW=12: 0x0000_0000..0x0000_3FFF (16 KiB)
//     For L1_AW=14: 0x0000_0000..0x0000_FFFF (64 KiB)
//   next 8 KiB above L1 -> D-scratch (word index = addr[12:2])
//     For L1_AW=12: 0x0000_4000..0x0000_5FFF
//     For L1_AW=14: 0x0001_0000..0x0001_1FFF
//   0xFF00_00xx -> control registers
module riscv_core #(
    parameter IMEM_AW = 9,
    parameter L1_AW   = 12
) (
    input  wire                 clk,
    input  wire                 rst,
    // L1 master port
    output wire                 l1_req,
    output wire                 l1_we,
    output wire [L1_AW-1:0]     l1_addr,
    output wire [31:0]          l1_wdata,
    input  wire                 l1_gnt,
    input  wire [31:0]          l1_rdata,
    input  wire                 l1_rvalid,
    // control register port
    output wire                 ctrl_rd,
    output wire [7:0]           ctrl_raddr,
    input  wire [31:0]          ctrl_rdata,
    output wire                 ctrl_we,
    output wire [7:0]           ctrl_waddr,
    output wire [31:0]          ctrl_wdata,
    output wire                 halted
);
    localparam S_IDLE = 2'd0;
    localparam S_IMEM = 2'd1;
    localparam S_L1RD = 2'd2;
    localparam S_DSRD = 2'd3;

    // PicoRV32 native memory interface
    wire        mem_valid;
    wire        mem_instr;
    reg         mem_ready;
    wire [31:0] mem_addr;
    wire [31:0] mem_wdata;
    wire [3:0]  mem_wstrb;
    reg  [31:0] mem_rdata;
    wire        trap;
    wire        mem_la_read_unused;

    reg  [1:0]  state;
    reg         ds_bank_r;
    localparam [18:0] DS_PAGE = (1 << (L1_AW + 2 - 13));
    wire        is_ctrl = (mem_addr[31:24] == 8'hFF);
    wire        is_write = |mem_wstrb;
    wire        is_data = mem_valid && !mem_instr;
    wire        is_ds   = is_data && !is_ctrl && (mem_addr[31:13] == DS_PAGE);
    wire        is_l1   = is_data && !is_ctrl && !is_ds;

    // instruction SRAM
    wire        imem_en   = (state == S_IDLE) && mem_valid && mem_instr;
    wire [8:0]  imem_addr = mem_addr[IMEM_AW+1:2];
    wire [31:0] imem_rdata;

    sram_512x32 u_imem (
        .clk(clk), .en(imem_en), .we(1'b0),
        .addr(imem_addr), .wdata(32'd0), .rdata(imem_rdata)
    );

    // D-scratch: 8 KiB = 2048 words, two banks of sram_1024x32.
    wire [10:0] ds_widx = mem_addr[12:2];
    wire        ds_bank = ds_widx[10];
    wire [9:0]  ds_row  = ds_widx[9:0];
    wire        ds_en0  = (state == S_IDLE) && is_ds && !ds_bank;
    wire        ds_en1  = (state == S_IDLE) && is_ds &&  ds_bank;
    wire [31:0] ds_rdata0, ds_rdata1;

    sram_1024x32 u_dscratch0 (
        .clk(clk), .en(ds_en0), .we(is_write), .addr(ds_row),
        .wdata(mem_wdata), .rdata(ds_rdata0)
    );
    sram_1024x32 u_dscratch1 (
        .clk(clk), .en(ds_en1), .we(is_write), .addr(ds_row),
        .wdata(mem_wdata), .rdata(ds_rdata1)
    );

    assign l1_req   = (state == S_IDLE) && is_l1;
    assign l1_we    = is_write;
    assign l1_addr  = mem_addr[L1_AW+1:2];
    assign l1_wdata = mem_wdata;

    assign ctrl_rd    = (state == S_IDLE) && is_data && is_ctrl && !is_write;
    assign ctrl_raddr = mem_addr[7:0];
    assign ctrl_we    = (state == S_IDLE) && is_data && is_ctrl && is_write;
    assign ctrl_waddr = mem_addr[7:0];
    assign ctrl_wdata = mem_wdata;

    assign halted = trap;

    always @* begin
        mem_ready = 1'b0;
        mem_rdata = 32'd0;
        case (state)
        S_IDLE: begin
            if (mem_valid && !mem_instr) begin
                if (is_ctrl) begin
                    mem_ready = 1'b1;
                    mem_rdata = is_write ? 32'd0 : ctrl_rdata;
                end else if (is_ds) begin
                    if (is_write) mem_ready = 1'b1;
                end else if (is_write && l1_gnt) begin
                    mem_ready = 1'b1;
                end
            end
        end
        S_IMEM: begin
            mem_ready = 1'b1;
            mem_rdata = imem_rdata;
        end
        S_L1RD: begin
            mem_ready = l1_rvalid;
            mem_rdata = l1_rdata;
        end
        S_DSRD: begin
            mem_ready = 1'b1;
            mem_rdata = ds_bank_r ? ds_rdata1 : ds_rdata0;
        end
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            ds_bank_r <= 1'b0;
        end else begin
            case (state)
            S_IDLE: begin
                if (mem_valid && mem_instr)
                    state <= S_IMEM;
                else if (is_ds) begin
                    if (!is_write) begin
                        state <= S_DSRD;
                        ds_bank_r <= ds_bank;
                    end
                end else if (is_l1 && !is_write && l1_gnt)
                    state <= S_L1RD;
            end
            S_IMEM: state <= S_IDLE;
            S_L1RD: begin
                if (l1_rvalid) state <= S_IDLE;
            end
            S_DSRD: state <= S_IDLE;
            default: state <= S_IDLE;
            endcase
        end
    end

    picorv32 #(
        .ENABLE_COUNTERS(1),
        .ENABLE_COUNTERS64(1),
        .ENABLE_REGS_16_31(1),
        .ENABLE_REGS_DUALPORT(1),
        .LATCHED_MEM_RDATA(0),
        .TWO_STAGE_SHIFT(1),
        .BARREL_SHIFTER(0),
        .TWO_CYCLE_COMPARE(0),
        .TWO_CYCLE_ALU(0),
        .COMPRESSED_ISA(0),
        .CATCH_MISALIGN(1),
        .CATCH_ILLINSN(1),
        .ENABLE_PCPI(0),
        .ENABLE_MUL(1),
        .ENABLE_FAST_MUL(0),
        .ENABLE_DIV(1),
        .ENABLE_IRQ(0),
        .ENABLE_IRQ_QREGS(0),
        .ENABLE_TRACE(0),
        .PROGADDR_RESET(32'h0000_0000),
        .STACKADDR(32'h0000_3F00)
    ) u_cpu (
        .clk(clk),
        .resetn(~rst),
        .trap(trap),
        .mem_valid(mem_valid),
        .mem_instr(mem_instr),
        .mem_ready(mem_ready),
        .mem_addr(mem_addr),
        .mem_wdata(mem_wdata),
        .mem_wstrb(mem_wstrb),
        .mem_rdata(mem_rdata),
        .irq(32'd0),
        .pcpi_wait(1'b0),
        .pcpi_ready(1'b0),
        .pcpi_wr(),
        .pcpi_rd(),
        .pcpi_valid(),
        .pcpi_insn(),
        .pcpi_rs1(),
        .pcpi_rs2(),
        .eoi(),
        .trace_valid(),
        .trace_data()
    );
endmodule

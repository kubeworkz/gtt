// rv64_core.v - small clean-room RV64I + M control core.
//
// This is a clean-room host core model, not a full RV64 SoC. It has 32
// 64-bit integer registers and a 64-bit byte-addressed program counter.
// It executes the RV64I base integer instructions (including the 32-bit
// word operations) and the RV64M multiply/divide instructions.
// System instructions ECALL and EBREAK halt the core. FENCE is a no-op.
//
// Memory bus: one word port with a request/response handshake.
//   - req_valid && req_ready starts a request (ifetch, write or read).
//   - The read data word (64 bits, 8-byte aligned) returns with rsp_valid.
//   - Writes also return rsp_valid when the write is done.
// Stores of less than 8 bytes do a read word, merge the bytes and write the
// word back. All accesses are assumed to stay inside one 8-byte word.
module rv64_core (
    input  wire        clk,
    input  wire        rst,
    // word memory bus
    output wire        req_valid,
    input  wire        req_ready,
    output wire        req_ifetch,
    output wire        req_we,
    output wire [63:0] req_addr,
    output wire [63:0] req_wdata,
    input  wire        rsp_valid,
    input  wire [63:0] rsp_rdata,
    // status
    output reg         halted
);
    localparam S_FETCH_REQ   = 4'd0;
    localparam S_FETCH_WAIT  = 4'd1;
    localparam S_EXEC        = 4'd2;
    localparam S_LD_REQ      = 4'd3;
    localparam S_LD_WAIT     = 4'd4;
    localparam S_ST_RD_REQ   = 4'd5;
    localparam S_ST_RD_WAIT  = 4'd6;
    localparam S_ST_WR_REQ   = 4'd7;
    localparam S_ST_WR_WAIT  = 4'd8;
    localparam S_HALT        = 4'd9;

    reg [3:0]  state;
    reg [63:0] pc;
    reg [31:0] insn;
    reg [63:0] eff_addr;
    reg [63:0] st_old;
    reg [63:0] st_wdata;
    reg [63:0] regs [0:31];

    // Temporary values used inside the clocked decode block.
    reg [63:0] npc, tmp, wb_val, merged, mask;
    reg        wb_en, cond;
    reg [127:0] uprod;
    reg signed [127:0] sprod;
    reg [5:0]  sh;
    integer    ri;

    // ------------------------------------------------------- instruction fields
    wire [6:0] opcode = insn[6:0];
    wire [4:0] rd     = insn[11:7];
    wire [2:0] funct3 = insn[14:12];
    wire [4:0] rs1    = insn[19:15];
    wire [4:0] rs2    = insn[24:20];
    wire [6:0] funct7 = insn[31:25];

    wire [63:0] rv1 = (rs1 == 5'd0) ? 64'd0 : regs[rs1];
    wire [63:0] rv2 = (rs2 == 5'd0) ? 64'd0 : regs[rs2];

    wire [63:0] immI = {{52{insn[31]}}, insn[31:20]};
    wire [63:0] immS = {{52{insn[31]}}, insn[31:25], insn[11:7]};
    wire [63:0] immB = {{51{insn[31]}}, insn[31], insn[7],
                        insn[30:25], insn[11:8], 1'b0};
    wire [63:0] immU = {{32{insn[31]}}, insn[31:12], 12'b0};
    wire [63:0] immJ = {{43{insn[31]}}, insn[31], insn[19:12],
                        insn[20], insn[30:21], 1'b0};

    function [63:0] sext8;
        input [7:0] v;
        begin sext8 = {{56{v[7]}}, v}; end
    endfunction
    function [63:0] sext16;
        input [15:0] v;
        begin sext16 = {{48{v[15]}}, v}; end
    endfunction
    function [63:0] sext32;
        input [31:0] v;
        begin sext32 = {{32{v[31]}}, v}; end
    endfunction

    // ------------------------------------------------------------- bus outputs
    assign req_valid  = (state == S_FETCH_REQ) || (state == S_LD_REQ) ||
                        (state == S_ST_RD_REQ) || (state == S_ST_WR_REQ);
    assign req_ifetch = (state == S_FETCH_REQ);
    assign req_we     = (state == S_ST_WR_REQ);
    assign req_addr   = (state == S_FETCH_REQ) ? pc : eff_addr;
    assign req_wdata  = st_wdata;

    // ------------------------------------------------------------------- FSM
    always @(posedge clk) begin
        if (rst) begin
            state    <= S_FETCH_REQ;
            pc       <= 64'd0;
            insn     <= 32'd0;
            eff_addr <= 64'd0;
            st_old   <= 64'd0;
            st_wdata <= 64'd0;
            halted   <= 1'b0;
            for (ri = 0; ri < 32; ri = ri + 1)
                regs[ri] <= 64'd0;
        end else begin
            case (state)
            S_FETCH_REQ: begin
                if (req_ready)
                    state <= S_FETCH_WAIT;
            end
            S_FETCH_WAIT: begin
                if (rsp_valid) begin
                    insn  <= pc[2] ? rsp_rdata[63:32] : rsp_rdata[31:0];
                    state <= S_EXEC;
                end
            end
            S_EXEC: begin
                wb_en  = 1'b0;
                wb_val = 64'd0;
                npc    = pc + 64'd4;
                state  <= S_FETCH_REQ;
                case (opcode)
                7'b0110111: begin // LUI
                    wb_en  = 1'b1;
                    wb_val = immU;
                end
                7'b0010111: begin // AUIPC
                    wb_en  = 1'b1;
                    wb_val = pc + immU;
                end
                7'b1101111: begin // JAL
                    wb_en  = 1'b1;
                    wb_val = pc + 64'd4;
                    npc    = pc + immJ;
                end
                7'b1100111: begin // JALR
                    wb_en  = 1'b1;
                    wb_val = pc + 64'd4;
                    npc    = (rv1 + immI) & ~64'd1;
                end
                7'b1100011: begin // BRANCH
                    case (funct3)
                    3'b000: cond = (rv1 == rv2);
                    3'b001: cond = (rv1 != rv2);
                    3'b100: cond = ($signed(rv1) < $signed(rv2));
                    3'b101: cond = ($signed(rv1) >= $signed(rv2));
                    3'b110: cond = (rv1 < rv2);
                    3'b111: cond = (rv1 >= rv2);
                    default: cond = 1'b0;
                    endcase
                    if (cond)
                        npc = pc + immB;
                end
                7'b0000011: begin // LOAD
                    eff_addr <= rv1 + immI;
                    npc       = pc;
                    state    <= S_LD_REQ;
                end
                7'b0100011: begin // STORE
                    eff_addr <= rv1 + immS;
                    npc       = pc;
                    state    <= S_ST_RD_REQ;
                end
                7'b0010011: begin // OP-IMM
                    wb_en = 1'b1;
                    case (funct3)
                    3'b000: wb_val = rv1 + immI;                    // ADDI
                    3'b010: wb_val = ($signed(rv1) < $signed(immI)) ? 64'd1 : 64'd0; // SLTI
                    3'b011: wb_val = (rv1 < immI) ? 64'd1 : 64'd0;  // SLTIU
                    3'b100: wb_val = rv1 ^ immI;                    // XORI
                    3'b110: wb_val = rv1 | immI;                    // ORI
                    3'b111: wb_val = rv1 & immI;                    // ANDI
                    3'b001: wb_val = rv1 << insn[25:20];            // SLLI
                    3'b101: wb_val = insn[30] ?
                                 ($signed(rv1) >>> insn[25:20]) :
                                 (rv1 >> insn[25:20]);              // SRLI/SRAI
                    default: wb_val = 64'd0;
                    endcase
                end
                7'b0011011: begin // OP-IMM-32
                    wb_en = 1'b1;
                    case (funct3)
                    3'b000: wb_val = sext32(rv1[31:0] + insn[31:20]); // ADDIW
                    3'b001: wb_val = sext32(rv1[31:0] << insn[24:20]); // SLLIW
                    3'b101: wb_val = insn[30] ?
                                 sext32($signed(rv1[31:0]) >>> insn[24:20]) :
                                 sext32(rv1[31:0] >> insn[24:20]); // SRLIW/SRAIW
                    default: wb_val = 64'd0;
                    endcase
                end
                7'b0110011: begin // OP
                    wb_en = 1'b1;
                    if (funct7 == 7'b0000001) begin // M extension
                        uprod = rv1 * rv2;
                        sprod = $signed(rv1) * $signed(rv2);
                        case (funct3)
                        3'b000: wb_val = uprod[63:0];                // MUL
                        3'b001: wb_val = sprod[127:64];              // MULH
                        3'b010: begin // MULHSU
                            sprod = $signed(rv1) * $signed({1'b0, rv2});
                            wb_val = sprod[127:64];
                        end
                        3'b011: wb_val = uprod[127:64];              // MULHU
                        3'b100: begin // DIV
                            if (rv2 == 64'd0)
                                wb_val = {64{1'b1}};
                            else if ((rv1 == 64'h8000_0000_0000_0000) &&
                                     (rv2 == 64'hFFFF_FFFF_FFFF_FFFF))
                                wb_val = rv1;
                            else
                                wb_val = $signed(rv1) / $signed(rv2);
                        end
                        3'b101: begin // DIVU
                            if (rv2 == 64'd0)
                                wb_val = {64{1'b1}};
                            else
                                wb_val = rv1 / rv2;
                        end
                        3'b110: begin // REM
                            if (rv2 == 64'd0)
                                wb_val = rv1;
                            else if ((rv1 == 64'h8000_0000_0000_0000) &&
                                     (rv2 == 64'hFFFF_FFFF_FFFF_FFFF))
                                wb_val = 64'd0;
                            else
                                wb_val = $signed(rv1) % $signed(rv2);
                        end
                        3'b111: begin // REMU
                            if (rv2 == 64'd0)
                                wb_val = rv1;
                            else
                                wb_val = rv1 % rv2;
                        end
                        default: wb_val = 64'd0;
                        endcase
                    end else if (funct7 == 7'b0100000) begin
                        case (funct3)
                        3'b000: wb_val = rv1 - rv2;                  // SUB
                        3'b101: wb_val = $signed(rv1) >>> rv2[5:0];  // SRA
                        default: wb_val = 64'd0;
                        endcase
                    end else begin
                        case (funct3)
                        3'b000: wb_val = rv1 + rv2;                  // ADD
                        3'b001: wb_val = rv1 << rv2[5:0];            // SLL
                        3'b010: wb_val = ($signed(rv1) < $signed(rv2)) ? 64'd1 : 64'd0; // SLT
                        3'b011: wb_val = (rv1 < rv2) ? 64'd1 : 64'd0; // SLTU
                        3'b100: wb_val = rv1 ^ rv2;                  // XOR
                        3'b101: wb_val = rv1 >> rv2[5:0];            // SRL
                        3'b110: wb_val = rv1 | rv2;                  // OR
                        3'b111: wb_val = rv1 & rv2;                  // AND
                        default: wb_val = 64'd0;
                        endcase
                    end
                end
                7'b0111011: begin // OP-32
                    wb_en = 1'b1;
                    if (funct7 == 7'b0000001) begin // M extension, word
                        tmp = rv1[31:0] * rv2[31:0];
                        case (funct3)
                        3'b000: wb_val = sext32(tmp[31:0]);          // MULW
                        3'b100: begin // DIVW
                            if (rv2[31:0] == 32'd0)
                                wb_val = {64{1'b1}};
                            else if ((rv1[31:0] == 32'h8000_0000) &&
                                     (rv2[31:0] == 32'hFFFF_FFFF))
                                wb_val = sext32(rv1[31:0]);
                            else
                                wb_val = sext32($signed(rv1[31:0]) / $signed(rv2[31:0]));
                        end
                        3'b101: begin // DIVUW
                            if (rv2[31:0] == 32'd0)
                                wb_val = {64{1'b1}};
                            else
                                wb_val = sext32(rv1[31:0] / rv2[31:0]);
                        end
                        3'b110: begin // REMW
                            if (rv2[31:0] == 32'd0)
                                wb_val = sext32(rv1[31:0]);
                            else if ((rv1[31:0] == 32'h8000_0000) &&
                                     (rv2[31:0] == 32'hFFFF_FFFF))
                                wb_val = 64'd0;
                            else
                                wb_val = sext32($signed(rv1[31:0]) % $signed(rv2[31:0]));
                        end
                        3'b111: begin // REMUW
                            if (rv2[31:0] == 32'd0)
                                wb_val = sext32(rv1[31:0]);
                            else
                                wb_val = sext32(rv1[31:0] % rv2[31:0]);
                        end
                        default: wb_val = 64'd0;
                        endcase
                    end else if (funct7 == 7'b0100000) begin
                        case (funct3)
                        3'b000: wb_val = sext32(rv1[31:0] - rv2[31:0]); // SUBW
                        3'b101: wb_val = sext32($signed(rv1[31:0]) >>> rv2[4:0]); // SRAW
                        default: wb_val = 64'd0;
                        endcase
                    end else begin
                        case (funct3)
                        3'b000: wb_val = sext32(rv1[31:0] + rv2[31:0]); // ADDW
                        3'b001: wb_val = sext32(rv1[31:0] << rv2[4:0]); // SLLW
                        3'b101: wb_val = sext32(rv1[31:0] >> rv2[4:0]); // SRLW
                        default: wb_val = 64'd0;
                        endcase
                    end
                end
                7'b0001111: begin // FENCE / FENCE.I: no-op
                end
                7'b1110011: begin // SYSTEM: ECALL / EBREAK halt
                    npc   = pc;
                    state <= S_HALT;
                end
                default: begin
                    npc   = pc;
                    state <= S_HALT;
                end
                endcase
                if (wb_en && (rd != 5'd0))
                    regs[rd] <= wb_val;
                pc <= npc;
            end
            S_LD_REQ: begin
                if (req_ready)
                    state <= S_LD_WAIT;
            end
            S_LD_WAIT: begin
                if (rsp_valid) begin
                    sh  = {eff_addr[2:0], 3'b000};
                    tmp = rsp_rdata >> sh;
                    case (funct3)
                    3'b000: wb_val = sext8(tmp[7:0]);           // LB
                    3'b001: wb_val = sext16(tmp[15:0]);         // LH
                    3'b010: wb_val = sext32(tmp[31:0]);         // LW
                    3'b011: wb_val = rsp_rdata;                 // LD
                    3'b100: wb_val = {56'd0, tmp[7:0]};         // LBU
                    3'b101: wb_val = {48'd0, tmp[15:0]};        // LHU
                    3'b110: wb_val = {32'd0, tmp[31:0]};        // LWU
                    default: wb_val = rsp_rdata;
                    endcase
                    if (rd != 5'd0)
                        regs[rd] <= wb_val;
                    pc    <= pc + 64'd4;
                    state <= S_FETCH_REQ;
                end
            end
            S_ST_RD_REQ: begin
                if (req_ready)
                    state <= S_ST_RD_WAIT;
            end
            S_ST_RD_WAIT: begin
                if (rsp_valid) begin
                    st_old <= rsp_rdata;
                    sh = {eff_addr[2:0], 3'b000};
                    case (funct3)
                    3'b000: begin // SB
                        mask   = 64'h0000_0000_0000_00FF << sh;
                        merged = (rsp_rdata & ~mask) |
                                 ((rv2 & 64'h0000_0000_0000_00FF) << sh);
                    end
                    3'b001: begin // SH
                        mask   = 64'h0000_0000_0000_FFFF << sh;
                        merged = (rsp_rdata & ~mask) |
                                 ((rv2 & 64'h0000_0000_0000_FFFF) << sh);
                    end
                    3'b010: begin // SW
                        mask   = 64'h0000_0000_FFFF_FFFF << sh;
                        merged = (rsp_rdata & ~mask) |
                                 ((rv2 & 64'h0000_0000_FFFF_FFFF) << sh);
                    end
                    default: merged = rv2; // SD
                    endcase
                    st_wdata <= merged;
                    state    <= S_ST_WR_REQ;
                end
            end
            S_ST_WR_REQ: begin
                if (req_ready)
                    state <= S_ST_WR_WAIT;
            end
            S_ST_WR_WAIT: begin
                if (rsp_valid) begin
                    pc    <= pc + 64'd4;
                    state <= S_FETCH_REQ;
                end
            end
            S_HALT: begin
                halted <= 1'b1;
            end
            default: state <= S_HALT;
            endcase
        end
    end
endmodule

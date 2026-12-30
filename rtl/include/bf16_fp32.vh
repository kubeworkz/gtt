// bf16_fp32.vh - clean-room floating point helpers for the Tensix-style tile.
// Verilog-2001 functions, synthesizable. Include INSIDE a module body.
//
// Conventions:
//   bf16  = 1 sign, 8 exponent, 7 mantissa (top 16 bits of IEEE 754 binary32)
//   fp32  = IEEE 754 binary32, round-to-nearest-even
//   denormal inputs and results are flushed to zero (no denormal support)
//   NaN input  -> quiet NaN 32'h7FC0_0000
//   bf16 ops  -> quiet NaN 16'h7FC0

// ---------------------------------------------------------------------------
// bf16 x bf16 -> fp32 (exact: 8x8 mantissa product fits in fp32)
// ---------------------------------------------------------------------------
function [31:0] bf16_mul_fp32;
    input [15:0] a;
    input [15:0] b;
    reg        sa, sb;
    reg [7:0]  ea, eb;
    reg [15:0] ma, mb, prod;
    reg signed [9:0] es;
    reg [7:0]  e_out;
    begin
        sa = a[15]; sb = b[15];
        ea = a[14:7]; eb = b[14:7];
        ma = {1'b1, a[6:0]};
        mb = {1'b1, b[6:0]};
        if (ea == 8'd0 || eb == 8'd0) begin
            bf16_mul_fp32 = {sa ^ sb, 31'd0};
        end else if (ea == 8'hFF || eb == 8'hFF) begin
            if ((ea == 8'hFF && a[6:0] != 7'd0) || (eb == 8'hFF && b[6:0] != 7'd0))
                bf16_mul_fp32 = 32'h7FC0_0000;
            else if (ea == 8'hFF && eb == 8'hFF && (sa != sb))
                bf16_mul_fp32 = 32'h7FC0_0000;
            else
                bf16_mul_fp32 = {sa ^ sb, 8'hFF, 23'd0};
        end else begin
            prod = ma * mb;                  // value = prod / 2^14, in [1, 4)
            es   = $signed({2'b00, ea}) + $signed({2'b00, eb}) - 10'sd127;
            if ((es + (prod[15] ? 10'sd1 : 10'sd0)) <= 10'sd0) begin
                bf16_mul_fp32 = {sa ^ sb, 31'd0};          // underflow -> zero
            end else if ((prod[15] && es >= 10'sd254) || (!prod[15] && es >= 10'sd255)) begin
                bf16_mul_fp32 = {sa ^ sb, 8'hFF, 23'd0};   // overflow -> inf
            end else if (prod[15]) begin
                e_out = es[7:0] + 8'd1;
                bf16_mul_fp32 = {sa ^ sb, e_out, prod[14:0], 8'd0};
            end else begin
                e_out = es[7:0];
                bf16_mul_fp32 = {sa ^ sb, e_out, prod[13:0], 9'd0};
            end
        end
    end
endfunction

// ---------------------------------------------------------------------------
// fp32 x fp32 -> fp32 (round to nearest even, denormals flushed)
// ---------------------------------------------------------------------------
function [31:0] fp32_mul;
    input [31:0] a;
    input [31:0] b;
    reg        sa, sb;
    reg [7:0]  ea, eb;
    reg [22:0] ma, mb;
    reg [23:0] sig_a, sig_b, sig;
    reg [24:0] sig_inc;
    reg [47:0] prod;
    reg        rbit, sbit;
    reg signed [10:0] exp_calc;
    begin
        sa = a[31]; sb = b[31];
        ea = a[30:23]; eb = b[30:23];
        ma = a[22:0]; mb = b[22:0];
        if ((ea == 8'hFF && ma != 23'd0) || (eb == 8'hFF && mb != 23'd0)) begin
            fp32_mul = 32'h7FC0_0000;
        end else if (ea == 8'hFF || eb == 8'hFF) begin
            if (ea == 8'd0 || eb == 8'd0)
                fp32_mul = 32'h7FC0_0000;       // inf * 0 -> NaN
            else
                fp32_mul = {sa ^ sb, 8'hFF, 23'd0};
        end else if (ea == 8'd0 || eb == 8'd0) begin
            fp32_mul = {sa ^ sb, 31'd0};
        end else begin
            sig_a = {1'b1, ma};
            sig_b = {1'b1, mb};
            prod  = sig_a * sig_b;
            if (prod[47]) begin
                sig      = prod[47:24];
                rbit     = prod[23];
                sbit     = |prod[22:0];
                exp_calc = $signed({3'b000, ea}) + $signed({3'b000, eb}) - 11'sd126;
            end else begin
                sig      = prod[46:23];
                rbit     = prod[22];
                sbit     = |prod[21:0];
                exp_calc = $signed({3'b000, ea}) + $signed({3'b000, eb}) - 11'sd127;
            end
            if (rbit && (sbit || sig[0])) begin
                sig_inc = {1'b0, sig} + 25'd1;
                if (sig_inc[24]) begin
                    sig      = sig_inc[24:1];
                    exp_calc = exp_calc + 11'sd1;
                end else begin
                    sig = sig_inc[23:0];
                end
            end
            if (exp_calc >= 11'sd255)
                fp32_mul = {sa ^ sb, 8'hFF, 23'd0};
            else if (exp_calc <= 11'sd0)
                fp32_mul = {sa ^ sb, 31'd0};
            else
                fp32_mul = {sa ^ sb, exp_calc[7:0], sig[22:0]};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// fp32 + fp32 -> fp32 (round to nearest even, denormals flushed)
// ---------------------------------------------------------------------------
function [31:0] fp32_add;
    input [31:0] a;
    input [31:0] b;
    reg        sa, sb, s_big;
    reg [7:0]  ea, eb, e_big, e_diff;
    reg [22:0] ma, mb;
    reg [26:0] m_big, m_src, m_small, mask, sum;
    reg [27:0] wide;
    reg [30:0] mant_inc;
    reg [22:0] mant_out;
    reg [7:0]  exp_out;
    reg [8:0]  exp_calc;
    reg        carry, lost, round_bit, sticky_bit, lsb;
    reg        za, zb;
    integer    i, msb, lz;
    begin
        sa = a[31]; sb = b[31];
        ea = a[30:23]; eb = b[30:23];
        ma = a[22:0]; mb = b[22:0];
        // denormal inputs are flushed to zero
        za = (ea == 8'd0);
        zb = (eb == 8'd0);

        if (ea == 8'hFF || eb == 8'hFF) begin
            if ((ea == 8'hFF && ma != 23'd0) || (eb == 8'hFF && mb != 23'd0))
                fp32_add = 32'h7FC0_0000;
            else if (ea == 8'hFF && eb == 8'hFF && (sa != sb))
                fp32_add = 32'h7FC0_0000;
            else if (ea == 8'hFF)
                fp32_add = {sa, 8'hFF, 23'd0};
            else if (eb == 8'hFF)
                fp32_add = {sb, 8'hFF, 23'd0};
            else
                fp32_add = 32'h7FC0_0000;
        end else if (za && zb) begin
            fp32_add = {sa & sb, 31'd0};
        end else if (za) begin
            fp32_add = {sb, eb, mb};
        end else if (zb) begin
            fp32_add = {sa, ea, ma};
        end else begin
            // Pick the operand with the larger magnitude.
            if (ea > eb || (ea == eb && ma >= mb)) begin
                s_big = sa; e_big = ea; m_big = {1'b1, ma, 3'b000};
                m_src = {1'b1, mb, 3'b000}; e_diff = ea - eb;
            end else begin
                s_big = sb; e_big = eb; m_big = {1'b1, mb, 3'b000};
                m_src = {1'b1, ma, 3'b000}; e_diff = eb - ea;
            end
            // Align the smaller operand; keep a sticky bit in bit 0.
            if (e_diff >= 8'd27) begin
                m_small = 27'd1;
            end else begin
                mask   = (27'd1 << e_diff) - 27'd1;
                lost   = |(m_src & mask);
                m_small = (m_src >> e_diff) | {26'd0, lost};
            end
            if (sa == sb) begin
                wide = {1'b0, m_big} + {1'b0, m_small};
                carry = wide[27];
                sum = wide[26:0];
            end else begin
                wide = {1'b0, m_big} - {1'b0, m_small};
                carry = 1'b0;
                sum = wide[26:0];
            end
            exp_calc = {1'b0, e_big};
            if (carry) begin
                // sum overflowed 27 bits: shift right one, keep sticky.
                sum = {wide[27:2], wide[1] | wide[0]};
                exp_calc = exp_calc + 9'd1;
            end else begin
                msb = 0;
                for (i = 0; i <= 26; i = i + 1)
                    if (sum[i]) msb = i;
                lz = 26 - msb;
                if (lz > 0) begin
                    mask = (27'd1 << lz) - 27'd1;
                    lost = |(sum & mask);
                    sum  = (sum << lz) | {26'd0, lost};
                end
                exp_calc = exp_calc - lz;
            end
            // sum[26] is now the implicit 1.
            round_bit  = sum[2];
            sticky_bit = sum[1] | sum[0];
            lsb        = sum[3];
            mant_out   = sum[25:3];
            exp_out    = exp_calc[7:0];
            if (round_bit && (sticky_bit || lsb)) begin
                mant_inc = {8'd0, mant_out} + 31'd1;
                mant_out = mant_inc[22:0];
                if (mant_inc[23])
                    exp_out = exp_out + 8'd1;
            end
            if (exp_calc >= 9'd255)
                fp32_add = {s_big, 8'hFF, 23'd0};
            else if (exp_calc <= 9'd0)
                fp32_add = {s_big, 31'd0};
            else
                fp32_add = {s_big, exp_out, mant_out};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// fp32 -> bf16 (round to nearest even)
// ---------------------------------------------------------------------------
function [15:0] fp32_to_bf16;
    input [31:0] a;
    reg        s;
    reg [7:0]  e;
    reg [6:0]  m7;
    reg        round_bit, sticky_bit, lsb;
    reg [14:0] em;
    begin
        s = a[31]; e = a[30:23]; m7 = a[22:16];
        if (e == 8'hFF) begin
            if (a[22:0] != 23'd0)
                fp32_to_bf16 = {s, 8'hFF, 7'h40};   // quiet NaN
            else
                fp32_to_bf16 = {s, 8'hFF, 7'd0};
        end else if (e == 8'd0) begin
            fp32_to_bf16 = {s, 15'd0};
        end else begin
            round_bit  = a[15];
            sticky_bit = |a[14:0];
            lsb        = a[16];
            em = {e, m7};
            if (round_bit && (sticky_bit || lsb))
                em = em + 15'd1;
            fp32_to_bf16 = {s, em};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// IEEE fp16 -> bf16 (round to nearest even, denormals flushed)
// ---------------------------------------------------------------------------
function [15:0] fp16_to_bf16;
    input [15:0] h;
    reg        s;
    reg [4:0]  e5;
    reg [9:0]  m10;
    reg [7:0]  e8;
    reg [6:0]  m7;
    reg        round_bit, sticky_bit, lsb;
    reg [14:0] em;
    begin
        s = h[15]; e5 = h[14:10]; m10 = h[9:0];
        if (e5 == 5'd0) begin
            fp16_to_bf16 = {s, 15'd0};
        end else if (e5 == 5'd31) begin
            if (m10 != 10'd0)
                fp16_to_bf16 = {s, 8'hFF, 7'h40};
            else
                fp16_to_bf16 = {s, 8'hFF, 7'd0};
        end else begin
            e8 = {3'd0, e5} + 8'd112;
            m7 = m10[9:3];
            round_bit  = m10[2];
            sticky_bit = |m10[1:0];
            lsb        = m10[3];
            em = {e8, m7};
            if (round_bit && (sticky_bit || lsb))
                em = em + 15'd1;
            fp16_to_bf16 = {s, em};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// signed int8 -> bf16 (exact)
// ---------------------------------------------------------------------------
function [15:0] int8_to_bf16;
    input [7:0] v;
    reg        s;
    reg [7:0]  mag;
    reg [7:0]  exp8;
    reg [6:0]  mant;
    reg [7:0]  shifted;
    integer    i, msb;
    begin
        s = v[7];
        if (s) mag = ~v + 8'd1;
        else   mag = v;
        if (mag == 8'd0) begin
            int8_to_bf16 = 16'd0;
        end else begin
            msb = 0;
            for (i = 0; i < 8; i = i + 1)
                if (mag[i]) msb = i;
            exp8 = 8'd127 + msb[7:0];
            if (msb == 0) begin
                mant = 7'd0;
            end else begin
                shifted = mag << (7 - msb);
                mant = shifted[6:0];
            end
            int8_to_bf16 = {s, exp8, mant};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// SFPU support: signed Q16.16 fixed point helpers (compact, synthesis friendly)
// ---------------------------------------------------------------------------

// fp32 -> signed Q16.16 with saturation (32-bit datapath only)
function signed [31:0] fp32_to_fix;
    input [31:0] a;
    reg [7:0]  e;
    reg [23:0] m24;
    reg [31:0] v;
    reg [7:0]  sh;
    begin
        e = a[30:23];
        if (e == 8'd0) begin
            fp32_to_fix = 32'sd0;
        end else if (e >= 8'd142) begin
            fp32_to_fix = a[31] ? 32'sh8000_0001 : 32'sh7FFF_FFFF;
        end else begin
            m24 = {1'b1, a[22:0]};
            // sh = e - 134 is in [-133, 7] for 1 <= e <= 141
            if (e >= 8'd134) begin
                sh = e - 8'd134;
                v = {8'd0, m24} << sh[2:0];
            end else begin
                sh = 8'd134 - e;
                if (sh >= 8'd24) v = 32'd0;
                else             v = {8'd0, m24} >> sh[4:0];
            end
            if (a[31]) fp32_to_fix = -$signed(v);
            else       fp32_to_fix =  $signed(v);
        end
    end
endfunction

// signed Q16.16 -> fp32 (round to nearest even, saturate to inf)
function [31:0] fix_to_fp32;
    input signed [31:0] v;
    reg        s;
    reg [31:0] mag, m, rem, shifted;
    reg [5:0]  msb;
    reg [5:0]  i;
    integer    k;
    reg        rbit, sbit, lsb;
    reg [8:0]  exp_calc;
    reg [23:0] m24;
    reg [24:0] m25r;
    reg [4:0]  shl, shr;
    begin
        if (v == 32'sd0) begin
            fix_to_fp32 = 32'd0;
        end else begin
            s = v[31];
            if (s) mag = ~v + 32'd1;
            else   mag = v;
            msb = 6'd0;
            for (k = 0; k < 32; k = k + 1)
                if (mag[k]) msb = k[5:0];
            // Normalize so the leading 1 is at bit 23.
            m = 32'd0; rbit = 1'b0; sbit = 1'b0;
            if (msb >= 6'd23) begin
                shr = msb - 6'd23;
                m   = mag >> shr;
                rem = mag - (m << shr);
                if (shr == 5'd0) begin
                    rbit = 1'b0; sbit = 1'b0;
                end else begin
                    rbit = (rem >> (shr - 5'd1)) & 32'd1;
                    sbit = |(rem & ((32'd1 << (shr - 5'd1)) - 32'd1));
                end
            end else begin
                shl = 6'd23 - msb;
                m   = mag << shl;
            end
            exp_calc = 9'd127 + {3'd0, msb} - 9'd16;
            m24 = m[23:0];
            lsb = m24[0];
            if (rbit && (sbit || lsb)) begin
                m25r = {1'b0, m[23:0]} + 25'd1;
                if (m25r[24]) begin
                    m24 = m25r[24:1];
                    exp_calc = exp_calc + 9'd1;
                end else begin
                    m24 = m25r[23:0];
                end
            end
            if (exp_calc >= 9'd255)
                fix_to_fp32 = {s, 8'hFF, 23'd0};
            else
                fix_to_fp32 = {s, exp_calc[7:0], m24[22:0]};
        end
    end
endfunction

// ---------------------------------------------------------------------------
// SFPU lane op: unary function on one fp32 element.
// Opcodes: 0 RELU, 1 EXP, 2 SQRT, 3 SIN, 4 GELU, 5 NEG, 6 ABS
// Non-linear ops use compact piecewise-linear tables in Q16.16:
//   EXP : n = floor(x*log2e), 8-segment PWL 2^f on [0,1), |err| < ~1e-3 rel
//   SQRT: fp32 exponent halving + 16-segment PWL sqrt of the mantissa,
//         |err| < ~2e-3 rel
//   SIN : range reduce to [-pi,pi], quarter-wave 8-segment PWL, |err| < 0.01
//   GELU: 12-segment piecewise linear table on [-3,3], |err| < 0.02
// ---------------------------------------------------------------------------
function [31:0] sfpu_lane;
    input [2:0]  op;
    input [31:0] x;
    reg signed [31:0] xf, yf, r, t, n, f, a;
    reg signed [49:0] pm;
    reg signed [35:0] p36;
    reg signed [15:0] qn;
    reg signed [19:0] g0, g1, gd;
    reg signed [29:0] gprod;
    reg signed [18:0] s0, s1, sd;
    reg signed [27:0] sprod;
    reg [31:0] sval;
    reg [3:0]  idx;
    reg [7:0]  frac8;
    reg [7:0]  e_out;
    reg [22:0] mant_out;
    reg [8:0]  e;
    reg signed [10:0] esh, eout_s;
    reg [23:0] sig;
    reg [24:0] m25;
    reg        sgn;
    begin
        xf = fp32_to_fix(x);
        e  = x[30:23];
        case (op)
        3'd0: sfpu_lane = x[31] ? 32'd0 : x;            // RELU
        3'd5: sfpu_lane = {~x[31], x[30:0]};            // NEG
        3'd6: sfpu_lane = {1'b0, x[30:0]};              // ABS
        3'd1: begin                                      // EXP
            pm = xf * 18'sd94548;
            t  = pm >>> 16;
            if (t > 32'sd917504)   t = 32'sd917504;      // +14
            if (t < -32'sd1048576) t = -32'sd1048576;    // -16
            n = t >>> 16;
            f = {16'd0, t[15:0]};
            idx   = f[15:13];
            frac8 = f[12:5];
            case (idx)
                5'd0: begin g0 = 32'sd65536; g1 = 32'sd71468; end
                5'd1: begin g0 = 32'sd71468; g1 = 32'sd77936; end
                5'd2: begin g0 = 32'sd77936; g1 = 32'sd84990; end
                5'd3: begin g0 = 32'sd84990; g1 = 32'sd92682; end
                5'd4: begin g0 = 32'sd92682; g1 = 32'sd101070; end
                5'd5: begin g0 = 32'sd101070; g1 = 32'sd110218; end
                5'd6: begin g0 = 32'sd110218; g1 = 32'sd120194; end
                5'd7: begin g0 = 32'sd120194; g1 = 32'sd131072; end
                default: begin g0 = 32'sd65536; g1 = 32'sd131072; end
            endcase
            gd = g1 - g0;
            gprod = gd * $signed({1'b0, frac8});
            yf = $signed({{12{g0[19]}}, g0}) + (gprod >>> 8);
            if (n >= 0) begin
                if (n > 32'sd15) yf = 32'sh7FFF_FFFF;
                else begin
                    pm = yf <<< n[3:0];
                    if (pm > 50'sd2147483647) yf = 32'sh7FFF_FFFF;
                    else yf = pm[31:0];
                end
            end else begin
                if (n < -32'sd24) yf = 32'sd0;
                else yf = yf >>> (-n[4:0]);
            end
            sfpu_lane = fix_to_fp32(yf);
        end
        3'd2: begin                                      // SQRT
            if (e == 8'hFF) begin
                sfpu_lane = (x[22:0] != 23'd0) ? 32'h7FC0_0000 : 32'h7F80_0000;
            end else if (e == 8'd0) begin
                sfpu_lane = 32'd0;
            end else if (x[31]) begin
                sfpu_lane = 32'h7FC0_0000;
            end else begin
                sig = {1'b1, x[22:0]};
                if (e[0] == 1'b0) m25 = {sig, 1'b0};
                else              m25 = {1'b0, sig};
                idx   = m25[24:21];
                frac8 = m25[20:13];
                case (idx)
                5'd0: begin s0 = 32'sd0; s1 = 32'sd32768; end
                5'd1: begin s0 = 32'sd32768; s1 = 32'sd46341; end
                5'd2: begin s0 = 32'sd46341; s1 = 32'sd56756; end
                5'd3: begin s0 = 32'sd56756; s1 = 32'sd65536; end
                5'd4: begin s0 = 32'sd65536; s1 = 32'sd73271; end
                5'd5: begin s0 = 32'sd73271; s1 = 32'sd80265; end
                5'd6: begin s0 = 32'sd80265; s1 = 32'sd86696; end
                5'd7: begin s0 = 32'sd86696; s1 = 32'sd92682; end
                5'd8: begin s0 = 32'sd92682; s1 = 32'sd98304; end
                5'd9: begin s0 = 32'sd98304; s1 = 32'sd103622; end
                5'd10: begin s0 = 32'sd103622; s1 = 32'sd108679; end
                5'd11: begin s0 = 32'sd108679; s1 = 32'sd113512; end
                5'd12: begin s0 = 32'sd113512; s1 = 32'sd118147; end
                5'd13: begin s0 = 32'sd118147; s1 = 32'sd122607; end
                5'd14: begin s0 = 32'sd122607; s1 = 32'sd126910; end
                5'd15: begin s0 = 32'sd126910; s1 = 32'sd131072; end
                    default: begin s0 = 19'sd65536; s1 = 19'sd65536; end
                endcase
                sd = s1 - s0;
                sprod = sd * $signed({1'b0, frac8});
                sval = $signed({{13{s0[18]}}, s0}) + (sprod >>> 8);
                mant_out = (sval - 32'd65536) << 7;
                esh = $signed({2'b00, e}) - 11'sd127;
                eout_s = 11'sd127 + (esh >>> 1);
                e_out = eout_s[7:0];
                sfpu_lane = {1'b0, e_out, mant_out};
            end
        end
        3'd3: begin                                      // SIN
            pm = xf * 15'sd10430;
            t  = pm >>> 32;
            qn = t[15:0];
            p36 = qn * 20'sd411775;
            r  = xf - p36[31:0];
            if (r > 32'sd205887)  r = r - 32'sd411775;
            if (r < -32'sd205887) r = r + 32'sd411775;
            sgn = r[31];
            if (sgn) a = -r; else a = r;
            if (a > 32'sd102943) a = 32'sd205887 - a;
            idx   = a[16:14];
            frac8 = a[13:6];
            case (idx)
                5'd0: begin g0 = 32'sd0; g1 = 32'sd16214; end
                5'd1: begin g0 = 32'sd16214; g1 = 32'sd31420; end
                5'd2: begin g0 = 32'sd31420; g1 = 32'sd44672; end
                5'd3: begin g0 = 32'sd44672; g1 = 32'sd55147; end
                5'd4: begin g0 = 32'sd55147; g1 = 32'sd62193; end
                5'd5: begin g0 = 32'sd62193; g1 = 32'sd65372; end
                5'd6: begin g0 = 32'sd65372; g1 = 32'sd64487; end
                5'd7: begin g0 = 32'sd64487; g1 = 32'sd59592; end
                default: begin g0 = 32'sd0; g1 = 32'sd0; end
            endcase
            gd = g1 - g0;
            gprod = gd * $signed({1'b0, frac8});
            yf = $signed({{12{g0[19]}}, g0}) + (gprod >>> 8);
            if (sgn) yf = -yf;
            sfpu_lane = fix_to_fp32(yf);
        end
        3'd4: begin                                      // GELU
            if (xf <= -32'sd196608)      sfpu_lane = 32'd0;
            else if (xf >= 32'sd196608)  sfpu_lane = x;
            else begin
                t = xf + 32'sd196608;
                idx   = {1'b0, t[18:15]};
                frac8 = t[14:7];
                case (idx)
                4'd0:  begin g0 = -32'sd265;   g1 = -32'sd1017;  end
                4'd1:  begin g0 = -32'sd1017;  g1 = -32'sd2982;  end
                4'd2:  begin g0 = -32'sd2982;  g1 = -32'sd6567;  end
                4'd3:  begin g0 = -32'sd6567;  g1 = -32'sd10398; end
                4'd4:  begin g0 = -32'sd10398; g1 = -32'sd10110; end
                4'd5:  begin g0 = -32'sd10110; g1 = 32'sd0;      end
                4'd6:  begin g0 = 32'sd0;      g1 = 32'sd22658;  end
                4'd7:  begin g0 = 32'sd22658;  g1 = 32'sd55138;  end
                4'd8:  begin g0 = 32'sd55138;  g1 = 32'sd91737;  end
                4'd9:  begin g0 = 32'sd91737;  g1 = 32'sd128090; end
                4'd10: begin g0 = 32'sd128090; g1 = 32'sd162823; end
                4'd11: begin g0 = 32'sd162823; g1 = 32'sd196343; end
                default: begin g0 = 32'sd162823; g1 = 32'sd196343; end
                endcase
                gd = g1 - g0;
                gprod = gd * $signed({1'b0, frac8});
                yf = $signed({{12{g0[19]}}, g0}) + (gprod >>> 8);
                sfpu_lane = fix_to_fp32(yf);
            end
        end
        default: sfpu_lane = x;
        endcase
    end
endfunction

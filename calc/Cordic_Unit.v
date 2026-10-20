`timescale 1ns / 1ps

// CORDIC for the engine. Q16.16 in and out, Q2.30 inside.
//   mode 0 sin/cos     r0 = sin a, r1 = cos a (s30/c30 = full precision, for tan)
//   mode 1 exp         r0 = e^a, r1 = sinh a, r2 = cosh a
//   mode 2 ln          r0 = ln a
//   mode 3 sqrt        r0 = sqrt a
//   mode 4 polar       r0 = |a + ib|, r1 = arg(a + ib)
// deg = 1 takes the sin/cos angle and gives the polar angle in degrees.
// Range reduction first, so every input works, then 24 (circular) or 26 (hyperbolic) steps.

module Cordic_Unit (
    input clk,
    input start,
    input [2:0] mode,
    input deg,
    input signed [31:0] a, b,
    output reg signed [31:0] r0 = 0,
    output reg signed [31:0] r1 = 0,
    output reg signed [31:0] r2 = 0,
    output reg v0 = 0,
    output reg v1 = 0,
    output reg v2 = 0,
    output reg signed [31:0] s30 = 0,
    output reg signed [31:0] c30 = 0,
    output reg done = 0,
    output busy
);

    localparam signed [47:0] K30 = 652032874, AH_INV30 = 1296540104, LN2_30 = 744261118,
                             HALFPI46 = 48'sd110534964875444, LN2_46 = 48'sd48775896626292,
                             TWO_OVER_PI32 = 2734261102, INV_LN2_31 = 3098164009,
                             DEG2RAD32 = 74961321, INV90_32 = 47721859, RAD2DEG18 = 15019745,
                             DEG90 = 5898240;
    localparam signed [35:0] PI30 = 36'sd3373259426;
    localparam signed [31:0] EXP_LIM = 753664;

    localparam PRE1 = 20, PRE2 = 21, PRE3 = 22, PRE4 = 23, EH_P0 = 24, EH_P3 = 25, EH_P4 = 26,
               LN_P3 = 27, RD1 = 28, RD2 = 29, FIT = 30, PO_P4 = 31, PRE5 = 32, CHECK = 33, LOADW = 34, FIT2 = 35, FIT3 = 36, CHECK0 = 37, PRESH = 38, SC_RND = 39;
    localparam IDLE = 0, MWAIT = 1, FINISH = 2, ITER_C = 3, ITER_H = 4,
               SC_K = 5, SC_R = 6, SC_Z = 7, SC_POST = 8,
               EH_N = 9, EH_R = 10, EH_P1 = 11, EH_P2 = 12,
               LN_P1 = 13, LN_P2 = 14, SQ_P1 = 15, SQ_P2 = 16,
               PO_P1 = 17, PO_P2 = 18, PO_P3 = 19;

    reg [5:0] state = IDLE, after = IDLE;
    reg [2:0] md = 0;
    reg dg = 0;
    reg signed [31:0] ain = 0, bin = 0;
    reg a_big = 0, a_small = 0, a_neg = 0, a_zero = 0, b_zero = 0;
    assign busy = (state != IDLE);

    // one shared multiplier, result two clocks after ma/mb are set
    reg signed [35:0] ma = 0;
    reg signed [47:0] mb = 0;
    reg signed [67:0] p1 = 0, p2 = 0;      // every product used fits in 68 bits
    reg [1:0] mcnt = 0;
    always @ (posedge clk) begin
        p1 <= ma * mb;
        p2 <= p1;
    end

    // CORDIC registers
    reg signed [35:0] x = 0, y = 0, z = 0;
    reg signed [35:0] lx = 0, ly = 0, lz = 0;
    reg ld = 0, run = 0, hyp = 0;
    reg [5:0] nxt = 0;
    reg vec = 0;                  // 1 = vectoring (drive y to 0), 0 = rotation (drive z to 0)
    reg [4:0] j = 0;
    reg signed [17:0] k = 0;      // quadrant count, or n for exp
    reg signed [6:0] sh = 0;      // exponent / shift kept for the last step
    reg signed [49:0] pp = 0, mm = 0;
    reg signed [51:0] f0 = 0, f1 = 0, f2 = 0;   // results before the range check
    reg [2:0] fmask = 0;
    reg signed [51:0] g = 0;       // ln / sqrt / polar result before the range check
    reg signed [51:0] fsel = 0;
    reg ok0 = 0, ok1 = 0, ok2 = 0;
    reg [5:0] rs = 0;
    reg [4:0] ksh = 0;    // bits left to shift for the exp scaling
    reg kneg = 0;

    // tables
    function [31:0] atan_t(input [4:0] i);
        case (i)
            0: atan_t = 843314857;  1: atan_t = 497837829;  2: atan_t = 263043837;
            3: atan_t = 133525159;  4: atan_t = 67021687;   5: atan_t = 33543516;
            6: atan_t = 16775851;   7: atan_t = 8388437;    8: atan_t = 4194283;
            9: atan_t = 2097149;    default: atan_t = 32'd1 << (30 - i);
        endcase
    endfunction
    function [31:0] atanh_t(input [4:0] i);
        case (i)
            1: atanh_t = 589812981; 2: atanh_t = 274247419; 3: atanh_t = 134923406;
            4: atanh_t = 67196451;  5: atanh_t = 33565361;  6: atanh_t = 16778582;
            7: atanh_t = 8388779;   8: atanh_t = 4194325;   9: atanh_t = 2097155;
            default: atanh_t = 32'd1 << (30 - i);
        endcase
    endfunction
    // hyperbolic step j -> shift i (4 and 13 are done twice)
    // shift and angle for the current step, set one clock ahead
    reg [4:0] si = 0, sn = 0;
    reg signed [35:0] at = 0;
    wire [4:0] jn = j + 1;
    wire [4:0] hn = (jn < 4) ? jn + 1 : (jn < 14) ? jn : jn - 1;

    wire signed [35:0] xs = x >>> si, ys = y >>> si;
    wire dpos = vec ? y[35] : !z[35];        // direction of this step

    function [4:0] msb(input [31:0] v);      // index of the top 1 bit
        integer t;
        begin
            msb = 0;
            for (t = 0; t < 32; t = t + 1)
                if (v[t]) msb = t;
        end
    endfunction

    function signed [31:0] rnd14(input signed [63:0] v);
        reg signed [63:0] t;
        begin
            t = (v + 8192) >>> 14;
            rnd14 = t[31:0];
        end
    endfunction
    function fits14(input signed [63:0] v);  // does rnd14(v) fit in 32 bits
        reg signed [63:0] t;
        begin
            t = (v + 8192) >>> 14;
            fits14 = (t >= -64'sd2147483648) && (t <= 64'sd2147483647);
        end
    endfunction

    // input scaling for ln, sqrt and polar, spread over PRE1-PRE3
    reg [31:0] amag = 0, bmag = 0;
    reg [4:0] am = 0;
    reg [32:0] big = 0;
    reg [5:0] sc = 0;             // ln / sqrt left shift
    reg signed [6:0] ps = 0;      // polar shift (negative = right)
    reg signed [35:0] ux = 0, uy = 0;
    reg [5:0] scnt = 0;
    reg sright = 0;
    wire [51:0] r52 = {ain[21:0], 30'd0} - p2[51:0] + (52'd1 << 15);   // low bits of (a << 30) - p2 + 2^15

    // the CORDIC steps themselves: load, or one step every two clocks while run is high
    // (ph 0: shift, ph 1: add)
    reg ph = 0;
    reg signed [35:0] xsr = 0, ysr = 0;
    reg dr = 0;
    always @ (posedge clk) begin
        if (ld) begin
            x <= lx;
            y <= ly;
            z <= lz;
        end
        else if (run && !ph) begin
            xsr <= xs;
            ysr <= ys;
            dr <= dpos;
        end
        else if (run && ph) begin
            if (dr) begin
                x <= hyp ? x + ysr : x - ysr;
                y <= y + xsr;
                z <= z - at;
            end
            else begin
                x <= hyp ? x - ysr : x + ysr;
                y <= y - xsr;
                z <= z + at;
            end
        end
    end

    always @ (posedge clk) begin
        done <= 0;
        case (state)
            IDLE: if (start) begin
                md <= mode;
                dg <= deg;
                ain <= a;
                bin <= b;
                state <= CHECK0;
            end

            CHECK0: begin
                a_big <= (ain > EXP_LIM);
                a_small <= (ain < -EXP_LIM);
                a_neg <= ain[31];
                a_zero <= (ain == 0);
                b_zero <= (bin == 0);
                state <= CHECK;
            end

            CHECK: begin
                v0 <= 0; v1 <= 0; v2 <= 0;
                r0 <= 0; r1 <= 0; r2 <= 0;
                j <= 0;
                case (md)
                    0: begin
                        ma <= ain;
                        mb <= dg ? INV90_32 : TWO_OVER_PI32;
                        mcnt <= 0; after <= SC_K; state <= MWAIT;
                    end
                    1: begin
                        if (a_big) state <= FINISH;
                        else if (a_small) begin
                            v0 <= 1;
                            state <= FINISH;
                        end
                        else begin
                            ma <= ain;
                            mb <= INV_LN2_31;
                            mcnt <= 0; after <= EH_N; state <= MWAIT;
                        end
                    end
                    2: begin
                        if (a_neg || a_zero) state <= FINISH;
                        else begin
                            state <= PRE1;
                            vec <= 1;
                        end
                    end
                    3: begin
                        if (a_neg) state <= FINISH;
                        else if (a_zero) begin
                            v0 <= 1;
                            state <= FINISH;
                        end
                        else begin
                            state <= PRE1;
                            vec <= 1;
                        end
                    end
                    default: begin
                        if (a_zero && b_zero) begin
                            v0 <= 1; v1 <= 1;
                            state <= FINISH;
                        end
                        else begin
                            state <= PRE1;
                            vec <= 1;
                        end
                    end
                endcase
            end

            // ---- input scaling (ln, sqrt, polar) ----
            PRE1: begin
                amag <= ain[31] ? -ain : ain;
                bmag <= bin[31] ? -bin : bin;
                am <= msb(ain);
                state <= PRE2;
            end
            PRE2: begin
                big <= (amag > bmag) ? {ain == 32'h80000000, amag} : {bin == 32'h80000000, bmag};
                if (md == 2) begin
                    sc <= 30 - am;
                    sh <= $signed({2'd0, am}) - 7'sd16;
                end
                else if (((14 - (30 - am)) & 1) != 0) begin
                    sc <= 29 - am;
                    sh <= (7'sd14 - $signed({1'b0, 6'd29 - am})) >>> 1;
                end
                else begin
                    sc <= 30 - am;
                    sh <= (7'sd14 - $signed({1'b0, 6'd30 - am})) >>> 1;
                end
                state <= PRE3;
            end
            PRE3: begin
                if (md == 4)
                    ps <= big[32] ? -7'sd3 : 7'sd28 - $signed({2'd0, msb(big[31:0])});
                state <= PRE4;
            end
            PRE4: begin
                // shift the inputs one bit per clock (ln/sqrt: left by sc; polar: by ps either way)
                if (md == 4) begin
                    ux <= {{4{ain[31]}}, ain};
                    uy <= {{4{bin[31]}}, bin};
                    scnt <= ps[6] ? -ps[5:0] : ps[5:0];
                    sright <= ps[6];
                end
                else begin
                    ux <= {4'd0, ain};
                    scnt <= sc;
                    sright <= 0;
                end
                state <= PRESH;
            end
            PRESH: begin
                if (scnt != 0) begin
                    ux <= sright ? (ux >>> 1) : (ux <<< 1);
                    uy <= sright ? (uy >>> 1) : (uy <<< 1);
                    scnt <= scnt - 1;
                end
                else state <= PRE5;
            end
            PRE5: begin
                j <= 0;
                if (md == 2) begin
                    lx <= ux + (36'sd1 <<< 30);
                    ly <= ux - (36'sd1 <<< 30);
                    lz <= 0;
                    state <= LOADW; nxt <= ITER_H; hyp <= 1; ld <= 1;
                    si <= 1; at <= 36'sd589812981;
                end
                else if (md == 3) begin
                    lx <= ux + (36'sd1 <<< 28);
                    ly <= ux - (36'sd1 <<< 28);
                    lz <= 0;
                    state <= LOADW; nxt <= ITER_H; hyp <= 1; ld <= 1;
                    si <= 1; at <= 36'sd589812981;
                end
                else begin
                    // polar: turn by pi if the point is on the left
                    lx <= ux[35] ? -ux : ux;
                    ly <= ux[35] ? -uy : uy;
                    lz <= !ux[35] ? 36'sd0 : (!uy[35] ? PI30 : -PI30);
                    sh <= ps;
                    state <= LOADW; nxt <= ITER_C; hyp <= 0; ld <= 1;
                    si <= 0; at <= 36'sd843314857;
                end
            end

            MWAIT: begin
                mcnt <= mcnt + 1;
                if (mcnt == 2) state <= after;
            end

            // ---- sin / cos range reduction ----
            SC_K: begin
                k <= ($signed(p2[67:47]) + 21'sd1) >>> 1;     // (p2 + 2^47) >> 48
                ma <= ($signed(p2[67:47]) + 21'sd1) >>> 1;
                mb <= dg ? DEG90 : HALFPI46;
                mcnt <= 0; after <= SC_R; state <= MWAIT;
            end
            SC_R: begin
                if (dg) begin
                    ma <= ain - $signed(p2[35:0]);     // remainder in degrees (exact)
                    mb <= DEG2RAD32;
                    mcnt <= 0; after <= SC_Z; state <= MWAIT;
                end
                else begin
                    lz <= $signed(r52[51:16]);          // ((a << 30) - p2 + 2^15) >> 16
                    lx <= K30;
                    ly <= 0;
                    vec <= 0;
                    j <= 0;
                    state <= LOADW; nxt <= ITER_C; hyp <= 0; ld <= 1;
                    si <= 0; at <= 36'sd843314857;
                end
            end
            SC_Z: begin
                lz <= ($signed(p2[53:17]) + 37'sd1) >>> 1;      // (p2 + 2^17) >> 18
                lx <= K30;
                ly <= 0;
                vec <= 0;
                j <= 0;
                state <= LOADW; nxt <= ITER_C; hyp <= 0; ld <= 1;
                    si <= 0; at <= 36'sd843314857;
            end

            // ---- circular steps (sin/cos rotation, polar vectoring) ----
            ITER_C: begin
                ph <= !ph;
                if (!ph) sn <= jn;
                else begin
                    if (j == 23) begin
                        run <= 0;
                        state <= (md == 0) ? SC_POST : PO_P1;
                    end
                    j <= j + 1;
                    si <= sn;
                    at <= $signed({4'd0, atan_t(sn)});
                end
            end

            ITER_H: begin
                ph <= !ph;
                if (!ph) sn <= hn;
                else begin
                    if (j == 25) begin
                        run <= 0;
                        state <= (md == 1) ? EH_P0 : (md == 2) ? LN_P1 : SQ_P1;
                    end
                    j <= j + 1;
                    si <= sn;
                    at <= $signed({4'd0, atanh_t(sn)});
                end
            end

            LOADW: begin
                ld <= 0;
                run <= 1;
                ph <= 0;
                state <= nxt;
            end

            SC_POST: begin            // pick sin and cos for the quadrant, round next clock
                case (k[1:0])
                    0: begin s30 <= y; c30 <= x; end
                    1: begin s30 <= x; c30 <= -y; end
                    2: begin s30 <= -y; c30 <= -x; end
                    3: begin s30 <= -x; c30 <= y; end
                endcase
                state <= SC_RND;
            end
            SC_RND: begin
                r0 <= rnd14(s30);
                r1 <= rnd14(c30);
                v0 <= 1; v1 <= 1;
                state <= FINISH;
            end

            // ---- exp / sinh / cosh ----
            EH_N: begin
                k <= ($signed(p2[67:46]) + 22'sd1) >>> 1;     // (p2 + 2^46) >> 47
                ma <= ($signed(p2[67:46]) + 22'sd1) >>> 1;
                mb <= LN2_46;
                mcnt <= 0; after <= EH_R; state <= MWAIT;
            end
            EH_R: begin
                lz <= $signed(r52[51:16]);
                lx <= AH_INV30;
                ly <= 0;
                vec <= 0;
                j <= 0;
                state <= LOADW; nxt <= ITER_H; hyp <= 1; ld <= 1;
                    si <= 1; at <= 36'sd589812981;
            end
            EH_P0: begin
                pp <= x + y;                   // e^r and e^-r, before the 2^n
                mm <= x - y;
                kneg <= k[17];
                ksh <= k[17] ? -k[4:0] : k[4:0];
                state <= EH_P1;
            end
            EH_P1: begin                       // times 2^n, one bit per clock
                if (ksh != 0) begin
                    pp <= kneg ? (pp >>> 1) : (pp <<< 1);
                    mm <= kneg ? (mm <<< 1) : (mm >>> 1);
                    ksh <= ksh - 1;
                end
                else state <= EH_P2;
            end
            EH_P2: begin
                f0 <= pp + 8192;
                f1 <= pp - mm;
                f2 <= pp + mm;
                state <= EH_P3;
            end
            EH_P3: begin
                f0 <= f0 >>> 14;
                f1 <= (f1 >>> 1) + 8192;
                f2 <= (f2 >>> 1) + 8192;
                state <= EH_P4;
            end
            EH_P4: begin
                f1 <= f1 >>> 14;
                f2 <= f2 >>> 14;
                fmask <= 3'b111;
                state <= FIT;
            end

            // ---- ln ----
            LN_P1: begin
                ma <= sh;
                mb <= LN2_30;
                mcnt <= 0; after <= LN_P2; state <= MWAIT;
            end
            LN_P2: begin
                g <= (z <<< 1) + $signed(p2[39:0]);
                state <= LN_P3;
            end
            LN_P3: begin
                g <= (g + 8192) >>> 14;
                fmask <= 3'b001;
                state <= FIT;
            end

            // ---- sqrt ----
            SQ_P1: begin
                ma <= x;
                mb <= AH_INV30;
                mcnt <= 0; after <= SQ_P2; state <= MWAIT;
            end
            SQ_P2: begin
                g <= ($signed(p2[67:29]) + 39'sd1) >>> 1;       // (p2 + 2^29) >> 30
                rs <= 14 - sh;
                fmask <= 3'b001;
                state <= RD1;
            end

            // ---- polar ----
            PO_P1: begin
                ma <= x;
                mb <= K30;
                mcnt <= 0; after <= PO_P2; state <= MWAIT;
            end
            PO_P2: begin
                g <= ($signed(p2[67:29]) + 39'sd1) >>> 1;
                ma <= z;
                mb <= RAD2DEG18;
                mcnt <= 0; after <= PO_P3; state <= MWAIT;
            end
            PO_P3: begin
                f1 <= dg ? (($signed(p2[67:31]) + 37'sd1) >>> 1) : ((z + 8192) >>> 14);
                if (sh <= 0) g <= g <<< ((-sh) & 3);
                rs <= (sh > 0) ? sh : 0;
                fmask <= 3'b011;
                state <= PO_P4;
            end
            PO_P4: state <= (rs != 0) ? RD1 : FIT;

            // ---- round f0 off by rs bits ----
            // round g off by rs bits, one bit per clock: ((g >> (rs-1)) + 1) >> 1
            RD1: begin
                if (rs > 1) begin
                    g <= g >>> 1;
                    rs <= rs - 1;
                end
                else begin
                    g <= (g + 1) >>> 1;
                    state <= FIT;
                end
            end

            // ---- range check, then out ----
            FIT: begin
                fsel <= (md == 1) ? f0 : g;
                state <= FIT2;
            end
            FIT2: begin
                ok0 <= (fsel >= -52'sd2147483648) && (fsel <= 52'sd2147483647);
                ok1 <= (f1 >= -52'sd2147483648) && (f1 <= 52'sd2147483647);
                ok2 <= (f2 >= -52'sd2147483648) && (f2 <= 52'sd2147483647);
                state <= FIT3;
            end
            FIT3: begin
                if (fmask[0]) begin v0 <= ok0; r0 <= ok0 ? fsel[31:0] : 0; end
                if (fmask[1]) begin v1 <= ok1; r1 <= ok1 ? f1[31:0] : 0; end
                if (fmask[2]) begin v2 <= ok2; r2 <= ok2 ? f2[31:0] : 0; end
                state <= FINISH;
            end

            FINISH: begin
                // a failed polar magnitude makes both outputs invalid
                if (md == 4 && !v0) begin
                    v1 <= 0;
                    r0 <= 0;
                    r1 <= 0;
                end
                done <= 1;
                state <= IDLE;
            end

            default: state <= IDLE;
        endcase
    end

endmodule

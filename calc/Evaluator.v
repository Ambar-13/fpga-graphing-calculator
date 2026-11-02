`timescale 1ns / 1ps

// Runs one step list (a formula in RPN) for given x, y, z and returns value + valid.
// 8-deep stack, 64 registers for LDR/STR (programs use 0-31, the 3D mode keeps planes in 32-47).
// Uses the shared Divider and Cordic_Unit.
// Step = {op[7:0], value[31:0]}, 64 steps per slot; the op codes are in model/steps.py.

module Evaluator (
    input clk,
    input start,
    input [3:0] slot,
    input signed [31:0] xin, yin, zin, ans,
    input deg,
    output reg signed [31:0] value = 0,
    output reg valid = 0,
    output reg has_eq = 0,
    output reg done = 0,
    output busy,

    output reg [9:0] step_addr = 0,
    input [39:0] step_q,

    input rf_we,
    input [5:0] rf_addr,
    input [32:0] rf_wdata,
    output [32:0] rf_rdata,

    output reg div_start = 0,
    output reg signed [31:0] div_a = 0,
    output reg signed [31:0] div_b = 0,
    input div_done,
    input signed [31:0] div_q,
    input div_valid,

    output reg cor_start = 0,
    output reg [2:0] cor_mode = 0,
    output reg signed [31:0] cor_a = 0,
    input cor_done,
    input signed [31:0] cor_r0, cor_r1, cor_r2, cor_s30, cor_c30,
    input cor_v0, cor_v1, cor_v2
);

    localparam END = 8'h00, NUM = 8'h01, OPX = 8'h02, OPY = 8'h03, OPZ = 8'h04, ANS = 8'h05,
               LDR = 8'h06, STR = 8'h07,
               ADD = 8'h10, SUB = 8'h11, MUL = 8'h12, DIV = 8'h13, POW = 8'h14, NEG = 8'h15, EQ = 8'h16,
               SIN = 8'h20, COS = 8'h21, TAN = 8'h22, SINH = 8'h23, COSH = 8'h24, TANH = 8'h25,
               LN = 8'h26, LOG = 8'h27, EXP = 8'h28, SQRT = 8'h29, ABS = 8'h2A;
    localparam signed [31:0] ONE = 32'sd65536, INV_LN10 = 32'sd28462, TANH_LIM = 32'sd524288;

    localparam IDLE = 0, WAIT = 1, PREP = 2, DECODE = 3, FLAGS = 4, EXEC = 5, ALU2 = 6,
               MULW = 7, DIVW = 8, CORW = 9, A_COR = 10, PUT = 11, NEXT = 12, FINISH = 13,
               P_LOOP = 14, P_SQ = 15, P_MULR = 16, P_MULB = 17, P_END = 18, P_LNW = 19, P_MULT = 20;

    // where a result comes from (rsel)
    localparam R_ALU = 0, R_MUL = 1, R_DIV = 2, R_C0 = 3, R_C1 = 4, R_C2 = 5, R_CONST = 6, R_POW = 7;

    // op classes (decided in PREP)
    localparam C_END = 0, C_PUSH = 1, C_STR = 2, C_TWO = 3, C_ONE = 4;

    reg [4:0] state = IDLE, ret = IDLE;
    reg running = 0;
    assign busy = running;

    reg [3:0] sl = 0;
    reg [5:0] idx = 0;
    reg signed [31:0] x = 0, y = 0, z = 0;
    reg bad = 0;
    reg [7:0] op = 0;
    reg [2:0] cls = 0;
    reg [5:0] ra = 0;             // register number for LDR/STR
    reg signed [31:0] pv = 0;     // value a push would use
    reg pok = 0;

    // stack
    reg signed [31:0] sv [0:7];
    reg [7:0] sok = 0;
    reg [3:0] sp = 0;
    wire [2:0] t1 = sp - 1, t2 = sp - 2;

    // registers
    reg [32:0] rf [0:63];
    integer n;
    initial for (n = 0; n < 64; n = n + 1) rf[n] = {1'b1, 32'd0};
    assign rf_rdata = rf[rf_addr];
    reg wr = 0;
    reg [5:0] wr_a = 0;
    reg [32:0] wr_d = 0;

    // operands copied out of the stack, and tests on them
    reg signed [31:0] oa = 0, ob = 0;
    reg oka = 0, okb = 0;
    reg b_int = 0, a_pos = 0, a_zero = 0, b_pos = 0, t_hi = 0, t_lo = 0;
    reg [1:0] csel = 0, cpost = 0, aop = 0;
    reg is_alu = 0;
    (* use_dsp = "yes" *) wire signed [32:0] sum = {oa[31], oa} + {ob[31], ob};
    wire signed [32:0] dif = {oa[31], oa} - {ob[31], ob};
    (* use_dsp = "yes" *) reg signed [32:0] alu = 0;
    reg aok = 0;

    // result: written back to the stack in PUT
    reg [2:0] dst = 0;
    reg [3:0] nsp = 0;
    reg [2:0] rsel = 0;
    reg signed [31:0] cval = 0;
    reg cok = 0;

    // multiplier (Q16.16, rounded), result 4 clocks after ma/mb
    reg signed [31:0] ma = 0, mb = 0;
    reg signed [63:0] mp1 = 0, mp2 = 0, mrnd = 0;
    reg [1:0] mcnt = 0;
    always @ (posedge clk) begin
        mp1 <= ma * mb;
        mp2 <= mp1;
        mrnd <= (mp2 + 64'sd32768) >>> 16;
    end
    reg signed [31:0] mres = 0;
    reg mok = 0;

    // power
    reg signed [31:0] pb = 0, pr = 0, pbase = 0;
    reg pr_ok = 0, pb_ok = 0;
    reg [15:0] pe = 0;

    task mul_go(input signed [31:0] p, input signed [31:0] q, input [4:0] back);
        begin
            ma <= p;
            mb <= q;
            mcnt <= 0;
            ret <= back;
            state <= MULW;
        end
    endtask
    task div_go(input signed [31:0] p, input signed [31:0] q);
        begin
            div_a <= p;
            div_b <= q;
            div_start <= 1;
            rsel <= R_DIV;
            state <= DIVW;
        end
    endtask
    task cor_go(input [2:0] m, input signed [31:0] p, input [4:0] back);
        begin
            cor_mode <= m;
            cor_a <= p;
            cor_start <= 1;
            ret <= back;
            state <= CORW;
        end
    endtask
    task give(input ok, input signed [31:0] v);      // a constant result
        begin
            cok <= ok;
            cval <= v;
            rsel <= R_CONST;
            state <= PUT;
        end
    endtask

    // inputs are taken when a run starts
    always @ (posedge clk)
        if (start && !running) begin
            sl <= slot;
            x <= xin;
            y <= yin;
            z <= zin;
        end

    always @ (posedge clk) begin
        done <= 0;
        div_start <= 0;
        cor_start <= 0;
        // one write port for the registers: STR (via wr_*) or the outside when idle
        wr <= 0;
        if (wr)
            rf[wr_a] <= wr_d;
        else if (rf_we && !running)
            rf[rf_addr] <= rf_wdata;

        case (state)
            IDLE: if (start) begin
                running <= 1;
                idx <= 0;
                sp <= 0;
                bad <= 0;
                has_eq <= 0;
                step_addr <= {slot, 6'd0};
                state <= WAIT;
            end

            WAIT: state <= PREP;

            // copy the step out of the memory, sort it, pick the value a push would use
            PREP: begin
                op <= step_q[39:32];
                ra <= step_q[5:0];
                case (step_q[39:32])
                    NUM, OPX, OPY, OPZ, ANS, LDR: cls <= C_PUSH;
                    STR: cls <= C_STR;
                    ADD, SUB, MUL, DIV, POW, EQ: cls <= C_TWO;
                    NEG, ABS, SIN, COS, TAN, SINH, COSH, TANH, LN, LOG, EXP, SQRT: cls <= C_ONE;
                    default: cls <= C_END;
                endcase
                case (step_q[39:32])
                    NUM: begin pv <= step_q[31:0]; pok <= 1; end
                    OPX: begin pv <= x; pok <= 1; end
                    OPY: begin pv <= y; pok <= 1; end
                    OPZ: begin pv <= z; pok <= 1; end
                    ANS: begin pv <= ans; pok <= 1; end
                    default: begin pv <= rf[step_q[5:0]][31:0]; pok <= rf[step_q[5:0]][32]; end
                endcase
                state <= DECODE;
            end

            DECODE: case (cls)
                C_PUSH: begin
                    if (sp == 8) begin
                        bad <= 1;
                        state <= FINISH;
                    end
                    else begin
                        sv[sp[2:0]] <= pv;
                        sok[sp[2:0]] <= pok;
                        sp <= sp + 1;
                        state <= NEXT;
                    end
                end
                C_STR: begin
                    if (sp == 0) begin
                        bad <= 1;
                        state <= FINISH;
                    end
                    else begin
                        wr <= 1;
                        wr_a <= ra;
                        wr_d <= {sok[t1], sv[t1]};
                        sp <= sp - 1;
                        state <= NEXT;
                    end
                end
                C_TWO: begin
                    if (sp < 2) begin
                        bad <= 1;
                        state <= FINISH;
                    end
                    else begin
                        dst <= t2;
                        nsp <= sp - 1;
                        if (op == EQ) has_eq <= 1;
                        oa <= sv[t2]; ob <= sv[t1];
                        oka <= sok[t2]; okb <= sok[t1];
                        state <= FLAGS;
                    end
                end
                C_ONE: begin
                    if (sp == 0) begin
                        bad <= 1;
                        state <= FINISH;
                    end
                    else begin
                        dst <= t1;
                        nsp <= sp;
                        ob <= sv[t1];
                        oka <= 1; okb <= sok[t1];
                        state <= FLAGS;
                    end
                end
                default: state <= FINISH;
            endcase

            FLAGS: begin
                b_int <= (ob[15:0] == 0);
                a_pos <= (oa > 0);
                a_zero <= (oa == 0);
                b_pos <= (ob > 0);
                t_hi <= (ob >= TANH_LIM);
                t_lo <= (ob <= -TANH_LIM);
                csel <= (op == COS || op == SINH) ? 2'd1 : (op == COSH) ? 2'd2 : 2'd0;
                cpost <= (op == TAN) ? 2'd1 : (op == TANH) ? 2'd2 : (op == LOG) ? 2'd3 : 2'd0;
                aop <= (op == ADD) ? 2'd0 : (op == NEG) ? 2'd2 : (op == ABS) ? 2'd3 : 2'd1;
                is_alu <= (op == ADD || op == SUB || op == EQ || op == NEG || op == ABS);
                state <= EXEC;
            end

            EXEC: begin
                if (!(oka && okb)) give(0, 0);
                else if (is_alu) begin
                    case (aop)
                        0: alu <= sum;
                        1: alu <= dif;
                        2: alu <= -{ob[31], ob};
                        default: alu <= ob[31] ? -{ob[31], ob} : {ob[31], ob};
                    endcase
                    state <= ALU2;
                end
                else case (op)
                    MUL: begin rsel <= R_MUL; mul_go(oa, ob, PUT); end
                    DIV: div_go(oa, ob);
                    POW: begin
                        pb <= ob;
                        if (b_int) begin
                            pe <= ob[31] ? -ob[31:16] : ob[31:16];
                            pr <= ONE; pr_ok <= 1;
                            pbase <= oa; pb_ok <= 1;
                            state <= P_LOOP;
                        end
                        else if (a_pos) cor_go(2, oa, P_LNW);
                        else if (a_zero) give(b_pos, 0);
                        else give(0, 0);
                    end
                    SIN, COS, TAN: cor_go(0, ob, A_COR);
                    SINH, COSH, EXP: cor_go(1, ob, A_COR);
                    TANH: begin
                        if (t_hi) give(1, ONE);
                        else if (t_lo) give(1, -ONE);
                        else cor_go(1, ob, A_COR);
                    end
                    LN, LOG: cor_go(2, ob, A_COR);
                    default: cor_go(3, ob, A_COR);   // SQRT
                endcase
            end

            ALU2: begin
                aok <= (alu >= -33'sd2147483648) && (alu <= 33'sd2147483647);
                rsel <= R_ALU;
                state <= PUT;
            end

            // waits on the shared units
            MULW: begin
                mcnt <= mcnt + 1;
                if (mcnt == 3) begin
                    mres <= mrnd[31:0];
                    mok <= (mrnd >= -64'sd2147483648) && (mrnd <= 64'sd2147483647);
                    state <= ret;
                end
            end
            DIVW: if (div_done) state <= PUT;
            CORW: if (cor_done) state <= ret;

            A_COR: case (cpost)
                0: begin
                    rsel <= (csel == 1) ? R_C1 : (csel == 2) ? R_C2 : R_C0;
                    state <= PUT;
                end
                1: div_go(cor_s30, cor_c30);                  // tan
                2: div_go(cor_r1, cor_r2);                    // tanh
                default: begin                                // log = ln / ln 10
                    if (cor_v0) begin
                        rsel <= R_MUL;
                        mul_go(cor_r0, INV_LN10, PUT);
                    end
                    else give(0, 0);
                end
            endcase

            // power: whole exponents by repeated squaring, others as e^(b ln a)
            P_LOOP: begin
                if (pe == 0) state <= P_END;
                else if (pe[0]) begin
                    if (!pb_ok) begin
                        pr_ok <= 0;
                        state <= P_SQ;
                    end
                    else if (pr_ok) mul_go(pr, pbase, P_MULR);
                    else state <= P_SQ;
                end
                else state <= P_SQ;
            end
            P_MULR: begin
                pr <= mres;
                pr_ok <= mok;
                state <= P_SQ;
            end
            P_SQ: begin
                pe <= pe >> 1;
                if (pe[15:1] != 0) mul_go(pbase, pbase, P_MULB);
                else state <= P_LOOP;
            end
            P_MULB: begin
                pbase <= mres;
                pb_ok <= pb_ok && mok;
                state <= P_LOOP;
            end
            P_END: begin
                if (!pr_ok) give(0, 0);
                else if (pb[31]) div_go(ONE, pr);
                else begin
                    rsel <= R_POW;
                    state <= PUT;
                end
            end
            P_LNW: mul_go(pb, cor_r0, P_MULT);
            P_MULT: begin
                if (mok) begin
                    rsel <= R_C0;
                    cor_go(1, mres, PUT);
                end
                else give(0, 0);
            end

            // write the result back to the stack
            PUT: begin
                case (rsel)
                    R_ALU:   begin sv[dst] <= alu[31:0]; sok[dst] <= aok; end
                    R_MUL:   begin sv[dst] <= mres;      sok[dst] <= mok; end
                    R_DIV:   begin sv[dst] <= div_q;     sok[dst] <= div_valid; end
                    R_C0:    begin sv[dst] <= cor_r0;    sok[dst] <= cor_v0; end
                    R_C1:    begin sv[dst] <= cor_r1;    sok[dst] <= cor_v1; end
                    R_C2:    begin sv[dst] <= cor_r2;    sok[dst] <= cor_v2; end
                    R_CONST: begin sv[dst] <= cval;      sok[dst] <= cok; end
                    default: begin sv[dst] <= pr;        sok[dst] <= 1; end
                endcase
                sp <= nsp;
                state <= NEXT;
            end

            NEXT: begin
                if (idx == 63) state <= FINISH;
                else begin
                    idx <= idx + 1;
                    step_addr <= {sl, idx + 6'd1};
                    state <= WAIT;
                end
            end

            FINISH: begin
                if (bad || sp != 1) begin
                    valid <= 0;
                    value <= 0;
                end
                else begin
                    valid <= sok[0];
                    value <= sok[0] ? sv[0] : 0;
                end
                done <= 1;
                running <= 0;
                state <= IDLE;
            end

            default: state <= IDLE;
        endcase
    end

endmodule

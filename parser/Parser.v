`timescale 1ns / 1ps

// typed tokens to step list, shunting-yard
// bad formula empty list, reports position

module Parser (
    input clk,
    input start,
    input [3:0] slot,
    input hold,                     // wait until the last step leaves
    output busy,

    // tokens of the slot being parsed
    output [3:0] t_slot,
    output [4:0] t_idx,
    input [7:0] t_tok,              // one clock after t_idx
    input [5:0] t_len,

    // steps to the engine
    output reg pw_we = 0,
    output reg [9:0] pw_addr = 0,
    output reg [39:0] pw_data = 0,

    // result, done is high for one clock
    output reg done = 0,
    output reg [3:0] done_slot = 0,
    output reg bad = 0,
    output reg blank = 0,           // nothing was typed
    output reg no_draw = 0,         // valid maths but this slot cannot show it
    output reg [4:0] bad_pos = 0
);

    // engine op codes
    localparam END = 8'h00, NUM = 8'h01, OPX = 8'h02, OPY = 8'h03, OPZ = 8'h04, ANS = 8'h05,
               ADD = 8'h10, SUB = 8'h11, MUL = 8'h12, DIV = 8'h13, POW = 8'h14, NEG = 8'h15, EQ = 8'h16,
               LPAR = 8'hFF;
    localparam PI = 32'h0003243F, E = 32'h0002B7E1;

    localparam IDLE = 0, FETCH = 1, TOK = 2, OPS = 3, CLOSE = 4, FIN = 5, LAST = 6, ERR = 7, ERR2 = 8, TRK = 9;
    // last thing nothing, '(', operator or value
    localparam P_NONE = 0, P_OPEN = 1, P_OP = 2, P_VAL = 3;

    reg [3:0] state = IDLE;
    reg [3:0] s = 0;
    reg [5:0] i = 0;                // token index
    reg [5:0] n = 0;                // steps written
    reg [1:0] prev = P_NONE;
    // plain terms add up here so they can cancel
    reg signed [11:0] nx = 0, ny = 0, nz = 0;
    reg [2:0] other = 0;            // z, y, x used inside a bigger term
    reg [2:0] plain = 0;            // variable waiting to see what follows it
    reg plain_neg = 0;
    reg [7:0] plain_k = 0;          // number in front of it
    localparam T_START = 0, T_NUM = 1, T_MUL = 2, T_OTHER = 3;
    reg [1:0] term = T_START;       // how far into the current term
    reg term_neg = 0;
    reg [7:0] coef = 0;
    reg [3:0] depth = 0;            // brackets open
    reg has_eq = 0;
    reg [1:0] eqs = 0;              // equals signs outside brackets
    reg y_first = 0;                // 2D formula started with y

    reg [7:0] st [0:15];            // operator stack
    reg [4:0] sp = 0;
    wire [7:0] top = st[sp - 1];

    reg [7:0] o = 0;                // operator waiting to go on the stack
    reg o_tok = 0;                  // token at i or implied '*'

    // number being read, whole and fraction
    reg innum = 0, point = 0;
    reg [15:0] whole = 0;
    reg [55:0] frac = 0;
    reg [3:0] fk = 0;

    assign busy = (state != IDLE);
    assign t_slot = s;
    assign t_idx = i[4:0];

    wire at_end = (i == t_len);
    wire [7:0] c = at_end ? 8'h00 : t_tok;
    wire is_digit = (c >= "0" && c <= "9");
    wire [3:0] dig = c - "0";
    wire starts_val = is_digit || c == "." || c == "x" || c == "y" || c == "z" || c == "(" ||
                      (c >= 8'h80 && c <= 8'h8D);
    wire is_func = (c >= 8'h80 && c <= 8'h8A);
    wire [7:0] bin = (c == "+") ? ADD : (c == "-") ? SUB : (c == "*") ? MUL :
                     (c == "/") ? DIV : (c == "^") ? POW : EQ;

    function [2:0] prec(input [7:0] op);
        case (op)
            EQ: prec = 0;
            ADD, SUB: prec = 1;
            MUL, DIV: prec = 2;
            NEG: prec = 3;
            default: prec = 4;
        endcase
    endfunction

    // 2^56 / 10^k, rounded
    function [55:0] tenth(input [3:0] k);
        case (k)
            1: tenth = 56'd7205759403792794;
            2: tenth = 56'd720575940379279;
            3: tenth = 56'd72057594037928;
            4: tenth = 56'd7205759403793;
            5: tenth = 56'd720575940379;
            6: tenth = 56'd72057594038;
            7: tenth = 56'd7205759404;
            default: tenth = 56'd720575940;
        endcase
    endfunction

    // finished number in Q16.16, rounded
    wire [56:0] fsum = {1'b0, frac} + 57'd549755813888;
    wire [16:0] frac16 = fsum[56:40];
    wire [19:0] wnext = whole * 10 + dig;
    wire [31:0] numval = {whole, 16'd0} + frac16;

    wire [2:0] used = other | {nz != 0, ny != 0, nx != 0};
    // 2D 2x=3y has plain y so it can be solved
    wire solve_y = s < 3 && has_eq && eqs == 1 && ny != 0 && !other[1];
    wire plain_sub = plain_neg ^ (eqs == 0);    // left side counts negative
    wire [2:0] var_bit = (c == "x") ? 3'b001 : (c == "y") ? 3'b010 : (c == "z") ? 3'b100 : 3'b000;
    wire is_sign = c == "+" || c == "-" || c == "=";
    wire [11:0] coef_next = coef * 10 + dig;

    wire pop_more = sp != 0 && top >= ADD && top <= EQ &&
                    (prec(top) > prec(o) || (prec(top) == prec(o) && o != POW));

    task put(input [7:0] op, input [31:0] v);
        begin
            pw_we <= 1;
            pw_addr <= {s, n};
            pw_data <= {op, v};
            n <= n + 1;
        end
    endtask

    always @ (posedge clk) begin
        pw_we <= 0;
        done <= 0;
        if (!hold) case (state)
            IDLE: if (start) begin
                s <= slot;
                i <= 0;
                n <= 0;
                sp <= 0;
                prev <= P_NONE;
                innum <= 0;
                nx <= 0;
                ny <= 0;
                nz <= 0;
                other <= 0;
                plain <= 0;
                term <= T_START;
                term_neg <= 0;
                depth <= 0;
                has_eq <= 0;
                eqs <= 0;
                y_first <= 0;
                no_draw <= 0;
                state <= FETCH;
            end

            FETCH: state <= TRK;

            // look at each token once for the cancel count
            TRK: begin
                state <= TOK;
                if (plain != 0) begin
                    if (at_end || (depth == 0 && is_sign)) begin
                        if (plain[0]) nx <= plain_sub ? nx - plain_k : nx + plain_k;
                        if (plain[1]) ny <= plain_sub ? ny - plain_k : ny + plain_k;
                        if (plain[2]) nz <= plain_sub ? nz - plain_k : nz + plain_k;
                    end
                    else other <= other | plain;
                end
                plain <= 0;
                if (at_end) term <= T_OTHER;
                else if (var_bit != 0) begin
                    if (term != T_OTHER && depth == 0) begin
                        plain <= var_bit;
                        plain_neg <= term_neg;
                        plain_k <= (term == T_START) ? 8'd1 : coef;
                    end
                    else other <= other | plain | var_bit;
                    term <= T_OTHER;
                end
                // sign after * or ^ stays in the term
                else if (is_sign && depth == 0 && !(prev == P_OP && !innum && term != T_START)) begin
                    if (c == "=" && eqs != 2) eqs <= eqs + 1;
                    if (term != T_START) begin
                        term <= T_START;
                        term_neg <= c == "-";
                    end
                    else if (c == "-") term_neg <= !term_neg;
                end
                // read the number in front of a variable
                else if (is_digit && (term == T_START || term == T_NUM)) begin
                    coef <= (term == T_START) ? dig : coef_next[7:0];
                    term <= (term == T_NUM && coef_next > 255) ? T_OTHER : T_NUM;
                end
                else if (c == "*" && term == T_NUM) term <= T_MUL;
                else begin
                    term <= T_OTHER;
                    if (is_func || c == "(") depth <= depth + 1;
                    else if (c == ")") depth <= depth - 1;
                end
            end

            TOK: begin
                if (n >= 62 || sp >= 15)
                    state <= ERR;
                // in 2D y=x^2 just means x^2
                else if (y_first) begin
                    y_first <= 0;
                    if (c == "=") begin
                        ny <= 0;
                        i <= i + 1;
                        state <= FETCH;
                    end
                    else begin
                        put(OPY, 0);
                        prev <= P_VAL;
                    end
                end
                else if (s < 3 && i == 0 && c == "y" && !at_end) begin
                    y_first <= 1;
                    i <= i + 1;
                    state <= FETCH;
                end
                else if (innum && !(is_digit || c == ".")) begin
                    put(NUM, numval);
                    innum <= 0;
                    prev <= P_VAL;
                end
                else if (prev == P_VAL && !innum && starts_val) begin
                    o <= MUL;                       // 2x, x(..), )(, 2sin(x)
                    o_tok <= 0;
                    state <= OPS;
                end
                else if (at_end) begin
                    if (prev == P_OP || prev == P_OPEN || (prev == P_NONE && i != 0)) state <= ERR;
                    // 2D only has x and 3D needs an equals
                    else if ((&used && !has_eq) || (s < 3 && (used[2] || (!solve_y && (used[1] || has_eq))))) begin
                        no_draw <= 1;
                        state <= ERR;
                    end
                    else state <= FIN;
                end
                // reading a number
                else if (is_digit || c == ".") begin
                    if (!innum) begin
                        whole <= 0;
                        frac <= 0;
                        fk <= 1;
                        point <= 0;
                    end
                    innum <= 1;
                    if (c == ".") begin
                        if (innum && point) state <= ERR;
                        else begin point <= 1; i <= i + 1; state <= FETCH; end
                    end
                    else if (innum && point) begin
                        if (fk <= 8) frac <= frac + dig * tenth(fk);
                        fk <= fk + 1;
                        i <= i + 1;
                        state <= FETCH;
                    end
                    else if (innum && wnext > 32767)
                        state <= ERR;
                    else begin
                        whole <= innum ? wnext[15:0] : dig;
                        i <= i + 1;
                        state <= FETCH;
                    end
                end
                else if (c == "x" || c == "y" || c == "z" || c == 8'h8B || c == 8'h8C || c == 8'h8D) begin
                    case (c)
                        "x": put(OPX, 0);
                        "y": put(OPY, 0);
                        "z": put(OPZ, 0);
                        8'h8B: put(NUM, PI);
                        8'h8C: put(NUM, E);
                        default: put(ANS, 0);
                    endcase
                    prev <= P_VAL;
                    i <= i + 1;
                    state <= FETCH;
                end
                // a function or bracket opens here
                else if (is_func || c == "(") begin
                    if (is_func) begin
                        st[sp] <= 8'h20 + (c - 8'h80);
                        st[sp + 1] <= LPAR;
                        sp <= sp + 2;
                    end
                    else begin
                        st[sp] <= LPAR;
                        sp <= sp + 1;
                    end
                    prev <= P_OPEN;
                    i <= i + 1;
                    state <= FETCH;
                end
                else if (c == ")") begin
                    if (prev != P_VAL) state <= ERR;
                    else state <= CLOSE;
                end
                // minus sign in front of a value
                else if (c == "-" && prev != P_VAL) begin
                    st[sp] <= NEG;
                    sp <= sp + 1;
                    prev <= P_OP;
                    i <= i + 1;
                    state <= FETCH;
                end
                else if (c == "+" && (prev == P_NONE || prev == P_OPEN)) begin
                    i <= i + 1;
                    state <= FETCH;
                end
                else if (c == "+" || c == "-" || c == "*" || c == "/" || c == "^" || c == "=") begin
                    if (prev != P_VAL) state <= ERR;
                    else begin
                        if (c == "=") has_eq <= 1;
                        o <= bin;
                        o_tok <= 1;
                        state <= OPS;
                    end
                end
                else
                    state <= ERR;                    // a, b, c, d, t unused
            end

            // pop what binds tighter, then push o
            OPS: begin
                if (n >= 62) state <= ERR;
                else if (pop_more) begin
                    put(top, 0);
                    sp <= sp - 1;
                end
                else begin
                    st[sp] <= o;
                    sp <= sp + 1;
                    prev <= P_OP;
                    if (o_tok) begin
                        i <= i + 1;
                        state <= FETCH;
                    end
                    else state <= TOK;
                end
            end

            // pop to the '(', then its function
            CLOSE: begin
                if (sp == 0 || n >= 62) state <= ERR;
                else if (top != LPAR) begin
                    put(top, 0);
                    sp <= sp - 1;
                end
                else if (sp >= 2 && st[sp - 2] >= 8'h20 && st[sp - 2] <= 8'h2A) begin
                    put(st[sp - 2], 0);
                    sp <= sp - 2;
                    prev <= P_VAL;
                    i <= i + 1;
                    state <= FETCH;
                end
                else begin
                    sp <= sp - 1;
                    prev <= P_VAL;
                    i <= i + 1;
                    state <= FETCH;
                end
            end

            FIN: begin
                // divide by the number on y
                if (sp == 0 && solve_y) begin
                    if (n >= 62) state <= ERR;
                    else begin
                        put(NUM, {{4{ny[11]}}, ny, 16'd0});
                        st[0] <= DIV;
                        sp <= 1;
                        ny <= 0;
                    end
                end
                else if (sp == 0) begin
                    put(END, 0);
                    state <= LAST;
                end
                else if (top == LPAR || n >= 63) state <= ERR;
                else begin
                    put(top, 0);
                    sp <= sp - 1;
                end
            end

            LAST: begin
                done <= 1;
                done_slot <= s;
                bad <= 0;
                blank <= (n == 1);
                state <= IDLE;
            end

            ERR: begin
                pw_we <= 1;
                pw_addr <= {s, 6'd0};
                pw_data <= 0;
                state <= ERR2;
            end

            ERR2: begin
                done <= 1;
                done_slot <= s;
                bad <= 1;
                blank <= 0;
                bad_pos <= (i > 31) ? 5'd31 : i[4:0];
                state <= IDLE;
            end
        endcase
    end

endmodule

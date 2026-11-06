`timescale 1ns / 1ps

// Turns the typed tokens of one slot into the engine's step list (shunting-yard).
// Tokens come from the equation editor (key codes, see calc/model/keys.py); one token every 2 clocks.
// Each step is {op, value} and goes into the engine's step memory at {slot, n}.
// A bad formula writes an empty list and reports the token where it went wrong.

module Parser (
    input clk,
    input start,
    input [3:0] slot,
    input hold,                     // stop here until the last step has gone out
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
    output reg [4:0] bad_pos = 0
);

    // engine op codes
    localparam END = 8'h00, NUM = 8'h01, OPX = 8'h02, OPY = 8'h03, OPZ = 8'h04, ANS = 8'h05,
               ADD = 8'h10, SUB = 8'h11, MUL = 8'h12, DIV = 8'h13, POW = 8'h14, NEG = 8'h15, EQ = 8'h16,
               LPAR = 8'hFF;
    localparam PI = 32'h0003243F, E = 32'h0002B7E1;

    localparam IDLE = 0, FETCH = 1, TOK = 2, OPS = 3, CLOSE = 4, FIN = 5, LAST = 6, ERR = 7, ERR2 = 8;
    // what the last thing was: nothing yet, '(' (or a function), an operator, a value
    localparam P_NONE = 0, P_OPEN = 1, P_OP = 2, P_VAL = 3;

    reg [3:0] state = IDLE;
    reg [3:0] s = 0;
    reg [5:0] i = 0;                // token index
    reg [5:0] n = 0;                // steps written
    reg [1:0] prev = P_NONE;

    reg [7:0] st [0:15];            // operator stack
    reg [4:0] sp = 0;
    wire [7:0] top = st[sp - 1];

    reg [7:0] o = 0;                // operator waiting to go on the stack
    reg o_tok = 0;                  // 1 = it is the token at i, 0 = an implied '*'

    // number being read: whole part, and the fraction as a sum of digit * 2^56 / 10^k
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

    // the finished number in Q16.16, fraction rounded to the nearest
    wire [56:0] fsum = {1'b0, frac} + 57'd549755813888;
    wire [16:0] frac16 = fsum[56:40];
    wire [19:0] wnext = whole * 10 + dig;
    wire [31:0] numval = {whole, 16'd0} + frac16;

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
                state <= FETCH;
            end

            FETCH: state <= TOK;

            TOK: begin
                if (n >= 62 || sp >= 15)
                    state <= ERR;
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
                else if (at_end)
                    state <= (prev == P_OP || prev == P_OPEN) ? ERR : FIN;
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
                        o <= bin;
                        o_tok <= 1;
                        state <= OPS;
                    end
                end
                else
                    state <= ERR;                    // a, b, c, d, t, i and ',' are not used here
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

            // pop back to the '(' and then the function in front of it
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
                if (sp == 0) begin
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

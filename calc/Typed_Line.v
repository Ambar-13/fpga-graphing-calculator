`timescale 1ns / 1ps

// Draws the typed formulas at the top of the left screen: two rows of 8 pixels.
// Each row = a colour dot (the colour that slot is drawn in on the graph screen), the slot name
// (3 chars) and the formula (12 chars shown), scrolled so the cursor stays in view.
// Outputs per pixel: on (text), cursor (blinking bar, active row only), mark (part the parser
// rejected), dot + dot_col (palette colour of the dot). The other colours are up to the screen
// using it. Result is 6 clocks after px/py.

module Typed_Line (
    input clk,
    input [3:0] slot0, slot1,       // slot shown on row 0 / row 1
    input [3:0] act_slot,
    input [7:0] version,
    input blink,

    output reg [3:0] d_slot = 0,
    output reg [4:0] d_idx = 0,
    input [7:0] d_tok,
    input [5:0] d_len,
    input [5:0] d_cur,
    input d_err,
    input [4:0] d_errpos,

    output reg [9:0] font_addr = 0,
    input [7:0] font_data,

    input [6:0] px,
    input [3:0] py,
    output reg on = 0,
    output reg cursor = 0,
    output reg mark = 0,
    output reg dot = 0,
    output reg [7:0] dot_col = 0
);

    // ---------------- token -> characters ----------------
    function [2:0] tlen(input [7:0] t);
        case (t)
            8'h80, 8'h81, 8'h82, 8'h8A: tlen = 4;           // sin( cos( tan( abs(
            8'h83, 8'h84, 8'h85: tlen = 5;                  // sinh( cosh( tanh(
            8'h86, 8'h88, 8'h8D: tlen = 3;                  // ln( e^( ans
            8'h87: tlen = 4;                                // log(
            8'h89: tlen = 2;                                // root(
            default: tlen = 1;
        endcase
    endfunction

    function [6:0] tchar(input [7:0] t, input [2:0] k);
        reg [39:0] str;
        begin
            case (t)
                8'h80: str = "sin( ";  8'h81: str = "cos( ";  8'h82: str = "tan( ";
                8'h83: str = "sinh(";  8'h84: str = "cosh(";  8'h85: str = "tanh(";
                8'h86: str = "ln(  ";  8'h87: str = "log( ";  8'h88: str = "e^(  ";
                8'h89: str = {8'd3, "(   "};               // root sign
                8'h8A: str = "abs( ";  8'h8B: str = {8'd4, "    "};   // pi
                8'h8C: str = "e    ";  8'h8D: str = "ans  ";
                8'h2A: str = {8'd1, "    "};                // times
                8'h2F: str = {8'd2, "    "};                // divide
                default: str = {t, "    "};
            endcase
            tchar = str[38 - 8 * k -: 7];
        end
    endfunction

    function [6:0] label(input [3:0] sl, input [1:0] k);
        reg [23:0] str;
        begin
            case (sl)
                0: str = "f1=";  1: str = "f2=";  2: str = "f3=";
                3: str = "s1:";  4: str = "s2:";  5: str = "s3:";  6: str = "s4:";
                7: str = "z1=";  8: str = "z2=";
                default: str = "  :";
            endcase
            label = str[22 - 8 * k -: 7];
        end
    endfunction

    // colour of each slot's graph (3D slots match Graph3D, 2D slots are for the 2D screen);
    // 0 = no dot
    function [3:0] hue(input [3:0] sl);
        case (sl)
            0: hue = 3;  1: hue = 5;  2: hue = 7;
            3: hue = 2;  4: hue = 7;  5: hue = 9;  6: hue = 8;
            default: hue = 0;
        endcase
    endfunction

    // ---------------- expanded rows ----------------
    reg [6:0] line0 [0:127];
    reg [6:0] line1 [0:127];
    reg [6:0] llen0 = 0, llen1 = 0;     // characters in each row
    reg [6:0] cc0 = 0, cc1 = 0;         // character the cursor sits before
    reg [6:0] sc0 = 0, sc1 = 0;         // first character shown
    reg [6:0] e00 = 0, e01 = 0, e10 = 0, e11 = 0;    // marked characters [e*0, e*1)
    reg em0 = 0, em1 = 0;

    localparam E_IDLE = 0, E_ROW = 1, E_LEN = 2, E_RD = 3, E_TOK = 4, E_CH = 5, E_END = 6;
    reg [2:0] es = E_IDLE;
    reg [7:0] seen = 8'hFF;
    reg [3:0] s0_seen = 4'hF, s1_seen = 4'hF;
    reg r = 0;
    reg [5:0] t = 0, L = 0, C = 0;
    reg ER = 0;
    reg [4:0] EP = 0;
    reg [7:0] tok = 0;
    reg [2:0] k = 0, tl = 0;
    reg [6:0] ci = 0, curci = 0, ea = 0, eb = 0;
    reg [6:0] sc_old = 0;

    always @ (posedge clk) begin
        case (es)
            E_IDLE: if (version != seen || slot0 != s0_seen || slot1 != s1_seen) begin
                seen <= version;
                s0_seen <= slot0;
                s1_seen <= slot1;
                r <= 0;
                es <= E_ROW;
            end
            E_ROW: begin
                d_slot <= r ? slot1 : slot0;
                es <= E_LEN;
            end
            E_LEN: begin
                L <= d_len;
                C <= d_cur;
                ER <= d_err;
                EP <= d_errpos;
                ci <= 0;
                curci <= 0;
                ea <= 0;
                eb <= 0;
                t <= 0;
                d_idx <= 0;
                es <= (d_len == 0) ? E_END : E_RD;
            end
            E_RD: es <= E_TOK;                 // d_tok arrives next clock
            E_TOK: begin
                tok <= d_tok;
                tl <= tlen(d_tok);
                k <= 0;
                if (t == C) curci <= ci;
                if (ER && t == {1'b0, EP}) ea <= ci;
                es <= E_CH;
            end
            E_CH: begin
                if (ci != 127) begin
                    if (r) line1[ci] <= tchar(tok, k);
                    else line0[ci] <= tchar(tok, k);
                    ci <= ci + 1;
                end
                if (k + 1 == tl) begin
                    if (ER && t == {1'b0, EP}) eb <= ci + 1;
                    if (t + 1 == L) es <= E_END;
                    else begin
                        t <= t + 1;
                        d_idx <= t[4:0] + 1;
                        es <= E_RD;
                    end
                end
                else k <= k + 1;
            end
            E_END: begin
                // cursor at the very end, then scroll so it shows (12 formula characters fit)
                if (r) begin
                    llen1 <= ci;
                    cc1 <= (C == L) ? ci : curci;
                    em1 <= ER;
                    e10 <= ea;
                    e11 <= eb;
                    sc1 <= scroll(sc1, (C == L) ? ci : curci);
                    es <= E_IDLE;
                end
                else begin
                    llen0 <= ci;
                    cc0 <= (C == L) ? ci : curci;
                    em0 <= ER;
                    e00 <= ea;
                    e01 <= eb;
                    sc0 <= scroll(sc0, (C == L) ? ci : curci);
                    r <= 1;
                    es <= E_ROW;
                end
            end
            default: es <= E_IDLE;
        endcase
    end

    function [6:0] scroll(input [6:0] old, input [6:0] c);
        begin
            if (c < old) scroll = c;
            else if (c > old + 11) scroll = c - 11;
            else scroll = old;
        end
    endfunction

    // ---------------- pixels ----------------
    reg [6:0] qx = 0;
    reg [3:0] qy = 0;
    reg [1:0] zone = 0;                 // 0 dot, 1 name, 2 formula
    reg [6:0] bq = 0;                   // which character (name or formula)
    reg [2:0] bcol = 0;                 // column inside it
    reg [3:0] by = 0;
    reg bdot = 0, bcx = 0;
    reg [6:0] ch = 0;
    reg [2:0] col = 0, col2 = 0;
    reg [2:0] ry = 0, ry2 = 0, ry3 = 0;
    reg cur1 = 0, cur2 = 0, cur3 = 0;
    reg mk1 = 0, mk2 = 0, mk3 = 0;
    reg gap2 = 0, gap3 = 0;
    reg dt1 = 0, dt2 = 0, dt3 = 0;
    reg [3:0] hu1 = 0, hu2 = 0, hu3 = 0;

    // from qx (stage 2)
    wire qrow = qy[3];
    wire [6:0] tx = qx - 7'd24;                   // pixel inside the formula area
    wire [12:0] tx43 = (tx << 5) + (tx << 3) + (tx << 1) + tx;
    wire [6:0] tq = tx43 >> 8;                     // tx / 6 (tx * 43 / 256)
    wire [6:0] nx = qx - 7'd6;                    // pixel inside the name
    wire [12:0] nx43 = (nx << 5) + (nx << 3) + (nx << 1) + nx;
    wire [6:0] lq = nx43 >> 8;                     // nx / 6
    wire [2:0] ry0 = qy[2:0];
    wire dot_px = qx < 5 && ry0 >= 1 && ry0 <= 5 && !((qx == 0 || qx == 4) && (ry0 == 1 || ry0 == 5));
    wire [6:0] cd = (qrow ? cc1 : cc0) - (qrow ? sc1 : sc0);
    wire [6:0] cx = 7'd23 + (cd << 2) + (cd << 1);

    // from the stage 2 registers (stage 3)
    wire row = by[3];
    wire [3:0] rs = row ? slot1 : slot0;
    wire [6:0] cidx = (row ? sc1 : sc0) + bq;
    wire [6:0] e0 = row ? e10 : e00, e1 = row ? e11 : e01;

    always @ (posedge clk) begin
        // 1: take the pixel
        qx <= px;
        qy <= py;
        // 2: which character, which column of it
        if (qx < 6) begin
            zone <= 0;
            bq <= 0;
            bcol <= 0;
        end
        else if (qx < 24) begin
            zone <= 1;
            bq <= lq;
            bcol <= nx - ((lq << 2) + (lq << 1));
        end
        else begin
            zone <= 2;
            bq <= tq;
            bcol <= tx - ((tq << 2) + (tq << 1));
        end
        by <= qy;
        bdot <= dot_px;
        bcx <= (qx == cx);
        // 3: the character
        if (zone == 0) begin
            ch <= 7'd32;
            mk1 <= 0;
        end
        else if (zone == 1) begin
            ch <= label(rs, bq[1:0]);
            mk1 <= 0;
        end
        else begin
            ch <= (cidx < (row ? llen1 : llen0)) ? (row ? line1[cidx] : line0[cidx]) : 7'd32;
            mk1 <= (row ? em1 : em0) && cidx >= e0 && cidx < e1;
        end
        col <= bcol;
        ry <= by[2:0];
        cur1 <= blink && (rs == act_slot) && bcx;
        dt1 <= bdot && hue(rs) != 0;
        hu1 <= hue(rs);
        // 4: font lookup
        font_addr <= {ch, 2'd0} + ch + col;
        gap2 <= (col == 5);
        col2 <= col;
        ry2 <= ry;
        cur2 <= cur1;
        mk2 <= mk1;
        dt2 <= dt1;
        hu2 <= hu1;
        // 5: wait for the font
        gap3 <= gap2;
        ry3 <= ry2;
        cur3 <= cur2;
        mk3 <= mk2;
        dt3 <= dt2;
        hu3 <= hu2;
        // 6: out
        on <= !gap3 && (ry3 != 7) && font_data[ry3];
        cursor <= cur3;
        mark <= mk3;
        dot <= dt3;
        dot_col <= {hu3, 4'd13};
    end

endmodule

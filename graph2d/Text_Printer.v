`timescale 1ns / 1ps

// Draws a number with up to 2 letters in front, e.g. "x=1.25"
// two = 1: "x,y" (crossing labels). invalid = 1: "--".

module Text_Printer (
    input clk,
    input ce,                          // work only on clocks where ce is high
    input start,
    input signed [31:0] value,
    input signed [31:0] value2,
    input two,
    input invalid,
    input [7:0] pre0,                  // first letter, or 0 for none
    input [7:0] pre1,                  // second letter, or 0 for none
    input [1:0] decimals,
    input signed [11:0] x,
    input signed [11:0] y,
    input [1:0] align,
    input [7:0] colour,
    input box,
    input check,
    input signed [11:0] min_x,
    output reg signed [11:0] end_x = 0,
    output reg printed = 0,
    // drawing unit
    output draw_start,
    output [2:0] draw_cmd,
    output signed [11:0] draw_x0,
    output signed [11:0] draw_y0,
    output signed [11:0] draw_x1,
    output signed [11:0] draw_y1,
    output [7:0] draw_colour,
    output [7:0] draw_char,
    input draw_busy,
    output busy,
    output done
);

    // states
    localparam IDLE      = 4'd0;
    localparam CONVERT_A = 4'd1;   // number -> text
    localparam WAIT_A    = 4'd2;
    localparam CONVERT_B = 4'd3;   // second number -> text
    localparam WAIT_B    = 4'd4;
    localparam PLACE     = 4'd5;   // work out where the text starts
    localparam BOX       = 4'd6;   // white box behind it
    localparam CHARS     = 4'd7;   // one character at a time
    localparam FINISH    = 4'd8;

    localparam CMD_RECT = 3'd4;
    localparam CMD_CHAR = 3'd5;
    localparam WHITE = 8'hFF;

    reg [3:0] state = IDLE;
    reg [3:0] next_state;

    // saved inputs
    reg signed [31:0] val = 0, val2 = 0;
    reg is_two = 0, bad = 0, use_box = 0, use_check = 0;
    reg [7:0] p0 = 0, p1 = 0;
    reg [1:0] dec = 0, al = 0;
    reg signed [11:0] px = 0, py = 0, minx = 0;
    reg [7:0] col = 0;

    // the text
    reg [79:0] text_a = 0, text_b = 0;     // characters of the two numbers
    reg [3:0] len_a = 0, len_b = 0;
    reg [1:0] npre = 0;                    // how many letters before the number
    reg [3:0] total = 0;                   // all characters
    reg [3:0] i = 0;                       // character being drawn
    reg signed [11:0] xs = 0;              // x of the first character

    assign busy = (state != IDLE);
    assign done = (state == FINISH);

    // number -> text
    wire conv_done;
    wire [3:0] conv_len;
    wire [79:0] conv_text;
    wire [7:0] unused_char;
    Fixed_To_Text converter (
        .clk(clk), .ce(ce),
        .start(state == CONVERT_A || state == CONVERT_B),
        .value((state == CONVERT_B || state == WAIT_B) ? val2 : val),
        .decimals(dec),
        .char_index(4'd0), .char_out(unused_char),
        .done(conv_done), .len(conv_len), .text(conv_text)
        );

    // which character is number i?
    wire [3:0] j = i - npre;
    wire [3:0] jb = j - len_a - 1;         // position inside number B
    reg [7:0] char_a, char_b, ch;
    always @ (*) begin
        case (j)
            0: char_a = text_a[7:0];
            1: char_a = text_a[15:8];
            2: char_a = text_a[23:16];
            3: char_a = text_a[31:24];
            4: char_a = text_a[39:32];
            5: char_a = text_a[47:40];
            6: char_a = text_a[55:48];
            7: char_a = text_a[63:56];
            8: char_a = text_a[71:64];
            default: char_a = text_a[79:72];
        endcase
        case (jb)
            0: char_b = text_b[7:0];
            1: char_b = text_b[15:8];
            2: char_b = text_b[23:16];
            3: char_b = text_b[31:24];
            4: char_b = text_b[39:32];
            5: char_b = text_b[47:40];
            6: char_b = text_b[55:48];
            7: char_b = text_b[63:56];
            8: char_b = text_b[71:64];
            default: char_b = text_b[79:72];
        endcase
        // letters first, then number A, then a comma, then number B
        if (i < npre)
            ch = (i == 0) ? ((p0 != 0) ? p0 : p1) : p1;
        else if (j < len_a)
            ch = char_a;
        else if (j == len_a)
            ch = ",";
        else
            ch = char_b;
    end

    // where does the text start?
    // (kept in registers: PLACE comes three clocks after the text is ready, so these have settled)
    wire [1:0] n_letters = ((p0 != 0) ? 1 : 0) + ((p1 != 0) ? 1 : 0);
    reg [3:0] n_chars = 0;
    reg signed [11:0] w = 0, place_x = 0;                   // width in pixels (5 x 7 font, 6 apart)
    wire signed [11:0] start_x = (al == 1) ? px - (w >>> 1) : (al == 2) ? px - w : px;
    always @ (posedge clk) begin
        n_chars <= n_letters + len_a + (is_two ? len_b + 1 : 0);
        w <= 6 * (n_letters + len_a + (is_two ? len_b + 1 : 0)) - 1;
        // keep it on the screen
        place_x <= (start_x < 0) ? 0 : (start_x > 96 - w) ? 96 - w : start_x;
    end

    // drawing
    wire box_go = (state == BOX) && !draw_busy;
    wire char_go = (state == CHARS) && (i != total) && !draw_busy;
    assign draw_start = box_go || char_go;
    assign draw_cmd = (state == BOX) ? CMD_RECT : CMD_CHAR;
    assign draw_x0 = (state == BOX) ? xs - 1 : xs + 6 * i;
    assign draw_y0 = (state == BOX) ? py - 1 : py;
    assign draw_x1 = xs + 6 * total - 1;
    assign draw_y1 = py + 7;
    assign draw_colour = (state == BOX) ? WHITE : col;
    assign draw_char = ch;

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:      next_state = start ? (invalid ? PLACE : CONVERT_A) : IDLE;
            CONVERT_A: next_state = WAIT_A;
            WAIT_A:    next_state = conv_done ? (is_two ? CONVERT_B : PLACE) : WAIT_A;
            CONVERT_B: next_state = WAIT_B;
            WAIT_B:    next_state = conv_done ? PLACE : WAIT_B;
            PLACE: begin
                if (use_check && place_x < minx)
                    next_state = FINISH;               // would overlap: leave it out
                else
                    next_state = use_box ? BOX : CHARS;
            end
            BOX:       next_state = draw_busy ? BOX : CHARS;
            CHARS:     next_state = (i == total) ? FINISH : CHARS;
            FINISH:    next_state = IDLE;
            default:   next_state = IDLE;
        endcase
    end

    // state register and the work in each state
    always @ (posedge clk) if (ce) begin
        state <= next_state;

        case (state)
            IDLE: begin
                if (start) begin
                    val <= value;
                    val2 <= value2;
                    is_two <= two;
                    bad <= invalid;
                    p0 <= pre0;
                    p1 <= pre1;
                    dec <= decimals;
                    px <= x;
                    py <= y;
                    al <= align;
                    col <= colour;
                    use_box <= box;
                    use_check <= check;
                    minx <= min_x;
                    printed <= 0;
                    if (invalid) begin
                        text_a <= {64'd0, "--"};
                        len_a <= 2;
                    end
                end
            end

            WAIT_A: begin
                if (conv_done) begin
                    text_a <= conv_text;
                    len_a <= conv_len;
                end
            end

            WAIT_B: begin
                if (conv_done) begin
                    text_b <= conv_text;
                    len_b <= conv_len;
                end
            end

            PLACE: begin
                npre <= n_letters;
                total <= n_chars;
                xs <= place_x;
                i <= 0;
                if (!(use_check && place_x < minx)) begin
                    printed <= 1;
                    end_x <= place_x + 6 * n_chars;
                end
            end

            CHARS: begin
                if (char_go)
                    i <= i + 1;
            end
        endcase
    end

endmodule

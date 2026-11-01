`timescale 1ns / 1ps

// Text_Printer: draws a number with up to 2 letters in front, e.g. "x=1.25"
// two = 1: "x,y" (crossing labels). invalid = 1: "--". Pulse start, wait for done.

module Text_Printer (
    input clk,
    input start,
    input signed [31:0] value,
    input signed [31:0] value2,
    input two,
    input invalid,
    input [7:0] pre0,                  // First letter, or 0 for none
    input [7:0] pre1,                  // Second letter, or 0 for none
    input [1:0] decimals,
    input signed [11:0] x,
    input signed [11:0] y,
    input [1:0] align,
    input [15:0] colour,
    input box,
    input check,
    input signed [11:0] min_x,
    output reg signed [11:0] end_x = 0,
    output reg printed = 0,
    // Drawing unit
    output draw_start,
    output [2:0] draw_cmd,
    output signed [11:0] draw_x0,
    output signed [11:0] draw_y0,
    output signed [11:0] draw_x1,
    output signed [11:0] draw_y1,
    output [15:0] draw_colour,
    output [7:0] draw_char,
    input draw_busy,
    output busy,
    output done
    );

    // States
    parameter IDLE      = 4'd0;
    parameter CONVERT_A = 4'd1;   // Number -> text
    parameter WAIT_A    = 4'd2;
    parameter CONVERT_B = 4'd3;   // Second number -> text
    parameter WAIT_B    = 4'd4;
    parameter PLACE     = 4'd5;   // Work out where the text starts
    parameter BOX       = 4'd6;   // White box behind it
    parameter CHARS     = 4'd7;   // One character at a time
    parameter FINISH    = 4'd8;

    parameter CMD_RECT = 3'd3;
    parameter CMD_CHAR = 3'd4;
    parameter WHITE = 16'hFFFF;

    reg [3:0] state = IDLE;
    reg [3:0] next_state;

    // Saved inputs
    reg signed [31:0] val = 0, val2 = 0;
    reg is_two = 0, bad = 0, use_box = 0, use_check = 0;
    reg [7:0] p0 = 0, p1 = 0;
    reg [1:0] dec = 0, al = 0;
    reg signed [11:0] px = 0, py = 0, minx = 0;
    reg [15:0] col = 0;

    // The text
    reg [79:0] text_a = 0, text_b = 0;     // Characters of the two numbers
    reg [3:0] len_a = 0, len_b = 0;
    reg [1:0] npre = 0;                    // How many letters before the number
    reg [3:0] total = 0;                   // All characters
    reg [3:0] i = 0;                       // Character being drawn
    reg signed [11:0] xs = 0;              // x of the first character

    assign busy = (state != IDLE);
    assign done = (state == FINISH);

    // Number -> text
    wire conv_done;
    wire [3:0] conv_len;
    wire [79:0] conv_text;
    wire [7:0] unused_char;
    Fixed_To_Text converter (
        .clk(clk),
        .start(state == CONVERT_A || state == CONVERT_B),
        .value((state == CONVERT_B || state == WAIT_B) ? val2 : val),
        .decimals(dec),
        .char_index(4'd0), .char_out(unused_char),
        .done(conv_done), .len(conv_len), .text(conv_text)
        );

    // Which character is number i?
    wire [3:0] j = i - npre;
    wire [3:0] jb = j - len_a - 1;         // Position inside number B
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
        // Letters first, then number A, then a comma, then number B
        if (i < npre)
            ch = (i == 0) ? ((p0 != 0) ? p0 : p1) : p1;
        else if (j < len_a)
            ch = char_a;
        else if (j == len_a)
            ch = ",";
        else
            ch = char_b;
    end

    // Where does the text start?
    wire [1:0] n_letters = ((p0 != 0) ? 1 : 0) + ((p1 != 0) ? 1 : 0);
    wire [3:0] n_chars = n_letters + len_a + (is_two ? len_b + 1 : 0);
    wire signed [11:0] w = 4 * n_chars - 1;                 // Width in pixels
    wire signed [11:0] start_x = (al == 1) ? px - (w >>> 1) : (al == 2) ? px - w : px;
    // Keep it on the screen
    wire signed [11:0] place_x = (start_x < 0) ? 0 : (start_x > 96 - w) ? 96 - w : start_x;

    // Drawing
    wire box_go = (state == BOX) && !draw_busy;
    wire char_go = (state == CHARS) && (i != total) && !draw_busy;
    assign draw_start = box_go || char_go;
    assign draw_cmd = (state == BOX) ? CMD_RECT : CMD_CHAR;
    assign draw_x0 = (state == BOX) ? xs - 1 : xs + 4 * i;
    assign draw_y0 = (state == BOX) ? py - 1 : py;
    assign draw_x1 = xs + 4 * total - 1;
    assign draw_y1 = py + 5;
    assign draw_colour = (state == BOX) ? WHITE : col;
    assign draw_char = ch;

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:      next_state = start ? (invalid ? PLACE : CONVERT_A) : IDLE;
            CONVERT_A: next_state = WAIT_A;
            WAIT_A:    next_state = conv_done ? (is_two ? CONVERT_B : PLACE) : WAIT_A;
            CONVERT_B: next_state = WAIT_B;
            WAIT_B:    next_state = conv_done ? PLACE : WAIT_B;
            PLACE: begin
                if (use_check && place_x < minx)
                    next_state = FINISH;               // Would overlap: leave it out
                else
                    next_state = use_box ? BOX : CHARS;
            end
            BOX:       next_state = draw_busy ? BOX : CHARS;
            CHARS:     next_state = (i == total) ? FINISH : CHARS;
            FINISH:    next_state = IDLE;
            default:   next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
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
                    end_x <= place_x + 4 * n_chars;
                end
            end

            CHARS: begin
                if (char_go)
                    i <= i + 1;
            end
        endcase
    end

endmodule

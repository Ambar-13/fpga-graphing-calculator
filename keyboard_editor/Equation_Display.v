`timescale 1ns/1ps
`include "Editor_Defs.vh"
// one token or pixel at a time
// copy, measure, place, paint, then flip
module Equation_Display (
    input clk, reset,
    input refresh,
    input frame_tick,
    input [6:0] length, cursor,
    input [2:0] slot,
    input [3:0] status,
    input [1:0] page, choice,
    output [5:0] read_index,
    input [7:0] read_token,
    input [12:0] pixel_index,
    output reg [15:0] pixel_colour = 16'hFFFF,
    output busy
);
    reg [7:0] tok[0:63];
    reg [9:0] width[0:63], num_width[0:63];
    reg [7:0] above[0:63], below[0:63], num_above[0:63], num_below[0:63], den_above[0:63];
    reg signed [11:0] xpos[0:63], ypos[0:63];
    reg [5:0] groups[0:7];
    reg [9:0] saved_w[0:7];
    reg [7:0] saved_a[0:7], saved_b[0:7];
    reg signed [11:0] return_x[0:7], return_y[0:7];
    reg [3:0] depth = 0;
    reg [9:0] w = 0;
    reg [7:0] a = 7, b = 1;
    reg [6:0] n = 0, len = 0, cur = 0;
    reg [2:0] slot_copy = 0;
    reg [3:0] status_copy = 0;
    reg [1:0] page_copy = 0, choice_copy = 0;
    reg signed [11:0] xx = 0, yy = 0, scroll_x = 0, scroll_y = 0;
    reg [4:0] state = 0, after_paint = 0;
    localparam IDLE = 0, SNAPSHOT = 1, MEASURE = 2, PLACE = 3, SCROLL = 4, CLEAR_FB = 5, HEADER = 6,
        STATUS = 7, TOOLBAR = 8, TOKENS = 9, CURSOR = 10, PAINT = 11, FLIP = 12, FONT_PREP = 13;
    reg [13:0] clear_addr = 0;
    reg [1:0] toolbar_index = 0;
    reg signed [11:0] paint_x = 0, paint_y = 0;
    reg [9:0] paint_w = 0;
    reg [7:0] paint_h = 0;
    reg [9:0] dx = 0;
    reg [7:0] dy = 0;
    reg [2:0] ink = 1;
    reg [1:0] paint_kind = 0;  // 0 text, 1 filled, 2 outlined
    reg equation_clip = 0;
    reg [127:0] text_line = 0;
    reg [4:0] char_count = 0;
    reg [4:0] ci = 0;
    reg [2:0] gx = 0, gy = 0;
    reg [9:0] font_base = 0;
    reg [7:0] font[0:639];

    initial $readmemh("font.mem", font);
    (* ram_style="block" *) reg [2:0] picture[0:16383];
    reg front = 0, shown = 0;
    reg [2:0] pixel = 0;
    wire back = ~front;
    reg pending = 1;
    assign busy = state != IDLE || pending;
    assign read_index = n[5:0];

    function [2:0] chars(input [7:0] t);
        case (t)
            8'h80, 8'h81, 8'h82, 8'h87, 8'h8A: chars = 4;
            8'h83, 8'h84, 8'h85: chars = 5;
            8'h86, 8'h88: chars = 3;
            8'h89: chars = 2;
            default: chars = 1;
        endcase
    endfunction
    // low byte is the leftmost character
    function [127:0] label(input [7:0] t);
        case (t)
            8'h80: label = 32'h286e6973;
            8'h81: label = 32'h28736f63;
            8'h82: label = 32'h286e6174;
            8'h83: label = 40'h28686e6973;
            8'h84: label = 40'h2868736f63;
            8'h85: label = 40'h28686e6174;
            8'h86: label = 24'h286e6c;
            8'h87: label = 32'h28676f6c;
            8'h88: label = 24'h285e65;
            8'h89: label = 16'h2803;
            8'h8A: label = 32'h28736261;
            8'h8B: label = 8'd4;
            8'h8C: label = "e";
            "*": label = 8'd1;
            default: label = t;
        endcase
    endfunction

    `include "Tool_Table.vh"
    wire [7:0] slot_digit = slot_copy < 3 ? 8'd49 + slot_copy : 8'd46 + slot_copy;
    wire [5:0] g = groups[depth - 1];
    wire [9:0] child_w = w == 0 ? 10'd6 : w;
    wire [9:0] fraction_w = (num_width[g] > child_w ? num_width[g] : child_w) + 4;
    wire [7:0] fraction_a = num_above[g] + num_below[g] + 2;
    wire [7:0] fraction_b = a + b + 2;
    wire [7:0] power_a = a + b + 4;
    wire [7:0] character = text_line[ci * 8 +:8];   // character being drawn
    // glyph address, prepared once per glyph
    wire [9:0] font_addr = font_base + gx;
    wire [7:0] dots = font[font_addr];
    wire signed [11:0] paint_px = paint_x + (paint_kind == 0 ? ci * 6 + gx : dx);
    wire signed [11:0] paint_py = paint_y + (paint_kind == 0 ? gy : dy);
    wire in_screen = paint_px >= 0 && paint_px < 96 && paint_py >= 0 && paint_py < 64;
    wire in_area = !equation_clip || (paint_py >= 10 && paint_py < 44);
    wire dot_on = paint_kind == 0 ? dots[gy] : paint_kind == 1 ? 1'b1 : (dx == 0 || dx == paint_w - 1 ||
        dy == 0 || dy == paint_h - 1);
    // 96*y = 64*y + 32*y
    wire [12:0] write_addr = {1'b0, paint_py[5:0], 6'b0} + {2'b0, paint_py[5:0], 5'b0} + {6'b0,
        paint_px[6:0]};
    reg write_enable = 0;
    reg [13:0] ram_write_addr = 0;
    reg [2:0] ram_write_data = 0;
    // register the write before the framebuffer
    // clear and paint share one port
    always @ (posedge clk) begin
        write_enable <= 0;
        if (!reset && state == CLEAR_FB) begin
            // white equation area, pale header, grey lines
            write_enable <= 1;
            ram_write_addr <= {back, clear_addr[12:0]};
            ram_write_data <= clear_addr < 768 ? 3'd4 : clear_addr >= 5184 ? 3'd4
                : clear_addr >= 4992 ? 3'd3 : 3'd0;
        end
        else if (!reset && state == PAINT) begin
            // write only visible dots
            write_enable <= in_screen && in_area && dot_on;
            ram_write_addr <= {back, write_addr};
            ram_write_data <= ink;
        end
    end
    // simple dual-port RAM
    // CLEAR_FB paints each back page
    always @ (posedge clk) begin
        if (write_enable) picture[ram_write_addr] <= ram_write_data;
        pixel <= picture[{front, pixel_index}];
    end

    always @ (posedge clk) begin
        if (!shown) pixel_colour <= 16'hFFFF;
        else case (pixel)
            0: pixel_colour <= 16'hFFFF;  // white
            1: pixel_colour <= 16'h0000;  // black
            2: pixel_colour <= 16'h04B6;  // teal active cursor
            3: pixel_colour <= 16'hC638;  // grey outline
            4: pixel_colour <= 16'hEF7D;  // pale blue
            5: pixel_colour <= 16'h001F;  // blue selection / variables
            6: pixel_colour <= 16'hD800;  // red error
            default: pixel_colour <= 16'h0400;  // green valid
        endcase
    end

    // these two tasks set up a drawing, then start it
    task draw_text(input signed [11:0] px, py, input [127:0] words, input [4:0] count,
        input [2:0] colour, input clip, input [4:0] next_state);
        begin
            paint_x <= px;
            paint_y <= py;
            text_line <= words;
            char_count <= count;
            ci <= 0;
            gx <= 0;
            gy <= 0;
            ink <= colour;
            paint_kind <= 0;
            equation_clip <= clip;
            after_paint <= next_state;
            state <= FONT_PREP;
        end
    endtask

    task draw_box(input signed [11:0] px, py, input [9:0] bw, input [7:0] bh, input outline,
        input [2:0] colour, input [4:0] next_state);
        begin
            paint_x <= px;
            paint_y <= py;
            paint_w <= bw;
            paint_h <= bh;
            dx <= 0;
            dy <= 0;
            paint_kind <= outline ? 2 : 1;
            ink <= colour;
            equation_clip <= 1;
            after_paint <= next_state;
            state <= PAINT;
        end
    endtask

    always @ (posedge clk) begin
        if (refresh) pending <= 1;
        if (reset) begin
            state <= IDLE;
            pending <= 1;
            front <= 0;
            shown <= 0;
            scroll_x <= 0;
            scroll_y <= 0;
        end
        else case (state)
            IDLE: if (pending) begin
                pending <= 0;
                len <= length;
                cur <= cursor;
                slot_copy <= slot;
                status_copy <= status;
                page_copy <= page;
                choice_copy <= choice;
                n <= 0;
                depth <= 0;
                w <= 0;
                a <= 7;
                b <= 1;
                state <= SNAPSHOT;
            end
            // copy the tokens from the editor
            SNAPSHOT: begin
                tok[n] <= read_token;
                if (n == 63) begin
                    n <= 0;
                    state <= MEASURE;
                end
                else n <= n + 1;
            end
            // work out how big each group is
            MEASURE: if (n == len) begin
                n <= 0;
                xx <= 0;
                yy <= 0;
                depth <= 0;
                state <= PLACE;
            end
            else begin
                if (tok[n] == `FRAC || tok[n] == `POWER) begin
                    groups[depth] <= n;
                    saved_w[depth] <= w;
                    saved_a[depth] <= a;
                    saved_b[depth] <= b;
                    depth <= depth + 1;
                    w <= 0;
                    a <= 7;
                    b <= 1;
                end
                else if (tok[n] == `BAR) begin
                    num_width[g] <= child_w;
                    num_above[g] <= a;
                    num_below[g] <= b;
                    w <= 0;
                    a <= 7;
                    b <= 1;
                end
                else if (tok[n] == `FEND) begin
                    width[g] <= fraction_w;
                    above[g] <= fraction_a;
                    below[g] <= fraction_b;
                    den_above[g] <= a;
                    w <= saved_w[depth - 1] + fraction_w;
                    a <= saved_a[depth - 1] > fraction_a ? saved_a[depth - 1] : fraction_a;
                    b <= saved_b[depth - 1] > fraction_b ? saved_b[depth - 1] : fraction_b;
                    depth <= depth - 1;
                end
                else if (tok[n] == `PEND) begin
                    width[g] <= child_w;
                    above[g] <= power_a;
                    below[g] <= 0;
                    num_below[g] <= b;
                    w <= saved_w[depth - 1] + child_w;
                    a <= saved_a[depth - 1] > power_a ? saved_a[depth - 1] : power_a;
                    b <= saved_b[depth - 1];
                    depth <= depth - 1;
                end
                else w <= w + chars(tok[n]) * 6;
                n <= n + 1;
            end
            // give every token a position
            PLACE: begin
                xpos[n] <= xx;
                ypos[n] <= yy;
                if (n == len) state <= SCROLL;
                else begin
                    if (tok[n] == `FRAC || tok[n] == `POWER) begin
                        groups[depth] <= n;
                        return_x[depth] <= xx + width[n];
                        return_y[depth] <= yy;
                        depth <= depth + 1;
                        if (tok[n] == `FRAC) begin
                            xx <= xx + 2;
                            yy <= yy - 2 - num_below[n];
                        end
                        else yy <= yy - 4 - num_below[n];
                    end
                    else if (tok[n] == `BAR) begin
                        xx <= xpos[g] + 2;
                        yy <= return_y[depth - 1] + 2 + den_above[g];
                    end
                    else if (tok[n] == `FEND || tok[n] == `PEND) begin
                        xx <= return_x[depth - 1];
                        yy <= return_y[depth - 1];
                        depth <= depth - 1;
                    end
                    else xx <= xx + chars(tok[n]) * 6;
                    n <= n + 1;
                end
            end
            // keep the cursor on screen
            SCROLL: begin
                if (xpos[cur] - scroll_x < 4) scroll_x <= xpos[cur] - 4;
                else if (xpos[cur] - scroll_x > 86) scroll_x <= xpos[cur] - 86;
                if (ypos[cur] - scroll_y < 18) scroll_y <= ypos[cur] - 18;
                else if (ypos[cur] - scroll_y > 41) scroll_y <= ypos[cur] - 41;
                clear_addr <= 0;
                state <= CLEAR_FB;
            end
            // blank the back page
            CLEAR_FB: if (clear_addr == 6143) state <= HEADER;
            else clear_addr <= clear_addr + 1;
            HEADER: draw_text(2, 0, {48'd0, slot_digit,
                slot_copy < 3 ? 72'h206576727563204432 : 72'h206570616873204433}, 10, 5, 0,
                    STATUS);  // 2D curve 1, 3D shape 1
            // message under the formula
            STATUS: begin
                case (status_copy)
                    1: draw_text(2, 45, 128'h6e77617244, 5, 7, 0, TOOLBAR);  // drawn
                    2: draw_text(2, 45, 128'h616c756d726f66206b63656843, 13, 6, 0,
                        TOOLBAR);  // check formula
                    3, 4: draw_text(2, 45, 128'h676e6f6c206f6f54, 8, 6, 0, TOOLBAR);  // too long
                    5: draw_text(2, 45, 128'h73726579616c20796e616d206f6f54, 15, 6, 0,
                        TOOLBAR);  // too many layers
                    7: draw_text(2, 45, 128'h74696465203d20637345, 10, 3, 0, TOOLBAR);  // Esc = edit
                    8: draw_text(2, 45, 128'h65646f6d206573756f4d, 10, 3, 0, TOOLBAR);  // mouse mode
                    9: draw_text(2, 45, 128'h79616c7073696420746f6e6e6143, 14, 6, 0, TOOLBAR);  // cannot display
                    default: draw_text(2, 45, 128'h77617264203d207265746e45, 12, 3, 0,
                        TOOLBAR);  // Enter = draw
                endcase
                toolbar_index <= 0;
            end
            // function names along the bottom
            TOOLBAR: begin
                draw_text(toolbar_index * 32 + 1, 55, label(tool(page_copy, toolbar_index)),
                    chars(tool(page_copy, toolbar_index)), toolbar_index == choice_copy ? 5 : 1, 0,
                        toolbar_index == 2 ? TOKENS : TOOLBAR);
                toolbar_index <= toolbar_index + 1;
                n <= 0;
            end
            // draw the formula itself
            TOKENS: if (n == len) state <= CURSOR;
            else begin
                n <= n + 1;
                if (tok[n] == `FRAC) draw_box(xpos[n] - scroll_x, ypos[n] - scroll_y, width[n] - 1, 1,
                    0, 1, TOKENS);
                else if ((tok[n] == `BAR && tok[n - 1] == `FRAC) || (tok[n] == `FEND &&
                    tok[n - 1] == `BAR) || (tok[n] == `PEND &&
                        tok[n - 1] == `POWER)) draw_box(xpos[n] - scroll_x, ypos[n] - scroll_y - 7, 6,
                            8, 1, 2, TOKENS);
                else if (tok[n] < 8'hF0) draw_text(xpos[n] - scroll_x, ypos[n] - scroll_y - 7,
                    label(tok[n]), chars(tok[n]), tok[n] == "x" || tok[n] == "y" ||
                        tok[n] == "z" ? 5 : 1, 1, TOKENS);
            end
            CURSOR: draw_box(xpos[cur] - scroll_x - 1, ypos[cur] - scroll_y - 7, 1, 9, 0, 2, FLIP);
            FONT_PREP: begin
                font_base <= character[6:0] * 10'd5;
                state <= PAINT;
            end
            PAINT: begin
                if (paint_kind == 0) begin
                    if (gx == 4) begin
                        gx <= 0;
                        if (gy == 6) begin
                            gy <= 0;
                            if (ci + 1 == char_count) state <= after_paint;
                            else begin
                                ci <= ci + 1;
                                state <= FONT_PREP;
                            end
                        end
                        else gy <= gy + 1;
                    end
                    else gx <= gx + 1;
                end
                else if (dx + 1 == paint_w) begin
                    dx <= 0;
                    if (dy + 1 == paint_h) state <= after_paint;
                    else dy <= dy + 1;
                end
                else dx <= dx + 1;
            end
            // wait for the last pixel write
            FLIP: if (frame_tick && !write_enable) begin
                front <= ~front;
                shown <= 1;
                state <= IDLE;
            end
            default: state <= IDLE;
        endcase
    end
endmodule

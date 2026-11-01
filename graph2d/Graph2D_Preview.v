`timescale 1ns / 1ps

// Menu preview, a sine wave that draws itself
// Runs while enable is high. The wave comes from a table, not the evaluator.

module Graph2D_Preview (
    input clk,
    input enable,
    // drawing unit
    output draw_start,
    output [2:0] draw_cmd,
    output signed [11:0] draw_x0,
    output signed [11:0] draw_y0,
    output signed [11:0] draw_x1,
    output signed [11:0] draw_y1,
    output [7:0] draw_colour,
    input draw_busy,
    output frame_done,
    output busy
);

    parameter FRAME_CLOCKS = 1000000;   // a new picture every 20 ms (at 50 MHz)
    parameter HOLD_FRAMES = 40;         // pause with the whole wave showing

    localparam WHITE = 8'hFF, BLACK = 8'h00, GRID = 8'h0E, RED = 8'h3F;
    localparam CMD_CLEAR = 3'd0, CMD_LINE = 3'd2, CMD_FLIP = 3'd6;

    // states
    localparam WAIT   = 3'd0;   // wait for the next frame time
    localparam CLEAR  = 3'd1;
    localparam GRIDS  = 3'd2;   // light grid lines
    localparam AXIS_X = 3'd3;
    localparam AXIS_Y = 3'd4;
    localparam WAVE   = 3'd5;   // the wave, one column at a time
    localparam FLIP   = 3'd6;   // show it
    localparam FINISH = 3'd7;

    reg [2:0] state = WAIT;
    reg [2:0] next_state;

    reg [21:0] timer = 0;
    reg [6:0] shown = 0;        // columns of the wave to show
    reg [6:0] hold = 0;
    reg [6:0] c = 1;            // column being drawn
    reg [3:0] g = 0;            // grid line number

    assign busy = (state != WAIT);
    assign frame_done = (state == FINISH);

    // row of the wave at a column (one wave is 48 columns)
    reg [5:0] i;
    reg signed [11:0] wave_row;
    always @ (*) begin
        i = (c >= 48) ? c - 48 : c;
        case (i)
            0: wave_row = 32;  1: wave_row = 29;  2: wave_row = 27;  3: wave_row = 24;
            4: wave_row = 22;  5: wave_row = 20;  6: wave_row = 18;  7: wave_row = 16;
            8: wave_row = 15;  9: wave_row = 14; 10: wave_row = 13; 11: wave_row = 12;
           12: wave_row = 12; 13: wave_row = 12; 14: wave_row = 13; 15: wave_row = 14;
           16: wave_row = 15; 17: wave_row = 16; 18: wave_row = 18; 19: wave_row = 20;
           20: wave_row = 22; 21: wave_row = 24; 22: wave_row = 27; 23: wave_row = 29;
           24: wave_row = 32; 25: wave_row = 35; 26: wave_row = 37; 27: wave_row = 40;
           28: wave_row = 42; 29: wave_row = 44; 30: wave_row = 46; 31: wave_row = 48;
           32: wave_row = 49; 33: wave_row = 50; 34: wave_row = 51; 35: wave_row = 52;
           36: wave_row = 52; 37: wave_row = 52; 38: wave_row = 51; 39: wave_row = 50;
           40: wave_row = 49; 41: wave_row = 48; 42: wave_row = 46; 43: wave_row = 44;
           44: wave_row = 42; 45: wave_row = 40; 46: wave_row = 37; default: wave_row = 35;
        endcase
    end

    // same for the column before (to join them with a line)
    reg [5:0] ip;
    reg signed [11:0] wave_prev;
    always @ (*) begin
        ip = (c - 1 >= 48) ? c - 49 : c - 1;
        case (ip)
            0: wave_prev = 32;  1: wave_prev = 29;  2: wave_prev = 27;  3: wave_prev = 24;
            4: wave_prev = 22;  5: wave_prev = 20;  6: wave_prev = 18;  7: wave_prev = 16;
            8: wave_prev = 15;  9: wave_prev = 14; 10: wave_prev = 13; 11: wave_prev = 12;
           12: wave_prev = 12; 13: wave_prev = 12; 14: wave_prev = 13; 15: wave_prev = 14;
           16: wave_prev = 15; 17: wave_prev = 16; 18: wave_prev = 18; 19: wave_prev = 20;
           20: wave_prev = 22; 21: wave_prev = 24; 22: wave_prev = 27; 23: wave_prev = 29;
           24: wave_prev = 32; 25: wave_prev = 35; 26: wave_prev = 37; 27: wave_prev = 40;
           28: wave_prev = 42; 29: wave_prev = 44; 30: wave_prev = 46; 31: wave_prev = 48;
           32: wave_prev = 49; 33: wave_prev = 50; 34: wave_prev = 51; 35: wave_prev = 52;
           36: wave_prev = 52; 37: wave_prev = 52; 38: wave_prev = 51; 39: wave_prev = 50;
           40: wave_prev = 49; 41: wave_prev = 48; 42: wave_prev = 46; 43: wave_prev = 44;
           44: wave_prev = 42; 45: wave_prev = 40; 46: wave_prev = 37; default: wave_prev = 35;
        endcase
    end

    // what to draw in each state
    wire wave_more = (c <= shown) && (c != 96);
    wire drawing = (state == CLEAR) || (state == GRIDS && g != 8) || (state == AXIS_X) ||
                   (state == AXIS_Y) || (state == WAVE && wave_more) || (state == FLIP);
    assign draw_start = drawing && !draw_busy;
    assign draw_cmd = (state == CLEAR) ? CMD_CLEAR : (state == FLIP) ? CMD_FLIP : CMD_LINE;
    assign draw_x0 = (state == GRIDS) ? 12 * g : (state == AXIS_Y) ? 48 : (state == WAVE) ? c - 1 : 0;
    assign draw_x1 = (state == GRIDS) ? 12 * g : (state == AXIS_Y) ? 48 : (state == WAVE) ? c : 95;
    assign draw_y0 = (state == AXIS_X) ? 32 : (state == WAVE) ? wave_prev : 0;
    assign draw_y1 = (state == AXIS_X) ? 32 : (state == WAVE) ? wave_row : 63;
    assign draw_colour = (state == CLEAR) ? WHITE : (state == GRIDS) ? GRID :
                         (state == WAVE) ? RED : BLACK;

    // next state logic
    always @ (*) begin
        case (state)
            WAIT:    next_state = (enable && timer == FRAME_CLOCKS - 1) ? CLEAR : WAIT;
            CLEAR:   next_state = draw_busy ? CLEAR : GRIDS;
            GRIDS:   next_state = (g == 8) ? AXIS_X : GRIDS;
            AXIS_X:  next_state = draw_busy ? AXIS_X : AXIS_Y;
            AXIS_Y:  next_state = draw_busy ? AXIS_Y : WAVE;
            WAVE:    next_state = (wave_more || draw_busy) ? WAVE : FLIP;     // finish the last line first
            FLIP:    next_state = draw_busy ? FLIP : FINISH;
            FINISH:  next_state = WAIT;
            default: next_state = WAIT;
        endcase
    end

    // state register and counters
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            WAIT: begin
                timer <= (!enable || timer == FRAME_CLOCKS - 1) ? 0 : timer + 1;
                if (!enable) begin              // start from nothing next time
                    shown <= 0;
                    hold <= 0;
                end
            end
            CLEAR: g <= 0;
            GRIDS: if (g != 8 && !draw_busy) g <= g + 1;
            AXIS_Y: c <= 1;
            WAVE: if (wave_more && !draw_busy) c <= c + 1;
            FINISH: begin
                // show 3 more columns next time; when full, hold, then restart
                if (shown < 95)
                    shown <= (shown > 92) ? 95 : shown + 3;
                else if (hold == HOLD_FRAMES) begin
                    hold <= 0;
                    shown <= 0;
                end
                else
                    hold <= hold + 1;
            end
        endcase
    end

endmodule

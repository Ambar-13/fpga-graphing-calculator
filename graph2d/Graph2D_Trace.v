`timescale 1ns / 1ps

// Graph2D_Trace: works out y = f(x) at the trace
// and the slope = (f(x + h) - f(x - h)) / 2h if tangent is on. Pulse start, wait for done.

module Graph2D_Trace (
    input clk,
    input start,
    input trace_on,
    input tangent_on,
    input slot_ok,                   // The traced function exists
    input [1:0] slot,
    input [6:0] col,                 // Trace column on the screen
    input signed [31:0] cx,
    input [4:0] pw_shift,
    // Evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // Results
    output done,
    output reg signed [31:0] x = 0,
    output reg signed [31:0] y = 0,
    output reg valid = 0,
    output reg signed [31:0] slope = 0,
    output reg slope_valid = 0
    );

    // States
    parameter IDLE   = 3'd0;
    parameter ASK_Y  = 3'd1;   // f(x)
    parameter WAIT_Y = 3'd2;
    parameter ASK_P  = 3'd3;   // f(x + h)
    parameter WAIT_P = 3'd4;
    parameter ASK_M  = 3'd5;   // f(x - h)
    parameter WAIT_M = 3'd6;
    parameter FINISH = 3'd7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg signed [31:0] f_plus = 0;
    reg ok_plus = 0;

    // x of the trace column
    wire signed [31:0] col32 = {25'd0, col};
    wire signed [31:0] col_x = cx + ((col32 - 48) <<< pw_shift);

    assign eval_slot = slot;
    assign eval_x = (state == ASK_P || state == WAIT_P) ? x + 256 :
                    (state == ASK_M || state == WAIT_M) ? x - 256 : x;
    assign eval_start = (state == ASK_Y) || (state == ASK_P) || (state == ASK_M);
    assign done = (state == FINISH);

    // Slope = (f(x + h) - f(x - h)) x 128
    wire signed [31:0] f_minus = eval_value;
    wire signed [40:0] diff = f_plus - f_minus;
    wire signed [40:0] s = diff <<< 7;
    wire fits = (s[40:31] == 0) || (s[40:31] == 10'h3FF);   // Top bits all 0s or all 1s

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? ((trace_on && slot_ok) ? ASK_Y : FINISH) : IDLE;
            ASK_Y:   next_state = WAIT_Y;
            WAIT_Y: begin
                if (!eval_done)
                    next_state = WAIT_Y;
                else
                    next_state = (tangent_on && eval_valid) ? ASK_P : FINISH;
            end
            ASK_P:   next_state = WAIT_P;
            WAIT_P:  next_state = eval_done ? ASK_M : WAIT_P;
            ASK_M:   next_state = WAIT_M;
            WAIT_M:  next_state = eval_done ? FINISH : WAIT_M;
            FINISH:  next_state = start ? ((trace_on && slot_ok) ? ASK_Y : FINISH) : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    x <= col_x;
                    if (!(trace_on && slot_ok)) begin
                        valid <= 0;
                        slope_valid <= 0;
                    end
                end
            end

            WAIT_Y: begin
                if (eval_done) begin
                    y <= eval_value;
                    valid <= eval_valid;
                    if (!(tangent_on && eval_valid))
                        slope_valid <= 0;
                end
            end

            WAIT_P: begin
                if (eval_done) begin
                    f_plus <= eval_value;
                    ok_plus <= eval_valid;
                end
            end

            WAIT_M: begin
                if (eval_done) begin
                    slope <= s[31:0];
                    slope_valid <= ok_plus && eval_valid && fits;
                end
            end
        endcase
    end

endmodule

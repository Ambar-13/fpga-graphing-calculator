`timescale 1ns / 1ps

// Graph2D_Peak: finds a maximum or minimum of f between lo and hi
// Each round keeps the higher (max) or lower (min) side. Pulse start, wait for done.

module Graph2D_Peak (
    input clk,
    input start,
    input [1:0] slot,
    input signed [31:0] lo_in,
    input signed [31:0] hi_in,
    input is_max,                    // 1 = maximum, 0 = minimum
    // Evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // Result
    output done,
    output reg found = 0,
    output reg signed [31:0] x = 0,
    output reg signed [31:0] y = 0
    );

    // States
    parameter IDLE   = 3'd0;
    parameter CHECK  = 3'd1;   // Middle and the two test points
    parameter ASK1   = 3'd2;   // f at the left point
    parameter WAIT1  = 3'd3;
    parameter ASK2   = 3'd4;   // f(right point)
    parameter WAIT2  = 3'd5;
    parameter DECIDE = 3'd6;   // Keep the better side
    parameter FINISH = 3'd7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg signed [31:0] lo = 0, hi = 0, mid = 0, x1 = 0, x2 = 0;
    reg signed [31:0] v1 = 0, v2 = 0;
    reg [5:0] rounds = 0;
    reg last = 0;

    wire signed [31:0] width = hi - lo;
    wire signed [31:0] step = width >>> 3;     // Test points 1/8 of the gap from the middle

    assign eval_slot = slot;
    assign eval_x = last ? mid : (state == ASK2 || state == WAIT2) ? x2 : x1;
    assign eval_start = (state == ASK1) || (state == ASK2);
    assign done = (state == FINISH);

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:   next_state = start ? CHECK : IDLE;
            CHECK:  next_state = ASK1;
            ASK1:   next_state = WAIT1;
            WAIT1: begin
                if (!eval_done)
                    next_state = WAIT1;
                else if (!eval_valid || last)
                    next_state = FINISH;
                else
                    next_state = ASK2;
            end
            ASK2:   next_state = WAIT2;
            WAIT2: begin
                if (!eval_done)
                    next_state = WAIT2;
                else
                    next_state = eval_valid ? DECIDE : FINISH;
            end
            DECIDE: next_state = CHECK;
            FINISH: next_state = start ? CHECK : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    lo <= lo_in;
                    hi <= hi_in;
                    rounds <= 0;
                    found <= 0;
                end
            end

            CHECK: begin
                mid <= lo + (width >>> 1);
                x1 <= lo + (width >>> 1) - step;
                x2 <= lo + (width >>> 1) + step;
                last <= (width < 16) || (rounds == 40);
            end

            WAIT1: begin
                if (eval_done) begin
                    v1 <= eval_value;
                    if (last) begin
                        found <= eval_valid;
                        x <= mid;
                        y <= eval_value;
                    end
                    else if (!eval_valid)
                        found <= 0;
                end
            end

            WAIT2: begin
                if (eval_done) begin
                    v2 <= eval_value;
                    if (!eval_valid)
                        found <= 0;
                end
            end

            DECIDE: begin
                // Maximum: keep the higher side    minimum: keep the lower side
                if (is_max ? (v1 < v2) : (v1 > v2))
                    lo <= x1;
                else
                    hi <= x2;
                rounds <= rounds + 1;
            end
        endcase
    end

endmodule

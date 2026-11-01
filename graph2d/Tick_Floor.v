`timescale 1ns / 1ps

// Tick_Floor: biggest multiple of step that is <= value, e.g. -5.3, step 2 -> -6
// Works like long division (25 clocks). Pulse start, wait for done.

module Tick_Floor (
    input clk,
    input start,
    input signed [31:0] value,
    input [31:0] step,                 // Always positive
    output done,
    output reg signed [31:0] tick = 0
    );

    // States
    parameter IDLE   = 2'd0;
    parameter LOOP   = 2'd1;
    parameter RESULT = 2'd2;
    parameter FINISH = 2'd3;

    reg [1:0] state = IDLE;
    reg [1:0] next_state;

    reg signed [31:0] v = 0;           // Saved copy of value
    reg [31:0] size = 0;               // Value without its sign
    reg [55:0] total = 0;              // Multiple of step built up so far
    reg [55:0] try = 0;                // Step x 2^n being tried
    reg [4:0] n = 0;

    assign done = (state == FINISH);

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? LOOP : IDLE;
            LOOP:    next_state = (n == 0) ? RESULT : LOOP;
            RESULT:  next_state = FINISH;
            FINISH:  next_state = start ? LOOP : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    v <= value;
                    size <= value[31] ? -value : value;
                    total <= 0;
                    try <= step << 24;
                    n <= 24;
                end
            end

            LOOP: begin
                if (total + try <= size)       // Does it still fit?
                    total <= total + try;
                try <= try >> 1;
                n <= n - 1;
            end

            RESULT: begin
                // Total = (size / step, rounded down) x step
                if (!v[31])
                    tick <= total[31:0];                    // Positive: that is it
                else if (total[31:0] == size)
                    tick <= -total[31:0];                   // Negative and exact
                else
                    tick <= -(total[31:0] + step);          // Negative: one more step down
            end
        endcase
    end

endmodule

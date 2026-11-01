`timescale 1ns / 1ps

// Biggest multiple of step that is <= value, e.g. -5.3, step 2 -> -6
// Works like long division (25 clocks).

module Tick_Floor (
    input clk,
    input ce,                          // work only on clocks where ce is high
    input start,
    input signed [31:0] value,
    input [31:0] step,                 // always positive
    output done,
    output reg signed [31:0] tick = 0
);

    // states
    localparam IDLE   = 2'd0;
    localparam LOOP   = 2'd1;
    localparam RESULT = 2'd2;
    localparam FINISH = 2'd3;

    reg [1:0] state = IDLE;
    reg [1:0] next_state;

    reg signed [31:0] v = 0;           // saved copy of value
    reg [31:0] size = 0;               // value without its sign
    reg [55:0] total = 0;              // multiple of step built up so far
    reg [55:0] try = 0;                // step x 2^n being tried
    reg [4:0] n = 0;

    assign done = (state == FINISH);

    // next state logic
    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? LOOP : IDLE;
            LOOP:    next_state = (n == 0) ? RESULT : LOOP;
            RESULT:  next_state = FINISH;
            FINISH:  next_state = start ? LOOP : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // state register and the work in each state
    always @ (posedge clk) if (ce) begin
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
                if (total + try <= size)       // does it still fit?
                    total <= total + try;
                try <= try >> 1;
                n <= n - 1;
            end

            RESULT: begin
                // total = (size / step, rounded down) x step
                if (!v[31])
                    tick <= total[31:0];                    // positive: that is it
                else if (total[31:0] == size)
                    tick <= -total[31:0];                   // negative and exact
                else
                    tick <= -(total[31:0] + step);          // negative: one more step down
            end
        endcase
    end

endmodule

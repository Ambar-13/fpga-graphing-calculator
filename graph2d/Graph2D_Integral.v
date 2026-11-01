`timescale 1ns / 1ps

// Graph2D_Integral: area under f from a to b, Simpson's rule with 128 slices
// area = (b - a) / 384 * (f0 + 4f1 + 2f2 + ... + 4f127 + f128)
// Pulse start, wait for done.

module Graph2D_Integral (
    input clk,
    input start,
    input enable,                    // Both limits set
    input [1:0] slot,
    input signed [31:0] a,
    input signed [31:0] b,
    // Evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // Result
    output done,
    output reg valid = 0,
    output reg signed [31:0] area = 0
    );

    // States
    parameter IDLE     = 3'd0;
    parameter ASK      = 3'd1;   // f(x_k)
    parameter WAIT     = 3'd2;
    parameter ADD      = 3'd3;   // Add it with weight 1, 4 or 2
    parameter MULTIPLY = 3'd4;   // Sum x (b - a)
    parameter DIVIDE   = 3'd5;   // Divide by 3, one bit per clock
    parameter RESULT   = 3'd6;
    parameter FINISH   = 3'd7;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg signed [31:0] lo = 0;            // The smaller limit
    reg [32:0] width = 0;                // b - a, always positive
    reg [7:0] k = 0;                     // 0 to 128
    reg [40:0] step_sum = 0;             // Width * k (add width each time)
    reg signed [47:0] sum = 0;
    reg bad = 0;                         // 1 if f was undefined somewhere
    reg signed [31:0] f = 0;
    reg f_ok = 0;
    // For the division by 3
    reg neg = 0;
    reg [63:0] num = 0, quotient = 0;
    reg [1:0] remainder = 0;
    reg [5:0] count = 0;

    assign eval_slot = slot;
    assign eval_x = lo + step_sum[40:7];        // A + width * k / 128
    assign eval_start = (state == ASK);
    assign done = (state == FINISH);

    // Weight: 1 at the two ends, 4 for odd k, 2 for even k
    wire signed [47:0] f48 = f;
    wire signed [47:0] term = (k == 0 || k == 128) ? f48 : k[0] ? (f48 <<< 2) : (f48 <<< 1);

    // Sum x width, then / (128 x 65536) = >>> 23
    wire signed [33:0] width_s = {1'b0, width};
    wire signed [81:0] product = sum * width_s;
    wire signed [81:0] scaled = product >>> 23;
    wire signed [63:0] q = scaled[63:0];

    // Long division by 3: bring down one bit, subtract 3 if possible
    wire [2:0] rem2 = {remainder, num[63]};

    // The answer, with its sign put back
    wire signed [63:0] q_signed = neg ? -quotient : quotient;

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:     next_state = start ? (enable ? ASK : FINISH) : IDLE;
            ASK:      next_state = WAIT;
            WAIT:     next_state = eval_done ? ADD : WAIT;
            ADD:      next_state = (k == 128) ? MULTIPLY : ASK;
            MULTIPLY: next_state = DIVIDE;
            DIVIDE:   next_state = (count == 63) ? RESULT : DIVIDE;
            RESULT:   next_state = FINISH;
            FINISH:   next_state = start ? (enable ? ASK : FINISH) : IDLE;
            default:  next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                if (start) begin
                    lo <= (a < b) ? a : b;
                    width <= (a < b) ? (b - a) : (a - b);
                    k <= 0;
                    step_sum <= 0;
                    sum <= 0;
                    bad <= 0;
                    if (!enable)
                        valid <= 0;
                end
            end

            WAIT: begin
                if (eval_done) begin
                    f <= eval_value;
                    f_ok <= eval_valid;
                end
            end

            ADD: begin
                sum <= sum + term;
                if (!f_ok)
                    bad <= 1;
                k <= k + 1;
                step_sum <= step_sum + width;
            end

            MULTIPLY: begin
                neg <= q[63];
                num <= q[63] ? -q : q;         // Divide the size, fix the sign later
                quotient <= 0;
                remainder <= 0;
                count <= 0;
            end

            DIVIDE: begin
                if (rem2 >= 3) begin
                    remainder <= rem2 - 3;
                    quotient <= {quotient[62:0], 1'b1};
                end
                else begin
                    remainder <= rem2[1:0];
                    quotient <= {quotient[62:0], 1'b0};
                end
                num <= num << 1;
                count <= count + 1;
            end

            RESULT: begin
                area <= q_signed[31:0];
                valid <= !bad && (quotient < 64'd2147483648);   // Fits in Q16.16?
            end
        endcase
    end

endmodule

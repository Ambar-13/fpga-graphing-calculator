`timescale 1ns / 1ps

// Graph2D_Sampler: gets f1, f2, f3 at all 96 columns and stores them
// Also works out the slope of the traced function. Pulse start, wait for done.

module Graph2D_Sampler (
    input clk,
    input start,
    input signed [31:0] cx,          // View (from XY_View)
    input [4:0] pw_shift,
    input [2:0] slot_used,           // Which of f1, f2, f3 have a formula
    input [1:0] trace_slot,          // The function whose slope is needed
    // Evaluator
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // Sample memory: samples
    output [6:0] waddr,
    output [2:0] we,
    output [32:0] wdata,
    // Sample memory: slopes
    output [6:0] dwaddr,
    output dwe,
    output [32:0] dwdata,
    output done
    );

    // States
    parameter IDLE   = 3'd0;
    parameter ASK    = 3'd1;   // Ask the evaluator for f(x)
    parameter WAIT   = 3'd2;   // Wait for its answer
    parameter STORE  = 3'd3;   // Save the answer (and a slope)
    parameter LAST   = 3'd4;   // Save the slope at the last column
    parameter FINISH = 3'd5;

    reg [2:0] state = IDLE;
    reg [2:0] next_state;

    reg [1:0] slot = 0;               // 0 = f1, 1 = f2, 2 = f3
    reg [6:0] col = 0;                // 0 to 95
    reg got_valid = 0;                // The evaluator's answer
    reg signed [31:0] got_value = 0;
    reg [32:0] prev1 = 0;             // Traced function one column back
    reg [32:0] prev2 = 0;             // And two columns back

    // x of this column: cx + (col - 48) * pixel
    wire signed [31:0] col32 = {25'd0, col};
    assign eval_x = cx + ((col32 - 48) <<< pw_shift);
    assign eval_slot = slot;
    assign eval_start = (state == ASK) && slot_used[slot];
    assign done = (state == FINISH);

    // One sample = {valid, value}
    wire [32:0] sample = {got_valid, got_value};

    // Write the sample in STORE
    assign waddr = col;
    assign wdata = sample;
    assign we = (state == STORE) ? (3'b001 << slot) : 3'b000;

    // Slope = change in f / change in x
    wire is_traced = (slot == trace_slot);
    wire [32:0] newer = (state == LAST) ? prev1 : sample;
    wire [32:0] older = (state == LAST) ? prev2 : (col == 1) ? prev1 : prev2;
    wire two_pixels = (state == STORE) && (col != 1);

    wire signed [31:0] newer_v = newer[31:0];
    wire signed [31:0] older_v = older[31:0];
    wire signed [44:0] diff = newer_v - older_v;

    // Dividing by the distance: shift left by (15 or 16) - pw_shift
    wire [4:0] e = two_pixels ? 15 : 16;
    wire signed [44:0] slope = (pw_shift <= e) ? (diff <<< (e - pw_shift)) : (diff >>> (pw_shift - e));
    // it fits in 32 bits if the top bits are all 0s or all 1s
    wire fits = (slope[44:31] == 0) || (slope[44:31] == 14'h3FFF);
    wire slope_ok = newer[32] && older[32] && fits;

    assign dwdata = {slope_ok, slope[31:0]};
    assign dwaddr = (state == LAST) ? 95 : (col == 1) ? 0 : col - 1;
    assign dwe = (state == LAST) || ((state == STORE) && is_traced && (col >= 1));

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:    next_state = start ? ASK : IDLE;
            ASK:     next_state = slot_used[slot] ? WAIT : STORE;      // Empty slot: skip the evaluator
            WAIT:    next_state = eval_done ? STORE : WAIT;
            STORE: begin
                if (col != 95)
                    next_state = ASK;
                else if (is_traced)
                    next_state = LAST;
                else
                    next_state = (slot == 2) ? FINISH : ASK;
            end
            LAST:    next_state = (slot == 2) ? FINISH : ASK;
            FINISH:  next_state = start ? ASK : IDLE;
            default: next_state = IDLE;
        endcase
    end

    // State register and the work in each state
    always @ (posedge clk) begin
        state <= next_state;

        case (state)
            IDLE, FINISH: begin
                slot <= 0;
                col <= 0;
            end

            ASK: begin
                if (!slot_used[slot]) begin       // Empty slot: store "not valid"
                    got_valid <= 0;
                    got_value <= 0;
                end
            end

            WAIT: begin
                if (eval_done) begin
                    got_value <= eval_value;
                    got_valid <= eval_valid;
                end
            end

            STORE: begin
                if (is_traced) begin              // Remember the last two for the slope
                    prev2 <= prev1;
                    prev1 <= sample;
                end
                if (col == 95) begin
                    col <= 0;
                    if (!is_traced && slot != 2)
                        slot <= slot + 1;
                end
                else
                    col <= col + 1;
            end

            LAST: begin
                if (slot != 2)
                    slot <= slot + 1;
            end
        endcase
    end

endmodule

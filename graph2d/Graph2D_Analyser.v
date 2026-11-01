`timescale 1ns / 1ps

// Graph2D_Analyser: the maths part of 2D mode
// Runs 4 submachines in order: Sampler, Scanner, Integral, Trace.
// Full = 0: only Trace runs. Pulse start, wait for done.

module Graph2D_Analyser (
    input clk,
    input start,
    input full,                      // 1: do everything   0: only the trace
    // Settings (Graph2D_Mode keeps these steady while busy)
    input signed [31:0] cx,
    input signed [31:0] cy,
    input [4:0] pw_shift,
    input [2:0] slot_used,
    input roots_on,
    input intersect_on,
    input [1:0] pair_a,
    input [1:0] pair_b,
    input integral_ready,            // Both integral limits are set
    input [1:0] int_slot,
    input signed [31:0] int_a,
    input signed [31:0] int_b,
    input trace_on,
    input tangent_on,
    input [6:0] trace_col,
    input [1:0] trace_slot,
    // Evaluator (member 1)
    output eval_start,
    output [1:0] eval_slot,
    output signed [31:0] eval_x,
    input signed [31:0] eval_value,
    input eval_valid,
    input eval_done,
    // Sample memory
    output [6:0] smp_waddr,
    output [2:0] smp_we,
    output [32:0] smp_wdata,
    output [6:0] smp_dwaddr,
    output smp_dwe,
    output [32:0] smp_dwdata,
    output [6:0] smp_raddr,
    input [131:0] smp_rdata,
    // Marker list (two read ports)
    output [4:0] mk_count,
    input [4:0] mk_rd_a,
    output [67:0] mk_data_a,
    input [4:0] mk_rd_b,
    output [67:0] mk_data_b,
    // Results
    output area_valid,
    output signed [31:0] area,
    output trace_valid,
    output signed [31:0] trace_x,
    output signed [31:0] trace_y,
    output slope_valid,
    output signed [31:0] slope,
    output busy,
    output done
    );

    // States
    parameter IDLE         = 4'd0;
    parameter SAMPLE_START = 4'd1;
    parameter SAMPLE_WAIT  = 4'd2;
    parameter SCAN_START   = 4'd3;
    parameter SCAN_WAIT    = 4'd4;
    parameter INT_START    = 4'd5;
    parameter INT_WAIT     = 4'd6;
    parameter TRACE_START  = 4'd7;
    parameter TRACE_WAIT   = 4'd8;
    parameter FINISH       = 4'd9;

    reg [3:0] state = IDLE;
    reg [3:0] next_state;

    assign busy = (state != IDLE);
    assign done = (state == FINISH);

    // 1. sampler
    wire smp_eval_start, smp_done;
    wire [1:0] smp_eval_slot;
    wire signed [31:0] smp_eval_x;
    Graph2D_Sampler sampler (
        .clk(clk), .start(state == SAMPLE_START),
        .cx(cx), .pw_shift(pw_shift), .slot_used(slot_used), .trace_slot(trace_slot),
        .eval_start(smp_eval_start), .eval_slot(smp_eval_slot), .eval_x(smp_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .waddr(smp_waddr), .we(smp_we), .wdata(smp_wdata),
        .dwaddr(smp_dwaddr), .dwe(smp_dwe), .dwdata(smp_dwdata),
        .done(smp_done)
        );

    // 2. scanner, with the marker list
    wire scan_eval_start, scan_done, mk_add, mk_full;
    wire [1:0] scan_eval_slot;
    wire signed [31:0] scan_eval_x;
    wire [67:0] mk_add_data;
    Graph2D_Scanner scanner (
        .clk(clk), .start(state == SCAN_START),
        .cx(cx), .pw_shift(pw_shift), .slot_used(slot_used),
        .roots_on(roots_on), .intersect_on(intersect_on), .pair_a(pair_a), .pair_b(pair_b),
        .raddr(smp_raddr), .rdata(smp_rdata),
        .eval_start(scan_eval_start), .eval_slot(scan_eval_slot), .eval_x(scan_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .add(mk_add), .add_data(mk_add_data), .markers_full(mk_full),
        .done(scan_done)
        );

    Graph2D_Markers markers (
        .clk(clk), .clear(state == SAMPLE_START),     // A new picture starts a new list
        .add(mk_add), .add_data(mk_add_data),
        .count(mk_count), .full(mk_full),
        .read_a(mk_rd_a), .data_a(mk_data_a),
        .read_b(mk_rd_b), .data_b(mk_data_b)
        );

    // 3. integral
    wire int_eval_start, int_done;
    wire [1:0] int_eval_slot;
    wire signed [31:0] int_eval_x;
    Graph2D_Integral integral (
        .clk(clk), .start(state == INT_START),
        .enable(integral_ready && slot_used[int_slot]),
        .slot(int_slot), .a(int_a), .b(int_b),
        .eval_start(int_eval_start), .eval_slot(int_eval_slot), .eval_x(int_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .done(int_done), .valid(area_valid), .area(area)
        );

    // 4. trace
    wire tr_eval_start, tr_done;
    wire [1:0] tr_eval_slot;
    wire signed [31:0] tr_eval_x;
    Graph2D_Trace trace (
        .clk(clk), .start(state == TRACE_START),
        .trace_on(trace_on), .tangent_on(tangent_on), .slot_ok(slot_used[trace_slot]),
        .slot(trace_slot), .col(trace_col), .cx(cx), .pw_shift(pw_shift),
        .eval_start(tr_eval_start), .eval_slot(tr_eval_slot), .eval_x(tr_eval_x),
        .eval_value(eval_value), .eval_valid(eval_valid), .eval_done(eval_done),
        .done(tr_done), .x(trace_x), .y(trace_y), .valid(trace_valid),
        .slope(slope), .slope_valid(slope_valid)
        );

    // The evaluator goes to whichever submachine is running
    assign eval_start = (state == SAMPLE_WAIT) ? smp_eval_start :
                        (state == SCAN_WAIT)   ? scan_eval_start :
                        (state == INT_WAIT)    ? int_eval_start :
                        (state == TRACE_WAIT)  ? tr_eval_start : 1'b0;
    assign eval_slot  = (state == SAMPLE_WAIT) ? smp_eval_slot :
                        (state == SCAN_WAIT)   ? scan_eval_slot :
                        (state == INT_WAIT)    ? int_eval_slot : tr_eval_slot;
    assign eval_x     = (state == SAMPLE_WAIT) ? smp_eval_x :
                        (state == SCAN_WAIT)   ? scan_eval_x :
                        (state == INT_WAIT)    ? int_eval_x : tr_eval_x;

    // Next state logic
    always @ (*) begin
        case (state)
            IDLE:         next_state = start ? (full ? SAMPLE_START : TRACE_START) : IDLE;
            SAMPLE_START: next_state = SAMPLE_WAIT;
            SAMPLE_WAIT:  next_state = smp_done ? SCAN_START : SAMPLE_WAIT;
            SCAN_START:   next_state = SCAN_WAIT;
            SCAN_WAIT:    next_state = scan_done ? INT_START : SCAN_WAIT;
            INT_START:    next_state = INT_WAIT;
            INT_WAIT:     next_state = int_done ? TRACE_START : INT_WAIT;
            TRACE_START:  next_state = TRACE_WAIT;
            TRACE_WAIT:   next_state = tr_done ? FINISH : TRACE_WAIT;
            FINISH:       next_state = IDLE;
            default:      next_state = IDLE;
        endcase
    end

    // State register
    always @ (posedge clk) begin
        state <= next_state;
    end

endmodule

`timescale 1ns / 1ps

// The expression engine: step memory + Evaluator + the shared Divider and Cordic_Unit.
// Slots 0-6 hold typed formulas (written by the parser), 7 the 3D menu preview's surface and
// 8-15 the built-in programs.
// The aux port lets other modes use the divider / CORDIC directly while the evaluator is idle:
//   aux_op 0 = divide (r0 = a / b), 1-5 = CORDIC mode 0-4 (see Cordic_Unit).

module Calc_Engine (
    input clk,
    input deg,
    input signed [31:0] ans,

    input ev_start,
    input [3:0] ev_slot,
    input signed [31:0] ev_x, ev_y, ev_z,
    output signed [31:0] ev_value,
    output ev_valid,
    output ev_has_eq,
    output ev_done,

    input pw_we,
    input [9:0] pw_addr,
    input [39:0] pw_data,

    input rf_we,
    input [5:0] rf_addr,
    input [32:0] rf_wdata,
    output [32:0] rf_rdata,

    input aux_start,
    input [2:0] aux_op,
    input signed [31:0] aux_a, aux_b,
    output signed [31:0] aux_r0, aux_r1, aux_r2,
    output aux_v0, aux_v1, aux_v2,
    output reg aux_done = 0,

    output busy
);

    // step memory
    reg [39:0] steps [0:1023];
    initial $readmemh("steps.mem", steps);
    wire [9:0] step_addr;
    reg [39:0] step_q = 0;
    always @ (posedge clk) begin
        if (pw_we) steps[pw_addr] <= pw_data;
        step_q <= steps[step_addr];
    end

    wire ev_busy;
    wire e_div_start, e_cor_start;
    wire signed [31:0] e_div_a, e_div_b, e_cor_a;
    wire [2:0] e_cor_mode;

    wire div_done, div_valid, div_busy, cor_done, cor_busy;
    wire signed [31:0] div_q, cor_r0, cor_r1, cor_r2, cor_s30, cor_c30;
    wire cor_v0, cor_v1, cor_v2;

    Evaluator ev (
        .clk(clk), .start(ev_start), .slot(ev_slot), .xin(ev_x), .yin(ev_y), .zin(ev_z),
        .ans(ans), .deg(deg), .value(ev_value), .valid(ev_valid), .has_eq(ev_has_eq),
        .done(ev_done), .busy(ev_busy),
        .step_addr(step_addr), .step_q(step_q),
        .rf_we(rf_we), .rf_addr(rf_addr), .rf_wdata(rf_wdata), .rf_rdata(rf_rdata),
        .div_start(e_div_start), .div_a(e_div_a), .div_b(e_div_b),
        .div_done(div_done), .div_q(div_q), .div_valid(div_valid),
        .cor_start(e_cor_start), .cor_mode(e_cor_mode), .cor_a(e_cor_a),
        .cor_done(cor_done), .cor_r0(cor_r0), .cor_r1(cor_r1), .cor_r2(cor_r2),
        .cor_s30(cor_s30), .cor_c30(cor_c30), .cor_v0(cor_v0), .cor_v1(cor_v1), .cor_v2(cor_v2)
    );

    // aux requests are only taken while everything is idle
    reg aux_div = 0, aux_cor = 0;
    reg last_div = 0;             // which unit the last aux request used
    assign busy = ev_busy || div_busy || cor_busy || aux_div || aux_cor;
    wire aux_go = aux_start && !busy && !ev_start;

    // requests to the two units go through one register stage
    reg d_start = 0, c_start = 0;
    reg signed [31:0] d_a = 0, d_b = 0, c_a = 0, c_b = 0;
    reg [2:0] c_mode = 0;
    always @ (posedge clk) begin
        d_start <= e_div_start || (aux_go && aux_op == 0);
        d_a <= ev_busy ? e_div_a : aux_a;
        d_b <= ev_busy ? e_div_b : aux_b;
        c_start <= e_cor_start || (aux_go && aux_op != 0);
        c_mode <= ev_busy ? e_cor_mode : aux_op - 3'd1;
        c_a <= ev_busy ? e_cor_a : aux_a;
        c_b <= ev_busy ? 32'sd0 : aux_b;
    end

    Divider dv (
        .clk(clk), .start(d_start), .a(d_a), .b(d_b),
        .q(div_q), .valid(div_valid), .done(div_done), .busy(div_busy)
    );

    Cordic_Unit cor (
        .clk(clk), .start(c_start), .mode(c_mode), .deg(deg), .a(c_a), .b(c_b),
        .r0(cor_r0), .r1(cor_r1), .r2(cor_r2), .v0(cor_v0), .v1(cor_v1), .v2(cor_v2),
        .s30(cor_s30), .c30(cor_c30), .done(cor_done), .busy(cor_busy)
    );

    always @ (posedge clk) begin
        aux_done <= 0;
        if (aux_go) begin
            last_div <= (aux_op == 0);
            aux_div <= (aux_op == 0);
            aux_cor <= (aux_op != 0);
        end
        else if (aux_div && div_done) begin
            aux_div <= 0;
            aux_done <= 1;
        end
        else if (aux_cor && cor_done) begin
            aux_cor <= 0;
            aux_done <= 1;
        end
    end

    assign aux_r0 = last_div ? div_q : cor_r0;
    assign aux_v0 = last_div ? div_valid : cor_v0;
    assign aux_r1 = cor_r1;
    assign aux_r2 = cor_r2;
    assign aux_v1 = cor_v1;
    assign aux_v2 = cor_v2;

endmodule

`timescale 1ns / 1ps

// Q16.16 divide, q = a / b rounded to nearest. One quotient bit per clock (about 54 clocks).
// valid = 0 for b = 0 or a result outside the Q16.16 range.

module Divider (
    input clk,
    input start,
    input signed [31:0] a, b,
    output reg signed [31:0] q = 0,
    output reg valid = 0,
    output reg done = 0,
    output busy
);

    localparam IDLE = 0, LOAD = 1, RUN = 2, FIN = 3, FIN2 = 4;
    reg [2:0] state = IDLE;
    assign busy = (state != IDLE);

    reg signed [31:0] al = 0, bl = 0;
    reg neg = 0;
    reg [49:0] num = 0;          // |a| << 17
    reg [32:0] den = 0;          // |b|
    reg [33:0] rem = 0;
    reg [49:0] quo = 0;
    reg [5:0] i = 0;

    wire [33:0] trial = {rem[32:0], num[49]};
    reg [49:0] qr = 0;
    wire too_big = neg ? (qr > 50'h80000000) : (qr > 50'h7FFFFFFF);

    always @ (posedge clk) begin
        done <= 0;
        case (state)
            IDLE: if (start) begin
                al <= a;
                bl <= b;
                state <= LOAD;
            end

            LOAD: begin
                if (bl == 0) begin
                    q <= 0;
                    valid <= 0;
                    done <= 1;
                    state <= IDLE;
                end
                else begin
                    neg <= al[31] ^ bl[31];
                    num <= {17'd0, (al[31] ? -{al[31], al} : {al[31], al})} << 17;
                    den <= bl[31] ? -{bl[31], bl} : {bl[31], bl};
                    rem <= 0;
                    quo <= 0;
                    i <= 49;
                    state <= RUN;
                end
            end

            RUN: begin
                // shift the next numerator bit in at the bottom of rem, the quotient bit in at the bottom of quo
                num <= num << 1;
                if (trial >= {1'b0, den}) begin
                    rem <= trial - {1'b0, den};
                    quo <= {quo[48:0], 1'b1};
                end
                else begin
                    rem <= trial;
                    quo <= {quo[48:0], 1'b0};
                end
                if (i == 0) state <= FIN;
                i <= i - 1;
            end

            FIN: begin
                qr <= (quo + 1) >> 1;
                state <= FIN2;
            end

            FIN2: begin
                done <= 1;
                valid <= !too_big;
                q <= too_big ? 0 : (neg ? -qr[31:0] : qr[31:0]);
                state <= IDLE;
            end
        endcase
    end

endmodule

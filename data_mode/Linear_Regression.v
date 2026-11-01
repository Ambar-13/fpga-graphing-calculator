`timescale 1ns / 1ps

// Least-squares line through the data points: y = gradient * x + intercept (all Q16.16).
// Works with the means first, then sums of (x - mean_x)(y - mean_y) and (x - mean_x)^2,
// so the numbers stay small. The three divides go to the engine's shared divider.

module Linear_Regression (
    input clk,
    input start,
    output busy,
    output reg done = 0,

    input [5:0] count,
    output reg [4:0] idx = 0,           // point being read
    input signed [31:0] px,
    input signed [31:0] py,

    // shared divider: q = a / b
    output reg div_go = 0,
    output reg signed [31:0] div_a = 0,
    output reg signed [31:0] div_b = 0,
    input div_done,
    input signed [31:0] div_q,
    input div_ok,

    output reg signed [31:0] gradient = 0,
    output reg signed [31:0] intercept = 0,
    output reg ok = 0                   // 0 if there are under 2 points or they are in one column
);

    localparam IDLE = 0, SUM = 1, MX = 2, MXW = 3, MY = 4, MYW = 5, DEV = 6, DEVW = 7,
               FIT = 8, FITW = 9, CUT = 10, FIN = 11;

    reg [3:0] state = IDLE;
    assign busy = (state != IDLE);

    reg signed [47:0] sx = 0, sy = 0;           // sums of x and y
    reg signed [31:0] mx = 0, my = 0;           // means
    reg signed [63:0] sxy = 0, sxx = 0;         // sums of the products, Q32.32
    reg signed [63:0] pxy = 0, pxx = 0;         // products of the last point
    reg pend = 0;                               // pxy / pxx hold a point not added yet
    wire signed [31:0] dx = px - mx, dy = py - my;

    // scale both sums down together until they fit the divider; the ratio stays the same
    wire signed [63:0] sxy_s = sxy >>> 16, sxx_s = sxx >>> 16;
    reg [4:0] sh = 0;

    always @ (posedge clk) begin
        div_go <= 0;
        done <= 0;
        case (state)
            IDLE: if (start) begin
                sx <= 0; sy <= 0; sxy <= 0; sxx <= 0;
                idx <= 0;
                pend <= 0;
                ok <= 0;
                state <= (count < 2) ? FIN : SUM;
            end

            SUM: begin
                sx <= sx + px;
                sy <= sy + py;
                if (idx == count - 1) state <= MX;
                else idx <= idx + 1;
            end

            MX: begin
                div_go <= 1; div_a <= sx[31:0]; div_b <= {10'd0, count, 16'd0};
                state <= MXW;
            end
            MXW: if (div_done) begin mx <= div_q; state <= MY; end

            MY: begin
                div_go <= 1; div_a <= sy[31:0]; div_b <= {10'd0, count, 16'd0};
                state <= MYW;
            end
            MYW: if (div_done) begin my <= div_q; idx <= 0; state <= DEV; end

            // one point a clock: multiply, then add on the next clock
            DEV: begin
                pxy <= dx * dy;
                pxx <= dx * dx;
                pend <= 1;
                if (pend) begin sxy <= sxy + pxy; sxx <= sxx + pxx; end
                if (idx == count - 1) state <= DEVW;
                else idx <= idx + 1;
            end
            DEVW: begin
                sxy <= sxy + pxy;
                sxx <= sxx + pxx;
                sh <= 0;
                state <= FIT;
            end

            FIT: begin
                if (sxx == 0) state <= FIN;             // all points in one column
                else if (sxx_s > 64'sh7FFFFFFF || sxy_s > 64'sh7FFFFFFF || sxy_s < -64'sh80000000) begin
                    sxx <= sxx >>> 1;
                    sxy <= sxy >>> 1;
                end
                else begin
                    div_go <= 1; div_a <= sxy_s[31:0]; div_b <= sxx_s[31:0];
                    state <= FITW;
                end
            end
            FITW: if (div_done) begin
                gradient <= div_q;
                ok <= div_ok;
                state <= CUT;
            end

            CUT: begin
                pxy <= gradient * mx;                    // reused for gradient * mean_x
                state <= FIN;
                pend <= 0;
            end

            FIN: begin
                if (ok) intercept <= my - pxy[47:16];
                done <= 1;
                state <= IDLE;
            end
        endcase
    end

endmodule

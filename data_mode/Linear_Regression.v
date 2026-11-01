`timescale 1ns / 1ps

// Least-squares line through the data points: y = gradient * x + intercept (Q16.16).
// The points are screen positions (x 0-95, y 0-63), so the sums are exact whole numbers:
//   gradient  = (n Sxy - Sx Sy) / (n Sxx - Sx^2)
//   intercept = (Sxx Sy - Sx Sxy) / (n Sxx - Sx^2)
// The two divides go to the engine's shared divider.

module Linear_Regression (
    input clk,
    input start,
    output busy,
    output reg done = 0,

    input [5:0] count,
    output reg [4:0] idx = 0,           // point being read
    input [6:0] px,
    input [5:0] py,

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

    localparam IDLE = 0, SUM = 1, MUL = 2, DM = 3, DMW = 4, DC = 5, DCW = 6, FIN = 7;

    reg [2:0] state = IDLE;
    assign busy = (state != IDLE);

    reg [11:0] sx = 0;                  // up to 32 x 95
    reg [10:0] sy = 0;                  // up to 32 x 63
    reg [18:0] sxx = 0;
    reg [17:0] sxy = 0;

    // the six products, one a clock
    reg [2:0] k = 0;
    reg [18:0] ma;
    reg [17:0] mb;
    always @ (*) begin
        case (k)
            0: begin ma = count; mb = sxy; end
            1: begin ma = sx;    mb = sy;  end
            2: begin ma = sxx;   mb = count; end
            3: begin ma = sx;    mb = sx;  end
            4: begin ma = sxx;   mb = sy;  end
            default: begin ma = sx; mb = sxy; end
        endcase
    end
    reg [36:0] p [0:5];
    wire signed [31:0] num_m = $signed({1'b0, p[0][30:0]}) - $signed({1'b0, p[1][30:0]});
    wire signed [31:0] den = $signed({1'b0, p[2][30:0]}) - $signed({1'b0, p[3][30:0]});
    wire signed [31:0] num_c = $signed({1'b0, p[4][30:0]}) - $signed({1'b0, p[5][30:0]});

    always @ (posedge clk) begin
        div_go <= 0;
        done <= 0;
        case (state)
            IDLE: if (start) begin
                sx <= 0; sy <= 0; sxx <= 0; sxy <= 0;
                idx <= 0;
                ok <= 0;
                state <= (count < 2) ? FIN : SUM;
            end

            SUM: begin
                sx <= sx + px;
                sy <= sy + py;
                sxx <= sxx + px * px;
                sxy <= sxy + px * py;
                k <= 0;
                if (idx == count - 1) state <= MUL;
                else idx <= idx + 1;
            end

            MUL: begin
                p[k] <= ma * mb;
                k <= k + 1;
                if (k == 5) state <= DM;
            end

            DM: begin
                if (den <= 0) state <= FIN;             // all points in one column
                else begin
                    div_go <= 1; div_a <= num_m; div_b <= den;
                    state <= DMW;
                end
            end
            DMW: if (div_done) begin gradient <= div_q; ok <= div_ok; state <= DC; end

            DC: begin
                div_go <= 1; div_a <= num_c; div_b <= den;
                state <= DCW;
            end
            DCW: if (div_done) begin intercept <= div_q; ok <= ok && div_ok; state <= FIN; end

            FIN: begin
                done <= 1;
                state <= IDLE;
            end
        endcase
    end

endmodule

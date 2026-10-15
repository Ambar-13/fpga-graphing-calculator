`timescale 1ns / 1ps

// 3D graph test: xy = 2 on the OLED (JC), solid and shaded.
// btnL/btnR turn, btnU/btnD tilt, btnC resets the view.
// sw[0] slow spin, sw[1] zoom. 7-seg shows yaw and pitch in hex.

module My_Top_Module (
    input clk,
    input [15:0] sw,
    input btnC, btnU, btnL, btnR, btnD,
    output [15:0] led,
    output reg [6:0] seg = 7'b1111111,
    output dp,
    output reg [3:0] an = 4'b1111,
    output [7:0] JC
);

    // 60 Hz frame tick
    reg [20:0] tick_cnt = 0;
    reg tick = 0;
    always @ (posedge clk) begin
        tick <= (tick_cnt == 21'd1666666);
        tick_cnt <= (tick_cnt == 21'd1666666) ? 0 : tick_cnt + 1;
    end

    // view angles (256 steps per turn), updated once per frame
    localparam YAW0 = 8'd20, PITCH0 = 8'd40;
    reg [4:0] b_sync1 = 0, b_sync2 = 0;           // {C, U, D, L, R}
    always @ (posedge clk) begin
        b_sync1 <= {btnC, btnU, btnD, btnL, btnR};
        b_sync2 <= b_sync1;
    end

    reg [7:0] yaw = YAW0, pitch = PITCH0;
    reg half = 0;
    always @ (posedge clk) if (tick) begin
        half <= ~half;
        if (b_sync2[4]) begin
            yaw <= YAW0;
            pitch <= PITCH0;
        end
        else begin
            if (b_sync2[0])           yaw <= yaw + 1;
            else if (b_sync2[1])      yaw <= yaw - 1;
            else if (sw[0] && half)   yaw <= yaw + 1;
            if (b_sync2[3] && $signed(pitch) < 56)  pitch <= pitch + 1;
            if (b_sync2[2] && $signed(pitch) > -56) pitch <= pitch - 1;
        end
    end

    // renderer
    wire [12:0] pixel_index;
    wire [7:0] colour;
    wire busy;
    Renderer3D r3d (.clk(clk), .start(tick), .yaw(yaw), .pitch(pitch), .zoom(sw[1]),
                    .rd_addr(pixel_index), .rd_data(colour), .busy(busy));

    // palette + "xy = 2" label
    reg [15:0] palette [0:255];
    reg [7:0] font [0:639];
    initial begin
        $readmemh("palette.mem", palette);
        $readmemh("font.mem", font);
    end

    wire [6:0] x = pixel_index % 96;
    wire [5:0] y = pixel_index / 96;
    wire [6:0] tx = x - 7'd2;
    reg [7:0] ch;
    always @ (*) begin
        case (tx / 6)
            0: ch = "x";
            1: ch = "y";
            3: ch = "=";
            5: ch = "2";
            default: ch = " ";
        endcase
    end
    wire [2:0] col = tx % 6;
    wire [7:0] glyph = (col < 5) ? font[ch[6:0] * 5 + col] : 8'd0;
    wire text_on = (x >= 2) && (x < 38) && (y >= 2) && (y < 9) && glyph[y - 2];

    wire [15:0] oled_data = text_on ? 16'h0000 : palette[colour];      // black label on white

    // OLED, 6.25 MHz clock
    reg [2:0] cdiv = 0;
    (* clkbuf_inhibit *) reg clk6p25m = 0;   // only matters for the Mac build
    always @ (posedge clk) begin
        cdiv <= cdiv + 1;
        if (cdiv == 3'd7) clk6p25m <= ~clk6p25m;
    end

    // hold the OLED in reset for a moment at power-on
    // (Oled_Display has no start values; the Mac build needs this, Vivado doesn't)
    reg [7:0] por = 0;
    always @ (posedge clk6p25m) if (por != 8'hFF) por <= por + 1;

    Oled_Display oled (
        .clk(clk6p25m), .reset(por != 8'hFF),
        .frame_begin(), .sending_pixels(), .sample_pixel(),
        .pixel_index(pixel_index), .pixel_data(oled_data),
        .cs(JC[0]), .sdin(JC[1]), .sclk(JC[3]), .d_cn(JC[4]),
        .resn(JC[5]), .vccen(JC[6]), .pmoden(JC[7])
    );
    assign JC[2] = 1'b0;

    assign led = {15'd0, busy};

    // 7-seg: yaw (left two digits), pitch (right two)
    function [6:0] hex7(input [3:0] h);
        case (h)
            4'h0: hex7 = 7'b1000000; 4'h1: hex7 = 7'b1111001; 4'h2: hex7 = 7'b0100100;
            4'h3: hex7 = 7'b0110000; 4'h4: hex7 = 7'b0011001; 4'h5: hex7 = 7'b0010010;
            4'h6: hex7 = 7'b0000010; 4'h7: hex7 = 7'b1111000; 4'h8: hex7 = 7'b0000000;
            4'h9: hex7 = 7'b0010000; 4'hA: hex7 = 7'b0001000; 4'hB: hex7 = 7'b0000011;
            4'hC: hex7 = 7'b1000110; 4'hD: hex7 = 7'b0100001; 4'hE: hex7 = 7'b0000110;
            default: hex7 = 7'b0001110;
        endcase
    endfunction

    reg [17:0] refresh = 0;
    always @ (posedge clk) begin
        refresh <= refresh + 1;
        case (refresh[17:16])
            2'd0: begin an <= 4'b1110; seg <= hex7(pitch[3:0]); end
            2'd1: begin an <= 4'b1101; seg <= hex7(pitch[7:4]); end
            2'd2: begin an <= 4'b1011; seg <= hex7(yaw[3:0]);   end
            2'd3: begin an <= 4'b0111; seg <= hex7(yaw[7:4]);   end
        endcase
    end
    assign dp = 1;

endmodule

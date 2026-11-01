`timescale 1ns / 1ps

// Graph2D_Presets: demo functions for the preset key, as text
// preset 0: sin(x), 0.3x^2   preset 1: x^3-3x, tan(x), 1/x   preset 2: e^(-x^2), cos(x), x/2

module Graph2D_Presets (
    input [1:0] preset,
    input [1:0] slot,             // 0 = f1, 1 = f2, 2 = f3
    input [3:0] pos,              // Character number, from 0
    output reg [7:0] ch
    );

    always @ (*) begin
        ch = 0;
        case ({preset, slot})
            // Preset 0, f1 = sin(x)
            4'b00_00: case (pos) 0: ch = "s"; 1: ch = "i"; 2: ch = "n"; 3: ch = "(";
                                 4: ch = "x"; 5: ch = ")"; endcase
            // Preset 0, f2 = 0.3x^2
            4'b00_01: case (pos) 0: ch = "0"; 1: ch = "."; 2: ch = "3"; 3: ch = "x";
                                 4: ch = "^"; 5: ch = "2"; endcase
            // Preset 1, f1 = x^3-3x
            4'b01_00: case (pos) 0: ch = "x"; 1: ch = "^"; 2: ch = "3"; 3: ch = "-";
                                 4: ch = "3"; 5: ch = "x"; endcase
            // Preset 1, f2 = tan(x)
            4'b01_01: case (pos) 0: ch = "t"; 1: ch = "a"; 2: ch = "n"; 3: ch = "(";
                                 4: ch = "x"; 5: ch = ")"; endcase
            // Preset 1, f3 = 1/x
            4'b01_10: case (pos) 0: ch = "1"; 1: ch = "/"; 2: ch = "x"; endcase
            // Preset 2, f1 = e^(-x^2)
            4'b10_00: case (pos) 0: ch = "e"; 1: ch = "^"; 2: ch = "("; 3: ch = "-";
                                 4: ch = "x"; 5: ch = "^"; 6: ch = "2"; 7: ch = ")"; endcase
            // Preset 2, f2 = cos(x)
            4'b10_01: case (pos) 0: ch = "c"; 1: ch = "o"; 2: ch = "s"; 3: ch = "(";
                                 4: ch = "x"; 5: ch = ")"; endcase
            // Preset 2, f3 = x/2
            4'b10_10: case (pos) 0: ch = "x"; 1: ch = "/"; 2: ch = "2"; endcase
        endcase
    end

endmodule

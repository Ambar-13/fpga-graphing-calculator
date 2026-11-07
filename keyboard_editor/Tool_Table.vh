// toolbar page and choice to key code
function [7:0] tool(input [1:0] p, c);
    case ({p, c})
        0: tool = 8'h80;
        1: tool = 8'h81;
        2: tool = 8'h82;
        4: tool = 8'h89;
        5: tool = "^";
        6: tool = 8'h8A;
        8: tool = 8'h86;
        9: tool = 8'h87;
        10: tool = 8'h88;
        12: tool = 8'h83;
        13: tool = 8'h84;
        14: tool = 8'h85;
        default: tool = 8'h80;
    endcase
endfunction

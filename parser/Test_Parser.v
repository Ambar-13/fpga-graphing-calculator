
    `timescale 1ns / 1ps
    module Test_Parser();
        reg clk = 0;
        reg start = 1;

        reg [39:0] steps_list [64:0];
        wire [7:0] expression [64:0];
        wire [9:0] expression_char_addr;
        wire [9:0] step_addr;
        wire [39:0] step_q;
        wire [31:0] out;

        reg [6:0] index = 0;
        wire parser_busy;
        wire parser_valid;
        wire parser_done;

        wire ev_done;
        wire ev_valid;
        wire ev_busy;

        reg parserCompleted;
        always begin
        #10;
         clk = !clk;
         start = 0;
        end

        Parser p (.clk(clk), .start(start), .valid(parser_valid), .busy(parser_busy), .done(parser_done),
            .expression_char_d(expression[expression_char_addr]),
            .expression_char_addr(expression_char_addr),
            .step_q(step_q),
            .step_addr(step_addr) );

        Calc_Engine c(
            .clk(clk), .deg(),.ans(0),
             .ev_start(parser_done), .ev_slot(0), .ev_x(0), .ev_y(0), .ev_z(0),
            .ev_value(out),.ev_valid(ev_valid),.ev_done(ev_done),
            .pw_we(1), .pw_addr(step_addr),.pw_data(step_q),
            
            .rf_we(0),.rf_addr(0),.rf_wdata(0),
            .aux_start(0),.aux_op(0),.aux_a(0), .aux_b(0),

            .busy(ev_busy)
        );

        always @ (*) steps_list[step_addr] = step_q; 

        reg [6:0] i = 0;

        always @ (posedge clk) begin
            if (parser_done && i < 64)  begin
                $display("test : %h", steps_list[i]);
                i = i + 1;
            end

            if (parser_done && ev_done && i == 64)  begin
                $display("end %h", out);
                $finish();
            end
        end
        assign expression[0] = 8'd50;
assign expression[1] = 8'd42;
assign expression[2] = 8'd139;
assign expression[3] = 8'd42;
assign expression[4] = 8'd49;
assign expression[5] = 8'd50;
assign expression[6] = 8'd46;
assign expression[7] = 8'd53;
assign expression[8] = 8'd94;
assign expression[9] = 8'd50;
assign expression[10] = 8'h0;
assign expression[11] = 8'h0;
assign expression[12] = 8'h0;
assign expression[13] = 8'h0;
assign expression[14] = 8'h0;
assign expression[15] = 8'h0;
assign expression[16] = 8'h0;
assign expression[17] = 8'h0;
assign expression[18] = 8'h0;
assign expression[19] = 8'h0;
assign expression[20] = 8'h0;
assign expression[21] = 8'h0;
assign expression[22] = 8'h0;
assign expression[23] = 8'h0;
assign expression[24] = 8'h0;
assign expression[25] = 8'h0;
assign expression[26] = 8'h0;
assign expression[27] = 8'h0;
assign expression[28] = 8'h0;
assign expression[29] = 8'h0;
assign expression[30] = 8'h0;
assign expression[31] = 8'h0;
assign expression[32] = 8'h0;
assign expression[33] = 8'h0;
assign expression[34] = 8'h0;
assign expression[35] = 8'h0;
assign expression[36] = 8'h0;
assign expression[37] = 8'h0;
assign expression[38] = 8'h0;
assign expression[39] = 8'h0;
assign expression[40] = 8'h0;
assign expression[41] = 8'h0;
assign expression[42] = 8'h0;
assign expression[43] = 8'h0;
assign expression[44] = 8'h0;
assign expression[45] = 8'h0;
assign expression[46] = 8'h0;
assign expression[47] = 8'h0;
assign expression[48] = 8'h0;
assign expression[49] = 8'h0;
assign expression[50] = 8'h0;
assign expression[51] = 8'h0;
assign expression[52] = 8'h0;
assign expression[53] = 8'h0;
assign expression[54] = 8'h0;
assign expression[55] = 8'h0;
assign expression[56] = 8'h0;
assign expression[57] = 8'h0;
assign expression[58] = 8'h0;
assign expression[59] = 8'h0;
assign expression[60] = 8'h0;
assign expression[61] = 8'h0;
assign expression[62] = 8'h0;
assign expression[63] = 8'h0;
assign expression[64] = 8'h0;


    endmodule
    

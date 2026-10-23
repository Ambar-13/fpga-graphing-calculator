from make_charset_and_function_set import  get_char_code

char_names = {
 '(' : "left_parenthesis",
 ')' : "right_parenthesis",
 '+' : "plus",
 '-' : 'minus',
 '*' : 'mul',
 '/' : 'div',
 '^' : 'carat',
 '.':"point",
 }

functions = 'sin cos tan sinh cosh tanh ln log exp sqrt abs'.split(' ')

def main():
    exp = input("");
    for fn in functions:
        exp = exp.replace(fn + '(', ' ' + fn +' ')
    for char in char_names.keys():
        exp = exp.replace(char, ' ' + char_names[char] +' ')
    split_num_exp = []
    for item in exp.split(' '):
        if (item.isnumeric()) : split_num_exp.extend(item);
        elif item : split_num_exp.append(item);
    tokens = ["8'd" + str(get_char_code(item)) for item in split_num_exp ]
    while len(tokens) < 65 : tokens.append("8'h0")
    expression_assignment = [f'assign expression[{i}] = {tokens[i]};\n' for i in range(65)]
    print(f"""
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
        {''.join(expression_assignment)}

    endmodule
    """);


if __name__ == '__main__':
    main()
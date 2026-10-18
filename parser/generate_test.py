from make_charset_and_function_set import  characters

char_names = {
 '(' : "left_parenthesis",
 ')' : "right_parenthesis",
 '+' : "plus",
 '-' : 'minus',
 '*' : 'mult',
 '/' : 'div',
 '^' : 'carat',
 '.':"point",
 }

def main():
    exp = input();
    for char in char_names.keys():
        exp = exp.replace(char, ' ' + char_names[char] +' ')
    split_num_exp = []
    for item in exp.split(' '):
        if (item.isnumeric()) : split_num_exp.extend(item);
        elif item : split_num_exp.append(item);
    tokens = ["8'd" + str(characters.index(item)) for item in split_num_exp ]
    while len(tokens) < 65 : tokens.append("8'hff")
    print(f"""
    `timescale 1ns / 1ps
    module Test_Parser();
        reg clk;
        reg start = 1;

        wire [32:0] steps_list [65];
        reg [6:0] index = 0;
        wire busy;
        wire valid;
        wire done;


        always begin
        #10;
         clk = !clk;
         start = 0;
        end

        Parser p (.clk(clk), .start(start), .valid(valid), .busy(busy), .steps_list(steps_list), .done(done), .expression({'{' + str.join(',',tokens) +  '}'}));

        reg [6:0] i = 0;

        always @ (posedge clk) begin
            if (done)  begin
                $display("test : %h", steps_list[i]);
                i += 1;
            end

            if (i == 63)  begin
                $display("end %h %h %h %h", valid, busy, start, done);
                $finish();
            end
        end


    endmodule
    """);


if __name__ == '__main__':
    main()
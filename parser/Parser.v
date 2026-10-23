`timescale 1ns / 1ps

//parses an expression producing 'a steps list' with the shunting yard algorithm
// For now, the steps list is in RPN form, each item of the list is 33bits , {is_number, (number or identifier or operator)}



module Parser(
    input clk,
    input start,
    input [7:0] expression_char_d,
    output reg [9:0] expression_char_addr,    
    output reg [39:0] step_q,
    output reg [9:0] step_addr,
    output reg valid,
    output reg busy,
    output reg done

);

    `include "characterset.vh"
    `include "parsed_symbols.vh"
    
    parameter  MAX_EXPRESSION_LENGTH = 64;
    parameter MAX_SIGNED_NUMBER = 48'h7FFFFFFF;
    localparam MAX_DIVISOR = 48'hFFFFFFFFFFFF;
    

    initial valid = 1;
    initial busy = 0;
    initial done = 0;
    initial n_steps = 0;
    initial expression_char_addr = 0;

    reg [39:0] operators [MAX_EXPRESSION_LENGTH:0];

    reg [9:0] n_steps = 0;
    reg [5:0] n_operators = 0;
    reg [47:0] current_num = 0; //store as a 48 bit Q32.16 fixed point number preventing overflow
    reg [47:0] divide_digit_by = 1;
    reg after_decimal_point = 0;
    reg implicit_multiply_handled = 0;
    reg previous_start_state = 0;

    wire [7:0] char = expression_char_d;
    reg [7:0] prev = char_end;
    reg [9:0] prev_expression_char_addr = -1;
    wire [7:0] prev_opp = n_operators == 0 ? 0 : operators[n_operators - 1][39:32];

    reg part_of_number = 0;

    wire is_digit_or_point = char == char_point || (char_0 <= char && char <= char_9);

    wire is_function = char == char_cos  || char == char_tan || char == char_sin ||
     char == char_sinh || char == char_cosh || char == char_tanh ||
     char == char_abs || char == char_ln || char == char_log || char == char_sqrt || char == char_exp;

    wire is_var_or_const = char == char_x || char == char_y || char == char_a || char == char_b  ||
     char == char_c || char == char_d || char == char_pi ||char == char_e || char == char_i || char == char_ans;

    wire is_operator = char == char_plus || char == char_minus || char == char_mul || char == char_div ||
    char == char_carat;

    // 1 iff previous char is a digit or var or cont
    wire preceded_by_digit_var_or_const =  prev == char_point || (char_0 <= prev && prev <= char_9) ||
    prev == char_x || prev == char_y || prev == char_a || prev == char_b  ||
     prev == char_c || prev == char_d || prev == char_pi ||prev == char_e || prev == char_i || prev == char_ans;
    // 1 if the topmost value on operators has a higher precedence
    wire higher_precedence_operator_on_top = n_operators > 0 && prev_opp != sym_left_parenthesis &&(
        (char == char_mul || char == char_div || char == char_carat  ) 
        && prev_opp != sym_mul && prev_opp != sym_add && prev_opp != sym_sub && prev_opp != sym_div
       ||  (char == char_plus ||  char == char_minus  ) 
        && prev_opp != sym_add && prev_opp != sym_sub);
 
    wire implicit_multiply = !implicit_multiply_handled && (preceded_by_digit_var_or_const || prev == char_right_parenthesis) && (is_var_or_const || is_function || char == char_left_parenthesis);

    always @ (posedge clk) begin
        //update step_addr such that it has the value befroe n_steps is updated
        step_addr = n_steps;

        if (start ==  1 && previous_start_state == 0) begin
            //initialize everything
            expression_char_addr = 0;
            n_steps = 0;
            n_operators = 0;
            current_num = 0;
            divide_digit_by = 1;
            after_decimal_point = 0;
            previous_start_state = 1;
            valid = 1;
            busy = 1;
            done = 0;
            implicit_multiply_handled = 0;
            prev_expression_char_addr = -1;
         end
        else if (start ==  0 && previous_start_state == 1) begin
            previous_start_state = 0;
        end


        //handle implicit multiply 
        if (implicit_multiply) begin
                 if (n_operators > 0 && prev_opp  != sym_left_parenthesis && prev_opp  != sym_add && prev_opp  != sym_sub ) begin
                    //pop out any operator of higher precedence than *
                    n_operators = n_operators - 1;
                    step_q = operators[n_operators];
                    n_steps = n_steps + 1;
                end
            else begin
                    //push multiply
                    operators[n_operators] = {sym_mul, 32'h0};
                    n_operators = n_operators + 1;
                    implicit_multiply_handled = 1;
             end
        end

        else if (part_of_number && !is_digit_or_point) begin
                //push number
                part_of_number = 0;
                step_q = {sym_num, current_num > MAX_SIGNED_NUMBER ? MAX_SIGNED_NUMBER[31:0] : current_num[31:0]};
                //handle very large numbers
                if (current_num > MAX_SIGNED_NUMBER) valid = 0;
                n_steps = n_steps + 1;
                after_decimal_point = 0;
                current_num = 0;
                divide_digit_by = 1;
        end
        //push variables and constants
        else if (is_var_or_const) begin
            if (char == char_e)  step_q = {sym_num, 32'h0002b7e1};
            if (char == char_pi) step_q = {sym_num, 32'h0003243f};
            else step_q ={(
            char == char_a ? sym_a :
            char == char_b ? sym_b :
            char == char_c ? sym_c :
            char == char_d ? sym_d :
            char == char_x ? sym_x :
            char == char_y ? sym_y :
            char == char_t ? sym_t :
            char == char_ans ? sym_ans :
            sym_i ), 32'h0};

            n_steps = n_steps + 1;
            expression_char_addr = expression_char_addr + 1;
            implicit_multiply_handled = 0;
        end
        //numbers
        else if (is_digit_or_point) begin
            if (after_decimal_point) begin
                if (char == char_point) valid = 0;
                divide_digit_by = (divide_digit_by >= MAX_DIVISOR / 2) ? MAX_DIVISOR : divide_digit_by * 10;
            end
            if (char == char_point) after_decimal_point = 1;
            else if (current_num >= MAX_SIGNED_NUMBER) current_num = current_num;
            //handle digits after decimal point, ignoring digits that are too insignificant.
            else if (after_decimal_point) current_num =   current_num +  (divide_digit_by == MAX_DIVISOR ? 0 : ({40'h0, char - char_0} << 16 ) / divide_digit_by);
            else current_num = current_num > MAX_SIGNED_NUMBER ?  current_num  : current_num * 10 +  ({40'h0, char - char_0} << 16);
            part_of_number = 1;
            expression_char_addr = expression_char_addr + 1;
            implicit_multiply_handled = 0;
        end
    //functions
    else if (is_function) begin
            operators[n_operators] ={(
                char == char_tan ? sym_tan :
                char == char_cos? sym_cos :
                char == char_sin? sym_sin :
                char == char_tanh? sym_tanh :
                char == char_cosh? sym_cosh : 
                char == char_sinh? sym_sinh :
                char == char_exp? sym_exp :
                char == char_ln? sym_ln :
                char == char_sqrt? sym_sqrt :
                sym_abs ), 32'h0};

            n_operators = n_operators + 1;

            //push implicit left paranthesis
            operators[n_operators] = {sym_left_parenthesis, 32'h0};
            n_operators = n_operators + 1;

            expression_char_addr = expression_char_addr + 1;
    end 
    //unary +/-
    else if ((char == char_plus || char == char_minus) && !preceded_by_digit_var_or_const && (expression_char_addr == 0 || prev != char_right_parenthesis)) begin
            if (char == char_minus) begin
                operators[n_operators] = {sym_neg, 32'h0};
                n_operators = n_operators + 1;
            end
            $display("skipped plus %h %h\n", preceded_by_digit_var_or_const, prev);
            expression_char_addr = expression_char_addr + 1;
    end
//+-/*^
    else if (is_operator) begin
        if (higher_precedence_operator_on_top) begin
            //pop out operators of higher precedence
            n_operators = n_operators - 1;
            step_q = operators[n_operators];
            n_steps = n_steps + 1;
       end
        else begin
            operators[n_operators] = {(
            char == char_plus ? sym_add:
            char == char_minus ? sym_sub:
            char == char_div ? sym_div:
            char == char_mul ? sym_mul:
            sym_pow) , 32'h0};

            n_operators = n_operators + 1;
            expression_char_addr = expression_char_addr + 1;
        end
    end
    else if (char == char_left_parenthesis) begin
                    operators[n_operators] = {sym_left_parenthesis, 32'h0};
                    n_operators = n_operators + 1;
                    expression_char_addr = expression_char_addr + 1;
    end
    else if (char == char_right_parenthesis) begin
         if (n_operators > 0  && prev_opp != sym_left_parenthesis) begin 
            n_operators = n_operators - 1;
            step_q = operators[n_operators];
            n_steps = n_steps + 1;
            implicit_multiply_handled = 0;
        end
        else begin
            //invalid if no matching '('
            if (n_operators == 0) valid = 0;
            else begin
                n_operators = n_operators - 1;
            end
            expression_char_addr = expression_char_addr + 1;
        end
    end
    else if (char == char_end || expression_char_addr == MAX_EXPRESSION_LENGTH ) begin
        if (n_operators > 0 && prev_opp != sym_left_parenthesis) begin
                n_operators = n_operators - 1;
                step_q = operators[n_operators];
                n_steps = n_steps + 1;
        end
        //invalid if unmatched '('
        else begin
            if (prev_opp == sym_left_parenthesis || expression_char_addr == MAX_EXPRESSION_LENGTH) valid = 0;
                step_q = {sym_end, 32'h0};
            busy = 0;
            done =  1;
        end
    end
    $display("expression_char_addr : %h %h char %h steps %h , divide by  %h, currentNum %h", expression_char_addr, done, char,n_steps, divide_digit_by, current_num);
    
    //update prev only if char_addr changes
    if (prev_expression_char_addr != expression_char_addr) prev = expression_char_d;
    prev_expression_char_addr = expression_char_addr;
    end
endmodule
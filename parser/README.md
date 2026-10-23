# Parser

Parses an expression to give a steps list.

The expression character set is from ../calc/model/keys.py
The steps list format is from ../calc/model/steps.py



## Testing with Vivado
1. run generate_test.py in the terminal (with the terminal open in this directory) to generate Test_parser.v :

    `echo|set /p="2*pi*12.5^2" | python3 generate_test.py > Test_Parser.v`

2. In vivado, add the calc and parser directories with add design sources.

3. Then, increace simulation time in vivado, and set Test_parser as the top module for simulation

4. In the terminal run the test with
    
    `echo open_project ../FDP2026; launch_sim; close_sim | C:\AMDDesignTools\2025.2\Vivado\bin\vivado -mode tcl -source | python3 decode_test_results.py`


## interface

    Parser(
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

when expression_char_addr changes, the parser expects that expression_char_d = expression[expression_char_d], that is, the character at index expression_char_d of the expression.

when step_addr changes,  step_q = steps[step_addr]. 

The steps  are not stored in the parser and must be stored when step_addr changes

The parser updates expression_char_addr , the rest of the program must update expression_char_d accordingly.

changing start from 0 to 1 causes the parser to start.




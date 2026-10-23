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
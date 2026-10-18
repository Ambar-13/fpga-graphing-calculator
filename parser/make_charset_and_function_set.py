characters = ('0 1 2 3 4 5 6 7 8 9 point plus minus mult div carat left_parenthesis ' + 
'right_parenthesis comma sin cos tan sinh cosh tanh ln log exp sqrt abs pi e x y z t i a b c d') .split(' ')

symbols = 'add sub mult div pow sin cos tan sinh cosh tanh ln log exp sqrt abs negate pi e x y z t i a b c d  end left_parenthesis' .split(' ')

def main():
    with open('characterset.vh','w') as char_file:
        for i in range(len(characters)):
            char_file.write('localparam char_' + characters[i] + '=8\'d' +str( i) + ';\n');
        char_file.write('localparam char_end = 8\'d255;');
    with open('parsed_symbols.vh','w') as char_file:
        for i in range(len(symbols)):
            char_file.write('localparam sym_' + symbols[i] + '=32\'d' + str(i) + ';\n');
        

if __name__ == '__main__' :
        main()
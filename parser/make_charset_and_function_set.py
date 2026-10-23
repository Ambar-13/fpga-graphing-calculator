import sys   
sys.path.insert(0, "../calc/model/")
import keys, steps


characters = ('0 1 2 3 4 5 6 7 8 9 point plus minus mul div carat left_parenthesis ' + 
'right_parenthesis comma sin cos tan sinh cosh tanh ln log exp sqrt abs ans pi e x y z t i a b c d') .split(' ')


symbols = 'num add sub mul div pow sin cos tan sinh cosh tanh ln log exp sqrt abs neg x y z a b c d t i ans end left_parenthesis' .split(' ')

def main():
    with open('characterset.vh','w') as char_file:
        for name in characters:
            char_file.write('localparam char_' + name + '=8\'d' +str(get_char_code(name) ) + ';\n');
        char_file.write('localparam char_end = 8\'d0;');
    with open('parsed_symbols.vh','w') as char_file:
        table = get_symbol_table();
        for sym in symbols:
            char_file.write('localparam sym_' + sym + '=8\'d' + str(table[sym]) + ';\n')
    
def get_symbol_table():
    table = {};
    extra_symbols_codes = set()
    for sym in symbols:
        if sym.upper() in steps.OPS:
            code = steps.OPS[sym.upper()]
        else:
            code = 0xff
            while code in extra_symbols_codes or (code in steps.OPS.values()):
                code -= 1
            extra_symbols_codes.add(code)
        table[sym] = code;
    return table


def get_char_code(char_name):
        chars_with_matching_name = '0123456789xyztiabcd'
        functions_and_const = 'sin cos tan sinh cosh tanh ln log exp sqrt abs ans pi e'.split(' ')
        others = {'point':'.', 'plus' : '+', 'minus' : '-', 'mul' : '*', 'div':'/', 'carat':'^', 'left_parenthesis' : '(',
        'right_parenthesis' : ')' , 'comma':','}
        if char_name in functions_and_const :
            for code in keys.FUNC :
                name,_ = keys.FUNC[code]
                if name == char_name:
                    return code
            raise ValueError("Function name not found, perhaps keys.FUNC was changed?")
        elif (char_name in chars_with_matching_name):
            return keys.to_tokens(char_name)[0]
        elif char_name in others:
            return keys.to_tokens(others[char_name])[0]
        else :raise ValueError("Unknown character name : "+char_name )

if __name__ == '__main__' :
        main() 
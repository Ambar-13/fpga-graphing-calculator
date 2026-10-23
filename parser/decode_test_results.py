from make_charset_and_function_set import get_symbol_table

def main():
    result = ""
    completed = False
    symbol_table = get_symbol_table();
    names_of_symbol_code = {}
    for name in symbol_table:
        names_of_symbol_code[symbol_table[name]] = name;
    while True:
        line = input().strip();
        if line[:3] == 'end': 
            out = int(line[4:].strip(), 16)
            print(result)
            print(out / 2**16)
            break
        if line[:7] == 'test : ' : 
            line = line[7:].strip()
            if ('x' in line) : continue
            code = int(line[:2], 16)
            num = int(line[2:], 16)
            if (names_of_symbol_code[code] == 'num'):
                result += ' ' + str(num / 2**16);
            else:
                 result += ' ' + names_of_symbol_code[code]
            
        


if __name__ == '__main__':
    main()
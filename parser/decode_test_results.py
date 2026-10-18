from make_charset_and_function_set import symbols

def main():
    result = ""
    completed = False
    while True:
        line = input().strip();
        if line[:3] == 'end': 
            print(line[4:])
            print(result)
            break
        if line[:7] == 'test : ' : 
            line = line[7:].strip()
            num = int(line[1:], 16)
            if line[0] == '1':
                result += str(num / 2**16) + ' '
            elif not completed:
                if (symbols[num] == 'end'): completed = True
                result += symbols[num] + ' '
            

        


if __name__ == '__main__':
    main()
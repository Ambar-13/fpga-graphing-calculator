# step format and a parser from text to steps
# a step is {op, value} and a slot holds 64

# op codes, same as the Evaluator
OPS = {
    'END': 0x00, 'NUM': 0x01, 'X': 0x02, 'Y': 0x03, 'Z': 0x04, 'ANS': 0x05,
    'LDR': 0x06, 'STR': 0x07,
    'ADD': 0x10, 'SUB': 0x11, 'MUL': 0x12, 'DIV': 0x13, 'POW': 0x14,
    'NEG': 0x15, 'EQ': 0x16,
    'SIN': 0x20, 'COS': 0x21, 'TAN': 0x22, 'SINH': 0x23, 'COSH': 0x24,
    'TANH': 0x25, 'LN': 0x26, 'LOG': 0x27, 'EXP': 0x28, 'SQRT': 0x29, 'ABS': 0x2A,
}
NAMES = {v: k for k, v in OPS.items()}
FUNCS = ['sinh', 'cosh', 'tanh', 'sin', 'cos', 'tan', 'ln', 'log', 'exp', 'sqrt', 'abs']
STACK = 8
SLOT_LEN = 64


# decimal text to Q16.16, rounded
def num(text):
    if '.' in text:
        a, b = text.split('.')
    else:
        a, b = text, ''
    v = int(a or '0') << 16
    if b:
        v += (int(b) * 65536 * 2 + 10 ** len(b)) // (2 * 10 ** len(b))
    return v


# split the text into numbers, names and signs
def tokens(text):
    out, i = [], 0
    t = text.replace(' ', '').lower()
    while i < len(t):
        c = t[i]
        if c.isdigit() or c == '.':
            j = i
            while j < len(t) and (t[j].isdigit() or t[j] == '.'):
                j += 1
            out.append(('num', t[i:j]))
            i = j
            continue
        for f in FUNCS:
            if t.startswith(f, i):
                out.append(('fn', f))
                i += len(f)
                break
        else:
            if t.startswith('pi', i):
                out.append(('num', 'pi'))
                i += 2
            elif t.startswith('ans', i):
                out.append(('var', 'ans'))
                i += 3
            # r0 to r63 are the engine registers
            elif t.startswith('r', i) and i + 1 < len(t) and t[i + 1].isdigit():
                j = i + 1
                while j < len(t) and t[j].isdigit():
                    j += 1
                out.append(('reg', int(t[i + 1:j])))
                i = j
            elif c in 'xyz':
                out.append(('var', c))
                i += 1
            elif c == 'e':
                out.append(('num', 'e'))
                i += 1
            elif c in '+-*/^()=':
                out.append(('op', c))
                i += 1
            else:
                raise ValueError('bad character ' + c)
    return out


# operator strength
PREC = {'=': 0, '+': 1, '-': 1, '*': 2, '/': 2, 'neg': 3, '^': 4}
OPNAME = {'+': 'ADD', '-': 'SUB', '*': 'MUL', '/': 'DIV', '^': 'POW', 'neg': 'NEG', '=': 'EQ'}


# text to a step list ending in END, shunting-yard
def parse(text):
    toks = tokens(text)
    # put in the * for 2x and 2sin(x)
    fixed = []
    for k, tok in enumerate(toks):
        if fixed:
            p = fixed[-1]
            left = p[0] in ('num', 'var', 'reg') or p == ('op', ')')
            right = tok[0] in ('num', 'var', 'reg', 'fn') or tok == ('op', '(')
            if left and right:
                fixed.append(('op', '*'))
        fixed.append(tok)
    out, st = [], []
    prev = None
    for tok in fixed:
        kind, v = tok
        if kind == 'num':
            if v == 'pi':
                out.append(('NUM', 205887))
            elif v == 'e':
                out.append(('NUM', 178145))
            else:
                out.append(('NUM', num(v)))
        elif kind == 'var':
            out.append((v.upper(), 0))
        elif kind == 'reg':
            out.append(('LDR', v))
        elif kind == 'fn':
            st.append(('fn', v))
        elif v == '(':
            st.append(('op', '('))
        # close back to the bracket, then its function
        elif v == ')':
            while st and st[-1] != ('op', '('):
                out.append(_pop(st))
            if not st:
                raise ValueError('unmatched )')
            st.pop()
            if st and st[-1][0] == 'fn':
                out.append((st.pop()[1].upper(), 0))
        else:
            o = v
            unary = o == '-' and (prev is None or prev in (('op', '('), ('op', '='))
                                  or (prev[0] == 'op' and prev[1] in '+-*/^'))
            if unary:
                st.append(('op', 'neg'))     # nothing to pop yet
                prev = tok
                continue
            elif o == '+' and (prev is None or prev == ('op', '(')):
                prev = tok
                continue
            while st and st[-1][0] == 'op' and st[-1][1] != '(':
                top = st[-1][1]
                if (PREC[top] > PREC[o]) or (PREC[top] == PREC[o] and o not in ('^', 'neg')):
                    out.append(_pop(st))
                else:
                    break
            st.append(('op', o))
        prev = tok
    while st:
        if st[-1] == ('op', '('):
            raise ValueError('unmatched (')
        out.append(_pop(st))
    out.append(('END', 0))
    return out


def _pop(st):
    kind, v = st.pop()
    if kind == 'fn':
        return (v.upper(), 0)
    return (OPNAME[v], 0)


# one step as a 40-bit number
def word(step):
    op, v = step
    return (OPS[op] << 32) | (v & 0xFFFFFFFF)

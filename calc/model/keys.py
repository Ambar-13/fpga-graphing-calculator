# Key codes (keyboard -> Expression_Buffer), how each token is shown, and the slot names.
# A function key is one token and already includes its "(".

import font

LEFT, RIGHT, DEL, CLEAR, ENTER = 0x01, 0x02, 0x08, 0x0C, 0x0D

FUNC = {  # token: (name in formulas, text on screen)
    0x80: ('sin', 'sin('), 0x81: ('cos', 'cos('), 0x82: ('tan', 'tan('),
    0x83: ('sinh', 'sinh('), 0x84: ('cosh', 'cosh('), 0x85: ('tanh', 'tanh('),
    0x86: ('ln', 'ln('), 0x87: ('log', 'log('), 0x88: ('exp', 'e^('),
    0x89: ('sqrt', chr(font.ROOT) + '('), 0x8A: ('abs', 'abs('),
    0x8B: ('pi', chr(font.PI)), 0x8C: ('e', 'e'), 0x8D: ('ans', 'ans'),
}
CHARS = '0123456789.+-*/^(),=xyztiabcd'
NSLOTS = 16
SLOT_LEN = 32
NAMES = ['f1=', 'f2=', 'f3=', 's1:', 's2:', 's3:', 's4:', 'z1=', 'z2='] + ['  :'] * 7


def shown(tok):
    """text a token shows on screen (font codes)"""
    if tok in FUNC:
        return FUNC[tok][1]
    c = chr(tok)
    if c == '*':
        return chr(font.TIMES)
    if c == '/':
        return chr(font.DIVIDE)
    return c


def to_tokens(text):
    """formula text to key codes, longest function name first"""
    out, i = [], 0
    t = text.replace(' ', '')
    names = sorted(((n, k) for k, (n, _) in FUNC.items()), key=lambda p: -len(p[0]))
    while i < len(t):
        for n, k in names:
            if t.startswith(n, i) and (k >= 0x8B or t[i + len(n): i + len(n) + 1] == '('):
                out.append(k)
                i += len(n) + (1 if k < 0x8B else 0)
                break
        else:
            if t[i] not in CHARS:
                raise ValueError('no key for ' + t[i])
            out.append(ord(t[i]))
            i += 1
    return out


def to_text(toks):
    """key codes back to formula text the reference parser reads"""
    return ''.join(FUNC[k][0] + ('(' if k < 0x8B else '') if k in FUNC else chr(k) for k in toks)


# PRESET key: id -> [(slot, formula)].
PRESETS = {
    0: [(0, 'sin(x)'), (1, '0.3x^2'), (2, '')],                     # 2D
    1: [(3, 'x^2+y^2+z^2=9'), (4, 'x+y+z=2')],                      # 3D: a sphere and a plane
    2: [(0, 'x^3-3x'), (1, 'tan(x)'), (2, '1/x')],                  # 2D
    3: [(0, 'e^(-x^2)'), (1, 'cos(x)'), (2, 'x/2')],                # 2D
}

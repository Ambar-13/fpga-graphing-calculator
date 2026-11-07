# built-in programs for the 3D mode, slots 8-15
# each line is one register and its formula

import steps as st

PROGS = {
    # 8 unit vector of x, y, z
    8: [('r3', 'sqrt(x*x+y*y+z*z)'), ('r0', 'x/r3'), ('r1', 'y/r3'), ('r2', 'z/r3')],
    # 9 scale a plane so its normal has length 1
    9: [('r3', 'sqrt(r28*r28+r29*r29+r30*r30)'), ('r28', 'r28/r3'), ('r29', 'r29/r3'),
        ('r30', 'r30/r3'), ('r31', 'r31/r3')],
    # 10 roots of a quadratic, then solve a plane
    10: [('r48', 'sqrt(y*y-4*x*z)'), ('r49', '(r48-y)/(2*x)'), ('r50', '(0-y-r48)/(2*x)'),
         ('r51', '(0-y)/(2*x)'), ('r3', '(r31-r28*x-r29*y)/r30')],
    # 11 two planes, cross and dot product
    11: [('r12', 'r5*r10-r6*r9'), ('r13', 'r6*r8-r4*r10'), ('r14', 'r4*r9-r5*r8'),
         ('r15', 'r12*r12+r13*r13+r14*r14'), ('r16', 'r4*r8+r5*r9+r6*r10')],
    # 12 and 13 point on their line and its direction
    12: [('r17', '(r7*(r9*r14-r10*r13)+r11*(r13*r6-r14*r5))/r15'),
         ('r18', '(r7*(r10*r12-r8*r14)+r11*(r14*r4-r12*r6))/r15')],
    13: [('r19', '(r7*(r8*r13-r9*r12)+r11*(r12*r5-r13*r4))/r15'),
         ('r23', 'sqrt(r15)'), ('r20', 'r12/r23'), ('r21', 'r13/r23'), ('r22', 'r14/r23')],
    # 14 three planes, det and x of the point
    14: [('r12', 'r9*r26-r10*r25'), ('r13', 'r10*r24-r8*r26'), ('r14', 'r8*r25-r9*r24'),
         ('r15', 'r4*r12+r5*r13+r6*r14'),
         ('r17', '(r7*r12+r11*(r25*r6-r26*r5)+r27*(r5*r10-r6*r9))/r15')],
    # 15 y and z of that point
    15: [('r18', '(r7*r13+r11*(r26*r4-r24*r6)+r27*(r6*r8-r4*r10))/r15'),
         ('r19', '(r7*r14+r11*(r24*r5-r25*r4)+r27*(r4*r9-r5*r8))/r15')],
}


# one program to steps, each line ends in a store
def compile_prog(lines):
    out = []
    for dest, expr in lines:
        out += st.parse(expr)[:-1]
        out.append(('STR', int(dest[1:])))
    out += [('LDR', int(lines[-1][0][1:])), ('END', 0)]
    assert len(out) <= st.SLOT_LEN, (lines, len(out))
    return out


def compiled():
    return {slot: compile_prog(lines) for slot, lines in PROGS.items()}


# all 16 slots, empty ones as zeros
def write(path):
    progs = compiled()
    with open(path, 'w') as f:
        for slot in range(16):
            words = [st.word(s) for s in progs.get(slot, [])]
            words += [0] * (st.SLOT_LEN - len(words))
            f.writelines(f"{w:010x}\n" for w in words)


if __name__ == '__main__':
    for k, p in compiled().items():
        print(k, len(p), 'steps')

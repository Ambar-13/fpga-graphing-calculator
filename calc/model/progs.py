# Built-in step lists for slots 8-15 (used by the 3D mode), written as register assignments,
# and slot 7: the surface the 3D menu preview shows.
# Registers: r0-r3 normalise, r4-r11 two planes, r12-r23 results, r24-r27 third plane,
# r28-r31 one plane for normalise / solve, r48-r51 the roots of a quadratic.

import steps as st

PROGS = {
    # 8: unit vector of (x, y, z) into r0-r2
    8: [('r3', 'sqrt(x*x+y*y+z*z)'), ('r0', 'x/r3'), ('r1', 'y/r3'), ('r2', 'z/r3')],
    # 9: plane r28 x + r29 y + r30 z = r31, scaled so (r28, r29, r30) has length 1
    9: [('r3', 'sqrt(r28*r28+r29*r29+r30*r30)'), ('r28', 'r28/r3'), ('r29', 'r29/r3'),
        ('r30', 'r30/r3'), ('r31', 'r31/r3')],
    # 10: a x^2 + b x + c = 0 with (a, b, c) = (x, y, z): the two roots (r49, r50) and the middle
    # (r51, where they meet); then solve r28 x + r29 y + r30 s = r31 for s (the program's result)
    10: [('r48', 'sqrt(y*y-4*x*z)'), ('r49', '(r48-y)/(2*x)'), ('r50', '(0-y-r48)/(2*x)'),
         ('r51', '(0-y)/(2*x)'), ('r3', '(r31-r28*x-r29*y)/r30')],
    # 11: two planes (r4-r7, r8-r11): u = n1 x n2 (r12-r14), |u|^2 (r15), n1.n2 (r16)
    11: [('r12', 'r5*r10-r6*r9'), ('r13', 'r6*r8-r4*r10'), ('r14', 'r4*r9-r5*r8'),
         ('r15', 'r12*r12+r13*r13+r14*r14'), ('r16', 'r4*r8+r5*r9+r6*r10')],
    # 12: point on their line nearest the origin (r17-r19) and the unit direction (r20-r22)
    12: [('r17', '(r7*(r9*r14-r10*r13)+r11*(r13*r6-r14*r5))/r15'),
         ('r18', '(r7*(r10*r12-r8*r14)+r11*(r14*r4-r12*r6))/r15')],
    13: [('r19', '(r7*(r8*r13-r9*r12)+r11*(r12*r5-r13*r4))/r15'),
         ('r23', 'sqrt(r15)'), ('r20', 'r12/r23'), ('r21', 'r13/r23'), ('r22', 'r14/r23')],
    # 14: three planes (r4-r7, r8-r11, r24-r27): n2 x n3 (r12-r14), det (r15), x of the point (r17)
    14: [('r12', 'r9*r26-r10*r25'), ('r13', 'r10*r24-r8*r26'), ('r14', 'r8*r25-r9*r24'),
         ('r15', 'r4*r12+r5*r13+r6*r14'),
         ('r17', '(r7*r12+r11*(r25*r6-r26*r5)+r27*(r5*r10-r6*r9))/r15')],
    # 15: y and z of the point (r18, r19)
    15: [('r18', '(r7*r13+r11*(r26*r4-r24*r6)+r27*(r6*r8-r4*r10))/r15'),
         ('r19', '(r7*r14+r11*(r24*r5-r25*r4)+r27*(r4*r9-r5*r8))/r15')],
}


def compile_prog(lines):
    out = []
    for dest, expr in lines:
        out += st.parse(expr)[:-1]
        out.append(('STR', int(dest[1:])))
    out += [('LDR', int(lines[-1][0][1:])), ('END', 0)]
    assert len(out) <= st.SLOT_LEN, (lines, len(out))
    return out


PREVIEW = 'sin(x)cos(y)'


def compiled():
    progs = {slot: compile_prog(lines) for slot, lines in PROGS.items()}
    progs[7] = st.parse(PREVIEW)
    return progs


# in the step memory from power-up, so the graph board shows something without the keyboard board
DEMO = {0: 'sin(x)', 1: '0.3x^2', 3: 'x^2+y^2+z^2=9', 4: 'x+y+z=2'}


def write(path):
    progs = compiled()
    progs.update({slot: st.parse(text) for slot, text in DEMO.items()})
    with open(path, 'w') as f:
        for slot in range(16):
            words = [st.word(s) for s in progs.get(slot, [])]
            words += [0] * (st.SLOT_LEN - len(words))
            f.writelines(f"{w:010x}\n" for w in words)


if __name__ == '__main__':
    for k, p in compiled().items():
        print(k, len(p), 'steps')

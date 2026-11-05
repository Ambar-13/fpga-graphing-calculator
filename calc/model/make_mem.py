# Writes the data files the Verilog loads: font, presets, sine table, colours, built-in programs.
#   python3 model/make_mem.py          (run from calc/)
import math, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import font, progs

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')


def palette():
    def rgb565(r, g, b):
        return (min(r, 255) >> 3) << 11 | (min(g, 255) >> 2) << 5 | (min(b, 255) >> 3)
    bases = {0: (200, 205, 230), 1: (70, 160, 255), 2: (255, 140, 50), 3: (230, 50, 50),
             4: (40, 170, 60), 5: (40, 90, 230), 6: (150, 80, 220), 7: (30, 170, 170),
             8: (240, 200, 40), 9: (230, 70, 190), 10: (180, 215, 250), 15: (255, 255, 255)}
    pal = []
    for hue in range(16):
        base = bases.get(hue, (255, 255, 255))
        for s in range(16):
            pal.append(rgb565(*(c * s // 15 for c in base)))
    pal[0] = 0
    return pal


def write_all():
    font.write(os.path.join(HERE, 'font.mem'))
    with open(os.path.join(HERE, 'sine.mem'), 'w') as f:
        f.writelines(f"{int(round(16384 * math.sin(2 * math.pi * i / 256))) & 0xFFFF:04x}\n" for i in range(256))
    with open(os.path.join(HERE, 'palette.mem'), 'w') as f:
        f.writelines(f"{v:04x}\n" for v in palette())
    progs.write(os.path.join(HERE, 'steps.mem'))


if __name__ == '__main__':
    write_all()
    print('font.mem, presets.mem, sine.mem, palette.mem, steps.mem written')

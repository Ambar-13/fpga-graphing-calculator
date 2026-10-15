# Scene data for the 3D test (xy = 2) and a Python model of Renderer3D.
#
#   python3 make_scene.py                 write the .mem files
#   python3 make_scene.py --png out.png   also save the start view
#   python3 make_scene.py --check dump    compare a frame from tb_renderer.v
#
# The model uses the same integer maths as the Verilog, so frames must match
# pixel for pixel.

import argparse
import math
import os
import struct
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
W, H = 96, 64
CX, CY = 48, 34
SCALE = (998, 1497)          # 3.9 and 5.85 pixels per unit, x256
LIGHT = (-10240, -8533, 10240)   # light direction in view space, Q1.14 (about -0.62, -0.52, 0.62)
GRID_COL = 0x0A              # grey, shade 10
BG_COL = 0xFF                # white
AXIS_SHADE = 12
TIP = 6.8                    # where the axis letters go


def q88(v):
    return int(round(v * 256))


def q14(v):
    return int(round(v * 16384))


# ---------------------------------------------------------------- scene

def surface_quads():
    """xy = 2 inside the box: 15 strips per branch, 2 rows (z -5..0, 0..5)."""
    k, umax, n = math.sqrt(2), math.log(5 / math.sqrt(2)), 16
    branch = [(k * math.exp(-umax + 2 * umax * i / (n - 1)),
               k * math.exp(umax - 2 * umax * i / (n - 1))) for i in range(n)]
    quads = []
    for sign, hue in ((1, 1), (-1, 2)):
        pts = [(sign * x, sign * y) for x, y in branch]
        for i in range(n - 1):
            (xa, ya), (xb, yb) = pts[i], pts[i + 1]
            mx, my = (xa + xb) / 2, (ya + yb) / 2
            ln = math.hypot(mx, my)
            normal = (q14(my / ln), q14(mx / ln), 0)
            for row, (z0, z1) in enumerate(((-5, 0), (0, 5))):
                corners = [(xa, ya, z0), (xb, yb, z0), (xb, yb, z1), (xa, ya, z1)]
                quads.append(([tuple(q88(v) for v in c) for c in corners], normal, hue, row == 1, False))
    # axes through the origin, -6..6, 4 pieces each so they sort with the walls
    for axis, hue in ((0, 3), (1, 4), (2, 5)):
        for a in (-6, -3, 0, 3):
            p0, p1 = [0, 0, 0], [0, 0, 0]
            p0[axis], p1[axis] = a, a + 3
            ends = [tuple(q88(v) for v in p0), tuple(q88(v) for v in p1)]
            quads.append((ends + ends[::-1], (0, 0, 0), hue, False, True))
    return quads


def grid_lines():
    out = []
    for g in (-5, -2.5, 0, 2.5, 5):
        out.append(((q88(g), q88(-5), q88(-5)), (q88(g), q88(5), q88(-5))))
        out.append(((q88(-5), q88(g), q88(-5)), (q88(5), q88(g), q88(-5))))
    return out


def sine_table():
    return [int(round(16384 * math.sin(2 * math.pi * i / 256))) for i in range(256)]


def rgb565(r, g, b):
    return (min(r, 255) >> 3) << 11 | (min(g, 255) >> 2) << 5 | (min(b, 255) >> 3)


def palette():
    bases = {0: (200, 205, 230), 1: (70, 160, 255), 2: (255, 140, 50),
             3: (230, 50, 50), 4: (40, 170, 60), 5: (40, 90, 230), 15: (255, 255, 255)}
    pal = []
    for hue in range(16):
        base = bases.get(hue, (255, 255, 255))
        for s in range(16):
            pal.append(rgb565(*(c * s // 15 for c in base)))
    pal[0] = 0
    return pal


FONT = {"x": (0x44, 0x28, 0x10, 0x28, 0x44), "y": (0x0C, 0x50, 0x50, 0x50, 0x3C),
        "=": (0x14, 0x14, 0x14, 0x14, 0x14), "2": (0x42, 0x61, 0x51, 0x49, 0x46)}


def hexw(v, bits):
    return f"{v & ((1 << bits) - 1):0{bits // 4}x}"


def write_files():
    quads, lines = surface_quads(), grid_lines()
    with open(os.path.join(HERE, "quads.mem"), "w") as f:
        for corners, normal, hue, top, is_line in quads:
            f.write("".join(hexw(v, 16) for c in corners for v in c)
                    + "".join(hexw(v, 16) for v in normal) + f"{hue:x}{int(top) + 2 * int(is_line):x}\n")
    with open(os.path.join(HERE, "lines.mem"), "w") as f:
        for a, b in lines:
            f.write("".join(hexw(v, 16) for v in a + b) + f"{GRID_COL:02x}\n")
    for name, values, bits in (("sine.mem", sine_table(), 16), ("palette.mem", palette(), 16)):
        with open(os.path.join(HERE, name), "w") as f:
            f.writelines(hexw(v, bits) + "\n" for v in values)
    with open(os.path.join(HERE, "font.mem"), "w") as f:
        for code in range(128):
            f.writelines(f"{c:02x}\n" for c in FONT.get(chr(code), (0,) * 5))
    with open(os.path.join(HERE, "scene_size.vh"), "w") as f:
        f.write(f"localparam NQUADS = {len(quads)};\nlocalparam NLINES = {len(lines)};\n")
    print(f"{len(quads)} quads, {len(lines)} grid lines")


# ---------------------------------------------------------------- model of Renderer3D

def rotate(p, yaw, pitch):
    sin = sine_table()
    x, y, z = p
    c, s = sin[(yaw + 64) & 255], sin[yaw & 255]
    cp, sp = sin[(pitch + 64) & 255], sin[pitch & 255]
    x1 = (x * c - y * s) >> 14
    y1 = (x * s + y * c) >> 14
    y2 = (y1 * cp - z * sp) >> 14
    z2 = (y1 * sp + z * cp) >> 14
    return x1, y2, z2


def project(p, yaw, pitch, zoom):
    x1, y2, z2 = rotate(p, yaw, pitch)
    s = SCALE[zoom]
    return CX + ((x1 * s) >> 16), CY - ((z2 * s) >> 16), y2


def line(fb, a, b, col):
    x0, y0 = a
    x1, y1 = b
    dx, dy = abs(x1 - x0), -abs(y1 - y0)
    sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
    err = dx + dy
    while True:
        if 0 <= x0 < W and 0 <= y0 < H:
            fb[y0 * W + x0] = col
        if x0 == x1 and y0 == y1:
            return
        e2 = 2 * err
        if e2 >= dy:
            err += dy
            x0 += sx
        if e2 <= dx:
            err += dx
            y0 += sy


def fill(fb, pts, col):
    xs, ys = [p[0] for p in pts], [p[1] for p in pts]
    x0, x1 = max(min(xs), 0), min(max(xs), W - 1)
    y0, y1 = max(min(ys), 0), min(max(ys), H - 1)
    for y in range(y0, y1 + 1):
        for x in range(x0, x1 + 1):
            e = [(x - pts[i][0]) * (pts[(i + 1) % 4][1] - pts[i][1])
                 - (y - pts[i][1]) * (pts[(i + 1) % 4][0] - pts[i][0]) for i in range(4)]
            if all(v >= 0 for v in e) or all(v <= 0 for v in e):
                fb[y * W + x] = col


def shade_of(normal, yaw, pitch):
    nx, ny, nz = rotate(normal, yaw, pitch)
    d = abs((nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2]) >> 14)
    return min(4 + ((d * 12) >> 14), 15)


def draw_grid(fb, yaw, pitch, zoom):
    for a, b in grid_lines():
        line(fb, project(a, yaw, pitch, zoom)[:2], project(b, yaw, pitch, zoom)[:2], GRID_COL)


def draw(yaw, pitch, zoom=0):
    fb = [BG_COL] * (W * H)
    below = pitch >= 128              # negative pitch: looking from under the floor
    if not below:
        draw_grid(fb, yaw, pitch, zoom)
    prep = []
    for corners, normal, hue, top, is_line in surface_quads():
        pr = [project(c, yaw, pitch, zoom) for c in corners]
        s = AXIS_SHADE if is_line else shade_of(normal, yaw, pitch)
        prep.append(([p[:2] for p in pr], sum(p[2] for p in pr), hue * 16 + s,
                      hue * 16 + min(s + 3, 15), top, is_line))
    done = [False] * len(prep)
    for _ in prep:
        best = None
        for i, q in enumerate(prep):                 # farthest first, ties go to the lower index
            if not done[i] and (best is None or q[1] > prep[best][1]):
                best = i
        done[best] = True
        pts, _, col, rim, top, is_line = prep[best]
        if is_line:
            line(fb, pts[0], pts[1], col)
            continue
        fill(fb, pts, col)
        if top:
            line(fb, pts[3], pts[2], rim)
    if below:
        draw_grid(fb, yaw, pitch, zoom)
    # axis letters at the positive tips, drawn last
    for axis, hue in ((0, 3), (1, 4), (2, 5)):
        tip = [0, 0, 0]
        tip[axis] = q88(TIP)
        cx, cy, _ = project(tuple(tip), yaw, pitch, zoom)
        for r, row in enumerate(GLYPHS[axis]):
            for c in range(5):
                x, y = cx - 2 + c, cy - 2 + r
                if row >> (4 - c) & 1 and 0 <= x < W and 0 <= y < H:
                    fb[y * W + x] = hue * 16 + AXIS_SHADE
    return fb


GLYPHS = (  # 5x5 letters x, y, z; bit 4 = left column
    (0b10001, 0b01010, 0b00100, 0b01010, 0b10001),
    (0b10001, 0b01010, 0b00100, 0b00100, 0b00100),
    (0b11111, 0b00010, 0b00100, 0b01000, 0b11111),
)


def save_png(fb, path, scale=6, label=False):
    pal = palette()
    img = list(fb)
    if label:
        for k, ch in enumerate("xy = 2"):
            for c, bits in enumerate(FONT.get(ch, (0,) * 5)):
                for r in range(7):
                    if bits >> r & 1:
                        img[(2 + r) * W + 2 + 6 * k + c] = 0
    rows = []
    for y in range(H):
        row = b"".join(bytes(((pal[v] >> 11) * 255 // 31, ((pal[v] >> 5) & 63) * 255 // 63,
                              (pal[v] & 31) * 255 // 31)) * scale for v in img[y * W:(y + 1) * W])
        rows += [b"\x00" + row] * scale
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W * scale, H * scale, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--png")
    ap.add_argument("--check")
    a = ap.parse_args()
    if a.check:
        with open(a.check) as f:
            yaw, pitch, zoom = map(int, f.readline().split())
            got = [int(v, 16) for v in f.read().split()]
        want = draw(yaw, pitch, zoom)
        bad = sum(g != w for g, w in zip(got, want)) + abs(len(got) - len(want))
        save_png(got, os.path.splitext(a.check)[0] + ".png")
        print(("PASS" if bad == 0 else "FAIL") + f": yaw {yaw} pitch {pitch} zoom {zoom}, {bad} pixels differ")
        return
    write_files()
    if a.png:
        save_png(draw(20, 40), a.png, label=True)


if __name__ == "__main__":
    main()

# fpga-graphing-calculator

![The calculator running on a Basys 3, with one small screen on each side](docs/board.jpg)

You type a formula on a USB keyboard and it draws the graph, in 2D or 3D, on a screen about the size of a stamp. There is no processor and no software running on it. The typing, the algebra, sin and cos, the shading and every pixel are done by circuits we described in Verilog, on one small FPGA (a Basys 3).

Four of us built it for EE2026 Digital Design at the National University of Singapore, in October and November 2026. It works on the real board and fills 98.91% of the chip's lookup tables, the small blocks all the logic is made from.

| Typing a formula | Two curves and where they cross | A sphere cut by a plane |
|---|---|---|
| ![The typing screen, part way through a formula](docs/typing.jpg) | ![cos(x)+cos(2x), 3-x and a ramp, with one crossing marked 1,2](docs/curves.jpg) | ![x^2+y^2+z^2=9 with x+y+z=1](docs/sphere.jpg) |

## what it can do, and who made it

It finds roots, crossings and tangents in 2D, and the line where two planes meet in 3D. Even `8+5` works: trace the line it draws and it reads y=13.

**The engine, the drawing unit and 3D: [Ambar](https://github.com/Ambar-13)**

- The engine runs a formula as a list of steps on a stack 8 deep, in degrees or radians. A divider and a CORDIC unit give sin, cos, exp, sinh, cosh, ln and square root, and tan, tanh, log and powers are built from those.
- The drawing unit makes the lines, text and shaded triangles for both modes. It draws each picture out of sight and then swaps it in, so you never see one half done.
- 3D holds up to four shapes and works out for itself whether each one is a plane, a surface or something like a sphere. You can turn, move and zoom, and zooming works the shape out again at the new size.
- Joining it all up: two screens in step, and a keyboard or a mouse on the same USB port.

**2D graphs: [Natarajan](https://github.com/anandsri122201-hue)**

- Up to three curves in three colours. `1/0` leaves a gap, and the two halves of `1/x` aren't joined by a false line.
- The axes, grid and numbers rescale in steps of 1, 2 and 5 over 15 zoom levels.
- Roots and crossings are found by looking for a change of sign, then halving the gap until it closes in. Each crossing is labelled with its x and y.
- Trace reads x and y along a curve. The tangent tool adds the slope, the tangent line and a dashed curve of the derivative.

**The parser and the mouse: [Nilana](https://github.com/Irobot-2000)**

- The parser turns what you typed into a program of up to 64 steps, using the shunting-yard method. It knows that `2^3^2` goes right to left, what `-x^2` means, and that `2sin(x)` is a multiplication.
- A mistake shows `Check formula` and draws nothing. In 2D it can also solve a straight line like `2x=3y+1`.
- The pointer is drawn on top of the graph and swaps colours while you hold a button.

**The keyboard and the equation editor: [Atharva](https://github.com/AtharvaShukla007)**

- It reads the keyboard's own key codes, including key releases, Num Lock, the arrows and function names typed letter by letter.
- Fractions and powers sit where they would on paper. Typing `/` wraps the number before it into a fraction, and long formulas scroll to keep the cursor in view.
- F1 to F7 pick one of seven slots. Each one remembers its formula and where your cursor was.

## build it

You need a Basys 3, two Pmod OLEDrgb screens, a USB keyboard and Vivado.

1. Open `FDP2026.xpr`. Every file is already in the project and the top is `My_Top_Module`.
2. Generate the bitstream.
3. With the board off, plug the typing screen into JA, the graph screen into JC and the keyboard into the USB port. Then program it.

## use it

Type `sin(x)` and press Enter. The curve appears on the other screen, and the arrow keys now move the graph. Press Esc to go back to the formula.

For 3D, put `sw[14]` up, press F4 and type `x^2+y^2+z^2=9`. That is the sphere above.

F1 to F3 hold three curves and F4 to F7 hold four shapes. If it can't read your formula it says `Check formula`. If it can read it but not draw it, it says `Cannot display`.

| Keys on the graph | 2D | 3D |
|---|---|---|
| Arrows | move | turn |
| `+` `-` | zoom | zoom |
| Enter | pick the next curve | reset the view |

| Switch | 2D | 3D |
|---|---|---|
| `sw[0]` | trace a curve | spin |
| `sw[1]` | roots | |
| `sw[2]` | crossings | where surfaces meet |
| `sw[3]` | tangent | arrows move along the floor |
| `sw[4]` | | up and down zoom |
| `sw[5]` | reset the view | show the range |
| `sw[6]` | clear the tools | |
| `sw[12]` | up and down zoom | |
| `sw[13]` | degrees | degrees |

For a mouse, swap it into the USB port and put `sw[10]` up. Dragging moves a 2D graph or turns a 3D one, and the wheel zooms.

## how it works

```
keyboard -> Equation_Editor -> Parser -> Calc_Engine <- Graph2D_Mode, Graph3D
                  |                                          |
            typing screen                               Draw_Unit -> Picture_Memory -> graph screen
```

The parser turns `x^2+1` into a short list of steps for a stack machine: push x, push 2, power, push 1, add. To draw a curve, the engine runs that list once for each column of the screen.

All numbers are 32 bits with 16 after the point. Each result also carries a flag that says whether it means anything, so `1/0` leaves a gap in the curve.

sin, cos, exp, ln and square root all come from one CORDIC unit, which finds them with only shifts and adds. tan, log and powers are built on those.

In 3D, the engine first works out what kind of shape you typed: a plane, a surface, or something like a sphere that needs a front and a back. It then samples the shape on a 13 by 13 grid, and the drawing unit fills it with triangles and a depth check, so near things hide far ones.

| Folder | What is in it |
|---|---|
| `calc/` | engine, CORDIC, divider, drawing unit, 3D mode |
| `graph2d/` | 2D mode |
| `parser/` | typed symbols to steps |
| `keyboard_editor/` | keyboard, equation editor, typing screen |
| `mouse_cursor/` | mouse |
| `FDP2026.srcs/` | the top module, the pin file and the drivers we were given |

## our favourite bug

We checked the engine and 3D mode in a simulator against a Python copy, and they matched bit for bit. Then we put a sphere on the real board and only one corner of it showed up.

The synthesis tool had dropped the sign bit in one multiply, so every negative position became huge. `Graph3D.v` now multiplies the sizes first and puts the sign back afterwards, and the whole sphere appears.

## making it fit

Our first full version needed 124% of the chip. Getting it down to 98.91% was half the fun.

One big saving came from 3D mode. It had eleven separate chains of adders to work out what kind of shape you typed, but it only needs that answer once per shape. Now one adder does all eleven sums in turn. That took 3D from 7,051 lookup tables to 5,648, and it costs 52 clock ticks, about a millionth of a second.

We also moved the widest adders into the chip's multiplier blocks, which had room to spare, and kept the tools we liked most. The maximum and minimum finder, the area under a curve and the line fit are in the history if you'd like to bring them back on a bigger board.

The main logic runs at 50 MHz, half the speed of the board's own clock.

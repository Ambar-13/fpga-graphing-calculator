# EE2026 Final Project: two-screen graphing calculator

A graphing calculator on the Basys 3 with two Pmod OLEDs and a PS/2 mouse. The left screen
shows what you type, the right screen shows the graph. Modes: 2D graphs, 3D graphs, data
(points and a best-fit line), and later complex numbers and arithmetic.

## Build it

1. Open `FDP2026.xpr` in Vivado. Every source and data file is already in the project; the top
   is `My_Top_Module`.
2. Generate Bitstream, then program the board.
3. Left OLED on JB, right OLED on JC, USB mouse in the USB port.

## Using it (until the menu and keyboard are in)

| Control | Does |
|---|---|
| `sw[15]` / `sw[14]` / neither | data mode / 3D / 2D |
| `sw[11]` | menu preview of the current mode |
| `sw[13]` | degrees instead of radians |
| btnC + btnU | next set of demo formulas (2D) |
| Mouse | one pointer across both screens (x 0-191) |

2D: buttons pan, `sw[12]` makes up/down zoom, btnC clicks at the trace. Flip `sw[0]` trace,
`sw[1]` roots and max/min, `sw[2]` crossings, `sw[3]` tangent, `sw[4]` integral (then click the two
limits), `sw[5]` reset view, `sw[6]` clear tools. Mouse: drag pans, wheel zooms, click picks a curve.

3D: buttons turn and tilt, btnC resets the view. Flip `sw[0]` spin, `sw[2]` where surfaces meet,
`sw[5]` the range box. `sw[3]` makes the buttons pan along the floor, `sw[4]` makes up/down zoom.
Mouse: left drag turns, right drag pans along the floor, wheel zooms.

Data: left click adds a point (up to 32), hold the right button over a point to remove it. The
least-squares line is drawn as soon as there are two points.

LEDs: `[15:14]` mode, `[10]` the last formula entered has an error, `[9:7]` f1-f3 in use,
`[6:2]` 2D tools on, `[1]` drawing, `[0]` 3D building. The 7-segment shows `2d`, `3d` or `dA`.

## How it fits together

```
keyboard -> Expression_Buffer -> Parser -> Calc_Engine (step memory, Evaluator, Divider, Cordic_Unit)
                 |                                  ^           ^
            Typed_Line (left OLED)                  |           | aux: divide / CORDIC
                                       Graph2D_Mode, Graph3D, Data_Mode
                                                    |
                                     Draw_Unit -> Picture_Memory (right OLED)
```

Only the mode on screen uses the engine and the drawing unit; the top switches modes only when
the old one is idle.

## Folders

| Folder | What |
|---|---|
| `calc/` | engine, divider, CORDIC, input buffer, typed line, drawing unit, picture memory, font, 3D mode |
| `parser/` | typed tokens to the engine's step list |
| `graph2d/` | 2D mode: sampling, roots, max/min, crossings, trace, tangent, Simpson's rule, drawing |
| `data_mode/` | data points and the least-squares line |
| `mouse_cursor/` | mouse across both screens and the cursor |
| `FDP2026.srcs/` | the top (`My_Top_Module.v`), the course's OLED and mouse drivers, the pin file |
| `calc/model/` | Python that makes the `.mem` files: `python3 calc/model/make_mem.py` |

## Numbers

Q16.16 everywhere: 32-bit signed, 16 bits after the point. Every result has a valid flag;
overflow, divide by zero, ln of a negative and so on give valid = 0, drawn as a gap.

## For whoever adds a part

**Key codes** (keyboard -> `Expression_Buffer`): ASCII for `0-9 . + - * / ^ ( ) , = x y z t i a b c d`;
`80`-`8D` for sin( cos( tan( sinh( cosh( tanh( ln( log( e^( sqrt( abs( pi e ans` (a function key is
one token and includes its `(`); `01` `02` `08` `0C` `0D` left, right, delete, clear, enter;
`A1`-`A4` 3D tools; `E0`-`E7` 2D tools (trace, roots, crossings, tangent, integral, preset, clear,
reset view).

**Slots**: 0-2 = 2D f1-f3, 3-6 = 3D s1-s4, 7-8 = complex z1, z2. Step memory slot 7 is the 3D menu
preview and 8-15 are built-in programs; the parser writes slots 0-6.

**Evaluate a formula**: pulse `ev_start` with `ev_slot` and `ev_x/y/z`, wait for `ev_done`, read
`ev_value` and `ev_valid`. About 50-500 clocks.

**Divide or CORDIC directly**: pulse `aux_start` with `aux_op` (0 divide, 1-5 CORDIC modes) and
`aux_a`, `aux_b`; wait for `aux_done`; read `aux_r0`. Only taken while the engine is idle.

**Draw on the right screen**: set the inputs, pulse `go`, wait for `busy` to drop. Commands:
0 clear, 1 pixel, 2 line, 3 triangle, 4 filled rectangle, 5 character (5x7), 6 flip (show the
picture). Colours are palette numbers, hue x 16 + shade (f1 red `3F`, f2 blue `5F`, f3 teal `7F`).

**Clocks**: 50 MHz (`clk / 2`) for everything except the mouse (100 MHz) and the OLEDs (6.25 MHz).

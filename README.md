# EE2026 Final Project: two-screen graphing calculator

A graphing calculator on two Basys 3 boards joined by one wire, both running the same bitstream.
The keyboard board is for typing: a USB keyboard, an equation editor with stacked fractions and
powers, and its own OLED. The graph board draws: a USB mouse and its OLED, with 2D graphs, 3D graphs
and data mode (points and a best-fit line).

## Build it

1. Open `FDP2026.xpr` in Vivado. Every source and data file is already in the project; the top
   is `My_Top_Module`.
2. Generate Bitstream and program both boards with the same file.
3. Set `sw[10]` up on the keyboard board and down on the graph board.
4. Each board: OLED on JC. Keyboard in the keyboard board's USB port, mouse in the graph board's.
5. Wires: keyboard board JA1 to graph board JA2, and a ground pin to a ground pin.

The graph board also runs alone; the demo formulas are in the step memory from power-up.

## Using it

Keyboard board: type a formula, F1-F3 pick f1-f3 (2D), F4-F7 pick s1-s4 (3D), Enter sends it to the
graph board. `/` starts a fraction and `^` a power; up, down and tab move between their parts. E and P
give e and pi. F8 and the left, right and centre buttons use the function toolbar. `sw[15]` clears
everything.

Graph board:

| Control | Does |
|---|---|
| `sw[15]` / `sw[14]` / neither | data mode / 3D / 2D |
| `sw[11]` | menu preview of the current mode |
| `sw[13]` | degrees instead of radians |
| Mouse | pointer on the graph screen |

2D: buttons pan, `sw[12]` makes up/down zoom, btnC clicks at the trace. Flip `sw[0]` trace,
`sw[1]` roots and max/min, `sw[2]` crossings, `sw[3]` tangent, `sw[4]` integral (then click the two
limits), `sw[5]` reset view, `sw[6]` clear tools. Mouse: drag pans, wheel zooms, click picks a curve.

3D: buttons turn and tilt, btnC resets the view. Flip `sw[0]` spin, `sw[2]` where surfaces meet,
`sw[5]` the range box. `sw[3]` makes the buttons pan along the floor, `sw[4]` makes up/down zoom.
Mouse: left drag turns, right drag pans along the floor, wheel zooms.

Data: left click adds a point (up to 32), hold the right button over a point to remove it. The
least-squares line is drawn as soon as there are two points.

LEDs on the graph board: `[15:14]` mode, `[10]` the last formula has an error, `[9:7]` f1-f3 in use,
`[6:2]` 2D tools on, `[1]` drawing, `[0]` 3D building. The 7-segment shows `2d`, `3d`, `dA` or `Ed`.

## How it fits together

```
keyboard board:  Keyboard_Input -> Equation_Editor -> Parser -> Link_Tx ----- wire -----+
                                        |                                               |
                                 Equation_Display (OLED)                                |
graph board:     Link_Rx -> Calc_Engine (step memory, Evaluator, Divider, Cordic_Unit) <+
                                 ^           ^
                                 |           | aux: divide / CORDIC
                     Graph2D_Mode, Graph3D, Data_Mode
                                 |
                  Draw_Unit -> Picture_Memory (OLED)
```

Only the mode on screen uses the engine and the drawing unit; the top switches modes only when
the old one is idle. A link packet is 8 bytes and a check byte; a bad packet is dropped.

## Folders

| Folder | What |
|---|---|
| `calc/` | engine, divider, CORDIC, drawing unit, picture memory, font, 3D mode |
| `keyboard_editor/` | keyboard, equation editor and its screen, the keyboard board |
| `link/` | the wire between the boards |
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

**Key codes** (`Keyboard_Input` -> `Equation_Editor`): ASCII for `0-9 . + - * / ^ ( ) , = x y z t i a b c d`;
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

**Clocks**: 50 MHz (`clk / 2`) for everything except the mouse (100 MHz) and the OLED (6.25 MHz).

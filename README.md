# EE2026 Final Project: graphing calculator

A graphing calculator on one Basys 3 with two OLEDs, one for typing and one for graphs. A USB keyboard
types the formulas and a USB mouse works the graph, one at a time in the same port. Type a formula,
press Enter, and the graph appears: 2D curves, 3D shapes, or data points you place yourself.

## Build it

1. Open `FDP2026.xpr` in Vivado. Every source and data file is already in the project; the top
   is `My_Top_Module`.
2. Generate Bitstream and program the board.
3. With the board off: typing OLED on JA, graph OLED on JC, keyboard in the USB port.

## Using it

Type a formula and press Enter. If it is right the graph appears on the graph screen and the keys
move to the graph; the typing screen says `Esc = edit`. If not, it says `Check formula`. Typing
anything takes the keys back to the formula, and Esc swaps them.

Typing:

| Key | Does |
|---|---|
| F1-F3 | 2D curves 1-3 |
| F4-F7 | 3D shapes 1-4 |
| `sin` `cos` `tan` `sinh` `cosh` `tanh` `ln` `log` `sqrt` `abs` | type the name, the bracket opens by itself |
| `/` and `^` | stacked fraction and power; `+ - * =` step out of them |
| E and P | e and pi |
| Backspace, Ctrl + Backspace | delete, clear the line |
| F8 and the buttons | function toolbar |

With the keys on the graph, keys or board buttons:

| Key | 2D | 3D | Data |
|---|---|---|---|
| Arrows | move (with trace on: move the trace) | turn | move the cross |
| `+` `-` | zoom | zoom | |
| Enter | pick the traced curve | reset view | add a point (up to 32) |
| Backspace | | | remove the point under the cross |

Mouse: swap it for the keyboard in the USB port and put `sw[10]` up (down again for the keyboard).
The typing screen says `Mouse mode`, and your formulas stay.

| Mouse | 2D | 3D | Data |
|---|---|---|---|
| Move | moves the trace when it is on | | moves the pointer |
| Left drag | moves the graph | turns | |
| Right drag | | moves along the floor | |
| Wheel | zoom | zoom | |
| Left click | picks a curve | | adds a point |
| Right click | | | removes the point under it |

Switches:

| Switch | Does |
|---|---|
| `sw[15]` / `sw[14]` / neither | data mode / 3D / 2D |
| `sw[11]` | menu preview of the current mode |
| `sw[10]` | up = mouse in the USB port, down = keyboard |
| `sw[13]` | degrees instead of radians |
| `sw[12]` | 2D: up and down zoom |
| `sw[0]` | 2D trace, 3D spin |
| `sw[1]` | 2D roots |
| `sw[2]` | 2D crossings, 3D where surfaces meet |
| `sw[3]` | 2D tangent, 3D arrows move along the floor |
| `sw[4]` | 3D up and down zoom |
| `sw[5]` | 2D reset view, 3D range box |
| `sw[6]` | 2D clear tools |

LEDs while on the graph: `[15:14]` mode, `[10]` the last formula has an error, `[9:7]` f1-f3 in use,
`[5:2]` 2D tools on, `[1]` drawing, `[0]` 3D building. The 7-segment shows `Ed`, `2d`, `3d` or `dA`.

## How it fits together

```
Keyboard_Input -> Equation_Editor -> Parser -> Calc_Engine (step memory, Evaluator, Divider, Cordic_Unit)
                       |                          ^           ^
                Equation_Display                  |           | aux: divide / CORDIC
                       |              Graph2D_Mode, Graph3D, Data_Mode
                       |                          |
                       |             Draw_Unit -> Picture_Memory
                 OLED on JA                 OLED on JC
```

Only the mode on screen uses the engine and the drawing unit; the top switches modes only when
the old one is idle.

## Folders

| Folder | What |
|---|---|
| `calc/` | engine, divider, CORDIC, drawing unit, picture memory, font, 3D mode |
| `keyboard_editor/` | keyboard, equation editor and its screen |
| `parser/` | typed tokens to the engine's step list |
| `graph2d/` | 2D mode: sampling, roots, crossings, trace, tangent, drawing |
| `data_mode/` | data points |
| `mouse_cursor/` | the mouse, on top of the course's optional driver |
| `FDP2026.srcs/` | the top (`My_Top_Module.v`), the course's OLED driver, the pin file |
| `calc/model/` | Python that makes the `.mem` files: `python3 calc/model/make_mem.py` |

## Numbers

Q16.16 everywhere: 32-bit signed, 16 bits after the point. Every result has a valid flag;
overflow, divide by zero, ln of a negative and so on give valid = 0, drawn as a gap.

## For whoever adds a part

**Key codes** (`Keyboard_Input` -> `Equation_Editor`): ASCII for `0-9 . + - * / ^ ( ) , = x y z t i a b c d`;
`80`-`8D` for sin( cos( tan( sinh( cosh( tanh( ln( log( e^( sqrt( abs( pi e ans` (a function key is
one token and includes its `(`); `01` `02` `08` `0C` `0D` left, right, delete, clear, enter;
`A1`-`A4` 3D tools; `E0`-`E7` 2D tools (trace, roots, crossings, tangent, preset, clear,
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

**Clocks**: 50 MHz (`clk / 2`) for everything except the OLED (6.25 MHz).

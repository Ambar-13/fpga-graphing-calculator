# calc: engine, typed formulas, drawing unit and 3D mode

Verilog for the expression engine, the input buffer and typed line, the shared drawing unit and
the 3D graphing mode.

## Files

| File | What it does |
|---|---|
| `Calc_Engine.v` | step memory + `Evaluator` + the shared `Divider` and `Cordic_Unit`; aux port for other modes |
| `Evaluator.v` | runs one step list (a formula in RPN) for x, y, z; 8-deep stack, 64 registers |
| `Cordic_Unit.v` | sin/cos, e^x/sinh/cosh, ln, sqrt, polar (abs and angle), Q16.16, accurate everywhere |
| `Divider.v` | Q16.16 divide, rounded |
| `Expression_Buffer.v` | what was typed in each slot, cursor, delete, presets; tells the parser when ENTER is pressed |
| `Typed_Line.v` | draws two typed rows (colour dot + slot name + formula, cursor, error mark) for the left screen; the dot is the colour that slot is drawn in on the graph screen (f1-f3 red, dark blue, teal; s1-s4 like Graph3D) |
| `Draw_Unit.v` | the one drawing unit for the right screen: clear, pixel, line, triangle (depth, clip), rectangle, character, flip |
| `Picture_Memory.v` | right-screen picture, two copies |
| `Font_Rom.v` | the one font table, two read ports |
| `Graph3D.v` | 3D mode: builds planes, surfaces, quadrics (sphere, cylinder, cone: two sheets) and intersections with the engine, draws each frame (axes with tick marks, range box), view controls, trace; `preview` = 1 draws the turning menu preview |
| `Project3D.v` | turns and projects a point (5-stage pipeline) |

Data files (`font.mem`, `sine.mem`, `palette.mem`, `steps.mem`, `presets.mem`) are made by
`python3 model/make_mem.py` (add them to the Vivado project next to the Verilog).

## Numbers

Q16.16: 32-bit signed, 16 bits after the point. Every result has a valid flag; overflow, divide by
zero, ln of a negative and so on give valid = 0, drawn as a gap.

## Key codes (keyboard -> `Expression_Buffer`)

| Code | Key |
|---|---|
| ASCII `0-9 . + - * / ^ ( ) , = x y z t i a b c d` | that key (`*` shows as x, `/` as a divide sign) |
| `80`-`8D` | sin( cos( tan( sinh( cosh( tanh( ln( log( e^( sqrt( abs( pi e ans` |
| `01` `02` `08` `0C` `0D` | left, right, delete, clear, enter |
| `A1` `A2` `A3` `A4` | 3D tools: reset view, spin, intersections on/off, range box on/off |

A function key is one token and already includes its `(`.

## Slots

0-2 = 2D f1-f3, 3-6 = 3D slots 1-4, 7-8 = complex z1, z2 (typed text only).
Step memory slot 7 holds the surface the 3D menu preview shows and slots 8-15 the built-in programs
(`model/progs.py`); the parser writes slots 0-6 only.

## Step lists (parser -> engine)

A step is 40 bits, `{op[7:0], value[31:0]}`, 64 steps per slot, written at `{slot, index}`
through `pw_*`. Ops (hex): `00` end, `01` number, `02-04` x y z, `05` ans, `06`/`07` load/store
register, `10` add, `11` subtract, `12` multiply, `13` divide, `14` power, `15` negate, `16` equals
(subtract, and marks the formula as an equation), `20-2A` sin cos tan sinh cosh tanh ln log exp
sqrt abs. `model/steps.py` has a small parser that shows the expected output.

## Engine ports

- Evaluate: pulse `ev_start` with `ev_slot`, `ev_x/y/z`; wait for `ev_done`; read `ev_value`,
  `ev_valid`, `ev_has_eq`. About 50-500 clocks per formula.
- Divide or CORDIC directly (complex mode, data fits): pulse `aux_start` with `aux_op`
  (0 divide, 1-5 CORDIC mode 0-4), `aux_a`, `aux_b`; wait for `aux_done`; read `aux_r0`/`aux_r1`.
  Only taken while `busy` is low.

## 3D controls

Left drag turns the view, right drag slides it along the floor (x and y, one step per 4 pixels; the
height never pans, so nothing slides off the top or bottom), the wheel zooms in steps so the
shapes reach +-1, 2, 5, 10, 20, 50 or 100. After a pan or zoom the shapes are worked out again for
the new range (a few ms). `A1` puts everything back.

## Drawing unit commands

Set the inputs, pulse `go`, wait for `busy` to drop. Colours are palette numbers
(hue x 16 + shade). Lines and triangles can use the depth buffer (larger d = further away).
Triangles can drop pixels whose interpolated k is outside +-klim.

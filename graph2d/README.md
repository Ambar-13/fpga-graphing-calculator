# 2D graphing mode (member 2), course-style version

This is your whole 2D part, rewritten in the coding style of the EE2026
lectures and lab manuals:

- module and signal names: `Module_Name`, `lower_case`
- `parameter` for states and constants
- every FSM is a `next_state` block (`always @ (*)`) plus a state register
  (`always @ (posedge clk)` with `<=`), as in lecture P2 L3
- outputs such as `done` and `start` are simple `assign`s on the state
- big jobs are split into **submachines with start / done**, as in lecture
  P2 L4 (modular FSMs)
- no `$signed`, functions, macros or `+:`; short, plain comments

The only keyword beyond the lectures is `signed` (e.g. `reg signed [31:0] x`):
it means "this is a two's complement number" (lecture L1a), so negative
numbers compare and shift correctly. `>>>` / `<<<` are shifts that keep the sign.

## How the parts fit (main machine and submachines)

```
Graph2D_Mode                  inputs, tools, "when to make a picture"
 ├─ XY_View                   which part of the graph is on screen
 ├─ Graph2D_Samples           f1, f2, f3 and slope at the 96 columns
 ├─ Graph2D_Analyser          main machine for the maths
 │   ├─ Graph2D_Sampler       sample f1, f2, f3                 -> evaluator
 │   ├─ Graph2D_Scanner       roots, max/min, crossings
 │   │   ├─ Graph2D_Bisect    exact root / crossing              -> evaluator
 │   │   └─ Graph2D_Peak      exact maximum / minimum            -> evaluator
 │   ├─ Graph2D_Markers       list of points found
 │   ├─ Graph2D_Integral      Simpson's rule                     -> evaluator
 │   └─ Graph2D_Trace         trace point and tangent slope      -> evaluator
 ├─ Graph2D_Renderer          main machine for drawing           -> drawing unit
 │   ├─ XY_Convert            value -> pixel
 │   ├─ Tick_Floor            first tick mark
 │   └─ Text_Printer          numbers on screen
 │       └─ Fixed_To_Text     number -> text
 └─ Graph2D_Preview           menu preview                       -> drawing unit
Graph2D_Presets               demo functions as text (for the engine)
```

Each submachine: pulse `start`, it works, `done` is high for one clock.

## Folders

| Folder | What | Goes into the team project? |
|---|---|---|
| `src/` | the 18 modules of the 2D mode | **yes** |
| `trial/` | stand-ins for teammates' parts + a top module for testing on your own board | no |
| `constraints/` | pins for the trial | no |

## Trying it on your board

1. Clone or unzip to a short path without spaces, e.g. `C:\ee2026\ee2026_2d`.
2. From the course's **FDP2026** template (`FDP2026.srcs/sources_1/new`), copy
   **`Oled_Display.v`, `Mouse_Control.vhd` and `Ps2Interface.vhd`** into `trial/`
   (they are the course's files, so they are not in this repository).
3. Vivado: **Create Project** → RTL Project, part **xc7a35tcpg236-1** (Basys3).
   - Design sources: every file in `src/` and `trial/`
   - Constraints: `constraints/Graph2D_Trial.xdc`
   - Right-click `Graph2D_Trial_Top` → **Set as Top**
4. Board off, OLED into **JC**, USB mouse in, board on.
   **Generate Bitstream → Open Hardware Manager → Program Device**.

The trial functions are fixed: f1 = sin x, f2 = 0.3x², f3 = 1/x
(`Fake_Evaluator.v`). Typed functions need member 1's engine.

| Control | Does |
|---|---|
| `sw[0..2]` | f1, f2, f3 on |
| `sw[3]` TRACE, `sw[4]` ROOTS, `sw[5]` INTERSECT, `sw[6]` TANGENT, `sw[7]` INTEGRAL, `sw[8]` RESET VIEW, `sw[9]` CLEAR | flip a switch (either way) = press that key |
| `sw[12]` | show the menu preview |
| `sw[15]` | up/down buttons zoom instead of pan |
| buttons L/R/U/D | pan 8 pixels; with TRACE on: L/R move the trace, U/D change curve |
| button C | same as a click at the trace cursor (integral limits, picking a curve) |
| mouse | drag pans, wheel zooms about the cursor, click picks curves or limits, moving moves the trace |
| LEDs | `[2:0]` functions on, `[7:3]` tools on, `[8]` traced value valid |

Try: `sw[0]`, `sw[1]` on → sin x and 0.3x². `sw[5]` → crossings at (0,0) and
(1.8,0.97). `sw[7]`, move the trace to x = 0, press C, move to x = 2, press C →
shaded area, `A=1.416`. If the wheel zooms the wrong way, swap `wheel_up` and
`wheel_down` in `Mouse_Adapter_Trial.v`.

## Interfaces to agree with teammates

| With | What I assumed | Where to change it |
|---|---|---|
| Member 1, evaluator | pulse `eval_start` with `eval_slot`, `eval_x`; later `eval_done` is high for one clock with `eval_value`, `eval_valid` | the `ASK` / `WAIT` states of the submachines |
| Member 1, drawing unit | commands 0 CLEAR, 1 PIXEL, 2 LINE, 3 filled RECT, 4 CHAR (3×5 font); signed 12-bit coordinates; off-screen pixels skipped; it copies its inputs when `draw_start` is high, and **`draw_busy` is high from the next clock until the command is finished** | `Graph2D_Renderer.v`, `Text_Printer.v`, `Graph2D_Preview.v` |
| Integration owner | **2D mode runs at 12.5 MHz** (its longest paths need ~37 ns, so 100 MHz fails timing); the evaluator, drawing unit and picture-memory write side it talks to use the same clock | `trial/Graph2D_Trial_Top.v` (`clk_2d`) |
| Integration owner | `frame_done` (one clock) = swap the picture memory copies, at the start of the next OLED frame; keep `draw_busy` high while the swap waits | `trial/Picture_Memory_Trial.v` |
| Member 3, mouse | `mouse_x` 0..191 across both screens, `mouse_y`, `mouse_left` (held), `mouse_click`, `wheel_up`, `wheel_down` (pulses) | ports of `Graph2D_Mode.v` |
| Member 4, keys | placeholder key codes `E0`–`E7` | `parameter KEY_...` in `Graph2D_Mode.v` |
| Member 4, buttons | one pulse per press, already debounced | — |
| Members 4/1, mode | `active` (2D open), `preview_on` (2D highlighted), `redraw` (pulse after ENTER), `slot_used` | — |
| Member 4, info panel | `info_index` → `info_data` = {type, slot, x, y}; type 3 = crossing | — |
| Member 3, data mode | shares the view: `set_view`, `view_cx/cy/shift`, plus `XY_Convert` | — |

## Test results

Numbers found, against the exact values:

| Test | Found | Exact |
|---|---|---|
| roots of sin x | −3.14154, 0, 3.14160 | ±π, 0 |
| maximum of sin x | x = 1.5647 | 1.5708 (peaks are flat in Q16.16, so about ±0.01) |
| sin x = 0.3x² | x = 1.8015, y = 0.9737 | 1.8014, 0.9735 |
| trace at x = 1 | y = 0.8421, slope 0.5430 | 0.8415, 0.5403 (the fake sin is ±0.0012) |
| ∫₀² sin x dx | 1.41621 | 1.41615 |
| 1/x with ROOTS | no roots, gap at 0, no vertical line | — |
| click f2 then f1 for INTERSECT | pair = f2, f1 | — |

Vivado (trial build, 2D mode at 12.5 MHz): about 8,450 LUTs, 3,900 flip-flops,
10 block RAMs; timing met (WNS +4.7 ns).

## For your report

This code was generated with Claude (Anthropic), based on your lecture notes,
lab manuals, the FDP template and the team's task split. Say so in the
report's AI section, along with what you changed and how you tested it.
A good order to study it: `Fixed_To_Text` → `XY_View` → `Graph2D_Sampler` →
`Graph2D_Analyser` → `Graph2D_Bisect` → the rest.

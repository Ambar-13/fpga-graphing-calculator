# EE2026 Final Project

Graphing calculator on the Basys 3 with two Pmod OLEDs. Modes: 2D graphs,
3D graphs, data and statistics, complex numbers, arithmetic.

## Folders

- `FDP2026.xpr`, `FDP2026.srcs/` - the course's Vivado template project.
- `graph_3d_test/` - the 3D part so far: a solid, shaded plot of xy = 2 that you
  can turn with the buttons. See its README for controls.

## Try the 3D test in Vivado

1. Open a copy of `FDP2026.xpr` (so the team's `My_Top_Module.v` stays as it is).
2. Add Sources: the `.v`, `.vh` and `.mem` files in `graph_3d_test/`,
   replacing the template's `My_Top_Module.v`.
3. Use `graph_3d_test/Basys3_Master.xdc` as the constraints file.
4. Generate Bitstream. WNS should be 0 or more.

# 3D graph test (xy = 2)

Solid, shaded 3D plot of xy = 2 on the OLED (JC). Turn it with the buttons.

- `Project3D.v` - rotate (yaw, pitch) and project a point, 5-stage pipeline
- `Renderer3D.v` - clear, floor grid, project quads, fill far to near with flat shading, double buffer
- `My_Top_Module.v` - buttons/switches, palette, label, OLED
- `make_scene.py` - writes the .mem files (surface pieces, grid, sine table, colours, font)

Controls: btnL/btnR turn, btnU/btnD tilt, btnC reset, sw[0] spin, sw[1] zoom.

Vivado: add the .v, .vh and .mem files here, and use `Basys3_Master.xdc` as the constraint file.
The surface is worked out by `make_scene.py` for now; the next step is computing it on the FPGA.

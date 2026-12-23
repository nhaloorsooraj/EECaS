# The app

This folder is the Godot 4.8 project of EECaS. [The manual](help/guide) says how to use it, [the page for developers](../docs/README.md) how to build and test everything.

- **Start it:** `run.bat`, after the engines are built.
- **Change it:** import `project.godot` in Godot 4.8.

## Folders

| Folder | What is in it |
|---|---|
| `scenes` | The main window |
| `schematic` | Playground and schematic: sheets, parts, wires, files of KiCad |
| `pcb` | The board: editor, rules, routers, footprints, factory files |
| `view3d` | The board in 3D |
| `spice` | The window for ngspice, netlists, plots, oscilloscope |
| `instruments` | Logic analyser with its decoders, and the phone for Bluetooth modules |
| `export` | PDF, SVG, DXF, STEP, IGES, netlists, IPC-2581, ODB++ |
| `calculator`, `gerber`, `picture_converter`, `drawing_sheet` | The tools of the menu **Tools** |
| `start_page`, `ui` | Start panel, dialogs, panels, library manager, part maker |
| `scripts` | What the others share: simulator, compiler, projects, settings, libraries |
| `components` | Parts, one scene each. New ones of yours come here too |
| `circuits` | The empty drawing, and one for the tests |
| `examples` | Projects of the start panel |
| `libraries` | Imported libraries of symbols and footprints, not in git except for `spice` |
| `help` | All manuals |
| `sdk`, `firmware` | What programs for the boards are built with, and MicroPython |
| `icons`, `fonts`, `theme` | Look |
| `tests` | The tests of the whole program |
| `bin` | The built engines, not in git |

## Change the interface in Godot

| Open | To change |
|---|---|
| `scenes/Main.tscn` | menus, toolbars, docks, status bar. Drag nodes to move them; code finds them by unique name (`%Canvas`), so nothing breaks |
| `ui/*.tscn` | the symbol, properties, console, code and library panels |
| `schematic/canvas.tscn` | grid colours (select `Grid`, see Material), right-click menus, wire preview |
| `schematic/drawing_sheet.tscn` | the frame and title block |
| `schematic/custom_part.tscn`, `ui/part_editor.tscn` | looks of custom parts, and their editor |
| `ui/part_library.tscn` | the Part Library Manager |
| `pcb/pcb_editor.tscn` | the PCB tab. `footprints.gd` has the built-in footprints, `pcb_board.gd` the rules, `gerber.gd` the factory files |
| `theme/workbench.tres` | colours, fonts and spacing of every control (Theme editor) |
| `components/*.tscn` | the symbols. See [Making parts](help/making_parts.md) |
| `circuits/*.tscn` | circuits. Select a part and drag it: its wires follow. `blank.tscn` is File > New |

The drawings in a `.prj` file are Godot scenes too: unpack it and rename `.ply` to `.tscn` to edit one in Godot. Turn on grid
snap (Shift+G, step 10) when you move parts in Godot. Files that bring scripts
of their own are not opened.

**Add a button:** duplicate one in `Main.tscn`, then connect its `pressed` signal to a function of `Canvas` or `Main`.
**Add a menu item:** name it after the function: *Zoom To Fit* calls `zoom_to_fit`.
**Change a shortcut:** Project Settings > Input Map, the action with the same name.

## Code

| File | What |
|---|---|
| `schematic/canvas.gd` | mouse, tools, selection, undo |
| `schematic/sheet.gd` | which pins are joined, and their voltages |
| `schematic/part_node.gd`, `pin.gd`, `wire.gd` | base of all symbols, pins, wires |
| `scenes/main.gd`, `ui/*.gd` | files and panels |
| `schematic/custom_part.gd`, `part_art.gd`, `scripts/part_file.gd`, `pin_table.gd` | parts made in the part editor: behaviors, drawing, saving, reading pin tables |
| `scripts/model_library.gd` | the models of the IC engine in `../engines/icsim`, and which symbol uses which |
| `scripts/symbol_library.gd` | reads KiCad and Eagle libraries |
| `scripts/part_host.gd`, `ui/try_bench.gd` | connect the behaviors to the emulator, on the sheet and in the editor |
| `ui/behaviour_examples.gd` | the examples for behaviors in Lua |
| `scripts/simulator.gd`, `board.gd`, `emu_client.gd` | runs every Pico in its own `bin/emu_bridge.exe` |
| `ui/debug_panel.gd` | the debugger: where the program is held, and its variables. `../engines/debug` finds them in the program |
| `scripts/avr_chips.gd` | the pins of the AVR chips |
| `instruments/logic_decoder.gd` | reads I2C, SPI, serial and CAN from recorded wires |
| `instruments/phone.gd` | the phone window. `scripts/part_host.gd` carries what Bluetooth modules send to each other |
| `../engines/api/devices.c` | the display chips: SSD1306, SH1106, HD44780, PCF8574 |
| `../engines/api/behaviour.c`, `parts.c` | runs the Lua programs of parts, and connects the parts to the pins of the Pico. Lua 5.4.9 itself is in `../thirdparty/lua` (MIT license) |
| `scripts/builder.gd` | compiles code for the Pico and the AVR chips with what is in `sdk/` |

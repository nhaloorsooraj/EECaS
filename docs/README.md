# EECaS for developers

The manuals for users are in [`app/help`](../app/help) and in the menu **Help** of the program. This page says how the source is arranged, and how to build, test, change and publish it.

## How it works

EECaS is a Godot project, written in GDScript. What has to be fast, or comes from another project, is a program of its own in C or C++. The app starts these programs and talks to them over files or standard input and output. So one that crashes cannot take the drawing with it.

```mermaid
flowchart LR
    app["app<br/>drawings, board, 3D, files"]
    app --> bridge["emu_bridge"]
    bridge --> emu["rp2040emu library<br/>rp2040, avr, icsim, debug, Lua"]
    app --> spice["spice_run"] --> ngspice["ngspice library"]
    app --> pns["pns_router<br/>router of KiCad"]
    app --> auto["autoroute, autoplace"]
    app --> model["part_model<br/>STEP and VRML"]
    app --> calc["kicad_calc, barcode"]
```

| Folder | Becomes | What it does |
|---|---|---|
| [`app`](../app) | EECaS | Everything that you see, all files that are read and written |
| [`engines/rp2040`](../engines/rp2040) | `rp2040emu` | Emulator of the RP2040, exact to the clock cycle. Also a program of its own for the command line |
| [`engines/avr`](../engines/avr) | in `rp2040emu` | ATmega328P, ATmega2560, ATmega32U4, ATmega1284P and ATtiny85: the processor of simavr, with own timers, serial ports, SPI, I2C, analog inputs and USB |
| [`engines/icsim`](../engines/icsim) | in `rp2040emu` | Digital and simple analog models of parts, instruments, CAN, Bluetooth and RFID |
| [`engines/api`](../engines/api) | in `rp2040emu` | Joins boards and parts, runs the Lua programs of parts, oscilloscope, logic analyser |
| [`engines/debug`](../engines/debug) | in `rp2040emu` | Debugger: breakpoints and steps, and reads lines, calls and variables from the ELF file (DWARF) |
| [`engines/bridge`](../engines/bridge) | `emu_bridge` | Lets the app control the library |
| [`engines/router`](../engines/router) | `autoroute`, `autoplace` | Automatic routing and placement |
| [`engines/spice`](../engines/spice) | `spice_run` | Loads the ngspice library and writes its results |
| [`engines/models3d`](../engines/models3d) | `part_model` | Makes meshes of STEP and VRML files, joins them for the STEP export, and writes IGES |
| [`thirdparty/kicad`](../thirdparty/kicad) | `pns_router`, `kicad_calc`, `barcode` | Code of KiCad and what it needs |

The programs go to `app/bin`, which is not in git.

## Build

With CMake, on any system:

```
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
ctest --test-dir build
```

On Windows add `-G "MinGW Makefiles"` to the first line. `build.bat` builds the same with MinGW-w64 and without CMake. GCC or Clang is needed for simavr.

## Test

| Test | What it covers | Expected end |
|---|---|---|
| `ctest --test-dir build` | Part models, router, calculator, barcodes, RP2040 | `100% tests passed` |
| `app\tests\run_tests.bat` | The whole program: it opens the window and works with mouse and keyboard events. About 10 minutes, three groups at the same time | `ALL PASSED` |
| `app\tests\run_tests.bat pcb` | One function of [`gui_test.gd`](../app/tests/gui_test.gd) | `ALL PASSED` |
| `sh tests/run_tests.sh build/rp2040emu` | The emulator with programs made with the Pico SDK | no `FAIL` |
| `sh tests/equiv.sh build/rp2040emu` | The fast way of the emulator gives the same as the exact one | no difference |

The log is `app/tests/log.txt`. Tests that need a compiler, ngspice or the libraries of KiCad are skipped when these are missing.

## Rules of the code

- What you see belongs into a scene (`.tscn`) or a theme (`.tres`), not into code. Scripts stay small.
- Numbers that one may want to change stand at the top of a file under `=== CONTROL KNOBS ===`.
- Comments say why, not what.
- C code compiles with GCC on Windows and Linux.
- A file that has to be found at run time is looked for with [`Install`](../app/scripts/install.gd), because an installed EECaS has other folders.
- A model of a part is one `ic_model_t` in [`engines/icsim/models`](../engines/icsim/models), and needs a check in [`test.c`](../engines/icsim/tests/test.c). What a user says to it, such as the text typed on the phone, comes through `hear`, what it says goes through `talk`.
- A new command of a menu also needs a line in [chapter 18](../app/help/guide/18-commands.md). A test checks that.

[`app/README.md`](../app/README.md) says which file does what.

## Publish a version

1. Set `config/version` in `app/project.godot`.
2. Write what is new into [`CHANGELOG.md`](../CHANGELOG.md), and run all tests.
3. On GitHub choose **Actions > Release > Run workflow**, tick **Make a draft of a release**, and start it. [`release.yml`](../.github/workflows/release.yml) builds the installers for Windows (`.exe`, `.msi`, `.zip`) and Linux (`.deb`, `.tar.gz`), and makes the draft with them.
4. Install and try them. Then publish the draft on GitHub. Only then others see it, and the tag is made.

Without the tick the files are only attached to the run. Nothing on GitHub builds by itself: a push starts no workflow. The scripts are in [`packaging`](../packaging).

## Logo

[`logo/eecas.svg`](logo/eecas.svg) is the logo, [`logo/eecas_dimensions.svg`](logo/eecas_dimensions.svg) shows all its sizes, and [`logo/make_logo.py`](logo/make_logo.py) draws both, the start picture and the icon. It needs Inkscape and Pillow for Python.

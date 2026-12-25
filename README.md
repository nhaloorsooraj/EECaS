<p align="center"><img src="docs/logo/eecas.svg" width="128" alt="Logo of EECaS"></p>

<h1 align="center">EECaS</h1>
<p align="center"><b>Extensible Electrical CAD and Simulator</b><br>
Free, open source electronics design: draw a circuit, run it with its program, and make the board.</p>

<p align="center">
<img src="https://img.shields.io/badge/status-under%20development-orange" alt="Status: under development">
<a href="LICENSE"><img src="https://img.shields.io/badge/licence-GPL%20v3-blue" alt="Licence: GPL v3"></a>
<img src="https://img.shields.io/badge/Godot-4.8-478cbf" alt="Godot 4.8">
<img src="https://img.shields.io/badge/platform-Windows%20%7C%20Linux-lightgrey" alt="Platform: Windows and Linux">
</p>

> [!WARNING]
> **EECaS is under development.** This is version 0.9. It has errors, and files may change between versions. Check every board yourself before you order it.

![The playground: a Raspberry Pi Pico runs its program while the circuit is edited](docs/pictures/playground.png)

EECaS is a schematic editor, circuit simulator, microcontroller emulator and PCB editor in one program. A Raspberry Pi Pico or an Arduino on the sheet runs its real, compiled firmware, and the parts around it react. The same drawing becomes a circuit board, with files for the factory.

## What it does

| | |
|---|---|
| **Schematic** | Sheets in sheets, buses, net classes, electrical check, find and replace, parts list, PDF and SVG |
| **Digital simulation** | Raspberry Pi Pico (RP2040), Arduino Uno, Nano, Mega, Leonardo and Micro, ATmega1284P, ATtiny85. Several boards talk over serial, I2C and SPI. MicroPython, C, Arduino and Assembly |
| **Debugger** | Breakpoints, single steps, variables, called functions and registers, for C, Arduino and Assembly on all these chips |
| **Instruments** | Oscilloscope with 4 channels, logic analyser with 16 wires that reads I2C, SPI, serial and CAN, signal and pattern generator, counter, probes on the sheet |
| **Wireless and buses** | Bluetooth module HC-05 with a phone window, RFID reader RC522 with a card, CAN with MCP2515 and MCP2551 |
| **SPICE simulation** | Works with ngspice: operating point, transient, AC, DC sweep, distortion and more, probes on the sheet, IBIS models |
| **PCB layout** | Push-and-shove router from KiCad, automatic routing and placement, copper areas, up to 32 copper layers, laser micro-vias, areas with their own track width and distance, own rules, rule check |
| **3D view** | The board with its parts, STEP and IGES export |
| **Factory files** | Gerber X2, drill, IPC-2581, ODB++, IPC-D-356, DXF, placement and parts lists. Saved settings make all of them with one button |
| **Parts** | Library manager, editor for symbols, footprints and models, own parts programmed in Lua |
| **Panels and parts page** | Several copies of a board in one frame, interactive parts list as a web page |
| **Plugins** | Run only after you allow them. Links to KiCad and FreeCAD are included |
| **KiCad files** | Opens and saves KiCad schematics and boards, reads the libraries of KiCad and Eagle |
| **Tools** | Calculator with 23 pages, Gerber viewer, picture converter, drawing sheet editor |

| | |
|---|---|
| ![PCB editor with a routed board](docs/pictures/board.png) | ![3D view of a printed circuit board](docs/pictures/view_3d.png) |
| ![Schematic with SPICE results](docs/pictures/spice.png) | ![Library manager for electronic parts](docs/pictures/library.png) |
| ![Debugger that is held at a breakpoint in an Arduino sketch](docs/pictures/debugger.png) | ![Logic analyser that reads I2C, SPI, serial and CAN](docs/pictures/logic_analyser.png) |

[What does not work yet](app/help/guide/19-limits.md) is listed too, and [what is new](CHANGELOG.md).

## Start

**Finished versions** for Windows (`.exe`, `.msi`) and Linux (`.deb`) will be on the page of the [releases](https://github.com/nhaloorsooraj/EECaS/releases).

**From the source:** on Windows you need [Godot 4.8](https://godotengine.org/download) and [MinGW-w64](https://www.mingw-w64.org) with `gcc` and `g++`.

```
git clone https://github.com/nhaloorsooraj/EECaS.git
cd EECaS
build.bat
app\run.bat
```

On Linux, with GCC and CMake:

```
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build
./app/run.sh
```

`run.bat` and `run.sh` look for Godot in `tools/godot` and then in the path. Compilers for your programs, ngspice and the libraries of KiCad are optional. [Chapter 2 of the manual](app/help/guide/02-installation.md) has every step.

The C and C++ programs also have a CMake build, and are tested on Linux too. The newest changes were tested on Linux only, not yet on Windows.

## Documentation

The same texts are in the program, in the menu **Help**.

| Read | For |
|---|---|
| [User manual](app/help/guide) | Everything about the program, in 21 chapters. Begin with [the first project](app/help/guide/03-first-project.md) |
| [Making parts](app/help/making_parts.md) | Own parts, from the datasheet to the simulation |
| [Behavior language](app/help/behavior_language.md) | Programs for parts, in Lua |
| [RP2040 emulator reference](app/help/rp2040) | How the emulator works, block by block |
| [For developers](docs/README.md) | How the source is arranged, how to build, test and change it |

## Folders

| Folder | What is in it |
|---|---|
| [`app`](app) | The program itself, a Godot project, with its libraries, examples and help |
| [`engines`](engines) | Emulators, part simulation, routers and 3D models, in C |
| [`thirdparty`](thirdparty) | Code of other projects: KiCad, simavr, Lua |
| [`tests`](tests) | Test programs for the emulator |
| [`docs`](docs) | For developers, logo and pictures |
| [`packaging`](packaging) | Makes the installers |
| [`licenses`](licenses) | Texts of the licences |

## Feedback

Use **Feedback** in the program, or open an [issue](https://github.com/nhaloorsooraj/EECaS/issues). This is a hobby project, and every report helps. [CONTRIBUTING.md](CONTRIBUTING.md) says what a good report has.

## Licence

EECaS is free software under the [GNU General Public License, version 3](LICENSE). You may use, study, change and share it. If you give it to others, changed or not, they get the source under the same licence. There is no warranty.

Circuits and boards that you make with EECaS are yours.

Parts of KiCad, simavr, Lua, the Pico SDK, Arduino, TinyUSB, MicroPython and Zint are included. [THIRD_PARTY.md](THIRD_PARTY.md) lists each with its licence.

## Author

[Sooraj Nhaloor](https://github.com/nhaloorsooraj)

<sub>EECaS is an open source ECAD / EDA software: electronic circuit simulator, schematic capture, PCB design software, SPICE simulator with ngspice, Raspberry Pi Pico simulator, RP2040 emulator, Arduino simulator and debugger, logic analyser, Gerber viewer. It is free, and can be used for work like that of KiCad, Proteus, Fritzing or Wokwi. It is not connected with any of them.</sub>

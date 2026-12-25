# Parts of EECaS that others wrote

EECaS as a whole is under the GNU General Public License, version 3 (see [LICENSE](LICENSE)). The router from KiCad and simavr are under the GPL, so the whole program has to be too.

The parts below keep their own licences. Each one can be combined with the GPL 3.

## In this repository

| Part | What EECaS uses it for | Where | Licence | Text |
|---|---|---|---|---|
| [KiCad](https://gitlab.com/kicad/code/kicad) 11.0.0-rc1 | Track router, formulas of the calculator, letters of the board, default drawing sheet | `thirdparty/kicad`, `app/pcb/newstroke.gd`, `app/calculator`, `app/drawing_sheet/kicad.kicad_wks` | GPL 3 or later | [LICENSE](thirdparty/kicad/LICENSE) |
| [3D models of KiCad](https://gitlab.com/kicad/libraries/kicad-packages3D) 10.0.9 | 110 parts in 3D, and the parts on the Arduino boards | `app/libraries/models3d` | CC-BY-SA 4.0, with an exception: designs made with them can have any licence | [CC-BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/legalcode), [exception](https://www.kicad.org/libraries/license/) |
| [KiCad Arduino Boards](https://github.com/sabogalc/KiCad-Arduino-Boards) by sabogalc | The five Arduino boards in 3D, changed: other USB sockets, blue board | `app/libraries/models3d/Module.3dshapes` | WTFPL 2 | [LICENSE.txt](https://github.com/sabogalc/KiCad-Arduino-Boards/blob/main/LICENSE.txt) |
| KiCad 10, demo projects | Examples "Circuit boards" and "Simulation" | `app/examples` | GPL 3 or later | [LICENSE](thirdparty/kicad/LICENSE) |
| [simavr](https://github.com/buserror/simavr) | Processor of the AVR chips | `thirdparty/simavr` | GPL 3 | [COPYING](thirdparty/simavr/COPYING) |
| [Zint](https://zint.org.uk) | Barcodes | `thirdparty/kicad/thirdparty/zint` | GPL 3, the files in `backend` BSD 3-clause | [LICENSE.GPLv3](thirdparty/kicad/thirdparty/zint/LICENSE.GPLv3) |
| [Clipper2](https://github.com/AngusJohnson/Clipper2) | Shapes in the router | `thirdparty/kicad/thirdparty/clipper2` | Boost 1.0 | [LICENSE](thirdparty/kicad/thirdparty/clipper2/LICENSE) |
| [RTree](https://github.com/nushoin/RTree) | Search in the router | `thirdparty/kicad/thirdparty/rtree` | Free for all to use, GPL 3 as KiCad hands it on | [README](thirdparty/kicad/thirdparty/rtree/README.txt) |
| [Lua](https://www.lua.org) 5.4 | Programs of parts | `thirdparty/lua` | MIT | [MIT.txt](licenses/MIT.txt) |
| [Raspberry Pi Pico SDK](https://github.com/raspberrypi/pico-sdk) | Programs for the Pico | `app/sdk/include`, `app/sdk/lib`, `app/sdk/extra` | BSD 3-clause, the CMSIS files Apache 2.0 | [BSD-3-Clause.txt](licenses/BSD-3-Clause.txt), [Apache-2.0.txt](licenses/Apache-2.0.txt) |
| [TinyUSB](https://github.com/hathach/tinyusb) | USB serial port of programs for the Pico | `app/sdk/arduino/tinyusb` | MIT | [LICENSE](app/sdk/arduino/tinyusb/LICENSE) |
| [Arduino core for AVR](https://github.com/arduino/ArduinoCore-avr), with its libraries, LiquidCrystal and Stepper | Programs for the Arduino boards and the AVR chips, and Arduino programs for the Pico | `app/sdk/avr`, `app/sdk/arduino` | LGPL 2.1 or later | [LGPL-2.1.txt](licenses/LGPL-2.1.txt) |
| [MicroPython](https://micropython.org) 1.29.0 | Python on the Pico | `app/firmware/micropython.uf2` | MIT | [MIT.txt](licenses/MIT.txt) |
| [Inter](https://github.com/rsms/inter), [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) | Letters of the program | `app/fonts` | SIL Open Font License 1.1 | [LICENSE.txt](app/fonts/LICENSE.txt) |

`app/icons/made` has the logos of these projects for **Help > About EECaS**. They belong to their owners and are not under the GPL, see [its README](app/icons/made/README.md).

## Not in this repository

EECaS works with these if they are on the computer. The manual says how to get them.

| Part | What EECaS uses it for | Licence |
|---|---|---|
| [Godot Engine](https://godotengine.org) 4.8 | Runs the program | MIT |
| [ngspice](https://ngspice.sourceforge.io) | SPICE simulation. It is loaded as a library by `spice_run` | BSD 3-clause and others |
| [Libraries of KiCad](https://gitlab.com/kicad/libraries) | More symbols and footprints | CC-BY-SA 4.0, with an exception: designs made with them can have any licence |
| Arm GNU Toolchain, AVR GCC with avr-libc | Compile programs | GPL 3 with exception, and others |

## Names

KiCad, Arduino, Raspberry Pi, Godot, ngspice and other names belong to their owners. EECaS is not made or endorsed by them.

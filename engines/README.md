# Engines

Programs and libraries in C that EECaS works with. They need nothing but a C compiler and the folder [`thirdparty`](../thirdparty).

| Folder | What it does | Start reading at |
|---|---|---|
| `rp2040` | Emulator of the RP2040 | `rp2040.h`, and the [reference](../app/help/rp2040) |
| `avr` | The AVR chips of the Arduinos, ATmega1284P and ATtiny85 | `atmega.h`, `chips.h` |
| `icsim` | Models of parts: logic, analog, drivers, buses, instruments, radio | `include/icsim.h` |
| `api` | Joins the emulators and the parts to one library | `rp2040emu_api.h` |
| `debug` | Lines, variables and calls of a program, from its ELF file | the text at the top of each |
| `bridge` | Program between this library and the app | `emu_bridge.c` |
| `router` | Automatic routing (`autoroute.c`) and placement (`autoplace.c`) | the text at the top of each |
| `spice` | Runs ngspice, loaded as a library | `spice_run.c` |
| `models3d` | Reads STEP and VRML files, writes IGES | `mesh.h` |

## The RP2040 emulator alone

It also is a program for the command line, `build/rp2040emu`, and runs `.uf2`, `.elf` and `.bin` files made with the Pico SDK:

```
rp2040emu tests/prebuilt/hello.uf2           run until main() returns
rp2040emu -t 5 blink.uf2                     stop after 5 s of emulated time
rp2040emu -r -i shell.uf2                    real time, keyboard to UART0
rp2040emu --vcd out.vcd --vcd-pins 4 ws.uf2  record GPIO2 for GTKWave or PulseView
rp2040emu --gpio 15=0 button.uf2             hold GPIO15 low, like a pressed button
rp2040emu --flash-file flash.bin app.uf2     keep the flash between runs
```

`rp2040emu --help` lists every option. The boot ROM is written new; there is no code of Raspberry Pi in it.

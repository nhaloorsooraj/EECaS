# 8. Boards with a program

## 8.1 Chips and languages

| Chip | On these parts | Languages |
|---|---|---|
| RP2040 | Raspberry Pi Pico, your own parts with the behavior **Board with RP2040**, the RP2040 and Pico symbols of KiCad | MicroPython, C with the Pico SDK, Arduino, assembly |
| ATmega328P | Arduino Uno R3, Arduino Nano, your own parts with the behavior **Board with ATmega328P**, the matching symbols of KiCad | Arduino, C, assembly |
| ATmega2560 | Arduino Mega 2560, own parts, the symbols of KiCad | Arduino, C, assembly |
| ATmega32U4 | Arduino Leonardo, Arduino Micro, own parts, the symbols of KiCad | Arduino, C, assembly |
| ATmega1284P | Own parts, the symbols of KiCad | Arduino, C, assembly |
| ATtiny85 | Own parts, the symbols of KiCad. It runs at 8 MHz and has no serial port, so the console stays empty | Arduino, C, assembly |

Other chips, such as the ESP32 and the STM32, are not emulated. Their symbols can be drawn, and they load their supply. They run no program.

MicroPython does not exist for the AVR chips: it needs more memory than they have.

## 8.2 Write, build and run

1. Click the chip on the sheet, or choose it in the list of the toolbar.
2. Open the code editor with **F10**.
3. Choose the language. Each language has its own text, and changing the language does not delete the others.
4. Write the program. **Examples** and the pin names help.
5. Press **F7**. The program is compiled and starts.

If the compiler finds a mistake, the line gets a mark and the message is in the console.

**Live** builds and runs again each time you stop typing.

NOTE: The compilers are not part of EECaS, see 2.2. MicroPython needs none.

## 8.3 Load a finished program

**Simulate > Load Firmware** (**Ctrl+L**) reads `.uf2`, `.elf` and `.bin`. The project remembers the place of the file. **Remove Firmware** empties the chip.

CAUTION: A project keeps the text of your programs, but not a firmware file that you loaded. If you give the project to someone, give that file too.

## 8.4 The console

The console (**F9**) belongs to the chosen chip.

| Chip | What it shows | Where typed text goes |
|---|---|---|
| RP2040 | Its USB serial port. If the program does not use USB: UART0. An Arduino sketch always uses USB, so `Serial` is here and `Serial1` is not | To the program |
| ATmega328P, ATmega2560 | The serial port on the pins 0 and 1 | To the program |
| ATmega1284P | The serial port on the pins PD0 and PD1 | To the program |
| ATmega32U4 | `Serial`, which is its USB, and the serial port on the pins 0 and 1, `Serial1` | To `Serial` |

## 8.5 Several boards that talk to each other

1. Join the pins with wires. For a serial port join TX of the one with RX of the other.
2. Join the grounds.
3. Give each board its program and start it.

Serial, SPI, I2C and plain pins work between all combinations of the chips in 8.1. The boards run in step with each other, bit by bit.

CAUTION: The pins of an RP2040 take 3.3 V, and those of an Arduino give 5 V. A real RP2040 can be destroyed by this. The electrical check warns about such a wire. Use a level shifter or a divider.

## 8.6 Arduino libraries

The button for libraries in the code editor lists what is installed, searches GitHub for more, and installs a library from the address of a zip file or from `owner/name`.

NOTE: Search and installation use the internet. Nothing else in EECaS does, except links that you click.

CAUTION: Libraries from the internet are written by others. Install only what you trust.

## 8.7 How exact the emulation is

| Chip | What is exact | What is not |
|---|---|---|
| RP2040 | Both processors, PIO, DMA, timers and buses run cycle by cycle | The list of differences is in **Help > RP2040 Reference**, chapter 11 |
| AVR chips | The instructions and their duration (simavr). Timers, serial, SPI and I2C work on the level of single bits | Analog parts are ideal. Fuses and the boot loader are not emulated. Not there: the USI of the ATtiny85, and the inverted PWM outputs of the ATtiny85 and of timer 4 of the ATmega32U4. The USB of the ATmega32U4 is a serial port only, no keyboard or mouse |

## 8.8 Follow a program line by line (debugger)

The debugger works with C, Arduino and assembly, on all chips of 8.1. It does not work with MicroPython, nor with a firmware file that was made without information about its lines.

1. Click beside a line number in the code editor, or press **Ctrl+F9**. A mark shows the breakpoint.
2. Press **Ctrl+F7** (**Simulate > Build And Debug**). The program is compiled and runs to the first breakpoint. Without a breakpoint it stops at its first line.
3. Look at the panel under the code. It shows the functions that were called, the variables here, the variables of the program, and the registers. What changed since the last stop is red.
4. Go on with one of the keys.

| Key | Effect |
|---|---|
| F4 | Goes on to the next breakpoint |
| F12 | Next line. A function that is called runs through |
| F11 | Next line, also inside a function that is called |
| Shift+F11 | Runs to the end of this function |

While a program is held, the whole circuit stands still, with all other boards.

A click on a function in the panel shows the variables of that function.

NOTE: Breakpoints are saved in the project, a `.prj` file. A breakpoint on a line without code moves to the next line that has some.

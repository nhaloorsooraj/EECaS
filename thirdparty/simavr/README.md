# simavr

From https://github.com/buserror/simavr, commit 56ceb63 of 2026-12-20, GPL version 3 (see `COPYING`).

The files in `sim/` are unchanged, only those that the chips of `engines/avr/chips.c` need. `sim_core_decl.h` is what its Makefile would write.

| Here | Does |
|---|---|
| `sim/` (simavr) | Processor, interrupts, ports, pin interrupts, ADC, comparator, EEPROM, watchdog, writing to flash |
| `../../engines/avr/chip328.c`, `chip2560.c`, `chip32u4.c`, `chip1284.c`, `chip85.c` | Put a chip together from the parts above, and leaves out simavr's debugger and wave files |
| `../../engines/avr/atmega.c` | Timers, serial port, SPI and I2C as parts of simavr, and the pins of the board |

simavr's own serial port, SPI and I2C pass on whole bytes, and its phase correct PWM does not reach the pins.
Boards here talk over wires, bit by bit, so those four are our own.

To update: copy the same files again from a newer simavr and run the test `boards`.

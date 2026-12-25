# 19. What EECaS cannot do

This is the list of limits that are known in version 0.9. If you find another one, please report it with **Help > Feedback**.

## 19.1 Simulation

| Limit | What it means for you |
|---|---|
| Only the RP2040, ATmega328P, ATmega2560, ATmega32U4, ATmega1284P and ATtiny85 run programs | ESP32, STM32 and others are drawings with a basic model |
| Debugger | Not for MicroPython |
| Radio | Bluetooth and RFID have no range and no disturbances, see 9.10 and 9.11 |
| PIO programs on the RP2040 in C | The tool `pioasm` is not included. Write the header by hand, or use MicroPython |
| Basic models | They load supply and pins, and do nothing else, see 7.2 |
| IBIS | Models in series between two pins are left out |
| Large circuits in SPICE | Some need minutes, and ngspice can fail to find a solution. This depends on the models |

## 19.2 Drawing

| Limit | What it means for you |
|---|---|
| Schematics of KiCad 5 and older | Open and save them in a newer KiCad first |
| Boards of KiCad newer than 10 | Save them with KiCad 10 first |
| A sheet that is used twice | It is saved as two files |
| An ellipse | It is saved as a line with 48 corners, because KiCad 9 has none |

## 19.3 Board

| Limit | What it means for you |
|---|---|
| Auto router on very dense boards | Some connections can stay open, see 12.2. It uses no micro-vias |
| Own rules | The routers and the rule check follow the rules of 11.2. The routers tell at most 40 kinds of copper apart. What more rules than that ask is found by the rule check |
| Constraints between drawings | KiCad 10 has none, and does not show them |
| IGES | Surfaces only, no solid bodies |
| STEP | Round edges of the board are short straight lines. Via holes are left out. Parts that have only a VRML model get a simple body |
| Rule check | It was compared on KiCad's demo boards. Two of the 15 show open connections or short circuits that may be mistakes of EECaS |

## 19.4 System

| Limit | What it means for you |
|---|---|
| Little tested on Linux | It was tried on one computer with X11 |
| The newest changes were tested on Linux only | On Windows, look closely at what is new in 0.9 |
| The recovery copy can be some minutes old | Save often |
| No work of several people on one project at the same time | Share files, for example with git |

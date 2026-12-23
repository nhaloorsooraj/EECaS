# What is new

## 0.9, under development

First public version. It has everything that the [README](README.md) lists. Added last:

**Programs and boards**

- Debugger for C, Arduino and Assembly: breakpoints, single steps, variables, called functions, registers
- Arduino Mega 2560, Leonardo and Micro
- ATmega2560, ATmega32U4, ATmega1284P and ATtiny85 as single chips, also from the symbols of KiCad

**Simulation**

- Logic analyser with 16 wires, a trigger, and decoders for I2C, SPI, serial and CAN
- Signal generator, pattern generator, counter and frequency meter
- CAN controller MCP2515 and CAN driver MCP2551
- Bluetooth module HC-05 with a phone window, also from module to module
- RFID reader RC522 with a card of the type MIFARE Classic 1K
- Distortion in the SPICE window, and THD in its table of values

**Board**

- Laser micro-vias
- Areas with their own track width, distance and via size
- IGES files
- Saved output settings, and one button that makes all of them

**Repaired**

- Three or more boards wired in a ring restarted each other all the time
- A track that started at no pad could not go on after its own via
- Damaged STEP files stopped the 3D converter, and a damaged Gerber file could hold up the program for a minute
- The logic analyser lost its place on a CAN bus when the recording began inside a frame
- The auto router worked on when EECaS was closed

**Safer with files of others**

- Projects may only have in them what EECaS writes itself. They could bring a program before
- SPICE circuits with commands for ngspice are not started, unless you allow it in Preferences
- Formulas in Gerber files and in SPICE plots can only calculate
- Arduino libraries are checked before they are installed, and removed ones go to the recycle bin

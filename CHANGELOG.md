# What is new

## 0.9, under development

First public version. It has everything that the [README](README.md) lists. Added last:

**Projects**

- A recovery copy of changes that are not saved, offered after a crash
- Breakpoints are saved in the project
- Plugins, which run only after you allow them. With EECaS come links to KiCad and FreeCAD
- The interface fits the window: it is never cut off on a small screen or in a small window
- `app/run.sh` starts EECaS on Linux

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

- STEP models of the resistors, chips, headers, the Pico, the Arduino boards and all other parts of EECaS, without KiCad
- Panels: several copies of a board in one frame, with break-off tabs and fiducials
- Interactive parts list: a web page that shows on the board where the parts of a line go
- Laser micro-vias
- Areas with their own track width, distance and via size
- Both routers follow your own rules and the distances of all net classes. The auto router names the rule that leaves a net no way
- IGES files
- Saved output settings, and one button that makes all of them

**Repaired**

- Three or more boards wired in a ring restarted each other all the time
- A track that started at no pad could not go on after its own via
- Resistors, capacitors, inductors, diodes, LEDs and transistors of KiCad that name no footprint came on the board as pin headers
- Damaged STEP files stopped the 3D converter, and a damaged Gerber file could hold up the program for a minute
- The logic analyser lost its place on a CAN bus when the recording began inside a frame
- The auto router worked on when EECaS was closed
- The table of net classes did not show the gap of pairs and the wire color, and OK took the wire colors of all classes away
- The part editor kept the view of the part before, so that a new one could lie beside the page
- Edit Behavior said that a SPICE text is right when ngspice 42 had left out a line with a mistake

**Safer with files of others**

- Projects may only have in them what EECaS writes itself. They could bring a program before
- SPICE circuits with commands for ngspice are not started, unless you allow it in Preferences
- Formulas in Gerber files and in SPICE plots can only calculate
- Arduino libraries are checked before they are installed, and removed ones go to the recycle bin
- Damaged programs for AVR boards, their debug information and 3D models (STEP, VRML) could write outside their memory or stop EECaS
- A program in an emulated AVR chip could reach the memory of EECaS with SPM, LPM and ELPM
- Opening a project takes no programs from other computers in the network
- Projects and Gerber archives that unpack to more than 512 MB are not opened

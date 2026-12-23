# 7. Parts and libraries

## 7.1 The Library Manager

**Place > Library Manager** shows all parts and footprints that EECaS knows.

| Element | What it does |
|---|---|
| Groups on the left | All parts, your parts, favorites, and each library |
| Search | Name, description and keywords. Enter places the chosen part |
| Filter | All parts, or only those with a digital simulation or with SPICE |
| Boxes in the list | Tick several parts, to place them one after the other |
| Star | Makes the part a favorite |
| Footprint | The footprint that the part gets |
| Place on the sheet | Closes the window. The part hangs on the mouse |
| Edit | Opens the part maker |
| Behavior | Opens the SPICE text and the program of the part |
| More | Make a copy, Show on the sheet, Save as a KiCad library, Open its folder, Remove this part |
| New | Makes a new part, or a new footprint if footprints are shown |
| Import | Reads files or a folder with libraries, see 2.5 |

## 7.2 What simulates a part

Each part says it in the list:

| Word | Digital simulation (chapter 9) | SPICE simulation (chapter 10) |
|---|---|---|
| Digital | It takes part | It is not calculated |
| SPICE | It is not calculated | It takes part |
| Digital + SPICE | It takes part | It takes part |
| Basic model | It only loads its supply and its pins | It only loads its supply and its pins |
| Symbol only | Nothing | Nothing |

CAUTION: A part with a **basic model** does not do what the real part does. It is there so that a circuit around it can be calculated. Processors, radio chips and FPGAs have basic models. About 9,950 of the 22,937 symbols of KiCad 10.0.9 are of this kind.

NOTE: The models of KiCad symbols are made from the kind of the part, its pin names and its description. They show how the part works, not the exact values of one maker. For exact values take the model file of the maker, see 10.5.

## 7.3 Kinds of files that can be imported

| Ending | What |
|---|---|
| `.kicad_sym`, `.kicad_symdir` | Symbols of KiCad 6 and newer |
| `.lib` | Symbols of KiCad 5 |
| `.lbr` | Libraries of Eagle 6 and newer |
| `.kicad_mod`, `.pretty` | Footprints of KiCad |

## 7.4 Making a part

**Place > New Part** opens the part maker. It has three pages.

1. **Symbol.** Type the name. Press **Paste pins** and paste the pin table of the datasheet, one pin per line: number, name, description. Check the function of each pin: it is guessed from the name.
2. **Behavior.** Choose what the part does. The table is in 7.5.
3. **Footprint.** Choose one from the library, or choose a package, type the measures of the datasheet and press **Make pads**.
4. Press **Save**. The part is under **My parts** and hangs on the mouse.

The manual **Help > Making Parts** describes each element of the part maker.

CAUTION: A change of a part counts for all parts of this kind on the sheet, and in every other project that uses it.

## 7.5 Kinds of behavior

| Behavior | What it does |
|---|---|
| Wiring only | Nothing. Pins with the function 3.3 V out or 5 V out give that voltage |
| Write your own | A program in Lua. See **Help > Behavior Language** |
| Simulation model | One of the ready models of the engine, see 9.6 |
| Board with RP2040 | Runs programs like a Raspberry Pi Pico. The pins are found by their names: GP5, GPIO5 or IO5 |
| Board with ATmega328P | Runs programs like an Arduino. The pins are found by their names: D5, PD5, A0, PC0 |
| Board with ATmega2560, ATmega32U4, ATmega1284P or ATtiny85 | The same for these chips. The names of the ports, such as PE4, or the numbers of Arduino, such as D22 |
| LED | Lights when A is at least 1.8 V above B |
| Button, Switch | Joins A and B |
| Resistor | A resistance between A and B |
| Sensor | Holds its output at a voltage that you set in Properties |
| OLED display (I2C) | SSD1306 or SH1106, up to 128 x 64 pixels |
| Character LCD (I2C) | HD44780 behind a PCF8574 |
| Character LCD (parallel) | HD44780 with 4 or 8 data lines |

## 7.6 Making a footprint

**Place > New Footprint** opens the footprint editor. It has the tools of the PCB tab that make sense for one part.

| Package | For |
|---|---|
| Two rows, through hole | DIP |
| Two rows, surface | SOIC, SSOP, TSSOP |
| Four sides, surface | QFP |
| Four sides, no leads | QFN |
| One row, through hole | Pin header, SIP |
| Pin header, two rows | Pin header |
| Grid of balls | BGA |
| Two ends, surface | Resistors and capacitors such as 0603 |

1. Choose the package and type the number of pins, the pitch, the distance of the rows, and the size of the pads.
2. Press **Make pads**.
3. Move or change pads and lines if needed, and save.

The page **Footprint** of the part maker says which pins of the symbol have no pad.

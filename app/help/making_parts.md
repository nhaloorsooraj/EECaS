# Make your own part

Each of your parts is one file, a Godot scene. Chapter 2.6 of the user manual says in which folder they are. They are listed under **My parts** in the library manager.

## The library manager

Open it with the books icon in the toolbar, or **Place > Library Manager**.

- **Import** reads symbols from KiCad (`.kicad_sym`, and `.lib` of KiCad 5) and Eagle (`.lbr` of Eagle 6 or newer), or a whole folder of them.
  Dropping the file on the window does the same. The files are copied to `app/libraries`.
- Search by name or description. Each part says what simulates it: **Digital**, **SPICE**, both, or a **Basic model** that only loads its pins.
- Tick as many parts as you need and press **OK**. Each click on the sheet places the next one. A library symbol becomes one of your own parts at that moment.
- **Edit** changes symbol and look, **Behavior** what it does.
- **New** starts an empty part. The two chip icons in the toolbar also make a new part and edit the selected one.

On the sheet, right click and **Add Part** opens a short list with the same search. **Simulate > Edit Behavior** opens the SPICE text and the program of the selected part.

## Make a part from its datasheet

### 1. Symbol and pins

Type a name. Then get the pins in one of three ways:

- **Use a library symbol**: takes the pins and the drawing of any part in the list, your own and imported ones.
- Copy the pin table from the datasheet, paste it under **From the datasheet**, and click **Read pins**.
- **Add pin** for each one.

A table has one pin per line. Tabs, commas, `|` or spaces split the columns. Names alone also work (`GND VCC SCL SDA`).

```
Pin  Symbol   Function
1    GND      Ground
2    VCC      Supply voltage
7-14 DB0-DB7  Data
```

A column with Left, Right, Top or Bottom sets the side. A supply pin with the word "output" in its line gives voltage
instead of needing it, as on a board. Check the **role** of each pin: it is guessed from the name.

Tick **Draw a box around the part** for a body with a color. A new part has none until you do.

Drag a pin in the drawing to put it elsewhere. **Arrange** goes back to a body that follows from the pin list.

### 2. Look

Most chips need nothing here. For parts you look at or touch, draw lines, boxes, circles and texts, and place:

| Shape | Shows |
|---|---|
| Screen | the pixels that the behavior draws |
| Shaft | `spin()` and `turn()` |
| Lamp | `light()` |
| Readout | `show()` |
| Button | nothing: it sets an input to its highest value while you hold it |

Screen, shaft, lamp and readout appear by themselves when the behavior uses them.

### 3. Behavior

**Write your own** is a short program in [Lua](https://www.lua.org) that follows the datasheet. Start from an example: logic, counter,
shift register, I2C sensor, SPI screen, motor, driver, servo, stepper and more. It is checked while you type, and runs at
once in **Try it**: click a pin there to connect it to 0 V, 3.3 V, 5 V or a 2 Hz signal.

The other choices are ready-made and need no program:

| Behavior | What it does | Roles it needs |
|---|---|---|
| Wiring only | nothing, except pins with the role 3.3 V out or 5 V out | |
| Board with RP2040, ATmega328P, ATmega2560, ATmega32U4, ATmega1284P or ATtiny85 | runs a program from the code panel, like the Pico and the Arduino. Name its pins GP0, GP1 … or D0, A0, PB0 … | |
| LED | lights when A is 1.8 V above B | A, B |
| Button, Switch | joins A and B | A, B |
| Resistor | a resistance between A and B | A, B |
| Sensor | drives Output to a voltage you set in Properties | Output |
| OLED display (I2C) | SSD1306 or SH1106, up to 128 x 64 | SDA, SCL |
| Character LCD (I2C) | HD44780 with a PCF8574 backpack, up to 40 x 4 | SDA, SCL |
| Character LCD (parallel) | HD44780 with 4 or 8 data lines | RS, E, D4 to D7 |

### 4. Footprint

Choose one in the library, or make it here: pick the package, type the measures of the datasheet, and press **Make pads**. Pads and
lines can be moved and changed afterwards. The page says which pins have no pad.

## The behavior language

**Language help** in step 3 opens the [Behavior Language Handbook](behavior_language.md): Lua for parts, every word, with examples
that one click puts into the editor.

## Or draw it in Godot

The result of the part editor is a normal scene in this folder, so it can be decorated in Godot. A part can also be made there
from the start, with a script in GDScript:

1. Right-click `schematic/part_base.tscn` in the FileSystem dock, **New Inherited Scene**, and save it here as `buzzer.tscn`.
2. Right-click the root node, **Extend Script**, and save it here as `buzzer_part.gd`. Keep `@tool` as its first line.
3. In the Inspector set the name, category, description, reference prefix (`BZ` gives BZ1, BZ2) and `part_size`, the clickable area.
4. Draw the body under **Symbol** with Line2D, Polygon2D, Panel, Label or Sprite2D nodes.
5. Add the pins under **Pins**: copy a pin from another component, or add a Marker2D with `schematic/pin.gd`.
   The node's name is the pin's name in code. Wires connect at its origin, so keep it on the 10 px grid.
   `side` is the way the pin points, `length` is the length of its line.
6. Drag **Reference** and **Value** where the texts should be. They stay upright when the part is rotated.

## Give it behavior in GDScript

Write only the functions the part needs:

| Function | Meaning |
|---|---|
| `connects()` | pins joined inside the part: `[["1", "2"]]` |
| `sources()` | voltages it drives: `{"OUT": 3.3}` |
| `weak()` | the same, but only when nothing else drives the net (pull-ups) |
| `resistors()` | resistances between pins: `[["1", "2", 4700.0]]` |
| `net_name()` | parts with the same net name are joined without a wire |
| `update_part(dt)` | runs every simulation step. `volts("IN")` reads a pin and is `NAN` while nothing drives it |
| `on_click()`, `on_press()`, `on_release()` | mouse |
| `refresh_visual()` | update the drawing after a property changed |
| `value_text()` | text of the **Value** label |

Every `@export` variable becomes a field in the **Properties** panel and is saved with the circuit.

```gdscript
@tool
extends PartNode
## Buzzer: shakes while + is at least 2 V above -.

@export_enum("active", "passive") var kind := "active"

func value_text() -> String: return kind

func update_part(_dt: float) -> void:
	var on := volts("+") - volts("-") > 2.0
	$Symbol.rotation = randf_range(-0.1, 0.1) if on else 0.0
```

Two parts that drive one net to different voltages are shown as a short circuit. Such a script runs about 500 times a second. A behavior in Lua follows every clock edge.

## Changing the drawing by hand

Everything on the symbol can be changed with the mouse: drag the box, a text, the reference (U1) or a pin to move it, and drag
the blue handles to resize. Pins on a side of the box go with it. Click a text or the reference to type in it, double-click a pin
to rename it. A drawing tool stays until you press Esc or pick the arrow.

## Boards that run programs

| Board | Languages |
|---|---|
| Raspberry Pi Pico | MicroPython, C, Arduino, assembly |
| Arduino Uno, Nano, Mega, Leonardo, Micro | C, Arduino, assembly |

Select a board and its code opens. Boards talk over wires between their pins:

| | Pico | Uno, Nano (ATmega328P) |
|---|---|---|
| Serial | `Serial1`: GP0 (TX), GP1 (RX). `Serial2`: GP8, GP9 | `Serial`: D1 (TX), D0 (RX), or `SoftwareSerial` |
| I2C | `Wire`: GP4 (SDA), GP5 (SCL) | `Wire`: A4 (SDA), A5 (SCL) |
| SPI | GP16 (MISO), GP17 (CS), GP18 (SCK), GP19 (MOSI) | D12 (MISO), D10 (SS), D13 (SCK), D11 (MOSI) |

Join TX to RX and RX to TX. On a Pico, `Serial` is the USB port, which is the serial console.
A real Pico only takes 3.3 V, so put a level shifter between it and an Uno. The electrical check warns about it.

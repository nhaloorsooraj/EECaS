# 9. The running circuit (digital simulation)

EECaS has two simulations. They are independent of each other, and each part says which of them knows it (7.2).

| | Digital simulation | SPICE simulation |
|---|---|---|
| Question | What does the circuit do while it runs? | What are the exact voltages and currents? |
| Runs | All the time, while you watch | Once, when you press Run in its window |
| Programs of chips | Run | Do not run |
| Parts | Models with fixed behavior and ideal pins | Models with real curves |
| Calculated by | EECaS itself | ngspice |
| Colour of the numbers at probes | Black | Blue, with the word SPICE |

## 9.1 Running

| Command | Key | Effect |
|---|---|---|
| Run or pause | Space | Goes on, or stops the time |
| Reset run | F5 | Every program and every part starts from the beginning, and runs |
| Step | F6 | Lets the time beside the button pass, then pauses. 1 to 1000 µs, ms or s |
| Run faster, Run slower | F8, Shift+F8 | 0.01, 0.1, 0.5, 1, 2, 5, 10 or 50 times real time |

The line at the bottom shows the state and the time of the circuit.

If this computer cannot follow, the line shows the speed that it reaches, such as "0.2× real time". The circuit then runs slower, but its own time stays right. The window never waits for the circuit.

## 9.2 Using the circuit

In the Playground, hold the mouse button on a push button to press it, and click a switch to move it. A knob, a sensor and other inputs have their value in Properties.

Lamps, displays, motors and readouts show their state in the drawing.

## 9.3 Supplies

| Source | Gives |
|---|---|
| Raspberry Pi Pico | 3.3 V on 3V3, 5 V on VBUS and VSYS, also without a program |
| Arduino Uno, Nano, Mega, Leonardo, Micro | 5 V on 5V, 3.3 V on 3V3 |
| Power symbols | The voltage in their name, such as +3V3 or +12V |
| Battery, sine and clock source | What you set in Properties |

If two different voltages are joined, the line at the bottom shows "Short circuit" and the number of nets.

## 9.4 Oscilloscope

**Simulate > Oscilloscope** shows up to four voltages of the running circuit.

1. Press the button of a channel, 1 to 4.
2. Click a wire or a pin on the sheet.
3. Choose the time that the picture covers: 10 µs to 1 s. A picture has 2000 points.
4. Choose the trigger: its channel, rising or falling edge, level, and mode.

| Mode | The picture is drawn |
|---|---|
| Auto | At the trigger. If there is none, a moment later without it |
| Only with trigger | At the trigger |
| Once | At the next trigger, then it stops |

NOTE: While the window is open, the engine calculates the whole circuit in small steps. It can run slower than without.

## 9.5 Probes

A probe is a small box on the sheet that shows a value. Choose one in the strip, then click.

| Probe | Click | Shows |
|---|---|---|
| Voltage | A wire or a pin | Voltage against ground |
| Voltage difference | Two wires or pins | The first minus the second |
| Current | A pin of a part | Current into the pin |
| Power | A part | Power that the part takes |

NOTE: The digital simulation knows a current only where a resistor is in the path. If there is none, the probe shows no black number. The value of the last SPICE run is shown in blue if there is one.

In the Playground a probe shows the running circuit and the last SPICE run. In the Schematic it shows the last SPICE run only.

**Remove Probes** takes all of them off the sheet.

## 9.6 Models of the engine

| Group | Models |
|---|---|
| Simple parts | Resistor, potentiometer, capacitor, inductor, diode, Schottky diode, Zener diode, LED, NPN, PNP, N-channel and P-channel MOSFET, DC motor |
| Sources | Battery, sine source, clock source |
| Logic, 74HC family | 00, 02, 04, 08, 10, 11, 14, 20, 21, 27, 30, 32, 74, 86, 125, 126, 138, 139, 151, 157, 161, 163, 164, 165, 238, 244, 245, 273, 373, 374, 541, 573, 574, 595, 4017, 4040 |
| Timers | NE555, TLC555 |
| Amplifiers | LM358, LM324, TL072, MCP6002, LM741 |
| Comparators | LM393, LM339 |
| Drivers | L298, L293D, ULN2003, ULN2803 |
| I2C and SPI | 24C32, 24C256, PCF8574, PCF8574A, DS3231, MCP3008, MCP3004 |
| CAN | MCP2515 (controller), MCP2551 (driver). Join CANH and CANL with 120 ohm |
| Instruments | See 9.9 |
| Wireless | HC-05 and RC522, see 9.10 and 9.11 |

Any other behavior can be written in Lua, see **Help > Behavior Language**.

A resistor between digital pins counts as a plain connection, unless a model of the engine is on the same net. Then its value counts.

## 9.7 What the digital simulation does not show

- Setup and hold times that are too short, and noise.
- The heat in a part, and its destruction by a voltage or current that is too high.
- Exact curves of transistors and amplifiers. Use SPICE for them.

## 9.8 Logic analyser

**Simulate > Logic Analyser** records up to 16 wires, and reads what is sent on them.

1. Click wires or pins on the sheet. They appear in the list. A double click in the list removes one.
2. Type how long to record, such as `20 ms`.
3. Choose a trigger wire and an edge if the recording must start at an event.
4. Press **Record**.
5. Press **Add decoder** and choose I2C, SPI, Serial or CAN. Choose its wires. Wires with usual names, such as SDA, are found without your help.

| In the picture | Effect |
|---|---|
| Click | Sets ruler A |
| Shift+click | Sets ruler B. The difference of both is shown |
| Wheel | Zooms |
| Right button | Moves the picture |
| Double click | Shows everything |

The list under the picture has everything that was read, with its time. **Search** shows only matching rows. **Copy** puts the list on the clipboard for a spreadsheet.

**High from** is the voltage from which a wire counts as high. 1.5 V fits parts with 3.3 V and with 5 V.

## 9.9 Generators and counter

These parts are in the library in the group **Instruments**. Their values are in Properties.

| Part | What it does | Values |
|---|---|---|
| GENERATOR | A signal between + and -, with 50 ohm inside | Frequency, wave (sine, square, triangle, sawtooth), amplitude, offset, duty |
| PATTERN | Eight lines that go through a list of bytes | Rate, pattern (two hexadecimal digits for each step), high voltage, repeat |
| COUNTER | Shows the frequency at IN and the number of pulses. A high level at RESET sets the number to 0 | Level, gate time |

## 9.10 Bluetooth module HC-05

The module is in the group **Wireless**. It has a serial port, and sends what it gets there to a phone or to other modules.

1. Join TXD of the module with RX of the board, and RXD with TX. Join VCC with 5 V, GND and EN with ground.
2. Write a program that uses the serial port with 9600 baud.
3. Choose **Simulate > Phone**. The window is the phone: type a text and press **Send**. What the module sends appears there.

| Value in Properties | Meaning |
|---|---|
| Talks to: phone | The window **Phone** |
| Talks to: module A, B or C | All other HC-05 with the same letter, on any board of the project |
| Talks to: nobody | Not connected |
| Baud | Speed of the serial port |

STATE is high while the module is connected. If EN is high, the module takes AT commands. If EN is high already when the power comes, it does so with 38400 baud.

| AT commands that work | AT commands that only answer OK |
|---|---|
| `AT`, `AT+NAME`, `AT+PSWD`, `AT+UART`, `AT+ROLE`, `AT+STATE`, `AT+ADDR`, `AT+VERSION`, `AT+ORGL`, `AT+RESET` | `AT+CMODE`, `AT+BIND`, `AT+INIT`, `AT+PAIR`, `AT+LINK`, `AT+INQM`, `AT+CLASS`, `AT+RMAAD` |

NOTE: Range, disturbances and pairing with a PIN are not simulated.

## 9.11 RFID reader RC522

The reader is in the group **Wireless** and is joined over SPI: SDA is its select pin. It works with 3.3 V.

| Value in Properties | Meaning |
|---|---|
| Card | Away, or on the reader. In the Playground a click on the part changes it |
| Uid | Number of the card, 8 hexadecimal digits. Another number is another, empty card |

The card is a MIFARE Classic 1K: 16 sectors with 4 blocks of 16 bytes. All keys are `FF FF FF FF FF FF` at first. Its content is kept until the circuit starts anew.

| Works | Does not |
|---|---|
| Finding, choosing and stopping a card, both keys, reading, writing, value blocks, checksum, interrupt pin | More than one card, other kinds of cards, the access bits of a sector, the self test of the chip |

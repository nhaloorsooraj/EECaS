# 20. When something goes wrong

## 20.1 Messages and what to do

| Message or effect | Cause | What to do |
|---|---|---|
| ARM compiler (arm-none-eabi-gcc) not found | C, Arduino or assembly for the RP2040 needs it | Install the Arm GNU Toolchain, or use MicroPython |
| AVR compiler (avr-gcc) not found | Programs of the AVR chips need it | Install the Arduino IDE with the package Arduino AVR Boards |
| firmware/micropython.uf2 is missing | The file was deleted | Get it from the repository again |
| Place a chip that runs a program first | There is no chip on the sheet that runs programs | Place one |
| Firmware error | The file is damaged, or for another chip | Build it for the right chip |
| The auto router did not work. Is bin/autoroute.exe there? | The engines are not built | Do 2.3, steps 3 and 4 |
| The parts could not be placed. Is bin/autoplace.exe there? | The same | The same |
| Draw the board outline first | Placer and router need it | Draw the edge |
| There is no ground | SPICE needs a net GND or 0 | Place a GND symbol |
| No result. See the messages above | ngspice refused the circuit | Read the first message. Often a model is missing, or a pin is open |
| This works in the Schematic tab | The command is for sheets only | Press Ctrl+2 |
| This does not work in the … tab | The command does not exist there | See the table in chapter 18 |
| The examples stay as they are | An example cannot be overwritten | Save in another folder |
| Close the last print first | The PDF program holds the file | Close it |
| … is another board, so ours was not saved | The board file was changed by another program | Save under another name, and compare |
| "0.2× real time" | This computer cannot follow the circuit | Close the oscilloscope, or set a lower speed |
| Short circuit on 1 net | Two voltages are joined | Run the electrical check |

## 20.2 A program does not do what it should

1. Is the board supplied, and does the line at the bottom say **Running**?
2. Is the right chip chosen in the toolbar?
3. Does the electrical check have errors?
4. Put a voltage probe on the pin.
5. Press **F5** to start from the beginning.

## 20.3 A SPICE run does not end or fails

1. Press the button again to stop it.
2. Calculate the **Working point** first. If this fails, a node has no path to ground, or a value is wrong.
3. Make the step smaller, or the time shorter.
4. Check each model with **Check** (10.4).

## 20.4 Start with the first settings

1. Close EECaS.
2. Rename the folder of 2.6 with the settings.
3. Start EECaS. It makes a new folder. Projects and parts are not in it, so nothing of them is lost.

## 20.5 Tell us

**Help > Feedback** opens a new report on GitHub in your browser. The version of EECaS, of Godot and of the system are filled in. Nothing is sent before you press the button there. An account at GitHub is needed.

Please write:

1. What you did, step by step.
2. What you expected.
3. What happened, with the message.
4. The project, if you can share it.

CAUTION: Reports are public. Do not add passwords, or projects that must stay secret.

# 3. From nothing to a finished board

This chapter makes one small project: a Raspberry Pi Pico that blinks a lamp. Do the steps in their order. After each section you can compare the result with the last line.

## 3.1 Start

1. Start EECaS. The start panel appears.
2. Click **New project**. You see an empty sheet in the tab **Playground**.
3. Press **Ctrl+S**, choose a folder and the name `blink`, and save.

Result: the title of the window is "blink — EECaS".

NOTE: To see a finished circuit first, choose the tab **Programs** in the start panel and open **Blink and button**. Examples are never changed: saving one asks for another folder.

## 3.2 Place the parts

1. Press **A**. The panel with the parts opens.
2. Type `pico`, and click **Raspberry Pi Pico**. The part hangs on the mouse.
3. Click on the sheet to put it down. Press **Esc** if another one hangs on the mouse.
4. Do the same with `resistor` and with `led`.
5. Place a ground: click the ground button in the strip on the left, and click on the sheet.

Result: four parts are on the sheet: the Pico, the resistor R1, the LED, and GND.

## 3.3 Join them

1. Move the mouse to the pin **GP16** of the Pico and click it.
2. Click one end of the resistor. The wire is finished.
3. Click the other end of the resistor, then the pin **A** of the LED.
4. Click the pin **K** of the LED, then the pin of GND.

Result: `GP16 - resistor - LED - GND`. No wire ends in the air.

NOTE: Click on an empty place while you draw to put a corner there. **Backspace** takes the last corner back, and **/** changes which way the wire goes first.

## 3.4 Write the program and run it

1. Click the Pico. The code editor on the right belongs to it now.
2. Choose the language **MicroPython**. It needs no compiler.
3. The text that is there blinks GP16 already. Press **F7**.

Result: the LED changes four times a second, and the console at the bottom shows the state of the button.

NOTE: For C and Arduino, a compiler is needed, see 2.2.

## 3.5 Check the drawing

1. Press **Ctrl+2**. The tab **Schematic** shows the same circuit as a drawing with symbols.
2. Choose **Inspect > Electrical Check**.
3. Read the list. A click on a line shows the place.

Result: no line with an error. The meaning of each message is in chapter 13.

## 3.6 Make the board

1. Press **Ctrl+3**. The tab **PCB** shows the footprints, with thin lines for connections that are missing.
2. Click a part, and choose another **Footprint** on the right if the one there is not the one you have.
3. Click **Board outline** in the strip, choose **Drag a rectangle**, and drag one of about 80 x 50 mm. The place of the mouse is at the bottom.
4. Click **Auto place** and choose **Clear tracks and place everything**.
5. Click **Auto route** and choose **Draw what is missing**.
6. Click **Rule check**.

Result: the panel says "Everything is connected", and the rule check has no error.

## 3.7 Look at it and send it

1. Press **Ctrl+4**. Drag with the left button to turn the board.
2. Go back with **Ctrl+3**, and click the last button of the strip, **Files for the factory**.
3. Choose **Gerber and drill** and save the zip file.
4. Choose **Tools > Gerber Viewer** and press the button for the files of this project. Look at each layer.

Result: one zip file that a board factory can work with.

CAUTION: Compare the footprints with the datasheets of the parts that you really buy, before you order.

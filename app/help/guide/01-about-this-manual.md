# 1. About this manual

This manual describes EECaS, the Extensible Electrical CAD and Simulator, version 0.9. EECaS draws electronic circuits, simulates them, and makes the printed circuit board. The same text is in the program under **Help > User Guide** and in the folder `app/help/guide` of the source.

## 1.1 State of the program

EECaS 0.9 is **under development**. Files, commands and results may change between versions.

CAUTION: EECaS is not certified for any purpose. Do not rely on it alone for equipment whose failure can injure people or damage property. Check each result with a second method before you build something.

CAUTION: EECaS comes without any warranty, as sections 15 and 16 of the GNU General Public License, version 3, say. The text is in the file LICENSE.

## 1.2 What each chapter answers

| Chapter | Question |
|---|---|
| 2 | What do I need, and how do I start the program? |
| 3 | How do I get from nothing to a finished board? |
| 4 | What is on the screen? |
| 5 | Which files does it read and write, and what is kept in them? |
| 6 | How do I draw a schematic? |
| 7 | How do I find, import and make parts? |
| 8 | How do I program a board such as the Pico? |
| 9 | How does the running circuit work? |
| 10 | How do I calculate exact curves with SPICE? |
| 11 | How do I draw the board? |
| 12 | How do the auto placer and the auto router work? |
| 13 | What does each message of the checks mean? |
| 14 | Which files does the factory get? |
| 15 | How do I look at the board in 3D? |
| 16 | What do the other tools do? |
| 17 | How do I change settings and keys? |
| 18 | What does each command do? |
| 19 | What can EECaS not do? |
| 20 | What do I do when something goes wrong? |
| 21 | What does this word mean? |

Three more manuals are in the Help menu: **Making Parts**, **Behavior Language**, and **RP2040 Reference**.

## 1.3 How it is written

| Sign | Meaning |
|---|---|
| CAUTION | Something can be lost, or a result can be wrong. Read it before you go on |
| NOTE | Something that helps, or that is easy to miss |
| **File > Save Project** | The command **Save Project** in the menu **File** |
| **Ctrl+S** | Hold **Ctrl** and press **S** |
| `name.prj` | A file, or a text to type as it is |
| 1. 2. 3. | Steps. Do them in this order |

The keys in this manual are the ones of a new installation. **Edit > Preferences > Shortcuts** shows the ones that are set now.

## 1.4 Words that are always used the same way

| Word | Meaning |
|---|---|
| Part | Anything that is placed on a sheet and has pins |
| Symbol | The drawing of a part in the schematic |
| Footprint | The copper pads and the print of a part on the board |
| Net | All pins that are joined with each other |
| Chip | An RP2040 or an AVR processor that runs a program here |
| Digital simulation | The circuit that runs live while you watch it, see chapter 9 |
| SPICE simulation | The calculation with ngspice, see chapter 10 |

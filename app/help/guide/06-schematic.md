# 6. Drawing a schematic

The Playground and the Schematic have the same tools. Tools for sheets inside sheets are in the Schematic only.

## 6.1 Placing parts

There are four ways. All of them end with a part that hangs on the mouse.

| Way | Good for |
|---|---|
| Press **A**, type a few letters, click the part | One part |
| Right click on the sheet, **Add Part** | One part, from a short list at the mouse |
| **Place > Library Manager**, tick several parts, **Place on the sheet** | Many parts, one after the other |
| **Ctrl+D** or **Ctrl+C** and **Ctrl+V** | Another one of the same |

While a part hangs on the mouse:

| Key | Effect |
|---|---|
| R, Shift+R | Turn left, turn right |
| X, Y | Mirror horizontally, vertically |
| Click | Put it down |
| Shift and click | Put it down and go on with another one of the same |
| Esc | End |

Parts get their number by themselves: R1, R2, and so on.

## 6.2 Wires

1. Press **W**, or click a pin.
2. Click where a corner should be. You can leave this out: the wire finds a way with right angles.
3. Click the pin or the wire where it ends. A double click ends it anywhere.

| Key while drawing | Effect |
|---|---|
| / | The wire goes the other way first |
| Backspace | Takes the last corner back |
| Esc | Drops the wire |

Two wires that cross are **not** joined. Where a wire ends on another one they are joined, and a dot shows it. **J** places a junction. A double click on a wire adds a junction there or takes it away.

A part that is moved with **G** takes its wires along. With **M** it leaves them.

## 6.3 Names of nets

Two wires with the same label are joined without a line between them.

| Label | Key | Joins wires |
|---|---|---|
| Label | L | On the same sheet |
| Global label | Shift+L | On all sheets |
| Sheet label | H | With a pin of the sheet symbol, one level above |
| Class label | - | It gives the net its net class. It joins nothing |
| Power symbol, such as +3V3 or GND | - | On all sheets |
| Net label from the strip | - | On all sheets of the project |

## 6.4 Buses

A bus is one thick line for many nets.

1. Press **B** and draw the bus.
2. Give it a label with a range or a list of names, such as `D[0..7]` or `{SDA SCL}`.
3. Press **Z** to place entries, and draw a wire from each entry.
4. Give each wire the label of its net, such as `D3`.

A wire on a bus belongs to the net that its label names. A wire without a label is reported by the electrical check.

## 6.5 Several sheets

| Aim | Steps |
|---|---|
| Another sheet beside the first | **Place > Add Sheet**, or the plus beside the names of the sheets. A double click on a name changes it |
| A sheet inside a sheet | Press **S** and draw a box. Double-click the box to open the sheet inside |
| A connection into such a sheet | Place a sheet label (**H**) in the inner sheet. Then choose **Place > Update Sheet Pins** in the outer one: the box gets a pin with that name |

## 6.6 Drawing and text

The button **Text, shapes and pictures** and the menu **Draw** have text, text box, table, lines, rectangle, polygon, circle, ellipse, arc, curve, rule area and picture. They have no electrical meaning, except the rule area.

A **rule area** gives all wires inside it a net class.

## 6.7 Pins that stay free

Press **Q** and click a pin that is not connected on purpose. It gets a cross, and the electrical check does not report it.

## 6.8 Changing many things at once

| Command | What it does |
|---|---|
| Edit > Find And Replace (Ctrl+F) | Finds texts, values, references and labels on all sheets, with the options **Match case**, **Whole words** and **Pins too**. It can replace them |
| Edit > Edit Fields | A table with all fields of all parts. **Equal parts on one line** changes all of a kind at once |
| Edit > Number Parts | New numbers for all parts or the selected ones, row by row or column by column. The numbers can start at 1, or at 101 or 1001 for the first sheet. The board keeps its parts |
| Edit > Net Classes | Track width, distance and via size for groups of nets. A pattern such as `VBUS*` says which nets belong to a class |

## 6.9 Seeing one net

Press **`** (the key left of 1) and click a wire. The whole net lights up on the sheet. **Esc** ends it.

# 4. The window

## 4.1 The tabs

One project has two drawings of the same circuit, one board, and a view in 3D. A change in one of the two drawings is made in the other one too, and the board follows.

| Tab | Key | What it is for |
|---|---|---|
| Playground | Ctrl+1 | Try the circuit. Parts look like the real ones, lamps shine, buttons can be pressed |
| Schematic | Ctrl+2 | The drawing on paper, with symbols, labels and several sheets |
| PCB | Ctrl+3 | The board: footprints, tracks, areas |
| 3D | Ctrl+4 | The finished board from all sides |

Buttons and switches react to the mouse in the Playground only. In the Schematic a click selects them.

## 4.2 The toolbar at the top

| Group | Buttons |
|---|---|
| File | New, Open, Save |
| Undo | Undo, Redo |
| View | Zoom in, Zoom out, Zoom to fit |
| Selection | Rotate left, Rotate right, Mirror horizontally, Mirror vertically |
| Parts | New custom part, Edit the selected part, Library Manager |
| Chip | The list of chips on the sheet, Load firmware |
| Simulation | Run or pause, Reset run, Step with its time and unit, Speed |
| Panels | Console, Code editor |

The list of chips says which chip the code editor, the console and **Load firmware** belong to. A click on a chip on the sheet chooses it too.

## 4.3 The strip of tools

The strip beside a drawing has the tools for it. A tool stays in use until you choose another one or press **Esc**. A button with a small corner opens a list or a panel.

Hold the mouse still over a button to read what it does and which key it has.

## 4.4 The panels

| Panel | Where | What it shows |
|---|---|---|
| Properties | Right, in Playground and Schematic | The values of what is selected |
| Code editor (F10) | Right, in the Playground | The program of the chosen chip |
| Console (F9) | Bottom, in the Playground | What the program of the chosen chip prints. What you type goes to the chip |
| Debugger | Under the code editor, after **Ctrl+F7** | Where the program is held, the called functions, variables and registers, see 8.8 |
| Board, Layers, Nets | Right, in the PCB tab | Sizes and rules, the layers that are shown, the list of nets |
| Line at the bottom | All tabs | Messages, the state and time of the simulation, short circuits, the place of the mouse |

## 4.5 Moving around with the mouse

| Action | Playground, Schematic | PCB | 3D |
|---|---|---|---|
| Wheel | Zoom at the mouse | Zoom at the mouse | Zoom at the mouse |
| Drag with the right or middle button | Move the view | Move the view | Move the view |
| Drag with the left button from an empty place | Select what is in the box | Select what is in the box | Turn the board |
| Click with the right button | Menu | Ends the tool | - |
| Shift or Ctrl and click | Add to the selection, or take away | Add to the selection, or take away | - |
| Home | Show everything | Show everything | Show everything |

In the 3D tab, the arrow keys and a drag with **Shift** move the view as well.

## 4.6 Selecting with the lasso

1. Click the lasso in the strip.
2. Draw around the things with the left button held down.

If you go clockwise, only what is completely inside is selected. If you go the other way, everything that the line touches is selected too.

## 4.7 The start panel

It appears when EECaS starts, and with **File > Start Page**.

| Element | What it does |
|---|---|
| New project, Open project, User guide | What they say |
| Last projects | Up to 20 projects that were opened or saved, with a picture of the schematic and of the board |
| Programs, Simulation, Circuit boards | 11 examples in three groups |
| Open | Opens the chosen one. A double click does it too |
| Remove from the list | The project is no longer listed. The file stays where it is |
| Show this at the start | Off: EECaS starts with an empty sheet |

# 14. Files for the factory

The last button of the strip on the PCB tab opens a window with all formats.

1. Run the rule check, and repair what it finds.
2. Open **Files for the factory** and choose the format.
3. For PDF, SVG and DXF, choose the layers.
4. Save. The line at the bottom says how many problems the rule check has found.
5. Look at Gerber files in **Tools > Gerber Viewer**.

| Format | Ending | For |
|---|---|---|
| Gerber and drill | `.zip` | Every board factory. Copper, masks, silkscreen, holes, netlist for the test, parts list and positions |
| Panel of several boards | `.zip` | Several copies in one frame, see 14.3. The files of Gerber and drill for all of them |
| IPC-2581 (revision C) | `.xml` | The whole board in one file |
| ODB++ (version 8.1) | `.zip` | The whole board as a job |
| Netlist for the board test (IPC-D-356A) | `.d356` | The electrical test of bare boards |
| Part positions | `.csv` | Machines that place parts |
| Parts list | `.csv` | Buying the parts |
| Interactive parts list | `.html` | Soldering by hand, see 14.4 |
| PDF, SVG | `.pdf`, `.svg` | Printing and looking. Options: black, seen from the back, each layer on its own page |
| DXF | `.dxf` | A case or a front panel in a CAD program |
| STEP | `.step` | The board with its parts as a 3D model |
| IGES | `.igs` | The same for older CAD programs. It has surfaces, no solid bodies. Take STEP if you can |
| Specctra | `.dsn` | Another router program, see 12.3 |

## 14.1 Save your settings

If you need the same outputs again and again:

1. Choose the format, the layers and the options.
2. Type a name and press **Keep**.
3. Repeat this for each output.
4. Press **Make all saved** and choose a folder. All of them are written there.

A click on a saved line brings its settings back. **Remove** deletes the line. The settings belong to this computer and are there in every project.

## 14.2 How far they have been checked

| Format | Check |
|---|---|
| Gerber, drill | Tests of EECaS, and its own viewer |
| IPC-2581 | 7 demo boards of KiCad are valid against the official schema |
| ODB++ | The references inside the job are right on 7 demo boards. No other ODB++ program has opened it yet |
| STEP | 3 demo boards were opened in FreeCAD, and all bodies are valid |
| IGES | 5 files were opened in FreeCAD and compared with their STEP file. The surfaces have the same size within 0.1 %. One file had 21 of 5,243 surfaces fewer |
| Specctra | The wiring of 7 demo boards came back unchanged. No other router program has read it yet |

CAUTION: No board that was made from these files has been reported yet. Look at the preview of your factory before you pay, and order a small number first.

## 14.3 Several boards on one panel

Small boards are cheaper and easier to place if the factory makes several in one piece.

1. Choose **Panel of several boards**.
2. Type how many are side by side and below each other. The picture shows the panel and its size.
3. Set the width of the slot, of the frame, and the tabs on each side of a board.
4. Save.

- A slot goes around each board. The tabs hold it. A row of 0.5 mm holes at the edge of the board is where a tab breaks off.
- The three fiducials are round marks of copper in the frame. A machine that places parts finds the panel by them.
- In the parts list and the part positions, R1 of the second board is **R1_2**.
- The zip has no netlist for the board test, because that one describes a single board.

CAUTION: Keep tracks and parts about 1 mm away from the edge where a tab breaks off. A part that sticks out over the edge, such as a USB socket, can meet the next board: make the slot wider.

## 14.4 Interactive parts list

A web page with the parts list and a picture of the board. It opens in any browser, also on a tablet beside the soldering iron, and needs no internet.

| To | Do this |
|---|---|
| See where parts go | Click a line. All of its parts light up on the board |
| Find a part in the list | Click it on the board |
| Go to the next line | Down key |
| Mark a line as soldered | Tick **Done**, or press the space bar |
| Mark what you have | Tick **Have** |

The browser remembers the ticks for this board. Some browsers do not do that for a page that is opened as a file.

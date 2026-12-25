# 15. The board in 3D

Press **Ctrl+4**. The view shows the board as it is now.

## 15.1 Moving

| Action | Effect |
|---|---|
| Drag with the left button | Turn |
| Drag with the right or middle button, or with Shift | Move |
| Wheel | Zoom |
| Z, Shift+Z | From the top, from the bottom |
| X, Shift+X | From the right, from the left |
| Y, Shift+Y | From the front, from the back |
| F | The other side |
| Arrow keys | Move |
| Click a part | Chooses it, and shows its name, value and footprint |

## 15.2 Buttons

| Button | What it does |
|---|---|
| Look from a side, Turn the board, Other side | As the keys |
| With or without perspective | Perspective, or parallel for measuring by eye |
| Grid | None, 1, 2, 5 or 10 mm |
| Reload | Reads the board and the model files again |
| Save a picture | A PNG file |
| STEP file | The board and its parts for a CAD program. IGES is in **Files for the factory**, see chapter 14 |
| Folder with 3D models | Where the folders such as `Resistor_SMD.3dshapes` are |

The panel **Show** hides and shows copper, mask, print and parts.

## 15.3 Models of the parts

EECaS reads STEP and VRML files (`.step`, `.stp`, `.wrl`), as they are named in the footprint. If KiCad is installed, its models are found without a setting.

The parts of EECaS bring their models along: resistors, capacitors, LEDs, chips, headers, the Pico and the five Arduino boards. They need no KiCad.

NOTE: The Arduino models have the size, holes and headers of the real boards. Small parts can stand elsewhere than on yours, as makers change them.

For the other parts of KiCad's libraries, install KiCad, or copy its folder `3dmodels` into the folder `libraries` of EECaS.

A part without a model file gets a simple body that follows from the name of its footprint. Its height is a guess.

CAUTION: Do not take the height of a simple body for the design of a case. Use the datasheet.

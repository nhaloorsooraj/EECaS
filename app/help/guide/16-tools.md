# 16. The other tools

They are in the menu **Tools** and need no project. Plugins (16.5) have a menu of their own.

## 16.1 Calculator

Choose a page on the left and type values. The result appears at once. If a page has **Work out**, choose the value that you want, and the others are given. **Start values** sets the page back, **Copy** copies the result as text.

Values can have a unit letter, such as `4k7`, `4.7k` or `100n`.

CAUTION: The formulas are approximations, and each page says for what range. The page for mains insulation does not replace the standard.

### Parts

| Page | What it calculates | Values |
|---|---|---|
| Regulator | The two resistors that set the voltage of a regulator. | Regulator, Output voltage (V), Reference voltage (V), Tolerance of the reference (%), R1 (Ohm), R2 (Ohm), Tolerance of R1 and R2 (%), Current of the adjust pin (uA) |
| Voltage divider | Finds pairs of standard resistors for a divider. | Input voltage (V), Output voltage (V), R1 and R2 together (Ohm), Series |
| Resistor from others | Makes a resistor of two, three or four standard ones. | Wanted (Ohm), Series, Without these |
| Colour code | The rings of a resistor. | Resistor (Ohm), Tolerance |
| E series | Standard values of one decade. The next value up and down for a number of your own is above the table. | Value, Series |
| Wire | Resistance, loss and current of a round wire. | Size, Diameter, if it is another (mm), Metal, Temperature of the wire (°C), Length, both ways (m), Current (A), Allowed current per mm² (A) |

### Board

| Page | What it calculates | Values |
|---|---|---|
| Track width | How wide a track must be for its current (IPC-2221). Good up to 35 A, 100 °C rise and 10 mm. | Current (A), Width (mm), It may get warmer by (°C), Copper thickness (um), Length (mm), Layer |
| Via | What a via does to current and signals. | Hole (mm), Copper in the hole (um), Length (mm), Pad (mm), Opening in the planes (mm), Impedance of the line (Ohm), Current (A), Permittivity of the board, It may get warmer by (°C), Rise time of the signal (ns) |
| Melting current | When a track melts like a fuse. For short times only: the heat that leaves the track is not counted. | Current (A), Time (s), Width (mm), Copper thickness (um), Temperature before (°C), Melting point (°C) |
| Distance by voltage | Least distance between copper (IPC-2221, table 6-1). | Voltage, peak or DC (V) |
| Insulation for mains | Clearance through air and creepage along the surface (IEC 60664-1:2020). It does not replace the standard, and coated boards and high frequencies need its other parts. | Mains or rated voltage (V), Working voltage, RMS (V), Repeated peak voltage (V), Highest surge, if known (V), Overvoltage category, Insulation, Pollution degree, Material group, Surface, Altitude (m), Shape of the parts |
| Classes of boards | What makers call class 1 to 6: the least sizes in mm. | - |
| Metals that touch | Voltage between two metals in contact. Above 0.3 V the one that is less noble corrodes, sooner when it is damp. | First metal, Second metal |

### Radio

| Page | What it calculates | Values |
|---|---|---|
| Attenuator | Resistors that make a signal smaller and keep the impedance. | Circuit, Attenuation (dB), Input impedance (Ohm), Output impedance (Ohm) |
| Wavelength | Of a signal in air and in a board. | Frequency (MHz), Permittivity, Permeability |

### Lines

| Page | What it calculates | Values |
|---|---|---|
| Track over a plane | A track on the outside, with a ground plane under it (microstrip). | Impedance (Ohm), Width (mm), Height of the board (mm), Copper thickness (um), Solder mask on it, thickness (um), Roughness of the copper (um), Height of a metal cover, if there is one (mm), Permittivity of the board, Loss factor of the board, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Track between planes | A track inside the board, between two ground planes (stripline). | Impedance (Ohm), Width (mm), Distance between the planes (mm), From the track to the nearer plane (mm), Copper thickness (um), Permittivity of the board, Loss factor of the board, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Pair over a plane | Two tracks for a differential signal such as USB, over a ground plane. | Differential impedance (Ohm), Width (mm), Gap (mm), Height of the board (mm), Copper thickness (um), Solder mask on it, thickness (um), Permittivity of the board, Loss factor of the board, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Pair between planes | Two tracks for a differential signal, between two ground planes. | Differential impedance (Ohm), Width (mm), Gap (mm), Distance between the planes (mm), From the tracks to the nearer plane (mm), Copper thickness (um), Permittivity of the board, Loss factor of the board, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Track beside ground | A track with ground on both sides (coplanar waveguide). | Impedance (Ohm), Width (mm), Gap (mm), Height of the board (mm), Copper thickness (um), Under it, Solder mask on it, thickness (um), Permittivity of the board, Loss factor of the board, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Coaxial cable | Impedance and loss of a round cable. | Impedance (Ohm), Inner diameter (mm), Outer diameter (mm), Permittivity inside, Loss factor inside, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Twisted pair | Impedance and loss of two twisted wires. | Impedance (Ohm), Diameter of the wire (mm), With its insulation (mm), Turns for each m, Permittivity around it, Permittivity inside, Loss factor inside, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |
| Waveguide | A rectangular metal tube. | Impedance (Ohm), Width (mm), Height (mm), Permittivity inside, Loss factor inside, Resistivity of the metal, in Ohm m, Frequency (GHz), Length (mm) |

## 16.2 Gerber viewer

It shows the files that go to a factory: Gerber (`.gbr` and the other usual endings), drill files, zip files, and job files (`.gbrjob`).

| Button | What it does |
|---|---|
| The files of the board in this project | Makes the files of the open board and shows them. Nothing is saved |
| Open | Opens files. You can also drop them on the window |
| Reload | Reads the files again |
| Close all files | Empties the window |
| See everything, From the other side | As they say |
| What is shown | Options for the picture |
| Compare | Puts the shown layers over each other in different colours. Where two layers are the same, they are yellow |
| Apertures | The shapes that a file uses, and its text |
| Make a KiCad board of it | Writes a `.kicad_pcb` with the copper as drawings |
| Measure | Distance between two points |
| Highlight | Lights up a part, a net, a purpose or an aperture, if the files name them |

## 16.3 Drawing sheet editor

It changes the frame and the title block around a drawing, as a file `.kicad_wks`.

1. Choose **Tools > Drawing Sheet Editor**. It shows the frame that is used now.
2. Place lines, boxes, texts and pictures. A corner of the paper is the origin of each item, so that the frame fits every paper size.
3. The button **The first sheet, or the others** shows items that are only on some sheets.
4. Press **Use in this project**, or save the frame as a file.

## 16.4 Picture converter

It makes outlines of a picture, for a logo on a board.

1. Choose **Tools > Picture Converter** and open a picture, or drop one on the window.
2. Move **Black if darker than** until the outlines are right. **Take the light parts** turns black and white around.
3. Type the width in mm.
4. Choose what to make, and the layer.
5. Press **Make it**.

| Make | Result |
|---|---|
| Footprint in the library | A footprint that you can place as a part |
| Drawing on this board | The outlines on a layer of the open board |
| Symbol in the library | A symbol for the schematic |
| Part of the drawing sheet | The outlines in the frame |
| Reference picture on this board | The picture itself, to draw over it. The factory does not get it |

Pictures can be PNG, JPG, BMP, WebP or SVG.

## 16.5 Plugins

A plugin adds commands to the menu **Plugins**. Two come with EECaS: links to KiCad and FreeCAD. Every plugin is off until you allow it.

1. Choose **Plugins > Manage Plugins**.
2. Click the plugin, and tick **Allow this plugin to run**.

If a file of the plugin changes, it is off again until you allow it once more.

CAUTION: A plugin is a program and can do all that you can do on this computer. Only allow plugins from people that you trust.

### KiCad link

| Command | What it does |
|---|---|
| Open Project In KiCad | Saves the KiCad project and opens it there |
| Read Changes From KiCad | Reads the project again, after you saved it in KiCad |
| Put Button Into KiCad | Adds the button **Edit in EECaS** to the PCB editor of KiCad 9 or newer |

The button saves the board, opens it in EECaS, and reads it again when you close EECaS. To get the button:

1. Choose **Put Button Into KiCad**.
2. In KiCad, open **Preferences > Preferences > Plugins** and switch on the KiCad API. It is off at first.
3. Start KiCad again. The first time it loads the package `kicad-python` from the internet, which takes about a minute. Then the green button is at the end of the upper toolbar.

CAUTION: Close the schematic in KiCad first. EECaS saves the schematic too, and KiCad's open copy would write over it.

### FreeCAD link

| Command | What it does |
|---|---|
| Put Workbench Into FreeCAD | Adds the workbench **EECaS** to FreeCAD, after its next start |
| Send Board To FreeCAD | Sends the board with its parts. In FreeCAD, **Get board** shows it, and replaces the one from before |
| Take Outline From FreeCAD | Takes the outline and the cutouts of the board. In FreeCAD, select a sketch or a flat face in the XY plane first, and choose **Send outline** |

### Your own plugin

**Open the plugin folder** shows where plugins belong. Each has a folder with two files. `plugin.json` says what it is:

```
{ "name": "Count", "version": "1.0", "about": "Counts the parts" }
```

`plugin.gd` is the program, in GDScript, the language of Godot:

```
extends EecasPlugin

func commands() -> Dictionary: return { "Count Parts": count }

func count() -> void: say("%d parts" % board().refs().size())
```

`board()` is the board, `sheet()` the schematic, and `app` the window of EECaS. Call `board_changed()` after you change the board: it shows, and can be undone.

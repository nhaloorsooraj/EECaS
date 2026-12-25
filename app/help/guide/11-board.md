# 11. The board (PCB)

The board follows the schematic: its parts, their footprints and their nets come from there. Parts are added and deleted in the schematic, not on the board.

## 11.1 The order of work

1. Give each part its footprint. Common parts of KiCad without one get a usual footprint, for example a resistor with wires. Check it, and the direction of diodes: they get the footprint of a resistor, which has no mark for the cathode.
2. Set the board: number of copper layers, track width, least distance (11.2).
3. Draw the outline.
4. Place the parts.
5. Draw the tracks.
6. Fill the areas.
7. Run the rule check (chapter 13).
8. Write the files for the factory (chapter 14).

After a change in the schematic the panel lists what changed. **OK** closes the list.

## 11.2 Sizes and rules

| Where | What |
|---|---|
| Panel **Board** | Copper layers (1 to 32), track width, width of power tracks, least distance, via size, via hole, kind of vias, what a new track does with others |
| **Inspect > Board Setup** | The least values that the factory can make: thinnest track, least distance, smallest hole, distance to the edge, copper around a hole, thickness of the board. Your own rules |
| **Edit > Net Classes** | Sizes for groups of nets |

NOTE: Ask your factory for its least values, and type them into **Board Setup** before you draw.

Your own rules are written as in KiCad. The last rule that fits wins:

```
(rule "power is wide"
  (condition "A.NetClass == 'Power'")
  (constraint track_width (min 0.5mm)))
```

| Can be checked | Is read, but not checked |
|---|---|
| clearance, track_width, via_diameter, hole_size, annular_width, diff_pair_gap, edge_clearance, disallow | All others. The rule check names them |

The auto router and the tracks that you draw follow the rules of the left column too. A pair takes its gap from diff_pair_gap.

## 11.3 Tools

| Button | What it does |
|---|---|
| Select | Select and move. A part takes its tracks along |
| Lasso | See 4.6 |
| Pads | Places single pads, makes a pad of drawings, or drawings of pads |
| Draw tracks (W) | See 11.4 |
| Differential pair | Two tracks side by side, for nets that end with P and N, or with + and - |
| Length | Gives a track waves until it has the wanted length. For one track, a pair, or the two tracks of a pair to each other |
| Vias (V) | A hole that joins the layers |
| Copper area | See 11.5 |
| Edge of the board | A rectangle, or a line around the parts. Move its corners with **Select** |
| Lines and shapes | Line, rectangle, circle, arc, polygon, curve, point |
| Text | Text, text box, table, barcode |
| Dimensions | Across or up and down, along two points, middle of a circle, radius, pointer with a text |
| Delete | Deletes what is clicked |
| Auto place, Auto route | See chapter 12 |
| Arrange | Lines up, spreads, groups, locks, moves by a number, puts in a grid or a circle |
| Constraints | Holds drawings to each other: horizontal, parallel, same size, and so on |
| Round corners and teardrops | Rounds the corners of the selected tracks, or widens tracks at pads |
| Layer | The layer that is drawn on |
| Grid | 2.54 to 0.1 mm |
| Light up a net (`) | Shows all copper of a net |
| Measure | Distance between two points |
| Place of 0, 0 | For the factory files, or for the grid |
| Rule check | See chapter 13 |
| Files for the factory | See chapter 14 |

## 11.4 Tracks

1. Press **W** and click a pad. A thin line shows where its net goes.
2. Click for each corner.
3. Click a pad or a track of the same net. The track is finished.

| Key while drawing | Effect |
|---|---|
| V | Places a via and goes on on the other side |
| / | The corner goes the other way |
| F | Finishes the track to its goal, if there is a way |
| Backspace | Takes the last piece back |
| Double click | Ends the track here |
| Esc | Drops the track |

What happens with other tracks in the way is set in the panel: **Push other tracks aside**, **Go around other tracks**, or **Only show what is in the way**.

## 11.5 Copper areas

| Choice | Steps |
|---|---|
| Fill this side with GND | One click fills the whole side |
| Draw an area | Click a pad of its net, click the corners, double-click the last one |
| Draw a keep-out area | Click the corners. The panel says what is not allowed in it: tracks, vias, areas, pads, parts |
| Draw an area with its own track width and distance | Click the corners. See 11.9 |

Press **B** to fill all areas again after a change. A selected area has its own values: layers, how it joins pads, priority, distance, least width, and vias every so many mm.

## 11.6 Layers

The page **Layers** shows and hides each layer. **PageUp** is the front copper, **PageDown** the back, **+** and **-** go to the next one.

| Layer | What it is |
|---|---|
| Copper | Tracks, pads and areas |
| Silkscreen | The print on the board |
| Mask | Openings in the solder mask |
| Paste | Openings in the stencil for solder paste |
| Glue | Dots of glue that hold parts |
| Assembly, Courtyard | The body of the part, and the room it needs |
| Drawings, Comments, Eco, Margin | For your own notes. The factory does not get copper from them |
| Edge | The outline of the board |

## 11.7 Keys that differ from the drawings

On the PCB tab these keys have their own meaning: **F** puts the selected parts on the other side, **V** places a via, **B** fills areas, **W** draws a track, **X** and **Y** put a part on the other side.

## 11.8 Vias on boards with many layers

The panel **Board** has three kinds of vias:

| Kind | Joins | Cost |
|---|---|---|
| Vias through all layers | All layers | The usual kind |
| Vias only between two layers | The two layers that you change between | More |
| Laser micro-vias to the next layer | Two layers that lie beside each other. They are small, so they fit between the pads of dense chips | The most. Not every factory makes them |

With micro-vias the panel shows two more fields, their size and their hole. The least values are in **Inspect > Board Setup**, and a net class can have its own. The drill files have a file of their own for each pair of layers.

## 11.9 Areas with their own sizes

Under a dense chip tracks must often be thinner than on the rest of the board.

1. Choose **Copper area > Draw an area with its own track width and distance**.
2. Click the corners, and double-click the last one.
3. Give the area a name, and type distance, track width, via size and via hole. A 0 means: as on the rest of the board.

New tracks get these sizes when they start in the area. The tool for tracks, the auto router and the rule check use them. The area is saved as a rule area with rules of KiCad, so KiCad knows it too.

"""Makes usb_b.step, a USB-B socket as on the Arduino Uno and Mega: KiCad has no model of one.
   freecadcmd usb_b.py      (writes to the folder in OUT)
X along the edge of the board, Y into the board, Z up. 0 is the middle of the front, on top of the board."""
import os

import FreeCAD
import Part
from FreeCAD import Vector as V

WIDE, DEEP, HIGH = 12.0, 16.1, 10.9      # mm, of the metal case
OPEN_WIDE, OPEN_HIGH, BEVEL = 8.45, 7.78, 1.63      # of the mouth, from the USB standard

case = Part.makeBox(WIDE, DEEP, HIGH, V(-WIDE / 2, 0, 0)).cut(Part.makeBox(WIDE - 0.6, DEEP, HIGH - 0.6, V(-WIDE / 2 + 0.3, -0.3, 0.3)))
low = (HIGH - OPEN_HIGH) / 2
w = OPEN_WIDE / 2
mouth = [(-w, low), (w, low), (w, low + OPEN_HIGH - BEVEL), (w - BEVEL, low + OPEN_HIGH), (BEVEL - w, low + OPEN_HIGH), (-w, low + OPEN_HIGH - BEVEL)]
hole = Part.Face(Part.makePolygon([V(x, 0.2, z) for x, z in mouth + mouth[:1]])).extrude(V(0, 9, 0))
inside = Part.makeBox(WIDE - 0.6, DEEP - 0.5, HIGH - 0.6, V(-WIDE / 2 + 0.3, 0.2, 0.3)).cut(hole)
tongue = Part.makeBox(5.6, 9, 3.2, V(-2.8, 0.7, HIGH / 2 - 1.6))
inside = inside.fuse(tongue).removeSplitter()
pins = [Part.makeCylinder(0.45, 3.2, V(x, DEEP - 6.1 + y, -3)) for y in (0, 2) for x in (-1.25, 1.25)]
feet = [Part.makeBox(0.4, 2, 3.2, V(x - 0.2, DEEP - 9.8, -2.8)) for x in (-6.0, 6.0)]
gold = [Part.makeBox(1.0, 6.5, 0.1, V(x - 0.5, 1.2, z)) for x in (-1.25, 1.25) for z in (HIGH / 2 + 1.6, HIGH / 2 - 1.7)]

doc = FreeCAD.newDocument("usb")
things = []
for name, shape, colour in [("case", Part.makeCompound([case] + feet), (0.8, 0.8, 0.82)), ("inside", inside, (0.93, 0.93, 0.9)), ("contacts", Part.makeCompound(pins + gold), (0.86, 0.74, 0.45))]:
    thing = doc.addObject("Part::Feature", name)
    thing.Shape = shape
    thing.addProperty("App::PropertyColor", "Colour")
    thing.Colour = colour
    things.append((thing, colour))
doc.recompute()
import ImportGui  # noqa: E402  the one that writes colours
for thing, colour in things:
    thing.ViewObject.ShapeAppearance = [FreeCAD.Material(DiffuseColor=colour)]
ImportGui.export([t for t, _ in things], os.path.join(os.environ["OUT"], "usb_b.step"))

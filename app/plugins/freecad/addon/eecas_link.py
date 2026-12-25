"""Exchanges files with EECaS: board.step comes from there, outline.json goes there."""
import json
import math
import os

import FreeCAD

GROUP = "EECaS_board"
SMOOTH = 0.01  # mm that a curve may differ from its lines
FLAT = 1e-4


def exchange():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "eecas.json"), encoding="utf-8") as file:
        return json.load(file)["exchange"]


def _all_in(thing):
    out = []
    for one in getattr(thing, "Group", []):
        out += _all_in(one) + [one]
    return out


def get_board(path=None):
    """Puts the board into the open document. One that is there from before is replaced."""
    import Import

    path = path or os.path.join(exchange(), "board.step")
    if not os.path.exists(path):
        raise RuntimeError("There is no board. In EECaS choose Plugins, Send Board To FreeCAD")
    doc = FreeCAD.ActiveDocument or FreeCAD.newDocument("Board")
    group = doc.getObject(GROUP)
    if group:
        for name in [one.Name for one in _all_in(group)]:
            if doc.getObject(name):
                doc.removeObject(name)
    else:
        group = doc.addObject("App::DocumentObjectGroup", GROUP)
        group.Label = "Board from EECaS"
    before = {one.Name for one in doc.Objects}
    Import.insert(path, doc.Name)
    new = [one for one in doc.Objects if one.Name not in before]
    inside = {child.Name for one in new for child in getattr(one, "OutList", [])}
    group.addObjects([one for one in new if one.Name not in inside])
    doc.recompute()
    return group


def rings_of(shape):
    """The outline first, then the cutouts, as lists of [x, y] in mm."""
    wires = [wire for wire in shape.Wires if wire.isClosed()]
    if not wires:
        raise RuntimeError("Select a sketch or a face with a closed line")
    box = shape.BoundBox
    if box.ZLength > FLAT:
        raise RuntimeError("The outline has to lie flat, in the XY plane")

    def size(wire):
        return wire.BoundBox.XLength * wire.BoundBox.YLength

    wires.sort(key=size, reverse=True)
    whole = wires[0].BoundBox
    rings = []
    for wire in wires:
        b = wire.BoundBox
        if b.XMin < whole.XMin - FLAT or b.XMax > whole.XMax + FLAT or b.YMin < whole.YMin - FLAT or b.YMax > whole.YMax + FLAT:
            raise RuntimeError("One line lies outside of the largest one. A board has one outline, with cutouts in it")
        rings.append([[round(x, 5), round(y, 5)] for x, y in _joined([_points(edge) for edge in wire.OrderedEdges])])
    return rings


def _points(edge):
    if "Line" in type(edge.Curve).__name__:
        points = [edge.valueAt(edge.FirstParameter), edge.valueAt(edge.LastParameter)]
    else:
        points = edge.discretize(Deflection=SMOOTH)
    return [(p.x, p.y) for p in points]


def _joined(pieces):
    """One ring of the pieces, which follow each other, but may each run either way."""
    if len(pieces) > 1 and min(math.dist(pieces[0][0], end) for end in (pieces[1][0], pieces[1][-1])) < FLAT:
        pieces[0].reverse()
        # Two pieces touch at both ends, then either way is right.
    ring = []
    for piece in pieces:
        if ring and math.dist(ring[-1], piece[0]) > math.dist(ring[-1], piece[-1]):
            piece.reverse()
        ring += [p for k, p in enumerate(piece) if k or not ring]
    return ring[:-1] if math.dist(ring[0], ring[-1]) < FLAT else ring


def send_outline(shape, folder=None):
    folder = folder or exchange()
    rings = rings_of(shape)
    os.makedirs(folder, exist_ok=True)
    path = os.path.join(folder, "outline.json")
    with open(path + ".new", "w", encoding="utf-8") as file:
        json.dump({"unit": "mm", "rings": rings}, file)
    os.replace(path + ".new", path)
    return rings


def _selected_shape():
    import FreeCADGui

    for one in FreeCADGui.Selection.getSelectionEx():
        for sub in one.SubObjects:
            if sub.ShapeType == "Face":
                return sub
        if hasattr(one.Object, "Shape"):
            return one.Object.Shape
    raise RuntimeError("Select a sketch or a flat face first")


class _Command:
    def __init__(self, title, about, work):
        self.title, self.about, self.work = title, about, work

    def GetResources(self):
        return {"MenuText": self.title, "ToolTip": self.about}

    def IsActive(self):
        return True

    def Activated(self, *_):
        try:
            FreeCAD.Console.PrintMessage("EECaS: %s\n" % self.work())
        except Exception as error:
            FreeCAD.Console.PrintError("EECaS: %s\n" % error)
            from PySide import QtGui

            QtGui.QMessageBox.warning(None, "EECaS", str(error))


def _get():
    import FreeCADGui

    get_board()
    FreeCADGui.SendMsgToActiveView("ViewFit")
    return "The board is here"


def _send():
    rings = send_outline(_selected_shape())
    return "Outline sent, with %d cutouts. In EECaS choose Plugins, Take Outline From FreeCAD" % (len(rings) - 1)


def add_commands():
    import FreeCADGui

    FreeCADGui.addCommand("EECaS_Get", _Command("Get board", "Puts the board from EECaS into this document", _get))
    FreeCADGui.addCommand("EECaS_Send", _Command("Send outline", "Sends the selected sketch or flat face to EECaS as the outline of the board", _send))
    return ["EECaS_Get", "EECaS_Send"]

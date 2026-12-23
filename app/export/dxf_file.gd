class_name DxfFile
## Writes layers of a board as DXF (R12, which every CAD program reads), in mm. Y goes up there.

static func text(board: PcbBoard, layers: Array) -> String:
	var origin := PcbBoard.vec(board.rules.origin)
	var out := PackedStringArray(["0", "SECTION", "2", "HEADER", "9", "$ACADVER", "1", "AC1009", "9", "$INSUNITS", "70", "4", "0", "ENDSEC", "0", "SECTION", "2", "TABLES",
		"0", "TABLE", "2", "LTYPE", "70", "1", "0", "LTYPE", "2", "CONTINUOUS", "70", "0", "3", "Solid", "72", "65", "73", "0", "40", "0.0", "0", "ENDTAB", "0", "TABLE", "2", "LAYER", "70", str(layers.size() + 1)])
	for name in layers + ["Holes"]: out.append_array(["0", "LAYER", "2", _name(name), "70", "0", "62", str(1 + (layers + ["Holes"]).find(name) % 7), "6", "CONTINUOUS"])
	out.append_array(["0", "ENDTAB", "0", "ENDSEC", "0", "SECTION", "2", "ENTITIES"])
	for layer in layers:
		for s in BoardPlot.shapes(board, layer):
			if s[0].size() == 1: _circle(out, layer, s[0][0] - origin, s[1] / 2)
			else: _line(out, layer, s[0], 0.0 if layer == "Edge.Cuts" else s[1], s[2], origin)
	for i in board.items: if i.drill > 0:
		var way := BoardPlot.hole(board, i)
		if way[0] == way[-1]: _circle(out, "Holes", way[0] - origin, i.drill / 2)
		else: _line(out, "Holes", way, i.drill, false, origin)
	out.append_array(["0", "ENDSEC", "0", "EOF"])
	return "\n".join(out) + "\n"

static func _name(layer: String) -> String: return layer.replace(".", "_").to_upper()
static func _circle(out: PackedStringArray, layer: String, at: Vector2, radius: float) -> void:
	out.append_array(["0", "CIRCLE", "8", _name(layer), "10", _n(at.x), "20", _n(-at.y), "40", _n(radius)])

static func _line(out: PackedStringArray, layer: String, points: PackedVector2Array, width: float, whole: bool, origin: Vector2) -> void:
	var closed := whole or points.size() > 2 and points[0] == points[-1]
	var last := points.size() - int(closed and points[0] == points[-1])
	out.append_array(["0", "POLYLINE", "8", _name(layer), "66", "1", "10", "0.0", "20", "0.0", "70", "1" if closed else "0", "40", _n(width), "41", _n(width)])
	for k in last: out.append_array(["0", "VERTEX", "8", _name(layer), "10", _n(points[k].x - origin.x), "20", _n(origin.y - points[k].y)])
	out.append_array(["0", "SEQEND", "8", _name(layer)])

static func _n(v: float) -> String: return "%.5f" % v

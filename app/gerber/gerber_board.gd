class_name GerberBoard
## Turns Gerber and drill files back into a KiCad board. Nets and parts are not in it: lines become tracks, holes vias, the rest shapes.

const LAYERS := { "Soldermask": "Mask", "Legend": "SilkS", "Paste": "Paste", "Glue": "Adhes" }

## Returns what went wrong, or "".
static func save(path: String, files: Array) -> String: return KicadBoardWriter.save(path, of(files))

static func of(files: Array) -> PcbBoard:
	var board := PcbBoard.new()
	var inner := 0
	for f: GerberFile in files: if f.function().begins_with("Copper") and f.function().contains("Inr"): inner += 1
	var copper := files.filter(func(f): return f.function().begins_with("Copper"))
	copper.sort_custom(func(a, b): return a.place() < b.place())
	board.rules.sides = PcbLayers.with(2 + inner + inner % 2)
	var stack := PcbLayers.list(board.copper())
	var rings := {}      # place of a round pad -> its size
	for f: GerberFile in copper: for o in f.objects:
		if o.kind == "flash": rings[_spot(o.at.origin)] = maxf(rings.get(_spot(o.at.origin), 0.0), 2 * f.apertures[o.code].r if f.apertures.has(o.code) else 0.0)
	var holes := {}
	for f: GerberFile in files: if f.drill:
		for o in f.objects:
			var d: float = 2 * (o.r if o.has("pts") else f.apertures[o.code].r)
			if o.has("pts") or f.function().begins_with("NonPlated"):
				if o.has("pts"): for ring in GerberFile.outlines(o): _poly(board, "Edge.Cuts", ring, false)
				else: board.drawings.append({ "layer": "Edge.Cuts", "shape": "circle", "p": [_p(o.at.origin), _p(o.at.origin + Vector2(d / 2, 0))], "width": 0.1, "fill": false })
				continue
			holes[_spot(o.at.origin)] = true
			board.vias.append({ "at": _p(o.at.origin), "drill": d, "size": maxf(rings.get(_spot(o.at.origin), 0.0), d + 0.1) })
	for f: GerberFile in files:
		if f.drill: continue
		var side := copper.find(f)
		var kind := f.function().get_slice(",", 0)
		var name: String = "Edge.Cuts" if kind == "Profile" else ("F." if f.function().contains("Top") else "B.") + LAYERS[kind] if LAYERS.has(kind) else "Dwgs.User"
		var on: int = 0 if side < 0 else PcbBoard.FRONT if f.function().contains("Top") else PcbBoard.BACK if f.function().contains("Bot") else stack[clampi(side, 1, stack.size() - 1)]
		if on: name = PcbLayers.name_of(on)
		for o in f.objects:
			if not o.dark: continue      # a board has nothing that takes away
			if o.has("pts") and on: for k in o.pts.size() - 1: board.tracks.append({ "layer": on, "width": o.r * 2, "a": _p(o.pts[k]), "b": _p(o.pts[k + 1]) })
			elif o.has("pts"): for k in o.pts.size() - 1: board.drawings.append({ "layer": name, "shape": "line", "p": [_p(o.pts[k]), _p(o.pts[k + 1])], "width": o.r * 2 })
			elif not (on and o.kind == "flash" and holes.has(_spot(o.at.origin)) and f.apertures[o.code].r > 0): for ring in o.shape.rings: _poly(board, name, o.at * ring, true)
	return board

static func _spot(p: Vector2) -> Vector2i: return Vector2i((p * 200).round())
## A board has Y down.
static func _p(p: Vector2) -> Array: return PcbBoard.arr(Vector2(p.x, -p.y))
static func _poly(board: PcbBoard, layer: String, ring: PackedVector2Array, fill: bool) -> void:
	board.drawings.append({ "layer": layer, "shape": "poly", "p": Array(ring).map(_p), "width": 0.0 if fill else 0.1, "fill": fill })

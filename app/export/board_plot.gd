class_name BoardPlot
extends SheetPlot
## Layers of a board on one page, for PDF and SVG files, and as plain shapes for the others.

const MARGIN := 5.0      # mm around the board

## All of a layer as [points, width, filled]. One point is a dot. Holes are not in it.
static func shapes(board: PcbBoard, layer: String) -> Array:
	var out := []
	var side := PcbLayers.bit(layer)
	if side:
		for f in board.fills: if f.layer == side: out.append([f.pts, 0.0, true])
		for i in board.items: if i.layers & side: out.append(_of(i.shape))
	elif layer.ends_with(".Mask") or layer.ends_with(".Paste"):
		var paste := layer.ends_with("Paste")
		for i in board.items:
			if i.kind != "pad" or paste and i.drill > 0: continue
			if i.layers & (PcbBoard.FRONT if layer.begins_with("F") else PcbBoard.BACK) or i.pad.get("plain"): out.append(_of(i.shape, 0.0 if paste else 0.05))
	elif layer == "Edge.Cuts": for ring in [board.outline] + board.cutouts: if ring: out.append([PcbBoard.closed(ring), 0.1, false])
	if layer != "Edge.Cuts": out.append_array(board.art(layer))
	return out.filter(func(s): return s[0].size() > 0)

static func _of(shape: Dictionary, more := 0.0) -> Array:
	var r: float = (shape.r + more) * 2
	return [PcbBoard.closed(shape.pts), r, true] if shape.pts.size() > 2 else [shape.pts, r, false]

## What lies on the board, with a margin.
static func area(board: PcbBoard) -> Rect2:
	var out := PcbBoard.box({ "pts": board.outline, "r": 0.0 }) if board.outline else Rect2()
	for i in board.items: out = i.box if out.size == Vector2.ZERO else out.merge(i.box)
	return out.grow(MARGIN)

## `layers`: names, the first is at the bottom. `black`: without colors, for a print. `mirror`: seen from the back.
static func of(board: PcbBoard, layers: Array, black := false, mirror := false) -> BoardPlot:
	var plot := BoardPlot.new()
	var paper := area(board)
	plot.size = paper.size * MM
	plot.title = " and ".join(layers)
	plot._place = Transform2D(0, Vector2(MM, MM), 0, -paper.position * MM)
	if mirror: plot._place = Transform2D(Vector2(-MM, 0), Vector2(0, MM), Vector2(paper.end.x, -paper.position.y) * MM)
	for layer in layers:
		var color: Color = Color.BLACK if black else ink(layer)
		for s in shapes(board, layer):
			var pts: PackedVector2Array = s[0] if s[0].size() > 1 else PackedVector2Array([s[0][0], s[0][0]])
			plot._add([PcbBoard.closed(pts) if s[2] else pts], color if s[1] > 0 else Color.TRANSPARENT, s[1] * MM, color if s[2] else Color.TRANSPARENT)
	if layers.any(func(l): return PcbLayers.bit(l) or l.ends_with(".Mask")):
		for i in board.items: if i.drill > 0: plot._add([hole(board, i)], Color.WHITE, i.drill * MM, Color.TRANSPARENT)
	return plot

## A pad as { shape, size, round, at, angle, pts }: the middle of its copper, how far it is turned to the left, and an own shape as it lies there, around its middle.
static func pad_at(pad: Dictionary, place: Transform2D, more := 0.0) -> Dictionary:
	var own := place * Transform2D(deg_to_rad(-pad.angle), PcbBoard.vec(pad.at))
	if pad.has("offset"): own = own.translated_local(PcbBoard.vec(pad.offset))
	var out := { "shape": pad.shape, "size": [pad.size[0] + more, pad.size[1] + more], "round": pad.round + (more / 2 if pad.round > 0 else 0.0), "at": own.origin, "angle": -rad_to_deg(own.x.angle()) }
	if pad.shape == "custom":
		out.angle = 0.0
		var shape := { "pts": Transform2D(own.x, own.y, Vector2.ZERO) * PcbBoard.points(pad.area), "r": more / 2 }
		out.pts = PcbBoard.polygon(shape)
	return out

## The way of the drill: twice the same point for a round hole.
static func hole(board: PcbBoard, i: Dictionary) -> PackedVector2Array:
	var slot: Array = i.get("pad", {}).get("slot", [])
	if slot.is_empty(): return PackedVector2Array([i.at, i.at])
	return PcbBoard.pad_shape({ "shape": "oval", "at": i.pad.at, "size": slot, "angle": i.pad.angle }, board.place(i.ref)).pts

## The colors of the screen are for a dark ground.
static func ink(layer: String) -> Color:
	var color: Color = PcbLayers.color(PcbLayers.bit(layer)) if PcbLayers.bit(layer) else PcbLayers.OTHERS[layer][1]
	color.a = 1
	return color.darkened(0.45) if color.get_luminance() > 0.55 else color

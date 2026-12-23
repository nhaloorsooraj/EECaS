class_name PictureTrace
## Turns a picture into areas with sharp edges, for a symbol, a footprint or a drawing sheet. In mm, around the middle of the picture, Y down.

const MOST := 900            ## pixels on the longer side; larger pictures are made smaller first
const TINY := 6.0            ## areas of fewer square pixels are dirt

## `level`: what is darker than this, from 0 to 1, becomes an area. The outlines have no holes: a hole is joined to the outside by a slit.
static func areas(image: Image, level: float, inverted: bool, wide: float, tolerance := 0.35) -> Array:
	var small: Image = image.duplicate()
	if small.is_compressed(): small.decompress()
	var by := float(MOST) / maxi(small.get_width(), small.get_height())
	if by < 1: small.resize(maxi(1, roundi(small.get_width() * by)), maxi(1, roundi(small.get_height() * by)), Image.INTERPOLATE_LANCZOS)
	small.convert(Image.FORMAT_RGBA8)
	var rings := _loops(_ink(small, inverted), small.get_width() + 2, small.get_height() + 2, 1 - level if not inverted else level)
	var outer := []
	var holes := []
	for ring in rings:
		var size := _area(ring)
		if absf(size) < TINY: continue
		var plain := simplify(ring, tolerance)
		if plain.size() < 3: continue
		(outer if size < 0 else holes).append(plain)
	var scale := wide / small.get_width()
	var middle := Vector2(small.get_width() + 1, small.get_height() + 1) / 2
	return _joined(outer, holes).map(func(r): return PackedVector2Array(Array(r).map(func(p): return ((p - middle) * scale).snappedf(0.0001))))

## How dark each pixel is, with an empty border around the picture. Transparent is empty.
static func _ink(image: Image, inverted: bool) -> PackedFloat32Array:
	var w := image.get_width()
	var h := image.get_height()
	var data := image.get_data()
	var out := PackedFloat32Array()
	out.resize((w + 2) * (h + 2))
	for y in h: for x in w:
		var i := (y * w + x) * 4
		var light := (data[i] * 0.299 + data[i + 1] * 0.587 + data[i + 2] * 0.114) / 255
		out[(y + 1) * (w + 2) + x + 1] = (light if inverted else 1 - light) * data[i + 3] / 255
	return out

## The lines where the ink crosses `level`, between the pixels, as closed loops: around ink one way, around holes the other.
static func _loops(ink: PackedFloat32Array, w: int, h: int, level: float) -> Array:
	var next := {}         # edge -> edge. An edge lies between two pixels: 2 * its first pixel, + 1 if it goes down
	for y in h - 1:
		for x in w - 1:
			var i := y * w + x
			var a := ink[i] > level
			var b := ink[i + 1] > level
			var c := ink[i + w + 1] > level
			var d := ink[i + w] > level
			var kind := int(a) + 2 * int(b) + 4 * int(c) + 8 * int(d)
			if kind == 0 or kind == 15: continue
			var top := 2 * i
			var left := 2 * i + 1
			var right := 2 * (i + 1) + 1
			var bottom := 2 * (i + w)
			match kind:       # with the ink on the left hand
				1: next[left] = top
				2: next[top] = right
				3: next[left] = right
				4: next[right] = bottom
				5:
					next[left] = top
					next[right] = bottom
				6: next[top] = bottom
				7: next[left] = bottom
				8: next[bottom] = left
				9: next[bottom] = top
				10:
					next[top] = right
					next[bottom] = left
				11: next[bottom] = right
				12: next[right] = left
				13: next[right] = top
				14: next[top] = left
	var out := []
	while next:
		var start: int = next.keys()[0] if out.size() < 64 else _first(next)
		var ring := PackedVector2Array()
		var at := start
		while next.has(at):
			var i := at >> 1
			var other := i + w if at & 1 else i + 1
			var t := (level - ink[i]) / (ink[other] - ink[i])
			ring.append(Vector2(i % w, i / w) + (Vector2(0, t) if at & 1 else Vector2(t, 0)))
			var to: int = next[at]
			next.erase(at)
			at = to
		out.append(ring)
	return out
static func _first(d: Dictionary) -> int:
	for k in d: return k
	return -1

static func _area(ring: PackedVector2Array) -> float:
	var sum := 0.0
	for i in ring.size(): sum += ring[i].cross(ring[(i + 1) % ring.size()])
	return sum / 2

## Without the points that change little (Douglas and Peucker).
static func simplify(ring: PackedVector2Array, tolerance: float) -> PackedVector2Array:
	var far := 0
	for i in ring.size(): if ring[i].distance_squared_to(ring[0]) > ring[far].distance_squared_to(ring[0]): far = i
	if far == 0: return PackedVector2Array()
	var line := ring.duplicate()
	line.append(ring[0])
	var keep := { 0: true, far: true }
	var todo := [[0, far], [far, line.size() - 1]]
	while todo:
		var part: Array = todo.pop_back()
		var worst := 0
		var most := tolerance
		for i in range(part[0] + 1, part[1]):
			var off := Geometry2D.get_closest_point_to_segment(line[i], line[part[0]], line[part[1]]).distance_to(line[i])
			if off > most:
				most = off
				worst = i
		if worst:
			keep[worst] = true
			todo.append([part[0], worst])
			todo.append([worst, part[1]])
	var out := PackedVector2Array()
	for i in ring.size(): if keep.has(i): out.append(ring[i])
	return out

## A slit goes from the leftmost point of a hole straight to what is left of it.
static func _joined(outer: Array, holes: Array) -> Array:
	var out := []
	for ring in outer: out.append({ "ring": ring, "size": absf(_area(ring)), "box": PcbBoard.box({ "pts": ring, "r": 0.0 }), "holes": [] })
	out.sort_custom(func(a, b): return a.size < b.size)
	for hole in holes:
		for o in out: if o.box.has_point(hole[0]) and Geometry2D.is_point_in_polygon(hole[0], o.ring):      # the smallest one around it
			o.holes.append(hole)
			break
	for o in out:
		var starts := {}
		for hole in o.holes:
			var first := 0
			for i in hole.size(): if hole[i].x < hole[first].x: first = i
			starts[hole] = first
		o.holes.sort_custom(func(a, b): return a[starts[a]].x < b[starts[b]].x)
		for hole in o.holes:
			var p: Vector2 = hole[starts[hole]]
			var ring: PackedVector2Array = o.ring
			var best := -1
			var x := -INF
			for i in ring.size():
				var a := ring[i]
				var b := ring[(i + 1) % ring.size()]
				if (a.y <= p.y) == (b.y <= p.y): continue
				var cross := lerpf(a.x, b.x, (p.y - a.y) / (b.y - a.y))
				if cross <= p.x and cross > x:
					x = cross
					best = i
			if best < 0: continue
			var slit := PackedVector2Array([Vector2(x, p.y)])
			for i in hole.size() + 1: slit.append(hole[(starts[hole] + i) % hole.size()])
			slit.append(Vector2(x, p.y))
			o.ring = ring.slice(0, best + 1) + slit + ring.slice(best + 1)
	return out.map(func(o): return o.ring)

# ---- What becomes of them ----
static func footprint(title: String, areas_: Array, layer: String) -> String:
	var item := [&"footprint", title, [&"version", 20241229], [&"generator", "eecas"], [&"layer", "F.Cu"], [&"descr", "Made from a picture"]]
	var high := 0.0
	for a in areas_: for p in a: high = maxf(high, absf(p.y))
	for f in [["Reference", "G***", -high - 1.5, "F.SilkS"], ["Value", title, high + 1.5, "F.Fab"]]:
		item.append([&"property", f[0], f[1], [&"at", 0, f[2], 0], [&"layer", f[3]], [&"hide", &"yes"], [&"uuid", Sexpr.new_id()], [&"effects", [&"font", [&"size", 1, 1], [&"thickness", 0.15]]]])
	item.append([&"attr", &"board_only", &"exclude_from_pos_files", &"exclude_from_bom"])
	for a in areas_: item.append([&"fp_poly", _points(a, 1), [&"stroke", [&"width", 0], [&"type", &"solid"]], [&"fill", &"yes"], [&"layer", layer], [&"uuid", Sexpr.new_id()]])
	return Sexpr.write(item) + "\n"

static func symbol(title: String, areas_: Array) -> String:
	var high := 0.0
	for a in areas_: for p in a: high = maxf(high, absf(p.y))
	var body := [&"symbol", title + "_0_1"]
	for a in areas_: body.append([&"polyline", _points(a, -1), [&"stroke", [&"width", 0], [&"type", &"default"]], [&"fill", [&"type", &"outline"]]])
	var fields := []
	for f in [["Reference", "#G", high + 2], ["Value", title, -high - 2], ["Footprint", "", 0], ["Datasheet", "", 0], ["Description", "Made from a picture", 0]]:
		fields.append([&"property", f[0], f[1], [&"at", 0, f[2], 0], [&"effects", [&"font", [&"size", 1.27, 1.27]], [&"hide", &"yes"]]])
	var item := [&"kicad_symbol_lib", [&"version", 20231120], [&"generator", "eecas"], [&"symbol", title, [&"pin_names", [&"offset", 1.016]], [&"exclude_from_sim", &"yes"], [&"in_bom", &"no"], [&"on_board", &"no"]] + fields + [body]]
	return Sexpr.write(item) + "\n"

## An item for FrameDesign.
static func frame_item(areas_: Array) -> Array: return [&"polygon", [&"name", ""], [&"pos", 0, 0], [&"rotate", 0], [&"linewidth", 0]] + areas_.map(func(a): return _points(a, 1))

## Drawings for PcbBoard.
static func art(areas_: Array, layer: String, at: Vector2) -> Array: return areas_.map(func(a): return { "layer": layer, "shape": "poly", "p": Array(a).map(func(p): return PcbBoard.arr(at + p)), "width": 0.0, "fill": true })

static func _points(ring: PackedVector2Array, up: int) -> Array: return [&"pts"] + Array(ring).map(func(p): return [&"xy", p.x, p.y * up]) + ([[&"xy", ring[0].x, ring[0].y * up]] if up < 0 else [])

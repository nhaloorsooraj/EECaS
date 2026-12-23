class_name Dimension
## Measures on the board, as lines and a text. The geometry is that of KiCad's pcbnew/pcb_dimension.cpp.
##
## A dimension is a drawing (PcbArt) { shape: "dimension", kind, p, width, arrow, offset, ext, height, place, units, suffix_kind, digits, before, after, own, size, pen, angle }.
## `kind`: "aligned" and "orthogonal" (two points), "center" (a cross), "radial" and "leader" (two points and the place of the text).
## `height` is how far the line is from the points, `upright` that an orthogonal one measures up and down, `own` a text in place of the number.
## `place`: 0 text beside the line, 1 in it, 2 where p[2] is.

const ARROW := 27.5          ## degrees between an arrow and its line
const STYLE := { "arrow": 1.27, "offset": 0.0, "ext": 0.58642, "height": 0.0, "place": 0, "units": 2, "suffix_kind": 1, "digits": 2, "before": "", "after": "", "own": "", "upright": false, "leader": 2.54 }
const UNITS := ["inch", "mils", "mm", "mm"]
const SUFFIXES := [" in", " mils", " mm", " mm"]
const PER_MM := [1 / 25.4, 1000 / 25.4, 1.0, 1.0]

static func value(d: Dictionary) -> float:
	var by := PcbBoard.vec(d.p[1]) - PcbBoard.vec(d.p[0])
	return absf(by.y if d.upright else by.x) if d.kind == "orthogonal" else by.length()

static func text(d: Dictionary) -> String:
	if d.kind == "center": return ""
	var words: String = d.own
	if words == "":
		var digits: int = d.digits
		if digits >= 6: digits = maxi(0, digits - [4, 7, 5, 5][d.units])      # KiCad counts these by the unit
		words = String.num(value(d) * PER_MM[d.units], digits).pad_decimals(digits)
		if d.get("short") and "." in words: words = words.rstrip("0").trim_suffix(".")
	if d.kind != "leader" and d.suffix_kind == 1: words += SUFFIXES[d.units]
	elif d.kind != "leader" and d.suffix_kind == 2: words += " (%s)" % SUFFIXES[d.units].strip_edges()
	return d.before + words + d.after

## The ends of the line with the arrows.
static func bar(d: Dictionary) -> Array:
	var a := PcbBoard.vec(d.p[0])
	var b := PcbBoard.vec(d.p[1])
	if d.kind == "aligned":
		var by: Vector2 = (b - a).orthogonal().normalized() * -d.height
		return [a + by, b + by]
	if d.upright: return [a + Vector2(d.height, 0), Vector2(a.x + d.height, b.y)]
	return [a + Vector2(0, d.height), Vector2(b.x, a.y + d.height)]

## The height that puts the line through a point.
static func height_at(d: Dictionary, p: Vector2) -> float:
	var a := PcbBoard.vec(d.p[0])
	var b := PcbBoard.vec(d.p[1])
	if d.kind == "orthogonal": return p.x - a.x if d.upright else p.y - a.y
	return -(p - a).dot((b - a).orthogonal().normalized())

## Its text as a drawing.
static func label(d: Dictionary) -> Dictionary:
	var at := PcbBoard.vec(d.p[2]) if d.p.size() > 2 else PcbBoard.vec(d.p[1])
	var angle: float = d.angle
	if d.kind in ["aligned", "orthogonal"]:
		var ends := bar(d)
		var along: Vector2 = ends[1] - ends[0]
		if d.place < 2 or d.p.size() < 3:
			at = (ends[0] + ends[1]) / 2
			if d.place != 1:
				var side := along.orthogonal().normalized()      # above the line, or left of it
				if side.y > 0.0001 or absf(side.y) <= 0.0001 and side.x > 0: side = -side
				at += side * (d.pen + d.size[1])
		if d.get("straight", true):
			angle = fposmod(-rad_to_deg(along.angle()), 360)
			if angle > 90.001 and angle <= 270.001: angle -= 180
	return { "shape": "text", "layer": d.layer, "text": text(d), "p": [PcbBoard.arr(at)], "size": d.size, "pen": d.pen, "angle": fposmod(angle, 360), "mirror": d.get("mirror", false) }

## Lines and text as simple drawings.
static func pieces(d: Dictionary) -> Array:
	var a := PcbBoard.vec(d.p[0])
	var b := PcbBoard.vec(d.p[1])
	var lines := []
	if d.kind == "center":
		var arm := b - a
		return _lines(d, [[a - arm, a + arm], [a - arm.orthogonal(), a + arm.orthogonal()]])
	var words := label(d)
	var hole := _around(words)
	var cut := func(from: Vector2, to: Vector2) -> void:      # a line leaves room for the text
		if words.text == "" or from.is_equal_approx(to): lines.append([from, to])
		else: for l in Geometry2D.clip_polyline_with_polygon([from, to], hole): lines.append(Array(l))
	match d.kind:
		"aligned", "orthogonal":
			var ends := bar(d)
			for k in 2:
				var from: Vector2 = [a, b][k]
				var way: Vector2 = (ends[k] - from).normalized()
				if way: lines.append([from + way * d.offset, ends[k] + way * d.ext])
			cut.call(ends[0], ends[1])
			for k in 2: _arrow(lines, ends[k], (ends[1 - k] - ends[k]).angle() + (PI if d.get("inward") else 0.0), d.arrow, d.arrow * 2 if d.get("inward") else 0.0)
		"radial":
			for arm in [Vector2(0, d.arrow), Vector2(d.arrow, 0)]: lines.append([a - arm, a + arm])
			var knee: Vector2 = b + (b - a).normalized() * d.leader
			cut.call(b, knee)
			cut.call(knee, PcbBoard.vec(words.p[0]))
			_arrow(lines, b, (b - a).angle(), d.arrow)
		"leader":
			var from: Vector2 = a + (b - a).normalized() * d.offset
			cut.call(from, b)
			cut.call(b, PcbBoard.vec(words.p[0]))
			_arrow(lines, from, (b - a).angle(), d.arrow)
			if d.get("frame", 0) == 1: lines.append(Array(PcbBoard.closed(hole)))
			elif d.get("frame", 0) == 2:
				var r := hole[0].distance_to(hole[1]) / 2
				lines.append(range(33).map(func(i): return PcbBoard.vec(words.p[0]) + Vector2.from_angle(TAU * i / 32) * r))
	return _lines(d, lines) + [words]

static func _lines(d: Dictionary, lines: Array) -> Array:
	return lines.map(func(l): return { "shape": "path", "layer": d.layer, "p": l.map(PcbBoard.arr), "width": d.width })

static func _arrow(lines: Array, at: Vector2, angle: float, length: float, tail := 0.0) -> void:
	if tail > 0: lines.append([at, at + Vector2.from_angle(angle) * tail])
	for side in [-1, 1]: lines.append([at, at + Vector2.from_angle(angle + side * deg_to_rad(ARROW)) * length])

static func _around(words: Dictionary) -> PackedVector2Array:
	var width := StrokeFont.width(words.text) * float(words.size[0]) + float(words.size[0])
	var height: float = float(words.size[1]) * StrokeFont.BOX + 2 * words.pen
	return Transform2D(deg_to_rad(-words.angle), PcbBoard.vec(words.p[0])) * PcbBoard.corners(Rect2(-width / 2, -height / 2, width, height))

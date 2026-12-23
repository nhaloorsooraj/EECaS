class_name GerberShape
## What an aperture prints, or a filled region: simple outlines without holes, and the same as triangles. In mm, Y up.

const ROUND := 32            ## corners of a circle

var rings := []              ## PackedVector2Array. A shape with a hole is cut into two halves
var soup := PackedVector2Array()      ## three points for each triangle

static func of(outlines: Array) -> GerberShape:
	var s := GerberShape.new()
	for ring in outlines:
		if ring.size() < 3: continue
		s.rings.append(ring)
		for piece in PcbCanvas.triangles(ring): for c in piece[1]: s.soup.append(piece[0][c])
	return s

static func circle(d: float, at := Vector2.ZERO, count := ROUND, turn := 0.0) -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in count: out.append(at + Vector2.from_angle(TAU * k / count + turn) * d / 2)
	return out
static func rect(w: float, h: float, at := Vector2.ZERO) -> PackedVector2Array: return PcbBoard.corners(Rect2(at - Vector2(w, h) / 2, Vector2(w, h)))
static func oval(w: float, h: float) -> PackedVector2Array:
	var half := Vector2(w - h, 0) / 2 if w > h else Vector2(0, h - w) / 2
	return PcbBoard.polygon({ "pts": PackedVector2Array([-half, half]), "r": minf(w, h) / 2 }) if half else circle(w)

## The outlines without what lies in `hole`. An outline around the hole is cut in two first, so that no outline has a hole.
static func cut(outlines: Array, hole: PackedVector2Array) -> Array:
	var out := []
	var middle := PcbBoard.box({ "pts": hole, "r": 0.0 }).get_center().x
	for ring in outlines:
		var left := Geometry2D.clip_polygons(ring, hole)
		if left.any(Geometry2D.is_polygon_clockwise):
			left.clear()
			var area := PcbBoard.box({ "pts": ring, "r": 1.0 })
			for half in [Rect2(area.position, Vector2(middle - area.position.x, area.size.y)), Rect2(middle, area.position.y, area.end.x - middle, area.size.y)]:
				for part in Geometry2D.intersect_polygons(ring, PcbBoard.corners(half)): left.append_array(Geometry2D.clip_polygons(part, hole))
		out.append_array(left.filter(func(p): return not Geometry2D.is_polygon_clockwise(p)))
	return out

## A standard aperture: C, R, O or P with its numbers.
static func standard(kind: String, n: Array) -> Array:
	var size := func(k: int) -> float: return n[k] if k < n.size() else 0.0
	var out := []
	var first := 1
	match kind:
		"C": out = [circle(size.call(0))]
		"R", "O":
			out = [rect(size.call(0), size.call(1)) if kind == "R" else oval(size.call(0), size.call(1))]
			first = 2
		"P":
			out = [circle(size.call(0), Vector2.ZERO, clampi(int(size.call(1)), 3, 64), deg_to_rad(size.call(2)))]
			first = 3
	if size.call(first + 1) > 0: return cut(out, rect(size.call(first), size.call(first + 1)))
	return cut(out, circle(size.call(first))) if size.call(first) > 0 else out

## An aperture macro: its lines, and what $1, $2 and so on are.
static func macro(lines: Array, given: Array) -> Array:
	var values := {}
	for k in given.size(): values[k + 1] = given[k]
	var out := []
	for line: String in lines:
		if line.begins_with("0"): continue
		if line.begins_with("$"):
			values[int(line.get_slice("=", 0).substr(1))] = _number(line.get_slice("=", 1), values)
			continue
		var n := Array(line.split(",")).map(func(t): return _number(t, values))
		var kind := int(n[0])
		n.append_array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
		var shapes := []
		var turn: float = 0
		var clear: bool = kind not in [6, 7] and n[1] == 0
		match kind:
			1:
				shapes = [circle(n[2], Vector2(n[3], n[4]))]
				turn = n[5]
			2, 20:
				var a := Vector2(n[3], n[4])
				var b := Vector2(n[5], n[6])
				var side: Vector2 = (b - a).normalized().orthogonal() * n[2] / 2
				if a != b: shapes = [PackedVector2Array([a - side, b - side, b + side, a + side])]
				turn = n[7]
			21, 22:
				shapes = [rect(n[2], n[3], Vector2(n[4], n[5]) + (Vector2(n[2], n[3]) / 2 if kind == 22 else Vector2.ZERO))]
				turn = n[6]
			4:
				var ring := PackedVector2Array()
				for k in int(n[2]): ring.append(Vector2(n[3 + k * 2], n[4 + k * 2]))
				shapes = [ring]
				turn = n[5 + int(n[2]) * 2]
			5:
				shapes = [circle(n[5], Vector2(n[3], n[4]), clampi(int(n[2]), 3, 64))]
				turn = n[6]
			6:
				var at := Vector2(n[1], n[2])
				var d: float = n[3]
				for k in int(n[6]):
					if d <= 0: break
					var ring := [circle(d, at)]
					shapes.append_array(cut(ring, circle(d - 2 * n[4], at)) if d > 2 * n[4] else ring)
					d -= 2 * (n[4] + n[5])
				shapes.append_array([rect(n[8], n[7], at), rect(n[7], n[8], at)])
				turn = n[9]
			7:
				var at := Vector2(n[1], n[2])
				shapes = cut(cut(cut([circle(n[3], at)], circle(n[4], at)), rect(n[3] * 2, n[5], at)), rect(n[5], n[3] * 2, at))
				turn = n[6]
		shapes = shapes.map(func(s): return _forwards(Transform2D(deg_to_rad(turn), Vector2.ZERO) * s))
		if not clear: out.append_array(shapes)
		else: for s in shapes: out = cut(out, s)
	return out

static func _forwards(ring: PackedVector2Array) -> PackedVector2Array:
	if Geometry2D.is_polygon_clockwise(ring): ring.reverse()
	return ring

static var _digits := RegEx.create_from_string("\\d*\\.?\\d+\\.?")
static func _number(text: String, values: Dictionary) -> float:
	text = text.strip_edges()
	if text.is_valid_float(): return float(text)
	text = text.to_lower().replace("x", "*")
	var plain := ""
	var parts := text.split("$")
	for k in parts.size():      # $12 is a value, the rest stays
		var name := ""
		if k: while name.length() < parts[k].length() and parts[k][name.length()].is_valid_int(): name += parts[k][name.length()]
		var rest := parts[k].substr(name.length())
		# Every number gets a point, as 3 / 2 would be 1.
		plain += ("(%s)" % _float(values.get(int(name), 0.0)) if k else "") + _digits.sub(rest, "[$0]", true)
	for m in RegEx.create_from_string("\\[([^\\]]*)\\]").search_all(plain): plain = plain.replace(m.get_string(), _float(float(m.get_string(1))))
	if RegEx.create_from_string("[^-+*/(). 0-9]").search(plain): return 0.0      # an Expression could do more than arithmetic
	var sum := Expression.new()
	if sum.parse(plain): return 0.0
	var out: Variant = sum.execute([], null, false)
	return float(out) if out != null else 0.0
static func _float(v: float) -> String:
	var text := String.num(v, 9)
	return text if "." in text else text + ".0"

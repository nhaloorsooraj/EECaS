class_name PackageMaker
## Pads and outline of a usual package from its measures, in mm.

# === CONTROL KNOBS ===
const LINE := 0.12            ## of the silkscreen
const ROOM := 0.25            ## from the pads to the courtyard

## Name -> [key, start values]. `row`: from the middle of the pads on one side to those on the other. `middle`: side of the pad under the chip.
const KINDS := {
	"Two rows, through hole": ["dip", { "pins": 8, "pitch": 2.54, "row": 7.62, "width": 1.6, "length": 1.6, "hole": 0.8, "middle": 0.0 }],
	"Two rows, surface": ["so", { "pins": 8, "pitch": 1.27, "row": 4.95, "width": 0.6, "length": 1.95, "hole": 0.0, "middle": 0.0 }],
	"Four sides, surface": ["qfp", { "pins": 32, "pitch": 0.8, "row": 8.35, "width": 0.5, "length": 1.5, "hole": 0.0, "middle": 0.0 }],
	"Four sides, no leads": ["qfp", { "pins": 32, "pitch": 0.5, "row": 4.9, "width": 0.25, "length": 0.85, "hole": 0.0, "middle": 3.45 }],
	"One row, through hole": ["row", { "pins": 4, "pitch": 2.54, "row": 0.0, "width": 1.7, "length": 1.7, "hole": 1.0, "middle": 0.0 }],
	"Pin header, two rows": ["header", { "pins": 8, "pitch": 2.54, "row": 2.54, "width": 1.7, "length": 1.7, "hole": 1.0, "middle": 0.0 }],
	"Grid of balls": ["bga", { "pins": 64, "pitch": 0.8, "row": 0.0, "width": 0.4, "length": 0.4, "hole": 0.0, "middle": 0.0 }],
	"Two ends, surface": ["ends", { "pins": 2, "pitch": 0.0, "row": 1.825, "width": 1.4, "length": 1.025, "hole": 0.0, "middle": 0.0 }],
}
const ROWS := "ABCDEFGHJKLMNPRTUVWY"      ## letters of a grid of balls: I, O, Q, S, X and Z are left out

## "" or why these measures make no footprint.
static func problem(kind: String, v: Dictionary) -> String:
	var n := int(v.pins)
	match KINDS[kind][0]:
		"dip", "so", "header": if n % 2: return "Two rows need an even number of pins"
		"qfp": if n % 4: return "Four sides need a number of pins that 4 divides"
		"bga": if n > ROWS.length() * ROWS.length(): return "At most %d balls" % (ROWS.length() * ROWS.length())
	if v.hole > 0 and v.hole >= minf(v.width, v.length): return "The hole is as large as the pad"
	if n > 2 and v.pitch > 0 and v.width >= v.pitch: return "The pads touch: the pitch is %s mm" % v.pitch
	return ""

## { pads, art }
static func make(kind: String, v: Dictionary) -> Dictionary:
	var pads := []
	var n := int(v.pins)
	var key: String = KINDS[kind][0]
	var across := Vector2(v.length, v.width)      # a pad on the left or right side
	var body := Rect2()
	match key:
		"dip", "so":
			for i in n:
				var left := i < n / 2
				var k := i if left else n - 1 - i
				_pad(pads, str(i + 1), Vector2(-v.row / 2 if left else v.row / 2, (k - (n / 2 - 1) / 2.0) * v.pitch), across, v.hole)
			body = _around(Vector2(v.row - (v.length if v.hole == 0 else -v.length / 2 + 2.6), n / 2 * v.pitch))
		"header":
			for i in n: _pad(pads, str(i + 1), Vector2((i % 2 - 0.5) * v.row, (i / 2 - (n / 2 - 1) / 2.0) * v.pitch), across, v.hole)
			body = _around(Vector2(v.row + v.pitch, n / 2 * v.pitch))
		"row":
			for i in n: _pad(pads, str(i + 1), Vector2(0, (i - (n - 1) / 2.0) * v.pitch), across, v.hole)
			body = _around(Vector2(v.pitch, n * v.pitch))
		"ends":
			for i in 2: _pad(pads, str(i + 1), Vector2((i - 0.5) * v.row, 0), across, v.hole)
			body = _around(Vector2(v.row, v.width * 0.9))
		"qfp":
			var side := n / 4
			for i in n:
				var along := (i % side - (side - 1) / 2.0) * float(v.pitch)
				var at: Vector2 = [Vector2(-v.row / 2, along), Vector2(along, v.row / 2), Vector2(v.row / 2, -along), Vector2(-along, -v.row / 2)][i / side]
				_pad(pads, str(i + 1), at, across if i / side % 2 == 0 else Vector2(across.y, across.x), v.hole)
			body = _around(Vector2.ONE * (v.row - (v.length if v.middle == 0 else 0.0)))
		"bga":
			var columns := ceili(sqrt(n))
			for i in n: _pad(pads, ROWS[i / columns] + str(i % columns + 1), Vector2(i % columns - (columns - 1) / 2.0, i / columns - (ceili(float(n) / columns) - 1) / 2.0) * v.pitch, across, v.hole, "circle")
			body = _around(Vector2(columns, ceili(float(n) / columns)) * v.pitch)
	if v.middle > 0: _pad(pads, str(n + 1), Vector2.ZERO, Vector2.ONE * v.middle, 0.0)
	return { "pads": pads, "art": _outline(pads, body) }

static func _around(size: Vector2) -> Rect2:
	size = size.max(Vector2(0.5, 0.5)).snappedf(0.01)
	return Rect2(-size / 2, size)

static func _pad(pads: Array, number: String, at: Vector2, size: Vector2, hole: float, shape := "") -> void:
	if shape == "": shape = "roundrect" if hole == 0 else "rect" if pads.is_empty() else "circle" if size.x == size.y else "oval"
	pads.append({ "number": number, "shape": shape, "at": [snappedf(at.x, 0.001), snappedf(at.y, 0.001)], "size": [size.x, size.y], "angle": 0.0, "drill": float(hole), "round": 0.25 * minf(size.x, size.y) if shape == "roundrect" else 0.0 })

## The body on the assembly drawing, corners on the silkscreen where no pad is, a mark at pin 1, and the courtyard around all.
static func _outline(pads: Array, body: Rect2) -> Array:
	var art := [_rect("F.Fab", body, 0.1)]
	var all := body
	var boxes := []
	for p in pads:
		var box := Rect2(PcbBoard.vec(p.at) - PcbBoard.vec(p.size) / 2, PcbBoard.vec(p.size))
		boxes.append(box.grow(LINE / 2 + 0.2))
		all = all.merge(box)
	var line := body.grow(0.11)
	var corners := [line.position, Vector2(line.end.x, line.position.y), line.end, Vector2(line.position.x, line.end.y)]
	for i in 4:
		var from: Vector2 = corners[i]
		var to: Vector2 = corners[(i + 1) % 4]
		var steps := maxi(1, ceili(from.distance_to(to) / 0.05))
		var begun := -1
		for k in steps + 1:
			var free: bool = not boxes.any(func(b): return b.has_point(from.lerp(to, float(k) / steps)))
			if free and begun < 0: begun = k
			if begun >= 0 and (not free or k == steps):
				var last := k if free else k - 1
				if last - begun > 3: art.append(_line("F.SilkS", from.lerp(to, float(begun) / steps), from.lerp(to, float(last) / steps)))
				begun = -1
	if pads.size() > 2:
		var first: Rect2 = boxes[0]
		var at := Vector2(first.position.x - 0.1, first.get_center().y)
		art.append(_line("F.SilkS", at - Vector2(0, 0.3), at + Vector2(0, 0.3), 0.25))
		all = all.expand(at - Vector2(0.15, 0))
	art.append(_rect("F.CrtYd", Rect2((all.position - Vector2.ONE * ROOM).snappedf(0.01), (all.size + Vector2.ONE * 2 * ROOM).snappedf(0.01)), 0.05))
	return art

static func _rect(layer: String, r: Rect2, width: float) -> Dictionary: return { "layer": layer, "shape": "rect", "width": width, "fill": false, "p": [PcbBoard.arr(r.position), PcbBoard.arr(r.end)] }
static func _line(layer: String, a: Vector2, b: Vector2, width := LINE) -> Dictionary: return { "layer": layer, "shape": "line", "width": width, "p": [PcbBoard.arr(a.snappedf(0.01)), PcbBoard.arr(b.snappedf(0.01))] }

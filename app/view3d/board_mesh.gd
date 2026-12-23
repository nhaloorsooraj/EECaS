class_name BoardMesh
## A board as 3D surfaces. X is to the right, Y up out of the front, Z down the board. All in mm, with the back at 0.
##
## The copper, the mask and the print are flat sheets, a bit above each other. Holes and the openings of the mask are not cut into them:
## they are marked in the stencil first, and the sheets are not drawn there. This keeps every edge sharp and needs no cutting.

const ROUND := 10            ## corners of a round end of a line
const HOLE := 28             ## corners of a hole
## How far each sheet is from the board, in mm.
const HEIGHTS := { "Cu": 0.02, "Mask": 0.035, "Paste": 0.05, "SilkS": 0.045, "Adhes": 0.05, "User": 0.06 }
const MASK_COVERS := 0.72    ## how much the mask hides. With more of it the tracks are hardly seen
const GOLD := Color(0.86, 0.68, 0.3)
const FR4 := Color(0.52, 0.47, 0.3)
## What the stackup of a KiCad board may name.
const MASKS := { "green": Color(0.01, 0.3, 0.12), "red": Color(0.55, 0.05, 0.05), "blue": Color(0.02, 0.14, 0.42), "purple": Color(0.2, 0.01, 0.32), "black": Color(0.04, 0.04, 0.04), "white": Color(0.9, 0.9, 0.9), "yellow": Color(0.76, 0.68, 0) }
const NO_MARK := 0
const OPEN := 1
const DRILLED := 2

var points := PackedVector3Array()
var normals := PackedVector3Array()
var corners := PackedInt32Array()

func mesh() -> ArrayMesh:
	var out := ArrayMesh.new()
	if corners.is_empty(): return out
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	data[Mesh.ARRAY_NORMAL] = normals
	data[Mesh.ARRAY_INDEX] = corners
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
	return out

## [points, width, filled], as in BoardPlot.shapes.
func add_shape(s: Array, height: float, up: bool) -> void:
	if s[2]: for piece in PcbCanvas.triangles(s[0]): add_flat(piece[0], piece[1], height, up)
	if s[1] > 0: add_line(s[0], s[1] / 2, height, up)

func add_flat(pts: PackedVector2Array, triangles: PackedInt32Array, height: float, up: bool) -> void:
	var first := points.size()
	for p in pts: points.append(Vector3(p.x, height, p.y))
	_same_normal(pts.size(), Vector3.UP if up else Vector3.DOWN)
	for k in range(0, triangles.size(), 3):
		var a := triangles[k]
		var b := triangles[k + 1]
		var c := triangles[k + 2]
		if ((pts[b] - pts[a]).cross(pts[c] - pts[a]) > 0) == up: corners.append_array([first + a, first + b, first + c])
		else: corners.append_array([first + a, first + c, first + b])

func _same_normal(count: int, normal: Vector3) -> void:
	var some := PackedVector3Array()
	some.resize(count)
	some.fill(normal)
	normals.append_array(some)

func add_line(pts: PackedVector2Array, r: float, height: float, up: bool) -> void:
	for k in maxi(pts.size() - 1, 1):
		var a := pts[k]
		var b := pts[mini(k + 1, pts.size() - 1)]
		# Two half circles with the straight part between them, in one ring.
		var first := points.size()
		var along := (b - a).angle() if a != b else 0.0
		for i in ROUND * 2:
			var p := (b if i < ROUND else a) + Vector2.from_angle(along - PI / 2 + PI * (i if i < ROUND else i - 1) / (ROUND - 1)) * r
			points.append(Vector3(p.x, height, p.y))
		_same_normal(ROUND * 2, Vector3.UP if up else Vector3.DOWN)
		for i in range(1, ROUND * 2 - 1):
			if up: corners.append_array([first, first + i, first + i + 1])
			else: corners.append_array([first, first + i + 1, first + i])

## The side of a ring between two heights. It looks away from the inside of the ring, or into it.
func add_wall(ring: PackedVector2Array, low: float, high: float, outwards := true) -> void:
	var clockwise := Geometry2D.is_polygon_clockwise(ring)
	for k in ring.size():
		var a := ring[k]
		var b := ring[(k + 1) % ring.size()]
		if a.is_equal_approx(b): continue
		var side := (b - a).orthogonal().normalized() * (1.0 if clockwise else -1.0) * (-1.0 if outwards else 1.0)
		var first := points.size()
		points.append_array([Vector3(a.x, low, a.y), Vector3(b.x, low, b.y), Vector3(b.x, high, b.y), Vector3(a.x, high, a.y)])
		_same_normal(4, Vector3(side.x, 0, side.y))
		var front := (points[first + 1] - points[first]).cross(points[first + 2] - points[first]).dot(normals[first]) < 0      # clockwise is the front in Godot
		if front: corners.append_array([first, first + 1, first + 2, first, first + 2, first + 3])
		else: corners.append_array([first, first + 2, first + 1, first, first + 3, first + 2])

# ---- The board ----
## name -> [mesh, material]
static func sheets(board: PcbBoard) -> Dictionary:
	var out := {}
	var thick: float = board.rules.thickness
	var body := BoardMesh.new()
	var outline := board.outline if board.outline.size() > 2 else PcbBoard.corners(BoardPlot.area(board))
	var pieces := without(outline, board.cutouts)
	for up in [true, false]: for p in pieces: for t in PcbCanvas.triangles(p): body.add_flat(t[0], t[1], thick if up else 0.0, up)
	out["Body"] = [body.mesh(), sheet_material(FR4, 0, 0.9, 0.0)]
	var edge := BoardMesh.new()
	edge.add_wall(outline, 0, thick)
	for c in board.cutouts: edge.add_wall(c, 0, thick, false)
	var plated := BoardMesh.new()
	var marks := { true: BoardMesh.new(), false: BoardMesh.new() }
	var stack := PcbLayers.list(board.copper())
	for i in board.items:
		if i.drill <= 0: continue
		var way := BoardPlot.hole(board, i)
		var plain: bool = i.kind == "pad" and (i.pad.get("plain", false) or stack.size() < 2)
		var from := thick
		var to := 0.0
		if i.kind == "via":
			var on := stack.filter(func(l): return i.layers & l)
			from = height_of(board, on[0])
			to = height_of(board, on[-1])
		var ring := capsule(way[0], way[1], i.drill / 2)
		(edge if plain else plated).add_wall(ring, to, from, false)
		for up in marks: if (from == thick if up else to == 0.0): marks[up].add_line(way, i.drill / 2, thick + 0.001 if up else -0.001, up)
	out["Edge"] = [edge.mesh(), solid_material(FR4, 0.9, 0.0)]
	out["Plated"] = [plated.mesh(), solid_material(GOLD, 0.35, 0.8)]
	var holes := BoardMesh.new()
	for up in marks: holes._append(marks[up])
	out["Holes"] = [holes.mesh(), mark_material(DRILLED, 2)]
	for l in stack:
		var up: bool = l != PcbBoard.BACK
		var sheet := BoardMesh.new()
		var inside: bool = l != PcbBoard.FRONT and l != PcbBoard.BACK
		var height := height_of(board, l) + (0.0 if inside else HEIGHTS.Cu * (1 if up else -1))
		for s in BoardPlot.shapes(board, PcbLayers.name_of(l)): sheet.add_shape(s, height, up)
		out[PcbLayers.name_of(l)] = [sheet.mesh(), sheet_material(GOLD, 1, 0.38, 0.75)]
	for side in ["F", "B"]:
		var up: bool = side == "F"
		var at := func(what: String) -> float: return thick + HEIGHTS[what] if up else -HEIGHTS[what]
		var openings := BoardMesh.new()
		for s in BoardPlot.shapes(board, side + ".Mask"): openings.add_shape(s, thick + 0.001 if up else -0.001, up)
		out[side + ".Openings"] = [openings.mesh(), mark_material(OPEN, 1)]
		var mask := BoardMesh.new()
		for p in pieces: for t in PcbCanvas.triangles(p): mask.add_flat(t[0], t[1], at.call("Mask"), up)
		out[side + ".Mask"] = [mask.mesh(), sheet_material(Color(colour_of(board, side + ".Mask", MASKS.green), MASK_COVERS), 2, 0.3, 0.0, true)]
		for what in ["SilkS", "Paste", "Adhes"]:
			var sheet := BoardMesh.new()
			for s in BoardPlot.shapes(board, "%s.%s" % [side, what]): sheet.add_shape(s, at.call(what), up)
			var color: Color = { "SilkS": colour_of(board, side + ".SilkS", Color(0.94, 0.94, 0.94)), "Paste": Color(0.6, 0.6, 0.62), "Adhes": Color(0.6, 0.3, 0.25) }[what]
			# Print on bare copper is cut off by the factory.
			out["%s.%s" % [side, what]] = [sheet.mesh(), sheet_material(color, 3, 0.5 if what == "Paste" else 0.9, 0.6 if what == "Paste" else 0.0, what == "SilkS")]
	for layer in ["Dwgs.User", "Cmts.User", "Eco1.User", "Eco2.User"]:
		var sheet := BoardMesh.new()
		for s in BoardPlot.shapes(board, layer): sheet.add_shape(s, thick + HEIGHTS.User, true)
		out[layer] = [sheet.mesh(), sheet_material(PcbLayers.OTHERS[layer][1], 4, 0.9, 0.0)]
		out[layer][1].cull_mode = BaseMaterial3D.CULL_DISABLED
	return out

func _append(other: BoardMesh) -> void:
	var first := points.size()
	points.append_array(other.points)
	normals.append_array(other.normals)
	for c in other.corners: corners.append(first + c)

static func height_of(board: PcbBoard, layer: int) -> float:
	var stack := PcbLayers.list(board.copper())
	return board.rules.thickness * (1.0 - float(stack.find(layer)) / maxi(stack.size() - 1, 1))

static func capsule(a: Vector2, b: Vector2, r: float) -> PackedVector2Array:
	var along := (b - a).angle() if a != b else 0.0
	return PackedVector2Array(range(HOLE).map(func(i): return (b if i < HOLE / 2 else a) + Vector2.from_angle(along - PI / 2 + TAU * (i + (0.0 if a == b else 0.5)) / HOLE) * r))

## A ring without the holes in it, in pieces that have none: each hole is cut through the middle first.
static func without(ring: PackedVector2Array, holes: Array) -> Array:
	var out := [ring]
	for h: PackedVector2Array in holes:
		var box := PcbBoard.box({ "pts": h, "r": 0.0 })
		var next := []
		for p in out:
			var around := PcbBoard.box({ "pts": p, "r": 1.0 })
			if not around.intersects(box):
				next.append(p)
				continue
			var middle := box.get_center().x
			for half in [Rect2(around.position, Vector2(middle - around.position.x, around.size.y)), Rect2(middle, around.position.y, around.end.x - middle, around.size.y)]:
				if half.size.x <= 0: continue
				for part in Geometry2D.intersect_polygons(p, PcbBoard.corners(half)): next.append_array(Geometry2D.clip_polygons(part, h))
		out = next.filter(func(p): return not Geometry2D.is_polygon_clockwise(p))
	return out

## The colour in the stackup of the KiCad file.
static func colour_of(board: PcbBoard, layer: String, otherwise: Color) -> Color:
	var m := RegEx.create_from_string("\\(layer \"%s\"\\s*\\(type \"[^\"]*\"\\)\\s*\\(color \"([^\"]*)\"" % layer.replace(".", "\\.")).search(board.source.left(20000))
	if not m: return otherwise
	var name := m.get_string(1).to_lower()
	return Color(name.left(7)) if name.begins_with("#") else Color(0.94, 0.94, 0.94) if name == "white" and "Silk" in layer else MASKS.get(name, otherwise)

# ---- Materials ----
static func solid_material(color: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = rough
	m.metallic = metal
	if color.a < 1:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.render_priority = 30      # over the sheets of the board
	return m

## Sheets are drawn after all solid things, from the lowest to the highest. `covers`: not where the mask is open.
static func sheet_material(color: Color, order: int, rough: float, metal: float, covers := false) -> StandardMaterial3D:
	var m := solid_material(color, rough, metal)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
	m.render_priority = 10 + order
	m.stencil_mode = BaseMaterial3D.STENCIL_MODE_CUSTOM
	m.stencil_flags = BaseMaterial3D.STENCIL_FLAG_READ
	m.stencil_compare = BaseMaterial3D.STENCIL_COMPARE_EQUAL if covers else BaseMaterial3D.STENCIL_COMPARE_NOT_EQUAL
	m.stencil_reference = NO_MARK if covers else DRILLED
	return m

static func mark_material(mark: int, order: int) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color.TRANSPARENT
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	m.render_priority = order
	m.stencil_mode = BaseMaterial3D.STENCIL_MODE_CUSTOM
	m.stencil_flags = BaseMaterial3D.STENCIL_FLAG_WRITE
	m.stencil_compare = BaseMaterial3D.STENCIL_COMPARE_ALWAYS
	m.stencil_reference = mark
	return m

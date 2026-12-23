class_name StepFile
## The board with its parts as a STEP file (AP214), for a CAD program. The board and the simple bodies are written here, the parts with a STEP
## model are put in by bin/part_model. In mm, X to the right, Y to the back, Z up, 0 at the back of the board and at the board's place for 0, 0.

var _out := PackedStringArray()
var _known := {}             # text of a record -> its number, for points and directions
var _context := ""
var _products := []
var _root := []              # product definition, shape

static func bytes(board: PcbBoard, title: String, models: PartModels) -> PackedByteArray:
	var file := StepFile.new()
	return file._write(board, title, models)

## The same as IGES surfaces.
static func iges(board: PcbBoard, title: String, models: PartModels) -> PackedByteArray:
	var step := bytes(board, title, models)
	if step.is_empty(): return step
	var base := ProjectSettings.globalize_path("user://").path_join(title.validate_filename())
	FileAccess.open(base + ".tmp.step", FileAccess.WRITE).store_buffer(step)
	var out := PackedByteArray()
	if OS.execute(PartModels.program(), ["iges", base + ".tmp.step", base + ".tmp.igs"]) == 0: out = FileAccess.get_file_as_bytes(base + ".tmp.igs")
	for ending in [".tmp.step", ".tmp.igs"]: DirAccess.remove_absolute(base + ending)
	return out

func _write(board: PcbBoard, title: String, models: PartModels) -> PackedByteArray:
	var app := _add("APPLICATION_CONTEXT('automotive_design')")
	_add("APPLICATION_PROTOCOL_DEFINITION('international standard','automotive_design',2000,%s)" % app)
	var length := _add("(LENGTH_UNIT()NAMED_UNIT(*)SI_UNIT(.MILLI.,.METRE.))")
	var angle := _add("(NAMED_UNIT(*)PLANE_ANGLE_UNIT()SI_UNIT($,.RADIAN.))")
	var solid := _add("(NAMED_UNIT(*)SI_UNIT($,.STERADIAN.)SOLID_ANGLE_UNIT())")
	var exact := _add("UNCERTAINTY_MEASURE_WITH_UNIT(LENGTH_MEASURE(1.E-5),%s,'distance_accuracy_value','')" % length)
	_context = _add("(GEOMETRIC_REPRESENTATION_CONTEXT(3)GLOBAL_UNCERTAINTY_ASSIGNED_CONTEXT((%s))GLOBAL_UNIT_ASSIGNED_CONTEXT((%s,%s,%s))REPRESENTATION_CONTEXT('',''))" % [exact, length, angle, solid])
	var home := _axes(Transform3D.IDENTITY)
	_root = _product(title, app, _add("SHAPE_REPRESENTATION('%s',(%s),%s)" % [_word(title), home, _context]))
	_place("PCB", _product("PCB", app, _solids([_board(board)])), Transform3D.IDENTITY)
	var made := {}
	var list := PackedStringArray(["root %s %s" % [_root[0].trim_prefix("#"), _root[1].trim_prefix("#")]])
	var origin := PcbBoard.vec(board.rules.origin)
	for ref in board.refs():
		var there := PartModels.place(board, ref)
		there.origin -= Vector3(origin.x, 0, origin.y)
		var found := false
		for m in PartModels.of(board, ref):
			var file := "" if m.hide else _step_of(models, m.path)
			if file == "": continue
			found = true
			var t := _turned(there * PartModels.in_footprint(m.merged({ "scale": [1, 1, 1] }, true)))
			var n := [t.origin.x, t.origin.y, t.origin.z, t.basis.z.x, t.basis.z.y, t.basis.z.z, t.basis.x.x, t.basis.x.y, t.basis.x.z]
			list.append("%s\t%s\t%s" % [_word(ref), PartModels.plain(file), " ".join(n.map(func(v): return "%.9f" % v))])
		if found: continue
		var name: String = board.parts[ref].footprint
		if not made.has(name):
			var solids := PartBody.solids(board.footprint(ref))
			made[name] = _product(name, app, _solids(solids.map(_of_body))) if solids else []
		if made[name]: _place(ref, made[name], _turned(there * PartModels.in_footprint({ "offset": [0, 0, 0], "turn": [0, 0, 0], "scale": [1, 1, 1] })))
	var text := "ISO-10303-21;\nHEADER;\nFILE_DESCRIPTION(('%s'),'2;1');\nFILE_NAME('%s.step','%s',(''),(''),'EECaS','EECaS','');\nFILE_SCHEMA(('AUTOMOTIVE_DESIGN { 1 0 10303 214 1 1 1 1 }'));\nENDSEC;\nDATA;\n%s\nENDSEC;\nEND-ISO-10303-21;\n" % [_word(title), _word(title), Time.get_datetime_string_from_system(), "\n".join(_out)]
	if list.size() == 1: return text.to_utf8_buffer()
	var folder := ProjectSettings.globalize_path("user://models")
	DirAccess.make_dir_recursive_absolute(folder)
	FileAccess.open(folder + "/board.step", FileAccess.WRITE).store_string(text)
	FileAccess.open(folder + "/parts.txt", FileAccess.WRITE).store_string("\n".join(list) + "\n")
	if OS.execute(PartModels.program(), ["join", folder + "/out.step", folder + "/board.step", folder + "/parts.txt"]) != 0: return PackedByteArray()
	var out := FileAccess.get_file_as_bytes(folder + "/out.step")
	for f in ["/board.step", "/parts.txt", "/out.step"]: DirAccess.remove_absolute(folder + f)
	return out

## KiCad's footprints often name the .wrl, and the .step lies next to it.
static func _step_of(models: PartModels, path: String) -> String:
	for ending in [".step", ".stp", ".STEP", ".stpz"]:
		var file := models.find(path.get_basename() + ending)
		if file and file.get_extension().to_lower() in ["step", "stp", "stpz", "gz"]: return file
	return ""

## From the axes of the 3D view to X right, Y back, Z up.
static func _turned(t: Transform3D) -> Transform3D: return Transform3D(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN, Vector3.ZERO) * t

# ---- Products ----
func _product(name: String, app: String, shape: String) -> Array:
	var context := _add("PRODUCT_CONTEXT('',%s,'mechanical')" % app)
	var product := _add("PRODUCT('%s','%s','',(%s))" % [_word(name), _word(name), context])
	_add("PRODUCT_RELATED_PRODUCT_CATEGORY('part',$,(%s))" % product)
	var version := _add("PRODUCT_DEFINITION_FORMATION('','',%s)" % product)
	var definition := _add("PRODUCT_DEFINITION('design','',%s,%s)" % [version, _add("PRODUCT_DEFINITION_CONTEXT('part definition',%s,'design')" % app)])
	_add("SHAPE_DEFINITION_REPRESENTATION(%s,%s)" % [_add("PRODUCT_DEFINITION_SHAPE('','',%s)" % definition), shape])
	return [definition, shape]

func _place(name: String, what: Array, t: Transform3D) -> void:
	_products.append(name)
	var use := _add("NEXT_ASSEMBLY_USAGE_OCCURRENCE('%d','%s','',%s,%s,$)" % [_products.size(), _word(name), _root[0], what[0]])
	var move := _add("ITEM_DEFINED_TRANSFORMATION('','',%s,%s)" % [_axes(Transform3D.IDENTITY), _axes(t)])
	var link := _add("(REPRESENTATION_RELATIONSHIP('','',%s,%s)REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION(%s)SHAPE_REPRESENTATION_RELATIONSHIP())" % [what[1], _root[1], move])
	_add("CONTEXT_DEPENDENT_SHAPE_REPRESENTATION(%s,%s)" % [link, _add("PRODUCT_DEFINITION_SHAPE('','',%s)" % use)])

## `all`: [solid, color]
func _solids(all: Array) -> String:
	var styles := all.map(func(s): return _style(s[0], s[1]))
	_add("MECHANICAL_DESIGN_GEOMETRIC_PRESENTATION_REPRESENTATION('',(%s),%s)" % [",".join(styles), _context])
	return _add("ADVANCED_BREP_SHAPE_REPRESENTATION('',(%s),%s)" % [",".join([_axes(Transform3D.IDENTITY)] + all.map(func(s): return s[0])), _context])

func _style(solid: String, c: Color) -> String:
	var fill := _once("SURFACE_STYLE_FILL_AREA(%s)" % _once("FILL_AREA_STYLE('',(%s))" % _once("FILL_AREA_STYLE_COLOUR('',%s)" % _once("COLOUR_RGB('',%s,%s,%s)" % [_n(c.r), _n(c.g), _n(c.b)]))))
	return _add("STYLED_ITEM('',(%s),%s)" % [_once("PRESENTATION_STYLE_ASSIGNMENT((%s))" % _once("SURFACE_STYLE_USAGE(.BOTH.,%s)" % _once("SURFACE_SIDE_STYLE('',(%s))" % fill))), solid])

# ---- Solids ----
func _board(board: PcbBoard) -> Array:
	var origin := PcbBoard.vec(board.rules.origin)
	var move := func(pts: PackedVector2Array) -> PackedVector2Array: return PackedVector2Array(Array(pts).map(func(p): return Vector2(p.x - origin.x, origin.y - p.y)))
	var outline := board.outline if board.outline.size() > 2 else PcbBoard.corners(BoardPlot.area(board))
	var rings := [move.call(outline)]
	for c in board.cutouts: rings.append(move.call(c))
	for i in board.items:
		if i.kind != "pad" or i.drill <= 0 or not _is_inside(board, outline, i): continue
		var way := BoardPlot.hole(board, i)
		if way[0].is_equal_approx(way[1]): rings.append([move.call(PackedVector2Array([way[0]]))[0], i.drill / 2])
		else: rings.append(move.call(BoardMesh.capsule(way[0], way[1], i.drill / 2)))
	return [_prism(rings, 0, board.rules.thickness, Transform3D.IDENTITY), BoardMesh.colour_of(board, "F.Mask", BoardMesh.MASKS.green)]

## A hole that cuts the edge would open the body: it is left out.
static func _is_inside(board: PcbBoard, outline: PackedVector2Array, i: Dictionary) -> bool:
	if not Geometry2D.is_point_in_polygon(i.at, outline): return false
	var hole := { "pts": BoardPlot.hole(board, i), "r": i.drill / 2 }
	for ring in [outline] + board.cutouts: if PcbBoard.gap(hole, { "pts": PcbBoard.closed(ring).slice(0, 2), "r": 0.0 }) <= 0.01 or Array(range(ring.size())).any(func(k): return Geometry2D.get_closest_point_to_segment(i.at, ring[k], ring[(k + 1) % ring.size()]).distance_to(i.at) <= i.drill / 2 + 0.01): return false
	return true

func _of_body(s: Dictionary) -> Array:
	match s.kind:
		"block": return [_prism([PackedVector2Array(Array(s.pts).map(func(p): return Vector2(p.x, -p.y)))], s.low, s.high, Transform3D.IDENTITY), s.color]
		"rod":
			var a := Vector3(s.a.x, -s.a.y, s.a.z)
			var up := Vector3(s.b.x, -s.b.y, s.b.z) - a
			var x := up.cross(Vector3.RIGHT if absf(up.normalized().x) < 0.8 else Vector3.UP).normalized()
			return [_prism([[Vector2.ZERO, s.r]], 0, up.length(), Transform3D(x, up.normalized().cross(x), up.normalized(), a)), s.color]
	return [_dome(Vector3(s.a.x, -s.a.y, s.a.z), s.r), s.color]

## A plate between two heights. The first ring is the outside, the others are holes. A ring is its points, or [middle, radius].
func _prism(rings: Array, low: float, high: float, t: Transform3D) -> String:
	var tops := PackedStringArray()
	var bottoms := PackedStringArray()
	var faces := PackedStringArray()
	for r in rings.size():
		var hole := r > 0
		var bound := "FACE_BOUND" if hole else "FACE_OUTER_BOUND"
		if rings[r] is Array:
			var c: Vector2 = rings[r][0]
			var radius: float = rings[r][1]
			var ends := []
			var circles := []
			for h in [low, high]:
				var v := _add("VERTEX_POINT('',%s)" % _point(t * Vector3(c.x + radius, c.y, h)))
				ends.append(v)
				circles.append(_add("EDGE_CURVE('',%s,%s,%s,.T.)" % [v, v, _add("CIRCLE('',%s,%s)" % [_axes(t * Transform3D(Basis.IDENTITY, Vector3(c.x, c.y, h))), _n(radius)])]))
			var seam := _line(ends[0], ends[1], t * Vector3(c.x + radius, c.y, low), t * Vector3(c.x + radius, c.y, high))
			tops.append(_add("%s('',%s,.T.)" % [bound, _loop([[circles[1], not hole]])]))
			bottoms.append(_add("%s('',%s,.T.)" % [bound, _loop([[circles[0], hole]])]))
			var around := _add("FACE_OUTER_BOUND('',%s,.T.)" % _loop([[circles[0], not hole], [seam, true], [circles[1], hole], [seam, false]]))
			faces.append(_add("ADVANCED_FACE('',(%s),%s,.%s.)" % [around, _add("CYLINDRICAL_SURFACE('',%s,%s)" % [_axes(t * Transform3D(Basis.IDENTITY, Vector3(c.x, c.y, low))), _n(radius)]), "F" if hole else "T"]))
			continue
		var pts := PackedVector2Array()
		for p in rings[r]: if pts.is_empty() or p.distance_to(pts[-1]) > 1e-4: pts.append(p)
		if pts.size() > 1 and pts[0].distance_to(pts[-1]) <= 1e-4: pts.resize(pts.size() - 1)
		if Geometry2D.is_polygon_clockwise(pts) == not hole: pts.reverse()      # Y goes up here, so this is what Godot calls clockwise turned over
		var n := pts.size()
		var at := [low, high].map(func(h): return Array(pts).map(func(p): return t * Vector3(p.x, p.y, h)))
		var v := at.map(func(row): return row.map(func(p): return _add("VERTEX_POINT('',%s)" % _point(p))))
		var along := [0, 1].map(func(e): return range(n).map(func(k): return _line(v[e][k], v[e][(k + 1) % n], at[e][k], at[e][(k + 1) % n])))
		var up := range(n).map(func(k): return _line(v[0][k], v[1][k], at[0][k], at[1][k]))
		tops.append(_add("%s('',%s,.T.)" % [bound, _loop(along[1].map(func(e): return [e, true]))]))
		var back: Array = along[0].map(func(e): return [e, false])
		back.reverse()
		bottoms.append(_add("%s('',%s,.T.)" % [bound, _loop(back)]))
		for k in n:
			var side: Vector3 = (at[0][(k + 1) % n] - at[0][k]).normalized()
			var plane := _add("PLANE('',%s)" % _axes(Transform3D(side, t.basis.z, side.cross(t.basis.z), at[0][k])))
			faces.append(_add("ADVANCED_FACE('',(%s),%s,.T.)" % [_add("FACE_OUTER_BOUND('',%s,.T.)" % _loop([[along[0][k], true], [up[(k + 1) % n], true], [along[1][k], false], [up[k], false]])), plane]))
	faces.append(_add("ADVANCED_FACE('',(%s),%s,.T.)" % [",".join(tops), _add("PLANE('',%s)" % _axes(t * Transform3D(Basis.IDENTITY, Vector3(0, 0, high))))]))
	faces.append(_add("ADVANCED_FACE('',(%s),%s,.T.)" % [",".join(bottoms), _add("PLANE('',%s)" % _axes(t * Transform3D(Basis(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD), Vector3(0, 0, low))))]))
	return _add("MANIFOLD_SOLID_BREP('',%s)" % _add("CLOSED_SHELL('',(%s))" % ",".join(faces)))

func _dome(middle: Vector3, r: float) -> String:
	var v := _add("VERTEX_POINT('',%s)" % _point(middle + Vector3(r, 0, 0)))
	var tip := _add("VERTEX_POINT('',%s)" % _point(middle + Vector3(0, 0, r)))
	var here := _axes(Transform3D(Basis.IDENTITY, middle))
	var circle := _add("EDGE_CURVE('',%s,%s,%s,.T.)" % [v, v, _add("CIRCLE('',%s,%s)" % [here, _n(r)])])
	# The seam goes from the edge to the tip and back.
	var seam := _add("EDGE_CURVE('',%s,%s,%s,.T.)" % [v, tip, _add("CIRCLE('',%s,%s)" % [_axes(Transform3D(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN, middle)), _n(r)])])
	var ball := _add("ADVANCED_FACE('',(%s),%s,.T.)" % [_add("FACE_OUTER_BOUND('',%s,.T.)" % _loop([[circle, true], [seam, true], [seam, false]])), _add("SPHERICAL_SURFACE('',%s,%s)" % [here, _n(r)])])
	var disc := _add("ADVANCED_FACE('',(%s),%s,.T.)" % [_add("FACE_OUTER_BOUND('',%s,.T.)" % _loop([[circle, false]])), _add("PLANE('',%s)" % _axes(Transform3D(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD, middle)))])
	return _add("MANIFOLD_SOLID_BREP('',%s)" % _add("CLOSED_SHELL('',(%s,%s))" % [ball, disc]))

func _line(from: String, to: String, a: Vector3, b: Vector3) -> String:
	return _add("EDGE_CURVE('',%s,%s,%s,.T.)" % [from, to, _add("LINE('',%s,%s)" % [_point(a), _once("VECTOR('',%s,1.)" % _direction((b - a).normalized()))])])
## `edges`: [edge, does it run forwards]
func _loop(edges: Array) -> String: return _add("EDGE_LOOP('',(%s))" % ",".join(edges.map(func(e): return _add("ORIENTED_EDGE('',*,*,%s,.%s.)" % [e[0], "T" if e[1] else "F"]))))
func _axes(t: Transform3D) -> String: return _once("AXIS2_PLACEMENT_3D('',%s,%s,%s)" % [_point(t.origin), _direction(t.basis.z), _direction(t.basis.x)])
func _point(p: Vector3) -> String: return _once("CARTESIAN_POINT('',(%s,%s,%s))" % [_n(p.x), _n(p.y), _n(p.z)])
func _direction(p: Vector3) -> String: return _once("DIRECTION('',(%s,%s,%s))" % [_n(p.x, 9), _n(p.y, 9), _n(p.z, 9)])

func _add(text: String) -> String:
	_out.append("#%d=%s;" % [_out.size() + 1, text])
	return "#%d" % _out.size()
func _once(text: String) -> String:
	if not _known.has(text): _known[text] = _add(text)
	return _known[text]
static func _n(v: float, digits := 5) -> String:
	var text := String.num(v, digits)
	return "0." if text in ["-0", "0", "-0.0", "0.0"] else text if "." in text else text + "."
static func _word(text: String) -> String: return RegEx.create_from_string("[^ -~]|'|\\\\").sub(text, "_", true)

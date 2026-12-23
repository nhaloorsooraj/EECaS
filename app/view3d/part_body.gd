class_name PartBody
## A simple body for a part without a 3D model, made from the name of its footprint, its drawing and its pads.
##
## It is a list of solids, X to the right, Y down the board as in the footprint, Z up, in mm:
## { kind: "block", pts, low, high }, { kind: "rod", a, b, r } or { kind: "dome", a (the middle), r }, each with a color.

const BLACK := Color(0.1, 0.1, 0.11)
const TIN := Color(0.8, 0.8, 0.82)
const GOLD := Color(0.9, 0.72, 0.3)
const HEIGHTS := { "0201": 0.3, "0402": 0.4, "0603": 0.55, "0805": 0.7, "1206": 0.9, "1210": 1.1, "2010": 0.7, "2512": 0.7 }
const LENGTHS := { "0201": Vector2(0.6, 0.3), "0402": Vector2(1, 0.5), "0603": Vector2(1.6, 0.8), "0805": Vector2(2, 1.25), "1206": Vector2(3.2, 1.6), "1210": Vector2(3.2, 2.5), "2010": Vector2(5, 2.5), "2512": Vector2(6.3, 3.2) }
## These are not things on the board.
const NOTHING := "MountingHole|TestPoint|Fiducial|Logo|Symbol|NetTie|SolderJumper|Jumper|MouseBite|Pad_|Edge|LOGO|OSHW|kibuzzard|_PCB|PCB_|CardEdge"

static func solids(f: Dictionary) -> Array:
	var title: String = f.name.get_slice(":", f.name.count(":"))
	var pads: Array = f.pads.filter(func(p): return not p.get("plain"))
	if pads.is_empty() or RegEx.create_from_string(NOTHING).search(title): return []
	var out := []
	var box := body_of(f)
	var through: bool = pads.any(func(p): return p.drill > 0)
	var has := func(pattern: String) -> RegExMatch: return RegEx.create_from_string(pattern).search(title)
	var size: RegExMatch = has.call("(0201|0402|0603|0805|1206|1210|2010|2512)")
	if title.begins_with("RaspberryPi_Pico"):
		_block(out, Rect2(-10.5, -25.5, 21, 51), 1.6, 2.6, Color(0.05, 0.35, 0.15))
		_block(out, Rect2(-4, -26.8, 8, 5.6), 2.6, 5.2, TIN)
		_block(out, Rect2(-3.5, -3.5, 7, 7), 2.6, 3.5, BLACK)
		for p in pads: _pin(out, p, 1.6)
		for x in [-8.89, 8.89]: _block(out, Rect2(x - 1.27, -25.4, 2.54, 50.8), 0, 1.6, BLACK)
	elif size and not through and pads.size() == 2:
		var s: Vector2 = LENGTHS[size.get_string(1)]
		var turned: bool = absf(pads[0].at[1] - pads[1].at[1]) > absf(pads[0].at[0] - pads[1].at[0])
		var h: float = HEIGHTS[size.get_string(1)]
		var kind := title.left(1)
		var color: Color = { "R": BLACK, "C": Color(0.72, 0.57, 0.4), "L": Color(0.95, 0.93, 0.85) if title.begins_with("LED") else Color(0.3, 0.3, 0.32), "F": Color(0.2, 0.5, 0.3) }.get(kind, BLACK)
		var part := func(from: float, to: float, high: float, c: Color) -> void:
			var r := Rect2(from, -s.y / 2, to - from, s.y)
			_block(out, Rect2(r.position.y, r.position.x, r.size.y, r.size.x) if turned else r, 0, high, c)
		part.call(-s.x / 2, -s.x * 0.3, h, TIN)
		part.call(-s.x * 0.3, s.x * 0.3, h * 0.97, color)
		part.call(s.x * 0.3, s.x / 2, h, TIN)
	elif has.call("^(R|D|L|C)_.*Axial|^D_(DO|A-405)|^R_Axial") and pads.size() == 2:
		var a := PcbBoard.vec(pads[0].at)
		var b := PcbBoard.vec(pads[1].at)
		var along := (b - a).normalized()
		var wide := minf(box.size.x, box.size.y) * 0.46
		var half := minf(maxf(box.size.x, box.size.y) / 2, a.distance_to(b) / 2 - 0.8)
		var high := maxf(wide, 0.5) + 0.1
		var mid := (a + b) / 2
		_rod(out, mid - along * half, high, mid + along * half, high, wide, Color(0.85, 0.72, 0.5) if title.begins_with("R") else Color(0.15, 0.15, 0.15) if "DO-41" in title or "DO-201" in title else Color(0.8, 0.45, 0.25))
		if title.begins_with("R"): for k in 4: _rod(out, mid + along * half * (-0.62 + 0.34 * k), high, mid + along * half * (-0.5 + 0.34 * k), high, wide * 1.02, [Color(0.55, 0.3, 0.1), BLACK, Color(0.8, 0.1, 0.1), GOLD][k])
		for p in [a, b]:
			_rod(out, p, -2.5, p, high, 0.3, TIN)
			_rod(out, p, high, mid, high, 0.3, TIN)
	elif has.call("^LED_D\\d") and through:
		var r := maxf(has.call("^LED_D([\\d.]+)").get_string(1).to_float() / 2, 1)
		var mid := _middle(pads)
		var red := Color(0.85, 0.1, 0.1, 0.75)
		_rod(out, mid, 0.5, mid, 1.5, r * 1.15, red)
		_rod(out, mid, 1.5, mid, r * 2.4, r, red)
		out.append({ "kind": "dome", "a": Vector3(mid.x, mid.y, r * 2.4), "r": r, "color": red })
		for p in pads: _pin(out, p, 1.5)
	elif has.call("^CP?_(Radial|Elec)") and (through or "Elec" in title):
		var mid := box.get_center()
		var r := minf(box.size.x, box.size.y) / 2 * 0.97
		var h := clampf(r * 3, 4, 25) if through else r * 1.9
		_rod(out, mid, 0.2, mid, h, r, Color(0.12, 0.14, 0.3))
		_rod(out, mid, h, mid, h + 0.05, r * 0.88, TIN)
		for p in pads: if through: _pin(out, p, 0.3)
	elif title.begins_with("C_Disc") or title.begins_with("C_Rect"):
		var thick := minf(box.size.x, box.size.y)
		var r := maxf(box.size.x, box.size.y) / 2
		var mid := box.get_center()
		if title.begins_with("C_Rect"): _block(out, box, 0.3, clampf(r * 1.6, 4, 20), Color(0.75, 0.2, 0.15))
		else:
			var by := Vector2(0, thick / 2) if box.size.x > box.size.y else Vector2(thick / 2, 0)
			_rod(out, mid - by, r + 1, mid + by, r + 1, r, Color(0.85, 0.5, 0.15))
		for p in pads: _pin(out, p, 1.5)
	elif has.call("PinHeader"):
		for p in pads:
			var at := PcbBoard.vec(p.at)
			if through:
				_block(out, Rect2(at - Vector2(1.27, 1.27), Vector2(2.54, 2.54)) if not "P1.27" in title else Rect2(at - Vector2(0.63, 0.63), Vector2(1.27, 1.27)), 0, 2.54 if not "P1.27" in title else 1.5, BLACK)
				_block(out, Rect2(at - Vector2(0.32, 0.32), Vector2(0.64, 0.64)) if not "P1.27" in title else Rect2(at - Vector2(0.2, 0.2), Vector2(0.4, 0.4)), -3, 8.5, GOLD)
	elif has.call("PinSocket"):
		_block(out, box, 0, 8.5, BLACK)
		for p in pads: _pin(out, p, 1)
	elif has.call("JST|Molex|Connector|Phoenix|TerminalBlock|Header|Conn_|^USB|Jack|Barrel"):
		var metal: bool = has.call("USB|HDMI|RJ45") != null
		_block(out, box, 0.05, clampf(minf(box.size.x, box.size.y), 2.5, 10), TIN if metal else Color(0.2, 0.45, 0.25) if "Phoenix" in title or "TerminalBlock" in title else Color(0.93, 0.91, 0.84))
		_feet(out, pads, box, 1)
	elif has.call("^TO-92"):
		var mid := _middle(pads) if box.size == Vector2.ZERO else box.get_center()
		_block_of(out, PackedVector2Array(range(17).map(func(k): return mid + Vector2.from_angle(PI * (1.17 - 0.0) + 1.66 * PI * -(k / 16.0) + PI) * 2.3)), 4, 8.8, BLACK)
		for p in pads: _pin(out, p, 4)
	elif has.call("^TO-2(20|47|18|51|62)") and through:
		var low := minf(box.size.y, 4.6)
		_block(out, Rect2(box.position.x, box.position.y + 1.3, box.size.x, low - 1.3), 4, 13.2, BLACK)
		_block(out, Rect2(box.position.x, box.position.y, box.size.x, 1.3), 4, 19.5, TIN)
		for p in pads: _pin(out, p, 4)
	elif has.call("^SW_|Button|PUSH"):
		_block(out, box, 0.1, 3.5, Color(0.2, 0.2, 0.22))
		var mid := box.get_center()
		_rod(out, mid, 3.5, mid, 5 if through else 4.3, minf(box.size.x, box.size.y) * 0.28, BLACK)
		_feet(out, pads, box, 0.6)
	elif has.call("Crystal|Oscillator|Resonator"):
		_block(out, box, 0.05, 3.5 if through else 0.9, TIN)
		_feet(out, pads, box, 0.2)
	else:
		# A chip, or something of which only the size is known.
		var h := 3.5 if through else clampf(minf(box.size.x, box.size.y) * 0.4, 0.5, 1.6)
		if through and not has.call("DIP"): h = clampf(minf(box.size.x, box.size.y), 2.5, 12)
		var flat: bool = has.call("QFN|DFN|SON|LGA|BGA|WLCSP") != null
		_block(out, box, 0.02 if flat else 0.5 if through else 0.12, h if through or not flat else 0.85, BLACK if pads.size() > 2 or not through else Color(0.35, 0.37, 0.42))
		if pads.size() > 5: _rod(out, _corner(box, pads), h - 0.01 if not flat else 0.84, _corner(box, pads), h + 0.01 if not flat else 0.86, minf(0.5, minf(box.size.x, box.size.y) * 0.08), Color(0.5, 0.5, 0.5))
		if not flat: _feet(out, pads, box, 1.6 if through else h * 0.5)
	return out

static func _corner(box: Rect2, pads: Array) -> Vector2:
	var in_by := minf(box.size.x, box.size.y) * 0.18
	var small := box.grow(-in_by)
	return PcbBoard.vec(pads[0].at).clamp(small.position, small.end)

static func _middle(pads: Array) -> Vector2: return pads.reduce(func(sum, p): return sum + PcbBoard.vec(p.at), Vector2.ZERO) / pads.size()

static func _block(out: Array, r: Rect2, low: float, high: float, color: Color) -> void: _block_of(out, PcbBoard.corners(r), low, high, color)
static func _block_of(out: Array, pts: PackedVector2Array, low: float, high: float, color: Color) -> void: out.append({ "kind": "block", "pts": pts, "low": low, "high": high, "color": color })
static func _rod(out: Array, a: Vector2, za: float, b: Vector2, zb: float, r: float, color: Color) -> void:
	if a != b or za != zb: out.append({ "kind": "rod", "a": Vector3(a.x, a.y, za), "b": Vector3(b.x, b.y, zb), "r": r, "color": color })
static func _pin(out: Array, pad: Dictionary, high: float) -> void: _rod(out, PcbBoard.vec(pad.at), -2.8, PcbBoard.vec(pad.at), high, clampf(pad.drill * 0.36, 0.15, 0.6), TIN)

## From each pad to the body.
static func _feet(out: Array, pads: Array, box: Rect2, high: float) -> void:
	for p in pads:
		var at := PcbBoard.vec(p.at)
		var to := at.clamp(box.position, box.end)
		if p.drill > 0:
			_pin(out, p, high)
			if to.distance_to(at) > 0.1:
				var side := (to - at).orthogonal().normalized() * 0.5
				_block_of(out, PackedVector2Array([at - side, to - side, to + side, at + side]), high - 0.25, high, TIN)
			continue
		var pad_box := PcbBoard.box(PcbBoard.pad_shape(p, Transform2D.IDENTITY))
		if box.encloses(pad_box): continue
		var across := pad_box.size.y > pad_box.size.x      # the foot goes along the pad
		var wide := minf(pad_box.size.x, pad_box.size.y) * 0.7
		var foot := pad_box.grow_individual(-(pad_box.size.x - wide) / 2 if across else -0.1, -0.1 if across else -(pad_box.size.y - wide) / 2, -(pad_box.size.x - wide) / 2 if across else -0.1, -0.1 if across else -(pad_box.size.y - wide) / 2)
		_block(out, foot, 0, 0.18, TIN)
		var reach := foot.merge(Rect2(Vector2(foot.get_center().x if across else to.x, to.y if across else foot.get_center().y), Vector2.ZERO))
		var near := box.intersection(reach.grow(0.01))
		if not near.has_area() and reach != foot: _block(out, reach, 0.05, 0.2, TIN)
		if high > 0.4:
			_block(out, Rect2(to - Vector2(wide / 2 if across else 0.12, 0.12 if across else wide / 2), Vector2(wide if across else 0.24, 0.24 if across else wide)), 0.05, high, TIN)

## The outline of the part itself: from the assembly drawing, else from the print, else from the pads.
static func body_of(f: Dictionary) -> Rect2:
	for layer in ["F.Fab", "B.Fab", "F.CrtYd"]:
		var out := Rect2()
		for d in f.get("art", []):
			if d.layer != layer or d.shape not in ["line", "rect", "circle", "arc", "poly"]: continue
			var pts := PcbArt.path(d)
			var box := PcbBoard.box({ "pts": pts, "r": 0.0 })
			out = out.merge(box) if out.has_area() or out.position != Vector2.ZERO else box
		if out.has_area() and minf(out.size.x, out.size.y) > 0.2: return out.grow(-0.25) if layer == "F.CrtYd" and minf(out.size.x, out.size.y) > 1 else out
	var out := Rect2()
	for line in f.get("silk", []): for p in line: out = out.expand(PcbBoard.vec(p)) if out.has_area() or out.position != Vector2.ZERO else Rect2(PcbBoard.vec(p), Vector2(0.001, 0.001))
	if minf(out.size.x, out.size.y) > 0.5: return out.grow(-0.12)
	return PcbBoard.bounds_of(f).grow(-0.1)

# ---- As a mesh, in the axes of PartModels ----
static func mesh(f: Dictionary) -> ArrayMesh:
	var out := ArrayMesh.new()
	var by_color := {}
	for s in solids(f): by_color.get_or_add(s.color, []).append(s)
	for color in by_color:
		var to := BoardMesh.new()
		for s in by_color[color]:
			match s.kind:
				"block":
					var corners := Geometry2D.triangulate_polygon(s.pts)
					to.add_wall(s.pts, s.low, s.high)
					to.add_flat(s.pts, corners, s.high, true)
					to.add_flat(s.pts, corners, s.low, false)
				"rod": _add_round(to, _to_godot(s.a), _to_godot(s.b), s.r)
				"dome": _add_dome(to, _to_godot(s.a), s.r)
		var made := to.mesh()
		if made.get_surface_count() == 0: continue
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, made.surface_get_arrays(0))
		var metal: bool = color in [TIN, GOLD]
		out.surface_set_material(out.get_surface_count() - 1, BoardMesh.solid_material(color, 0.35 if metal else 0.6, 0.6 if metal else 0.0))
	return out

static func _to_godot(p: Vector3) -> Vector3: return Vector3(p.x, p.z, p.y)

static func _add_round(to: BoardMesh, a: Vector3, b: Vector3, r: float) -> void:
	var up := (b - a).normalized()
	var x := up.cross(Vector3.RIGHT if absf(up.x) < 0.8 else Vector3.UP).normalized()
	var y := up.cross(x)
	var n := 12 if r < 0.5 else 28
	var first := to.points.size()
	for k in n + 1:
		var out := x * cos(TAU * k / n) + y * sin(TAU * k / n)
		for p in [a, b]:
			to.points.append(p + out * r)
			to.normals.append(out)
	for k in n:
		var i := first + k * 2
		to.corners.append_array([i, i + 1, i + 3, i, i + 3, i + 2])
	for end in 2:
		var start := to.points.size()
		for k in n:
			to.points.append((b if end else a) + (x * cos(TAU * k / n) + y * sin(TAU * k / n)) * r)
			to.normals.append(up if end else -up)
		for k in range(1, n - 1): to.corners.append_array([start, start + k, start + k + 1] if end else [start, start + k + 1, start + k])

static func _add_dome(to: BoardMesh, middle: Vector3, r: float) -> void:
	var first := to.points.size()
	for row in 7: for k in 25:
		var v := Vector3(cos(TAU * k / 24) * cos(PI / 12 * row), sin(PI / 12 * row), sin(TAU * k / 24) * cos(PI / 12 * row))
		to.points.append(middle + v * r)
		to.normals.append(v)
	for row in 6: for k in 24:
		var i := first + row * 25 + k
		to.corners.append_array([i, i + 1, i + 26, i, i + 26, i + 25])

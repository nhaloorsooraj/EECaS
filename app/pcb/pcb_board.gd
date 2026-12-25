class_name PcbBoard
## A board: what is on it, what is joined to what, and the rule check. All sizes in mm.
##
## A shape is { pts, r }: one point (round), two (a line) or a convex area, grown by the radius r.
## Copper has no net of its own. It belongs to the net of the pads it touches, so the board follows the circuit.

const EVERY := PcbLayers.EVERY
const FRONT := 1
const BACK := 2
const BOTH := 3
const CELL := 4.0            ## mm, of the grid that finds neighbours
const RULES := { "sides": BOTH, "track": 0.3, "power": 1.0, "clearance": 0.2, "via": 0.8, "drill": 0.4, "edge": 0.4, "min_track": 0.15, "min_ring": 0.13, "min_drill": 0.3, "min_clearance": 0.0, "uvia": 0.3, "uvia_drill": 0.1, "min_uvia": 0.2, "min_uvia_drill": 0.1, "micro": false, "thickness": 1.6, "via_only": false, "teardrops": false, "origin": [0.0, 0.0], "grid_at": [0.0, 0.0],
	"pair": 0.2, "pair_gap": 0.2, "length": 50.0, "wave": 2.0, "wave_gap": 0.6, "way": "shove" }

# ---- Saved ----
var outline := PackedVector2Array()
var cutouts := []            ## holes in the board, each a PackedVector2Array
var rules := RULES.duplicate()
var parts := {}              ## "R1" -> { footprint, component, at, angle, back }. Parts that left the circuit keep their place.
var tracks := []             ## { layer, width, a, b }
var vias := []               ## { at, size, drill, layers, micro }: without layers it goes through all. micro: made by a laser, between neighbours
var zones := []              ## { layer, pad, pts, ... }: an area on these layers, filled with the net of this pad ("U1/GND4"). See zone_net and _pour
var texts := []              ## { text, at, height, back }
var page := {}               ## { paper, block }: the lists of the KiCad file for the paper and its title block, as text
var drawings := []           ## on the other layers, see PcbArt
var pads := []               ## of a footprint that is edited, see FootprintEditor. A board has none
var footprints := {}         ## name -> footprint, so that a board opens without the library

var edge := {}               ## { ids, sum }: the lines in KiCad's file that the outline was made of, and edge_sum() then
var sums := {}               ## id -> what KicadBoardWriter knows a thing by, as it was in the file
var source := ""             ## KiCad's file that this board came from

# ---- From the circuit ----
var circuit := {}            ## "R1" -> { component, value, pins: { pad number -> pin key } }
var net_of := {}             ## pin key "R1/1" -> net name
var _file_names := {}        # the other way round
var _own_names := {}         # name of a net in KiCad's file -> its name in the circuit
var net_rules := {}          ## net name -> its class, a dictionary as in NetClasses. Those of the default class are not here

# ---- Worked out by update() ----
var items := []              ## { kind, ref, key, shape, box, layers, at, drill, net, group, index }
var constraints := []        ## between drawings, see Constraints
var _graphics := []          # while areas are filled, see graphics()
var fills := []              ## { zone, layer, pts, net }
var shorts := []             ## { text, at }: copper of different nets that touches
var tight := []              ## { text, at }: copper of different nets that is too close
var changes := []            ## [part, text]: what the last follow() did
var ratsnest := []           ## [from, to, net]
var own_rules := "":         ## one's own rules as text, see BoardRules
	set(value):
		own_rules = value
		_own = BoardRules.read(value)
var _own := BoardRules.new()
var drawn_between := EVERY    ## the layers from the one that is drawn on to the one that a via leads to, set by PcbCanvas
var problems := []           ## { text, at, warning }, by check()
var trouble := ""            ## why areas are not filled
var _cells := {}             # a grid over the items: cell -> their places in `items`
var _known := {}              # of the last _neighbours()
var _known_count := 0
var _known_reach := -1.0
var _pairs := []
var _touch := {}             # what was found by _touches()
static var _filler := TrackRouter.new()

# ---- File ----
func to_text() -> String:
	return JSON.stringify({ "format": "rp2040 workbench pcb", "version": 1, "unit": "mm", "outline": _list(outline), "rules": rules, "parts": parts, "cutouts": cutouts.map(_list), "tracks": tracks,
		"vias": vias, "zones": zones.map(_zone_text), "texts": texts, "drawings": drawings, "constraints": constraints, "footprints": footprints, "edge": edge, "sums": sums, "own_rules": own_rules, "page": page, "source": source }, "\t")

## False if the text is not a board.
func from_text(text: String) -> bool:
	var data = JSON.parse_string(text)
	if not data is Dictionary or data.get("format") != "rp2040 workbench pcb": return false
	outline = points(data.outline)
	rules = RULES.merged(data.rules, true)
	rules.sides = int(rules.sides)
	for key in ["parts", "tracks", "vias", "zones", "texts", "drawings", "constraints", "footprints", "edge", "sums", "own_rules", "page", "source"]: set(key, data.get(key, get(key)))
	for t in tracks + zones: t.layer = int(t.layer)
	for v in vias: if v.has("layers"): v.layers = int(v.layers)
	cutouts = data.get("cutouts", []).map(points)
	for z in zones: for f in z.get("filled", []):
		f.layer = int(f.layer)
		f.pts = points(f.pts)
	return true

const STEPS := ["outline", "cutouts", "rules", "parts", "tracks", "vias", "zones", "texts", "drawings", "constraints", "own_rules", "page", "pads"]
## All that can be undone. Footprints only get more, so they are not in it.
func state() -> PackedByteArray: return var_to_bytes(STEPS.map(get))
func set_state(bytes: PackedByteArray) -> void:
	var values: Array = bytes_to_var(bytes)
	for i in STEPS.size(): set(STEPS[i], values[i])

static func _zone_text(zone: Dictionary) -> Dictionary:
	return zone.merged({ "filled": zone.filled.map(func(f): return { "layer": f.layer, "pts": _list(f.pts) }) }, true) if zone.has("filled") else zone

static func _list(points: Variant) -> Array: return Array(points).map(func(p): return [snappedf(p.x, 1e-4), snappedf(p.y, 1e-4)])
static func points(list: Array) -> PackedVector2Array: return PackedVector2Array(list.map(func(p): return Vector2(p[0], p[1])))
## Of a polygon, without a sign.
static func area_of(pts: PackedVector2Array) -> float:
	var sum := 0.0
	for i in pts.size(): sum += (pts[i] - pts[0]).cross(pts[(i + 1) % pts.size()] - pts[0])
	return absf(sum) / 2
func edge_sum() -> int: return str(_list(outline), cutouts.map(_list)).hash()
static func corners(r: Rect2) -> PackedVector2Array: return [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
static func closed(pts: PackedVector2Array) -> PackedVector2Array: return pts + pts.slice(0, 1)
static func vec(p: Array) -> Vector2: return Vector2(p[0], p[1])
static func arr(p: Vector2) -> Array: return [snappedf(p.x, 1e-4), snappedf(p.y, 1e-4)]

## The layers that have copper, see PcbLayers.
func copper() -> int: return rules.sides
## What copper of this net needs around it.
func clearance_of(net: String) -> float: return maxf(rules.min_clearance, net_rules[net].get("clearance", rules.clearance) if net_rules.has(net) else rules.clearance)
## A pad can have its own.
func _clearance(i: Dictionary) -> float: return i.pad.clearance if i.kind == "pad" and i.pad.has("clearance") else clearance_of(net_name(i))
func clearance_between(a: Dictionary, b: Dictionary) -> float:
	var own: Dictionary = _own.limit("clearance", self, a, b) if _own.rules else {}
	return own.min if own.has("min") else maxf(_clearance(a), _clearance(b))
func via_layers(via: Dictionary) -> int: return via.get("layers", PcbLayers.EVERY) & copper()

# ---- Following the circuit ----
func follow(sheet: Sheet, finish := true) -> void:
	var before := _summary()
	_follow(sheet)
	if finish: update()
	changes = _changes(before, _summary())

## "R1" -> { its footprint, its value, and the net of each pad }
func _summary() -> Dictionary:
	var out := {}
	for ref in circuit:
		if not parts.has(ref): continue
		var nets := {}
		for number in circuit[ref].pins: nets[number] = net_of.get(circuit[ref].pins[number], "")
		out[ref] = { "footprint": parts[ref].footprint, "value": circuit[ref].value, "nets": nets }
	return out

static func _changes(before: Dictionary, now: Dictionary) -> Array:
	if before.is_empty(): return []      # it was just opened
	var out := []
	for ref in now:
		if not before.has(ref):
			out.append([ref, "%s is new: %s" % [ref, now[ref].footprint]])
			continue
		for key in ["footprint", "value"]: if now[ref][key] != before[ref][key]: out.append([ref, "%s: %s is now %s" % [ref, key, now[ref][key]]])
		for number in now[ref].nets:
			var was: String = before[ref].nets.get(number, "")
			var net: String = now[ref].nets[number]
			if was != net: out.append([ref, "%s pad %s: %s is now %s" % [ref, number, was if was else "no net", net if net else "no net"]])
	for ref in before: if not now.has(ref): out.append([ref, "%s is gone" % ref])
	return out

func _follow(sheet: Sheet) -> void:
	circuit.clear()
	net_of.clear()
	var nets := CircuitSync.nets_of(sheet)
	for n in nets: if nets[n].pins.size() + nets[n].power.size() + nets[n].labels.size() > 1: for key in nets[n].pins: net_of[key] = sheet.net_title(n)
	var real := CircuitSync.real_parts(sheet)
	for own in real:
		var part: PartNode = real[own]
		if part.pins.is_empty(): continue          # a logo, or a hole without copper
		var ref := part.package_ref()
		var pins: Dictionary = circuit.get(ref, {}).get("pins", {})       # another unit of the same chip has some of them
		var count: int = circuit.get(ref, {}).get("count", 0)
		var first := not circuit.has(ref)
		for pin: Pin in part.pins.values():
			count += 1
			var number := pin.number if pin.number else String(pin.name)
			number = { "A": "2", "K": "1" }.get(number, number)
			if not pin.number and not number.is_valid_int(): number = str(count)
			for one in number.split(","): pins[one.strip_edges()] = "%s/%s" % [own, pin.name]
		circuit[ref] = { "component": part.package(), "value": part.value_text(), "pins": pins, "count": count }
		if not first:
			if parts[ref].get("new"): set_footprint(ref, _footprint_for(part, count))
			continue
		var place: Dictionary = parts.get(ref, {})
		var look := fposmod(snappedf(rad_to_deg(part.orientation().get_rotation()), 0.1), 360)
		if place.has("look") and fposmod(place.look, 360) != look and not _has_tracks(ref): place.angle = fposmod(place.angle + place.look - look, 360)      # it was turned in the circuit
		if place: place.look = look
		var asked: String = part.footprint if part is CustomPart else ""
		if place and place.get("asked", asked) != asked and Footprints.for_kicad(asked, count): set_footprint(ref, Footprints.for_kicad(asked, count))      # another one was chosen in the schematic
		if place: place.asked = asked
		if place and not place.has("component"): place.component = part.package()      # from KiCad's board: it has its footprint already
		if place.get("component") != part.package():
			parts[ref] = { "component": part.package(), "at": [0, 0], "angle": 0.0, "back": false, "new": true, "look": look, "asked": asked }
			set_footprint(ref, _footprint_for(part, count))
	_add_loose(real.is_empty())
	_use_classes(sheet)
	_place_new()

## Parts of KiCad's board that are not in the circuit: holes and logos, or all of them if there is no circuit.
func _add_loose(all: bool) -> void:
	_own_names.clear()
	_file_names.clear()
	for ref in parts:
		if not circuit.has(ref) or not parts[ref].has("nets"): continue
		for number in parts[ref].nets:
			if parts[ref].nets[number] == "": continue
			var own: String = net_of.get(circuit[ref].pins.get(number, ""), "")
			if own: _own_names[parts[ref].nets[number]] = own
	for ref in parts:
		var p: Dictionary = parts[ref]
		if circuit.has(ref) or not p.has("nets") or not (all or p.get("loose")): continue
		var pins := {}
		for pad in footprint(ref).pads:
			var key := "%s/%s" % [ref, pad.number]
			pins[pad.number] = key
			if p.nets.get(pad.number): net_of[key] = own_name(p.nets[pad.number])
		circuit[ref] = { "component": "", "value": p.value, "pins": pins, "count": pins.size() }

## Widths and distances of the net classes. Those of the default class become the rules of the board when they change.
func _use_classes(sheet: Sheet) -> void:
	net_rules.clear()
	if sheet.net_settings.is_empty(): return
	var usual := NetClasses.find(sheet, NetClasses.DEFAULT)
	var sum := str(usual).hash()
	if usual and rules.get("default_class", 0) != sum:
		rules.default_class = sum
		rules.clearance = usual.get("clearance", rules.clearance)
		for rule in OF_CLASS: rules[rule] = usual.get(OF_CLASS[rule], rules[rule])
	var by_label := {}
	var of := NetClasses.of(sheet)
	for n in of: by_label[sheet.net_title(n)] = of[n]
	var done := {}
	for net in net_of.values():
		if done.has(net): continue
		done[net] = true
		var name: String = by_label.get(net, "")
		if name == "": name = NetClasses.by_title(sheet, net)
		if name != NetClasses.DEFAULT: net_rules[net] = NetClasses.find(sheet, name)

## The name in KiCad's file.
func file_name(net: String) -> String:
	if _file_names.is_empty(): for name in _own_names: _file_names.get_or_add(_own_names[name], name)
	return _file_names.get(net, net)

func own_name(net: String) -> String: return _own_names.get(net, net)

static func _footprint_for(part: PartNode, pins: int) -> String:
	var wanted := Footprints.for_kicad(part.footprint, pins) if part is CustomPart else ""
	return wanted if wanted else Footprints.choices(part.component(), pins)[0]

func _has_tracks(ref: String) -> bool:
	var own := items.filter(func(i): return i.ref == ref).map(func(i): return i.group)
	return items.any(func(i): return i.kind != "pad" and i.group in own)

func set_footprint(ref: String, title: String) -> bool:
	var made := Footprints.make(title)
	if made.is_empty() or made.pads.is_empty(): return false
	footprints[title] = made
	parts[ref].footprint = title
	return true

## Old reference -> new one.
func rename_parts(names: Dictionary) -> void:
	var renamed := {}
	for ref in parts: if names.has(ref): renamed[names[ref]] = parts[ref]
	for ref in parts: if not names.has(ref) and not renamed.has(ref): renamed[ref] = parts[ref]
	parts = renamed
	for ref in names: if parts.has(names[ref]): parts[names[ref]].erase("title")
	for z in zones:
		var own: String = z.pad.get_slice("/", 0)
		for ref in names:
			if own != ref and own.rstrip("ABCDEFGHIJKLMNOPQRSTUVWXYZ") != ref: continue
			z.pad = names[ref] + own.trim_prefix(ref) + z.pad.trim_prefix(own)
			break

func refs() -> Array: return circuit.keys().filter(func(r): return parts.has(r))
func footprint(ref: String) -> Dictionary: return footprints[parts[ref].footprint]

## New parts go in rows next to what is there. An empty board also gets an outline around them.
func _place_new() -> void:
	var fresh := refs().filter(func(r): return parts[r].get("new", false))
	if fresh.is_empty(): return
	fresh.sort_custom(func(a, b): return size_of(a).get_area() > size_of(b).get_area())
	var first := fresh.size() == refs().size() and outline.is_empty()
	var start := Vector2.ZERO
	if not first:
		var taken := Rect2(outline[0], Vector2.ZERO) if outline else Rect2()
		for p in outline: taken = taken.expand(p)
		for r in refs(): if r not in fresh: taken = taken.merge(box_of(r))
		start = Vector2(taken.end.x + 5, taken.position.y)
	var at := start
	var width := 0.0
	var tallest := maxf(50, size_of(fresh[0]).size.y)
	for r in fresh:
		var area := size_of(r).grow(1.0)
		if at.y + area.size.y > start.y + tallest + 4:
			at = Vector2(at.x + width + 1, start.y)
			width = 0
		parts[r].at = arr((at - area.position).snappedf(0.1))
		at.y += area.size.y
		width = maxf(width, area.size.x)
		parts[r].erase("new")
	if not first: return
	var all := box_of(fresh[0])
	for r in fresh: all = all.merge(box_of(r))
	all = all.grow(3)
	outline = corners(all)

# ---- Where things are ----
func place(ref: String) -> Transform2D: return place_of(parts[ref])
static func place_of(p: Dictionary) -> Transform2D:
	return Transform2D(deg_to_rad(-p.angle), vec(p.at)) * (Transform2D.FLIP_X if p.back else Transform2D.IDENTITY)

## Size of the part around its own origin.
func size_of(ref: String) -> Rect2: return bounds_of(footprint(ref))
static func bounds_of(f: Dictionary) -> Rect2:
	if f.has("box"): return f.box
	var boxes: Array = f.pads.map(func(pad): return box(pad_shape(pad, Transform2D.IDENTITY)))
	for line in f.silk: boxes.append(box({ "pts": points(line), "r": 0.0 }))
	for d in f.get("art", []): if d.shape != "text": boxes.append(box({ "pts": PcbArt.path(d), "r": 0.0 }))
	return boxes.reduce(func(a, b): return a.merge(b)).grow(0.25) if boxes else Rect2(-1, -1, 2, 2)
func box_of(ref: String) -> Rect2: return place(ref) * size_of(ref)

static func pad_shape(pad: Dictionary, t: Transform2D) -> Dictionary:
	var half := Vector2(pad.size[0], pad.size[1]) / 2
	var own := t * Transform2D(deg_to_rad(-pad.angle), vec(pad.at))
	if pad.has("offset"): own = own.translated_local(vec(pad.offset))
	var r := 0.0
	var pts: Array
	match pad.shape:
		"custom": return { "pts": own * points(pad.area), "r": 0.0 }
		"circle": return { "pts": PackedVector2Array([own.origin]), "r": half.x }
		"oval":
			r = minf(half.x, half.y)
			pts = [-(half - Vector2(r, r)), half - Vector2(r, r)]
			if half.x == half.y: pts = [Vector2.ZERO]
		_:
			r = pad.get("round", 0.0)
			half -= Vector2(r, r)
			pts = [-half, Vector2(half.x, -half.y), half, Vector2(-half.x, half.y)]
	return { "pts": own * PackedVector2Array(pts), "r": r }

## All areas that touch, in one outline. The largest one if some lie apart, and then `apart` gets the others.
static func merged(areas: Array, apart := []) -> PackedVector2Array:
	const FINE := 1000.0      # the polygon functions of Godot need big numbers
	var all := []
	for a in areas:
		var one: PackedVector2Array = Transform2D.IDENTITY.scaled(Vector2(FINE, FINE)) * a
		if Geometry2D.is_polygon_clockwise(one): one.reverse()
		var rest := []
		for b in all:
			var both := Geometry2D.merge_polygons(b, one).filter(func(p): return not Geometry2D.is_polygon_clockwise(p))
			if both.size() == 1: one = both[0]
			else: rest.append(b)
		all = rest + [one]
	all.sort_custom(func(a, b): return area_of(a) > area_of(b))
	apart.append_array(all.slice(1))
	return Transform2D.IDENTITY.scaled(Vector2.ONE / FINE) * all[0]

## Drawings and texts on copper, as { shape, layers, net, ref, at, title }. Only one that has a net in the file belongs to one.
func graphics() -> Array:
	var out := []
	var add := func(d: Dictionary, t: Transform2D, ref: String, turned: float) -> void:
		var on := PcbLayers.bit(d.layer) if not ref or not parts[ref].back else PcbLayers.turned(PcbLayers.bit(d.layer))
		if not on & copper(): return
		var lines := []
		PcbArt.add(lines, d, t, turned, { "REFERENCE": ref })
		var about := { "layers": on, "net": own_name(d.get("net", "")), "ref": ref, "title": DrawingFields.new(d).title() + (" of " + ref if ref else ""), "of": d }
		for l in lines:
			var path: PackedVector2Array = l[0]
			var shapes := [{ "pts": path.slice(0, -1) if path[0].is_equal_approx(path[-1]) else path, "r": l[1] / 2 }] if l[2] and path.size() > 3 else range(path.size() - 1).map(func(k): return line_shape(path[k], path[k + 1], l[1]))
			for s in shapes: out.append(about.merged({ "shape": s, "at": s.pts[0] }))
	for d in drawings: add.call(d, Transform2D.IDENTITY, "", 0.0)
	for ref in refs(): for d in footprint(ref).get("art", []): add.call(d, place(ref), ref, parts[ref].angle)
	return out

## Copper that a drawing touches or comes too close to.
func _check_graphics() -> void:
	var told := {}
	for g in graphics():
		var most := _widest_clearance()
		for i in near(box(g.shape).grow(most)):
			if not i.layers & g.layers or i.ref and i.ref == g.ref or g.net and g.net == net_name(i): continue
			var least := maxf(clearance_of(g.net), _clearance(i))
			var space := gap(g.shape, i.shape)
			if space >= least - 0.001 or told.has([g.of, i.id]): continue
			told[[g.of, i.id]] = true
			_report("%s on copper touches %s" % [g.title, title(i)] if space <= 0.001 else "%s on copper is %.2f mm from %s, %.2f is the least" % [g.title, space, title(i), least], _meeting(g.shape, i.shape))

## Where tracks, vias or areas are not allowed: the keep-out areas of the board and of the footprints on it, as { layer, keepout, pts, ... }.
func keepouts() -> Array:
	var out := zones.filter(func(z): return z.has("keepout"))
	for ref in refs():
		for k in footprint(ref).get("keeps", []):
			out.append(k.merged({ "ref": ref, "layer": PcbLayers.turned(k.layer) if parts[ref].back else k.layer, "pts": Array(place(ref) * points(k.pts)).map(arr) }, true))
	return out

static func line_shape(a: Vector2, b: Vector2, width: float) -> Dictionary:
	return { "pts": PackedVector2Array([a, b] if a != b else [a]), "r": width / 2 }

static func box(shape: Dictionary) -> Rect2:
	var out := Rect2(shape.pts[0], Vector2.ZERO)
	for p in shape.pts: out = out.expand(p)
	return out.grow(shape.r)

## Distance between the edges of two shapes, below 0 if they overlap.
static func gap(a: Dictionary, b: Dictionary) -> float:
	var least := INF
	for k in 2:
		var area: PackedVector2Array = [a, b][k].pts
		if area.size() > 2 and Geometry2D.is_point_in_polygon([b, a][k].pts[0], area): least = 0.0
	if least > 0:
		for i in _sides(a.pts):
			for j in _sides(b.pts):
				var near := Geometry2D.get_closest_points_between_segments(a.pts[i], a.pts[(i + 1) % a.pts.size()], b.pts[j], b.pts[(j + 1) % b.pts.size()])
				least = minf(least, near[0].distance_to(near[1]))
	return least - a.r - b.r
static func _sides(pts: PackedVector2Array) -> int: return pts.size() if pts.size() > 2 else 1

## The outline of a shape, grown by `more`.
static func polygon(shape: Dictionary, more := 0.0) -> PackedVector2Array:
	var r: float = shape.r + more
	var out := PackedVector2Array()
	if shape.pts.size() == 1:
		for i in 24: out.append(shape.pts[0] + Vector2.from_angle(TAU * i / 24) * r / cos(PI / 24))
	elif shape.pts.size() == 2:
		var way: float = (shape.pts[1] - shape.pts[0]).angle()
		for end in 2: for i in 13: out.append(shape.pts[1 - end] + Vector2.from_angle(way - PI / 2 + PI * end + PI * i / 12) * r / cos(PI / 24))
	elif r < 1e-4: return shape.pts
	else:
		var big := Geometry2D.offset_polygon(Transform2D.IDENTITY.scaled(Vector2(1000, 1000)) * shape.pts, r * 1000, Geometry2D.JOIN_ROUND)
		return Transform2D.IDENTITY.scaled(Vector2(0.001, 0.001)) * (big[0] if big else shape.pts)
	return out

# ---- What is joined ----
## Filled areas take a while on big boards, so they wait until a drag ends.
func update(fill := true) -> void:
	items.clear()
	for ref in refs():
		var t := place(ref)
		var pads: Array = footprint(ref).pads
		for i in pads.size():
			var pad: Dictionary = pads[i]
			var side: int = FRONT if bool(parts[ref].back) == pad.get("back", false) else BACK
			var key: String = circuit[ref].pins.get(pad.number, "")
			_add("pad", pad_shape(pad, t), 0 if pad.get("plain") else copper() & (PcbLayers.EVERY if pad.drill > 0 else side), { "ref": ref, "key": key, "number": pad.number, "drill": pad.drill, "bare": pad.get("bare", false),
				"net": net_of.get(key, ""), "free": parts[ref].has("nets") and not parts[ref].nets.has(pad.number) and not net_of.has(key), "pad": pad, "at": t * vec(pad.at), "index": i })
	for i in pads.size():
		var side := BACK if pads[i].get("back", false) else FRONT
		_add("pad", pad_shape(pads[i], Transform2D.IDENTITY), copper() if pads[i].drill > 0 else side, { "number": pads[i].number, "drill": pads[i].drill, "free": true, "pad": pads[i], "at": vec(pads[i].at), "index": i })
	for i in tracks.size():
		var t: Dictionary = tracks[i]
		var way_on: Array = SymbolLibrary._arc(vec(t.a), vec(t.mid), vec(t.b)) if t.has("mid") else [vec(t.a), vec(t.b)]
		for k in way_on.size() - 1: _add("track", line_shape(way_on[k], way_on[k + 1], t.width), t.layer & copper(), { "index": i, "at": (way_on[k] + way_on[k + 1]) / 2 })
	for i in vias.size():
		_add("via", { "pts": PackedVector2Array([vec(vias[i].at)]), "r": vias[i].size / 2 }, via_layers(vias[i]), { "index": i, "at": vec(vias[i].at), "drill": vias[i].drill, "bare": vias[i].get("bare", false), "micro": vias[i].get("micro", false) })
	var parent := range(items.size())
	var touching := []
	var close := []
	var most := _widest_clearance()
	for pair in _neighbours(most):
		var a: Dictionary = items[pair[0]]
		var b: Dictionary = items[pair[1]]
		if pair[2] <= 0.001:
			Sheet._join(parent, pair[0], pair[1])
			touching.append([a, b])
		else: close.append([a, b, pair[2]])
	_name_groups(parent)
	_find_shorts(touching, close)
	if fill: _fill_zones(parent)
	else: fills.clear()
	_find_ratsnest()

## Pairs of items on the same layer that are closer than `reach`, and how far apart they are. Only items in the same cells of a grid are compared, see near().
## Pairs of items that are as they were the last time are taken from there: a large board has hundreds of thousands.
func _neighbours(reach: float) -> Array:
	_cells.clear()
	for i in items.size():
		var area: Rect2 = items[i].box.grow(reach)
		var from := Vector2i((area.position / CELL).floor())
		var to := Vector2i((area.end / CELL).floor())
		for x in range(from.x, to.x + 1): for y in range(from.y, to.y + 1): _cells.get_or_add(Vector2i(x, y), []).append(i)
	var now := {}              # what an item is -> its numbers
	for i in items.size():
		var item: Dictionary = items[i]
		now.get_or_add([item.shape.pts, item.shape.r, item.layers, item.drill if item.bare else -1.0, net_name(item) if item.kind == "pad" else ""], []).append(i)
	var moved := PackedInt32Array()      # number the last time -> number now
	moved.resize(_known_count)
	moved.fill(-1)
	var fresh := PackedByteArray()
	fresh.resize(items.size())
	fresh.fill(1)
	if reach == _known_reach:
		for what in now:
			var was: Array = _known.get(what, [])
			for k in mini(was.size(), now[what].size()):
				moved[was[k]] = now[what][k]
				fresh[now[what][k]] = 0
	var out := []
	for pair in _pairs: if moved[pair[0]] >= 0 and moved[pair[1]] >= 0: out.append([moved[pair[0]], moved[pair[1]], pair[2]])
	var seen := PackedInt32Array()
	seen.resize(items.size())
	seen.fill(-1)
	for i in items.size():
		if not fresh[i]: continue
		var a: Dictionary = items[i]
		var area: Rect2 = a.box.grow(reach)
		var layers: int = a.layers
		var from := Vector2i((area.position / CELL).floor())
		var to := Vector2i((area.end / CELL).floor())
		for x in range(from.x, to.x + 1):
			for y in range(from.y, to.y + 1):
				for j: int in _cells[Vector2i(x, y)]:
					if seen[j] == i or j == i or fresh[j] and j > i: continue
					seen[j] = i
					var b: Dictionary = items[j]
					if not layers & b.layers or not area.intersects(b.box): continue
					var space := gap(a.shape, b.shape)
					if (a.bare or b.bare) and space < reach and not layers & b.layers & BOTH and net_name(a) != net_name(b): space = gap(_hole(a), _hole(b))
					if space <= 0.001 or space < reach - 0.001: out.append([i, j, space])
	_known = now
	_known_count = items.size()
	_known_reach = reach
	_pairs = out
	return out

## Items whose boxes meet this area.
func near(area: Rect2) -> Array:
	var found := {}
	var from := Vector2i((area.position / CELL).floor())
	var to := Vector2i((area.end / CELL).floor())
	if (to.x - from.x + 1) * (to.y - from.y + 1) > items.size(): return items.filter(func(i): return i.box.intersects(area, true))
	for x in range(from.x, to.x + 1):
		for y in range(from.y, to.y + 1):
			for k in _cells.get(Vector2i(x, y), []): if items[k].box.intersects(area, true): found[k] = true
	var order := found.keys()
	order.sort()
	return order.map(func(k): return items[k])

## What is left of a pad or via on an inner layer where nothing is joined to it.
static func _hole(i: Dictionary) -> Dictionary: return { "pts": PackedVector2Array([i.at]), "r": i.drill / 2 } if i.bare else i.shape

func _add(kind: String, shape: Dictionary, layers: int, more: Dictionary) -> void:
	var item := { "id": items.size(), "kind": kind, "shape": shape, "box": box(shape), "layers": layers, "net": "", "key": "", "ref": "", "drill": 0.0, "bare": false, "free": false }
	item.merge(more, true)
	items.append(item)

## Tracks and vias take the net of a pad they are joined to.
func _name_groups(parent: Array) -> void:
	var names := {}
	for i in items.size():
		items[i].group = Sheet._root(parent, i)
		if items[i].kind == "pad" and not items[i].free and names.get(items[i].group, "") == "": names[items[i].group] = _net(items[i])
	for i in items:
		if i.kind == "pad" and not i.free: continue
		i.net = names.get(i.group, "")
		if i.net == "" and not i.free: i.net = own_name((tracks if i.kind == "track" else vias)[i.index].get("net", ""))      # it reaches no pad

## Two nets in one group: from every pad its net spreads along the copper. Where two of them meet is the short circuit.
func _find_shorts(touching: Array, close: Array) -> void:
	shorts.clear()
	tight.clear()
	var nets := {}
	for i in items: if i.kind == "pad" and not i.free: nets.get_or_add(i.group, {})[_net(i)] = true
	var next := {}
	for pair in touching:
		if nets.get(pair[0].group, {}).size() < 2: continue
		for k in 2: next.get_or_add(_id(pair[k]), []).append(pair[1 - k])
	var owner := {}
	var queue := items.filter(func(i): return i.kind == "pad" and not i.free and next.has(_id(i)))
	for i in queue: owner[_id(i)] = _net(i)
	while queue:
		var i: Dictionary = queue.pop_front()
		for j in next[_id(i)]:
			if owner.has(_id(j)): continue
			owner[_id(j)] = owner[_id(i)]
			j.net = owner[_id(i)]
			queue.append(j)
	for pair in touching:
		var a: String = owner.get(_id(pair[0]), "")
		var b: String = owner.get(_id(pair[1]), "")
		if a != b: shorts.append({ "text": "Short circuit: %s and %s" % [a, b], "at": _meeting(pair[0].shape, pair[1].shape) })
	for pair in close:
		if pair[0].group == pair[1].group or net_name(pair[0]) == net_name(pair[1]): continue
		var least := clearance_between(pair[0], pair[1])
		if pair[2] >= least - 0.001: continue
		tight.append({ "text": "%s and %s are %.2f mm apart, %.2f is the least" % [title(pair[0]), title(pair[1]), pair[2], least], "at": _meeting(pair[0].shape, pair[1].shape) })

static func _id(i: Dictionary) -> String: return "%s %s %d" % [i.kind, i.ref, i.index]

## The point between two shapes where they are closest.
static func _meeting(a: Dictionary, b: Dictionary) -> Vector2:
	var best: Vector2 = a.pts[0]
	var least := INF
	for i in _sides(a.pts):
		for j in _sides(b.pts):
			var near := Geometry2D.get_closest_points_between_segments(a.pts[i], a.pts[(i + 1) % a.pts.size()], b.pts[j], b.pts[(j + 1) % b.pts.size()])
			var d := near[0].distance_to(near[1])
			if d >= least: continue
			least = d
			best = near[0].move_toward(near[1], clampf((d + a.r - b.r) / 2, 0, d))
	return best

# ---- Moving things with their tracks ----
## Remembers what the tracks are joined to before `what` is moved. See PcbCanvas.selection.
func take_hold(what: Array) -> Dictionary:
	var hold := { "tracks": tracks.duplicate(true), "moving": {}, "pads": [], "rest": [], "looks": {} }
	for s in what: if s[0] == "track": hold.moving[s[1]] = true
	for s in what: if s[0] == "part": hold.looks[s[1]] = place(s[1])
	for i in items:
		if i.kind == "track": continue
		var moves: bool = i.kind == "pad" and ["part", i.ref] in what or i.kind == "via" and ["via", i.index] in what
		(hold.pads if moves else hold.rest).append(i)
	return hold

## Draws the tracks anew after the move, so that nothing comes apart. Every track keeps its index, new pieces come last.
func carry(hold: Dictionary, by := Vector2.ZERO) -> void:
	tracks = hold.tracks.duplicate(true)
	for k in hold.tracks.size():
		var t: Dictionary = tracks[k]
		var a := vec(t.a)
		var b := vec(t.b)
		if hold.moving.has(k):
			for end in [a, b]:
				if _held_by(hold.pads, end, t.layer).is_empty() and _held_by(hold.rest, end, t.layer): _connect(t, end, end + by)
			_put(t, a + by, b + by)
			continue
		var to_a := _carried(hold, a, t.layer, by)
		var to_b := _carried(hold, b, t.layer, by)
		if to_a == a and to_b == b: continue
		if (to_a - a).is_equal_approx(to_b - b): _put(t, to_a, to_b)
		elif to_a == a: _bend(t, to_a, to_b)
		else: _bend(t, to_b, to_a)

func _carried(hold: Dictionary, end: Vector2, layer: int, by: Vector2) -> Vector2:
	var pad := _held_by(hold.pads, end, layer)
	if pad:
		if pad.kind == "via": return end + by
		return place(pad.ref) * vec(pad.pad.at) + (end - pad.at if place(pad.ref).x.is_equal_approx(hold.looks[pad.ref].x) else Vector2.ZERO)
	for k in hold.moving:
		var t: Dictionary = hold.tracks[k]
		if t.layer == layer and (vec(t.a).distance_to(end) < 0.01 or vec(t.b).distance_to(end) < 0.01): return end + by
	return end

static func _held_by(those: Array, end: Vector2, layer: int) -> Dictionary:
	for i in those: if i.layers & layer and i.box.has_point(end) and gap({ "pts": PackedVector2Array([end]), "r": 0.0 }, i.shape) <= 0: return i
	return {}

static func _put(t: Dictionary, a: Vector2, b: Vector2) -> void:
	if t.has("mid"):      # an arc that is pulled apart gets straight
		var by := a - vec(t.a)
		if by.is_equal_approx(b - vec(t.b)): t.mid = arr(vec(t.mid) + by)
		else: t.erase("mid")
	t.a = arr(a)
	t.b = arr(b)

## Straight and 45 degrees, the slant at the end.
static func way(from: Vector2, to: Vector2) -> Array:
	var d := to - from
	var corner := to - Vector2(signf(d.x), signf(d.y)) * minf(absf(d.x), absf(d.y))
	return [from, to] if corner.is_equal_approx(from) or corner.is_equal_approx(to) else [from, corner, to]

func _bend(t: Dictionary, from: Vector2, to: Vector2) -> void:
	var points_on := way(from, to)
	_put(t, points_on[0], points_on[1])
	if points_on.size() > 2: _connect(t, points_on[1], points_on[2])

func _connect(like: Dictionary, a: Vector2, b: Vector2) -> void:
	var points_on := way(a, b)
	for i in points_on.size() - 1:
		if points_on[i].is_equal_approx(points_on[i + 1]): continue
		tracks.append({ "layer": like.layer, "width": like.width, "a": arr(points_on[i]), "b": arr(points_on[i + 1]) })

## Takes out tracks without a length. True if there were any.
func tidy() -> bool:
	var count := tracks.size()
	tracks = tracks.filter(func(t): return vec(t.a).distance_to(vec(t.b)) > 0.002)
	return tracks.size() < count

## A rectangle around all parts.
func fit_outline() -> void:
	var all := refs().map(box_of)
	if all: outline = corners(all.reduce(func(a, b): return a.merge(b)).grow(3))

func net_name(i: Dictionary) -> String: return _net(i) if i.kind == "pad" else i.net

## Every pad is a net of its own if nothing is wired to it. A free one is no pin: it takes the net of what it touches.
static func _net(pad: Dictionary) -> String: return pad.net if pad.net or pad.free else "unconnected-(%s-%s)" % [pad.ref, pad.number]

## `through`: whatever kind is chosen for vias that are drawn.
func new_via(at: Vector2, net := "", through_all := false) -> Dictionary:
	var size := sizes_of(net, at, through_all)
	var via := { "at": arr(at), "size": size.via, "drill": size.drill }
	var through := via_layers({ "layers": size.get("via_layers", PcbLayers.EVERY) })
	if through != copper(): via.layers = through
	if size.micro: via.micro = true
	return via

const OF_CLASS := { "track": "track_width", "via": "via_diameter", "drill": "via_drill", "pair": "diff_pair_width", "pair_gap": "diff_pair_gap" }
## The rules with the sizes that the class of this net asks for, and those of one's own rules at this place.
## `areas`: names of those that it is in, in place of looking at the place itself.
func sizes_of(net: String, at := Vector2.INF, through_all := false, areas: Variant = null) -> Dictionary:
	var out := rules.duplicate()
	if net_rules.has(net): for rule in OF_CLASS: out[rule] = net_rules[net].get(OF_CLASS[rule], out[rule])
	out.micro = rules.micro and not through_all and PcbLayers.count(drawn_between) == 2 and PcbLayers.count(copper()) > 1
	if out.micro:
		out.via = net_rules.get(net, {}).get("microvia_diameter", rules.uvia)
		out.drill = net_rules.get(net, {}).get("microvia_drill", rules.uvia_drill)
	if (rules.via_only or out.micro) and not through_all: out.via_layers = drawn_between
	if at.is_finite() and _own.rules:
		for ask in [["track", "track_width", "track"], ["track", "diff_pair_gap", "pair_gap"], ["via", "via_diameter", "via"], ["via", "hole_size", "drill"], ["via", "annular_width", "ring"]]:
			var item := { "kind": ask[0], "ref": "", "layers": drawn_between, "net": net, "shape": { "pts": PackedVector2Array([at]), "r": out[ask[0]] / 2 }, "drill": out.drill if ask[0] == "via" else 0.0, "at": at, "micro": out.micro }
			if areas is Array: item.places = areas
			var own: Dictionary = _own.limit(ask[1], self, item)
			if ask[2] == "ring": out.via = maxf(out.via, out.drill + 2 * own.get("min", 0.0))
			elif own: out[ask[2]] = own.get("opt", clampf(out[ask[2]], own.get("min", 0.0), own.get("max", INF)))
	return out

# ---- The paper around it ----
func paper() -> Vector2: return KicadSchematic._paper([Sexpr.parse(page.paper)])
func page_facts() -> Dictionary: return FrameDesign.block_facts(TitleBlock.read_text(page.get("block", "")), TitleBlock.paper_of(page.paper)[0]).merged({ "#": 1, "##": 1, "SHEETNAME": "", "SHEETPATH": "/", "FILENAME": "", "LAYER": "" })

# ---- Filled areas ----
func zone_net(zone: Dictionary) -> String: return net_of.get(zone.get("pad", ""), own_name(zone.get("net", "")))

## An area keeps what KiCad put in it as `filled`, until refill().
func _fill_zones(parent: Array) -> void:
	fills.clear()
	trouble = ""
	_graphics = graphics() if zones.any(func(z): return not z.has("keepout") and not z.has("filled")) else []
	var order := range(zones.size())
	var of_net := {}
	if zones: for i in items: of_net.get_or_add(net_name(i), []).append(i)
	order.sort_custom(func(a, b): return [-zones[a].get("priority", 0), a] < [-zones[b].get("priority", 0), b])
	for z in order:
		var zone: Dictionary = zones[z]
		var net := zone_net(zone)
		if net == "" or zone.has("keepout"): continue
		for layer in PcbLayers.list(zone.layer & copper()):
			var around := box({ "pts": points(zone.pts), "r": 0.0 })
			var same: Array = of_net.get(net, []).filter(func(i): return i.layers & layer and i.box.intersects(around, true))
			var pieces: Array = zone.filled.filter(func(f): return f.layer == layer).map(func(f): return f.pts) if zone.has("filled") else [points(zone.pts)] if zone.has("teardrop") else _pour(zone, layer, net)
			for pts in pieces:
				var area := box({ "pts": pts, "r": 0.0 })
				var held := same.filter(func(i): return i.box.intersects(area) and _touches(pts, i))
				if not zone.has("filled") and not held.any(func(i): return i.kind == "pad" or _has_pad(parent, i)): continue      # copper that reaches no pad is left out
				for i in held: Sheet._join(parent, i.id, held[0].id)
				fills.append({ "zone": z, "layer": layer, "pts": pts, "net": net, "held": held[0].id if held else -1 })
	if zones: _name_groups(parent)

func _has_pad(parent: Array, item: Dictionary) -> bool:
	var root := Sheet._root(parent, item.id)
	return items.any(func(i): return i.kind == "pad" and Sheet._root(parent, i.id) == root)

func _touches(pts: PackedVector2Array, item: Dictionary) -> bool:
	var key := [pts.size(), pts[0], item.shape.pts, item.shape.r]
	if not _touch.has(key): _touch[key] = Geometry2D.is_point_in_polygon(item.at, pts) or not Geometry2D.intersect_polygons(pts, polygon(item.shape)).is_empty()
	return _touch[key]

## The pieces of one area on one layer.
func _pour(zone: Dictionary, layer: int, net: String) -> Array:
	var outside := points(zone.pts)
	var around := box({ "pts": outside, "r": 0.0 })
	var cuts := []
	var bars := []
	var own := maxf(zone.get("clearance", rules.clearance), clearance_of(net))
	var area := { "kind": "zone", "ref": "", "layers": layer, "net": net, "shape": { "pts": outside, "r": 0.0 }, "drill": 0.0, "at": outside[0], "title": zone.get("title", "") }
	var usual: String = zone.get("connect", "thermal")
	for i in near(around.grow(own + 1)):
		if not i.layers & layer and i.drill == 0: continue
		var joined: String = i.get("pad", {}).get("join", usual)
		if net_name(i) != net or i.get("pad", {}).get("plain", false): cuts.append({ "pts": i.shape.pts, "r": i.shape.r + maxf(zone.get("clearance", 0.0), clearance_between(area, i)) })
		elif i.kind == "pad" and joined != "yes" and not (joined == "thru_hole_only" and i.drill == 0):
			cuts.append({ "pts": i.shape.pts, "r": i.shape.r + zone.get("gap", 0.4) })
			if joined != "no": bars.append_array(_spokes(i, zone.get("gap", 0.4), zone.get("bridge", 0.5)).filter(func(s): return _is_free(s, layer, net)))
	for f in fills: if f.layer == layer and f.net != net and box({ "pts": f.pts, "r": 0.0 }).intersects(around): cuts.append({ "pts": f.pts, "r": own })
	for g in _graphics: if g.layers & layer and not (g.net and g.net == net): cuts.append({ "pts": g.shape.pts, "r": g.shape.r + maxf(own, clearance_of(g.net)) })
	for z in keepouts(): if z.keepout.get("fill") and z.layer & layer: cuts.append({ "pts": points(z.pts), "r": 0.0 })
	for ring in [outline] + cutouts:
		for k in ring.size(): cuts.append(line_shape(ring[k], ring[(k + 1) % ring.size()], rules.edge * 2))
	for ring in cutouts: cuts.append({ "pts": ring, "r": 0.0 })
	var out := []
	for piece in Geometry2D.intersect_polygons(outside, outline) if outline else [outside]:
		if Geometry2D.is_polygon_clockwise(piece): continue
		var answer := _filler.pour(piece, zone.get("least", 0.2), cuts, bars)
		if answer.problem: trouble = answer.problem
		out.append_array(answer.areas)
	return out

func _is_free(shape: Dictionary, layer: int, net: String) -> bool:
	return near(box(shape).grow(rules.clearance)).all(func(i): return not i.layers & layer or net == net_name(i) or gap(shape, i.shape) >= rules.clearance)

## Forgets what KiCad put in the areas, so that they are filled anew.
func refill() -> void: for z in zones: if not z.has("teardrop"): z.erase("filled")

## Four bars that join a pad to the area, so that it can still be soldered.
func _spokes(pad: Dictionary, space: float, bridge: float) -> Array:
	var size := vec(pad.pad.size) / 2
	var turn: Transform2D = place(pad.ref) * Transform2D(deg_to_rad(-pad.pad.angle), Vector2.ZERO)
	var width := minf(bridge, minf(size.x, size.y))
	return [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN].map(func(way): return line_shape(pad.at, pad.at + turn.basis_xform(way) * (absf(size.dot(way)) + space + width / 2 + 0.05), width))

# ---- What still has to be connected ----
func _find_ratsnest() -> void:
	ratsnest.clear()
	var by_net := {}
	for i in items: if i.kind == "pad" and i.net: by_net.get_or_add(i.net, []).append(i)
	for net in by_net:
		var todo: Array = by_net[net]
		var last: Array = todo.filter(func(p): return p.group == todo[0].group)
		todo = todo.filter(func(p): return p.group != todo[0].group)
		var closest := []      # for each of todo: the nearest pad that is joined already
		closest.resize(todo.size())
		var least := PackedFloat32Array()
		least.resize(todo.size())
		least.fill(INF)
		while todo:
			var best := 0
			for k in todo.size():
				for a in last:
					var d: float = a.at.distance_squared_to(todo[k].at)
					if d >= least[k]: continue
					least[k] = d
					closest[k] = a
				if least[k] < least[best]: best = k
			ratsnest.append([closest[best].at, todo[best].at, net])
			var group: int = todo[best].group
			last = []
			for k in range(todo.size() - 1, -1, -1):
				if todo[k].group != group: continue
				last.append(todo[k])
				todo.remove_at(k)
				closest.remove_at(k)
				least.remove_at(k)

# ---- Rule check ----
func check() -> Array:
	update()
	problems.clear()
	for s in shorts + tight: _report(s.text, s.at)
	for p in _own.problems: _report("Own rules: " + p, Vector2.ZERO, true)
	for i in items:
		var least := _check_own(i)
		if i.layers == 0 and not i.get("pad", {}).get("plain"): _report("%s is on a side without copper" % title(i), i.at)
		if i.kind == "via" and PcbLayers.count(copper()) < 2: _report("A via needs copper on two layers", i.at)
		if i.get("micro") and PcbLayers.count(i.layers) > 2: _report("%s is a micro-via and goes through %d layers. A laser reaches only the next one" % [title(i), PcbLayers.count(i.layers)], i.at)
		if i.kind == "track" and i.shape.r * 2 < least.track_width - 0.0005: _report("Track is %.2f mm wide, %.2f is the least" % [i.shape.r * 2, least.track_width], i.at)
		if i.kind == "via" and i.shape.r * 2 < least.via_diameter - 0.0005: _report("%s is %.2f mm wide, %.2f is the least" % [title(i), i.shape.r * 2, least.via_diameter], i.at)
		if i.drill > 0:
			if i.drill < least.hole_size - 0.0005: _report("%s: the hole is %.2f mm, %.2f is the least" % [title(i), i.drill, least.hole_size], i.at)
			if not i.get("pad", {}).get("plain") and (minf(i.box.size.x, i.box.size.y) - i.drill) / 2 < least.annular_width - 0.0005: _report("%s has too little copper around its hole" % title(i), i.at)
		if outline.size() < 3: continue
		if not Geometry2D.is_point_in_polygon(i.shape.pts[0], outline): _report("%s is outside the board" % title(i), i.at)
		else:
			for k in outline.size():
				var side := line_shape(outline[k], outline[(k + 1) % outline.size()], 0)
				if box(side).grow(least.edge_clearance).intersects(i.box, true) and gap(i.shape, side) < least.edge_clearance - 0.001:
					_report("%s is less than %.2f mm from the edge" % [title(i), least.edge_clearance], i.at)
					break
	if outline.size() < 3: _report("The board has no outline", Vector2.ZERO)
	var all := refs()
	var boxes := all.map(func(ref): return box_of(ref).grow(-0.25))
	for a in all.size():
		for b in a:
			if boxes[a].intersects(boxes[b]) and parts[all[a]].back == parts[all[b]].back: _report("%s and %s overlap" % [all[a], all[b]], vec(parts[all[a]].at), true)
	_check_graphics()
	for z in keepouts():
		var area := points(z.pts)
		var around := box({ "pts": area, "r": 0.0 })
		for i in near(around):
			if i.layers & z.layer and z.keepout.get(i.kind + "s") and not (i.ref and i.ref == z.get("ref")) and _touches(area, i): _report("%s is in a keep-out area" % title(i), i.at)
		if z.keepout.get("parts"):
			for ref in all: if ref != z.get("ref") and around.intersects(box_of(ref)) and Geometry2D.intersect_polygons(area, corners(box_of(ref).grow(-0.25))): _report("%s is in a keep-out area" % ref, vec(parts[ref].at))
	for ref in all:
		var numbers: Array = footprint(ref).pads.map(func(p): return p.number)
		for n in circuit[ref].pins: if n not in numbers: _report("%s: pin %s has no pad in %s" % [ref, n, parts[ref].footprint], vec(parts[ref].at))
	for r in ratsnest: _report("Not connected: %s" % r[2], r[0])
	return problems

func _report(text: String, at: Vector2, warning := false) -> void: problems.append({ "text": text, "at": at, "warning": warning })

func title(i: Dictionary) -> String:
	match i.kind:
		"pad": return ("%s pad %s" % [i.ref, i.number]).strip_edges()
		"via": return "Via%s" % (" of " + i.net if i.net else "")
	return "Track%s" % (" of " + i.net if i.net else "")

## Copper of other nets that a new piece of copper would come too close to.
func in_the_way(shape: Dictionary, layers: int, net: String, group := -1) -> bool:
	var most := _widest_clearance()
	var new := { "kind": "track", "ref": "", "layers": layers, "net": net, "shape": shape, "drill": 0.0, "at": shape.pts[0] }
	for i in near(box(shape).grow(most)):
		if not i.layers & layers or i.group == group or net_name(i) in [net, ""]: continue
		if gap(shape, i.shape) < clearance_between(new, i) - 0.001: return true
	return false

func _widest_clearance() -> float:
	var most: float = net_rules.keys().reduce(func(m, n): return maxf(m, clearance_of(n)), clearance_of(""))
	for rule in _own.rules: most = maxf(most, rule.limits.get("clearance", {}).get("min", 0.0))
	return most

## What a rule of one's own can ask about a piece of copper. null if the workbench does not know it.
func fact(i: Dictionary, name: String, with := []) -> Variant:
	if i.is_empty(): return null
	if with.is_empty() and name.to_lower() in ["existsonlayer", "memberoffootprint", "memberof", "indiffpair", "intersectsarea", "enclosedbyarea", "insidearea"]: return false
	var net := net_name(i)
	match name.to_lower():
		"netclass": return net_rules[net].get("name", NetClasses.DEFAULT) if net_rules.has(net) else NetClasses.DEFAULT
		"netname": return file_name(net)
		"hasnetclass": return with and str(fact(i, "NetClass")).matchn(with[0])
		"via_type": return ("Micro" if i.get("micro") else "Through" if i.layers == copper() else "Blind") if i.kind == "via" else ""
		"type": return { "pad": "Pad", "track": "Track", "via": "Via", "zone": "Zone" }[i.kind]
		"layer": return PcbLayers.name_of(PcbLayers.list(i.layers)[0]) if i.layers else ""
		"existsonlayer": return i.layers & PcbLayers.bit(with[0]) != 0
		"width": return i.shape.r * 2
		"hole_size", "hole", "hole_size_x": return i.drill
		"diameter", "size_x": return i.shape.r * 2
		"pad_number": return i.get("number", "")
		"parent", "reference": return i.ref
		"memberoffootprint", "memberof": return str(i.ref).matchn(with[0]) if i.ref else false
		"isplated": return i.drill > 0 and not i.get("pad", {}).get("plain", false)
		"indiffpair":
			var stem := net.trim_suffix("+").trim_suffix("-") if net.right(1) in ["+", "-"] else net.trim_suffix("_P").trim_suffix("_N") if net.right(2) in ["_P", "_N"] else ""
			return stem != "" and stem.matchn(with[0])
		"intersectsarea", "enclosedbyarea", "insidearea" when i.has("places"): return with and i.places.any(func(t): return t.matchn(with[0]))      # see RuleTable
		"intersectsarea": return zones.any(func(z): return str(z.get("title", "")).matchn(with[0]) and z.layer & i.layers and _touches(points(z.pts), i))
		"enclosedbyarea", "insidearea":
			return zones.any(func(z): return str(z.get("title", "")).matchn(with[0]) and z.layer & i.layers and Geometry2D.clip_polygons(polygon(i.shape), points(z.pts)).is_empty())
	return null

## Widths and sizes that one's own rules ask for: they come before the ones of the board.
func _check_own(i: Dictionary) -> Dictionary:
	var out := { "track_width": rules.min_track, "hole_size": rules.min_drill, "annular_width": rules.min_ring, "via_diameter": 0.0, "edge_clearance": rules.edge }
	if i.get("micro"): out.merge({ "hole_size": rules.min_uvia_drill, "annular_width": (rules.min_uvia - rules.min_uvia_drill) / 2, "via_diameter": rules.min_uvia }, true)
	if _own.rules.is_empty(): return out
	for kind in out:
		var own: Dictionary = _own.limit(kind, self, i)
		if own.has("min"): out[kind] = own.min
		if own.get("max", INF) < INF and kind == "track_width" and i.kind == "track" and i.shape.r * 2 > own.max + 0.001: _report("Track is %.2f mm wide, %.2f is the most" % [i.shape.r * 2, own.max], i.at)
	var word: Variant = _own.limit("disallow", self, i)
	if word is Array and i.kind in word: _report("%s is not allowed here" % title(i), i.at)
	return out

## What is drawn on a layer without copper, or as graphics on copper: [points, width, is filled], in board coordinates.
func art(layer: String) -> Array:
	var out := []
	for ref in refs():
		var p: Dictionary = parts[ref]
		var own := PcbLayers.other_side(layer) if p.back else layer
		var f := footprint(ref)
		var t := place(ref)
		if own == "F.SilkS": for line in f.silk: out.append([t * points(line), 0.15, false])
		var names := { "REFERENCE": p.get("title", ref), "VALUE": circuit[ref].value }
		for d in f.get("art", []): if d.layer == own: PcbArt.add(out, d, t, p.angle, names)
		if p.has("texts"):
			for d in p.texts: if d.layer == own: PcbArt.add(out, d, t, p.angle, names)
		elif own == "F.SilkS":
			var area := box_of(ref)
			_add_text(out, ref, Vector2(area.get_center().x, area.position.y - 0.75), 1.0, p.back)
	for d in drawings: if d.layer == layer: PcbArt.add(out, d)
	if layer in ["F.SilkS", "B.SilkS"]: for text in texts: if bool(text.back) == (layer == "B.SilkS"): _add_text(out, text.text, vec(text.at), text.height, text.back)
	return out

static func _add_text(out: Array, text: String, at: Vector2, height: float, back: bool) -> void:
	PcbArt.add(out, { "shape": "text", "text": text, "p": [arr(at)], "size": [height, height], "pen": 0.15, "angle": 0.0, "mirror": back })

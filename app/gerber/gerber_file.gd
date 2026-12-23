class_name GerberFile
## One Gerber (RS-274X, X2) or Excellon drill file as things to draw. In mm, Y up.
##
## An object is { kind, dark, pts, r, about, code } for a "line" or an "arc" of a round aperture, or { kind, dark, shape, at, about, code } for a "flash"
## or a "region", where `at` puts the shape on the board. `about` has the file's attributes for it: N (net), C (part), P (pin), AperFunction and others.

const INCH := 25.4
const FINE := 0.003          ## mm that a bend may be off

var title := ""
var text := ""
var problem := ""
var drill := false
var facts := {}              ## the attributes of the file
var objects := []
var apertures := {}          ## code -> { title, kind, r, shape, about, used }
var warnings := {}           # what was not understood

var _unit := 1.0
var _macros := {}
var _about := {}             # attributes of the next objects
var _aperture_about := {}
var _digits := [6, 6]        # behind the point, for X and Y
var _whole := [4, 4]
var _trailing := false       # zeros at the end are left out
var _steps := false          # coordinates are steps from the last point
var _image := Transform2D.IDENTITY
var _at := Vector2.ZERO      # as the file has it
var _code := 0
var _mode := 1               # 1 straight, 2 clockwise, 3 against the clock
var _quarters := false       # G74: a bend is never more than a quarter
var _last := 1
var _dark := true
var _mirror := ""
var _turn := 0.0
var _scale := 1.0
var _region := []            # the outlines so far
var _in_region := false
const MOST_COPIES := 20000    ## of a repeated pattern. A damaged number would hold up the program
var _stack := []             # [objects outside, what is inside: "block" or "repeat", its numbers]
var _over := false

static func read(name: String, content: String) -> GerberFile:
	var f := GerberFile.new()
	f.title = name
	f.text = content
	f.drill = content.substr(0, 4000).contains("M48") or name.get_extension().to_lower() in ["drl", "xln", "exc"]
	if f.drill: ExcellonReader.new().read(f)
	elif content.contains("%FS") or content.contains("%ADD") or content.contains("%TF"): f._read()
	else: f.problem = name + " is not a Gerber or drill file"
	return f

## Is it worth a try? Zips of a board have other files too.
static func may_be(content: String) -> bool: return content.contains("%FS") or content.contains("%ADD") or content.substr(0, 4000).contains("M48")

# ---- Gerber ----
func _read() -> void:
	var parts := text.replace("\r", "").replace("\n", "").split("%")
	var negative := false
	for k in parts.size():
		if _over: break
		if k % 2 == 0: for word in parts[k].split("*", false): _word(word)
		elif parts[k].begins_with("AM"):
			var lines := parts[k].split("*", false)
			_macros[lines[0].substr(2)] = Array(lines.slice(1)).map(func(l): return l.strip_edges()).filter(func(l): return l != "")
		else:
			for command in parts[k].split("*", false):
				if command.begins_with("IPNEG"): negative = true
				else: _command(command)
	while _stack: _close()
	if negative and objects: _turn_over()

func _command(c: String) -> void:
	var rest := c.substr(2)
	match c.left(2):
		"FS":
			_trailing = rest.contains("T")
			_steps = rest.contains("I")
			for k in 2:
				var at := rest.find("XY"[k]) + 1
				if at == 0 or at + 1 >= rest.length(): problem = title + " does not say how its numbers are written"
				else:
					_whole[k] = int(rest[at])
					_digits[k] = int(rest[at + 1])
		"MO": _unit = INCH if rest == "IN" else 1.0
		"AD": _define(rest)
		"LP": _dark = rest != "C"
		"LM": _mirror = "" if rest == "N" else rest
		"LR": _turn = float(rest)
		"LS": _scale = float(rest)
		"TF": facts[rest.get_slice(",", 0).trim_prefix(".")] = rest.get_slice(",", 0) if not "," in rest else rest.substr(rest.find(",") + 1)
		"TA":
			_aperture_about = _aperture_about.duplicate()
			_aperture_about[rest.get_slice(",", 0).trim_prefix(".")] = rest.substr(rest.find(",") + 1)
		"TO":
			_about = _about.duplicate()
			_about[rest.get_slice(",", 0).trim_prefix(".")] = _plain(rest.substr(rest.find(",") + 1))
		"TD":
			var name := rest.trim_prefix(".")
			_about = _about.duplicate()
			_aperture_about = _aperture_about.duplicate()
			if name == "":
				_about.clear()
				_aperture_about.clear()
			_about.erase(name)
			_aperture_about.erase(name)
		"AB":
			if rest: _open("block", [int(rest.trim_prefix("D"))])
			else: _close()
		"SR":
			if _stack and _stack[-1][1] == "repeat": _close()
			var n := _letters(rest)
			if n.get("X", 1.0) * n.get("Y", 1.0) > MOST_COPIES: warnings["SR with more than %d copies" % MOST_COPIES] = true
			elif n.get("X", 1.0) * n.get("Y", 1.0) > 1: _open("repeat", [int(n.get("X", 1)), int(n.get("Y", 1)), Vector2(n.get("I", 0), n.get("J", 0)) * _unit])
		# The rest is from old files. They change where the whole picture lies.
		"OF", "IO": _image = Transform2D(0, Vector2(_letters(rest).get("A", 0), _letters(rest).get("B", 0)) * _unit) * _image
		"SF": _image = _image * Transform2D(0, Vector2(_letters(rest).get("A", 1), _letters(rest).get("B", 1)), 0, Vector2.ZERO)
		"MI": _image = _image * Transform2D(0, Vector2(-1 if _letters(rest).get("A", 0) else 1, -1 if _letters(rest).get("B", 0) else 1), 0, Vector2.ZERO)
		"IR", "RO": _image = Transform2D(deg_to_rad(float(rest)), Vector2.ZERO) * _image
		"AS": if rest.begins_with("AY"): _image = _image * Transform2D(Vector2(0, 1), Vector2(1, 0), Vector2.ZERO)
		"IP", "LN", "IN", "IJ", "IC": pass
		_: warnings[c.left(2)] = true

static func _plain(t: String) -> String:
	for m in RegEx.create_from_string("\\\\u([0-9A-Fa-f]{4})").search_all(t): t = t.replace(m.get_string(), char(m.get_string(1).hex_to_int()))
	return t

static var _pairs := RegEx.create_from_string("([A-Z])\\s*([+-]?[\\d.]*)")
static func _letters(t: String) -> Dictionary:
	var out := {}
	for m in _pairs.search_all(t): out[m.get_string(1)] = float(m.get_string(2))
	return out

## D10C,0.5X0.2
func _define(c: String) -> void:
	var name := 1
	while name < c.length() and c[name].is_valid_int(): name += 1
	var code := int(c.substr(1, name - 1))
	var kind := c.substr(name).get_slice(",", 0)
	var numbers := Array(c.get_slice(",", 1).split("X", false)).map(func(t): return float(t)) if "," in c else []
	var a := { "title": (kind + " " + " x ".join(numbers.map(func(v): return String.num(v * (_unit if kind in ["C", "R", "O"] else 1.0), 4)))).strip_edges(), "kind": kind, "about": _aperture_about, "used": 0, "r": 0.0 }
	var outlines := []
	if _macros.has(kind): outlines = GerberShape.macro(_macros[kind], numbers)
	elif kind in ["C", "R", "O", "P"]: outlines = GerberShape.standard(kind, numbers)
	else: warnings["the aperture " + kind] = true
	a.shape = GerberShape.of(outlines.map(func(o): return Transform2D(0, Vector2.ONE * _unit, 0, Vector2.ZERO) * o))
	if kind == "C" and numbers: a.r = numbers[0] * _unit / 2
	apertures[code] = a

func _word(w: String) -> void:
	w = w.strip_edges()
	if w.begins_with("G04") or w.begins_with("G4 "):
		var mark := w.find("#@!")
		if mark >= 0: _command(w.substr(mark + 3).strip_edges())      # attributes for programs that do not know them
		return
	var to := _at
	var middle := Vector2.ZERO
	var moved := false
	var act := 0
	for m in _pairs.search_all(w):
		var v := m.get_string(2)
		match m.get_string(1):
			"X":
				to.x = _length(v, 0) + (_at.x if _steps else 0.0)
				moved = true
			"Y":
				to.y = _length(v, 1) + (_at.y if _steps else 0.0)
				moved = true
			"I": middle.x = _length(v, 0)
			"J": middle.y = _length(v, 1)
			"D":
				act = int(v)
				if act >= 10:
					_code = act
					act = 0
			"G": match int(v):
				0, 1: _mode = 1
				2, 3: _mode = int(v)
				36:
					_in_region = true
					_region = []
				37: _end_region()
				54, 55: pass
				70: _unit = INCH
				71: _unit = 1.0
				74: _quarters = true
				75: _quarters = false
				90: _steps = false
				91: _steps = true
				_: warnings["G" + v] = true
			"M": if int(v) in [0, 2]: _over = true
	if act == 0 and moved: act = _last      # old files leave out a repeated D01
	if act == 0: return
	_last = act
	match act:
		1: _draw(to, middle)
		2: if _in_region: _region.append(PackedVector2Array([_image * to]))
		3: _flash(to)
	_at = to

func _length(v: String, axis: int) -> float:
	if "." in v: return float(v) * _unit
	if _trailing:
		var digits := v.trim_prefix("-").trim_prefix("+")
		return float(digits.rpad(_whole[axis] + _digits[axis], "0")) / pow(10, _digits[axis]) * _unit * (-1 if v.begins_with("-") else 1)
	return float(v) / pow(10, _digits[axis]) * _unit

func _add(o: Dictionary) -> void:
	o.dark = _dark
	o.code = _code
	o.about = _about if o.kind == "region" or not apertures.has(_code) or apertures[_code].about.is_empty() else apertures[_code].about.merged(_about)
	objects.append(o)
	if apertures.has(_code) and o.kind != "region": apertures[_code].used += 1

## How LM, LR and LS turn the aperture.
func _put(to: Vector2) -> Transform2D:
	var t := Transform2D(deg_to_rad(_turn), Vector2.ONE * _scale, 0, _image * to)
	return t * Transform2D(0, Vector2(-1 if "X" in _mirror else 1, -1 if "Y" in _mirror else 1), 0, Vector2.ZERO) if _mirror else t

func _flash(to: Vector2) -> void:
	if not apertures.has(_code): warnings["D%d" % _code] = true
	elif apertures[_code].kind == "block": for o in apertures[_code].objects: objects.append(_moved(o, _put(to), not _dark))
	else: _add({ "kind": "flash", "shape": apertures[_code].shape, "at": _put(to) })

func _draw(to: Vector2, middle: Vector2) -> void:
	var way := PackedVector2Array([_at, to])
	if _mode > 1: way = _bend(to, middle)
	if _in_region:
		if _region.is_empty(): _region.append(PackedVector2Array([_image * _at]))
		_region[-1].append_array(_image * way.slice(1))
		return
	if not apertures.has(_code):
		warnings["D%d" % _code] = true
		return
	var a: Dictionary = apertures[_code]
	if a.r > 0 or a.shape.rings.is_empty(): _add({ "kind": "line" if _mode == 1 else "arc", "pts": _image * way, "r": a.r * _scale })
	else:      # only old files draw with a rectangle
		for k in way.size() - 1:
			var both := PackedVector2Array()
			for ring in a.shape.rings: both.append_array(_put(way[k]) * ring + _put(way[k + 1]) * ring)
			var around := Geometry2D.convex_hull(both)
			_add({ "kind": "line", "shape": GerberShape.of([around.slice(0, -1)]), "at": Transform2D.IDENTITY })

func _bend(to: Vector2, middle: Vector2) -> PackedVector2Array:
	var center := _at + middle
	if _quarters:      # the signs of I and J are missing: the center is where both ends are as far away and the way is short
		var best := INF
		for s in [Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)]:
			var c: Vector2 = _at + middle.abs() * s
			var angle := _angle(_at - c, to - c)
			var off := absf(c.distance_to(_at) - c.distance_to(to)) + (1000.0 if absf(angle) > PI / 2 + 0.01 else 0.0)
			if off < best:
				best = off
				center = c
	var from := _at - center
	var all := _angle(from, to - center)
	if _at.is_equal_approx(to): all = 0.0 if _quarters else TAU * (1 if _mode == 3 else -1)
	var steps := clampi(ceili(absf(all) / (2 * acos(1 - minf(FINE / maxf(from.length(), 0.01), 0.3)))), 2, 180)
	var out := PackedVector2Array([_at])
	for k in range(1, steps): out.append(center + from.rotated(all * k / steps))
	out.append(to)
	return out
func _angle(a: Vector2, b: Vector2) -> float: return fposmod(b.angle() - a.angle(), TAU) if _mode == 3 else -fposmod(a.angle() - b.angle(), TAU)

func _end_region() -> void:
	_in_region = false
	for ring: PackedVector2Array in _region:
		if ring.size() > 1 and ring[0].is_equal_approx(ring[-1]): ring.resize(ring.size() - 1)
		if ring.size() > 2: _add({ "kind": "region", "shape": GerberShape.of([ring]), "at": Transform2D.IDENTITY })
	_region = []

func _open(what: String, n: Array) -> void:
	_stack.append([objects, what, n])
	objects = []
func _close() -> void:
	if _stack.is_empty(): return
	var inside := objects
	var last: Array = _stack.pop_back()
	objects = last[0]
	if last[1] == "block": apertures[last[2][0]] = { "title": "Block of %d" % inside.size(), "kind": "block", "about": {}, "used": 0, "r": 0.0, "shape": GerberShape.new(), "objects": inside }
	else: for x in last[2][0]: for y in last[2][1]: for o in inside: objects.append(_moved(o, Transform2D(0, last[2][2] * Vector2(x, y)), false) if x or y else o)

static func _moved(o: Dictionary, t: Transform2D, turned_over: bool) -> Dictionary:
	var out := o.duplicate()
	if o.has("pts"):
		out.pts = t * o.pts
		out.r = o.r * t.x.length()
	else: out.at = t * o.at
	out.dark = o.dark != turned_over
	return out

## The whole picture is negative: what is drawn is cut out of a plate.
func _turn_over() -> void:
	for o in objects: o.dark = not o.dark
	objects.push_front({ "kind": "region", "shape": GerberShape.of([PcbBoard.corners(area().grow(1))]), "at": Transform2D.IDENTITY, "dark": true, "code": 0, "about": {} })

# ---- What others ask ----
func area() -> Rect2:
	var out := Rect2()
	for o in objects:
		if not o.has("box"): o.box = box_of(o)
		out = o.box if out.size == Vector2.ZERO else out.merge(o.box)
	return out

static func box_of(o: Dictionary) -> Rect2:
	if o.has("pts"): return PcbBoard.box(o)
	return PcbBoard.box({ "pts": o.at * o.shape.soup, "r": 0.0 }) if o.shape.soup else Rect2(o.at.origin, Vector2.ZERO)

static func is_at(o: Dictionary, p: Vector2, near: float) -> bool:
	if not o.box.grow(near).has_point(p): return false
	if o.has("pts"):
		for k in maxi(o.pts.size() - 1, 1): if Geometry2D.get_closest_point_to_segment(p, o.pts[k], o.pts[mini(k + 1, o.pts.size() - 1)]).distance_to(p) <= o.r + near: return true
		return false
	var there: Vector2 = o.at.affine_inverse() * p
	return o.shape.rings.any(func(r): return Geometry2D.is_point_in_polygon(there, r))

## The lines around an object.
static func outlines(o: Dictionary) -> Array:
	if o.has("shape"): return o.shape.rings.map(func(r): return o.at * PcbBoard.closed(r))
	return [PcbBoard.closed(PcbBoard.polygon(o))] if o.pts.size() < 3 else Geometry2D.offset_polyline(o.pts, maxf(o.r, 0.001), Geometry2D.JOIN_ROUND, Geometry2D.END_ROUND).map(PcbBoard.closed)

const ORDER := ["Drill", "Legend,Top", "Paste,Top", "Glue,Top", "Soldermask,Top", "Copper", "Soldermask,Bot", "Glue,Bot", "Paste,Bot", "Legend,Bot"]
## Endings of files without attributes.
const ENDINGS := { "gto": "Legend,Top", "gtp": "Paste,Top", "gts": "Soldermask,Top", "gtl": "Copper,L1,Top", "gbl": "Copper,L99,Bot", "gbs": "Soldermask,Bot", "gbp": "Paste,Bot", "gbo": "Legend,Bot", "gko": "Profile", "gm1": "Profile" }
## What the file is for: "Copper,L1,Top" and so on.
func function() -> String:
	if facts.has("FileFunction") or drill: return facts.get("FileFunction", "Plated")
	var ending := title.get_extension().to_lower()
	if ENDINGS.has(ending): return ENDINGS[ending]
	return "Copper,L%d,Inr" % (int(ending.substr(1)) + 1) if ending.length() > 1 and ending.begins_with("g") and ending.substr(1).is_valid_int() else ""

## Where it lies in the pile, the top first.
func place() -> int:
	var f := function()
	if drill: return 0
	for k in ORDER.size(): if f.begins_with(ORDER[k]): return k * 100 + (int(f.get_slice(",", 1).substr(1)) if k == 5 else 0)
	return 2000

func color() -> Color:
	var f := function()
	if drill: return Color("9a9a9a") if f.begins_with("NonPlated") else Color("d8d8d8")
	var top := f.ends_with("Top")
	match f.get_slice(",", 0):
		"Copper": return PcbLayers.color(PcbBoard.FRONT if top else PcbBoard.BACK if f.contains("Bot") else PcbLayers.bit("In%d.Cu" % maxi(int(f.get_slice(",", 1).substr(1)) - 1, 1)))
		"Soldermask": return PcbLayers.OTHERS["F.Mask" if top else "B.Mask"][1]
		"Legend": return PcbLayers.OTHERS["F.SilkS" if top else "B.SilkS"][1]
		"Paste": return PcbLayers.OTHERS["F.Paste" if top else "B.Paste"][1]
		"Profile": return PcbLayers.OTHERS["Edge.Cuts"][1]
	return Color("c08a3e")

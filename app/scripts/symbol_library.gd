class_name SymbolLibrary
extends RefCounted
## Reads schematic symbols from KiCad (.kicad_sym, and .lib of KiCad 5) and Eagle (.lbr) libraries.
##
## A symbol is { name, description, prefix, library, pins, art }. Pins are as in PartFile, shapes as in PartArt.

const FILES := ["kicad_sym", "lib", "lbr"]
const LARGE := 100000           # characters: smaller files are read as a whole each time
const INDEX_VERSION := 1
const MM := 20 / 2.54           # sheet units per millimetre: pins 2.54 mm apart are 20 apart here
const MIL := 20 / 100.0
const FILL := Color("ffffc2")
const STRING := "\"((?:[^\"\\\\]|\\\\.)*)\""

var name := ""
var path := ""
var problem := ""               ## why the file could not be read
var entries := {}               ## symbol name -> { description, keywords, data }, or with [start, size] in the file instead of data
var _eagle_symbols := {}

static func folder() -> String: return Install.own("libraries")

static func open(file: String) -> SymbolLibrary:
	var library := SymbolLibrary.new()
	library.path = file
	library.name = file.get_file().get_basename()
	if file.get_extension().to_lower() == "kicad_sym" and library._read_index(): return library
	var text := FileAccess.get_file_as_string(file).replace("\r", "")
	match file.get_extension().to_lower():
		"kicad_sym": library._index_kicad(text)
		"lib": library._index_kicad5(text)
		"lbr": library._index_eagle(text)
	if library.entries.is_empty() and library.problem == "": library.problem = "There are no symbols in this file."
	if file.get_extension().to_lower() == "kicad_sym" and text.length() > LARGE: library._write_index()
	return library

# ---- What is in a large library, so that it is read once only ----
func _index_file() -> String: return "user://libraries/%s.index" % path.md5_text()
func _stamp() -> Array: return [INDEX_VERSION, FileAccess.get_modified_time(path), FileAccess.get_size(path)]

func _read_index() -> bool:
	var file := FileAccess.open(_index_file(), FileAccess.READ)
	if not file or file.get_var() != _stamp(): return false
	entries = file.get_var()
	return true

func _write_index() -> void:
	DirAccess.make_dir_recursive_absolute("user://libraries")
	for e: Dictionary in entries.values(): e.erase("data")
	var file := FileAccess.open(_index_file(), FileAccess.WRITE)
	if not file: return      # it is read again the next time
	file.store_var(_stamp())
	file.store_var(entries)

func _data(symbol_name: String) -> String:
	var entry: Dictionary = entries[symbol_name]
	if entry.has("data"): return entry.data
	var file := FileAccess.open(path, FileAccess.READ)
	file.seek(entry.place[0])
	return file.get_buffer(entry.place[1]).get_string_from_utf8()

func symbol(symbol_name: String) -> Dictionary:
	var entry: Dictionary = entries[symbol_name]
	var units: Array
	var out := { "name": symbol_name, "description": entry.description, "prefix": "U", "library": name }
	match path.get_extension().to_lower():
		"kicad_sym": units = _read_kicad(_data(symbol_name), out)
		"lib": units = _read_kicad5(entry.data, out)
		"lbr": units = _read_eagle(entry.data, out)
	_join_units(units, out)
	return out

# ---- KiCad 6 and newer ----
func _index_kicad(text: String) -> void:
	if not text.strip_edges().begins_with("(kicad_symbol_lib"):
		problem = "This is not a KiCad symbol library."
		return
	# Symbols start one level deep; KiCad always indents its files the same way.
	var starts := RegEx.create_from_string("\\n(?:\\t|  )\\(symbol " + STRING).search_all(text)
	var about_line := RegEx.create_from_string("\"(?:ki_description|Description)\"\\s+" + STRING)
	var words_line := RegEx.create_from_string("\"ki_keywords\"\\s+" + STRING)
	var at := text.substr(0, starts[0].get_start()).to_utf8_buffer().size() if starts else 0
	for i in starts.size():
		var end := starts[i + 1].get_start() if i + 1 < starts.size() else text.rfind(")")
		var data := text.substr(starts[i].get_start(), end - starts[i].get_start())
		var about := about_line.search(data)
		var more := words_line.search(data)
		entries[starts[i].get_string(1).c_unescape()] = { "description": about.get_string(1).c_unescape() if about else "", "keywords": more.get_string(1).c_unescape() if more else "", "data": data, "place": [at, data.to_utf8_buffer().size()] }
		at += entries[starts[i].get_string(1).c_unescape()].place[1]

## Nested lists: (a (b c)) becomes ["a", ["b", "c"]].
static func parse_list(text: String) -> Array:
	var top := []
	var stack := [top]
	for m in RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"|[()]|[^\\s()\"]+").search_all(text):
		var token := m.get_string()
		if token == "(":
			var list := []
			stack[-1].append(list)
			stack.append(list)
		elif token == ")":
			if stack.size() > 1: stack.pop_back()
		else: stack[-1].append(token.substr(1, token.length() - 2).c_unescape() if token.begins_with("\"") else token)
	return top

static func _child(list: Array, key: String) -> Array:
	for item in list: if item is Array and item and item[0] is String and item[0] == key: return item
	return []

static func _point(list: Variant) -> Vector2:
	return Vector2(str(list[1]).to_float(), -str(list[2]).to_float()) * MM if list is Array and list.size() > 2 else Vector2.ZERO

static func _number(list: Array) -> float: return str(list[1]).to_float() * MM if list.size() > 1 else 0.0
## Its first value, "" without one.
static func _word(list: Array) -> String: return str(list[1]) if list.size() > 1 else ""

func _read_kicad(data: String, out: Dictionary) -> Array:
	var list: Array = parse_list(data)[0]
	for item in list:
		if item is Array and item.size() > 2 and item[0] is String and item[0] == "property":
			match item[1]:
				"Reference": out.prefix = item[2]
				"Footprint": out.footprint = item[2]
				"Datasheet": out.datasheet = "" if item[2] == "~" else item[2]
				"ki_keywords": out.keywords = item[2]
	var parent := _child(list, "extends")
	if parent and entries.has(parent[1]): list = parse_list(_data(parent[1]))[0]
	var names_hidden := "hide" in str(_child(list, "pin_names"))
	var units := {}
	for part in list:
		if not (part is Array and part.size() > 1 and part[1] is String and part[0] is String and part[0] == "symbol"): continue
		var ids: PackedStringArray = part[1].rsplit("_", true, 2)
		if ids.size() < 3 or ids[2].to_int() > 1: continue       # style 2 is the De Morgan drawing
		var unit: Dictionary = units.get_or_add(ids[1].to_int(), { "pins": [], "art": [] })
		read_kicad_shapes(part, unit)
		for item: Array in part.filter(func(i): return i is Array and i.size() > 1):
			match item[0]:
				"pin":
					var at := _child(item, "at")
					unit.pins.append(_pin(_word(_child(item, "name")), _word(_child(item, "number")), _point(at), _number(_child(item, "length")),
						str(at[3]).to_int() if at.size() > 3 else 0, str(item[1]), names_hidden).merged({ "type": str(item[1]), "unit": ids[1].to_int() }))
	return _share_common(units)

## Adds the shapes of a part of a symbol to unit.art.
static func read_kicad_shapes(part: Array, unit: Dictionary) -> void:
	for item: Array in part.filter(func(i): return i is Array and i.size() > 1):
		match item[0]:
			"rectangle": unit.art.append(_filled(item, PartArt.make("box", _rect(_point(_child(item, "start")), _point(_child(item, "end"))))))
			"circle": unit.art.append(_filled(item, _circle(_point(_child(item, "center")), _number(_child(item, "radius")))))
			"polyline", "bezier": unit.art.append(_filled(item, _line(_child(item, "pts").slice(1).map(_point))))
			"arc": unit.art.append(_filled(item, _line(_arc(_point(_child(item, "start")), _point(_child(item, "mid")), _point(_child(item, "end"))))))
			"text_box":
				var size := _child(item, "size")
				if size.size() < 3: continue
				var at := _point(_child(item, "at"))
				var box := _filled(item, PartArt.make("box", _rect(at, at + Vector2(size[1].to_float(), size[2].to_float()) * MM)))
				box.text = item[1]
				unit.art.append(box)
			"text": unit.art.append(_label(item[1], _point(_child(item, "at"))))

## Unit 0 holds what all units have in common.
static func _share_common(units: Dictionary) -> Array:
	var common: Dictionary = units.get(0, { "pins": [], "art": [] })
	units.erase(0)
	if units.is_empty(): return [common]
	units.values()[0].pins.append_array(common.pins)
	for u in units.values(): u.art = common.art + u.art
	return units.values()

static func _filled(item: Array, shape: Dictionary) -> Dictionary:
	var fill := _child(_child(item, "fill"), "type")
	if fill: shape.fill = { "background": FILL, "outline": shape.color }.get(fill[1], Color.TRANSPARENT)
	return shape

# ---- KiCad 5 ----
func _index_kicad5(text: String) -> void:
	if not text.begins_with("EESchema-LIBRARY"):
		problem = "This is not a KiCad symbol library."
		return
	for block in text.split("\nDEF ").slice(1):
		entries[block.get_slice(" ", 0).trim_prefix("~")] = { "description": "", "data": block }

func _read_kicad5(data: String, out: Dictionary) -> Array:
	var units := {}
	var head := data.get_slice("\n", 0).split(" ", false)
	out.prefix = head[1] if head.size() > 1 else "U"
	var names_hidden := head.size() > 5 and head[5] == "N"
	for line in data.split("\n").slice(1):
		var f := line.split(" ", false)
		if f.size() < 8 or f[0] not in ["S", "C", "P", "A", "X"] or f.size() < { "X": 12, "A": 9, "P": 5 + 2 * f[1].to_int() }.get(f[0], 8): continue
		var at := func(i: int) -> Vector2: return Vector2(f[i].to_float(), -f[i + 1].to_float()) * MIL
		var shape := {}
		var pin := {}
		var ids := 0           # where unit and style stand in the line
		match f[0]:
			"S":
				shape = PartArt.make("box", _rect(at.call(1), at.call(3)))
				ids = 5
			"C":
				shape = _circle(at.call(1), f[3].to_float() * MIL)
				ids = 4
			"P":
				shape = _line(range(f[1].to_int()).map(func(i): return at.call(5 + 2 * i)))
				ids = 2
			"A":
				var from := deg_to_rad(f[4].to_float() / 10)
				var turn := wrapf(deg_to_rad(f[5].to_float() / 10) - from, -PI, PI)
				shape = _line(range(13).map(func(i): return at.call(1) + Vector2.from_angle(-from - turn * i / 12) * f[3].to_float() * MIL))
				ids = 6
			"X":
				pin = _pin(f[1], f[2], at.call(3), f[5].to_float() * MIL, { "R": 0, "U": 90, "L": 180, "D": 270 }.get(f[6], 0),
					{ "W": "power_in", "w": "power_out" }.get(f[11], "passive"), names_hidden)
				ids = 9
		if f[ids + 1].to_int() > 1: continue
		var unit: Dictionary = units.get_or_add(f[ids].to_int(), { "pins": [], "art": [] })
		if pin: unit.pins.append(pin)
		else:
			if f[-1] in ["f", "F"]: shape.fill = FILL if f[-1] == "f" else shape.color
			unit.art.append(shape)
	return _share_common(units)

# ---- Eagle 6 and newer, also Fusion ----
func _index_eagle(text: String) -> void:
	if not text.contains("<eagle"):
		problem = "This Eagle library has the old binary format. Open it in Eagle 6 or newer and save it again."
		return
	var xml := XMLParser.new()
	xml.open_buffer(text.to_utf8_buffer())
	var symbol_now := {}
	var set_now := {}
	var inside := ""
	while xml.read() == OK:
		var type := xml.get_node_type()
		if type == XMLParser.NODE_TEXT:
			if inside == "description" and set_now: set_now.description = _plain(set_now.description + xml.get_node_data())
			elif inside == "text" and symbol_now: symbol_now.items[-1].content = xml.get_node_data().strip_edges()
		elif type == XMLParser.NODE_ELEMENT_END:
			inside = ""
			if xml.get_node_name() == "symbol": symbol_now = {}
			if xml.get_node_name() == "deviceset": set_now = {}
		elif type == XMLParser.NODE_ELEMENT:
			inside = xml.get_node_name()
			var a := { "tag": inside }
			for i in xml.get_attribute_count(): a[xml.get_attribute_name(i)] = xml.get_attribute_value(i).xml_unescape()
			match inside:
				"symbol":
					symbol_now = { "items": [] }
					_eagle_symbols[a.get("name", "?")] = symbol_now
				"deviceset":
					set_now = { "description": "", "prefix": a.get("prefix", "U"), "gates": [], "pads": {} }
					entries[a.get("name", "?")] = { "description": "", "data": set_now }
				"gate": if set_now and a.has_all(["name", "symbol"]): set_now.gates.append(a)
				"connect": if set_now and a.has_all(["gate", "pin", "pad"]): set_now.pads.get_or_add([a.gate, a.pin], a.pad.replace(" ", ","))      # of the first package
				"vertex":
					if symbol_now and symbol_now.items and symbol_now.items[-1].tag == "polygon":
						symbol_now.items[-1].get_or_add("points", []).append(Vector2(a.x.to_float(), -a.y.to_float()) * MM)
				"wire", "circle", "rectangle", "polygon", "text", "pin": if symbol_now: symbol_now.items.append(a)
	for entry in entries.values(): entry.description = entry.data.description

func _read_eagle(data: Dictionary, out: Dictionary) -> Array:
	out.prefix = data.prefix if data.prefix else "U"
	var units := []
	for gate in data.gates:
		var unit := { "pins": [], "art": [] }
		units.append(unit)
		for a: Dictionary in _eagle_symbols.get(gate.symbol, { "items": [] }).items:
			var at := func(x: String, y: String) -> Vector2: return Vector2(a.get(x, "0").to_float(), -a.get(y, "0").to_float()) * MM
			match a.tag:
				"wire":
					var from: Vector2 = at.call("x1", "y1")
					var to: Vector2 = at.call("x2", "y2")
					var curve := deg_to_rad(a.get("curve", "0").to_float())
					# A positive curve runs counterclockwise: its middle is on the right of the way from end to end.
					var middle: Vector2 = (from + to) / 2 + Vector2(-(to - from).y, (to - from).x) * tan(curve / 4) / 2
					unit.art.append(_line(_arc(from, middle, to) if curve else [from, to]))
				"circle": unit.art.append(_circle(at.call("x", "y"), a.radius.to_float() * MM))
				"rectangle":
					var box := PartArt.make("box", _rect(at.call("x1", "y1"), at.call("x2", "y2")))
					box.fill = box.color
					unit.art.append(box)
				"polygon":
					var shape := _line(a.get("points", []) + a.get("points", []).slice(0, 1))
					shape.fill = shape.color
					unit.art.append(shape)
				"text":
					var content: String = a.get("content", "")
					if content and not content.begins_with(">"): unit.art.append(_label(content, at.call("x", "y")))
				"pin" when a.has("name"):
					unit.pins.append(_pin(a.name.get_slice("@", 0), data.pads.get([gate.name, a.name], ""), at.call("x", "y"),
						{ "point": 0.0, "short": 2.54, "middle": 5.08 }.get(a.get("length", "long"), 7.62) * MM, a.get("rot", "R0").trim_prefix("M").trim_prefix("R").to_int(),
						"power_in" if a.get("direction", "") in ["pwr", "sup"] else "passive", a.get("visible", "both") in ["off", "pad"]))
	return units

static func _plain(html: String) -> String:
	return RegEx.create_from_string("<[^>]*>").sub(html.xml_unescape(), " ", true).strip_edges().replace("\n", " ").left(300)

# ---- Shared ----
static func _rect(a: Vector2, b: Vector2) -> Rect2: return Rect2(a, b - a).abs()

static func _circle(centre: Vector2, radius: float) -> Dictionary:
	return PartArt.make("circle", Rect2(centre - Vector2(radius, radius), Vector2(radius, radius) * 2))

static func _line(points: Array) -> Dictionary:
	var shape := PartArt.make("line", Rect2())
	shape.points = PackedVector2Array(points if points.size() > 1 else [Vector2.ZERO, Vector2.ZERO])
	return shape

static func _label(text: String, at: Vector2) -> Dictionary:
	var width := Palette.FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
	var shape := PartArt.make("text", Rect2(at - Vector2(width / 2, 6), Vector2(width, 12)))
	shape.text = text
	return shape

## Twelve pieces of the circle through three points.
static func _arc(a: Vector2, b: Vector2, c: Vector2) -> Array:
	# Counted from a: a vector has only 7 digits, too few for a small arc far away from (0, 0).
	var u := b - a
	var v := c - a
	var d := 2 * u.cross(v)
	if absf(d) < 1e-6 or absf(d) < 1e-4 * v.length_squared(): return [a, c]
	var centre := a + Vector2(v.y * u.length_squared() - u.y * v.length_squared(), u.x * v.length_squared() - v.x * u.length_squared()) / d
	var turn := (a - centre).angle_to(b - centre) + (b - centre).angle_to(c - centre)
	return range(13).map(func(i): return centre + (a - centre).rotated(turn * i / 12))

## `angle`: which way the pin's line runs from its end to the body, 0 is right and 90 is up.
static func _pin(pin_name: String, number: String, at: Vector2, length: float, angle: int, type: String, hidden: bool) -> Dictionary:
	var clean := "" if pin_name == "~" else pin_name
	# A bar over the name is written with ~ in KiCad and ! in Eagle.
	if "~{" in clean or clean.begins_with("~") or clean.begins_with("!"): clean = "/" + RegEx.create_from_string("[~{}!]").sub(clean, "", true)
	var role := PinTable.guess_role(clean)
	if type == "power_in": role = "Ground" if role == "Ground" else "Supply"
	elif type == "power_out": role = "5 V out" if "5" in clean else "3.3 V out" if role == "Supply" else role
	elif role == "Supply" and type != "passive": role = "Signal"
	var side: int = [Pin.Side.LEFT, Pin.Side.DOWN, Pin.Side.RIGHT, Pin.Side.UP][posmod(angle / 90, 4)]
	var on_grid := at.snappedf(10)
	var inner: Vector2 = at - Pin.DIRECTIONS[side] * length           # the body end stays where it is
	return { "number": number, "name": clean, "side": side, "role": role, "at": on_grid, "hidden": hidden and clean != "",
		"length": maxf(0, (on_grid - inner).dot(Pin.DIRECTIONS[side])) }

## Puts the units of a chip (four gates and a power unit) below each other, centres them, and joins pins that lie on each other.
static func _join_units(units: Array, out: Dictionary) -> void:
	var pins := []
	var art := []
	var y := 0.0
	var boxes: Array[Rect2] = []
	for u in units:
		var areas: Array = u.art.map(PartArt.bounds) + u.pins.map(func(p): return Rect2(p.at, Vector2.ZERO))
		if areas.is_empty(): continue
		var area: Rect2 = areas.reduce(func(a, b): return a.merge(b))
		var by := Vector2(0, snappedf(y - area.position.y, 10))
		y += ceilf(area.size.y / 10) * 10 + 20
		for shape in u.art: art.append(PartArt.moved(shape, by))
		for p in u.pins:
			p.at += by
			pins.append(p)
		boxes.append(Rect2(area.position + by, area.size))
	if boxes.is_empty(): boxes.append(Rect2())
	var centre: Vector2 = -boxes.reduce(func(a, b): return a.merge(b)).get_center().snappedf(10)
	var seen := {}
	for p in pins:
		p.at += centre
		var same = seen.get([p.at, p.name])
		if same: same.number += "," + p.number
		else: seen[[p.at, p.name]] = p
	out.pins = seen.values()
	out.art = art.map(func(s): return PartArt.moved(s, centre))

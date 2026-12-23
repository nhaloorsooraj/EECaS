class_name KicadWriter
## Writes a drawing as KiCad schematics, see KicadSchematic. Parts of the workbench become symbols that look like them.

const MM := SymbolLibrary.MM
const ANGLES := { Vector2i.RIGHT: 0, Vector2i.UP: 90, Vector2i.LEFT: 180, Vector2i.DOWN: 270 }
const KINDS := { "input": "input", "output": "output", "both": "bidirectional", "passive": "passive", "supply": "power_in", "ground": "power_in", "source": "power_out" }

var sheet: Sheet
var _origin := Vector2.ZERO
var _page := 0
var _names := []            # page -> file
var _ids := []              # page -> id of the file
var _paths := []            # page -> path of ids that leads to it
var _above := []            # page -> the page with its symbol, -1 for the first
var _used := {}             # ids that were given: a copied part has that of the first
var _library := {}          # name -> symbol, of the page
var _project := ""

func save(path: String) -> String:
	_project = path.get_file().get_basename()
	_plan(path)
	var texts := []
	for i in sheet.pages.size(): texts.append(_page_text(i))
	# All are complete before the first one is written.
	for i in texts.size():
		var to: String = path.get_base_dir().path_join(_names[i])
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		var file := FileAccess.open(to + ".new", FileAccess.WRITE)
		if not file or not file.store_string(texts[i]): return "%s cannot be written" % _names[i]
		file.close()
		var failed := DirAccess.rename_absolute(to + ".new", to)
		if failed: return "%s: %s" % [_names[i], error_string(failed)]
	return ""

## Gives every sheet its file and its place below the others. A file that is there and is not from this drawing stays.
func _plan(path: String) -> void:
	var folder := path.get_base_dir()
	var blocks := sheet.parts().filter(func(p): return p is SheetBlock)
	for i in sheet.pages.size():
		var info := sheet.info(i)
		_ids.append(_id(info.get("uuid", "")))
		var above := -1
		for b: SheetBlock in blocks: if info.get("block") and b.uuid == info.block: above = sheet.page_of(b.bounds().get_center())
		_above.append(-1 if i == 0 else maxi(above, 0))
		_paths.append("")
		var name: String = info.get("file", "")
		if name == "" or ".." in name or name.is_absolute_path() or ":" in name: name = sheet.pages[i].validate_filename() + ".kicad_sch"
		if i == 0: name = path.get_file()
		var n := 2
		var base := name.get_basename()
		while i and (_taken(name) or FileAccess.file_exists(folder.path_join(name)) and not _is_ours(folder.path_join(name), info.get("uuid", ""))):
			name = "%s_%d.kicad_sch" % [base, n]
			n += 1
		_names.append(name)
	for i in sheet.pages.size(): _paths[i] = _path_of(i)

func _taken(name: String) -> bool: return _names.any(func(n): return n.to_lower() == name.to_lower())

static func _is_ours(file: String, uuid: String) -> bool:
	return uuid != "" and ("(uuid \"%s\")" % uuid in FileAccess.get_file_as_string(file).left(2000) or "(uuid %s)" % uuid in FileAccess.get_file_as_string(file).left(2000))

func _path_of(page: int) -> String:
	if page == 0: return "/" + _ids[0]
	if not _paths[page]: _paths[page] = _path_of(_above[page]) + "/" + _block_id(page)
	return _paths[page]

## The id of the symbol of a sheet, which is the last part of its path.
func _block_id(page: int) -> String:
	var info := sheet.info(page)
	if info.get("block"): return info.block.get_slice("/", info.block.count("/"))
	if not has_meta("block %d" % page): set_meta("block %d" % page, Sexpr.new_id())
	return get_meta("block %d" % page)

func _id(wanted: String) -> String:
	var id := wanted if wanted and not _used.has(wanted) else Sexpr.new_id()
	_used[id] = true
	return id

# ---- One sheet ----
func _page_text(page: int) -> String:
	_page = page
	_origin = sheet.page_area(page).position
	_library = {}
	var info := sheet.info(page)
	var items := sheet.items_on(page)
	var body := []
	for dot in _dots(items): body.append([&"junction", _at(dot), [&"diameter", 0.0], [&"color", 0, 0, 0, 0], _uuid()])
	for item in items:
		if item is Note: body.append(_note(item))
		elif item is Wire: _write_wire(item, body)
		elif item is SheetLabel: body.append(_label(item.net, item.kind, item.shape, item.position, item.orientation().basis_xform(Vector2.RIGHT)))
		elif item is SheetBlock: body.append(_block(item))
		elif item is KicadPart: body.append(_symbol(item))
		elif item is PartNode and item.component() == CircuitSync.LABEL:
			var pin: Pin = item.pins.values()[0]
			body.append(_label(item.net_name(), "Global", "passive", pin.sheet_position(), -pin.outward()))
		elif item is PartNode: body.append(_own(item))
	if page == 0: _add_loose_sheets(body)
	var symbols := [&"lib_symbols"]
	for n in _library: symbols.append(_library[n])
	var out := [&"kicad_sch", [&"version", maxi(KicadSchematic.VERSION, info.get("version", 0))], [&"generator", "eecas"], [&"generator_version", "1.0"], [&"uuid", _ids[page]]]
	out.append(Sexpr.parse(info.paper) if info.get("paper") else [&"paper", "User", 1200 / MM, 840 / MM])
	var extra: Array = Array(info.get("extra", [])).map(Sexpr.parse)
	if not info.has("extra"): extra.append([&"title_block", [&"title", sheet.pages[page]]])
	out.append_array(extra.filter(func(e): return str(e[0]) in ["title_block", "bus_alias"]))
	out.append(symbols)
	out.append_array(body)
	if page == 0: out.append([&"sheet_instances", [&"path", "/", [&"page", "1"]]])
	out.append_array(extra.filter(func(e): return str(e[0]) not in ["title_block", "bus_alias"]))
	return Sexpr.write(out) + "\n"

## A copy of a note has the ids of the first one, and one that was drawn here has none.
func _note(note: Note) -> Array:
	var list := note.to_list(_origin)
	if not _renew_ids(list): (Sexpr.child(list, "polyline") if note.kind() == "rule_area" else list).append(_uuid())
	return list

func _renew_ids(list: Array) -> bool:
	var found := false
	for item in list:
		if not item is Array or item.is_empty(): continue
		if str(item[0]) == "uuid" and item.size() > 1:
			item[1] = _id(str(item[1]))
			found = true
		else: found = _renew_ids(item) or found
	return found

func _uuid(wanted := "") -> Array: return [&"uuid", _id(wanted)]

## In mm on the page. A point next to KiCad's grid is put on it: wires and pins must meet exactly.
func _mm(p: Vector2) -> Vector2:
	var out := (p - _origin) / MM
	for i in 2:
		var grid := snappedf(out[i], 0.3175)
		out[i] = grid if absf(grid - out[i]) < 0.003 else snappedf(out[i], 0.001)
	return out
func _at(p: Vector2, angle: Variant = null) -> Array: return [&"at", _mm(p).x, _mm(p).y] + ([] if angle == null else [int(angle)])
func _xy(p: Vector2) -> Array: return [&"xy", _mm(p).x, _mm(p).y]

## KiCad joins crossing wires only where there is a dot.
func _dots(items: Array) -> Array:
	var out := {}
	for j in items: if j is Junction: out[Sheet._key(j.position)] = j.position
	if sheet.dirty: sheet.trace_nets()
	for at in sheet._junctions: if sheet.page_of(at) == _page and not out.has(at): out[at] = Vector2(at)
	return out.values()

func _write_wire(wire: Wire, body: Array) -> void:
	var pts := wire.points
	var slant := pts.size() == 2 and absf(pts[0].x - pts[1].x) > 1 and absf(pts[0].y - pts[1].y) > 1
	var line := [&"stroke", [&"width", 0], [&"type", &"default"]]
	if not wire is Bus and slant and (sheet.bus_at(pts[0]) or sheet.bus_at(pts[1])):
		var size := _mm(pts[1]) - _mm(pts[0])
		body.append([&"bus_entry", _at(pts[0]), [&"size", size.x, size.y], line, _uuid()])
		return
	for i in pts.size() - 1: body.append([&"bus" if wire is Bus else &"wire", [&"pts", _xy(pts[i]), _xy(pts[i + 1])], line, _uuid()])
	if wire is Bus and wire.members:
		var name: String = wire.members if not " " in wire.members else "{%s}" % wire.members
		body.append(_label(name, "Global", "passive", pts[0], Vector2.RIGHT))

static func _effects(size: float, align := Vector2.ZERO, hidden := false) -> Array:
	var out := [&"effects", [&"font", [&"size", size, size]]]
	var words := [&"justify"]
	if align.x: words.append(&"left" if align.x > 0 else &"right")
	if align.y: words.append(&"top" if align.y > 0 else &"bottom")
	if words.size() > 1: out.append(words)
	if hidden: out.append([&"hide", &"yes"])
	return out

func _label(net: String, kind: String, shape: String, at: Vector2, out: Vector2) -> Array:
	var angle: int = ANGLES.get(Vector2i(out.round()), 0)
	var list := [StringName(KicadSchematic.LABELS.find_key(kind)), net]
	if kind != "Local": list.append([&"shape", StringName(shape)])
	return list + [_at(at, angle), _effects(1.27, Vector2(1 if angle < 180 else -1, -1 if kind == "Local" else 0)), _uuid()]

## [angle, "", "x" or "y"] of how a part is turned.
static func _turn(look: Transform2D) -> Array:
	var mirrored := look.determinant() < 0
	var turned := Transform2D.FLIP_Y * look if mirrored else look
	return [posmod(roundi(-rad_to_deg(turned.get_rotation()) / 90) * 90, 360), mirrored]

func _symbol_head(lib_id: String, lib_name: String, part: PartNode) -> Array:
	var turn := _turn(part.orientation())
	var out := [&"symbol"]
	if lib_name != lib_id: out.append([&"lib_name", lib_name])
	out.append_array([[&"lib_id", lib_id], _at(part.position, turn[0])])
	if turn[1]: out.append([&"mirror", &"x"])
	return out

func _instance(ref: String, unit: int) -> Array:
	return [&"instances", [&"project", _project, [&"path", _paths[_page], [&"reference", ref], [&"unit", unit]]]]

func _symbol(part: KicadPart) -> Array:
	var symbol := Sexpr.parse(sheet.symbols.get(part.lib, "()"))
	var name: String = str(symbol[1]) if symbol.size() > 1 else part.lib_id
	if symbol.size() > 1:
		if _library.has(name) and Sexpr.write(_library[name]) != Sexpr.write(symbol): name = _rename(symbol, part.lib)
		_library[name] = symbol
	var out := _symbol_head(part.lib_id, name, part)
	out.append_array([[&"unit", part.unit], [&"body_style", part.style]])
	var extra := Array(part.extra).map(Sexpr.parse)
	out.append_array(extra.filter(func(e): return str(e[0]) != "pin"))
	out.append(_uuid(part.uuid))
	for n in part.props:
		var p: Dictionary = part.props[n]
		var text: String = { "Reference": part.package_ref(), "Value": part.value, "Footprint": part.footprint }.get(n, p.value)
		out.append([&"property", n, text, _at(part.transform * p.at, 90 if p.upright else 0), _effects(p.size if p.size else 1.27, p.align, p.hidden)])
	for e in extra:
		if str(e[0]) != "pin": continue
		var id := Sexpr.child(e, "uuid")
		if id: id[1] = _id(str(id[1]))
		out.append(e)
	out.append(_instance(part.package_ref(), part.unit))
	return out

## Two files had different symbols of one name.
static func _rename(symbol: Array, to: String) -> String:
	var was := str(symbol[1]).get_slice(":", str(symbol[1]).count(":"))
	symbol[1] = to.replace("#", "_")
	var now := str(symbol[1]).get_slice(":", str(symbol[1]).count(":"))
	for unit in Sexpr.children(symbol, "symbol"): unit[1] = now + str(unit[1]).trim_prefix(was)
	return symbol[1]

func _block(block: SheetBlock) -> Array:
	var page := -1
	for i in sheet.pages.size(): if sheet.info(i).get("block", "") == block.uuid and block.uuid: page = i
	return _sheet_symbol(block.title, _names[page] if page >= 0 else block.file, block.position, block.block_size, _block_id(page) if page >= 0 else block.uuid.get_slice("/", block.uuid.count("/")), page, block)

func _sheet_symbol(title: String, file: String, at: Vector2, size: Vector2, id: String, page: int, block: SheetBlock) -> Array:
	_used[id] = true
	var out := [&"sheet", _at(at), [&"size", snappedf(size.x / MM, 0.001), snappedf(size.y / MM, 0.001)]]
	if block and block.extra: out.append_array(Array(block.extra).map(Sexpr.parse))
	else: out.append_array([[&"stroke", [&"width", 0.1524], [&"type", &"solid"]], [&"fill", [&"color", 0, 0, 0, 0.0]]])
	out.append_array([[&"uuid", id], [&"property", "Sheetname", title, _at(at + Vector2(0, -4), 0), _effects(1.27, Vector2(1, -1))],
		[&"property", "Sheetfile", file, _at(at + Vector2(0, size.y + 4), 0), _effects(1.27, Vector2(1, 1))]])
	for port in block.ports if block else []:
		var angle: int = [180, 0, 90, 270][port.side]
		out.append([&"pin", port.name, StringName(port.shape), _at(at + port.at, angle), _uuid(), _effects(1.27, Vector2(-1 if angle in [0, 90] else 1, 0))])
	if page > 0: out.append([&"instances", [&"project", _project, [&"path", _paths[_above[page]], [&"page", str(page + 1)]]]])
	return out

## Sheets that were added in the workbench have no symbol: they get one below the first sheet.
func _add_loose_sheets(body: Array) -> void:
	var at := sheet.page_area(0).position + Vector2(0, sheet.page_area(0).size.y + 40)
	for i in range(1, sheet.pages.size()):
		var id: String = sheet.info(i).get("block", "")
		if id and sheet.parts().any(func(p): return p is SheetBlock and p.uuid == id): continue
		body.append(_sheet_symbol(sheet.pages[i], _names[i], at, Vector2(160, 60), _block_id(i), i, null))
		at.x += 200

# ---- Parts of the workbench ----
func _own(part: PartNode) -> Array:
	var power := part.is_drawn_only()
	var name := "Workbench:" + (part.net_name() if power else part.part_name).replace(":", "_").replace("/", "_").replace("\"", "")
	var symbol := _own_symbol(part, name, power)
	var n := 2
	var base := name
	while _library.has(name) and Sexpr.write(_library[name]) != Sexpr.write(symbol):
		name = "%s_%d" % [base, n]
		symbol = _own_symbol(part, name, power)
		n += 1
	_library[name] = symbol
	var ref := "#PWR0" + String(part.name) if power else String(part.name)
	var out := _symbol_head(name, name, part)
	out.append_array([[&"unit", 1], [&"exclude_from_sim", &"no"], [&"in_bom", &"yes"], [&"on_board", &"yes"], [&"dnp", &"no"], _uuid()])
	var fields := {}
	for f in part.fields(): fields[f.name] = part.get(f.name).to_html() if f.type == TYPE_COLOR else part.get(f.name)
	var value := part.net_name() if power else PartsList._value(part)
	var middle := func(label: Control) -> Vector2: return part.transform * (label.position + label.size / 2)
	var upright := absf(part.orientation().x.y) > 0.5      # KiCad turns the text with the symbol
	for p in [["Reference", ref, middle.call(part.get_node("Reference")), power], ["Value", value, middle.call(part.get_node("Value")), false], ["Footprint", "", part.position, true], ["Datasheet", "", part.position, true],
		["Description", part.description, part.position, true], [KicadSchematic.OWN, JSON.stringify({ "part": part.component(), "fields": fields }), part.position, true]]:
		out.append([&"property", p[0], p[1], _at(p[2], 90 if upright else 0), _effects(1.27, Vector2.ZERO, p[3])])
	out.append(_instance(ref, 1))
	return out

static func _own_symbol(part: PartNode, name: String, power: bool) -> Array:
	var bare := name.get_slice(":", 1)
	var up := func(key: StringName, p: Vector2) -> Array: return [key, snappedf(p.x / MM, 0.001), snappedf(-p.y / MM, 0.001)]
	var out := [&"symbol", name]
	if power: out.append_array([[&"power"], [&"pin_numbers", [&"hide", &"yes"]]])
	out.append_array([[&"pin_names", [&"offset", 0.508]], [&"exclude_from_sim", &"no"], [&"in_bom", &"yes"], [&"on_board", &"yes"]])
	for p in [["Reference", "#PWR" if power else part.prefix], ["Value", bare], ["Footprint", part.footprint if part is CustomPart else ""], ["Datasheet", part.datasheet if part is CustomPart else ""], ["Description", part.description]]:
		out.append([&"property", p[0], p[1], [&"at", 0, 0, 0], _effects(1.27, Vector2.ZERO, p[0] not in ["Reference", "Value"] or power and p[0] == "Reference")])
	var drawing := [&"symbol", bare + "_0_1"]
	var art := PartArt.from_drawing(part.get_node("Symbol"))
	if part is CustomPart: art = part.art if part.free_layout else art + part.art
	for shape: Dictionary in art:
		var fill: Color = shape.get("fill", Color.TRANSPARENT)
		var look := [[&"stroke", [&"width", 0.2], [&"type", &"default"]], [&"fill", [&"type", &"none" if fill.a < 0.5 else &"background" if fill.get_luminance() > 0.45 else &"outline"]]]
		match shape.kind:
			"line": drawing.append([&"polyline", [&"pts"] + Array(shape.points).map(func(p): return up.call(&"xy", p))] + look)
			"circle": drawing.append([&"circle", up.call(&"center", shape.rect.get_center()), [&"radius", snappedf(minf(shape.rect.size.x, shape.rect.size.y) / 2 / MM, 0.001)]] + look)
			"text": drawing.append([&"text", shape.text, up.call(&"at", shape.rect.get_center()) + [0], _effects(snappedf(clampf(shape.rect.size.y * 0.6 / MM, 0.6, 5), 0.01))])
			"box" when shape.text: drawing.append([&"text_box", shape.text, [&"exclude_from_sim", &"no"], up.call(&"at", shape.rect.position) + [0], [&"size", snappedf(shape.rect.size.x / MM, 0.001), snappedf(shape.rect.size.y / MM, 0.001)], [&"margins", 0.5, 0.5, 0.5, 0.5]] + look + [_effects(1.0)])
			"box", "screen", "readout", "button": drawing.append([&"rectangle", up.call(&"start", shape.rect.position), up.call(&"end", shape.rect.end)] + look)
	var pins := [&"symbol", bare + "_1_1"]
	for pin: Pin in part.pins.values():
		var shown := pin.label if pin.label else "~"
		var kind: String = "power_in" if power else KINDS.get(ElectricalCheck.kind(pin), "passive")
		pins.append([&"pin", StringName(kind), &"line", up.call(&"at", pin.position) + [[0, 180, 270, 90][pin.side]], [&"length", snappedf(pin.length / MM, 0.001)],
			[&"name", shown, _effects(1.0)], [&"number", pin.number if pin.number else String(pin.name), _effects(0.9)]])
	return out + [drawing, pins, [&"embedded_fonts", &"no"]]

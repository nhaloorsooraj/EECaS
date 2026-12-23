class_name KicadSchematic
## Opens and saves KiCad schematics (.kicad_sch, KiCad 6 and newer) with all their sheets. The sheets lie next to each
## other in one drawing. A sheet that is used twice is there twice, as each has its own references.
## What the workbench has no use for stays with the drawing and is written back.

const MM := SymbolLibrary.MM
## KiCad 9 and newer can open what is saved. A drawing that came from a newer one keeps its version.
const VERSION := 20250114
const PAPERS := { "A5": Vector2(210, 148), "A4": Vector2(297, 210), "A3": Vector2(420, 297), "A2": Vector2(594, 420), "A1": Vector2(841, 594), "A0": Vector2(1189, 841),
	"A": Vector2(279.4, 215.9), "B": Vector2(431.8, 279.4), "C": Vector2(558.8, 431.8), "D": Vector2(863.6, 558.8), "E": Vector2(1117.6, 863.6),
	"USLetter": Vector2(279.4, 215.9), "USLegal": Vector2(355.6, 215.9), "USLedger": Vector2(431.8, 279.4) }
const NOTES := ["text", "text_box", "polyline", "rule_area", "rectangle", "circle", "arc", "bezier", "ellipse", "ellipse_arc", "no_connect", "image", "table", "netclass_flag", "directive_label"]
const LABELS := { "label": "Local", "global_label": "Global", "hierarchical_label": "Hierarchical" }
## Parts of a symbol that are read. The others are kept as they are.
const KNOWN := ["lib_name", "lib_id", "at", "mirror", "unit", "body_style", "convert", "uuid", "property", "instances", "default_instance"]
const MOST_SHEETS := 200
## In this field a part of the workbench keeps what it is.
const OWN := "Workbench"

var sheet: Sheet
var problem := ""
var messages := PackedStringArray()       ## what could not be read as it was

var _files := {}           # path -> its list
var _pages := []           # { list, title, file, scope, path, block }
var _instances := {}       # KiCad 6: path of a symbol -> [reference, unit]

# ---- Open ----
static func open(path: String) -> KicadSchematic:
	var k := read(path)
	k.draw()
	return k

## Reads the files. This may be done in a thread, but draw() may not: there Godot takes very long to make nodes.
static func read(path: String) -> KicadSchematic:
	var k := KicadSchematic.new()
	k._open(path.replace("\\", "/"))
	return k

func _open(path: String) -> void:
	var root := _load(path)
	if problem: return
	_collect(root, path.get_file(), path.get_file().get_basename(), "/", "/" + Sexpr.value(root, "uuid"), "", path.get_base_dir(), [path])
	if problem: return
	for i in Sexpr.children(Sexpr.child(root, "symbol_instances"), "path"):
		_instances[str(i[1])] = [Sexpr.value(i, "reference"), Sexpr.value(i, "unit", "1").to_int()]

## `breathe` is called now and then, see CircuitSync.
func draw(breathe := Callable()) -> void:
	if problem: return
	sheet = ProjectFile.empty_sheet(true)
	sheet.pages = PackedStringArray(_pages.map(func(p): return p.title))
	var widest := 0.0
	for p in _pages:
		var size := _paper(p.list) * MM
		widest = maxf(widest, size.x)
		var keep := PackedStringArray()
		for key in ["title_block", "embedded_fonts", "embedded_files", "bus_alias"]: for item in Sexpr.children(p.list, key): keep.append(Sexpr.write(item))
		sheet.page_info.append({ "file": p.file, "scope": p.scope, "uuid": Sexpr.value(p.list, "uuid"), "block": p.block, "size": size, "paper": Sexpr.write(Sexpr.child(p.list, "paper")),
			"version": Sexpr.value(p.list, "version", "0").to_int(), "extra": keep })
	sheet.pitch = ceilf((widest + 100) / 100) * 100
	for p in _pages:
		for alias in Sexpr.children(p.list, "bus_alias"): sheet.bus_aliases[str(alias[1])] = Sexpr.child(alias, "members").slice(1).map(func(m): return str(m))
	for i in _pages.size():
		if breathe: await _read_page(_pages[i], sheet.page_area(i).position, breathe)
		else: _read_page(_pages[i], sheet.page_area(i).position, breathe)

func _load(path: String) -> Array:
	if _files.has(path): return _files[path]
	var text := FileAccess.get_file_as_string(path)
	var list := []
	if text == "": problem = "%s cannot be read" % path.get_file()
	elif text.begins_with("EESchema Schematic"): problem = "%s is from KiCad 5 or older. Open it in a newer KiCad and save it again" % path.get_file()
	else:
		list = Sexpr.parse(text)
		if list.is_empty() or str(list[0]) != "kicad_sch": problem = "%s is not a KiCad schematic, or is damaged" % path.get_file()
	_files[path] = list
	return list

func _collect(list: Array, file: String, title: String, scope: String, path: String, block: String, folder: String, above: Array) -> void:
	if _pages.size() >= MOST_SHEETS:
		problem = "The drawing has more than %d sheets" % MOST_SHEETS
		return
	_pages.append({ "list": list, "title": title, "file": file, "scope": scope, "path": path, "block": block })
	for s in Sexpr.children(list, "sheet"):
		var inner := _property(s, ["Sheetfile", "Sheet file"])
		var inner_title := _property(s, ["Sheetname", "Sheet name"])
		var full := folder.path_join(inner).simplify_path()
		if full in above:
			problem = "The sheet %s contains itself" % inner
			return
		if not FileAccess.file_exists(full):
			messages.append("The sheet %s is missing" % inner)
			continue
		var there := _load(full)
		if problem: return
		var id := Sexpr.value(s, "uuid")
		_collect(there, inner, inner_title, scope + inner_title + "/", path + "/" + id, path + "/" + id, full.get_base_dir(), above + [full])
		if problem: return

static func _property(list: Array, names: Array) -> String:
	for p in Sexpr.children(list, "property"): if str(p[1]) in names: return str(p[2])
	return ""

static func _paper(list: Array) -> Vector2:
	var paper := Sexpr.child(list, "paper")
	if paper.size() < 2: return PAPERS.A4
	if str(paper[1]) == "User" and paper.size() > 3: return Sexpr.vec(paper.slice(1))
	var size: Vector2 = PAPERS.get(str(paper[1]), PAPERS.A4)
	return Vector2(size.y, size.x) if paper.any(func(p): return p is StringName and p == &"portrait") else size

func _read_page(page: Dictionary, origin: Vector2, breathe: Callable) -> void:
	var at := func(p: Vector2) -> Vector2: return origin + p * MM
	var names := {}        # name of a symbol in this file -> its name in the drawing
	for s in Sexpr.child(page.list, "lib_symbols").slice(1):
		var text := Sexpr.write(s, 2)
		var key := str(s[1])
		var n := 2
		while sheet.symbols.get(key, text) != text:
			key = "%s#%d" % [s[1], n]
			n += 1
		sheet.symbols[key] = text
		names[str(s[1])] = key
	for item in page.list:
		if not item is Array or item.is_empty(): continue
		if breathe: await breathe.call()
		var key := str(item[0])
		match key:
			"wire", "bus", "bus_entry":
				var points := PackedVector2Array(Sexpr.child(item, "pts").slice(1).map(func(p): return at.call(Sexpr.vec(p))))
				if key == "bus_entry":
					var from := Sexpr.point(item, "at")
					points = [at.call(from), at.call(from + Sexpr.point(item, "size"))]
				if points.size() < 2 or points[0].distance_to(points[-1]) < 0.5: continue
				var wire: Wire = (Sheet.BUS if key == "bus" else Sheet.WIRE).instantiate()
				if wire is Bus: wire.members = ""
				wire.points = points
				sheet.take(wire)
			"junction":
				var dot: Junction = Sheet.JUNCTION.instantiate()
				dot.position = at.call(Sexpr.point(item, "at"))
				sheet.take(dot)
			"label", "global_label", "hierarchical_label":
				var label: SheetLabel = load("res://schematic/sheet_label.tscn").instantiate()
				label.net = str(item[1])
				label.kind = LABELS[key]
				label.shape = Sexpr.value(item, "shape", "passive")
				label.scope = page.scope
				label.transform = Transform2D(-deg_to_rad(Note._angle(item)), at.call(Sexpr.point(item, "at")))
				sheet.take_part(label, "LBL1")
			"symbol": _read_symbol(item, page, at.call(Sexpr.point(item, "at")), names)
			"sheet": _read_block(item, page, at.call(Sexpr.point(item, "at")))
			_: if key in NOTES:
				var note: Note = load("res://schematic/note.tscn").instantiate()
				note.raw = Sexpr.write(item, 1)
				var first = Note.first_point(item)
				note.position = at.call(first if first != null else Vector2.ZERO)
				sheet.take(note)

func _read_symbol(item: Array, page: Dictionary, at: Vector2, names: Dictionary) -> void:
	var id := Sexpr.value(item, "lib_id")
	var lib: String = names.get(Sexpr.value(item, "lib_name", id), "")
	if lib == "": messages.append("The symbol %s is not in the file" % id)
	var mirror := Sexpr.child(item, "mirror").map(func(m): return str(m))
	var look := Transform2D(-deg_to_rad(Note._angle(item)), Vector2.ZERO)
	if "x" in mirror: look = Transform2D.FLIP_Y * look
	if "y" in mirror: look = Transform2D.FLIP_X * look
	var place := Transform2D(look.x.round(), look.y.round(), at)
	var known := _reference(item, page)
	var own := _own_part(_property(item, [OWN]))
	if own:
		own.transform = place
		sheet.take_part(own, known[0])
		return
	var part: KicadPart = load(KicadPart.SCENE).instantiate()
	part.lib = lib
	part.lib_id = id
	part.unit = known[1]
	part.style = Sexpr.value(item, "body_style", Sexpr.value(item, "convert", "1")).to_int()
	part.uuid = Sexpr.value(item, "uuid")
	part.transform = place
	for p in Sexpr.children(item, "property"):
		var name_in := str(p[1])
		var effects := Sexpr.child(p, "effects")
		part.props[name_in] = { "value": str(p[2]), "at": place.affine_inverse() * (at + (Sexpr.point(p, "at") - Sexpr.point(item, "at")) * MM), "upright": fmod(Note._angle(p), 180) == 90,
			"align": Note._align(p), "hidden": Sexpr.has_flag(p, "hide") or Sexpr.has_flag(effects, "hide"), "size": Sexpr.point(Sexpr.child(effects, "font"), "size").x }
	part.value = part.props.get("Value", { "value": "" }).value
	part.footprint = part.props.get("Footprint", { "value": "" }).value
	part.voltage = KicadPart.volts_of(part.value)
	for other in item.slice(1): if other is Array and other and str(other[0]) not in KNOWN: part.extra.append(Sexpr.write(other, 2))
	var ref: String = known[0]
	if KicadPart.look(sheet.symbols.get(lib, ""), part.unit, part.style).units > 1: ref += KicadPart.unit_letter(part.unit)
	var got := sheet.take_part(part, ref)
	if got != ref and not ref.begins_with("#") and not "?" in ref: messages.append("%s is there twice, one is now %s" % [ref, got])

## [reference, unit] of a symbol on this sheet. The same file can be used for several sheets.
func _reference(item: Array, page: Dictionary) -> Array:
	for project in Sexpr.children(Sexpr.child(item, "instances"), "project"):
		for path in Sexpr.children(project, "path"):
			if str(path[1]) == page.path: return [Sexpr.value(path, "reference"), Sexpr.value(path, "unit", "1").to_int()]
	# KiCad 6 has them all in the first file, and leaves out its id.
	var old: String = "/" + "/".join(page.path.split("/", false).slice(1)) + ("/" if page.block else "") + Sexpr.value(item, "uuid")
	return _instances.get(old, [_property(item, ["Reference"]), Sexpr.value(item, "unit", "1").to_int()])

## A part of the workbench that was saved in a KiCad file. Only parts that are here already are made.
func _own_part(text: String) -> PartNode:
	var data = JSON.parse_string(text) if text else null
	if not data is Dictionary: return null
	var path := str(data.get("part", ""))
	if path.get_base_dir() not in ["res://components", PartFile.folder()] or path.get_extension() != "tscn" or not ResourceLoader.exists(path): return null
	var part := (load(path) as PackedScene).instantiate() as PartNode
	if not part: return null
	var values = data.get("fields", {})
	for f in part.fields():
		if not values is Dictionary or not values.has(f.name): continue
		part.set(f.name, Color.from_string(str(values[f.name]), Color.WHITE) if f.type == TYPE_COLOR else type_convert(values[f.name], f.type))
	return part

func _read_block(item: Array, page: Dictionary, at: Vector2) -> void:
	var block: SheetBlock = load(SheetBlock.SCENE).instantiate()
	block.title = _property(item, ["Sheetname", "Sheet name"])
	block.file = _property(item, ["Sheetfile", "Sheet file"])
	block.block_size = Sexpr.point(item, "size") * MM
	block.scope = page.scope + block.title + "/"
	block.uuid = page.path + "/" + Sexpr.value(item, "uuid")
	block.position = at
	for pin in Sexpr.children(item, "pin"):
		var side: int = { 0: Pin.Side.RIGHT, 90: Pin.Side.UP, 180: Pin.Side.LEFT, 270: Pin.Side.DOWN }.get(int(Note._angle(pin)), Pin.Side.LEFT)
		block.ports.append({ "name": str(pin[1]), "shape": str(pin[2]), "at": (Sexpr.point(pin, "at") - Sexpr.point(item, "at")) * MM, "side": side })
	for other in item.slice(1): if other is Array and other and str(other[0]) not in ["at", "size", "uuid", "property", "pin", "instances"]: block.extra.append(Sexpr.write(other, 2))
	sheet.take_part(block, "SHEET1")

# ---- Save ----
## Writes the drawing as KiCad files: `path` and, next to it, one for each further sheet. Returns what went wrong, or "".
static func save(path: String, drawing: Sheet) -> String:
	var w := KicadWriter.new()
	w.sheet = drawing
	return w.save(path.replace("\\", "/"))

@tool
class_name Note
extends Node2D
## What is drawn on a sheet and joins nothing: text, lines, shapes, pictures, and KiCad's no-connect marks. It keeps the
## lines of the KiCad file, so that all of it is there again when the drawing is saved.

const COLOR := Color("0000c2")
const POINTS := ["at", "xy", "start", "end", "mid", "center"]

## The lines of the KiCad file, in mm on its page.
@export_storage var raw := ""

var selected := false:
	set(v):
		selected = v
		queue_redraw()
var anchor := Vector2.ZERO        ## the point of the file, in mm, that is at the note's position
var _strokes := []                # [points, color, width, fill]
var _texts := []                  # [text, at, size, turned, align, color]
var _picture: Texture2D
var _picture_size := Vector2.ZERO
var _area := Rect2()

func _ready() -> void: _read()

# ---- Making one ----
## How many points each shape is drawn with. 0: until a double click, or a click on the first point.
const SHAPES := { "polyline": 0, "polygon": 0, "rule_area": 0, "rectangle": 2, "circle": 2, "ellipse": 2, "arc": 3, "bezier": 4, "text_box": 2, "table": 2 }
const TITLES := { "polyline": "Lines", "rule_area": "Rule area", "bezier": "Curve", "netclass_flag": "Net class label", "directive_label": "Net class label", "image": "Picture", "no_connect": "No-connect mark" }

## `points` are on the sheet, in the order they were clicked: an arc is start, end, middle, and a curve start, end and its two handles.
static func make(shape: String, points: Array, text := "") -> Note:
	var note: Note = load("res://schematic/note.tscn").instantiate()
	var list := draft(shape, points, text)
	note.raw = Sexpr.write(list, 1)
	note.position = first_point(list) * SymbolLibrary.MM
	return note

static func draft(shape: String, points: Array, text := "") -> Array:
	var mm := points.map(func(p): return p / SymbolLibrary.MM)
	var a: Vector2 = mm[0]
	var b: Vector2 = mm[-1]
	var at := func(key: StringName, p: Vector2) -> Array: return [key, p.x, p.y]
	var line := [[&"stroke", [&"width", 0], [&"type", &"default"]], [&"fill", [&"type", &"none"]]]
	var chain := func(way: Array) -> Array: return [&"polyline", [&"pts"] + way.map(func(p): return at.call(&"xy", p))] + line
	var font := func(size: float, words: Array) -> Array: return [&"effects", [&"font", [&"size", size, size]], [&"justify"] + words]
	var corner := a.min(b)
	var size := (a - b).abs()
	match shape:
		"no_connect": return [&"no_connect", at.call(&"at", a)]
		"polyline": return chain.call(mm)
		"polygon": return chain.call(mm + [a])
		"rule_area": return [&"rule_area", [&"exclude_from_sim", &"no"], [&"in_bom", &"yes"], [&"on_board", &"yes"], [&"dnp", &"no"], chain.call(mm + [a])]
		"rectangle": return [&"rectangle", at.call(&"start", corner), at.call(&"end", corner + size)] + line
		"circle": return [&"circle", at.call(&"center", a), [&"radius", a.distance_to(b)]] + line
		# KiCad 9 has no ellipse, so it is a line with many corners.
		"ellipse": return chain.call(range(49).map(func(i): return corner + size / 2 + Vector2.from_angle(TAU * (i % 48) / 48) * size / 2))
		"arc": return [&"arc", at.call(&"start", a), at.call(&"mid", mm[2]), at.call(&"end", mm[1])] + line if mm.size() > 2 else chain.call(mm)
		"bezier": return [&"bezier", [&"pts"] + [a, mm[2], mm[3] if mm.size() > 3 else mm[1], mm[1]].map(func(p): return at.call(&"xy", p))] + line if mm.size() > 2 else chain.call(mm)
		"text": return [&"text", text, [&"exclude_from_sim", &"no"], at.call(&"at", a) + [0], font.call(1.27, [&"left", &"bottom"])]
		"text_box": return [&"text_box", text, [&"exclude_from_sim", &"no"], at.call(&"at", corner) + [0], [&"size", size.x, size.y], [&"margins", 0.9525, 0.9525, 0.9525, 0.9525]] + line + [font.call(1.27, [&"left", &"top"])]
		"netclass_flag": return [&"netclass_flag", "", [&"length", 2.54], [&"shape", &"round"], at.call(&"at", a) + [0], font.call(1.27, [&"left", &"bottom"]),
			[&"property", "Netclass", text, at.call(&"at", a + Vector2(0.7, -2.54)) + [0], font.call(1.27, [&"left"])]]
		"table": return _new_table(corner, size)
		"image":
			var data := [&"data"]
			for i in range(0, text.length(), 76): data.append(text.substr(i, 76))
			return [&"image", at.call(&"at", a), data]
	assert(false, "Unknown shape " + shape)
	return []

static func _new_table(corner: Vector2, size: Vector2) -> Array:
	var columns := maxi(1, roundi(size.x / 15))
	var rows := maxi(1, roundi(size.y / 5))
	var cell := (size / Vector2(columns, rows)).snappedf(0.001)
	var line := [&"stroke", [&"width", 0], [&"type", &"default"]]
	var cells := [&"cells"]
	for r in rows: for c in columns:
		cells.append([&"table_cell", "", [&"exclude_from_sim", &"no"], [&"at", corner.x + c * cell.x, corner.y + r * cell.y, 0], [&"size", cell.x, cell.y], [&"margins", 0.9525, 0.9525, 0.9525, 0.9525],
			[&"span", 1, 1], [&"fill", [&"type", &"none"]], [&"effects", [&"font", [&"size", 1.27, 1.27]], [&"justify", &"left", &"top"]]])
	return [&"table", [&"column_count", columns], [&"border", [&"external", &"yes"], [&"header", &"yes"], line], [&"separators", [&"rows", &"yes"], [&"cols", &"yes"], line],
		[&"column_widths"] + range(columns).map(func(_c): return cell.x), [&"row_heights"] + range(rows).map(func(_r): return cell.y), cells]

# ---- Properties, as a part has them ----
var part_name: String:
	get: return TITLES.get(kind(), kind().capitalize())
var description := ""
var pins := {}

func fields() -> Array:
	var field := func(key: String, label: String, type: int, hint := PROPERTY_HINT_NONE) -> Dictionary: return { "name": key, "label": label, "type": type, "hint": hint, "hint_string": "" }
	match kind():
		"text", "text_box": return [field.call("text", "Text", TYPE_STRING, PROPERTY_HINT_MULTILINE_TEXT), field.call("text_size", "Size (mm)", TYPE_FLOAT)]
		"table": return [field.call("cells", "Cells: a line for each row, | between columns", TYPE_STRING, PROPERTY_HINT_MULTILINE_TEXT)]
		"netclass_flag", "directive_label": return [field.call("net_class", "Net class", TYPE_STRING)]
		"image": return [field.call("scale_by", "Scale", TYPE_FLOAT)]
		"no_connect": return []
	return [field.call("line_width", "Line width (mm), 0 is normal", TYPE_FLOAT), field.call("filled", "Filled", TYPE_BOOL)]

func refresh() -> void: _read()

func _cells(list: Array) -> Array: return Sexpr.children(Sexpr.child(list, "cells"), "table_cell")

func _get(property: StringName) -> Variant:
	if property not in [&"text", &"text_size", &"cells", &"net_class", &"scale_by", &"line_width", &"filled"]: return null
	var list := Sexpr.parse(raw)
	match property:
		&"text": return str(list[1])
		&"text_size": return Sexpr.point(Sexpr.child(Sexpr.child(list, "effects"), "font"), "size").x
		&"net_class": return net_class()
		&"scale_by": return Sexpr.value(list, "scale", "1").to_float()
		&"line_width": return Sexpr.value(Sexpr.child(_shape_in(list), "stroke"), "width", "0").to_float()
		&"filled": return Sexpr.value(Sexpr.child(_shape_in(list), "fill"), "type", "none") != "none"
	var columns := maxi(1, Sexpr.value(list, "column_count", "1").to_int())
	var texts := _cells(list).map(func(c): return str(c[1]).replace("
", " "))
	return "
".join(range(0, texts.size(), columns).map(func(i): return " | ".join(texts.slice(i, i + columns))))

func _set(property: StringName, to: Variant) -> bool:
	if property not in [&"text", &"text_size", &"cells", &"net_class", &"scale_by", &"line_width", &"filled"]: return false
	var list := Sexpr.parse(raw)
	match property:
		&"text": list[1] = str(to)
		&"text_size": Sexpr.child(Sexpr.child(list, "effects"), "font").assign([&"font", [&"size", maxf(to, 0.2), maxf(to, 0.2)]])
		&"net_class": for p in Sexpr.children(list, "property"): if str(p[1]) in ["Netclass", "Net Class"]: p[2] = str(to)
		&"scale_by":
			list = list.filter(func(i): return not Sexpr.is_list(i, "scale"))
			list.insert(2, [&"scale", maxf(to, 0.01)])
		&"line_width": Sexpr.child(Sexpr.child(_shape_in(list), "stroke"), "width").assign([&"width", maxf(to, 0)])
		&"filled": Sexpr.child(_shape_in(list), "fill").assign([&"fill", [&"type", &"background" if to else &"none"]])
		&"cells":
			var columns := maxi(1, Sexpr.value(list, "column_count", "1").to_int())
			var rows: PackedStringArray = str(to).split("
")
			var all := _cells(list)
			for i in all.size():
				var row := rows[i / columns].split("|") if i / columns < rows.size() else PackedStringArray()
				all[i][1] = row[i % columns].strip_edges() if i % columns < row.size() else ""
	raw = Sexpr.write(list, 1)
	return true

static func _shape_in(list: Array) -> Array: return Sexpr.child(list, "polyline") if str(list[0]) == "rule_area" else list

## The class that a net class label gives its net, or "".
func net_class() -> String:
	if kind() not in ["netclass_flag", "directive_label"]: return ""
	for p in Sexpr.children(Sexpr.parse(raw), "property"): if str(p[1]) in ["Netclass", "Net Class"]: return str(p[2])
	return ""

## Turns or mirrors it around its position. Text stays readable, as in KiCad.
func turn(by: Transform2D) -> void:
	var list := Sexpr.parse(raw)
	if list.is_empty() or kind() == "image": return
	_turn_list(list, by, anchor)
	raw = Sexpr.write(list, 1)
	position += (first_point(list) - anchor) * SymbolLibrary.MM
	_read()

static func _turn_list(list: Array, by: Transform2D, around: Vector2) -> void:
	var box := Sexpr.child(list, "size") if str(list[0]) in ["text_box", "table_cell"] else []
	for item in list:
		if not item is Array or item.is_empty(): continue
		if str(item[0]) not in POINTS or item.size() < 3:
			_turn_list(item, by, around)
			continue
		var from := Sexpr.vec(item)
		var to := around + by.basis_xform(from - around)
		if box:
			var other := around + by.basis_xform(from + Sexpr.vec(box) - around)
			box[1] = absf(to.x - other.x)
			box[2] = absf(to.y - other.y)
			to = to.min(other)
		item[1] = snappedf(to.x, 0.0001)
		item[2] = snappedf(to.y, 0.0001)
		if item.size() < 4 or box: continue
		var way := by.basis_xform(Vector2.RIGHT.rotated(-deg_to_rad(str(item[3]).to_float()))).round()
		var angle: int = KicadWriter.ANGLES.get(Vector2i(way), 0)
		if str(list[0]) in ["netclass_flag", "directive_label"]:
			item[3] = angle
			continue
		item[3] = angle % 180
		var flips := {}
		if angle >= 180: flips.merge({ &"left": &"right", &"right": &"left" })
		if (by.determinant() < 0) != (angle >= 180): flips.merge({ &"top": &"bottom", &"bottom": &"top" })
		var justify := Sexpr.child(Sexpr.child(list, "effects"), "justify")
		for i in justify.size(): if flips.has(justify[i]): justify[i] = flips[justify[i]]

# ---- What it is ----
func kind() -> String: return raw.substr(1).get_slice(" ", 0).get_slice("\n", 0)
func is_no_connect() -> bool: return kind() == "no_connect"
func bounds() -> Rect2: return Transform2D(0, position) * _area

## The first point of a list, which is where the note is.
static func first_point(list: Array) -> Variant:
	for item in list:
		if not item is Array or item.is_empty(): continue
		if str(item[0]) in POINTS and item.size() > 2: return Sexpr.vec(item)
		var inside = first_point(item)
		if inside != null: return inside
	return null

## Only what is near its lines or text can be clicked, so that a frame around parts does not cover them.
func is_hit(at: Vector2, reach: float) -> bool:
	if not bounds().grow(reach).has_point(at): return false
	if _texts or _picture: return true
	var p := at - position
	return _strokes.any(func(s): return range(s[0].size() - 1).any(func(i): return Geometry2D.get_closest_point_to_segment(p, s[0][i], s[0][i + 1]).distance_to(p) <= reach))

## The list of the file, moved to where the note is now. `origin` is the corner of the page.
func to_list(origin: Vector2) -> Array:
	var list := Sexpr.parse(raw)
	var by := (position - origin) / SymbolLibrary.MM - anchor
	by = by.snappedf(0.001)
	if by != Vector2.ZERO: _shift(list, by)
	return list

static func _shift(list: Array, by: Vector2) -> void:
	for item in list:
		if not item is Array or item.is_empty(): continue
		if str(item[0]) in POINTS and item.size() > 2:
			item[1] = StringName(Sexpr.number(str(item[1]).to_float() + by.x))
			item[2] = StringName(Sexpr.number(str(item[2]).to_float() + by.y))
		else: _shift(item, by)

func _read() -> void:
	_strokes.clear()
	_texts.clear()
	var list := Sexpr.parse(raw)
	if list.is_empty(): return
	var first = first_point(list)
	anchor = first if first != null else Vector2.ZERO
	_read_item(list)
	var boxes: Array[Rect2] = []
	for s in _strokes:
		var r := Rect2(s[0][0], Vector2.ZERO)
		for p in s[0]: r = r.expand(p)
		boxes.append(r)
	for t in _texts: boxes.append(_text_box(t))
	if _picture: boxes.append(Rect2(-_picture_size / 2, _picture_size))
	_area = (boxes.reduce(func(a, b): return a.merge(b)) if boxes else Rect2()).grow(2)
	queue_redraw()

func _at(p: Vector2) -> Vector2: return (p - anchor) * SymbolLibrary.MM

func _read_item(list: Array) -> void:
	var stroke := Sexpr.child(list, "stroke")
	var color := _color(Sexpr.child(stroke, "color"), COLOR)
	var width := maxf(Sexpr.value(stroke, "width", "0").to_float() * SymbolLibrary.MM, 1.2)
	var filling := Sexpr.child(list, "fill")
	var fill := Color.TRANSPARENT
	match Sexpr.value(filling, "type"):
		"background": fill = SymbolLibrary.FILL
		"outline": fill = color
		"color": fill = _color(Sexpr.child(filling, "color"), Color.TRANSPARENT)
	var add := func(points: Array) -> void: if points.size() > 1: _strokes.append([PackedVector2Array(points), color, width, fill])
	var pts := Sexpr.child(list, "pts").slice(1).map(func(p): return _at(Sexpr.vec(p)))
	var start := _at(Sexpr.point(list, "start"))
	var end := _at(Sexpr.point(list, "end"))
	match str(list[0]):
		"no_connect":
			for s in [1, -1]: _strokes.append([PackedVector2Array([Vector2(-5, -5 * s), Vector2(5, 5 * s)]), COLOR, 1.4, Color.TRANSPARENT])
		"polyline": add.call(pts)
		"rule_area": for line in Sexpr.children(list, "polyline"): _read_item(line)
		"bezier":
			if pts.size() == 4: add.call(range(21).map(func(i): return pts[0].bezier_interpolate(pts[1], pts[2], pts[3], i / 20.0)))
		"rectangle": add.call([start, Vector2(end.x, start.y), end, Vector2(start.x, end.y), start])
		"circle":
			var centre := _at(Sexpr.point(list, "center"))
			var radius := Sexpr.value(list, "radius", "0").to_float() * SymbolLibrary.MM
			add.call(range(41).map(func(i): return centre + Vector2.from_angle(TAU * i / 40) * radius))
		"arc": add.call(SymbolLibrary._arc(start, _at(Sexpr.point(list, "mid")), end))
		"text": _add_text(list, _at(Sexpr.point(list, "at")))
		"text_box", "table_cell":
			var corner := _at(Sexpr.point(list, "at"))
			var size := Sexpr.point(list, "size") * SymbolLibrary.MM
			add.call([corner, corner + Vector2(size.x, 0), corner + size, corner + Vector2(0, size.y), corner])
			var align := _align(list)
			_add_text(list, corner + size / 2 - align * (size / 2 - Vector2(6, 6)))
		"table": for cell in Sexpr.children(Sexpr.child(list, "cells"), "table_cell"): _read_item(cell)
		"netclass_flag", "directive_label":
			var up := Vector2.UP.rotated(-deg_to_rad(_angle(list))) * maxf(Sexpr.value(list, "length", "2.54").to_float(), 1) * SymbolLibrary.MM
			add.call([Vector2.ZERO, up])
			add.call(range(13).map(func(i): return up * 1.15 + Vector2.from_angle(TAU * i / 12) * 3))
			for p in Sexpr.children(list, "property"): if not Sexpr.has_flag(Sexpr.child(p, "effects"), "hide") and not Sexpr.has_flag(p, "hide"): _add_text([p[0], p[2]] + p.slice(3), _at(Sexpr.point(p, "at")))
		"image": _read_picture(list)

func _add_text(list: Array, at: Vector2) -> void:
	var font := Sexpr.child(Sexpr.child(list, "effects"), "font")
	var size := Sexpr.point(font, "size").x * SymbolLibrary.MM
	if str(list[1]): _texts.append([KicadPart.readable(str(list[1])), at, clampi(roundi(size if size else 10.0), 4, 200), fmod(_angle(list), 180) == 90, _align(list), _color(Sexpr.child(font, "color"), COLOR)])

static func _angle(list: Array) -> float:
	var at := Sexpr.child(list, "at")
	return str(at[3]).to_float() if at.size() > 3 else 0.0

## Which way the text goes from its point: (1, 0) is to the right.
static func _align(list: Array) -> Vector2:
	var justify := Sexpr.child(Sexpr.child(list, "effects"), "justify").map(func(j): return str(j))
	return Vector2(1 if "left" in justify else -1 if "right" in justify else 0, 1 if "top" in justify else -1 if "bottom" in justify else 0)

static func _color(list: Array, otherwise: Color) -> Color:
	if list.size() < 5: return otherwise
	var c := list.slice(1).map(func(v): return str(v).to_float())
	return Color(c[0] / 255, c[1] / 255, c[2] / 255, c[3]) if c[3] > 0 else otherwise

func _read_picture(list: Array) -> void:
	var bytes := Marshalls.base64_to_raw("".join(Sexpr.child(list, "data").slice(1).map(func(s): return str(s))))
	var image := Image.new()
	var failed := ERR_FILE_UNRECOGNIZED
	if bytes.size() > 4: failed = image.load_png_from_buffer(bytes) if bytes[0] == 0x89 else image.load_jpg_from_buffer(bytes) if bytes[0] == 0xff else ERR_FILE_UNRECOGNIZED
	if failed: return
	_picture = ImageTexture.create_from_image(image)
	_picture_size = Vector2(image.get_size()) * 25.4 / 300 * SymbolLibrary.MM * Sexpr.value(list, "scale", "1").to_float()

static func _text_box(t: Array) -> Rect2:
	var size := Palette.FONT.get_multiline_string_size(t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, t[2])
	var corner: Vector2 = (t[4] - Vector2.ONE) * size / 2
	var box := Rect2(corner, size)
	return Transform2D(-PI / 2 if t[3] else 0.0, t[1]) * box

func _draw() -> void:
	if selected: draw_rect(_area.grow(3), Color(0, 0.404, 0.753, 0.12))
	paint(self)

## Draws it on a CanvasItem, or for a file on a SheetPlot.
func paint(on: Object) -> void:
	if _picture: on.draw_texture_rect(_picture, Rect2(-_picture_size / 2, _picture_size), false)
	for s in _strokes:
		if s[3].a > 0 and s[0].size() > 2 and not Geometry2D.triangulate_polygon(s[0]).is_empty(): on.draw_colored_polygon(s[0], s[3])
		on.draw_polyline(s[0], s[1], s[2], true)
	for t in _texts:
		on.draw_set_transform(t[1], -PI / 2 if t[3] else 0.0)
		var size := Palette.FONT.get_multiline_string_size(t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, t[2])
		var corner: Vector2 = (t[4] - Vector2.ONE) * size / 2
		on.draw_multiline_string(Palette.FONT, corner + Vector2(0, Palette.FONT.get_ascent(t[2])), t[0], HORIZONTAL_ALIGNMENT_LEFT, -1, t[2], -1, t[5])
	on.draw_set_transform(Vector2.ZERO)

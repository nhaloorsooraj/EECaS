class_name FrameDesign
## The frame and the title block around a sheet, as KiCad's drawing sheet files (.kicad_wks) describe them. All in mm.
## Every item is kept as its list of the file, so nothing gets lost.

const SIMPLE := ""                 ## Sheet.frame: the small frame of drawing_sheet.tscn
const KICAD := "kicad"             ## the one of KiCad, or else Sheet.frame is the text of a file
const FILE := "res://drawing_sheet/kicad.kicad_wks"
const KINDS := { "line": "Line", "rect": "Box", "tbtext": "Text", "bitmap": "Picture", "polygon": "Shape" }
const CORNERS := { "ltcorner": "Top left", "rtcorner": "Top right", "lbcorner": "Bottom left", "rbcorner": "Bottom right" }
const INK := Color(0.518, 0, 0)
const TALL := 1.35                 # KiCad gives the height of a capital letter
const OLD := { "D": "${ISSUE_DATE}", "R": "${REVISION}", "K": "${KICAD_VERSION}", "Z": "${PAPER}", "S": "${#}", "N": "${##}", "F": "${FILENAME}", "L": "${LAYER}", "P": "${SHEETPATH}", "Y": "${COMPANY}", "T": "${TITLE}" }
## For the editor: what a text can show.
const VARIABLES := { "TITLE": "Title", "ISSUE_DATE": "Date", "REVISION": "Revision", "COMPANY": "Company", "PAPER": "Paper", "#": "Number of the sheet", "##": "How many sheets", "SHEETNAME": "Name of the sheet", "SHEETPATH": "Path of the sheet", "FILENAME": "Name of the file",
	"COMMENT1": "Comment 1", "COMMENT2": "Comment 2", "COMMENT3": "Comment 3", "COMMENT4": "Comment 4", "COMMENT5": "Comment 5", "COMMENT6": "Comment 6", "COMMENT7": "Comment 7", "COMMENT8": "Comment 8", "COMMENT9": "Comment 9" }

var list := []
static var _fonts := {}
static var _pictures := {}

## null if the text is not a drawing sheet.
static func open(text: String) -> FrameDesign:
	if text == KICAD: text = FileAccess.get_file_as_string(FILE)
	var found := Sexpr.parse(text)
	if not Sexpr.is_list(found, "kicad_wks") and not Sexpr.is_list(found, "page_layout"): return null
	var design := FrameDesign.new()
	design.list = found
	var old: bool = str(found[0]) == "page_layout"
	if old:
		found[0] = &"kicad_wks"
		found.insert(1, [&"version", 20210606])
	for item in design.items():
		if str(item[0]) == "tbtext": item[1] = _renew(str(item[1])) if old else str(item[1])
		for key in ["name", "comment"]: if Sexpr.child(item, key).size() > 1: Sexpr.child(item, key)[1] = str(Sexpr.child(item, key)[1])
	return design

static func _renew(text: String) -> String:
	var out := ""
	var i := 0
	while i < text.length():
		if text[i] != "%": out += text[i]
		else:
			i += 1
			var c := text[i] if i < text.length() else ""
			if c == "C":
				i += 1
				out += "${COMMENT%d}" % (int(text.substr(i, 1)) + 1)
			else: out += OLD.get(c, "%" if c == "%" else "")
		i += 1
	return out

func to_text() -> String: return Sexpr.write(list) + "\n"
func items() -> Array: return list.filter(func(i): return i is Array and KINDS.has(str(i[0])))
func setup() -> Array:
	var found := Sexpr.child(list, "setup")
	if found.is_empty():
		found = [&"setup", [&"textsize", 1.5, 1.5], [&"linewidth", 0.15], [&"textlinewidth", 0.15], [&"left_margin", 10], [&"right_margin", 10], [&"top_margin", 10], [&"bottom_margin", 10]]
		list.append(found)
	return found

# ---- Values by path: "font/size/1" is the first value of size in font ----
static func read(item: Array, path: String, otherwise: Variant = "") -> Variant:
	var keys := path.split("/")
	for k in keys.slice(0, -1): item = Sexpr.child(item, k)
	var at := int(keys[-1])
	return str(item[at]) if at < item.size() and not item[at] is Array else otherwise
static func number(item: Array, path: String, otherwise := 0.0) -> float: return str(read(item, path, otherwise)).to_float()

static func change(item: Array, path: String, value: Variant) -> void:
	var keys := path.split("/")
	for k in keys.slice(0, -1):
		if Sexpr.child(item, k).is_empty(): item.append([StringName(k)])
		item = Sexpr.child(item, k)
	var at := int(keys[-1])
	while item.size() <= at: item.append(0)
	item[at] = value
static func remove(item: Array, key: String) -> void: item.assign(item.filter(func(i): return not Sexpr.is_list(i, key)))
static func set_flag(item: Array, key: String, flag: String, on: bool) -> void:
	if Sexpr.child(item, key).is_empty(): item.append([StringName(key)])
	var inside := Sexpr.child(item, key)
	inside.assign(inside.filter(func(w): return w is Array or str(w) != flag) + ([StringName(flag)] if on else []))
	if inside.size() == 1: remove(item, key)

# ---- Places ----
static func corner(item: Array, key: String) -> String:
	var at := Sexpr.child(item, key)
	return str(at[3]) if at.size() > 3 else "rbcorner"
static func signs(name: String) -> Vector2: return Vector2(-1 if name[0] == "r" else 1, -1 if name[1] == "b" else 1)

## The part of the paper inside the margins.
func inside(paper: Vector2) -> Rect2:
	var s := setup()
	var at := Vector2(number(s, "left_margin/1", 10), number(s, "top_margin/1", 10))
	return Rect2(at, paper - at - Vector2(number(s, "right_margin/1", 10), number(s, "bottom_margin/1", 10)))

static func base(area: Rect2, name: String) -> Vector2: return Vector2(area.end.x if name[0] == "r" else area.position.x, area.end.y if name[1] == "b" else area.position.y)

static func place(item: Array, key: String, area: Rect2, turn := 0) -> Vector2:
	var name := corner(item, key)
	return base(area, name) + (Vector2(number(item, key + "/1"), number(item, key + "/2")) + Vector2(number(item, "incrx/1"), number(item, "incry/1")) * turn) * signs(name)

static func put(item: Array, key: String, area: Rect2, at: Vector2) -> void:
	var from := ((at - base(area, corner(item, key))) * signs(corner(item, key))).snappedf(0.001)
	change(item, key + "/1", from.x)
	change(item, key + "/2", from.y)
static func has_end(item: Array) -> bool: return str(item[0]) in ["line", "rect"]
static func start_key(item: Array) -> String: return "start" if has_end(item) else "pos"

# ---- What is drawn ----
## { item, kind: "path", pts, width, color, fill } or { "text", text, at, size, turn, align, bold, italic, color, longest } or { "picture", texture, at, size }
func marks(paper: Vector2, facts: Dictionary, first_page: bool) -> Array:
	var out := []
	var area := inside(paper)
	var s := setup()
	var thin := number(s, "linewidth/1", 0.15)
	for item in items():
		var pages: String = read(item, "option/1")
		if pages == "page1only" and not first_page or pages == "notonpage1" and first_page: continue
		var wide := number(item, "linewidth/1")
		if wide == 0: wide = thin
		var limit := area.expand(place(item, start_key(item), area))
		if has_end(item): limit = limit.expand(place(item, "end", area))
		limit = limit.grow(0.0001)
		for turn in clampi(int(number(item, "repeat/1", 1)), 1, 1000):
			var a := place(item, start_key(item), area, turn)
			var b := place(item, "end", area, turn) if has_end(item) else a
			if turn and not (limit.has_point(a) and limit.has_point(b)): continue
			match str(item[0]):
				"line": out.append({ "item": item, "kind": "path", "pts": PackedVector2Array([a, b]), "width": wide, "color": INK, "fill": false })
				"rect": out.append({ "item": item, "kind": "path", "pts": PackedVector2Array([a, Vector2(b.x, a.y), b, Vector2(a.x, b.y), a]), "width": wide, "color": INK, "fill": false })
				"polygon":
					var to := Transform2D(-deg_to_rad(number(item, "rotate/1")), a)
					for ring in Sexpr.children(item, "pts"): out.append({ "item": item, "kind": "path", "pts": to * PackedVector2Array(ring.slice(1).map(func(p): return Sexpr.vec(p))), "width": number(item, "linewidth/1"), "color": INK, "fill": true })
				"bitmap":
					var picture := texture(item)
					if picture: out.append({ "item": item, "kind": "picture", "texture": picture, "at": a, "size": picture.get_size() * 25.4 / 300 * number(item, "scale/1", 1) })
				"tbtext": out.append(_text(item, a, turn, facts, Vector2(number(s, "textsize/1", 1.5), number(s, "textsize/2", 1.5))))
	return out

func _text(item: Array, at: Vector2, turn: int, facts: Dictionary, normal: Vector2) -> Dictionary:
	var font := Sexpr.child(item, "font")
	var size := Vector2(number(font, "size/1", normal.x), number(font, "size/2", normal.y))
	var words := Sexpr.child(item, "justify").map(func(j): return str(j))
	var align := Vector2(-1 if "right" in words else 0 if "center" in words else 1, 1 if "top" in words else -1 if "bottom" in words else 0)
	var text: String = item[1] if turn == 0 else next_label(item[1], turn * int(number(item, "incrlabel/1", 1)))
	var color := Sexpr.child(font, "color")
	return { "item": item, "kind": "text", "text": fill_in(text, facts), "at": at, "size": size if size.x * size.y != 0 else normal, "turn": number(item, "rotate/1"), "align": align, "bold": Sexpr.has_flag(font, "bold"), "italic": Sexpr.has_flag(font, "italic"),
		"color": Color(number(color, "1") / 255, number(color, "2") / 255, number(color, "3") / 255, number(color, "4", 1)) if color.size() > 3 and number(color, "4", 1) > 0 else INK, "longest": Vector2(number(item, "maxlen/1"), number(item, "maxheight/1")) }

## 9 is followed by 10, and Z by AA.
static func next_label(text: String, by: int) -> String:
	var found := RegEx.create_from_string("^(.*?)(\\d+|[A-Za-z])([^A-Za-z\\d]*)$").search(text)
	if not found: return text
	var part := found.get_string(2)
	if part[0].is_valid_int(): part = str(maxi(int(part) + by, 0)).pad_zeros(part.length())
	else:
		var first := 65 if part == part.to_upper() else 97
		var n := part.unicode_at(0) - first + by
		part = ""
		while n >= 0:
			part = String.chr(first + n % 26) + part
			n = n / 26 - 1
	return found.get_string(1) + part + found.get_string(3)

static func fill_in(text: String, facts: Dictionary) -> String:
	for depth in 2:       # a title may have a variable too
		var out := ""
		var from := 0
		for m in RegEx.create_from_string("\\$\\{([^}]*)\\}").search_all(text):
			out += text.substr(from, m.get_start() - from) + str(facts.get(m.get_string(1), m.get_string()))
			from = m.get_end()
		text = out + text.substr(from)
	return text.replace("\\n", "\n")

## What the variables say on this sheet.
static func facts(sheet: Sheet, page: int) -> Dictionary:
	var block := TitleBlock.read(sheet, page)
	var paper: String = TitleBlock.paper(sheet, page)[0]
	var name: String = sheet.pages[page]
	var file: String = str(sheet.info(page).get("file", ""))
	var out := block_facts(block, paper).merged({ "#": page + 1, "##": sheet.pages.size(), "SHEETNAME": name, "SHEETPATH": "/" if page == 0 else "/%s/" % name,
		"FILENAME": file.get_file(), "LAYER": "" })
	return sheet.variables.merged(out, true)

static func block_facts(block: Dictionary, paper: String) -> Dictionary:
	var out := { "TITLE": block.title, "ISSUE_DATE": block.date, "REVISION": block.rev, "COMPANY": block.company, "PAPER": paper, "KICAD_VERSION": "EECaS" }
	for n in range(1, 10): out["COMMENT%d" % n] = block["comment%d" % n]
	return out

static func texture(item: Array) -> Texture2D:
	var data := Sexpr.child(item, "pngdata")
	var lines := Sexpr.children(data, "data").map(func(d): return "".join(d.slice(1).map(func(w): return str(w)))) if data else [Sexpr.child(item, "data").slice(1).map(func(w): return str(w)).reduce(func(a, b): return a + b, "")]
	var text := "".join(lines).replace(" ", "")
	if not _pictures.has(text):
		var bytes := text.hex_decode() if text.begins_with("8950") else Marshalls.base64_to_raw(text)
		var image := Image.new()
		_pictures[text] = ImageTexture.create_from_image(image) if bytes.size() > 8 and (image.load_png_from_buffer(bytes) if bytes[0] == 0x89 else image.load_jpg_from_buffer(bytes)) == OK else null
	return _pictures[text]

static func font_of(mark: Dictionary) -> Font:
	if not mark.bold and not mark.italic: return Palette.FONT
	var key := [mark.bold, mark.italic]
	if not _fonts.has(key):
		var font := FontVariation.new()
		font.base_font = Palette.FONT
		font.variation_embolden = 0.6 if mark.bold else 0.0
		if mark.italic: font.variation_transform = Transform2D(Vector2(1, 0.2), Vector2(0, 1), Vector2.ZERO)
		_fonts[key] = font
	return _fonts[key]

## Size of a text at 100 units, and what makes it as large as it should be, in mm.
static func _measure(mark: Dictionary) -> Array:
	var size: Vector2 = font_of(mark).get_multiline_string_size(mark.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100)
	var by: Vector2 = mark.size * TALL / 100
	if mark.longest.x > 0 and size.x * by.x > mark.longest.x: by.x = mark.longest.x / size.x
	if mark.longest.y > 0 and size.y * by.y > mark.longest.y: by.y = mark.longest.y / size.y
	return [size, by]

## Around a mark, in mm.
static func outline(mark: Dictionary) -> PackedVector2Array:
	if mark.kind == "path": return mark.pts
	if mark.kind == "picture": return PcbBoard.closed(PcbBoard.corners(Rect2(mark.at - mark.size / 2, mark.size)))
	var m := _measure(mark)
	var size: Vector2 = m[0] * m[1]
	return Transform2D(-deg_to_rad(mark.turn), mark.at) * PcbBoard.closed(PcbBoard.corners(Rect2((mark.align - Vector2.ONE) * size / 2, size)))

## On a CanvasItem or a SheetPlot. `scale` is units per mm.
static func paint(on: Object, all: Array, origin: Vector2, scale: float) -> void:
	for mark in all:
		match mark.kind:
			"path":
				var pts := PackedVector2Array(Array(mark.pts).map(func(p): return origin + p * scale))
				if mark.fill and not Geometry2D.triangulate_polygon(pts).is_empty(): on.draw_colored_polygon(pts, mark.color)
				elif pts.size() > 1 and pts[0] != pts[1]: on.draw_polyline(pts, mark.color, maxf(mark.width * scale, 1), true)
			"picture": on.draw_texture_rect(mark.texture, Rect2(origin + (mark.at - mark.size / 2) * scale, mark.size * scale), false)
			"text":
				var m := _measure(mark)
				var height := clampi(roundi(m[1].y * 100 * scale), 3, 300)      # the letters are sharp in this size
				var corner_at: Vector2 = (mark.align - Vector2.ONE) * m[0] / 2
				on.draw_set_transform_matrix(Transform2D(-deg_to_rad(mark.turn), origin + mark.at * scale) * Transform2D(0, m[1] * scale * 100 / height, 0, Vector2.ZERO))
				var font := font_of(mark)
				on.draw_multiline_string(font, corner_at * height / 100 + Vector2(0, font.get_ascent(height)), mark.text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, -1, mark.color)
				on.draw_set_transform_matrix(Transform2D.IDENTITY)

# ---- The project file of KiCad ----
const EMBEDDED := "kicad-embed://"

## Text of the drawing sheet that a KiCad project uses. `inner`: the files inside its schematic, as the text of that list.
static func of_project(project: Dictionary, folder: String, inner: PackedStringArray) -> String:
	var schematic: Variant = project.get("schematic")
	var file := str(schematic.get("page_layout_descr_file", "")) if schematic is Dictionary else ""
	var text := ""
	if file.begins_with(EMBEDDED):
		for part in inner: for f in Sexpr.children(Sexpr.parse(part), "file"):
			if part.begins_with("(embedded_files") and Sexpr.value(f, "name") == file.trim_prefix(EMBEDDED):
				var packed := Marshalls.base64_to_raw("".join(Sexpr.child(f, "data").slice(1).map(func(w): return str(w))).replace("|", ""))
				text = packed.decompress(1 << 24, FileAccess.COMPRESSION_ZSTD).get_string_from_utf8()
	elif file:
		file = file.replace("${KIPRJMOD}", folder)
		if file.is_relative_path(): file = folder.path_join(file)
		if FileAccess.file_exists(file): text = FileAccess.get_file_as_string(file)
	return text if text and open(text) else KICAD

## Notes the frame of the sheet in the project file. Returns what went wrong, or "".
static func to_project(sheet: Sheet, project: Dictionary, base: String) -> String:
	var now := of_project(project, base.get_base_dir(), sheet.info(0).get("extra", PackedStringArray()))
	if now == sheet.frame or now == KICAD and sheet.frame == SIMPLE: return ""
	var name := ""
	if sheet.frame not in [SIMPLE, KICAD]:
		name = base.get_file() + ".kicad_wks"
		var file := FileAccess.open(base + ".kicad_wks", FileAccess.WRITE)
		if not file or not file.store_string(sheet.frame): return "%s cannot be written" % name
	for part in ["schematic", "pcbnew"]: project.get_or_add(part, {}).page_layout_descr_file = name
	return ""

class_name SheetPlot
## One sheet as lines, areas, letters and pictures, for PDF and SVG files. It has the drawing functions of a CanvasItem that
## parts, pins, labels and notes use, so what is drawn on the screen is what is printed.

const MM := SymbolLibrary.MM
const FLAT := 100          # size of the letters whose outlines are read

## { kind: "path", pts, stroke, width, fill }, { kind: "text", text, place, size, color, glyphs: [[key, Transform2D]] } or { kind: "image", image, place }
var marks := []
var size := Vector2.ZERO        ## of the sheet, in units of the drawing
var title := ""

static var glyphs := {}         ## key -> outline, as [["M", p], ["L", p], ["C", a, b, p]], for a letter of the size 1

var _place := Transform2D.IDENTITY       # of the item that is drawn
var _local := Transform2D.IDENTITY       # what it set itself

static func pages(sheet: Sheet, frame: Node2D) -> Array: return range(sheet.pages.size()).map(func(i): return SheetPlot.new().read(sheet, i, frame))

## `frame`: the drawing sheet, with its copy for each page.
func read(sheet: Sheet, page: int, frame: Node2D) -> SheetPlot:
	if sheet.dirty: sheet.trace_nets()
	var area := sheet.page_area(page)
	var to_page := Transform2D(0, -area.position)
	size = area.size
	title = sheet.pages[page]
	if frame.designs: FrameDesign.paint(self, frame.designs[page], Vector2.ZERO, MM)
	else: _own_frame(page, frame, to_page)
	for item in sheet.items_on(page):
		_place = to_page
		if item is Wire:
			draw_polyline(item.points, _ink(item.default_color), item.width)
			if item is Bus and item.members:
				_place = to_page * item.get_node("Name").get_transform()
				_control(item.get_node("Name"))
			continue
		_place = to_page * item.transform
		if item is Note: item.paint(self)
		elif item is PartNode: _part(item)
		elif item is Junction: _dot(Vector2.ZERO)
	_place = to_page
	_local = Transform2D.IDENTITY
	for at in sheet._junctions: if sheet.page_of(at) == page: _dot(Vector2(at))
	return self

func _own_frame(page: int, frame: Node2D, to_page: Transform2D) -> void:
	var copies := frame.get_children().filter(func(c): return c.has_meta("copy"))
	var own_frame: Node2D = frame if page == 0 else copies[page - 1]
	for n in own_frame.get_children(): if n is Control:
		_place = to_page * Transform2D(0, own_frame.position if page else Vector2.ZERO) * n.get_transform()
		_control(n)

func _dot(at: Vector2) -> void: draw_circle(at, 4, Palette.IDLE)

## The highlight and the voltages of the playground are not printed.
static func _ink(color: Color) -> Color: return Palette.IDLE if color in [Palette.HIGH, Palette.LOW, Palette.SHORTED] else color

func _part(part: PartNode) -> void:
	var place := _place
	if part is SheetLabel or part is SheetBlock: part.paint(self)
	else:
		for shape in PartArt.from_drawing(part.get_node("Symbol")): _shape(shape, part)
		for art in part.find_children("*", "PartArt", true, false):
			_place = place * part.get_node("Symbol").transform * art.transform
			art.paint(self)
	for pin: Pin in part.pins.values():
		if not pin.visible: continue
		_place = place * pin.get_parent().transform * pin.transform
		_local = Transform2D.IDENTITY
		pin.paint(self)
	for n in ["Reference", "Value"]:
		var label: Label = part.get_node(n)
		if not label.visible or label.text == "": continue
		_place = place * label.get_transform()
		_local = Transform2D.IDENTITY
		_control(label)
	_local = Transform2D.IDENTITY

func _shape(shape: Dictionary, part: PartNode) -> void:
	_local = Transform2D.IDENTITY
	if shape.kind == "line":
		_add([shape.points], shape.color, shape.width, shape.fill)
	elif shape.kind == "box": _add([PcbBoard.closed(PcbBoard.corners(shape.rect))], shape.color, shape.width, shape.fill)
	else: PartArt.write(self, part, shape.rect, shape.text, shape.color)

func _control(node: Control) -> void:
	_local = Transform2D.IDENTITY
	if node is Panel:
		var style := node.get_theme_stylebox("panel") as StyleBoxFlat
		_add([PcbBoard.closed(PcbBoard.corners(Rect2(Vector2.ZERO, node.size)))], style.border_color, 1, Color.TRANSPARENT)
	elif node is Label and node.text:
		var font: Font = node.get_theme_font("font")
		var height: int = node.get_theme_font_size("font_size")
		var width := font.get_string_size(node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, height).x
		var spare: float = node.size.x - width
		draw_string(font, Vector2([0.0, spare / 2, spare, 0.0][node.horizontal_alignment], (node.size.y - font.get_height(height)) / 2 + font.get_ascent(height)), node.text, HORIZONTAL_ALIGNMENT_LEFT, -1, height, node.get_theme_color("font_color"))

# ---- The functions of a CanvasItem ----
func _add(lines: Array, stroke: Color, width: float, fill := Color.TRANSPARENT) -> void:
	var to := _place * _local
	marks.append({ "kind": "path", "pts": lines.map(func(l): return to * PackedVector2Array(l)), "stroke": stroke if width > 0 else Color.TRANSPARENT, "width": width, "fill": fill })

func draw_line(a: Vector2, b: Vector2, color: Color, width := 1.0, _smooth := false) -> void: _add([[a, b]], color, width)
func draw_polyline(points: PackedVector2Array, color: Color, width := 1.0, _smooth := false) -> void: _add([points], color, width)
func draw_colored_polygon(points: PackedVector2Array, color: Color) -> void: _add([points], color, 0, color)
func draw_set_transform(at: Vector2, turn := 0.0, scale := Vector2.ONE) -> void: _local = Transform2D(turn, scale, 0, at)
func draw_set_transform_matrix(to: Transform2D) -> void: _local = to

func draw_rect(rect: Rect2, color: Color, filled := true, width := 1.0, _smooth := false) -> void:
	_add([PcbBoard.closed(PcbBoard.corners(rect))], color, 0.0 if filled else width, color if filled else Color.TRANSPARENT)

func draw_circle(at: Vector2, radius: float, color: Color, _filled := true, _width := -1.0, _smooth := false) -> void: _add([_ring(at, radius, 0, TAU)], color, 0, color)
func draw_arc(at: Vector2, radius: float, from: float, to: float, _count: int, color: Color, width := 1.0, _smooth := false) -> void: _add([_ring(at, radius, from, to)], color, width)
static func _ring(at: Vector2, radius: float, from: float, to: float) -> PackedVector2Array:
	return PackedVector2Array(range(49).map(func(i): return at + Vector2.from_angle(lerpf(from, to, i / 48.0)) * radius))

func draw_texture_rect(texture: Texture2D, rect: Rect2, _tile: bool) -> void:
	marks.append({ "kind": "image", "image": texture.get_image(), "place": _place * _local * Transform2D(Vector2(rect.size.x, 0), Vector2(0, rect.size.y), rect.position) })

func draw_multiline_string(font: Font, at: Vector2, text: String, align := 0, _width := -1.0, height := 16, _lines := -1, color := Color.BLACK) -> void:
	for line in text.split("\n"):
		draw_string(font, at, line, align, -1, height, color)
		at.y += font.get_height(height)

func draw_string(font: Font, at: Vector2, text: String, _align := 0, _width := -1.0, height := 16, color := Color.BLACK) -> void:
	if text.strip_edges() == "": return
	var server := TextServerManager.get_primary_interface()
	var line := TextLine.new()
	line.add_string(text, font, height)
	var out := []
	var x := 0.0
	for g in server.shaped_text_get_glyphs(line.get_rid()):
		if g.font_rid.is_valid():
			var key := "g%d_%d" % [g.font_rid.get_id(), g.index]
			if not glyphs.has(key): glyphs[key] = _outline(server.font_get_glyph_contours(g.font_rid, FLAT, g.index))
			if glyphs[key]: out.append([key, _place * _local * Transform2D(Vector2(height, 0), Vector2(0, height), at + Vector2(x, 0) + g.offset)])
		x += g.advance
	marks.append({ "kind": "text", "text": text, "place": _place * _local * Transform2D(0, at), "size": height, "color": color, "glyphs": out })

## The points of a letter: on its outline, or pulling it as FreeType describes it.
static func _outline(found: Dictionary) -> Array:
	var out := []
	var start := 0
	for end: int in found.get("contours", []):
		var pts := range(start, end + 1).map(func(i): return found.points[i])
		start = end + 1
		if pts.size() < 2: continue
		var at := func(p: Vector3) -> Vector2: return Vector2(p.x, p.y) / FLAT
		var is_on := func(p: Vector3) -> bool: return int(p.z) == TextServer.CONTOUR_CURVE_TAG_ON
		var is_cubic := func(p: Vector3) -> bool: return int(p.z) == TextServer.CONTOUR_CURVE_TAG_OFF_CUBIC
		var first := pts.find_custom(is_on)
		var from: Vector2
		if first >= 0:
			from = at.call(pts[first])
			pts = pts.slice(first + 1) + pts.slice(0, first + 1)
		else:         # only pulling points: it starts between two
			from = (at.call(pts[-1]) + at.call(pts[0])) / 2
			pts.append(Vector3(from.x * FLAT, from.y * FLAT, TextServer.CONTOUR_CURVE_TAG_ON))
		out.append(["M", from])
		var i := 0
		while i < pts.size():
			var p: Vector2 = at.call(pts[i])
			if is_on.call(pts[i]): out.append(["L", p])
			elif is_cubic.call(pts[i]) and i + 2 < pts.size():
				out.append(["C", p, at.call(pts[i + 1]), at.call(pts[i + 2])])
				i += 2
			else:
				var to: Vector2 = at.call(pts[i + 1]) if i + 1 < pts.size() else p
				if i + 1 < pts.size():
					if is_on.call(pts[i + 1]): i += 1
					else: to = (p + to) / 2
				out.append(["C", from + (p - from) * 2 / 3, to + (p - to) * 2 / 3, to])
			from = out[-1][-1]
			i += 1
	return out

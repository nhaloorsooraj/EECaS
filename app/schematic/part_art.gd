@tool
class_name PartArt
extends Node2D
## Draws the shapes of a CustomPart, and the things its behavior moves: screen, shaft, lamp, readout, buttons.
##
## A shape is a dictionary: { kind, rect, color, fill, width, text }. A line has `points` instead of a rect.

const SHAPES := ["box", "circle", "line", "text"]
const LIVE := ["screen", "shaft", "lamp", "readout", "button"]

static func bounds(shape: Dictionary) -> Rect2:
	if shape.kind != "line": return shape.rect
	var area := Rect2(shape.points[0], Vector2.ZERO)
	for p in shape.points: area = area.expand(p)
	return area

## Shapes from a symbol that was drawn with Godot nodes.
static func from_drawing(symbol: Node2D) -> Array:
	var out := []
	for node in symbol.find_children("*", "", true, false):
		if not node.visible: continue
		var shape := {}
		if node is Line2D or node is Polygon2D:
			var points: PackedVector2Array = node.points if node is Line2D else node.polygon
			var place := Transform2D.IDENTITY
			var up: Node = node
			while up != symbol:
				place = up.transform * place
				up = up.get_parent()
			points = place * points
			if node is Polygon2D or node.closed: points.append(points[0])
			shape = make("line", Rect2(), node.default_color if node is Line2D else Color(node.color, 0))
			shape.points = points
			if node is Line2D: shape.width = node.width
			else: shape.fill = node.color
		elif node is Panel:
			var style := node.get_theme_stylebox("panel") as StyleBoxFlat
			if not style: continue
			shape = make("box", Rect2(node.position, node.size), style.border_color if style.border_width_left else Color(style.bg_color, 0))
			shape.fill = style.bg_color
		elif node is Label and node.rotation == 0:
			shape = make("text", Rect2(node.position, node.size), node.get_theme_color("font_color"))
			shape.text = node.text.replace("\n", " ")
		if shape: out.append(shape)
	return out

static func moved(shape: Dictionary, by: Vector2) -> Dictionary:
	var out := shape.duplicate()
	if shape.kind == "line": out.points = Transform2D(0, by) * shape.points
	else: out.rect = Rect2(shape.rect.position + by, shape.rect.size)
	return out

## By quarter turns or mirrored.
static func turned(shape: Dictionary, t: Transform2D) -> Dictionary:
	var out := shape.duplicate()
	if shape.kind == "line": out.points = PackedVector2Array(Array(t * shape.points).map(func(p): return p.snappedf(0.01)))
	else:
		var r: Rect2 = (t * shape.rect).abs()
		if shape.kind == "text": r = Rect2(r.get_center() - shape.rect.size / 2, shape.rect.size)      # it stays level
		out.rect = Rect2(r.position.snappedf(0.01), r.size.snappedf(0.01))
	return out

static func make(kind: String, rect: Rect2, color := Palette.STROKE) -> Dictionary:
	var shape := { "kind": kind, "rect": rect, "color": color, "fill": Color.TRANSPARENT, "width": 1.6, "text": "" }
	if kind == "line":
		shape.erase("rect")
		shape.points = PackedVector2Array([rect.position, rect.end])
	if kind == "text": shape.text = "Text"
	if kind == "button": shape.text = "pressed"
	return shape

func _draw() -> void: paint(self)

## Draws it on a CanvasItem, or for a file on a SheetPlot.
func paint(on: Object) -> void:
	var part := get_parent().get_parent() as CustomPart
	if not part: return
	for shape: Dictionary in part.art:
		var color: Color = shape.color
		if shape.kind == "line":
			if shape.fill.a > 0 and shape.points.size() > 2 and not Geometry2D.triangulate_polygon(shape.points).is_empty():
				on.draw_colored_polygon(shape.points, shape.fill)
			on.draw_polyline(shape.points, color, shape.width, true)
			continue
		var rect: Rect2 = shape.rect
		var centre := rect.get_center()
		var radius := minf(rect.size.x, rect.size.y) / 2
		match shape.kind:
			"box":
				if shape.fill.a > 0: on.draw_rect(rect, shape.fill)
				on.draw_rect(rect, color, false, shape.width, true)
				if shape.text: _write_lines(on, rect, shape)
			"circle":
				if shape.fill.a > 0: on.draw_circle(centre, radius, shape.fill, true, -1, true)
				on.draw_arc(centre, radius, 0, TAU, 40, color, shape.width, true)
			"text": write(on, part, rect, shape.text, color)
			"screen":
				if part.has_screen() and not part.is_programmed(): continue       # the Screen node shows it
				on.draw_rect(rect.grow(2), Color("05070c"))
				if part.picture: on.draw_texture_rect(part.picture, rect, false)
			"shaft":
				on.draw_circle(centre, radius, Color("dcdcdc"), true, -1, true)
				on.draw_arc(centre, radius, 0, TAU, 40, color, 1.6, true)
				var arm := Vector2.UP.rotated(deg_to_rad(part.state.get("angle", 0.0))) * radius * 0.85
				on.draw_line(centre, centre + arm, color, 3.0, true)
				on.draw_circle(centre, radius * 0.16, color, true, -1, true)
			"lamp":
				if part.behaviour == "LED": continue       # the Light node shows it
				var bright := clampf(part.state.get("light", 0.0), 0, 1)
				var own: int = part.state.get("color", -1)
				var lit := Color.hex(own << 8 | 0xff) if own >= 0 else color
				if bright > 0.02: on.draw_circle(centre, radius * 1.5, Color(lit, 0.25 * bright), true, -1, true)
				on.draw_circle(centre, radius, Color(lit, 0.2 + 0.8 * bright), true, -1, true)
			"readout":
				on.draw_rect(rect, Color("05070c"))
				write(on, part, rect, part.state.get("text", ""), color)
			"button":
				on.draw_rect(rect, color.darkened(0.2) if part.is_held(shape.text) else color.darkened(0.5))
				on.draw_rect(rect, color, false, 1.2, true)
				write(on, part, rect, shape.text, Color.WHITE)

## The text of a box, folded to its width.
static func _write_lines(on: Object, rect: Rect2, shape: Dictionary) -> void:
	var size := int(shape.get("letters", 9))
	var room := rect.grow(-4)
	var high := Palette.FONT.get_multiline_string_size(shape.text, HORIZONTAL_ALIGNMENT_CENTER, room.size.x, size).y
	on.draw_multiline_string(Palette.FONT, Vector2(room.position.x, rect.get_center().y - high / 2 + Palette.FONT.get_ascent(size)), shape.text, HORIZONTAL_ALIGNMENT_CENTER, room.size.x, size, -1, shape.color)

## Text stays readable when the part is turned or mirrored.
static func write(on: Object, part: PartNode, rect: Rect2, text: String, color: Color) -> void:
	var size := int(clampf(rect.size.y * 0.75, 5, 60))
	var width := Palette.FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var back := part.orientation().affine_inverse()
	on.draw_set_transform_matrix(Transform2D(back.x.normalized(), back.y.normalized(), rect.get_center()))
	on.draw_string(Palette.FONT, Vector2(-width / 2, size * 0.36), text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
	on.draw_set_transform_matrix(Transform2D.IDENTITY)

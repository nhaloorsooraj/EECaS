class_name FootprintView
extends Control
## Shows one footprint: copper, holes and drawing.

const COPPER := Color("c83434")
const THROUGH := Color("e0b030")
const SILK := Color("505050")

var footprint := {}: 
	set(v):
		footprint = v
		queue_redraw()

func show_named(title: String) -> void: footprint = Footprints.make(title) if title else {}

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color.WHITE)
	if footprint.is_empty(): return
	var lines := []
	for line in footprint.silk: lines.append([PcbBoard.points(line), 0.12, false])
	for d in footprint.get("art", []): if d.layer in ["F.SilkS", "F.Fab", "F.CrtYd"] and not d.has("text"): PcbArt.add(lines, d)
	var area := Rect2()
	for p in footprint.pads:
		var reach := Vector2.ONE * PcbBoard.vec(p.size).length() / 2
		var box := Rect2(PcbBoard.vec(p.at) - reach, reach * 2)
		area = area.merge(box) if area.has_area() else box
	for l in lines: for p in l[0]: area = area.expand(p) if area.has_area() else Rect2(p, Vector2.ONE * 0.01)
	if not area.has_area(): return
	var zoom := minf(minf((size.x - 16) / area.size.x, (size.y - 16) / area.size.y), 24)
	var origin := size / 2 - area.get_center() * zoom
	for p in footprint.pads: _draw_pad(p, Transform2D(-deg_to_rad(p.get("angle", 0.0)), origin + PcbBoard.vec(p.at) * zoom), zoom)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	for l in lines:
		var points: PackedVector2Array = Transform2D(0, Vector2.ONE * zoom, 0, origin) * PackedVector2Array(l[0])
		if points.size() > 1: draw_polyline(points, SILK, maxf(l[1] * zoom, 1), true)

func _draw_pad(p: Dictionary, place: Transform2D, zoom: float) -> void:
	var half := PcbBoard.vec(p.size) / 2 * zoom
	var color := THROUGH if p.get("drill", 0) else COPPER
	draw_set_transform_matrix(place)
	if p.shape in ["circle", "oval"]:
		var r := minf(half.x, half.y)
		var along := half - Vector2(r, r)
		if along == Vector2.ZERO: draw_circle(Vector2.ZERO, r, color, true, -1, true)
		else:
			draw_line(-along, along, color, r * 2)
			for end in [-along, along]: draw_circle(end, r, color, true, -1, true)
	else: draw_rect(Rect2(-half, half * 2), color)
	if p.get("drill", 0): draw_circle(Vector2.ZERO, (p.drill if not p.drill is Array else minf(p.drill[0], p.drill[1])) / 2.0 * zoom, Color.WHITE, true, -1, true)
	var number := str(p.number)
	if number and minf(half.x, half.y) > 6:
		draw_set_transform_matrix(Transform2D(0, place.origin))
		draw_string(Palette.FONT, Vector2(-20, 4), number, HORIZONTAL_ALIGNMENT_CENTER, 40, 10, Color.BLACK if p.get("drill", 0) else Color.WHITE)

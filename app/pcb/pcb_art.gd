class_name PcbArt
## Lines, shapes and texts on the layers without copper, and graphics on copper.
##
## A drawing is { layer, shape, p, width, fill }: a layer by its name, "line", "rect", "circle" (middle and a point on it), "arc" (start, a point
## between, end), "poly" or "curve" (Bezier), and its points as [x, y]. A text is { layer, shape: "text", text, p, size, pen, angle, align, mirror, italic, upright }.
## A "text_box" has two corners and a text, a "table" two corners for each of its cells, and for a "dimension" see Dimension.
## A "barcode" is described in Barcode.
## In a footprint they are as seen from the front.

const PIXEL := 25.4 / 300    ## mm of a picture at scale 1, as in KiCad
const CIRCLE := 48           ## corners of a circle

## The points of the line around a drawing.
static func path(d: Dictionary) -> PackedVector2Array:
	var p := PcbBoard.points(d.p)
	match d.shape:
		"rect": return PcbBoard.closed(PcbBoard.corners(Rect2(p[0], p[1] - p[0]).abs()))
		"circle":
			var r := p[0].distance_to(p[1])
			return PackedVector2Array(range(CIRCLE + 1).map(func(i): return p[0] + Vector2.from_angle(TAU * i / CIRCLE) * r))
		"arc": return PackedVector2Array(SymbolLibrary._arc(p[0], p[1], p[2]))
		"curve": return PackedVector2Array(range(25).map(func(i): return p[0].bezier_interpolate(p[1], p[2], p[3], i / 24.0)))
		"poly": return PcbBoard.closed(p)
	return p

## Adds [points, width, is filled] of a drawing to `out`, put at `t`. `turned` is the angle of the part it belongs to.
static func add(out: Array, d: Dictionary, t := Transform2D.IDENTITY, turned := 0.0, names := {}) -> void:
	if d.shape in ["image", "point"]: return      # for the eye only
	if d.shape == "barcode":
		var own := t * Barcode.place(d)
		for area in Barcode.areas(d): out.append([own * PcbBoard.closed(PcbBoard.corners(area)), 0.0, true])
		if d.shown: add(out, Barcode.words(d), own)
		return
	if d.shape in ["text_box", "table", "dimension"]:
		for piece in pieces(d): add(out, piece, t, turned, names)
		return
	if d.shape != "text":
		out.append([t * path(d), d.width, bool(d.get("fill", false)) and d.shape not in ["line", "arc"]])
		return
	var angle: float = d.angle
	if d.get("upright", false):      # a text of a part is never upside down
		var seen := wrapf(angle * (-1 if t.determinant() < 0 else 1) + turned, -180, 180)
		if seen > 90.01 or seen <= -89.99: angle += 180
	var place := t * Transform2D(deg_to_rad(-angle), PcbBoard.vec(d.p[0])) * (Transform2D.FLIP_X if d.get("mirror", false) else Transform2D.IDENTITY)
	var text: String = d.text
	for key in names: text = text.replace("${%s}" % key, names[key])
	for line in StrokeFont.lines(text, PcbBoard.vec(d.size), PcbBoard.vec(d.get("align", [0, 0])), d.get("italic", false)): out.append([place * line, d.pen, false])

## What is made of lines and texts, as those.
static func pieces(d: Dictionary) -> Array:
	match d.shape:
		"dimension": return Dimension.pieces(d)
		"text_box": return ([{ "shape": "rect", "p": d.p, "width": d.width }] if d.border else []) + [_boxed(d, d.text, PcbBoard.vec(d.p[0]), PcbBoard.vec(d.p[1]))]
		"table": return _table(d)
	return [d]

## The text of a box or cell, with new lines where it is too wide.
static func _boxed(d: Dictionary, text: String, from: Vector2, to: Vector2) -> Dictionary:
	var area := Rect2(from, to - from).abs()
	var align: Array = d.align.duplicate()
	if d.mirror: align[0] = -align[0]      # seen from behind, left is right
	var turn := Transform2D(deg_to_rad(-d.angle), area.get_center())
	var half: Vector2 = ((area.size if absf(cos(deg_to_rad(d.angle))) > 0.7 else Vector2(area.size.y, area.size.x)) / 2)
	var room := Rect2(-half + Vector2(d.margins[0], d.margins[1]), 2 * half - Vector2(d.margins[0] + d.margins[2], d.margins[1] + d.margins[3]))
	var at := Vector2([room.position.x, room.get_center().x, room.end.x][align[0] + 1], [room.position.y, room.get_center().y, room.end.y][align[1] + 1])
	return { "shape": "text", "text": fold(text, room.size.x / d.size[0]), "p": [PcbBoard.arr(turn * at)], "size": d.size, "pen": d.pen, "angle": d.angle, "align": d.align, "mirror": d.mirror, "italic": d.get("italic", false) }

## `width` is in letters of size 1.
static func fold(text: String, width: float) -> String:
	var out := PackedStringArray()
	for row in text.split("\n"):
		var line := ""
		for word in row.split(" "):
			var longer := line + " " + word if line else word
			if line and StrokeFont.width(longer) > width:
				out.append(line)
				line = word
			else: line = longer
		out.append(line)
	return "\n".join(out)

## `lines`: around the table, below its first row, between rows, between columns.
static func _table(d: Dictionary) -> Array:
	var out := []
	var all := Rect2(PcbBoard.vec(d.p[0]), Vector2.ZERO)
	for p in d.p: all = all.expand(PcbBoard.vec(p))
	for k in d.cells.size():
		if d.has("spans") and 0 in d.spans[k]: continue      # another cell lies over it
		var area := Rect2(PcbBoard.vec(d.p[2 * k]), Vector2.ZERO).expand(PcbBoard.vec(d.p[2 * k + 1]))
		if d.cells[k]: out.append(_boxed(d, d.cells[k], area.position, area.end))
		if d.lines[3] and area.end.x < all.end.x - 0.001: out.append({ "shape": "line", "p": [[area.end.x, area.position.y], [area.end.x, area.end.y]], "width": d.width })
		if (d.lines[2] or d.lines[1] and k < d.columns) and area.end.y < all.end.y - 0.001: out.append({ "shape": "line", "p": [[area.position.x, area.end.y], [area.end.x, area.end.y]], "width": d.width })
	if d.lines[0]: out.append({ "shape": "rect", "p": [PcbBoard.arr(all.position), PcbBoard.arr(all.end)], "width": d.width })
	return out

# ---- Changing one ----
static var _textures := {}
static func texture(d: Dictionary) -> Texture2D:
	var key: int = d.data.hash()
	if not _textures.has(key):
		var image := Image.new()
		var bytes := Marshalls.base64_to_raw(d.data)
		var failed: int = ERR_INVALID_DATA
		if bytes.size() > 4: failed = image.load_png_from_buffer(bytes) if bytes[0] == 0x89 else image.load_jpg_from_buffer(bytes) if bytes[0] == 0xff else image.load_bmp_from_buffer(bytes)
		_textures[key] = null if failed else ImageTexture.create_from_image(image)
	return _textures[key]

static func bounds(d: Dictionary) -> Rect2:
	if d.shape == "image":
		var picture := texture(d)
		var half: Vector2 = (picture.get_size() if picture else Vector2(50, 50)) * PIXEL * d.scale / 2
		return Rect2(PcbBoard.vec(d.p[0]) - half, half * 2)
	if d.shape == "point": return Rect2(PcbBoard.vec(d.p[0]), Vector2.ZERO).grow(d.size / 2)
	var out := []
	add(out, d)
	var area := Rect2(PcbBoard.vec(d.p[0]), Vector2.ZERO)
	for line in out: for p in line[0]: area = area.expand(p)
	return area

## The middle of its points, which stays where it is when they are turned.
static func middle(d: Dictionary) -> Vector2:
	return d.p.reduce(func(r, p): return r.expand(PcbBoard.vec(p)), Rect2(PcbBoard.vec(d.p[0]), Vector2.ZERO)).get_center()

## Whether a point is on its lines. A text counts as a whole.
static func is_hit(d: Dictionary, at: Vector2, reach: float) -> bool:
	if not bounds(d).grow(reach + d.get("width", 0.0) / 2).has_point(at): return false
	if d.shape in ["text", "text_box", "table", "image", "barcode", "point"]: return true
	var out := []
	add(out, d)
	for line in out:
		for i in line[0].size() - 1: if Geometry2D.get_closest_point_to_segment(at, line[0][i], line[0][i + 1]).distance_to(at) <= reach + line[1] / 2: return true
	return false

static func is_inside(d: Dictionary, at: Vector2) -> bool: return d.get("fill", false) and d.shape in ["rect", "circle", "poly", "curve"] and Geometry2D.is_point_in_polygon(at, path(d))

## Turns it by a quarter around a point. `left` is against the clock.
static func turn(d: Dictionary, around: Vector2, left: bool) -> void:
	var t := Transform2D(0, around) * Transform2D(-PI / 2 if left else PI / 2, Vector2.ZERO) * Transform2D(0, -around)
	d.p = d.p.map(func(p): return PcbBoard.arr(t * PcbBoard.vec(p)))
	if d.has("angle"): d.angle = fposmod(d.angle + (90 if left else -90), 360)
	if d.get("kind") == "orthogonal":
		if d.upright == left: d.height = -d.height
		d.upright = not d.upright

## Puts it on the other side of the board, seen through from the front.
static func flip(d: Dictionary, around: Vector2) -> void:
	d.layer = PcbLayers.other_side(d.layer)
	d.p = d.p.map(func(p): return PcbBoard.arr(Vector2(2 * around.x - p[0], p[1])))
	if d.shape == "barcode": d.angle = fposmod(360 - d.angle, 360)
	if d.has("mirror"):
		d.mirror = not d.mirror
		d.angle = fposmod(360 - d.angle, 360)
	if d.get("kind") == "aligned" or d.get("upright", false) and d.has("height"): d.height = -d.height

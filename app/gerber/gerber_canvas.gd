class_name GerberCanvas
extends Control
## Shows Gerber files on top of each other. Each layer is a group in which clear things take away dark ones. In mm, Y up.

signal picked(layer: Dictionary, object: Dictionary)
signal cursor_moved(at: Vector2)
signal hint_changed(text: String)

# === CONTROL KNOBS ===
const BACKGROUND := Color("001023")
const GRID := Color(1, 1, 1, 0.13)
const LIGHT := Color(1, 1, 1, 0.75)
const REACH := 4.0           ## pixels around the pointer
const MOST_CODES := 1500     ## D codes written at once
const REPLACE := preload("res://gerber/replace.gdshader")

## The top one first: { file, color, on, node, outline }
var layers := []
var active := 0
var tool := "Select":
	set(v):
		tool = v
		_ruler.clear()
		mouse_default_cursor_shape = CURSOR_CROSS if v == "Measure" else CURSOR_ARROW
		queue_redraw_over()
var flipped := false:
	set(v):
		_center.x += 2 * (size.x / 2 - _center.x)
		flipped = v
		_apply()
var outlined := false:
	set(v):
		outlined = v
		rebuild()
var codes := false:
	set(v):
		codes = v
		queue_redraw_over()
var clear_seen := false:       ## clear things in a color of their own
	set(v):
		clear_seen = v
		rebuild()
var compared := false:         ## the colors of the layers add up
	set(v):
		compared = v
		_dress()
var dimmed := false:           ## all but the active one
	set(v):
		dimmed = v
		_dress()
var grid := 1.0
var lit := Callable()          ## says of an object whether it is lit
var chosen := {}
var _zoom := 5.0
var _center := Vector2.ZERO    # where 0, 0 is, in pixels
var _pan := false
var _ruler := PackedVector2Array()
var _mouse := Vector2.ZERO

func _transform() -> Transform2D: return Transform2D(Vector2(-_zoom if flipped else _zoom, 0), Vector2(0, -_zoom), _center)
func to_board(at: Vector2) -> Vector2: return _transform().affine_inverse() * at

# ---- Layers ----
func add_file(file: GerberFile) -> void:
	file.area()
	var layer := { "file": file, "color": file.color(), "on": true }
	layers.append(layer)
	_build(layer)

## The top of the board first.
func sort() -> void:
	layers.sort_custom(func(a, b): return a.file.place() < b.file.place() if a.file.place() != b.file.place() else a.file.title < b.file.title)
	refresh()
func remove(index: int) -> void:
	layers[index].node.queue_free()
	layers.remove_at(index)
	active = clampi(active, 0, maxi(layers.size() - 1, 0))
	chosen = {}
	refresh()
func clear() -> void: while layers: remove(0)
func move(index: int, by: int) -> void:
	if index + by < 0 or index + by >= layers.size(): return
	layers.insert(index + by, layers.pop_at(index))
	active = index + by
	refresh()
func refresh() -> void:
	for k in layers.size(): %World.move_child(layers[k].node, layers.size() - 1 - k)
	_dress()
	queue_redraw_over()

func rebuild() -> void:
	for layer in layers:
		layer.node.free()
		_build(layer)
	refresh()

func _build(layer: Dictionary) -> void:
	layer.node = CanvasGroup.new()
	%World.add_child(layer.node)
	if outlined: return _add_mesh(layer.node, GerberMesh.outlines(layer.file.objects), Color.WHITE)
	for run in GerberMesh.of(layer.file.objects): _add_mesh(layer.node, run[0], Color.WHITE if run[1] else Color(0.45, 0.45, 0.45) if clear_seen else Color.TRANSPARENT)

func _add_mesh(to: Node, mesh: ArrayMesh, color: Color) -> void:
	if mesh.get_surface_count() == 0: return
	var m := MeshInstance2D.new()
	m.mesh = mesh
	m.material = ShaderMaterial.new()
	m.material.shader = REPLACE
	m.material.set_shader_parameter("ink", color)
	to.add_child(m)

func _dress() -> void:
	for k in layers.size():
		var layer: Dictionary = layers[k]
		layer.node.visible = layer.on
		layer.node.self_modulate = Color(layer.color, 1.0 if compared else 0.2 if dimmed and k != active else 0.8)
		layer.node.material = null
		if compared:
			layer.node.material = CanvasItemMaterial.new()
			layer.node.material.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD

# ---- The view ----
func zoom_to_fit() -> void:
	var area := Rect2()
	for l in layers: if l.on and l.file.objects: area = l.file.area() if area.size == Vector2.ZERO else area.merge(l.file.area())
	if area.size == Vector2.ZERO or size.x < 1 or size.y < 1: return
	_zoom = minf(size.x / area.size.x, size.y / area.size.y) * 0.92
	_center = Vector2.ZERO
	_center = size / 2 - _transform() * area.get_center()
	_apply()
func zoom_in() -> void: _zoom_at(size / 2, 1.25)
func zoom_out() -> void: _zoom_at(size / 2, 0.8)
func _zoom_at(at: Vector2, by: float) -> void:
	var was := _zoom
	_zoom = clampf(_zoom * by, 0.05, 20000)
	_center = at + (_center - at) * _zoom / was
	_apply()
func _apply() -> void:
	%World.transform = _transform()
	queue_redraw()
	queue_redraw_over()
func queue_redraw_over() -> void: if is_node_ready(): %Over.queue_redraw()

func _notification(what: int) -> void: if what == NOTIFICATION_RESIZED and is_node_ready(): _apply()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: grab_focus()
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom_at(event.position, Settings.zoom(true))
			MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom_at(event.position, Settings.zoom(false))
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT: _pan = event.pressed
			MOUSE_BUTTON_LEFT: if event.pressed: _press(event.position)
		accept_event()
	elif event is InputEventMouseMotion:
		_mouse = event.position
		if _pan:
			_center += event.relative
			_apply()
		cursor_moved.emit(to_board(event.position))
		if _ruler.size() == 1: %Over.queue_redraw()

func _press(at: Vector2) -> void:
	if tool == "Measure":
		if _ruler.size() == 2: _ruler.clear()
		_ruler.append(_catch(at))
		%Over.queue_redraw()
		return
	pick(to_board(at))

## The next object under the last one is taken with another click.
func pick(at: Vector2) -> void:
	var found := []
	for k in [active] + range(layers.size()).filter(func(i): return i != active):
		if k >= layers.size() or not layers[k].on: continue
		var o: Array = layers[k].file.objects
		for i in range(o.size() - 1, -1, -1): if GerberFile.is_at(o[i], at, REACH / _zoom if outlined else 0.0): found.append([layers[k], o[i]])
	var was := found.find_custom(func(f): return is_same(f[1], chosen))
	chosen = found[(was + 1) % found.size()][1] if found else {}
	picked.emit(found[(was + 1) % found.size()][0] if found else {}, chosen)
	%Over.queue_redraw()

## The middle or an end of what is under the pointer.
func _catch(at: Vector2) -> Vector2:
	var best := at
	var near := REACH * 2.5
	for l in layers: if l.on:
		for o in l.file.objects:
			if not o.box.grow(near / _zoom).has_point(to_board(at)): continue
			var points: PackedVector2Array = o.pts if o.has("pts") else PackedVector2Array([o.at.origin]) if o.kind == "flash" else o.shape.rings[0] if o.shape.rings else PackedVector2Array()
			for p in points:
				var there := _transform() * p
				if there.distance_to(at) < near:
					near = there.distance_to(at)
					best = there
	return to_board(best)

func cancel() -> void:
	_ruler.clear()
	chosen = {}
	%Over.queue_redraw()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	if grid <= 0: return
	var step := grid
	while step * _zoom < 9: step *= 10 if step * _zoom < 0.9 else 5
	var a := to_board(Vector2.ZERO)
	var b := to_board(size)
	var from := a.min(b) / step
	var to := a.max(b) / step
	var lines := PackedVector2Array()
	for k in range(ceili(from.x), floori(to.x) + 1): lines.append_array([_transform() * Vector2(k * step, a.y), _transform() * Vector2(k * step, b.y)])
	for k in range(ceili(from.y), floori(to.y) + 1): lines.append_array([_transform() * Vector2(a.x, k * step), _transform() * Vector2(b.x, k * step)])
	if lines: draw_multiline(lines, GRID)

func _draw_over() -> void:
	var o: Control = %Over
	var t := _transform()
	o.draw_line(_center - Vector2(8, 0), _center + Vector2(8, 0), Color.WHITE)
	o.draw_line(_center - Vector2(0, 8), _center + Vector2(0, 8), Color.WHITE)
	var soup := PackedVector2Array()
	for l in layers: if l.on and lit.is_valid():
		for thing in l.file.objects: if lit.call(thing): GerberMesh.add(soup, thing)
	if chosen: GerberMesh.add(soup, chosen)
	if soup: RenderingServer.canvas_item_add_triangle_array(o.get_canvas_item(), range(soup.size()), t * soup, [LIGHT])
	var font := get_theme_font("font", "Label")
	if codes:
		var seen := Rect2(to_board(Vector2.ZERO), Vector2.ZERO).expand(to_board(size))
		var left := MOST_CODES
		for l in layers: if l.on:
			for thing in l.file.objects:
				if left == 0: break
				if thing.kind == "region" or not seen.intersects(thing.box): continue
				left -= 1
				o.draw_string(font, t * thing.box.get_center() + Vector2(-10, 4), ("T%d" if l.file.drill else "D%d") % thing.code, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
	if _ruler:
		var a := _ruler[0]
		var b := _ruler[1] if _ruler.size() > 1 else to_board(_mouse)
		o.draw_line(t * a, t * b, Color.YELLOW, 1.5, true)
		for p in [a, b]: o.draw_arc(t * p, 4, 0, TAU, 16, Color.YELLOW, 1.5, true)
		o.draw_string_outline(font, t * b + Vector2(12, -8), measure(a, b), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color.BLACK)
		o.draw_string(font, t * b + Vector2(12, -8), measure(a, b), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.YELLOW)

static func measure(a: Vector2, b: Vector2) -> String: return "%.3f mm   X %.3f   Y %.3f" % [a.distance_to(b), absf(b.x - a.x), absf(b.y - a.y)]

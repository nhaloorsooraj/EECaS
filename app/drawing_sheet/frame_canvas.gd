class_name FrameCanvas
extends Control
## The paper of the drawing sheet editor. Items are chosen, moved and drawn here.

signal chosen(item: Array)       ## [] for none
signal changed                   ## something was moved or added
signal said(text: String)

const STEP := 0.5                ## mm
const REACH := 6.0

var design: FrameDesign
var paper := Vector2(297, 210)
var first_page := true
var facts := {}
var item := []                   ## the chosen one
var tool := "Select":
	set(v):
		tool = v
		_from = null
		queue_redraw()
var picture := ""                ## what the Picture tool places, as text
var _marks := []
var _zoom := 3.0
var _center := Vector2.ZERO
var _pan := false
var _mouse := Vector2.ZERO
var _from = null                 # the first point of a new item, or where a drag began
var _drag := ""                  # "all", "start" or "end"
var _before := {}                # places of the item when the drag began

func _transform() -> Transform2D: return Transform2D(0, Vector2(_zoom, _zoom), 0, _center)
func to_paper(at: Vector2) -> Vector2: return (at - _center) / _zoom
static func snap(at: Vector2) -> Vector2: return at if Input.is_key_pressed(KEY_ALT) else at.snappedf(STEP)

func show_design(new: FrameDesign) -> void:
	design = new
	choose([])
	refresh()

func refresh() -> void:
	if design: _marks = design.marks(paper, facts, first_page)
	queue_redraw()

func choose(new: Array) -> void:
	item = new
	chosen.emit(item)
	queue_redraw()

func zoom_to_fit() -> void:
	_zoom = minf(size.x / paper.x, size.y / paper.y) * 0.94
	_center = (size - paper * _zoom) / 2
	queue_redraw()
func zoom_in() -> void: _zoom_at(size / 2, 1.25)
func zoom_out() -> void: _zoom_at(size / 2, 0.8)
func _zoom_at(at: Vector2, by: float) -> void:
	var was := _zoom
	_zoom = clampf(_zoom * by, 0.5, 200)
	_center = at + (_center - at) * _zoom / was
	queue_redraw()

func _handles() -> Dictionary:
	if item.is_empty(): return {}
	var area := design.inside(paper)
	var out := { FrameDesign.start_key(item): FrameDesign.place(item, FrameDesign.start_key(item), area) }
	if FrameDesign.has_end(item): out.end = FrameDesign.place(item, "end", area)
	return out

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.8, 0.8, 0.8))
	draw_rect(Rect2(_center, paper * _zoom), Color(0.985, 0.98, 0.965))
	if not design: return
	FrameDesign.paint(self, _marks, _center, _zoom)
	for m in _marks: if is_same(m.item, item): draw_polyline(_transform() * FrameDesign.outline(m), Color(0, 0.4, 0.75), 2.5 if m.kind == "path" else 1.5)
	for h in _handles().values(): draw_rect(Rect2(_transform() * h - Vector2(4, 4), Vector2(8, 8)), Color(0, 0.4, 0.75))
	if _from != null and tool in ["Line", "Box"]:
		var to := snap(to_paper(_mouse))
		draw_polyline(_transform() * PackedVector2Array([_from, to] if tool == "Line" else PcbBoard.closed(PcbBoard.corners(Rect2(_from, to - _from).abs()))), Color(0, 0.4, 0.75), 1.5)

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: grab_focus()
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom_at(event.position, 1.2)
			MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom_at(event.position, 1 / 1.2)
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT: _pan = event.pressed
			MOUSE_BUTTON_LEFT:
				if event.pressed: _press(event.position)
				elif _drag:
					_drag = ""
					changed.emit()
		accept_event()
	elif event is InputEventMouseMotion:
		_mouse = event.position
		if _pan: _center += event.relative
		elif _drag: _move(to_paper(event.position))
		if _pan or _drag or _from != null: queue_redraw()

func _press(at: Vector2) -> void:
	var here := snap(to_paper(at))
	match tool:
		"Select":
			for key in _handles(): if (_transform() * _handles()[key]).distance_to(at) < REACH + 2 and FrameDesign.has_end(item): return _start(key, at)
			choose(_under(at))
			if item: _start("all", at)
		"Line", "Box":
			if _from == null: _from = here
			else:
				if here != _from: add([&"line" if tool == "Line" else &"rect", [&"name", ""], [&"start", 0, 0], [&"end", 0, 0]], _from, here)
				_from = null
		"Text": add([&"tbtext", "Text", [&"name", ""], [&"pos", 0, 0]], here)
		"Picture": if picture:
			var data := [&"data"]
			for i in range(0, picture.length(), 76): data.append(picture.substr(i, 76))
			add([&"bitmap", [&"name", ""], [&"pos", 0, 0], [&"scale", 1], data], here)

func _start(what: String, at: Vector2) -> void:
	_drag = what
	_from = to_paper(at)
	_before = _handles()

func _move(at: Vector2) -> void:
	var by: Vector2 = at - _from
	for key in _before: if _drag in ["all", key]: FrameDesign.put(item, key, design.inside(paper), snap(_before[key] + by) if _drag != "all" else _before[key] + snap(by))
	refresh()

func nudge(by: Vector2) -> void:
	for key in _handles(): FrameDesign.put(item, key, design.inside(paper), _handles()[key] + by)
	refresh()
	changed.emit()

## Ctrl takes the next item under the chosen one.
func _under(at: Vector2) -> Array:
	var found := []
	for m in _marks:
		var line := _transform() * FrameDesign.outline(m)
		var hit: bool = m.kind != "path" and Geometry2D.is_point_in_polygon(at, line)
		for i in line.size() - 1: hit = hit or Geometry2D.get_closest_point_to_segment(at, line[i], line[i + 1]).distance_to(at) < REACH
		if hit and not found.any(func(f): return is_same(f, m.item)): found.push_front(m.item)
	var was := found.find_custom(func(f): return is_same(f, item))
	if found.is_empty(): return []
	return found[was] if was >= 0 and not Input.is_key_pressed(KEY_CTRL) else found[(was + 1) % found.size()]

## A new item keeps its distance to the corner that is nearest.
func add(new: Array, a: Vector2, b := Vector2.ZERO) -> void:
	var area := design.inside(paper)
	for key in ["start", "end"] if FrameDesign.has_end(new) else ["pos"]:
		var at := b if key == "end" else a
		var middle := area.get_center()
		Sexpr.child(new, key).append(StringName(("l" if a.x < middle.x else "r") + ("t" if a.y < middle.y else "b") + "corner"))
		FrameDesign.put(new, key, area, at)
	design.list.append(new)
	refresh()
	choose(new)
	changed.emit()

func cancel() -> void:
	if _from != null and tool != "Select": _from = null
	else: choose([])
	queue_redraw()

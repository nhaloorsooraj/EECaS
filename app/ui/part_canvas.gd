class_name PartCanvas
extends ColorRect
## Draws and edits the symbol of one part: shapes, live parts such as a screen, and pins.

signal changed                        ## a shape or a pin was edited by mouse or key
signal selection_changed
signal undo_pressed
signal redo_pressed
signal tool_ended                     ## Esc: back to selecting
signal prefix_typed(text: String)
signal pin_placed(at: Vector2)
signal pins_removed(indices: Array)
signal pins_added(pins: Array)        ## as in PartFile, already with their places
signal pin_typed(index: int, text: String)

const COMMANDS := { KEY_C: "copy", KEY_V: "paste", KEY_D: "duplicate_chosen", KEY_A: "choose_all" }
const KEYS := { KEY_R: "turn_right", KEY_X: "mirror_x", KEY_Y: "mirror_y" }
const ARROWS := { KEY_LEFT: Vector2.LEFT, KEY_RIGHT: Vector2.RIGHT, KEY_UP: Vector2.UP, KEY_DOWN: Vector2.DOWN }
const PIN_GRID := 10.0
const GRID := 5.0
## Drawn click by click, with this many points. 0: until a double click, or a click on the first point.
const CLICKED := { "polygon": 0, "arc": 3, "curve": 4 }
const START_SIZES := { "text": Vector2(60, 14), "screen": Vector2(160, 80), "shaft": Vector2(50, 50), "lamp": Vector2(24, 24), "readout": Vector2(80, 18), "button": Vector2(60, 20), "textbox": Vector2(100, 40) }

static var _copied := { "shapes": [], "pins": [] }

@export var interactive := true       ## false: only shows the part, as in the library
var running := false                  ## clicks press the part's buttons instead
var part: PartNode                    ## a CustomPart, except in the library
var tool := "select":
	set(v):
		tool = v
		_points.clear()
		mouse_default_cursor_shape = CURSOR_ARROW if v == "select" else CURSOR_CROSS
var selected := -1                    ## index in part.art
var selected_pin := -1
var selected_label := ""              ## "Reference" or "Value"
## All that is chosen, if it is more than one thing.
var group_shapes := []
var group_pins := []

var _zoom := 1.0
var _origin := Vector2.ZERO
var _start := Vector2.ZERO
var _before := {}                     # the shape when the drag started
var _handle := -1
var _drag := ""                       # "", move, size, pin, label, draw, pan, box, group
var _moved := false
var _attached := {}                   # pin -> where it was, for pins that sit on the box being resized
var _typing := {}                     # what the text field on the drawing changes: { shape }, { pin } or { label }
var _points := PackedVector2Array()       # what was clicked of a shape so far
var _mouse := Vector2.ZERO
var _own_view := false                # zoomed or moved by hand

func show_part(new_part: PartNode, keep_view := false) -> void:
	if is_instance_valid(part) and part != new_part: part.free()
	part = new_part
	if part is CustomPart and selected >= part.art.size(): selected = -1
	if selected_pin >= part.pins.size(): selected_pin = -1
	if part is CustomPart and group_shapes.any(func(i): return i >= part.art.size()) or group_pins.any(func(i): return i >= part.pins.size()):
		group_shapes = []
		group_pins = []
	if keep_view or _own_view: _apply_view()
	else: fit()

func fit() -> void:
	if not part: return
	_own_view = false
	var room := part.part_size + Vector2(110, 130)
	_zoom = clampf(minf(size.x / room.x, size.y / room.y), 0.2, 3.0)
	_origin = size / 2
	_apply_view()

func shape() -> Dictionary: return part.art[selected] if part and selected >= 0 else {}

func select(index: int) -> void:
	selected = index
	selected_pin = -1
	selected_label = ""
	group_shapes = []
	group_pins = []
	%Overlay.queue_redraw()
	selection_changed.emit()

func delete_selected() -> void:
	var all := targets()
	all[0].sort()
	all[0].reverse()
	for i in all[0]: part.art.remove_at(i)
	select(-1)
	if all[0]: changed.emit()
	if all[1]: pins_removed.emit(all[1])

# ---- Several things at once ----
## [indices of shapes, indices of pins] that are chosen.
func targets() -> Array:
	if group_shapes or group_pins: return [group_shapes.duplicate(), group_pins.duplicate()]
	return [[selected] if selected >= 0 else [], [selected_pin] if selected_pin >= 0 else []]

func choose(shapes: Array, pins: Array) -> void:
	select(shapes[0] if shapes.size() == 1 and pins.is_empty() else -1)
	if pins.size() == 1 and shapes.is_empty(): selected_pin = pins[0]
	elif shapes.size() + pins.size() > 1:
		group_shapes = shapes
		group_pins = pins
	%Overlay.queue_redraw()
	selection_changed.emit()

func choose_all() -> void:
	_fix_layout()
	choose(range(part.art.size()), range(part.pins.size()))

## An automatic symbol becomes shapes, some of them in front of those that were there.
func _fix_layout() -> void:
	if part.free_layout: return
	var by := 2 if part.box else 1
	part.free_the_layout()
	if selected >= 0: selected += by
	group_shapes = group_shapes.map(func(i): return i + by)

func _keep_places() -> void: _before = { "shapes": part.art.duplicate(true), "pins": part.pins.values().map(func(p): return p.position) }

func _move_group(by: Vector2) -> void:
	for i in group_shapes: part.art[i] = PartArt.moved(_before.shapes[i], by)
	for i in group_pins: part.pins.values()[i].position = _before.pins[i] + by

func nudge(by: Vector2) -> void:
	_change(func(s): return PartArt.moved(s, by), func(p: Pin): p.position += by)

func turn_left() -> void: _turn(Transform2D(-PI / 2, Vector2.ZERO))
func turn_right() -> void: _turn(Transform2D(PI / 2, Vector2.ZERO))
func mirror_x() -> void: _turn(Transform2D(Vector2(-1, 0), Vector2(0, 1), Vector2.ZERO))
func mirror_y() -> void: _turn(Transform2D(Vector2(1, 0), Vector2(0, -1), Vector2.ZERO))

func _turn(by: Transform2D) -> void:
	var all := targets()
	var areas: Array = all[0].map(func(i): return PartArt.bounds(part.art[i])) + all[1].map(func(i): return Rect2(part.pins.values()[i].position, Vector2.ZERO))
	if areas.is_empty(): return
	var centre: Vector2 = areas.reduce(func(a, b): return a.merge(b)).get_center().snappedf(PIN_GRID)
	var t := Transform2D(0, centre) * by * Transform2D(0, -centre)
	_change(func(s): return PartArt.turned(s, t), func(p: Pin):
		p.position = (t * p.position).snappedf(0.01)
		var way: Vector2 = by * Pin.DIRECTIONS[p.side]
		p.side = Pin.DIRECTIONS.find_custom(func(d): return d.is_equal_approx(way)) as Pin.Side)

func _change(shape_to: Callable, pin_to: Callable) -> void:
	if targets() == [[], []]: return
	_fix_layout()
	var all := targets()
	for i in all[0]: part.art[i] = shape_to.call(part.art[i])
	for i in all[1]: pin_to.call(part.pins.values()[i])
	changed.emit()
	%Overlay.queue_redraw()

func copy() -> void:
	_fix_layout()
	var all := targets()
	var pins := PartFile.read_pins(part)
	_copied = { "shapes": all[0].map(func(i): return part.art[i].duplicate(true)), "pins": all[1].map(func(i): return pins[i]) }

func paste() -> void:
	if _copied.shapes.is_empty() and _copied.pins.is_empty(): return
	_fix_layout()
	var by := Vector2(20, 20)
	var first: int = part.art.size()
	var pins: int = part.pins.size()
	for s in _copied.shapes:
		var new := PartArt.moved(s, by)
		for mark in ["title", "auto", "own"]: new.erase(mark)
		part.art.append(new)
	_copied.shapes = part.art.slice(first).duplicate(true)      # the next one lies beside this one
	_copied.pins = _copied.pins.map(func(p): return p.merged({ "at": p.at + by }, true))
	changed.emit()
	if _copied.pins: pins_added.emit(_copied.pins)
	choose(range(first, first + _copied.shapes.size()), range(pins, pins + _copied.pins.size()))

func duplicate_chosen() -> void:
	copy()
	paste()

func _apply_view() -> void:
	if not part: return
	part.scale = Vector2.ONE * _zoom
	part.position = _origin
	material.set_shader_parameter("origin", _origin)
	material.set_shader_parameter("zoom", _zoom)
	material.set_shader_parameter("canvas_size", size)
	%Overlay.queue_redraw()

func _on_resized() -> void:
	if not _own_view: fit()

func _gui_input(event: InputEvent) -> void:
	if not part: return
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if not event.pressed: return
				var before := _zoom
				_own_view = true
				_zoom = clampf(_zoom * Settings.zoom(event.button_index == MOUSE_BUTTON_WHEEL_UP), 0.1, 8)
				_origin = event.position + (_origin - event.position) * (_zoom / before)
				_apply_view()
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT: _drag = "pan" if event.pressed else ""
			MOUSE_BUTTON_LEFT:
				if running:
					if event.pressed: part.on_press()
					else: part.on_release()
					return
				if not interactive: return
				if not event.pressed: return _release()
				var typing: bool = %Typing.visible
				grab_focus()
				if not typing: _press(_to_part(event.position), event.double_click, event.shift_pressed)      # else the click only ended the typing
		accept_event()
	elif event is InputEventMouseMotion and _points:
		_mouse = _to_part(event.position).snappedf(GRID)
		%Overlay.queue_redraw()
	elif event is InputEventMouseMotion and _drag:
		if _drag == "pan":
			_own_view = true
			_origin += event.relative
			return _apply_view()
		_drag_to(_to_part(event.position))
	elif event is InputEventKey and event.pressed and interactive:
		if event.ctrl_pressed and event.keycode == KEY_Z: (redo_pressed if event.shift_pressed else undo_pressed).emit()
		elif event.ctrl_pressed and event.keycode == KEY_Y: redo_pressed.emit()
		elif event.ctrl_pressed and COMMANDS.has(event.keycode): call(COMMANDS[event.keycode])
		elif event.ctrl_pressed and event.keycode == KEY_X:
			copy()
			delete_selected()
		elif ARROWS.has(event.keycode) and targets() != [[], []]: nudge(ARROWS[event.keycode] * (PIN_GRID if targets()[1] else GRID))
		elif KEYS.has(event.keycode) and not event.ctrl_pressed: call(KEYS[event.keycode])
		elif event.keycode in [KEY_DELETE, KEY_BACKSPACE]: delete_selected()
		elif event.keycode == KEY_ESCAPE and (targets() != [[], []] or tool != "select"):
			select(-1)
			tool = "select"
			tool_ended.emit()
		else: return
		accept_event()

func _to_part(at: Vector2) -> Vector2: return (at - _origin) / _zoom

func _press(at: Vector2, double := false, more := false) -> void:
	_start = at
	_moved = false
	if CLICKED.has(tool): return _click(at.snappedf(GRID), double)
	if tool == "pin":
		pin_placed.emit(at.snappedf(PIN_GRID))
		return
	if tool == "anchor": return _move_origin(at.snappedf(PIN_GRID))
	if tool != "select":
		_drag = "draw"
		var new := PartArt.make("box" if tool == "textbox" else tool, Rect2(at.snappedf(GRID), Vector2.ZERO), Palette.STROKE if tool != "readout" else Color("5fd3ff"))
		if tool == "textbox": new.text = "Text"
		part.art.append(new)
		return select(part.art.size() - 1)
	var hit_pin: int = part.pins.values().find_custom(func(p): return p.position.distance_to(at) <= 8 / _zoom + 2)
	if more or group_shapes or group_pins:
		_fix_layout()
		var on := _shape_at(at) if hit_pin < 0 else -1
		var all := targets()
		if more and (on >= 0 or hit_pin >= 0):
			var list: Array = all[1] if hit_pin >= 0 else all[0]
			var which := hit_pin if hit_pin >= 0 else on
			if which in list: list.erase(which)
			else: list.append(which)
			return choose(all[0], all[1])
		if hit_pin in all[1] or on >= 0 and on in all[0]:
			_drag = "group"
			return _keep_places()
	_handle = _handle_at(at)
	if _handle >= 0:
		_drag = "size"
		_before = shape().duplicate(true)
		_attached = _pins_on(_before)
		return
	if hit_pin >= 0:
		select(-1)
		selected_pin = hit_pin
		selection_changed.emit()
		if double: _type({ "pin": hit_pin }, Rect2(at, Vector2.ZERO), part.pins.values()[hit_pin].label)
		else: _drag = "pin"
		return
	for n in ["Reference", "Value"]:
		if not _label_rect(n).grow(2).has_point(at): continue
		select(-1)
		selected_label = n
		_before = { "centre": _label_rect(n).get_center() }
		_drag = "label"
		return
	var hit := _shape_at(at)
	select(hit if hit >= 0 else _automatic_at(at))
	if selected < 0:
		_drag = "box"
		_mouse = at
		return
	_drag = "move"
	_before = shape().duplicate(true)

func _click(at: Vector2, double: bool) -> void:
	var needed: int = CLICKED[tool]
	if _points.is_empty() or at != _points[-1]: _points.append(at)
	if needed == 0 and _points.size() > 1 and (double or _points.size() > 3 and at == _points[0]) or needed and _points.size() == needed:
		var line := PartArt.make("line", Rect2())
		line.points = _way(_points)
		_points.clear()
		part.art.append(line)
		select(part.art.size() - 1)
		changed.emit()
	%Overlay.queue_redraw()

## The line through the clicked points. An arc is start, end and middle, a curve start, end and its two handles.
func _way(p: PackedVector2Array) -> PackedVector2Array:
	if tool == "polygon" or p.size() < 3: return p.duplicate()      # the clicks are cleared afterwards
	if tool == "arc": return PackedVector2Array(SymbolLibrary._arc(p[0], p[2], p[1]))
	var last := p[3] if p.size() > 3 else p[1]
	return PackedVector2Array(range(21).map(func(i): return p[0].bezier_interpolate(p[2], last, p[1], i / 20.0)))

## The point that a part is placed and turned at.
func _move_origin(at: Vector2) -> void:
	if at == Vector2.ZERO: return
	part.free_the_layout()
	for n in ["Reference", "Value"]: part.label_at[n] = part.label_at.get(n, _label_rect(n).get_center() if _label_rect(n).has_area() else Vector2.ZERO) - at
	part.art = part.art.map(func(s): return PartArt.moved(s, -at))
	for pin: Pin in part.pins.values(): pin.position -= at
	_origin += at * _zoom      # it stays where it is on the screen
	_own_view = true
	select(-1)
	changed.emit()

func _drag_to(at: Vector2) -> void:
	if not _moved and at.distance_to(_start) * _zoom < 3: return
	_moved = true
	var by := (at - _start).snappedf(GRID)
	match _drag:
		"box": _mouse = at
		"group": _move_group((at - _start).snappedf(PIN_GRID if group_pins else GRID))
		"move": part.art[selected] = PartArt.moved(_before, by)
		"draw":
			if tool == "line": part.art[selected].points[1] = at.snappedf(GRID)
			else: part.art[selected].rect = Rect2(_start.snappedf(GRID), by).abs()
		"size":
			if _before.kind == "line": part.art[selected].points[_handle] = at.snappedf(GRID)
			else: _resize(at.snappedf(PIN_GRID if _attached else GRID))
		"label":
			part.label_at[selected_label] = _before.centre + by
			part.get_node(selected_label).position = _before.centre + by - part.get_node(selected_label).size / 2
			part.find_fields()
		"pin":
			part.free_the_layout()
			var pin: Pin = part.pins.values()[selected_pin]
			pin.position = at.snappedf(PIN_GRID)
	part.refresh()
	%Overlay.queue_redraw()

## Corners are 0 to 3, the middles of the sides 4 to 7: top, right, bottom, left. Pins on a side go with it.
func _resize(at: Vector2) -> void:
	var from: Rect2 = _before.rect
	var a := from.position
	var b := from.end
	if _handle in [0, 2, 7]: a.x = minf(at.x, b.x - GRID)
	if _handle in [1, 3, 5]: b.x = maxf(at.x, a.x + GRID)
	if _handle in [0, 1, 4]: a.y = minf(at.y, b.y - GRID)
	if _handle in [2, 3, 6]: b.y = maxf(at.y, a.y + GRID)
	part.art[selected].rect = Rect2(a, b - a)
	var shift := [Vector2(a.x - from.position.x, 0), Vector2(b.x - from.end.x, 0), Vector2(0, a.y - from.position.y), Vector2(0, b.y - from.end.y)]
	for pin: Pin in _attached: pin.position = _attached[pin] + shift[pin.side]

func _pins_on(s: Dictionary) -> Dictionary:
	var out := {}
	if s.kind != "box": return out
	var r: Rect2 = s.rect
	for pin: Pin in part.pins.values():
		var foot: Vector2 = pin.position - Pin.DIRECTIONS[pin.side] * pin.length
		var edge: float = [r.position.x, r.end.x, r.position.y, r.end.y][pin.side]
		if absf((foot.x if pin.side < 2 else foot.y) - edge) < 1 and r.grow(1).has_point(foot): out[pin] = pin.position
	return out

func _label_rect(n: String) -> Rect2:
	var label: Label = part.get_node(n)
	return Rect2(label.position, label.size) if label.visible and label.text else Rect2(INF, INF, 0, 0)

## The box and the name of an automatic symbol become shapes when they are clicked. Nothing is kept until one is changed.
func _automatic_at(at: Vector2) -> int:
	if part.free_layout: return -1
	var title: Control = part.get_node("Symbol/Title")
	var letters := Vector2(Palette.FONT.get_string_size(part.part_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + 6, title.size.y)
	var on_title := Rect2(title.position + (title.size - letters) / 2, letters).has_point(at)
	if not on_title and not (part.box and Rect2(-part.part_size / 2, part.part_size).has_point(at)): return -1
	part.free_the_layout()
	part.refresh()
	var found := _shape_at(at)
	return found if not on_title else part.art.find_custom(func(s): return s.has("title"))

# ---- Typing on the drawing ----
func _type(what: Dictionary, where: Rect2, text: String) -> void:
	_typing = what
	var field: LineEdit = %Typing
	field.text = text
	field.size = Vector2(maxf(110, where.size.x * _zoom), 26)
	field.position = (_origin + where.get_center() * _zoom - field.size / 2).clamp(Vector2.ZERO, (size - field.size).max(Vector2.ZERO))
	field.show()
	field.grab_focus()
	field.select_all()

func _on_typed(_text := "") -> void:
	if not %Typing.visible: return
	%Typing.hide()
	var text: String = %Typing.text
	if _typing.has("pin"): pin_typed.emit(_typing.pin, text)
	elif _typing.has("label"): prefix_typed.emit(text)
	elif _typing.shape < part.art.size(): _set_text(text)

func _set_text(text: String) -> void:
	var s: Dictionary = part.art[_typing.shape]
	if s.text == text: return
	s.erase("title")
	s.text = text
	if text.strip_edges() == "" and s.kind == "text":
		part.art.erase(s)
		select(-1)
	changed.emit()
	selection_changed.emit()

func _on_typing_key(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.keycode != KEY_ESCAPE: return
	%Typing.hide()
	accept_event()

func _release() -> void:
	var what := _drag
	_drag = ""
	if what == "draw":
		var new := shape()
		if not _moved or PartArt.bounds(new).size.length() < 5:      # only a click: a useful size to start with
			if not START_SIZES.has(tool):
				part.art.pop_back()
				return select(-1)
			new.rect = Rect2(_start.snappedf(GRID), START_SIZES[tool])
		_moved = true
	if what == "box": return _choose_in(Rect2(_start, _mouse - _start).abs())
	if _moved and what not in ["", "pan"]:
		changed.emit()
		selection_changed.emit()
	# A click on a text starts typing in it, and so does placing a new one.
	var s := shape()
	if what == "draw" and tool in ["text", "button", "textbox"] or what == "move" and not _moved and (s.kind in ["text", "button"] or s.kind == "box" and s.text): _type({ "shape": selected }, s.rect, s.text)
	elif what == "label" and not _moved and selected_label == "Reference": _type({ "label": true }, _label_rect("Reference"), part.prefix)

func _choose_in(area: Rect2) -> void:
	%Overlay.queue_redraw()
	if not _moved: return
	_fix_layout()
	choose(range(part.art.size()).filter(func(i): return area.encloses(PartArt.bounds(part.art[i]))), range(part.pins.size()).filter(func(i): return area.has_point(part.pins.values()[i].position)))

func _shape_at(at: Vector2) -> int:
	for i in range(part.art.size() - 1, -1, -1):
		var s: Dictionary = part.art[i]
		if s.kind == "line":
			for k in s.points.size() - 1:
				if Geometry2D.get_closest_point_to_segment(at, s.points[k], s.points[k + 1]).distance_to(at) < 5 / _zoom: return i
		elif s.rect.grow(3 / _zoom).has_point(at): return i
	return -1

static func _corners(s: Dictionary) -> Array:
	if s.kind == "line": return Array(s.points)
	var r: Rect2 = s.rect
	var c := r.get_center()
	return [r.position, Vector2(r.end.x, r.position.y), Vector2(r.position.x, r.end.y), r.end, Vector2(c.x, r.position.y), Vector2(r.end.x, c.y), Vector2(c.x, r.end.y), Vector2(r.position.x, c.y)]

func _handle_at(at: Vector2) -> int:
	if selected < 0: return -1
	var corners := _corners(shape())
	if corners.size() > 20: return -1
	for i in corners.size(): if corners[i].distance_to(at) < 7 / _zoom: return i
	return -1

func _draw_overlay() -> void:
	if not part: return
	var o: Control = %Overlay
	o.draw_set_transform(_origin, 0, Vector2.ONE * _zoom)
	var ink := Color("0067c0")
	if selected >= 0:
		if shape().kind != "line": o.draw_rect(PartArt.bounds(shape()).grow(2 / _zoom), ink, false, 1.2 / _zoom)
		var corners := _corners(shape())
		if corners.size() <= 20:
			for c in corners: o.draw_rect(Rect2(c, Vector2.ZERO).grow(3.5 / _zoom), ink)
	for i in group_shapes: o.draw_rect(PartArt.bounds(part.art[i]).grow(2 / _zoom), ink, false, 1.2 / _zoom)
	for i in group_pins: o.draw_arc(part.pins.values()[i].position, 7 / _zoom, 0, TAU, 24, ink, 2 / _zoom, true)
	if _drag == "box" and _moved: o.draw_rect(Rect2(_start, _mouse - _start).abs(), ink, false, 1 / _zoom)
	if _points:
		var way := _way(_points + PackedVector2Array([_mouse])) if _mouse != _points[-1] else _points
		if way.size() > 1: o.draw_polyline(way, ink, 1.6, true)
		o.draw_circle(_points[0], 3 / _zoom, ink)
	if selected_label and part.has_node(selected_label): o.draw_rect(_label_rect(selected_label).grow(2), ink, false, 1.2 / _zoom)
	if selected_pin >= 0: o.draw_arc(part.pins.values()[selected_pin].position, 7 / _zoom, 0, TAU, 24, ink, 2 / _zoom, true)

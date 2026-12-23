class_name PlotView
extends Control
## Curves over time, frequency or a sweep, with two rulers. The wheel zooms along x, with Ctrl along y, the right button moves,
## a box drawn with the left button is shown large, and a double click shows everything.

signal rulers_moved(view: PlotView)

const COLORS := [Color("1f6fb4"), Color("d1352b"), Color("2c8f3a"), Color("8a4fa8"), Color("d9820f"), Color("0f8f96"), Color("a0522d"), Color("c2408f")]
const PAPER := Color(0.985, 0.985, 0.98)
const LINES := Color(0, 0, 0, 0.1)
const INK := Color(0.25, 0.25, 0.25)
const MARGINS := [64.0, 14.0, 64.0, 34.0]      # left, top, right, bottom

## [{ name, x, y, unit, color, side }]: x rises. side 0 is the scale on the left, 1 the one on the right.
var curves := []:
	set(v):
		curves = v
		_paths.clear()
		queue_redraw()
var x_unit := "s"
var log_x := false
var message := ""                     ## stands in the empty plot
var span := Vector2(0, 1)             ## what is shown of x: its logarithm if log_x
var heights := [Vector2(-1, 1), Vector2(-1, 1)]
var rulers := [NAN, NAN]              ## x of A and B
var _paths := {}                      # number of the curve -> points on the screen
var _held := ""                       # "A", "B", "box" or "pan"
var _from := Vector2.ZERO
var _mouse := Vector2.ZERO

func _ready() -> void:
	resized.connect(_changed)
	clip_contents = true

func area() -> Rect2: return Rect2(MARGINS[0], MARGINS[1], maxf(10, size.x - MARGINS[0] - MARGINS[2]), maxf(10, size.y - MARGINS[1] - MARGINS[3]))
func _changed() -> void:
	_paths.clear()
	queue_redraw()

func _in(x: float) -> float: return log(maxf(x, 1e-30)) / log(10) if log_x else x
func _out(u: float) -> float: return pow(10, u) if log_x else u
func screen_x(x: float) -> float: return area().position.x + (_in(x) - span.x) / (span.y - span.x) * area().size.x
func value_x(at: float) -> float: return _out(span.x + (at - area().position.x) / area().size.x * (span.y - span.x))
func screen_y(y: float, side: int) -> float: return area().end.y - (y - heights[side].x) / (heights[side].y - heights[side].x) * area().size.y

func zoom_to_fit() -> void:
	var ends := Vector2(INF, -INF)
	for c in curves: if c.x.size():
		var first := 0
		while log_x and first < c.x.size() - 1 and c.x[first] <= 0: first += 1
		ends = Vector2(minf(ends.x, _in(c.x[first])), maxf(ends.y, _in(c.x[-1])))
	if ends.x < ends.y: span = ends
	if not is_nan(rulers[0]) and curves and (_in(rulers[0]) < span.x or _in(rulers[1]) > span.y):      # they belong to another plot
		rulers = [NAN, NAN]
		toggle_rulers()
	fit_heights()

func fit_heights() -> void:
	for side in 2:
		var low := INF
		var high := -INF
		for c in curves: if c.side == side:
			for i in range(_index(c.x, _out(span.x)), mini(_index(c.x, _out(span.y)) + 2, c.y.size())): if is_finite(c.y[i]):
				low = minf(low, c.y[i])
				high = maxf(high, c.y[i])
		if low > high: continue
		var room := maxf((high - low) * 0.06, maxf(absf(high), absf(low)) * 1e-6 + 1e-15)
		heights[side] = Vector2(low - room, high + room)
	_changed()

## The last point that is not right of x.
static func _index(x: PackedFloat64Array, at: float) -> int: return maxi(0, x.bsearch(at, false) - 1)
static func value_at(curve: Dictionary, x: float) -> float:
	var n: int = curve.x.size()
	if n == 0 or is_nan(x) or x < curve.x[0] or x > curve.x[-1]: return NAN
	var i := _index(curve.x, x)
	if i >= n - 1: return curve.y[-1]
	var wide: float = curve.x[i + 1] - curve.x[i]
	return lerpf(curve.y[i], curve.y[i + 1], (x - curve.x[i]) / wide) if wide > 0 else curve.y[i]

# ---- Drawing ----
func _draw() -> void:
	var on := area()
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), PAPER)
	if curves.is_empty():
		draw_string(font, Vector2(0, size.y / 2), message, HORIZONTAL_ALIGNMENT_CENTER, size.x, 13, INK)
		return
	for u in _ticks_x():
		var x: float = on.position.x + (u[0] - span.x) / (span.y - span.x) * on.size.x
		draw_line(Vector2(x, on.position.y), Vector2(x, on.end.y), LINES if u[1] else Color(LINES, 0.05), 1)
		if u[1]: draw_string(font, Vector2(x - 40, on.end.y + 16), label(_out(u[0]), x_unit), HORIZONTAL_ALIGNMENT_CENTER, 80, 11, INK)
	for side in 2:
		var own := curves.filter(func(c): return c.side == side)
		if own.is_empty(): continue
		var unit: String = own[0].unit if own.all(func(c): return c.unit == own[0].unit) else ""
		for y in ticks(heights[side].x, heights[side].y, maxi(2, int(on.size.y / 45))):
			var at := screen_y(y, side)
			if side == 0 or curves.all(func(c): return c.side == 1): draw_line(Vector2(on.position.x, at), Vector2(on.end.x, at), LINES, 1)
			draw_string(font, Vector2(2 if side == 0 else int(on.end.x) + 5, at + 4), label(y, unit, heights[side].y - heights[side].x), HORIZONTAL_ALIGNMENT_RIGHT if side == 0 else HORIZONTAL_ALIGNMENT_LEFT, on.position.x - 8, 11, own[0].color.darkened(0.3) if own.size() == 1 else INK)
	draw_rect(on, Color(0, 0, 0, 0.35), false, 1)
	for i in curves.size():
		if not _paths.has(i): _paths[i] = _path(curves[i])
		for run: PackedVector2Array in _paths[i]: if run.size() > 1: draw_polyline(run, curves[i].color, 1.5, true)
	for k in 2: if not is_nan(rulers[k]):
		var x := screen_x(rulers[k])
		if x < on.position.x or x > on.end.x: continue
		draw_dashed_line(Vector2(x, on.position.y), Vector2(x, on.end.y), INK, 1, 4)
		draw_rect(Rect2(x - 8, on.position.y - 13, 16, 14), INK)
		draw_string(font, Vector2(x - 8, on.position.y - 2), "AB"[k], HORIZONTAL_ALIGNMENT_CENTER, 16, 11, PAPER)
		for c in curves:
			var y := value_at(c, rulers[k])
			if is_finite(y) and on.has_point(Vector2(x, screen_y(y, c.side))): draw_circle(Vector2(x, screen_y(y, c.side)), 3, c.color)
	if _held == "box": draw_rect(Rect2(_from, Vector2.ZERO).expand(_mouse).intersection(on), Color(0.1, 0.4, 0.8, 0.6), false, 1)

## Where many points share a column of pixels, their lowest and highest are drawn. Points outside are cut off.
func _path(c: Dictionary) -> Array:
	var on := area()
	var out := []
	var run := PackedVector2Array()
	var x: PackedFloat64Array = c.x
	var y: PackedFloat64Array = c.y
	var first := _index(x, _out(span.x))
	var last := mini(_index(x, _out(span.y)) + 1, x.size() - 1)
	var dense := last - first > on.size.x * 3
	var column := -INF
	var low := 0.0
	var high := 0.0
	var gone := 0.0      # where the curve leaves the column
	for i in range(first, last + 1):
		if not is_finite(y[i]) or (log_x and x[i] <= 0): continue
		var at := Vector2(screen_x(x[i]), screen_y(y[i], c.side))
		if not dense:
			run.append(at)
			continue
		if floorf(at.x) == column:
			low = minf(low, at.y)
			high = maxf(high, at.y)
		else:
			if column > -INF: run.append_array([Vector2(column, high), Vector2(column, low), Vector2(column, gone)])
			column = floorf(at.x)
			run.append(Vector2(column, at.y))
			low = at.y
			high = at.y
		gone = at.y
	if dense and column > -INF: run.append_array([Vector2(column, high), Vector2(column, low)])
	for piece in Geometry2D.intersect_polyline_with_polygon(run, PackedVector2Array([on.position, Vector2(on.end.x, on.position.y), on.end, Vector2(on.position.x, on.end.y)])) if run.size() < 4000 and run.size() > 1 and _leaves(run, on) else [run]: out.append(piece)
	return out
static func _leaves(run: PackedVector2Array, on: Rect2) -> bool:
	for p in run: if not on.has_point(p): return true
	return false

func _ticks_x() -> Array:
	if not log_x or span.y - span.x < 1: return Array(ticks(span.x, span.y, maxi(2, int(area().size.x / 90)))).map(func(u): return [u, true])
	var out := []
	var by := maxi(1, ceili((span.y - span.x) * 60 / area().size.x))
	for d in range(floori(span.x), ceili(span.y) + 1):
		for k in range(1, 10):
			var u := d + log(k) / log(10)
			if u >= span.x and u <= span.y: out.append([u, k == 1 and posmod(d, by) == 0])
	return out

## Round numbers between two values.
static func ticks(from: float, to: float, most: int) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	if not (to > from): return out
	var raw := (to - from) / most
	var ten := pow(10, floorf(log(raw) / log(10)))
	var step := ten * 10
	for k in [1, 2, 5]: if ten * k >= raw * 0.999:
		step = ten * k
		break
	var i := ceilf(from / step)
	while i * step <= to and out.size() < 200:
		out.append(i * step)
		i += 1
	return out

static func label(v: float, unit: String, wide := 0.0) -> String:
	if not is_finite(v): return "-"
	if absf(v) < maxf(wide * 1e-6, 1e-18): v = 0
	return ("%s %s" % [String.num(snappedf(v, 0.001)).trim_suffix(".0"), unit]).strip_edges() if unit in ["dB", "°"] else Quantity.digits(v, 4) + " %" if unit == "%" else Quantity.text(v, unit) if v else "0 " + unit

# ---- Mouse ----
func _gui_input(event: InputEvent) -> void:
	if curves.is_empty(): return
	var on := area()
	if event is InputEventMouseMotion:
		_mouse = event.position
		match _held:
			"A", "B":
				rulers[0 if _held == "A" else 1] = value_x(clampf(event.position.x, on.position.x, on.end.x))
				rulers_moved.emit(self)
			"pan":
				var by: float = -event.relative.x / on.size.x * (span.y - span.x)
				span += Vector2(by, by)
				for side in 2:
					var up: float = event.relative.y / on.size.y * (heights[side].y - heights[side].x)
					heights[side] += Vector2(up, up)
				_paths.clear()
			"": mouse_default_cursor_shape = CURSOR_HSIZE if _ruler_at(event.position) else CURSOR_ARROW
		queue_redraw()
	elif event is InputEventMouseButton:
		if event.pressed: grab_focus()
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom(event.position, 1 / 1.25, event.ctrl_pressed)
			MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom(event.position, 1.25, event.ctrl_pressed)
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE: _held = "pan" if event.pressed else ""
			MOUSE_BUTTON_LEFT:
				if event.double_click: zoom_to_fit()
				elif event.pressed:
					_from = event.position
					_held = _ruler_at(event.position) if _ruler_at(event.position) else "box"
				else:
					if _held == "box": _show_box(Rect2(_from, Vector2.ZERO).expand(event.position).intersection(on))
					_held = ""
		queue_redraw()
	else: return
	accept_event()

func _ruler_at(at: Vector2) -> String:
	for k in 2: if not is_nan(rulers[k]) and absf(screen_x(rulers[k]) - at.x) < 6: return "AB"[k]
	return ""

func _zoom(at: Vector2, by: float, up: bool) -> void:
	var on := area()
	if up: for side in 2:
		var y: float = lerpf(heights[side].y, heights[side].x, (at.y - on.position.y) / on.size.y)
		heights[side] = (heights[side] - Vector2(y, y)) * by + Vector2(y, y)
	else:
		var u := span.x + (at.x - on.position.x) / on.size.x * (span.y - span.x)
		span = (span - Vector2(u, u)) * by + Vector2(u, u)
	_changed()

func _show_box(box: Rect2) -> void:
	if box.size.x < 6 or box.size.y < 6: return
	var on := area()
	var wide := span.y - span.x
	span = Vector2(span.x + (box.position.x - on.position.x) / on.size.x * wide, span.x + (box.end.x - on.position.x) / on.size.x * wide)
	for side in 2:
		var h: Vector2 = heights[side]
		heights[side] = Vector2(lerpf(h.y, h.x, (box.end.y - on.position.y) / on.size.y), lerpf(h.y, h.x, (box.position.y - on.position.y) / on.size.y))
	_changed()

## Puts the rulers at a third and two thirds, or takes them away.
func toggle_rulers() -> void:
	rulers = [value_x(area().position.x + area().size.x / 3), value_x(area().position.x + area().size.x * 2 / 3)] if is_nan(rulers[0]) else [NAN, NAN]
	rulers_moved.emit(self)
	queue_redraw()

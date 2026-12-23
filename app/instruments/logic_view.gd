class_name LogicView
extends Control
## Levels of wires over time, and under them what the decoders read. The wheel zooms, the right button moves, a click sets ruler A,
## with Shift ruler B, and a double click shows everything.

signal ruled

const ROW := 30.0
const NAMES := 130.0
const TOP := 24.0

var lines := []                    ## [{ name, first, times, color }], see LogicDecoder
var decoded := []                  ## [{ name, items }]
var ends := Vector2(0, 1)          ## of the recording, us
var hit := NAN                     ## the trigger, which is time 0
var span := Vector2(0, 1)          ## what is shown
var rulers := [NAN, NAN]
var message := ""
var _held := false

func show_all() -> void:
	span = ends
	queue_redraw()

func look_at(from: float, to: float) -> void:
	var wide := maxf((to - from) * 6, (ends.y - ends.x) / 1e5)
	if from < span.x or to > span.y or to - from > (span.y - span.x) or to - from < (span.y - span.x) / 40: span = Vector2((from + to - wide) / 2, (from + to + wide) / 2)
	rulers = [from, to]
	ruled.emit()
	queue_redraw()

func zero() -> float: return ends.x if is_nan(hit) else hit
func x_of(t: float) -> float: return NAMES + (t - span.x) / (span.y - span.x) * (size.x - NAMES)
func time_of(x: float) -> float: return span.x + (x - NAMES) / (size.x - NAMES) * (span.y - span.x)

func _gui_input(event: InputEvent) -> void:
	if lines.is_empty(): return
	if event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and event.pressed:
			var by := 0.8 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.25
			var at := time_of(event.position.x)
			var wide := clampf((span.y - span.x) * by, 0.01, (ends.y - ends.x) * 1.2)
			by = wide / (span.y - span.x)
			span = Vector2(at - (at - span.x) * by, at + (span.y - at) * by)
		elif event.button_index in [MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]: _held = event.pressed
		elif event.button_index == MOUSE_BUTTON_LEFT and event.double_click: span = ends
		elif event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.position.x > NAMES:
			rulers[int(event.shift_pressed)] = _edge_near(event.position)
			ruled.emit()
		else: return
		accept_event()
		queue_redraw()
	elif event is InputEventMouseMotion and _held:
		span -= Vector2.ONE * event.relative.x / (size.x - NAMES) * (span.y - span.x)
		queue_redraw()

## A click within 6 pixels of a change means that change.
func _edge_near(at: Vector2) -> float:
	var t := time_of(at.x)
	var row := int((at.y - TOP) / ROW)
	if row < 0 or row >= lines.size(): return t
	var times: PackedFloat64Array = lines[row].times
	var i := times.bsearch(t)
	for k in [i - 1, i]: if k >= 0 and k < times.size() and absf(x_of(times[k]) - at.x) < 6: return times[k]
	return t

func _draw() -> void:
	var font := get_theme_default_font()
	draw_rect(Rect2(Vector2.ZERO, size), PlotView.PAPER)
	if lines.is_empty():
		draw_string(font, Vector2(0, size.y / 2), message, HORIZONTAL_ALIGNMENT_CENTER, size.x, 13, PlotView.INK)
		return
	for t in PlotView.ticks(span.x - zero(), span.y - zero(), maxi(2, int((size.x - NAMES) / 110))):
		var x := x_of(t + zero())
		if x < NAMES: continue
		draw_line(Vector2(x, TOP), Vector2(x, size.y), PlotView.LINES)
		draw_string(font, Vector2(x - 50, 15), Quantity.text(snappedf(t, 1e-6) * 1e-6, "s"), HORIZONTAL_ALIGNMENT_CENTER, 100, 11, PlotView.INK)
	for i in lines.size(): _draw_line(font, i)
	for i in decoded.size(): _draw_items(font, decoded[i], TOP + ROW * (lines.size() + i))
	if not is_nan(hit) and x_of(hit) > NAMES: draw_dashed_line(Vector2(x_of(hit), TOP), Vector2(x_of(hit), size.y), Color("c00000"), 1, 3)
	for k in 2: if not is_nan(rulers[k]) and x_of(rulers[k]) > NAMES:
		var x := x_of(rulers[k])
		draw_dashed_line(Vector2(x, TOP), Vector2(x, size.y), PlotView.INK, 1, 4)
		draw_rect(Rect2(x - 7, TOP - 1, 14, 13), PlotView.INK)
		draw_string(font, Vector2(x - 7, TOP + 9), "AB"[k], HORIZONTAL_ALIGNMENT_CENTER, 14, 10, PlotView.PAPER)

func _draw_line(font: Font, i: int) -> void:
	var line: Dictionary = lines[i]
	var y := TOP + ROW * i
	var ink: Color = line.color
	draw_string(font, Vector2(6, y + 19), line.name, HORIZONTAL_ALIGNMENT_LEFT, NAMES - 12, 12, ink.darkened(0.2))
	draw_line(Vector2(0, y + ROW), Vector2(size.x, y + ROW), PlotView.LINES)
	var times: PackedFloat64Array = line.times
	var from := maxf(span.x, ends.x)
	var to := minf(span.y, ends.y)
	var k := times.bsearch(from, false)
	var level: int = (line.first + k) & 1
	var x := x_of(from)
	var last := x_of(to)
	var heights := [y + ROW - 6, y + 7]
	while x < last:
		var next := x_of(times[k]) if k < times.size() and times[k] < to else last
		if next - x < 1.0 and next < last:          # many changes in one pixel: one solid piece
			var solid := x
			while k < times.size() and x_of(times[k]) - solid < 1.5 and times[k] < to:
				solid = x_of(times[k])
				k = maxi(k + 1, times.bsearch(time_of(solid + 1), false))
			solid = maxf(solid, x + 1)
			draw_rect(Rect2(x, y + 7, solid - x, ROW - 13), ink)
			level = (line.first + k) & 1
			x = solid
			continue
		draw_line(Vector2(x, heights[level]), Vector2(next, heights[level]), ink, 1.5)
		if next < last: draw_line(Vector2(next, y + 7), Vector2(next, y + ROW - 6), ink, 1)
		level ^= 1
		k += 1
		x = next

func _draw_items(font: Font, row: Dictionary, y: float) -> void:
	draw_string(font, Vector2(6, y + 19), row.name, HORIZONTAL_ALIGNMENT_LEFT, NAMES - 12, 12, PlotView.INK)
	draw_line(Vector2(0, y + ROW), Vector2(size.x, y + ROW), PlotView.LINES)
	var items: Array = row.items
	var first: int = items.bsearch_custom(span.x, func(a, t): return a.to < t)
	var free := NAMES
	for i in range(first, items.size()):
		var it: Dictionary = items[i]
		if it.from > span.y: break
		var a := maxf(NAMES, x_of(it.from))
		var b := x_of(it.to)
		var color := Color("c00000") if it.bad else Color("2c8f3a") if it.frame else Color("1f6fb4")
		if b - a < 1.5:
			if a >= free:
				draw_line(Vector2(a, y + 5), Vector2(a, y + ROW - 5), color, 1.5)
				free = a + 1
			continue
		draw_rect(Rect2(a, y + 6, b - a, ROW - 12), Color(color, 0.14))
		draw_rect(Rect2(a, y + 6, b - a, ROW - 12), color, false, 1)
		if b - a > 22: draw_string(font, Vector2(a + 3, y + 19), it.text, HORIZONTAL_ALIGNMENT_CENTER, b - a - 6, 11, color.darkened(0.35))

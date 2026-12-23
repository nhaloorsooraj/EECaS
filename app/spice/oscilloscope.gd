class_name Oscilloscope
extends Window
## Shows voltages of the running circuit, sampled by the emulator that calculates it (engines/api/scope.c). A click on a wire or on a
## pin of the schematic measures there.

const CHANNELS := 4
const SAMPLES := 2000
const SPANS := [10.0, 20.0, 50.0, 100.0, 200.0, 500.0, 1e3, 2e3, 5e3, 1e4, 2e4, 5e4, 1e5, 2e5, 5e5, 1e6]      # microseconds
## Without a trigger the picture comes after this time, in seconds of the circuit, and at least after two spans.
const PATIENCE := 0.1

var host: PartHost
var sheet: Sheet
var probes := [null, null, null, null]      ## a Pin for each channel
var _next := 0                              # channel that the next click fills
var _armed: EmuClient = null
var _session := -1
var _measured := []                         # channels in the emulator's order
var _still := {}                            # channel -> volts of a supply
var _again := 0.0
var _running := true

func _ready() -> void:
	for s in SPANS: %Span.add_item(Quantity.text(s * 1e-6, "s"))
	%Span.select(9)
	for k in CHANNELS:
		%Trigger.add_item("Channel %d" % (k + 1))
		var row: Button = %Probes.get_child(k)
		row.add_theme_color_override("font_color", PlotView.COLORS[k])
		row.add_theme_color_override("font_pressed_color", PlotView.COLORS[k])
		row.add_theme_color_override("font_hover_color", PlotView.COLORS[k])
		row.pressed.connect(_choose.bind(k))
	%Plot.message = "Click a wire or a pin on the schematic"
	visibility_changed.connect(_on_shown)
	_show_probes()

func open() -> void:
	popup()
	_again = 0

## The engine calculates everything only while someone looks.
func _on_shown() -> void:
	if host: host.watch_all(self, visible)
	set_process(visible)
	_armed = null

func _choose(k: int) -> void:
	_next = k
	_show_probes()

func probe(items: Array) -> void:
	if not visible or items.size() != 1: return
	if items[0] is Wire: for pin: Pin in sheet.pins(): if pin.net == items[0].net: return measure(pin)
	if items[0] is PartNode and items[0].is_drawn_only() and items[0].pins: measure(items[0].pins.values()[0])

func measure(pin: Pin) -> void:
	for k in CHANNELS: if is_instance_valid(probes[k]) and probes[k].net == pin.net: return _choose(k)
	probes[_next] = pin
	_next = (_next + 1) % CHANNELS
	_changed()

func _on_clear() -> void:
	probes.fill(null)
	_next = 0
	%Plot.curves = []
	%Values.show_curves(%Plot)
	_changed()

func _changed() -> void:
	_armed = null
	_again = 0
	_show_probes()

func _show_probes() -> void:
	for k in CHANNELS:
		var row: Button = %Probes.get_child(k)
		row.text = "%d   %s" % [k + 1, _name(k) if is_instance_valid(probes[k]) else "-"]
		row.set_pressed_no_signal(k == _next)

func _name(k: int) -> String:
	return sheet.net_title(probes[k].net)

func _process(dt: float) -> void:
	if not host or not sheet: return
	if _armed:
		if not _armed.is_open or _armed.session != _session: _armed = null
		else:
			var got := _armed.read_scope()
			if got:
				_armed = null
				_again = 0.05
				_show_traces(got)
				if %Mode.selected == 2: _run(false)
		return
	_again -= dt
	if _running and _again <= 0: _arm()

func _arm() -> void:
	var names := []
	var emu: EmuClient = null
	_measured = []
	_still = {}
	_again = 0.2
	for k in CHANNELS:
		if not is_instance_valid(probes[k]) or not probes[k].is_inside_tree(): continue
		var at := host.probe(probes[k].node)
		if at.is_empty():
			_still[k] = probes[k].volts
			continue
		if emu and at[0] != emu: continue
		emu = at[0]
		_measured.append(k)
		names.append(at[1])
	_show_probes()
	if not emu:
		%State.text = "Nothing to measure" if _still.is_empty() else "Constant"
		if _still: _show_traces({ "hit": -1, "traces": [] })
		return
	var span: float = SPANS[%Span.selected]
	var wait := maxf(PATIENCE * 1e6, span * 2) if %Mode.selected == 0 else 1e15
	if not emu.start_scope(span / SAMPLES, SAMPLES, _measured.find(%Trigger.selected), Quantity.read(%Level.text, "V"), [1, -1, 0][%Edge.selected], wait, names): return
	_armed = emu
	_session = emu.session
	if %Mode.selected: %State.text = "Waiting for the trigger"

func _show_traces(got: Dictionary) -> void:
	var step: float = SPANS[%Span.selected] * 1e-6 / SAMPLES
	var x := PackedFloat64Array()
	x.resize(SAMPLES)
	for i in SAMPLES: x[i] = (i - (got.hit if got.hit >= 0 else 0)) * step
	var out := []
	for i in got.traces.size(): out.append(_curve(_measured[i], x, got.traces[i]))
	for k in _still: if not is_nan(_still[k]):
		var flat := PackedFloat64Array()
		flat.resize(SAMPLES)
		flat.fill(_still[k])
		out.append(_curve(k, x, flat))
	var view: PlotView = %Plot
	var wide := Vector2(x[0], x[-1])
	var fresh: bool = view.curves.size() != out.size() or not view.has_meta("wide") or view.get_meta("wide") != wide.y - wide.x
	view.set_meta("wide", wide.y - wide.x)
	view.curves = out
	if fresh: view.zoom_to_fit()
	else:      # a height that jumps with every picture is hard to read
		var was: Vector2 = view.heights[0]
		view.fit_heights()
		var now: Vector2 = view.heights[0]
		if now.x >= was.x and now.y <= was.y and now.y - now.x > (was.y - was.x) * 0.6: view.heights[0] = was
	%Values.show_curves(view)
	%State.text = "Triggered" if got.hit >= 0 else "Running freely" if got.traces else "Constant"

func _curve(k: int, x: PackedFloat64Array, y: PackedFloat64Array) -> Dictionary:
	return { "name": "%d  %s" % [k + 1, _name(k)], "x": x, "y": y, "unit": "V", "color": PlotView.COLORS[k], "side": 0 }

func _on_run() -> void: _run(not _running)
func _run(on: bool) -> void:
	_running = on
	_armed = null
	_again = 0
	%Run.text = "Stop" if on else "Run"
	if not on: %State.text = "Stopped"

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

class_name Probes
extends Node2D
## Marks on the sheet that show a voltage, a current or a power while it is simulated. Black numbers come from the digital
## simulation, blue ones from the last run of SPICE. They are kept in Sheet.probes: { kind, points: [{ at, ref, pin }] }.

# === CONTROL KNOBS ===
const EVERY := 0.1                    ## seconds between two readings
const OFFSET := Vector2(16, -26)      ## from the point to the box
const COLORS := { "V": Color("a01515"), "D": Color("b06000"), "I": Color("0055a5"), "P": Color("007000") }
const SPICE_COLOR := Color("0055a5")
const TITLES := { "V": "Voltage", "D": "Voltage difference", "I": "Current", "P": "Power" }

var spice := Callable()      ## formula -> text of its value in the last run, or ""
var net_name := Callable()   ## pin -> name of its net in SPICE
var _wait := 0.0
var _boxes := []             # rectangles of what is drawn, for removing one

func _sheet() -> Sheet: return get_parent().get_parent().sheet

func _process(dt: float) -> void:
	_wait -= dt
	if _wait > 0 or not is_visible_in_tree(): return
	_wait = EVERY
	if not _boxes.is_empty() or _sheet() and not _sheet().probes.is_empty(): queue_redraw()

func _draw() -> void:
	_boxes.clear()
	if not _sheet(): return
	for probe in _sheet().probes:
		var ends: Array = probe.points.map(func(p): return _place(p))
		var color: Color = COLORS[probe.kind]
		var lines := reading(probe)
		var width := 0.0
		for l in lines: width = maxf(width, Palette.FONT.get_string_size(l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x)
		var box := Rect2(ends[0] + OFFSET, Vector2(width + 10, 14 * lines.size() + 2))
		_boxes.append(box)
		for i in ends.size():
			draw_line(ends[i], box.position + Vector2(4, box.size.y), color, 1.4, true)
			draw_circle(ends[i], 3.2, color if i == 0 else Color.WHITE, true, -1, true)
			if i: draw_arc(ends[i], 3.2, 0, TAU, 16, color, 1.4, true)
		draw_rect(box, Color.WHITE)
		draw_rect(box, color, false, 1.2)
		for i in lines.size(): draw_string(Palette.FONT, box.position + Vector2(5, 12 + 14 * i), lines[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, lines[i][1])

## A probe at a pin follows its part.
func _place(point: Dictionary) -> Vector2:
	var pin := _pin(point)
	if pin: return pin.sheet_position()
	var part := _part(point)
	return part.position if part else point.at

func _part(point: Dictionary) -> PartNode: return _sheet().get_node_or_null("Parts/" + point.ref) as PartNode if point.ref else null
func _pin(point: Dictionary) -> Pin:
	var part := _part(point)
	return part.pins.get(point.pin) if part and point.pin else null

## Any pin of the net that the probe touches.
func _net_pin(point: Dictionary) -> Pin:
	var own := _pin(point)
	if own: return own
	for w: Wire in _sheet().wires(): if w.segment_at(point.at, 4) >= 0:
		for pin in _sheet().pins(): if pin.net == w.net: return pin
	return null

func index_at(at: Vector2) -> int: return _boxes.find_custom(func(b): return b.has_point(at))

# ---- What it shows ----
## [[text, color]]
func reading(probe: Dictionary) -> Array:
	var out := []
	var live := _live(probe)
	if live: out.append([live, Color.BLACK])
	var text: String = spice.call(formula(probe)) if spice.is_valid() and formula(probe) else ""
	if text: out.append(["SPICE " + text, SPICE_COLOR])
	return out if out else [["%s: run SPICE" % TITLES[probe.kind] if probe.kind in ["I", "P"] or _sheet().schematic else "not connected", Color("707070")]]

func _live(probe: Dictionary) -> String:
	if _sheet().schematic: return ""
	var value := NAN
	match probe.kind:
		"V", "D":
			var pins: Array = probe.points.map(_net_pin)
			if null in pins: return ""
			value = pins[0].volts - (pins[1].volts if pins.size() > 1 else 0.0)
			if is_nan(value): return "open"
			return PlotView.label(snappedf(value, 0.001), "V")
		"I": value = current(_pin(probe.points[0]))
		"P":
			var part := _part(probe.points[0])
			if part and part.pins.size() == 2: value = (part.pins.values()[0].volts - part.pins.values()[1].volts) * current(part.pins.values()[0])
	return "" if is_nan(value) else PlotView.label(0.0 if absf(value) < 1e-9 else value, "A" if probe.kind == "I" else "W")

## Into this pin, or NAN. The digital simulation has voltages only, so a resistor has to be in the same path.
func current(pin: Pin) -> float:
	if not pin: return NAN
	var part := pin.part()
	var own := _through(part, pin)
	if not is_nan(own): return own
	if part.pins.size() == 2:      # what goes in on one side comes out on the other
		for p: Pin in part.pins.values():
			var i := _beside(p)
			if not is_nan(i): return i if p == pin else -i
		return NAN
	return _beside(pin)

## The current from the only resistor on the pin's net.
func _beside(pin: Pin) -> float:
	var on := _sheet().pins().filter(func(p): return p.net == pin.net and p != pin and not p.part().is_drawn_only())
	return -_through(on[0].part(), on[0]) if on.size() == 1 else NAN

static func _through(part: PartNode, pin: Pin) -> float:
	var list := part.resistors()
	if part is CustomPart and part.is_model() and part.model == "R":
		var main: Array = ModelLibrary.all().R.params[0]
		list = [[part.model_pins()[0], part.model_pins()[1], Sheet.ohms(str(part.params.get(main[0], main[1])))]]
	for r in list:
		if String(pin.name) not in [r[0], r[1]] or r[2] <= 0: continue
		var other: Pin = part.pins[r[1] if String(pin.name) == r[0] else r[0]]
		return (pin.volts - other.volts) / r[2]
	return NAN

## The same as a formula for the plots.
func formula(probe: Dictionary) -> String:
	if not net_name.is_valid(): return ""
	if probe.kind in ["V", "D"]:
		var names: Array = probe.points.map(func(p): return net_name.call(_net_pin(p)) if _net_pin(p) else "")
		if "" in names: return ""
		return "V(%s)" % names[0] if names.size() == 1 else "V(%s)" % names[0] if names[1] == "0" else "-V(%s)" % names[1] if names[0] == "0" else "V(%s)-V(%s)" % names
	var part := _part(probe.points[0])
	if not part: return ""
	if probe.kind == "I": return "I(%s)" % part.package_ref()
	if part.pins.size() != 2: return "P(%s)" % part.package_ref()
	var ends := part.pins.values().map(func(p): return "V(%s)" % net_name.call(p)).map(func(n): return "0" if n == "V(0)" else n)
	return "(%s-%s)*I(%s)" % [ends[0], ends[1], part.package_ref()]

class_name PartHost
extends RefCounted
## Runs what is more than a switch or a resistor: custom parts with a program of their own, and circuits with parts of
## the IC engine (engines/icsim/). The emulator of the board they are wired to runs them, so they see every edge of its pins.
## What has no board runs in an emulator with an empty chip.

var bench := EmuClient.new()      ## the empty chip

## The engine calculates the whole circuit, not only what is wired to its parts. The oscilloscope and the logic analyser need it.
var whole := false
var _watchers := {}
func watch_all(who: Object, on: bool) -> void:
	if on: _watchers[who] = true
	else: _watchers.erase(who)
	whole = not _watchers.is_empty()

var _work := []                   # { emu, first: device number of the first part, parts, nets: net -> node, others: live parts, chips, circuit: node -> its pins, pads: node -> GPIO }

## Sends the parts what the circuit puts on their nets now.
func refresh(sheet: Sheet) -> void:
	for work in _work:
		if work.nets.is_empty(): continue
		var levels := sheet.levels_without(work.others) if work.parts else {}
		var text := PackedStringArray()
		for net in work.nets:
			var node: int = work.nets[net]
			# The engine knows its nets itself, but not what another board does there.
			var volts: float = sheet.driven_without(node, work.others) if work.circuit.has(node) else levels.get(node, NAN)
			text.append("%d:%s" % [net, "-" if is_nan(volts) else "%.3f" % volts])
		work.emu.set_nets(" ".join(text))

## Gives every part to an emulator. `displays`: emulator -> device lines of its displays.
func update(sheet: Sheet, displays: Dictionary) -> void:
	_work.clear()
	var programmed := sheet.parts().filter(func(p): return p is CustomPart and p.is_programmed())
	for p: CustomPart in programmed: if not p.has_power(): p.show_state({})
	programmed = programmed.filter(func(p): return p.has_power())
	var picos := sheet.picos().filter(func(p): return p.board.emu.is_open)
	var chips := sheet.parts().filter(func(p): return p is CustomPart and p.is_model())
	var busy: bool = programmed or chips or whole
	var fixed := sheet.fixed_nodes(programmed + picos) if busy else {}
	var elements := _elements(sheet, fixed, programmed + picos) if chips or whole else []
	var circuit := {}
	for e in elements: for n in e.nodes: if n >= 0 and not fixed.has(n): circuit[n] = []
	var nets := _join_resistors(sheet, fixed, circuit) if busy else []
	# Everything on a common net belongs together, except over ground and supplies. After the nodes come the parts.
	var count := sheet.node_count()
	var group := range(count + programmed.size() + elements.size()) if busy else []
	for i in programmed.size():
		for pin: Pin in programmed[i].pins.values():
			if not fixed.has(pin.node): Sheet._join(group, Sheet._root(nets, pin.node), count + i)
	for i in elements.size():
		for n in elements[i].nodes: if circuit.has(n): Sheet._join(group, n, count + programmed.size() + i)
	for pico in picos:
		var gpio := {}
		for p in pico.gpio: gpio.get_or_add(Sheet._root(nets, pico.pins[p].node) if nets else 0, pico.gpio[p])
		var near := {}      # groups on this board
		if busy: for n in gpio: if not fixed.has(n): near[Sheet._root(group, n)] = true
		var mine := []
		for i in programmed.size():
			if programmed[i] and near.has(Sheet._root(group, count + i)):
				mine.append(programmed[i])
				programmed[i] = null
		var wired := []
		for i in elements.size():
			if elements[i] and near.has(Sheet._root(group, count + programmed.size() + i)):
				wired.append(elements[i])
				elements[i] = null
		_give(sheet, pico.board.emu, displays.get(pico.board.emu, PackedStringArray()), mine, wired, gpio, nets, fixed, [pico])
		for p in pico.gpio: _work[-1].pads[pico.pins[p].node] = pico.gpio[p]
	var rest := programmed.filter(func(p): return p != null)
	var loose := elements.filter(func(e): return e != null)
	if (rest or loose) and not bench.is_open: bench.open_firmware("")
	if bench.is_open: _give(sheet, bench, PackedStringArray(), rest, loose, {}, nets, fixed, [])

func _give(sheet: Sheet, emu: EmuClient, lines: PackedStringArray, parts: Array, elements: Array, gpio: Dictionary, nets: Array, fixed: Dictionary, with: Array) -> void:
	var before := lines.size()
	var names := {}
	for part: CustomPart in parts:
		var wires := PackedStringArray()
		for pin: Pin in part.pins.values():
			var net := Sheet._root(nets, pin.node)
			names[net] = pin.node
			wires.append("%d:%d" % [net, gpio.get(net, -1)])
		lines.append("part %.2f %s %s %s" % [part.supply(), ",".join(wires), String(part.name).uri_encode(), part.encoded()])
	var circuit := {}
	if elements: lines.append(_circuit(sheet, elements, gpio, fixed, with, names, circuit))
	emu.set_devices(";".join(lines))
	for i in parts.size():
		var values: Dictionary = parts[i].input_values()
		for input in values: emu.set_input(before + i, input, values[input])
	var chips := elements.map(func(e): return e.part).filter(func(p): return p is CustomPart and p.is_model())
	_work.append({ "sheet": sheet, "emu": emu, "first": before, "parts": parts, "nets": names, "others": with + parts, "chips": chips, "circuit": circuit, "pads": {} })

## Shows what the parts did. `pictures`: also fetch their screens.
func show(pictures: bool) -> void:
	for work in _work: work.sheet.measured.clear()
	for work in _work:
		if work.parts.is_empty() and work.circuit.is_empty() or not work.emu.is_open: continue
		var states: Dictionary = work.emu.read_parts()
		for i in work.parts.size():
			var part: CustomPart = work.parts[i]
			part.show_state(states.get(str(work.first + i), {}))
			if pictures and part.has_screen(): part.show_frame(work.emu.read_frame(work.first + i))
		var result: Dictionary = states.get("circuit", { "nets": {}, "parts": {} })
		for chip: CustomPart in work.chips:
			chip.show_values(result.parts.get(String(chip.name).uri_encode(), {}))
			var others := _partners(work.sheet, chip)
			for other in others: hear(other, chip.said)
			if others: chip.said.clear()
		for node in work.circuit:
			var volts = result.nets.get(str(node))
			if volts != null: for pin in work.circuit[node]: work.sheet.measured[pin] = volts

## The Bluetooth modules that this one talks to. Each board can have an emulator of its own, so what they send goes through here.
static func _partners(sheet: Sheet, chip: CustomPart) -> Array:
	var to: String = str(chip.get("param_talks_to")) if chip.model == "HC-05" else ""
	return sheet.parts().filter(func(p): return p != chip and p is CustomPart and p.is_model() and p.model == "HC-05" and p.get("param_talks_to") == to and p.has_power()) if to.begins_with("module") else []

## Does an emulator have this chip?
func knows(part: CustomPart) -> bool: return _work.any(func(w): return part in w.chips and w.emu.is_open)

## What the user says to a chip, such as the text typed on a phone.
func hear(part: CustomPart, bytes: PackedByteArray) -> void:
	for work in _work: if part in work.chips: work.emu.hear(String(part.name).uri_encode(), bytes)

func uses_bench() -> bool: return bench.is_open and _work.any(func(w): return w.emu == bench and (w.parts or w.circuit))

## Where the voltage of a node can be measured: [emulator, its name there], empty if nothing calculates it.
func probe(node: int) -> Array:
	for work in _work: if work.circuit.has(node): return [work.emu, "n%d" % node]
	for work in _work: if work.pads.has(node): return [work.emu, "g%d" % work.pads[node]]
	return []

# ---- The IC engine ----
## What the engine needs to know: every chip, and everything else it is wired to. { name, model, params, nodes, part }
func _elements(sheet: Sheet, fixed: Dictionary, live: Array) -> Array:
	var all := []
	for p: PartNode in sheet.parts():
		var model := p.engine_model()
		if model and "talks_to=module" in model[1] and _partners(sheet, p).is_empty(): model[1] = model[1].replace("talks_to=" + p.get("param_talks_to"), "talks_to=nobody")
		if model: all.append({ "name": String(p.name).uri_encode(), "model": model[0], "params": model[1], "part": p,
			"nodes": model[2].map(func(pin): return p.pin_of(pin).node if pin else -1) })
	for i in sheet.links.size():
		var l: Array = sheet.links[i]
		all.append({ "name": "link%d" % i, "model": "R", "params": "ohms=%f" % l[2], "nodes": [l[0], l[1]], "part": null })
	for p in sheet.pulls():      # pull-ups of modules
		if p[2] not in live: all.append({ "name": "pull%d" % all.size(), "model": "PULL", "params": "volts=%f;ohms=%f" % [p[1], p[4]], "nodes": [p[0]], "part": null })
	var wired := range(sheet.node_count())
	for e in all:
		var own: Array = e.nodes.filter(func(n): return n >= 0 and not fixed.has(n))
		for n in own: Sheet._join(wired, n, own[0])
	var with_chip := {}
	for e in all: if e.part is CustomPart and e.part.is_model():
		for n in e.nodes: if n >= 0: with_chip[Sheet._root(wired, n)] = true
	if whole: return all.filter(func(e): return e.nodes.any(func(n): return n >= 0 and not fixed.has(n)))
	return all.filter(func(e): return e.part is CustomPart and e.part.is_model() \
		or e.nodes.any(func(n): return n >= 0 and not fixed.has(n) and with_chip.has(Sheet._root(wired, n))))

## The circuit as text, see icsim_read() in engines/icsim/include/icsim.h. Fills `circuit`: node -> its pins.
func _circuit(sheet: Sheet, elements: Array, gpio: Dictionary, fixed: Dictionary, with: Array, names: Dictionary, circuit: Dictionary) -> String:
	var text := PackedStringArray()
	var supplies := {}
	var order := []
	for e in elements:
		var nets: Array = e.nodes.map(func(n): return "-" if n < 0 else "n%d" % n)
		order.append("part %s %s %s %s" % [e.name, e.model, e.params if e.params else "-", ",".join(nets)])
		for n in e.nodes:
			if fixed.has(n): supplies[n] = fixed[n]
			elif n >= 0: circuit[n] = []
	for n in supplies: text.append("fix n%d %.3f" % [n, supplies[n]])
	for pin in sheet.pins():
		if not circuit.has(pin.node): continue
		circuit[pin.node].append(pin)
		var part := pin.part()
		if "board" in part and part not in with and pin.name in part.live_pins(): names[pin.node] = pin.node
	var wires := PackedStringArray()
	for n in circuit:
		if gpio.has(n): text.append("part P%d PORT - n%d" % [n, n])
		if names.has(n): text.append("part X%d PORT - n%d" % [n, n])
		if gpio.has(n) or names.has(n): wires.append("%d:%d" % [n, gpio.get(n, -1)])
	return "circuit %s %s" % [",".join(wires) if wires else "-", "\n".join(text + PackedStringArray(order)).uri_encode()]

## A resistor in a signal line must not slow the signal down, so its two ends count as one net here:
## when nothing else holds the far end, or what holds it is weaker. Returns parents for Sheet._root().
## The IC engine calculates with the real resistors of its `circuit`.
static func _join_resistors(sheet: Sheet, fixed: Dictionary, circuit: Dictionary) -> Array:
	var nets := range(sheet.node_count())
	var at := {}
	for l in sheet.links:
		if circuit.has(l[0]) or circuit.has(l[1]): continue
		for i in 2: at.get_or_add(l[i], []).append([l[1 - i], l[2]])
	for node in at:
		if fixed.has(node): continue
		var signals: Array = at[node].filter(func(r): return not fixed.has(r[0]))
		var held: float = at[node].reduce(func(sum, r): return sum + (1.0 / r[1] if fixed.has(r[0]) else 0.0), 0.0)
		if signals.size() == 1 and signals[0][1] * held < 1.2: Sheet._join(nets, node, signals[0][0])
	return nets

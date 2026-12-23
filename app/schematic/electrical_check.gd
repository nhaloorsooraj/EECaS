class_name ElectricalCheck
## Looks for mistakes in a drawing that can be seen without running it, as KiCad's electrical rules check does.

## Boards, with the pins that supply others.
const BOARDS := { "res://components/pico.tscn": { "3V3": 3.3, "ADC_VREF": 3.3, "VBUS": 5.0, "VSYS": 5.0 },
	"res://components/arduino_uno.tscn": { "3V3": 3.3, "5V": 5.0, "IOREF": 5.0 }, "res://components/arduino_nano.tscn": { "3V3": 3.3, "5V": 5.0 },
	"res://components/arduino_mega.tscn": { "3V3": 3.3, "5V": 5.0, "5V_2": 5.0, "5V_3": 5.0, "IOREF": 5.0 }, "res://components/arduino_leonardo.tscn": { "3V3": 3.3, "5V": 5.0, "IOREF": 5.0 }, "res://components/arduino_micro.tscn": { "3V3": 3.3, "5V": 5.0 } }
## Parts with more pins than this usually leave some of them free.
const SMALL := 3

## [{ text, at, parts, warning }], errors first. `parts` are references.
static func run(sheet: Sheet) -> Array:
	var out := []
	var nets := CircuitSync.nets_of(sheet)
	for net: Dictionary in nets.values(): _check_net(net, out)
	for part: PartNode in CircuitSync.real_parts(sheet).values(): _check_pins(part, nets, out)
	_check_labels(sheet, nets, out)
	_check_wires(sheet, out)
	var errors := out.filter(func(p): return not p.warning)
	return errors + out.filter(func(p): return p.warning)

static func _report(out: Array, text: String, at: Vector2, parts: Array, warning := false) -> void:
	out.append({ "text": text, "at": at, "parts": parts, "warning": warning })

static func _title(pin: Pin) -> String: return "%s pin %s" % [pin.part().name, pin.label if pin.label else String(pin.name)]

## input, output, both, passive, supply or ground, as the IC engine calls them. "" if it is not known.
static func kind(pin: Pin) -> String:
	var part := pin.part()
	if part is KicadPart:
		return { "bidirectional": "both", "tri_state": "both", "power_in": "ground" if part.roles[String(pin.name)] == "Ground" else "supply", "power_out": "output", "open_collector": "", "open_emitter": "", "unspecified": "", "free": "", "no_connect": "" }.get(pin.type, pin.type)
	if BOARDS.has(part.component()):
		return "ground" if "GND" in pin.name else "source" if BOARDS[part.component()].has(String(pin.name)) else ""
	if not part is CustomPart: return "passive"
	if part.is_model():
		var i: int = part.model_pins().find(String(pin.name))
		return ModelLibrary.all()[part.model].pins[i][1] if i >= 0 else ""
	var role: String = part.roles.get(String(pin.name), "")
	return { "Ground": "ground", "Supply": "supply", "3.3 V out": "source", "5 V out": "source", "Output": "output" }.get(role, "")

## The voltage that a pin holds its net at, or NAN.
static func _level(pin: Pin) -> float:
	match kind(pin):
		"ground": return 0.0
		"source":
			if BOARDS.has(pin.part().component()): return BOARDS[pin.part().component()][String(pin.name)]
			return 3.3 if pin.part().roles[String(pin.name)] == "3.3 V out" else 5.0
	return NAN

static func _is_wired(net: Dictionary) -> bool: return net.pins.size() + net.power.size() + net.labels.size() > 1

static func _check_net(net: Dictionary, out: Array) -> void:
	if not _is_wired(net): return
	var levels := []          # [volts, title, position, part]
	for symbols in net.power.values():
		var p: PartNode = symbols[0]
		if not is_nan(p.get("voltage")): levels.append([float(p.get("voltage")), p.net_name(), p.position, String(p.name)])
	for pin: Pin in net.pins.values():
		if not is_nan(_level(pin)): levels.append([_level(pin), _title(pin), pin.sheet_position(), String(pin.part().name)])
	for l in levels:
		# VBUS and VSYS may be joined to any supply, but not to ground.
		if absf(l[0] - levels[0][0]) < 0.4 or minf(l[0], levels[0][0]) > 0.4 and [l, levels[0]].any(func(x): return x[1].ends_with("VSYS")): continue
		_report(out, "%s and %s are joined" % [levels[0][1], l[1]], l[2], [levels[0][3], l[3]])
		break
	var signals: Array = net.pins.values().filter(func(p): return BOARDS.has(p.part().component()) and kind(p) == "" and not String(p.name) in ["RUN", "RESET", "RESET2", "3V3_EN", "AREF", "VIN"])
	var weak := signals.filter(func(p): return p.part().component().ends_with("pico.tscn"))
	if weak and weak.size() < signals.size():
		var strong: Pin = signals.filter(func(p): return p not in weak)[0]
		_report(out, "%s works with 5 V, %s only takes 3.3 V: put a level shifter or a divider between them" % [_title(strong), _title(weak[0])], weak[0].sheet_position(), [String(strong.part().name), String(weak[0].part().name)], true)
	var outputs: Array = net.pins.values().filter(func(p): return kind(p) == "output")
	if outputs.size() > 1: _report(out, "Two outputs are joined: %s and %s" % [_title(outputs[0]), _title(outputs[1])], outputs[1].sheet_position(), outputs.map(func(p): return String(p.part().name)), true)
	var supplies: Array = net.pins.values().filter(func(p): return kind(p) == "supply")
	# A battery or a regulator counts as a source, also one that the workbench does not know.
	var fed: bool = levels.any(func(l): return l[0] > 0.4) or net.pins.values().any(func(p): return kind(p) in ["output", "passive", "both", ""]) or not net.power.is_empty()
	if supplies and not fed: _report(out, "%s gets no power" % _title(supplies[0]), supplies[0].sheet_position(), supplies.map(func(p): return String(p.part().name)))

static func _check_pins(part: PartNode, nets: Dictionary, out: Array) -> void:
	var ref := String(part.name)
	var marked: Array = part.get_parent().get_parent().notes().filter(func(n): return n.is_no_connect())
	var free := part.pins.values().filter(func(p): return not _is_wired(nets[p.net]) and p.type != "no_connect" and not marked.any(func(n): return n.position.distance_to(p.sheet_position()) < Sheet.SNAP))
	if free.size() == part.pins.size():
		if free: _report(out, "%s is not connected" % ref, part.position, [ref], true)
		return
	if BOARDS.has(part.component()): return
	for need in ["supply", "ground"]:
		var all := part.pins.values().filter(func(p): return kind(p) == need)
		if all and all.all(func(p): return p in free): _report(out, "%s is not connected, %s needs it to work" % [_title(all[0]), ref], all[0].sheet_position(), [ref])
	for pin: Pin in free:
		if kind(pin) == "input" or part.pins.size() <= SMALL and kind(pin) not in ["supply", "ground"]: _report(out, "%s is not connected" % _title(pin), pin.sheet_position(), [ref], true)

static func _check_labels(sheet: Sheet, nets: Dictionary, out: Array) -> void:
	var names := {}
	for p: PartNode in sheet.parts():
		if CircuitSync.is_real(p): continue
		if p is SheetBlock:
			for pin: Pin in p.pins.values(): names.get_or_add(p.pin_net(pin), []).append(p)
			continue
		if p.pins.is_empty() or p.pin_net(p.pins.values()[0]) == "": continue        # a flag, or the label of a bus
		names.get_or_add(p.net_name(), []).append(p)
		var alone: bool = nets[p.pins.values()[0].net].pins.is_empty()
		if alone: _report(out, "%s is not connected to a part" % p.net_name(), p.position, [String(p.name)], true)
	for n in names:
		if n == "" or names[n].size() > 1 or CircuitSync.is_power(names[n][0]) or names[n][0] is SheetLabel and names[n][0].kind == "Local": continue
		_report(out, "The label %s is there only once" % n, names[n][0].position, [String(names[n][0].name)], true)

static func _check_wires(sheet: Sheet, out: Array) -> void:
	for w: Wire in sheet.wires():
		for i in 2:
			var bus := sheet.bus_at(w.ends()[i])
			if bus and bus.members == "": continue
			if bus:
				if not sheet.parts().any(func(p): return p.net_name() in bus.names() and p.pins.values()[0].net == w.net): _report(out, "A wire on the bus %s has none of its names" % bus.members, w.ends()[i], [], true)
			elif i not in sheet.joined_ends(w): _report(out, "A wire ends without a connection", w.ends()[i], [], true)

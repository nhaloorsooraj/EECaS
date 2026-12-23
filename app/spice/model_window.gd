class_name ModelWindow
extends Window
## What a symbol is in the simulation, kept in KiCad's fields Sim.Device, Sim.Type, Sim.Params, Sim.Pins, Sim.Library and Sim.Name.

signal said(text: String)

const FROM_FILE := "Model from a file"
## [name, Sim.Device, Sim.Type, parameters that get a field]
const KINDS := [
	["As the value or the part says", "", "", []], [FROM_FILE, "SUBCKT", "", []],
	["Resistor", "R", "", ["r"]], ["Potentiometer", "R", "POT", ["r", "pos"]], ["Capacitor", "C", "", ["c", "ic"]], ["Inductor", "L", "", ["l", "ic"]],
	["Diode", "D", "", ["is", "n", "rs", "bv", "ibv", "cjo", "tt"]],
	["NPN transistor", "NPN", "GUMMELPOON", ["is", "bf", "vaf", "cje", "cjc", "tf"]], ["PNP transistor", "PNP", "GUMMELPOON", ["is", "bf", "vaf", "cje", "cjc", "tf"]],
	["N power MOSFET", "NMOS", "VDMOS", ["vto", "kp", "rd", "rs", "cgs", "cgdmax", "cgdmin"]], ["P power MOSFET", "PMOS", "VDMOS", ["vto", "kp", "rd", "rs", "cgs", "cgdmax", "cgdmin"]],
	["N MOSFET, level 1", "NMOS", "MOS1", ["vto", "kp", "lambda", "w", "l"]], ["P MOSFET, level 1", "PMOS", "MOS1", ["vto", "kp", "lambda", "w", "l"]],
	["N JFET", "NJFET", "SHICHMANHODGES", ["vto", "beta", "lambda"]], ["P JFET", "PJFET", "SHICHMANHODGES", ["vto", "beta", "lambda"]],
	["Voltage, constant", "V", "DC", ["dc", "ac", "ph"]], ["Voltage, sine", "V", "SIN", ["dc", "ampl", "f", "td", "phase", "ac"]],
	["Voltage, pulses", "V", "PULSE", ["y1", "y2", "td", "tr", "tf", "tw", "per"]], ["Voltage, points", "V", "PWL", ["pwl"]], ["Voltage, exponential", "V", "EXP", ["y1", "y2", "td1", "tau1", "td2", "tau2"]],
	["Voltage, noise", "V", "WHITENOISE", ["rms", "dt"]], ["Voltage, formula", "V", "=", ["v"]],
	["Current, constant", "I", "DC", ["dc", "ac", "ph"]], ["Current, sine", "I", "SIN", ["dc", "ampl", "f", "td", "phase", "ac"]],
	["Current, pulses", "I", "PULSE", ["y1", "y2", "td", "tr", "tf", "tw", "per"]], ["Current, points", "I", "PWL", ["pwl"]], ["Current, formula", "I", "=", ["i"]],
	["Voltage set by a voltage", "E", "", ["gain"]], ["Current set by a voltage", "G", "", ["gain"]],
	["Switch", "SW", "V", ["thr", "his", "ron", "roff"]], ["Transmission line", "TLINE", "Z0", ["z0", "td"]] ]
## What a pin of an IBIS file does: [name, Sim.Type, parameters that get a field]
const IBIS_KINDS := [["Listens", "DEVICE", []], ["Holds a level", "DCDRIVER", ["dc"]], ["Gives pulses", "RECTDRIVER", ["ton", "toff", "td", "n"]], ["Gives random bits", "PRBSDRIVER", ["f0", "td", "n"]]]
const IBIS_TITLES := { "dc": "Level: high, low, hi-Z", "ton": "Time high", "toff": "Time low", "td": "Delay", "n": "How many", "f0": "Bits per second" }
const TITLES := { "r": "Resistance", "c": "Capacitance", "l": "Inductance", "pos": "Position, 0 to 1", "ic": "At the start", "dc": "Constant part", "ac": "Size for a frequency sweep", "ph": "Phase for it, °",
	"ampl": "Amplitude", "f": "Frequency", "td": "Delay", "phase": "Phase, °", "y1": "First value", "y2": "Second value", "tr": "Rise time", "tf": "Fall time", "tw": "Time at the second", "per": "Period",
	"pwl": "Times and values", "td1": "Rise begins", "tau1": "Time constant up", "td2": "Fall begins", "tau2": "Time constant down", "rms": "RMS", "dt": "Time between values", "v": "Formula", "i": "Formula",
	"gain": "Gain", "thr": "Switches at, V", "his": "Hysteresis, V", "ron": "Resistance, on", "roff": "Resistance, off", "z0": "Impedance",
	"is": "Saturation current IS", "n": "Emission N", "rs": "Resistance RS", "rd": "Resistance RD", "bv": "Breakdown voltage BV", "ibv": "Current there IBV", "cjo": "Capacitance CJO", "tt": "Transit time TT",
	"bf": "Current gain BF", "vaf": "Early voltage VAF", "cje": "Capacitance CJE", "cjc": "Capacitance CJC", "vto": "Threshold VTO", "kp": "Transconductance KP", "lambda": "LAMBDA", "beta": "BETA",
	"cgs": "Capacitance CGS", "cgdmax": "Capacitance CGDMAX", "cgdmin": "Capacitance CGDMIN", "w": "Width W" }

var _canvas: SchematicCanvas
var _folder := ""
var _ref := ""
var _units := []
var _kinds := []
var _given := {}          # parameter -> text
var _map := {}            # number of a pin -> pin of the model
var _ibis := {}           # what an IBIS model needs too: Sim.Type, Sim.Ibis.Pin, Sim.Ibis.Model, Sim.Ibis.Diff
var _filling := false

func open(canvas: SchematicCanvas, folder: String) -> void:
	var chosen := canvas.selected_parts()
	var part: PartNode = canvas.sheet.get_node_or_null("Parts/" + chosen[0]) if chosen.size() == 1 else null
	if not part is KicadPart or part.is_drawn_only():
		said.emit("Select one symbol of a KiCad library first")
		return
	_canvas = canvas
	_folder = folder
	_ref = part.package_ref()
	_units = CircuitSync.real_parts(canvas.sheet).values().filter(func(p): return p is KicadPart and p.package_ref() == _ref)
	title = "Simulation model of " + _ref
	_read(SpiceNetlist.fields_of(part))
	%LeftOut.button_pressed = SpiceNetlist.is_left_out(part, SpiceNetlist.fields_of(part))
	popup_centered()

func _read(fields: Dictionary) -> void:
	_filling = true
	var device: String = fields.get("Sim.Device", "")
	var type: String = fields.get("Sim.Type", "")
	_given = SpiceNetlist.params_of(fields.get("Sim.Params", ""))
	_map = SpiceNetlist.pin_map(fields)
	_ibis = {}
	for key in ["Sim.Type", "Sim.Ibis.Pin", "Sim.Ibis.Model", "Sim.Ibis.Diff"]: _ibis[key] = fields.get(key, "")
	_kinds = KINDS.duplicate()
	var at := 1 if fields.get("Sim.Library", "") or device == "SUBCKT" else _find(device, type)
	if at < 0:
		at = _kinds.size()
		_kinds.append([" ".join([device, type]).strip_edges(), device, type, _given.keys().filter(func(k): return _given[k] != "")])
	%Kind.clear()
	for k in _kinds: %Kind.add_item(k[0])
	%Kind.select(at)
	%File.text = fields.get("Sim.Library", "")
	_list_models(fields.get("Sim.Name", ""))
	_filling = false
	_show_kind(at)

func _find(device: String, type: String) -> int:
	for i in _kinds.size(): if i != 1 and _kinds[i][1] == device and _kinds[i][2] == type: return i
	if type in ["", "DC", "GUMMELPOON"]: for i in _kinds.size(): if i > 1 and _kinds[i][1] == device: return i
	return -1

## Values that the new kind has too stay. The others would only confuse it.
func _on_kind_chosen(at: int) -> void:
	for k in _given.keys(): if k not in _shown_keys(): _given.erase(k)
	_map = {}
	var main: String = _kinds[at][1].to_lower()
	if main in _shown_keys() and not _given.has(main) and _kinds[at][2] != "=": _given[main] = SpiceNetlist.plain_value(_units[0].value)
	_show_kind(at)

func _is_file() -> bool: return %Kind.selected == 1

func _show_kind(at: int) -> void:
	%FileRow.visible = at == 1
	%Model.visible = at == 1
	for old in %Fields.get_children():
		%Fields.remove_child(old)
		old.queue_free()
	if _is_ibis(): _show_ibis()
	for key in _kinds[at][3]:
		var line := _row(%Fields, TITLES.get(key, key.to_upper()))
		var y: String = key.replace("y", _kinds[at][1].to_lower()) if key in ["y1", "y2"] else key      # KiCad's names are v1 or i1
		line.text = _given.get(y, _given.get(key, ""))
		line.text_changed.connect(func(t):
			_given[y] = t
			_preview())
	var shown: Array = _ibis_kind()[2] if _is_ibis() else _kinds[at][3].map(func(k): return k.replace("y", _kinds[at][1].to_lower()) if k in ["y1", "y2"] else k) + _kinds[at][3]
	var rest := {}
	for k in _given: if k not in shown: rest[k] = _given[k]
	%Further.visible = at > 0
	%Further.text = " ".join(rest.keys().map(func(k): return SpiceNetlist.params_text({ k: rest[k] }) if rest[k] else k))
	_show_pins()

# ---- A pin of an IBIS file ----
func _is_ibis() -> bool: return _is_file() and %File.text.get_extension().to_lower() == "ibs"
func _ibis_kind() -> Array:
	for k in IBIS_KINDS: if k[1] == _ibis["Sim.Type"].replace("IBISDRIVER", "").replace("IBIS", "") or k[1] == _ibis["Sim.Type"].replace("IBISDRIVER", "") + "DRIVER": return k
	return IBIS_KINDS[0]
func _ibis_file() -> Dictionary:
	var path := SpiceNetlist.path_of(%File.text, _folder)
	return IbisFile.read(path) if path else { "components": {}, "models": {}, "selectors": {} }

func _show_ibis() -> void:
	var file := _ibis_file()
	var component: Dictionary = file.components.get(%Model.get_item_text(%Model.selected) if %Model.selected >= 0 else "", { "pins": {}, "pairs": {} })
	var pins: Array = component.pins.keys().filter(func(n): return component.pins[n].model.to_upper() not in ["POWER", "GND", "NC"])
	if _ibis["Sim.Ibis.Pin"] not in pins: _ibis["Sim.Ibis.Pin"] = pins[0] if pins else ""
	var pin: String = _ibis["Sim.Ibis.Pin"]
	_choice("Pin", pins, pins.map(func(n): return "%s  %s" % [n, component.pins[n].signal]), "Sim.Ibis.Pin")
	var models: Array = IbisFile.models_of(file, component.pins[pin].model) if pin else []
	if _ibis["Sim.Ibis.Model"] not in models: _ibis["Sim.Ibis.Model"] = models[0] if models else ""
	_choice("Model", models, models, "Sim.Ibis.Model")
	_ibis["Sim.Type"] = _ibis_kind()[1]
	var kinds := IBIS_KINDS if file.models.get(_ibis["Sim.Ibis.Model"], { "type": "" }).type not in IbisFile.INPUTS else IBIS_KINDS.slice(0, 1)
	_choice("What it does", kinds.map(func(k): return k[1]), kinds.map(func(k): return k[0]), "Sim.Type")
	if component.pairs.has(pin): _choice("Alone or as a pair", ["", "1"], ["Alone", "With pin %s, which does the opposite" % component.pairs[pin].other], "Sim.Ibis.Diff")
	else: _ibis["Sim.Ibis.Diff"] = ""
	for key in _ibis_kind()[2]:
		var line := _row(%Fields, IBIS_TITLES[key])
		line.text = _given.get(key, "")
		line.text_changed.connect(func(t):
			_given[key] = t
			_preview())

func _choice(title: String, values: Array, names: Array, key: String) -> void:
	var label := Label.new()
	label.text = title
	label.theme_type_variation = "MutedLabel"
	var choice := OptionButton.new()
	choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice.clip_text = true
	for n in names: choice.add_item(n)
	choice.select(values.find(_ibis[key]))
	choice.item_selected.connect(func(i):
		_ibis[key] = values[i]
		_show_kind.call_deferred(1))
	%Fields.add_child(label)
	%Fields.add_child(choice)

func _row(grid: Control, text: String) -> LineEdit:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = "MutedLabel"
	var line := LineEdit.new()
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(label)
	grid.add_child(line)
	return line

func _on_further(text: String) -> void:
	for k in _given.keys(): if k not in _shown_keys(): _given.erase(k)
	_given.merge(SpiceNetlist.params_of(text), true)
	_preview()
func _shown_keys() -> Array:
	if _is_ibis(): return _ibis_kind()[2]
	var device: String = _kinds[%Kind.selected][1]
	return _kinds[%Kind.selected][3].map(func(k): return k.replace("y", device.to_lower()) if k in ["y1", "y2"] else k)

# ---- Pins ----
func _model_pins() -> Array:
	if _is_ibis(): return ["GND", "+", "-"] if _ibis["Sim.Ibis.Diff"] == "1" else ["GND", "IN/OUT"]
	if _is_file():
		var found := _model()
		if found.get("kind", "") == "subckt": return found.pins
		return SpiceNetlist.DEVICES.get(SpiceNetlist.OWN.get(found.get("kind", ""), ""), ["", []])[1]
	var kind: Array = _kinds[%Kind.selected]
	return ["r0", "wiper", "r1"] if kind[2] == "POT" else SpiceNetlist.DEVICES.get(kind[1], ["", []])[1]

func _numbers() -> Array:
	var out := {}
	for u: PartNode in _units: for pin: Pin in u.pins.values(): out[pin.number if pin.number else String(pin.name)] = pin.label
	var list := out.keys()
	list.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	return list.map(func(n): return [n, out[n]])

func _show_pins() -> void:
	for old in %Pins.get_children():
		%Pins.remove_child(old)
		old.queue_free()
	var wanted := _model_pins()
	var pins := _numbers()
	for i in pins.size() if wanted else 0:
		var label := Label.new()
		label.text = "Pin %s  %s" % [pins[i][0], pins[i][1] if pins[i][1] != "~" else ""]
		label.theme_type_variation = "MutedLabel"
		var choice := OptionButton.new()
		choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		choice.add_item("not connected")
		for w in wanted: choice.add_item(w)
		var on: String = _map.get(pins[i][0], "")
		var at := wanted.map(func(w): return w.to_lower()).find(on.to_lower())
		if at < 0 and on.is_valid_int(): at = on.to_int() - 1
		if _map.is_empty() and i < wanted.size(): at = i
		choice.select(at + 1 if at < wanted.size() else 0)
		choice.item_selected.connect(func(_i): _preview())
		%Pins.add_child(label)
		%Pins.add_child(choice)
	%PinsTitle.visible = not wanted.is_empty()
	_preview()

func _pins_text() -> String:
	var out := PackedStringArray()
	var pins := _numbers()
	for i in %Pins.get_child_count() / 2:
		var choice: OptionButton = %Pins.get_child(i * 2 + 1)
		if choice.selected > 0: out.append("%s=%s" % [pins[i][0], choice.get_item_text(choice.selected)])
	return " ".join(out)

# ---- A model from a file ----
func _library() -> Dictionary:
	var path := SpiceNetlist.path_of(%File.text, _folder)
	if _is_ibis(): return IbisFile.read(path).components if path else {}
	return SpiceLibrary.read(path) if path else {}
func _model() -> Dictionary: return _library().get(%Model.get_item_text(%Model.selected).to_lower(), {}) if %Model.selected >= 0 else {}

func _list_models(chosen := "") -> void:
	%Model.clear()
	var library := _library()
	for key in library:
		%Model.add_item(library[key].get("name", key))
		if key.to_lower() == chosen.to_lower(): %Model.select(%Model.item_count - 1)
	if %Model.item_count == 0 and chosen: %Model.add_item(chosen)

func _on_browse() -> void:
	if _folder: %FileDialog.current_dir = _folder
	%FileDialog.popup_centered()

func _on_file(path: String) -> void:
	path = path.replace("\\", "/")
	%File.text = path.trim_prefix(_folder.replace("\\", "/") + "/") if _folder else path
	_on_file_typed()

func _on_file_typed() -> void:
	_list_models()
	_on_model_chosen()

func _on_model_chosen() -> void:
	_map = {}
	_show_kind(%Kind.selected)

# ---- The result ----
func result() -> Dictionary:
	var kind: Array = _kinds[%Kind.selected]
	var out := { "Sim.Device": kind[1], "Sim.Type": kind[2], "Sim.Params": SpiceNetlist.params_text(_given), "Sim.Pins": _pins_text(), "Sim.Library": "", "Sim.Name": "", "Sim.Ibis.Pin": "", "Sim.Ibis.Model": "", "Sim.Ibis.Diff": "" }
	for k in _given: if _given[k] == "" and k not in _shown_keys(): out["Sim.Params"] = (out["Sim.Params"] + " " + k).strip_edges()
	if %Kind.selected == 0: for key in out: out[key] = ""
	if _is_file():
		out["Sim.Library"] = %File.text
		out["Sim.Name"] = %Model.get_item_text(%Model.selected) if %Model.selected >= 0 else ""
		if _is_ibis():
			out.merge(_ibis, true)
			out["Sim.Device"] = "IBIS"
			return out
		var found := _model()
		if found and found.kind != "subckt": out["Sim.Device"] = SpiceNetlist.OWN.get(found.kind, "SUBCKT")
	return out

func _preview() -> void:
	if _filling: return
	if %LeftOut.button_pressed:
		%Preview.text = "Not part of the simulation"
		return
	var n := SpiceNetlist.of_part(_canvas.sheet, _folder, _ref, _units, result())
	%Preview.text = "\n".join(n.lines + PackedStringArray(n.models.keys().filter(func(m): return m.length() < 300)) + n.problems)

func _on_ok() -> void:
	var new := result()
	for u: KicadPart in _units:
		var props: Dictionary = u.props.duplicate(true)
		for key in new:
			if new[key] == "": props.erase(key)
			elif props.has(key): props[key].value = new[key]
			else: props[key] = { "value": new[key], "at": Vector2.ZERO, "upright": false, "align": Vector2.ZERO, "hidden": true, "size": 1.27 }
		props.erase("Sim.Enable")
		u.props = props
		var extra := Array(u.extra).filter(func(l): return "exclude_from_sim" not in l)
		extra.push_front("(exclude_from_sim %s)" % ("yes" if %LeftOut.button_pressed else "no"))
		u.extra = PackedStringArray(extra)
	_canvas.commit()
	hide()

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

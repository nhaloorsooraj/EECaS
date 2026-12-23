class_name ModelMaker
extends RefCounted
## Makes a model for a part that has none, from its library, its description and its pins: ngspice text for SPICE, and a
## program or a model of the IC engine for the digital simulation. What it makes is a beginning that people edit.
##
## A part that is too special gets a basic model: it loads its supply and its pins, and its program is empty.

# === CONTROL KNOBS ===
const VERSION := 1                ## goes up when the models change, so that the libraries are looked at again
const RON := 50                   ## ohms of a logic output

const WIRES := ["Connector", "Connector_", "Jumper", "Mechanical", "Graphic", "power", "Auxiliary_Items"]      ## these only connect
## Gates that KiCad's IEEE libraries do not describe: the last digits of their name -> the words of a description.
const GATES := { "00": "nand", "01": "nand", "02": "nor", "03": "nand", "04": "inverter", "05": "inverter", "06": "inverter", "07": "buffer", "08": "and", "09": "and", "10": "nand", "11": "and", "12": "nand", "13": "nand", "14": "inverter", "20": "nand", "21": "and", "22": "nand", "27": "nor", "30": "nand",
	"32": "or", "37": "nand", "38": "nand", "40": "nand", "86": "xor", "125": "buffer", "126": "buffer", "132": "nand", "832": "or", "4001": "nor", "4002": "nor", "4011": "nand", "4012": "nand", "4023": "nand", "4025": "nor", "4030": "xor", "4049": "inverter", "4050": "buffer",
	"4069": "inverter", "4070": "xor", "4071": "or", "4072": "or", "4073": "and", "4075": "or", "4077": "xnor", "4081": "and", "4082": "and", "4093": "nand", "4507": "xor" }
const NOT_A_BUS := ["MCU_", "CPU_", "FPGA", "CPLD", "DSP_", "RF_"]
const GROUND := "^(GND|VSS|AGND|DGND|PGND|SGND|GNDA|GNDD|GND\\d|COM|VEE|V-|VS-|0V|EP|GND_?PAD|PAD|S?GNDS?|VSSA|EPAD|EXP)$"
const SUPPLY := "^(VCC|VDD|V\\+|VS\\+|VS|VIN|VBAT|VSUP|VSUPPLY|AVDD|DVDD|VCCA|VDDA|VDD1|VCC1|VBUS|VM|IOVDD|3V3|5V|\\+5V|\\+)$"

var title := ""
var about := ""
var library := ""
var pins := []                    ## { id: number, name, key: plain name, lua: as the program calls it, type, role, unit }
var basic := false
var wires := false
var spice := ""                   ## one .subckt whose pins are the numbers of the part's pins
var program := ""
var model := ""                   ## of the IC engine
var map := []                     ## names of the part's pins in the order of that model
var params := {}
var plain := false                ## a resistor, capacitor or coil: the model of the engine is all there is to know

var _body := PackedStringArray()
var _params := PackedStringArray()
var _lua := PackedStringArray()

static var _patterns := {}
static var _lock := Mutex.new()
static var _made := {}            # symbol of a KiCad project -> its model

## `from` as SymbolLibrary gives it.
static func make(from: Dictionary) -> ModelMaker:
	var m := ModelMaker.new()
	m.title = from.name
	m.about = from.get("description", "")
	m.library = from.get("library", "").get_file()
	var nodes := _node_names(from.pins)
	var names := lua_names(from.pins)
	var marks := _pattern("[_^{}~ ]")
	for i in from.pins.size():
		var p: Dictionary = from.pins[i]
		if p.get("type", "") in ["no_connect", "free"]: continue
		var plain := marks.sub(p.name, "", true).to_upper()
		m.pins.append({ "id": p.number.get_slice(",", 0), "name": p.name, "key": plain, "lua": 'pin("%s")' % names[i], "type": p.get("type", ""), "role": p.role, "unit": p.get("unit", 1), "node": nodes[i] })
	m._make()
	return m

## The chip that these units of a KiCad symbol make.
static func of_units(units: Array) -> ModelMaker:
	var first: KicadPart = units[0]
	if not _made.has(first.lib):
		var pins_of := []
		for u: KicadPart in units: for p in PartFile.read_pins(u): pins_of.append(p.merged({ "unit": u.unit }))
		_made[first.lib] = make({ "name": first.part_name, "description": first.description, "library": first.lib_id.get_slice(":", 0), "pins": pins_of })
	return _made[first.lib]

## For a part that is there already. Its category is the library that it came from.
static func of_part(part: CustomPart, units := [part]) -> ModelMaker:
	if part is KicadPart: return of_units(units)
	return make({ "name": part.part_name, "description": part.description, "library": part.category.replace(" ", "_"), "pins": PartFile.read_pins(part) })

## Name, pins and parameters of the first .subckt of a text. {} if it has none.
static func head_of(text: String) -> Dictionary:
	var m := _pattern("(?im)^\\s*\\.subckt\\s+(\\S+)([^\\n]*(?:\\n\\+[^\\n]*)*)").search(text.replace("\r", ""))
	if not m: return {}
	var pins_of := []
	for word in m.get_string(2).replace("\n+", " ").replace("\t", " ").split(" ", false):
		if "=" in word or word.to_lower() == "params:" or word.begins_with(";") or word.begins_with("$"): break
		pins_of.append(word)
	return { "name": m.get_string(1), "pins": pins_of }

static func is_basic(text: String) -> bool: return "* A basic model:" in text

## One letter for each symbol of a library: W only wires, B a basic model, D digital, S SPICE, A both.
static func states(from: SymbolLibrary) -> String:
	var out := PackedStringArray()
	for n: String in from.entries: out.append(make(from.symbol(n)).letter())
	return "".join(out)

func letter() -> String:
	if wires: return "W"
	var digital := model != "" or params.has("behaviour") or _pattern("(?m)^\\s*[^\\s-]").search(program) != null
	return "A" if digital and not basic else "D" if digital else "B" if basic else "S"

static func _node_names(list: Array) -> PackedStringArray:
	var out := PackedStringArray()
	var used := {}
	var next := {}
	for p in list:
		var base: String = (p.name if p.name else "Pin" + p.number).validate_node_name()
		var unique := base
		var n: int = next.get(base, 2)
		while used.has(unique):
			unique = base + str(n)
			n += 1
		next[base] = n
		used[unique] = true
		out.append(unique)
	return out

## What CustomPart.pin_names() will say.
static func lua_names(list: Array) -> PackedStringArray:
	var nodes := _node_names(list)
	var labels := list.map(func(p): return "" if p.get("hidden", false) else p.name)
	var out := PackedStringArray()
	var count := {}
	for l in labels: count[l] = count.get(l, 0) + 1
	for i in list.size():
		var own: String = labels[i] if labels[i] and count[labels[i]] == 1 else nodes[i]
		out.append("P" + own if own.is_valid_int() else own)
	return out

# ---- Looking ----
static func _pattern(text: String) -> RegEx:
	_lock.lock()      # libraries are looked at in several threads
	if not _patterns.has(text): _patterns[text] = RegEx.create_from_string(text)
	var found: RegEx = _patterns[text]
	_lock.unlock()
	return found
static func _fits(text: String, pattern: String) -> bool: return _pattern(pattern).search(text) != null

func _all(pattern: String, from := pins) -> Array: return from.filter(func(p): return _fits(p.key, pattern))
func _one(pattern: String, from := pins) -> Dictionary:
	for p in from: if _fits(p.key, pattern): return p
	return {}
func _of_type(types: Array, from := pins) -> Array: return from.filter(func(p): return p.type in types)
func _units() -> Dictionary:
	var out := {}
	for p in pins: out.get_or_add(p.unit, []).append(p)
	return out

func _ground() -> Dictionary:
	var found := _one("^(GND|VSS|AGND|DGND|GNDA|PGND|GND1)$")
	if found.is_empty(): found = _one(GROUND)
	if found.is_empty(): for p in pins: if p.role == "Ground": return p
	return found
func _supply() -> Dictionary:
	var found := _one("^(VCC|VDD|V\\+|VS\\+|VCCA)$")
	if found.is_empty(): found = _one(SUPPLY)
	if found.is_empty(): for p in pins: if p.role == "Supply": return p
	return found

## A value of the description, such as "0.2A Ic". `pattern` has the number as group 1 and its prefix as group 2.
func _value(pattern: String, otherwise: float, from := about) -> float:
	var m := _pattern(pattern).search(from)
	if not m: return otherwise
	var scale := 1.0
	if m.get_group_count() > 1: scale = { "m": 1e-3, "u": 1e-6, "µ": 1e-6, "μ": 1e-6, "n": 1e-9, "p": 1e-12, "k": 1e3, "K": 1e3, "M": 1e6, "G": 1e9 }.get(m.get_string(2), 1.0)
	return m.get_string(1).to_float() * scale

static func _short(x: float) -> String:
	for step in [[1e9, "G"], [1e6, "Meg"], [1e3, "k"], [1.0, ""], [1e-3, "m"], [1e-6, "u"], [1e-9, "n"], [1e-12, "p"]]: if absf(x) >= step[0] * 0.9999: return String.num(x / step[0], 4) + step[1]
	return "0"

# ---- Writing ----
## Units share pins, and what belongs to a pin is written once.
func _put(text: String) -> void: if text not in _body: _body.append(text)
func _say(text: String) -> void: _lua.append(text)
func _param(key: String, value: Variant) -> void: _params.append("%s=%s" % [key, value if value is String else _short(value)])
## The voltage between two pins. Without the second one it is measured to ground.
static func _v(a: Dictionary, b: Dictionary) -> String: return "V(%s,%s)" % [a.id, b.id] if b else "V(%s)" % a.id
static func _low(p: Dictionary) -> bool: return p.name.begins_with("/") or "~" in p.name

func _finish() -> void:
	if _body.is_empty(): return
	var used := {}
	var ids := PackedStringArray()
	for p in pins: if not used.has(p.id):
		used[p.id] = true
		ids.append(p.id)
	var name := _pattern("[^A-Za-z0-9_]").sub(title, "_", true)
	var head := PackedStringArray(["* %s%s" % [title, ": " + about.replace("\n", " ") if about else ""], "* Pins: " + ", ".join(pins.map(func(p): return "%s %s" % [p.id, p.name if p.name else "-"]))])
	if basic: head.append("* A basic model: it loads the supply and the pins. Add here what the part does.")
	# A line of ngspice may not be longer than some terminals: large chips continue it.
	var line := ".subckt " + name
	for i in ids.size(): line += (" " if i % 20 or i == 0 else "\n+ ") + ids[i]
	spice = "\n".join(head) + "\n%s%s\n%s\n.ends %s\n" % [line, " " + " ".join(_params) if _params else "", "\n".join(_body), name]

# ---- Which kind of part it is ----
func _make() -> void:
	wires = pins.is_empty() or WIRES.any(func(w): return library == w or w.ends_with("_") and library.begins_with(w))
	if wires: return
	var tries: Array = {
		"Device": [_device], "Diode": [_diodes], "Diode_Laser": [_diodes], "LED": [_diodes], "Diode_Bridge": [_bridge], "Transistor_BJT": [_transistors], "Transistor_FET": [_transistors], "Transistor_FET_Other": [_transistors],
		"Transistor_IGBT": [_transistors], "Transistor_Power_Module": [_transistors], "Triac_Thyristor": [_thyristor], "Transistor_Array": [_darlingtons, _transistors],
		"Amplifier_Operational": [_opamps], "Amplifier_Audio": [_opamps], "Amplifier_Video": [_opamps], "Amplifier_Buffer": [_buffer, _opamps], "Amplifier_Instrumentation": [_gain], "Amplifier_Difference": [_gain], "Amplifier_Current": [_gain],
		"Sensor_Current": [_hall_current, _gain], "Comparator": [_comparators], "Regulator_Linear": [_linear], "Regulator_Switching": [_buck, _boost, _module], "Regulator_SwitchedCapacitor": [_linear], "Regulator_Controller": [], "Reference_Voltage": [_shunt, _linear],
		"Converter_DCDC": [_module], "Converter_DCDC_Isolated": [_module], "Converter_ACDC": [_module], "74xx": [_logic], "74xGxx": [_logic], "4xxx": [_logic], "74xx_IEEE": [_logic], "4xxx_IEEE": [_logic], "Buffer": [_through],
		"Isolator": [_optocoupler, _through], "Relay_SolidState": [_optocoupler], "Relay": [_relay], "Analog_Switch": [_switches], "Oscillator": [_oscillator], "Timer": [_timer], "Driver_FET": [_gate_driver], "Logic_LevelTranslator": [_through],
		"Power_Supervisor": [_supervisor], "Sensor_Temperature": [_analog_sensor], "Sensor_Magnetic": [_analog_sensor], "Sensor_Pressure": [_analog_sensor], "Sensor_Humidity": [_analog_sensor], "Sensor_Optical": [_two_pins, _optical, _analog_sensor], "Sensor_Audio": [_analog_sensor],
		"Sensor_Gas": [_analog_sensor], "Sensor_Distance": [_analog_sensor], "Sensor_Motion": [_analog_sensor], "Sensor": [_analog_sensor], "Motor": [_motor], "Transformer": [_transformer], "Power_Management": [_load_switch], "Power_Protection": [_clamps, _load_switch],
		"Interface_UART": [_transceiver], "Interface_CAN_LIN": [_transceiver], "Interface_LineDriver": [_through], "Interface_Optical": [_analog_sensor], "Switch": [_contacts], "Display_Character": [_segments, _screen], "Memory_RAM": [_parallel_memory], "Memory_EPROM": [_parallel_memory], "Memory_EEPROM": [_serial_memory, _parallel_memory],
		"Memory_Flash": [_serial_memory, _parallel_memory], "Memory_NVRAM": [_serial_memory, _parallel_memory], "Memory_ROM": [_parallel_memory], "Regulator_Current": [_linear], "Filter": [_two_pins], "RF_Filter": [_two_pins], "RF_Amplifier": [], "Valve": [_valve],
		"Interface": [_transceiver, _through], "Driver_Motor": [_bridges], "Driver": [_through] }.get(library, [])
	for attempt: Callable in tries:
		if attempt.call(): break
		_body.clear()
		_params.clear()
		_lua.clear()
	basic = _body.is_empty()
	if _body.is_empty(): _loads()
	if _lua.is_empty() and model == "": _registers()
	_finish()
	if _lua: program = "\n".join(_lua) + "\n"

## The part as a load, for a basic model.
func _loads() -> void:
	var g := _ground()
	var to: String = g.get("id", "0")
	var v := _supply()
	if v and g:
		_param("iq", 1e-3)
		_put("* it takes iq from its supply\nBq %s %s I={iq}*tanh(V(%s,%s))" % [v.id, to, v.id, to])
	_put("* every pin loads what it is wired to")
	for p in pins: if p.id != to: _put("R%s %s %s %s" % [p.id, p.id, to, "10Meg" if p.type in ["input", "output", "bidirectional", "tri_state", "open_collector"] else "100Meg"])

## Without a program of its own: chips on an I2C bus keep what is written to them.
func _registers() -> void:
	var sda := _one("^(SDA|SDI/SDA|SDA/.*)$")
	var scl := _one("^(SCL|SCL/.*|SCLK/SCL)$")
	if sda and scl and not NOT_A_BUS.any(func(l): return library.begins_with(l)):
		var at := _pattern("(?i)0x([0-9a-f]{2})\\b").search(about)
		_say("-- %s: registers that keep what is written to them.\n-- Set the address of the datasheet, and give the registers their meaning." % title)
		_say("i2c(0x%s, %s, %s)\nmemory = {}\nregister = 0\n" % [at.get_string(1) if at else "48", sda.lua, scl.lua])
		_say("i2c.receives(function(byte, index)\n    if index == 0 then\n        register = byte\n    else\n        memory[register] = byte\n        register = (register + 1) & 0xff\n    end\nend)\n")
		_say("i2c.sends(function(index)\n    local value = memory[register] or 0\n    register = (register + 1) & 0xff\n    return value\nend)")
		return
	_say("-- %s does nothing yet. Write here what it does with its pins:" % title)
	for p in pins.slice(0, 40): _say("--   %s%s" % [p.lua, "  " + p.type.replace("_", " ") if p.type else ""])
	_say("--\n-- always(function()\n--     pin(\"OUT\"):set(pin(\"IN\"):high())\n-- end)")

# ---- Diodes and transistors ----
## Names of the engine's pins for a diode.
func _engine(which: String, on: Array, values := {}) -> void:
	model = which
	map = on.map(func(p): return p.node if p else "")
	params = values

func _diode_model(name: String, kind: String) -> String:
	var amps := _value("([\\d.]+)\\s*([mµu]?)A\\b", 1.0)
	var volts := _value("(?:^|[^\\d.])([\\d.]+)\\s*([mk]?)V", 100)
	if kind == "zener": return ".model %s D(IS=1f N=1 RS=1 BV=%s IBV=5m CJO=100p)" % [name, _short(volts)]
	if kind == "schottky": return ".model %s D(IS=%s RS=%s N=1.05 CJO=%s BV=%s IBV=1m)" % [name, _short(30e-6 * amps), _short(0.04 / maxf(amps, 0.05)), _short(110e-12 * maxf(amps, 0.1)), _short(volts)]
	if kind == "led": return ".model %s D(IS=%s RS=5 N=1.9 CJO=20p)" % [name, "1e-26" if _fits(about, "(?i)blue|white|uv|violet|cyan") else "1e-18"]
	return ".model %s D(IS=%s RS=%s N=1.75 CJO=%s TT=%s BV=%s IBV=100u)" % [name, _short(2.5e-9 * maxf(amps, 0.1)), _short(0.06 / maxf(amps, 0.05)), _short(20e-12 * maxf(amps, 0.2)), "12n" if _fits(about, "(?i)fast|switching|signal") else "2u", _short(volts)]

func _diode_kind() -> String:
	var words := title + " " + about
	if _fits(words, "(?i)zener"): return "zener"
	if _fits(words, "(?i)tvs|transient"): return "zener"
	if _fits(words, "(?i)schottky|MBR|SBR"): return "schottky"
	if library == "LED" or _fits(words, "(?i)\\bLED|light.emitting|laser"): return "led"
	return "diode"

func _diodes() -> bool:
	var kind := _diode_kind()
	var anodes := _all("^(A\\d*|[RGBWY]A|A[RGBWY]|ANODE|\\+|DA)$")
	var cathodes := _all("^(K\\d*|C|[RGBWY]K|K[RGBWY]|CATHODE|-)$")
	if anodes.size() == 2 and cathodes.is_empty() and pins.size() == 2:      # a TVS diode for both directions, or a DIAC
		var both = _fits(about, "(?i)bidirectional|diac") or title.ends_with("CA")
		_put("D1 %s %s\nD2 %s m TVS\n.model TVS D(IS=1f N=1 RS=0.1 BV=%s IBV=1m CJO=200p)" % [anodes[0].id, "m TVS" if both else "m TVS", anodes[1].id, _short(_value("([\\d.]+)\\s*V", 15))] if both else "D1 %s %s TVS\n.model TVS D(IS=1f N=1 RS=0.1 BV=%s IBV=1m CJO=400p)" % [anodes[1].id, anodes[0].id, _short(_value("([\\d.]+)\\s*V", 15))])
		_engine("ZENER", [anodes[1], anodes[0]], { "zener": _short(_value("([\\d.]+)\\s*V", 15)) })
		return true
	if anodes.is_empty() or cathodes.is_empty(): return _two_pins()
	var pairs := []
	if anodes.size() == 1: for k in cathodes: pairs.append([anodes[0], k])
	elif cathodes.size() == 1: for a in anodes: pairs.append([a, cathodes[0]])
	else: for i in mini(anodes.size(), cathodes.size()): pairs.append([anodes[i], cathodes[i]])
	for i in pairs.size(): _put("D%d %s %s D1" % [i + 1, pairs[i][0].id, pairs[i][1].id])
	_put(_diode_model("D1", kind))
	if pairs.size() == 1:
		var values := {}
		if kind == "zener": values.zener = _short(_value("([\\d.]+)\\s*V", 5.1))
		_engine({ "zener": "ZENER", "schottky": "SCHOTTKY", "led": "LED" }.get(kind, "D"), pairs[0], values)
	elif kind == "led":
		_say("-- Each LED is on when its anode is high and its cathode is low.\nalways(function()\n    local on = 0")
		for p in pairs: _say("    if %s:volts() - %s:volts() > 1.6 then on = on + 1 end" % [p[0].lua, p[1].lua])
		_say("    light(on / %d)\nend)" % pairs.size())
	else: _join_diodes(pairs)
	return true

func _join_diodes(pairs: Array) -> void:
	var targets := {}
	for p in pairs: targets.get_or_add(p[1].lua, []).append(p[0].lua)
	_say("-- What the diodes let through. SPICE calculates it exactly.\nalways(function()")
	for k in targets: _say("    %s:volts(math.max(0, %s) )" % [k, ", ".join(targets[k].map(func(a): return a + ":volts() - 0.6"))])
	_say("end)")

func _bridge() -> bool:
	var plus := _one("^\\+$")
	var minus := _one("^-$")
	var ac := pins.filter(func(p): return p not in [plus, minus])
	if plus.is_empty() or minus.is_empty() or ac.size() not in [2, 3]: return false
	for i in ac.size(): _put("D%d %s %s D1\nD%d %s %s D1" % [2 * i + 1, ac[i].id, plus.id, 2 * i + 2, minus.id, ac[i].id])
	_put(_diode_model("D1", "diode"))
	_say("-- The highest voltage goes to +, less two diodes.\nalways(function()\n    local a = {%s}\n    %s:volts(math.max(0, math.max(table.unpack(a)) - math.min(table.unpack(a)) - 1.4))\nend)" % [", ".join(ac.map(func(p): return p.lua + ":volts()")), plus.lua])
	return true

func _is_p(text: String) -> bool: return _fits(text, "(?i)\\bPNP|P-?Ch|P-?channel|PMOS|PIGBT|PJFET|Q_P")

func _transistors() -> bool:
	var sets := []      # [B or G, C or D, E or S]
	for word in ["", "1", "2", "3", "4", "5", "6"]:
		for names in [["B", "C", "E"], ["G", "D", "S"], ["G", "C", "E"]]:
			var found: Array = names.map(func(n): return _one("^%s%s$|^%s%s$" % [n, word, word, n]) if word else _one("^%s$" % n))
			for i in [1, 2]: if found[i].is_empty() and word and found[0]: found[i] = _one("^%s$" % names[i])      # one pin for both of a pair
			if found.all(func(p): return not p.is_empty()): sets.append([names[0] + names[1]] + found)
	if sets.is_empty():      # a pair whose units have the same names
		for u in _units().values():
			var found: Array = ["B", "C", "E"].map(func(n): return _one("^%s$" % n, u))
			if found.all(func(p): return not p.is_empty()): sets.append(["BC"] + found)
	if sets.is_empty(): return false
	var p_type := _is_p(about) or _is_p(title)
	var mixed := _fits(about, "(?i)NPN.*PNP|N-?\\w*\\s*(?:/|and|&|\\+)\\s*P-?(?:Ch|channel)|NMOS.*PMOS")
	var amps := absf(_value("(?i)([\\d.]+)\\s*([mµ]?)A\\s*,?\\s*I[cd]?", 0, about))
	if amps == 0: amps = _value("([\\d.]+)\\s*([m]?)A\\b", 0.5)
	var volts := _value("([\\d.]+)\\s*([k]?)V", 60)
	var used := {}
	for i in sets.size():
		var t: Array = sets[i]
		var is_p := p_type and not mixed or mixed and i % 2 == 1
		var name := "QP" if is_p else "QN"
		if t[0] == "GD":
			if _fits(about + title, "(?i)JFET|\\bJ\\d{3}|depletion.mode.*junction"):
				_put("J%d %s %s %s %s" % [i + 1, t[2].id, t[1].id, t[3].id, name])
				used[name] = ".model %s %s(VTO=-2 BETA=1.3m LAMBDA=5m CGS=5p CGD=2p)" % [name, "PJF" if is_p else "NJF"]
			else:
				var ohms := _value("(?i)([\\d.]+)\\s*([mkM]?)\\s*(?:Ω|Ω|Ohms?)", 0.05)
				var gate := 1.6 if _fits(about, "(?i)logic|2N700|BSS") or volts <= 30 else 3.0
				_put("M%d %s %s %s %s" % [i + 1, t[2].id, t[1].id, t[3].id, name])
				# Half of the resistance is the channel, at 10 V on the gate.
				used[name] = ".model %s VDMOS(%s VTO=%s%s KP=%s RD=%s RS=%s RB=%s CGS=%s CGDMAX=%s CGDMIN=%s CJO=%s IS=1p BV=%s)" % [name, "PCHAN" if is_p else "NCHAN", "-" if is_p else "", gate, _short(2.0 / ohms / (9 - gate)), _short(ohms * 0.4), _short(ohms * 0.1), _short(ohms * 0.5),
					_short(clampf(5e-11 / ohms, 2e-11, 6e-9)), _short(clampf(2.5e-11 / ohms, 1e-11, 3e-9)), _short(clampf(3e-12 / ohms, 2e-12, 3e-10)), _short(clampf(2e-11 / ohms, 1e-11, 2e-9)), _short(volts)]
				if i == 0: params = { "threshold": str(gate), "ohms": _short(ohms) }
		elif t[0] == "GC":
			_put("* an IGBT: a MOSFET that drives a transistor\nM%d m%d %s %s GATE\nQ%d %s m%d %s PNPOUT" % [i + 1, i + 1, t[1].id, t[3].id, i + 1, t[3].id, i + 1, t[2].id])
			used["GATE"] = ".model GATE VDMOS(NCHAN VTO=5 KP=20 RD=10m RS=1m CGS=2n CGDMAX=1n CGDMIN=50p)\n.model PNPOUT PNP(IS=1e-13 BF=1.5 TF=100n)"
		else:
			var gain := _value("(?i)(?:hFE|gain)\\D{0,12}(\\d+)", 1000.0 if _fits(about + title, "(?i)darlington|TIP12|TIP14") else 200.0 if amps < 2 else 60.0)
			var base: String = t[1].id
			var r1 := _value("(?i)(?:R1\\s*=\\s*|Transistors?,\\s*)([\\d.]+)\\s*([kM]?)", 0) if _fits(about + title, "(?i)digital|bias resistor|BRT") else 0.0
			if r1 > 0:
				var r2 := _value("(?i)(?:R2\\s*=\\s*|[\\d.]+k?/)([\\d.]+)\\s*([kM]?)", r1)
				base = "b%d" % (i + 1)
				_put("R%da %s %s %s\nR%db %s %s %s" % [i + 1, t[1].id, base, _short(r1), i + 1, base, t[3].id, _short(r2)])
			_put("Q%d %s %s %s %s" % [i + 1, t[2].id, base, t[3].id, name])
			used[name] = ".model %s %s(IS=%s BF=%s NF=1 VAF=100 IKF=%s RB=%s RC=%s RE=%s CJE=%s CJC=%s TF=0.5n TR=50n)" % [name, "PNP" if is_p else "NPN", _short(1e-13 * amps) if amps > 10 else String.num_scientific(6e-14 * amps), _short(gain), _short(amps), _short(5 / maxf(amps, 0.1)), _short(0.1 / amps), _short(0.02 / amps), _short(40e-12 * amps), _short(20e-12 * amps)]
			if i == 0: params = { "gain": str(roundi(gain)) }
	for m in used.values(): _put(m)
	var kind: String = { "BC": "NPN", "GD": "NMOS", "GC": "NMOS" }[sets[0][0]]
	if sets.size() == 1 and not _fits(about + title, "(?i)JFET"):
		if p_type: kind = "PNP" if kind == "NPN" else "PMOS"
		_engine(kind, [sets[0][1], sets[0][2], sets[0][3]], params if kind != "NMOS" or sets[0][0] == "GD" else { "threshold": "5", "ohms": "0.05" })
	else:
		params = {}
		_say("-- Each transistor pulls its output to its emitter or source while it is on.\nalways(function()")
		for i in sets.size():
			var t: Array = sets[i]
			var is_p := p_type and not mixed or mixed and i % 2 == 1
			var on := "%s:volts() - %s:volts()" % ([t[3].lua, t[1].lua] if is_p else [t[1].lua, t[3].lua])
			_say("    if %s > %s then %s:volts(%s:volts()) else %s:release() end" % [on, "0.6" if t[0] == "BC" else "2", t[2].lua, t[3].lua, t[2].lua])
		_say("end)")
	return true

func _thyristor() -> bool:
	var g := _one("^G$")
	var a := _one("^(A2|A|MT2|T2)$")
	var k := _one("^(A1|K|MT1|T1)$")
	if g.is_empty() or a.is_empty() or k.is_empty(): return false
	_param("igt", _value("([\\d.]+)\\s*([mµ]?)A\\s*(?:Sensitivity|Igt)", 0.01))
	_param("ih", 0.01)
	_param("ron", 0.05)
	var both = a.key != "A"
	_put("* s is 1 while it conducts: the gate starts it, and it ends when the current falls below ih")
	_put("Bg 0 s I=1m*(u(abs(V(%s,%s))/100-{igt}*0.7)*2 + 2*u(abs(V(%s,%s))/({ron}+0.001)-{ih}*V(s)/({ron}+0.001)*{ron}-1.0/({ron}+0.001))*u(V(s)-0.5)) - 1m*u(V(s))*V(s)*u({ih}-abs(V(i)))" % [g.id, k.id, a.id, k.id] if false else
		"Bs 0 s I=1m*(3*u(abs(V(%s,%s))/100-{igt}*0.5)+1.5*u(abs(V(i))-{ih})-V(s)*2)\nCs s 0 100p\nRs s 0 1Meg" % [g.id, k.id])
	_put("Rg %s %s 100" % [g.id, k.id])
	_put("Vi x %s 0\nHi i 0 Vi 1" % k.id)
	_put("Bt %s x I=u(V(s)-0.5)*%s/{ron} + V(%s,x)*0.1u" % [a.id, "(V(%s,x)-0.9*tanh(20*V(%s,x)))" % [a.id, a.id] if both else "max(0,V(%s,x)-0.9)" % a.id, a.id])
	_say("-- The gate starts it, and it conducts until the current ends.\non = false\nalways(function()\n    local across = %s:volts() - %s:volts()\n    if %s:volts() - %s:volts() > 0.6 then on = true end\n    if math.abs(across) < 0.05 and %s:low() then on = false end" % [a.lua, k.lua, g.lua, k.lua, g.lua])
	_say("    if on then %s:volts(%s:volts() + 0.9) else %s:release() end\nend)" % [a.lua, k.lua, a.lua])
	return true

func _darlingtons() -> bool:
	var g := _ground()
	var com := _one("^(COM|CLAMP|VCC)$")
	var ins := _all("^(I|IN|B)\\d+$|^\\d+B$")
	if g.is_empty() or ins.size() < 2: return false
	var high: bool = pins.any(func(p): return p.type == "open_emitter")
	_say("-- Each input switches its output %s.\nalways(function()" % ("to the supply" if high else "to ground"))
	for i in ins:
		var n: String = _pattern("\\d+").search(i.key).get_string()
		var o := _one("^(O|OUT|C)%s$|^%sC$" % [n, n])
		if o.is_empty(): return false
		if high: _put("Ri%s %s %s 10k\nBo%s %s %s I=max(0,V(%s,%s)-0.8)/2*(0.5+0.5*tanh(8*(V(%s,%s)-1.5)))" % [n, i.id, g.id, n, com.get("id", "0"), o.id, com.get("id", "0"), o.id, i.id, g.id])
		else: _put("Ri%s %s %s 5k\nBo%s %s %s I=max(0,V(%s,%s)-0.7)/2*(0.5+0.5*tanh(8*(V(%s,%s)-1.5)))" % [n, i.id, g.id, n, o.id, g.id, o.id, g.id, i.id, g.id])
		if com and not high: _put("Dc%s %s %s DC" % [n, o.id, com.id])
		_say("    if %s:high() then %s:%s else %s:release() end" % [i.lua, o.lua, "volts(%s:volts() - 0.8)" % com.get("lua", "") if high else "set(false)", o.lua])
	_say("end)")
	if com and not high: _put(".model DC D(IS=1u RS=0.5 N=1.5)")
	return true

# ---- Parts with two pins, and what else is in the library Device ----
func _two_pins() -> bool:
	if pins.size() != 2: return false
	var words := title + " " + about
	var a: Dictionary = pins[0]
	var b: Dictionary = pins[1]
	var simple := func(letter: String, value: float, which: String, key: String) -> bool:
		_param(key, value)
		_put("%s1 %s %s {%s}" % [letter, a.id, b.id, key])
		plain = true
		_engine(which, [a, b], { { "R": "ohms", "C": "capacitance", "L": "inductance" }[which]: _short(value) })
		return true
	if _fits(words, "(?i)crystal|resonator"):
		var f := _value("(?i)([\\d.]+)\\s*([kM]?)Hz", 16e6)
		_param("f", f)
		_put("* the quartz itself, and the capacitance of its case\nL1 %s a {1/(39.478*f*f*20f)}\nC1 a b 20f\nR1 b %s 30\nC0 %s %s 5p" % [a.id, b.id, a.id, b.id])
		_engine("C", [a, b], { "capacitance": "5p" })
		return true
	if _fits(words, "(?i)ferrite|bead"):
		_put("* a coil that becomes a resistor at high frequency\nR1 %s a 50m\nL1 a %s 1u\nR2 a %s 600" % [a.id, b.id, b.id])
		_engine("R", [a, b], { "ohms": "0.05" })
		return true
	if _fits(words, "(?i)varistor|spark gap|gas discharge|MOV"):
		_param("clamp", _value("([\\d.]+)\\s*([k]?)V", 47.0))
		_put("* little current below the clamping voltage, much above it\nB1 %s %s I=sgn(V(%s,%s))*1m*(min(abs(V(%s,%s))/{clamp},3))^25\nC1 %s %s 100p" % [a.id, b.id, a.id, b.id, a.id, b.id, a.id, b.id])
		_engine("R", [a, b], { "ohms": "10M" })
		return true
	if _fits(words, "(?i)fuse|circuit.?breaker"): return simple.call("R", 0.01, "R", "ohms")
	if _fits(words, "(?i)speaker|loudspeaker"): return simple.call("R", 8, "R", "ohms")
	if _fits(words, "(?i)buzzer"): return simple.call("R", 100, "R", "ohms")
	if _fits(words, "(?i)lamp|heater|heating"): return simple.call("R", 100, "R", "ohms")
	if _fits(words, "(?i)thermistor|photoresistor|LDR|R_Photo|PTC|NTC"): return simple.call("R", 10e3, "R", "ohms")
	if _fits(words, "(?i)capacitor|^C_"): return simple.call("C", 100e-9, "C", "farad")
	if _fits(words, "(?i)inductor|choke|^L_|coil"): return simple.call("L", 10e-6, "L", "henry")
	if _fits(words, "(?i)resistor|^R_|shunt"): return simple.call("R", _value("(?i)([\\d.]+)\\s*([mkM]?)\\s*(?:Ω|Ω|ohms?)", 1e3), "R", "ohms")
	if _fits(words, "(?i)solar|photovoltaic"):
		_param("isc", 0.1)
		_put("I1 %s %s {isc}\nD1 %s %s D1\n.model D1 D(IS=1n N=1.5)\nR1 %s %s 10k" % [b.id, a.id, a.id, b.id, a.id, b.id])
		_engine("BATTERY", [a, b], { "volts": "0.6", "ohms": "5" })
		return true
	if _fits(words, "(?i)battery|\\bcell\\b"):
		_param("volts", _value("([\\d.]+)\\s*V", 1.5 if _fits(words, "(?i)cell") else 9.0))
		_put("V1 a %s {volts}\nR1 a %s 0.1" % [b.id, a.id])
		_engine("BATTERY", [a, b], { "volts": _params[0].get_slice("=", 1) })
		return true
	if _fits(words, "(?i)photodiode|phototransistor|infrared|IR ") and library == "Sensor_Optical":
		_param("light", 10e-6)
		_put("* light is the current that the light makes\nD1 %s %s PH\nI1 %s %s {light}\n.model PH D(IS=1n N=1.5 CJO=20p)" % [pins[1].id, pins[0].id, pins[0].id, pins[1].id])
		_say("input(\"light\", 50, 0, 100)\nalways(function()\n    if light > 50 then %s:volts(%s:volts()) else %s:release() end\nend)" % [a.lua, b.lua, a.lua])
		return true
	return false

func _device() -> bool:
	if _fits(title, "^(D_|LED|D$|DIAC)"): return _bridge() if "Bridge" in title else _diodes()
	if title.begins_with("Q_"):
		if _fits(title, "TRIAC|SCR"): return _thyristor()
		return _transistors()
	if title.begins_with("Transformer"): return _transformer()
	if "Photo" in title: return _optical()
	if _fits(title, "^[RCL]_Pack|^[RC]_Network"):
		var network := "Network" in title
		var pairs := []
		if network: for p in pins.slice(1): pairs.append([pins[0], p])
		else:
			for u in _units().values(): if u.size() == 2: pairs.append(u)
			if pairs.is_empty():
				var n := pins.size() / 2
				var by_number := pins.duplicate()
				by_number.sort_custom(func(x, y): return x.id.to_int() < y.id.to_int())
				for i in n: pairs.append([by_number[i], by_number[2 * n - 1 - i]])
		var letter := title.left(1)
		_param("value", { "R": 10e3, "C": 100e-9, "L": 10e-6 }[letter])
		for i in pairs.size(): _put("%s%d %s %s {value}" % [letter, i + 1, pairs[i][0].id, pairs[i][1].id])
		return pairs.size() > 0
	if _fits(title, "^Opamp"): return _opamps()
	if _fits(title, "Potentiometer|R_Trim|R_Variable") and pins.size() == 3:
		_param("r", 10e3)
		_param("pos", 0.5)
		_put("R1 %s %s {r*max(pos,1u)}\nR2 %s %s {r*max(1-pos,1u)}" % [pins[0].id, pins[1].id, pins[1].id, pins[2].id])
		_engine("POT", [pins[0], pins[1], pins[2]])
		return true
	if _fits(title, "^Crystal") and pins.size() > 2:
		var two := _all("^(1|2|3|)$").slice(0, 2)
		if two.size() == 2:
			pins.sort_custom(func(x, _y): return x in two)
			_param("f", 16e6)
			_put("L1 %s a {1/(39.478*f*f*20f)}\nC1 a b 20f\nR1 b %s 30\nC0 %s %s 5p" % [two[0].id, two[1].id, two[0].id, two[1].id])
			return true
	return _two_pins()

func _clamps() -> bool:
	if pins.size() == 2: return _two_pins() or _diodes_between(pins[0], [pins[1]])
	var g := _ground()
	var lines := pins.filter(func(p): return p != g and p.type == "passive" and _fits(p.key, "(?i)IO|I/O|CH|^D|LINE|^K|^A|^$|TMDS"))
	return not g.is_empty() and lines.size() > 0 and not _fits(about, "(?i)switch|fuse") and _diodes_between(g, lines)

func _diodes_between(g: Dictionary, lines: Array) -> bool:
	_put("* each line is clamped to ground")
	for i in lines.size(): _put("D%d %s %s ESD" % [i + 1, g.id, lines[i].id])
	_put(".model ESD D(IS=1f N=1 RS=0.5 BV=%s IBV=1m CJO=3p)" % _short(_value("([\\d.]+)\\s*V", 6)))
	_say("-- It protects the lines and does nothing else.\nalways(function() end)")
	return true

func _transformer() -> bool:
	var coils := []
	for word in [["AA", "AB"], ["PA", "PB"], ["SA", "SB"], ["SC", "SD"], ["S1", "S2"], ["S3", "S4"]]:
		var a := _one("^%s$" % word[0])
		var b := _one("^%s$" % word[1])
		if a and b: coils.append([a, b])
	if coils.size() < 2:      # by their numbers: the primary comes first
		var list := pins.filter(func(p): return p.key == "" or p.key.is_valid_int())
		if list.size() % 2 or list.size() < 4 or list.size() > 8: return false
		coils.clear()
		for i in range(0, list.size(), 2): coils.append([list[i], list[i + 1]])
	_param("lp", 1.0 if _fits(about, "(?i)VA|mains|cast resin|50.?Hz") else 1e-3)
	_param("ratio", 1.0)
	_put("* ratio: turns of a secondary for one turn of the primary")
	var names := PackedStringArray()
	for i in coils.size():
		_put("R%d %s c%d 0.5\nL%d c%d %s {%s}" % [i + 1, coils[i][0].id, i + 1, i + 1, i + 1, coils[i][1].id, "lp" if i == 0 else "lp*ratio*ratio"])
		names.append("L%d" % (i + 1))
	var n := 1
	for i in names.size(): for k in range(i + 1, names.size()):
		_put("K%d %s %s 0.999" % [n, names[i], names[k]])
		n += 1
	_put("* a path for the current of a side that floats\n" + "\n".join(range(coils.size()).map(func(i): return "Rf%d %s 0 100Meg" % [i + 1, coils[i][1].id])))
	return true

func _motor() -> bool:
	var a := _one("^(\\+|M\\+|)$")
	var b := _one("^(-|M-)$")
	if b.is_empty() and pins.size() == 2: b = pins[1]
	if a.is_empty() or b.is_empty() or a == b: return false
	_param("r", 10)
	_param("l", 1e-3)
	_param("kv", 0.01)
	_put("* the winding, and the voltage that the turning motor makes. V(w) is its speed in rad/s\nR1 %s a {r}\nL1 a b {l}\nBe b %s V={kv}*V(w)\nBw 0 w I={kv}*(V(%s,a)/{r})\nCw w 0 1u\nRw w 0 10Meg" % [a.id, b.id, a.id])
	if pins.size() == 2: _engine("MOTOR", [a, b])
	else:
		var pwm := _one("PWM")
		if pwm.is_empty(): return true
		if "Servo" in title + about: _say("-- 1 ms is one end and 2 ms the other.\nalways(function()\n    shaft(clamp(map(%s:pulse(), 1000, 2000, -90, 90), -90, 90))\nend)" % pwm.lua)
		else: _say("always(function()\n    spin(3000 * %s:duty())\nend)" % pwm.lua)
	return true

func _valve() -> bool:
	var a := _one("^(A|P)$")
	var g := _one("^G1?$")
	var k := _one("^K$")
	if a.is_empty() or g.is_empty() or k.is_empty():
		var u: Array = _units().get(1, [])
		if u.size() != 3: return false
		a = u.filter(func(p): return p.type == "output")[0] if u.any(func(p): return p.type == "output") else u[0]
		g = u.filter(func(p): return p.type == "input")[0] if u.any(func(p): return p.type == "input") else u[1]
		k = u.filter(func(p): return p not in [a, g])[0]
	_param("mu", 100)
	_param("kg", 1060)
	_put("* Koren's formula of a triode, with the values of a 12AX7\nB1 %s %s I=(max(V(%s,%s),0)/600*ln(1+exp(600*(1/{mu}+V(%s,%s)/sqrt(300+max(V(%s,%s),0)^2)))))^1.4*2/{kg}" % [a.id, k.id, a.id, k.id, g.id, k.id, a.id, k.id])
	_put("Cga %s %s 1.7p\nCgk %s %s 1.6p\nRg %s %s 100Meg" % [g.id, a.id, g.id, k.id, g.id, k.id])
	return true

# ---- Amplifiers ----
func _rails() -> Array:
	var up := _one("^(V\\+|VS\\+|VCC\\+?|VDD|AVDD|VCC|V\\+\\+|VP|\\+VS|\\+V|\\+VCC|VS|VDDA|PVDD|VDDP)$")
	if up.is_empty(): up = _one("^(V(IN|BAT|SUP|O)?\\+|\\+.+)$")
	var down := _one("^(V-|VS-|VEE|VSS|VCC-|-VS|-V|-VCC|-VEE|VN|GND|AGND|PGND|SG|VSSA|V-/GND|GND/V-)$")
	return [up, down]

func _amps() -> Array:
	var out := []
	for u in _units().values():
		var o: Array = u.filter(func(p): return p.type in ["output", "open_collector", "tri_state"] and not _fits(p.key, "-$|N$|NC|BIAS|FAULT|REF"))
		var plus: Array = u.filter(func(p): return p.type in ["input", "passive"] and _fits(p.key, "^\\+$|^IN\\+$|^\\+IN$|^IN[A-D1-4]?\\+$|^\\+IN[A-D1-4]?$|^INP$|^VIN\\+$|^NON"))
		var minus: Array = u.filter(func(p): return p.type in ["input", "passive"] and _fits(p.key, "^-$|^IN-$|^-IN$|^IN[A-D1-4]?-$|^-IN[A-D1-4]?$|^INN$|^VIN-$|^INV"))
		if o.is_empty(): continue
		if plus.size() == o.size() and minus.size() == o.size(): for i in o.size(): out.append([plus[i], minus[i], o[i]])
		elif plus and minus and o.size() == 1: out.append([plus[0], minus[0], o[0]])
	return out

func _opamps() -> bool:
	var amps := _amps()
	var rails := _rails()
	if amps.is_empty(): return false
	var gbw := _value("(?i)([\\d.]+)\\s*([kMG])Hz", 0)
	if gbw == 0: gbw = 1e6
	_param("gbw", gbw)
	_param("voff", "0")
	_param("rout", 50)
	var up: String = rails[0].get("id", "vp")
	var down: String = rails[1].get("id", "vn")
	if rails[0].is_empty(): _put("* it has no supply pins: 15 V are inside\nVp vp 0 15")
	if rails[1].is_empty(): _put("Vn vn 0 -15" if rails[0].is_empty() else "Vn vn 0 0")
	for i in amps.size(): _put("X%d %s %s %s %s %s AMP" % [i + 1, amps[i][0].id, amps[i][1].id, up, down, amps[i][2].id])
	_put("* one amplifier: inputs, supply, output\n.subckt AMP inp inn vcc vee out\nRin inp inn 10Meg\nBg 0 a I=1m*(V(inp,inn)+{voff})\nRa a 0 100Meg\nCa a 0 {1m/(6.2831853*gbw)}\n* the output stays between the supplies\nDh a h LIMIT\nDl l a LIMIT\nBh h 0 V=V(vcc)-%s\nBl l 0 V=V(vee)+0.02\nEo o 0 a 0 1\nRo o out {rout}\nRq vcc vee 100k\n.model LIMIT D(N=0.05)\n.ends AMP" % ("0.02" if _fits(about, "(?i)rail.to.rail") else "1"))
	var power: Array = [rails[1], rails[0]]
	if rails[0] and rails[1] and amps.size() in [1, 2, 4] and library != "Amplifier_Audio":
		if amps.size() == 1: _engine("LM741" if not _fits(about, "(?i)rail.to.rail|CMOS|single.supply") else "MCP6002", [{}, amps[0][1], amps[0][0], power[0], {}, amps[0][2], power[1], {}] if not _fits(about, "(?i)rail.to.rail|CMOS|single.supply") else [amps[0][2], amps[0][1], amps[0][0], power[0], {}, {}, {}, power[1]])
		elif amps.size() == 2: _engine("MCP6002" if _fits(about, "(?i)rail.to.rail") else "TL072" if gbw >= 2.5e6 else "LM358", [amps[0][2], amps[0][1], amps[0][0], power[0], amps[1][0], amps[1][1], amps[1][2], power[1]])
		else: _engine("LM324", [amps[0][2], amps[0][1], amps[0][0], power[1], amps[1][0], amps[1][1], amps[1][2], amps[2][2], amps[2][1], amps[2][0], power[0], amps[3][0], amps[3][1], amps[3][2]])
	return true

func _comparators() -> bool:
	var amps := _amps()
	var rails := _rails()
	if amps.is_empty() or rails[0].is_empty() or rails[1].is_empty(): return false
	var open: bool = amps[0][2].type == "open_collector"
	_param("voff", "0")
	_param("delay", 300e-9)
	for i in amps.size():
		var a: Array = amps[i]
		var g: String = rails[1].id
		_put("Rin%d %s %s 10Meg\nBc%d c%d 0 V=0.5+0.5*tanh(2000*(V(%s,%s)+{voff}))\nRc%d c%d d%d 1k\nCc%d d%d 0 {delay/700}" % [i, a[0].id, a[1].id, i, i, a[0].id, a[1].id, i, i, i, i, i])
		_put("Bo%d %s %s I=V(%s,%s)*(1-V(d%d))/20\nRo%d %s %s 100Meg" % [i, a[2].id, g, a[2].id, g, i, i, a[2].id, g] if open else "Bo%d %s %s I=(V(%s,%s)-V(d%d)*V(%s,%s))/50" % [i, a[2].id, g, a[2].id, g, i, rails[0].id, g])
	if open and amps.size() == 2: _engine("LM393", [amps[0][2], amps[0][1], amps[0][0], rails[1], amps[1][0], amps[1][1], amps[1][2], rails[0]])
	elif open and amps.size() == 4: _engine("LM339", [amps[1][2], amps[0][2], rails[0], amps[0][1], amps[0][0], amps[1][1], amps[1][0], amps[2][1], amps[2][0], amps[3][1], amps[3][0], rails[1], amps[3][2], amps[2][2]])
	else:
		_say("always(function()")
		for a in amps: _say(("    if %s:volts() < %s:volts() then %s:set(false) else %s:release() end" % [a[0].lua, a[1].lua, a[2].lua, a[2].lua]) if open else "    %s:set(%s:volts() > %s:volts())" % [a[2].lua, a[0].lua, a[1].lua])
		_say("end)")
	return true

func _buffer() -> bool:
	var i := _one("^IN$")
	var o := _of_type(["output"])
	var rails := _rails()
	return i and o.size() == 1 and rails[0] and rails[1] and _amplify([[i, {}, o[0]]], 1.0, {}, rails)

func _gain() -> bool:
	var plus := _one("^(\\+|IN\\+|\\+IN|IN\\+\\d|VIN\\+|RS\\+|INP|VSENSE\\+|SENSE\\+|S\\+|IP\\+?)$")
	var minus := _one("^(-|IN-|-IN|IN-\\d|VIN-|RS-|INN|VSENSE-|SENSE-|S-|IP-)$")
	var o := _of_type(["output"])
	var rails := _rails()
	if rails[0].is_empty(): rails[0] = _supply()
	if plus.is_empty() or minus.is_empty() or o.is_empty() or rails[0].is_empty() or rails[1].is_empty(): return false
	var gain := _value("(?i)([\\d.]+)\\s*V/V", 0)
	if gain == 0: gain = _value("(?i)gain\\s*(?:of|=|:)?\\s*([\\d.]+)", 1.0 if _fits(about, "(?i)unity") else 0.0)
	if gain == 0: gain = 1.0 if library == "Amplifier_Difference" else 20.0
	return _amplify([[plus, minus, o[0]]], gain, _one("^(REF\\d?|VREF)$"), rails)

func _amplify(list: Array, gain: float, ref: Dictionary, rails: Array) -> bool:
	var g: Dictionary = rails[1]
	_param("gain", gain)
	_param("bw", _value("(?i)([\\d.]+)\\s*([kM])Hz", 500e3))
	_say("gain = %s\nalways(function()" % String.num(gain, 3))
	for i in list.size():
		var a: Array = list[i]
		var from := _v(a[0], a[1] if a[1] else {}) if a[1] else "V(%s)" % a[0].id
		var zero: String = "V(%s)" % ref.id if ref else "0" if a[1].is_empty() else "V(%s)" % g.id
		_put("Rin%d %s %s 1Meg\nBa%d a%d 0 V=min(max({gain}*%s+%s,V(%s)+0.02),V(%s)-0.05)\nRa%d a%d b%d 1k\nCa%d b%d 0 {1/(6283*bw)}\nEo%d o%d 0 b%d 0 1\nRo%d o%d %s 10" % [i, a[0].id, a[1].get("id", g.id), i, i, from, zero, g.id, rails[0].id, i, i, i, i, i, i, i, i, i, i, a[2].id])
		_say("    %s:volts(clamp(gain * (%s:volts()%s)%s, 0, %s:volts()))" % [a[2].lua, a[0].lua, " - %s:volts()" % a[1].lua if a[1] else "", " + %s:volts()" % ref.lua if ref else "", rails[0].lua])
	if ref: _put("Rr %s %s 100k" % [ref.id, g.id])
	_put("Rq %s %s 100k" % [rails[0].id, g.id])
	_say("end)")
	return true

func _hall_current() -> bool:
	var plus := _all("^IP\\+?$|^IP\\+")
	var minus := _all("^IP-")
	var o := _one("^(VIOUT|OUT|VOUT)$")
	if plus.is_empty() or minus.is_empty() or o.is_empty(): return false
	var v := _supply()
	var g := _ground()
	if v.is_empty() or g.is_empty(): return false
	var gain := _value("(?i)([\\d.]+)\\s*(m)V/A", 0.1)
	_param("gain", gain)
	_put("* the current goes through 1 mOhm, and the output is half of the supply without any\nRs %s %s 1m\nBo o 0 V=V(%s)+V(%s,%s)/2+{gain}*V(%s,%s)*1000\nRo o %s 100\nRq %s %s 500" % [plus[0].id, minus[0].id, g.id, v.id, g.id, plus[0].id, minus[0].id, o.id, v.id, g.id])
	_say("input(\"amps\", 0, -20, 20)\nalways(function()\n    %s:volts(%s:volts() / 2 + amps * %s)\nend)" % [o.lua, v.lua, String.num(gain, 4)])
	return true

# ---- Supplies ----
## The voltage that a regulator is made for, 0 for one that can be set.
func _volts_out() -> float:
	for pattern in ["(?i)fixed(?: output)?(?: voltage)?(?: of)?\\s*[-±+]?([\\d.]+)\\s*V", "(?i)([\\d.]+)\\s*V\\s*(?:fixed|output)", "(?i)output(?: voltage)?(?: of)?\\s*[-±+]?([\\d.]+)\\s*V", "(?i)([\\d.]+)\\s*V(?:\\s*,|$|\\s+(?:[\\d.]+\\s*m?A|LDO|low|linear|precision|ultra|series|shunt|voltage ref))"]:
		var v := _value(pattern, 0)
		if v > 0 and not (_fits(about, "(?i)adjustable") and "fixed" not in about.to_lower()): return v
	var m := _pattern("(?:^|\\D)[MLTU]\\w*79?[ML]?(05|06|08|09|12|15|18|24)|-(\\d+\\.\\d+)|_(\\d+\\.\\d+)").search(title)
	if m and not _fits(about, "(?i)adjustable"): return (m.get_string(1) + m.get_string(2) + m.get_string(3)).to_float()
	return 0.0

func _limit() -> float: return maxf(_value("(?i)([\\d.]+)\\s*-?\\s*([mµ]?)A\\b", 1.0), 0.01) * 1.3

func _linear() -> bool:
	var i := _one("^(VIN|VI|IN|VIN1|IN1|INPUT|VDD|VCC|V\\+|BIAS|VS|VINA)$")
	var o := _one("^(VOUT|VO|OUT|VOUT1|OUT1|OUTPUT|VREF|OUTF|REF|VOUTF|REFOUT|VR|OUTA|LX)$")
	var g := _ground()
	var fb := _one("^(FB|ADJ|ADJ/GND|GND/ADJ|VFB|SET|ADJUST|SENSE/ADJ|ADJ/SENSE|FB/.*|VADJ)$")
	if i.is_empty() or o.is_empty() or i == o or g.is_empty() and fb.is_empty(): return false
	var vout := _volts_out()
	var negative := _fits(about + title, "(?i)negative|\\b(LM|L|MC|UA)79|LM337")
	var floating := g.is_empty()            # an LM317: its reference is between output and ADJ
	var reference := vout if vout > 0 else 1.25 if floating else _value("(?i)([\\d.]+)\\s*V\\s*(?:reference|ref|FB|feedback)", 1.2)
	var on := _one("^(EN|ENABLE|/SHDN|SHDN|/SD|ON|ON//OFF|CE|INH|EN1)$")
	_param("vref", reference)
	_param("drop", 0.3 if _fits(about, "(?i)LDO|low.?drop") else 1.2 if library != "Reference_Voltage" else 0.1)
	_param("imax", _limit() if library != "Reference_Voltage" else 0.03)
	var watch := "V(%s,%s)" % ([o.id, fb.id] if floating else [fb.id if fb and vout == 0 else o.id, g.id])
	if negative: watch = "-" + watch
	var enable := ""
	if on and not negative and g: enable = "*(0.5+0.5*tanh(10*(V(%s,%s)-1)))" % [on.id, g.id]
	_put("* e is what the output should be. It rises until the output has its voltage, and stays drop below the input")
	if negative:
		_put("Be 0 e I=-1m*({vref}-%s)-0.1*min(0,V(e)-V(%s)-{drop})-0.1*max(0,V(e)-V(%s))\nCe e 0 10n\nRe e 0 1G" % [watch, i.id, g.id if g else "0"])
		_put("Bi i 0 V=min({imax},max(0,(V(%s)-V(e))/0.05))\nBo %s %s I=V(i)" % [o.id, o.id, i.id])
	else:
		_put("Be 0 e I=1m*({vref}%s-%s)-0.1*max(0,V(e)-V(%s)+{drop})-0.1*min(0,V(e))\nCe e 0 10n\nRe e 0 1G" % [enable, watch, i.id])
		_put("Bi i 0 V=min({imax},max(0,(V(e)-V(%s))/0.05))\nBo %s %s I=V(i)" % [o.id, i.id, o.id])
	_put("Rl %s %s 1Meg\nRq %s %s 10k" % [o.id, g.id if g else fb.id, i.id, g.id if g else o.id] if not floating else "Ra %s %s 25k" % [o.id, fb.id])
	if on: _put("Ron %s %s 1Meg" % [on.id, g.id if g else "0"])
	var allowed := "%s:%s()" % [on.lua, "high"] if on else "true"
	if vout > 0:
		if negative: _say("always(function()\n    if %s:volts() < -%s then %s:volts(-%s) else %s:release() end\nend)" % [i.lua, String.num(vout, 3), o.lua, String.num(vout, 3), o.lua])
		else: _say("vout = %s\nalways(function()\n    if %s then %s:volts(clamp(%s:volts() - 0.2, 0, vout)) else %s:release() end\nend)" % [String.num(vout, 4), allowed, o.lua, i.lua, o.lua])
	elif not negative:
		_say("-- The divider at %s sets the voltage.\nvout = 0\nevery(us(50), function()\n    local seen = %s\n    vout = clamp(vout + (%s - seen) * 0.5, 0, math.max(0, %s:volts() - 0.2))\n    if %s then %s:volts(vout) else %s:release() end\nend)" % [fb.get("name", "FB"), "%s:volts() - %s:volts()" % [o.lua, fb.lua] if floating else "%s:volts()" % fb.get("lua", o.lua), String.num(reference, 4), i.lua, allowed, o.lua, o.lua])
	return true

func _shunt() -> bool:
	var a := _one("^(A|ANODE|GND|-)$")
	var k := _one("^(K|CATHODE|\\+|V\\+)$")
	var ref := _one("^(REF|FB|ADJ)$")
	if a.is_empty() or k.is_empty() or _one("^(VIN|IN|VOUT|OUT)$"): return false
	var volts := _volts_out()
	if ref: volts = _value("(?i)([\\d.]+)\\s*V\\s*(?:ref)", 1.24 if "431L" in title or "LMV431" in title else 2.495)
	elif volts == 0: volts = _value("([\\d.]+)\\s*V", 2.5)
	_param("vref", volts)
	_put("* it takes as much current as keeps %s at vref\nBk %s %s I=min(0.1,max(0,V(e)))\nBe 0 e I=1m*(V(%s,%s)-{vref})-1m*min(0,V(e)+0.01)-1m*max(0,V(e)-0.1)*10\nCe e 0 20n\nRe e 0 100k" % [ref.get("name", "its voltage"), k.id, a.id, ref.get("id", k.id), a.id])
	_put("D1 %s %s D1\n.model D1 D(IS=1n)" % [a.id, k.id])
	if ref:
		_put("Rr %s %s 1Meg" % [ref.id, a.id])
		_say("-- It pulls its cathode down when REF is above the reference.\nalways(function()\n    if %s:volts() > %s then %s:volts(2) else %s:release() end\nend)" % [ref.lua, String.num(volts, 3), k.lua, k.lua])
	else: _engine("ZENER", [a, k], { "zener": _short(volts) })
	return true

func _buck() -> bool:
	if _fits(about, "(?i)boost|step.?up|invert|flyback|SEPIC|topswitch|tinyswitch") and not _fits(about, "(?i)buck(?!.?boost)|step.?down(?!/up|/inv)"): return false
	var i := _one("^(VIN|VI|IN|PVIN|VCC|VDD|VIN1|INPUT|V\\+|VS|PVIN1|AVIN)$")
	var sw := _one("^(SW|LX|PH|SW1|LX1|L|VSW|SWITCH|OUT|VOUT|OUTPUT|OUT1|SWE|EMIT|EMITTER|BUCKSW|L1)$")
	var g := _ground()
	var fb := _one("^(FB|VFB|FB1|FB/V?O(UT)?|VOUT/FB|FB/VOUT|FEEDBACK|ADJ|VSENSE|VOS|VO|VOUT|OUT|SENSE|VFB1)$", pins.filter(func(p): return p != sw))
	if i.is_empty() or sw.is_empty() or g.is_empty() or fb.is_empty(): return false
	var vout := _volts_out()
	_param("vref", vout if vout > 0 else _value("(?i)([\\d.]+)\\s*V\\s*(?:reference|ref|FB|feedback)", 0.8))
	_param("imax", _limit())
	_param("rsw", 0.1)
	_param("speed", 300)
	var on := _one("^(EN|ENABLE|/SHDN|SHDN|/SD|ON|ON//OFF|EN1|/ON/OFF|EN/UVLO|EN/.*)$")
	var enable := "*(0.5+0.5*tanh(10*(V(%s,%s)-1)))" % [on.id, g.id] if on else ""
	_put("* the average of its switching: %s has d times the input voltage, and d follows %s\n* speed: how fast it corrects, in Hz. Slower is steadier" % [sw.name, fb.name])
	_put("Be 0 d I=1m*(1-V(%s,%s)/{vref})%s-0.1*max(0,V(d)-0.95)-0.1*min(0,V(d))\nCd d 0 {1m/(6.28*speed)*4}\nRd d 0 1G" % [fb.id, g.id, enable])
	_put("Bs s %s V=V(d)*max(0,V(%s,%s))\nBr s %s I=min({imax},max(-{imax},V(s,%s)/{rsw}))\nBin %s %s I=V(d)*min({imax},max(-{imax},V(s,%s)/{rsw}))" % [g.id, i.id, g.id, sw.id, sw.id, i.id, g.id, sw.id])
	_put("Rq %s %s 10k\nRfb %s %s 10Meg" % [i.id, g.id, fb.id, g.id])
	if on: _put("Ron %s %s 1Meg" % [on.id, g.id])
	_say("-- The average of its switching: %s is what brings %s to the reference.\nvref = %s\nlevel = 0\nevery(us(50), function()\n    level = clamp(level + (vref - %s:volts()) * 0.2, 0, %s:volts())\n    if %s then %s:volts(level) else %s:release() end\nend)" % [sw.name, fb.name, _params[0].get_slice("=", 1).replace("m", "e-3"), fb.lua, i.lua, on.lua + ":high()" if on else "true", sw.lua, sw.lua])
	return true

func _boost() -> bool:
	var sw := _one("^(SW|LX|SW1|LX1|L|VSW|SWITCH|D|DRAIN|SWC|C)$")
	var g := _one("^(GND|PGND|GND1|S|SOURCE|VSS|AGND)$")
	var fb := _one("^(FB|VFB|FB1|FB/.*|.*/FB|ADJ|FEEDBACK|VOUT|OUT|C)$", pins.filter(func(p): return p != sw))
	var i := _one("^(VIN|VI|IN|VCC|VDD|V\\+|VBAT|BP|BP/M)$")
	if sw.is_empty() or g.is_empty() or fb.is_empty(): return false
	var vout := _volts_out()
	_param("vref", vout if vout > 0 else _value("(?i)([\\d.]+)\\s*V\\s*(?:reference|ref|FB|feedback)", 1.23))
	_param("f", clampf(_value("(?i)([\\d.]+)\\s*([kM])Hz", 500e3), 2e4, 3e6))
	_param("ron", 0.15)
	_param("imax", _limit())
	_put("* a switch from %s to ground. o is a ramp, and the switch is on while it is below d, which follows %s" % [sw.name, fb.name])
	_put("Vo o 0 PULSE(0 1 0 {0.97/f} {0.02/f} {0.005/f} {1/f})\nBe 0 d I=1u*(1-V(%s,%s)/{vref})-1m*max(0,V(d)-0.9)-1m*min(0,V(d))\nCd d 0 1n\nRd d 0 1G" % [fb.id, g.id])
	_put("Bg gate 0 V=0.5+0.5*tanh(50*(V(d)-V(o)))\nBs %s %s I=V(gate)*{imax}*tanh(V(%s,%s)/({ron}*{imax}))\nRs %s %s 1Meg\nCs %s %s 50p" % [sw.id, g.id, sw.id, g.id, sw.id, g.id, sw.id, g.id])
	if i: _put("Rq %s %s 5k" % [i.id, g.id])
	_put("Rfb %s %s 10Meg" % [fb.id, g.id])
	return true

func _module() -> bool:
	var i := _one("^(\\+VIN|VIN|VIN\\+|VI|IN|\\+VI|IN\\+|\\+IN|VCC|VI\\+|\\+VDC|AC/?\\(?L\\)?|L|AC1?|ACL?|VAC\\(L\\)|DC_?IN\\+?)$")
	var g := _one("^(-VIN|VIN-|GND|-VI|IN-|-IN|VI-|0V|INGND|GNDIN|-VDC|AC/?\\(?N\\)?|N|AC2|AC|ACN|VAC\\(N\\))$", pins.filter(func(p): return p != i))
	var o := _one("^(\\+VOUT|VOUT|VOUT\\+|\\+VO|VO\\+|VO|OUT|OUT\\+|\\+OUT|\\+VOUT1|\\+V|\\+VDCOUT|\\+DC|DC\\+|\\+VO1)$", pins.filter(func(p): return p not in [i, g]))
	var og := _one("^(-VOUT|VOUT-|-VO|VO-|0V|COM|OUT-|-OUT|GND|OUTGND|GNDOUT|-V|COMMON|-DC|DC-|-VO1|GND2)$", pins.filter(func(p): return p not in [i, o, g]))
	if og.is_empty(): og = g
	if i.is_empty() or o.is_empty() or g.is_empty(): return false
	var both = _fits(about, "(?i)dual output|±.*output") and _one("^(-VOUT|VOUT-|-VO|VO-|-V)$") and _one("^(0V|COM|COMMON)$")
	if both: og = _one("^(0V|COM|COMMON)$")
	var vout := _volts_out()
	if vout == 0: vout = 5.0
	_param("vout", vout)
	_param("imax", _value("(?i)([\\d.]+)\\s*(m?)A\\b", 1.0) * 1.2)
	_param("eff", 0.85)
	var ac := library == "Converter_ACDC"
	_put("* the output has its voltage while the input is there, and the input takes the power that goes out")
	_put("Bs s 0 V={vout}*(0.5+0.5*tanh(3*(%s-%s)))\nRs s f 1k\nCs f 0 1u" % ["abs(V(%s,%s))" % [i.id, g.id], "50" if ac else "max(2.5,{vout}*0.2)"])
	_put("Bi i 0 V=min({imax},max(0,(V(f)-V(%s,%s))/0.05))\nBo %s %s I=V(i)" % [o.id, og.id, og.id, o.id])
	if both:
		var n := _one("^(-VOUT|VOUT-|-VO|VO-|-V)$")
		_put("Bj j 0 V=min({imax},max(0,(V(f)-V(%s,%s))/0.05))\nBn %s %s I=V(j)" % [og.id, n.id, n.id, og.id])
	_put("Bp %s %s I=V(i)*V(f)/{eff}*V(%s,%s)/max(1,V(%s,%s)^2)\nRq %s %s 100k\nRf %s %s 10Meg" % [i.id, g.id, i.id, g.id, i.id, g.id, i.id, g.id, og.id, g.id if og != g else "0"])
	_say("vout = %s\nalways(function()\n    if math.abs(%s:volts() - %s:volts()) > 2.5 then %s:volts(vout) else %s:release() end\nend)" % [String.num(vout, 3), i.lua, g.lua, o.lua, o.lua])
	return true

func _load_switch() -> bool:
	var i := _one("^(VIN|IN|VCC|VDD|VIN1|IN1|VS|VBB|V\\+)$", _of_type(["power_in", "passive", "input"]))
	var o := _one("^(VOUT|OUT|VOUT1|OUT1|OUTPUT|LOAD)$")
	var on := _one("^(EN|/EN|ON|IN|/EN1|EN1|ON//OFF|INPUT|CTL|CE|SHDN|/SHDN|EN/.*)$", pins.filter(func(p): return p != i))
	var g := _ground()
	var supply := _one("^(VBB|VS|VCC|VDD|V\\+|VIN)$")
	if on.is_empty() and i.get("key") == "IN" and supply: on = i
	if on and on.key == "IN": i = supply
	if i.is_empty() or o.is_empty() or g.is_empty(): return false
	_param("ron", _value("(?i)([\\d.]+)\\s*([m]?)\\s*(?:Ω|Ω|ohms?)", 0.08))
	_param("imax", _limit())
	var low = on and _low(on)
	var gate := "(0.5%s0.5*tanh(10*(V(%s,%s)-1.2)))" % ["-" if low else "+", on.id, g.id] if on else "(0.5+0.5*tanh(10*(V(%s,%s)-1.5)))" % [i.id, g.id]
	_put("* a switch from %s to %s that limits its current\nBg s 0 V=%s\nRg s t 1k\nCg t 0 10n\nB1 %s %s I=V(t)*{imax}*tanh(V(%s,%s)/({ron}*{imax}))\nRl %s %s 1Meg\nRq %s %s 100k" % [i.name, o.name, gate, i.id, o.id, i.id, o.id, o.id, g.id, i.id, g.id])
	if on: _put("Ron %s %s 1Meg" % [on.id, g.id])
	_say("always(function()\n    if %s then %s:volts(%s:volts()) else %s:release() end\nend)" % ["%s:%s()" % [on.lua, "low" if low else "high"] if on else "true", o.lua, i.lua, o.lua])
	return true

# ---- Logic ----
var _vcc := ""
var _gnd := ""

## The level of an input as a node of its own, from 0 to 1.
func _input(p: Dictionary) -> String:
	var node: String = "in" + p.id
	var text := "Bi%s in%s 0 V=0.5+0.5*tanh(12*(2*V(%s,%s)/(abs(V(%s,%s))+10m)-1))\nRi%s %s %s 100Meg\nCi%s %s %s 5p" % [p.id, p.id, p.id, _gnd, _vcc, _gnd, p.id, p.id, _gnd, p.id, p.id, _gnd]
	if text not in _body: _put(text)
	return "V(%s)" % node

## An output that follows `what`, a formula from 0 to 1. `enable` is a formula too.
func _output(p: Dictionary, what: String, enable := "") -> void:
	_put("Bq%s q%s 0 V=%s\nRq%s q%s o%s 1k\nCq%s o%s 0 {delay/700}" % [p.id, p.id, what, p.id, p.id, p.id, p.id, p.id])
	var on := "*(%s)" % enable if enable else ""
	if p.type in ["open_collector", "open_drain"]: _put("Bo%s %s %s I=V(%s,%s)*(1-V(o%s))/{ron}%s" % [p.id, p.id, _gnd, p.id, _gnd, p.id, on])
	elif p.type == "open_emitter": _put("Bo%s %s %s I=V(%s,%s)*V(o%s)/{ron}%s" % [p.id, _vcc, p.id, _vcc, p.id, p.id, on])
	else: _put("Bo%s %s %s I=(V(%s,%s)-V(o%s)*V(%s,%s))/{ron}%s" % [p.id, p.id, _gnd, p.id, _gnd, p.id, _vcc, _gnd, on])
	_put("Rz%s %s %s 100Meg" % [p.id, p.id, _gnd])

static func _not(x: String) -> String: return "(1-%s)" % x
static func _and(list: Array) -> String: return "(%s)" % "*".join(list) if list else "1"
static func _or(list: Array) -> String: return _not(_and(list.map(_not)))
static func _xor(a: String, b: String) -> String: return "(%s+%s-2*%s*%s)" % [a, b, a, b]

func _logic_supply() -> bool:
	var v := _supply()
	var g := _ground()
	if v.is_empty() or g.is_empty(): return false
	_vcc = v.id
	_gnd = g.id
	_param("delay", 100e-9 if library.begins_with("4xxx") else 10e-9)
	_param("ron", 400 if library.begins_with("4xxx") else RON)
	_put("Rq %s %s 1Meg" % [_vcc, _gnd])
	return true

func _set_lua(p: Dictionary, what: String) -> String:
	if p.type in ["open_collector", "open_drain"]: return "if %s then %s:release() else %s:set(false) end" % [what, p.lua, p.lua]
	return "%s:set(%s)" % [p.lua, what]

func _logic() -> bool:
	if not _logic_supply(): return false
	return _gates() or _flip_flops() or _shifter() or _counter() or _decoder() or _selector() or _both_ways() or _digital_only()

func _gates() -> bool:
	var digits := _pattern("\\d+$").search(title)
	var words := about.to_lower() if about else str(GATES.get(digits.get_string().trim_prefix("74") if digits else "", ""))
	var kind := ""
	for test in [["xnor", "xnor|exclusive.nor"], ["xor", "xor|exclusive.or"], ["nand", "nand"], ["nor", "\\bnor\\b"], ["and", "\\band\\b(?!.*(reset|clear|preset|latch|enable))"], ["or", "\\bor\\b(?!.*(reset|clear|latch))"], ["not", "invert|\\bnot\\b"], ["buf", "buffer|driver|transceiver|translator|follower"]]:
		if _fits(words, test[1]):
			kind = test[0]
			break
	if kind == "" or _fits(words, "flip|counter|register|decoder|latch|multiplexer|monostable|encoder"): return false
	var jobs := []      # [output, inputs, enable or {}]
	for u in _units().values():
		var o := _of_type(["output", "tri_state", "open_collector"], u)
		var i := _of_type(["input"], u)
		if o.is_empty(): continue
		if o.size() == 1 and i:
			var enable := {}
			if kind in ["buf", "not"] and i.size() == 2:      # the input that is named, or the first one of a 125 or 126
				enable = _one("OE|EN|G$|^E", i)
				if enable.is_empty(): enable = i[0] if i[0].id.to_int() < i[1].id.to_int() or absi(i[0].id.to_int() - o[0].id.to_int()) > absi(i[1].id.to_int() - o[0].id.to_int()) else i[1]
				i = i.filter(func(p): return p != enable)
			elif kind in ["buf", "not"] and i.size() != 1: return false
			jobs.append([o[0], i, enable])
		else:      # A1 to Y1 and so on in one drawing
			var enables := _all("OE|^/?EN?\\d?$|^/?\\d?G\\d?$|^OE", i)
			for out in o:
				var n := _pattern("^\\D*?(\\d?)[YOQB](\\d*)[ABCD]?$").search(out.key)
				if not n: return false
				var number := n.get_string(1) + n.get_string(2)
				var mine: Array = i.filter(func(p):
					var k := _pattern("^(\\d?)(?:I|A|D|B|IN)(\\d*)$").search(p.key)
					return p not in enables and k != null and k.get_string(1) + k.get_string(2) == number)
				if mine.is_empty() or kind in ["buf", "not"] and mine.size() != 1: return false
				var group: Array = enables.filter(func(p): return p.key.contains(number.left(1)) and number.length() > 1)
				jobs.append([out, mine, group[0] if group else enables[0] if enables else {}])
	if jobs.is_empty(): return false
	var high_enable := _fits(title, "126|1G126|241") or _fits(about, "(?i)enable.*high|active.high")
	_say("always(function()")
	for j in jobs:
		var levels: Array = j[1].map(_input)
		var lua: Array = j[1].map(func(p): return p.lua + ":high()")
		var result: String = { "and": _and(levels), "nand": _not(_and(levels)), "or": _or(levels), "nor": _not(_or(levels)), "not": _not(levels[0]), "buf": levels[0] }.get(kind, "")
		var text: String = { "and": " and ".join(lua), "nand": "not (%s)" % " and ".join(lua), "or": " or ".join(lua), "nor": "not (%s)" % " or ".join(lua), "not": "not " + lua[0], "buf": lua[0] }.get(kind, "")
		if kind.begins_with("x"):
			result = levels.reduce(_xor)
			text = " ~= ".join(lua.map(func(l): return "(%s)" % l))
			if kind == "xnor":
				result = _not(result)
				text = "not (%s)" % text
		if j[2].is_empty():
			_output(j[0], result)
			_say("    " + _set_lua(j[0], text))
		else:
			_output(j[0], result, _input(j[2]) if high_enable else _not(_input(j[2])))
			_say("    if %s:%s() then %s else %s:release() end" % [j[2].lua, "high" if high_enable else "low", _set_lua(j[0], text), j[0].lua])
	_say("end)")
	return true

## A bit that keeps its value: node `name`, from 0 to 1. `data` comes in at the rising edge of `clock`.
func _bit(name: String, data: String, clock: String, reset := "", preset := "") -> void:
	var force := ""
	if reset: force += "-10m*V(%s)*%s" % ["#", reset]
	if preset: force += "+10m*(1-V(%s))*%s" % ["#", preset]
	_put("Bm%s 0 m%s I=1m*(%s-V(m%s))*u(0.35-%s)%s\nCm%s m%s 0 1p\nRm%s m%s 0 1G\nBn%s 0 %s I=1m*(V(m%s)-V(%s))*u(%s-0.65)%s\nCn%s %s 0 1p\nRn%s %s 0 1G" % [name, name, data, name, clock, force.replace("#", "m" + name), name, name, name, name, name, name, name, name, clock, force.replace("#", name), name, name, name, name])

func _clock() -> Dictionary: return _one("^/?(CLK|CP|CK|C|CLOCK|SRCLK|SHCP|CPA|CKA|\\d?CLK|\\d?CP|CP0)$")

func _flip_flops() -> bool:
	var latch := _fits(about, "(?i)latch(?!.*flip)")
	if not latch and not _fits(about, "(?i)flip.?flop|\\bD.?type|register") or _fits(about, "(?i)J.?K|shift|counter|address"): return false
	var jobs := []      # [D, Q, /Q, clock, reset, set]
	for u in _units().values():
		var clock := _one("^/?\\d?(CLK|CP|CK|C|CLOCK|LE|E|G|LATCH|>|CPLE)\\d?$", _of_type(["input"], u))
		var d := _all("^\\d?D\\d*$", _of_type(["input"], u))
		if clock.is_empty() or d.is_empty(): continue
		var reset := _one("^/?\\d?(CLR|R|MR|RST|RESET|RD|CD)\\d?$", _of_type(["input"], u))
		var preset := _one("^/?\\d?(PRE|S|SD|SET|PR)\\d?$", _of_type(["input"], u))
		for p in d:
			var n := _pattern("\\d+").search(p.key)
			var number := n.get_string() if n else ""
			var q = u.filter(func(o): return o.key in [ "Q" + number, number + "Q", "O" + number] and o.type != "input" and not _low(o))
			var nq = u.filter(func(o): return o.key in ["/Q" + number, "/" + number + "Q", "Q" + number, number + "Q"] and o.type != "input" and _low(o))
			if q.is_empty() and nq.is_empty(): return false
			jobs.append([p, q[0] if q else {}, nq[0] if nq else {}, clock, reset, preset])
	if jobs.is_empty(): return false
	var oe := _one("^/?(OE|OC|OEN|EN|G|M)\\d?$", _of_type(["input"]).filter(func(p): return p != jobs[0][3]))
	var enable := "" if oe.is_empty() else _not(_input(oe)) if _low(oe) or oe.key != "OEH" else _input(oe)
	var clocks := {}
	for i in jobs.size():
		var j: Array = jobs[i]
		var clock := _input(j[3])
		if _low(j[3]): clock = _not(clock)
		var reset := "" if j[4].is_empty() else _not(_input(j[4])) if _low(j[4]) else _input(j[4])
		var preset := "" if j[5].is_empty() else _not(_input(j[5])) if _low(j[5]) else _input(j[5])
		var name := "f%d" % i
		if latch: _put("Bn%s 0 %s I=1m*(%s-V(%s))*%s%s\nCn%s %s 0 1p\nRn%s %s 0 1G" % [name, name, _input(j[0]), name, clock, "-10m*V(%s)*%s" % [name, reset] if reset else "", name, name, name, name])
		else: _bit(name, _input(j[0]), clock, reset, preset)
		if j[1]: _output(j[1], "V(%s)" % name, enable)
		if j[2]: _output(j[2], _not("V(%s)" % name), enable)
		clocks.get_or_add(j[3].lua, []).append(i)
	_say("q = {}")
	for c in clocks:
		var j: Array = jobs[clocks[c][0]]
		if latch: continue
		_say("\n%s(%s, function()" % ["falls" if _low(j[3]) else "rises", c])
		for i in clocks[c]: _say("    q[%d] = %s:high()" % [i, jobs[i][0].lua])
		_say("end)")
	_say("\nalways(function()")
	for i in jobs.size():
		var j: Array = jobs[i]
		if latch: _say("    if %s:%s() then q[%d] = %s:high() end" % [j[3].lua, "low" if _low(j[3]) else "high", i, j[0].lua])
		if j[4]: _say("    if %s:%s() then q[%d] = false end" % [j[4].lua, "low" if _low(j[4]) else "high", i])
		if j[5]: _say("    if %s:%s() then q[%d] = true end" % [j[5].lua, "low" if _low(j[5]) else "high", i])
		var show := PackedStringArray()
		if j[1]: show.append("%s:set(q[%d])" % [j[1].lua, i])
		if j[2]: show.append("%s:set(not q[%d])" % [j[2].lua, i])
		if oe: _say("    if %s:low() then %s else %s end" % [oe.lua, " ".join(show), " ".join([j[1], j[2]].filter(func(p): return p).map(func(p): return p.lua + ":release()"))])
		else: _say("    " + " ".join(show))
	_say("end)")
	return true

func _shifter() -> bool:
	if not _fits(about, "(?i)shift") or _fits(about, "(?i)bidirectional|level"): return false
	var clock := _one("^(SRCLK|SHCP|CLK|CP|CK|SCK|CLOCK)$")
	var data := _all("^(SER|DS|D|A|B|DSA|DSB|SI|DATA|SDI|SIN|A1|A2)$", _of_type(["input"]))
	var outs := []
	for names in [["QA", "QB", "QC", "QD", "QE", "QF", "QG", "QH"], range(8).map(func(n): return "Q%d" % n), range(1, 9).map(func(n): return "Q%d" % n), range(8).map(func(n): return "O%d" % n)]:
		outs = names.map(func(n): return _one("^%s$" % n))
		if outs.all(func(p): return not p.is_empty()): break
	if clock.is_empty() or data.is_empty() or outs.any(func(p): return p.is_empty()): return false
	var latch := _one("^(RCLK|STCP|STR|LE|LATCH|RCK)$")
	var reset := _one("^/?(SRCLR|MR|CLR|R|RESET|CLEAR)$")
	var oe := _one("^/?(OE|G)$")
	var last := _one("^(QH'|QH\\*|Q7S|Q7'|QS|QS1|SQH|Q7\\*)$")
	var c := _input(clock)
	var r := "" if reset.is_empty() else _not(_input(reset)) if _low(reset) else _input(reset)
	for i in 8:
		_bit("s%d" % i, _and(data.map(_input)) if i == 0 else "V(s%d)" % (i - 1), c, r)
		if latch: _bit("t%d" % i, "V(s%d)" % i, _input(latch))
		_output(outs[i], "V(%s%d)" % ["t" if latch else "s", i], "" if oe.is_empty() else _not(_input(oe)) if _low(oe) else _input(oe))
	if last: _output(last, "V(s7)")
	_say("shift = 0\nlatch = 0\noutputs = {%s}\n\nrises(%s, function()\n    if %s then shift = (shift << 1 | (%s and 1 or 0)) & 0xff end\nend)" % [", ".join(outs.map(func(p): return p.lua)), clock.lua, "%s:%s()" % [reset.lua, "high" if _low(reset) else "low"] if reset else "true", " and ".join(data.map(func(p): return p.lua + ":high()"))])
	if latch: _say("\nrises(%s, function()\n    latch = shift\nend)" % latch.lua)
	_say("\nalways(function()")
	if reset: _say("    if %s:%s() then shift = 0 end" % [reset.lua, "low" if _low(reset) else "high"])
	var show := "setbits(outputs, %s)" % ("latch" if latch else "shift")
	if oe: _say("    if %s:%s() then\n        %s\n    else\n        for i = 1, 8 do outputs[i]:release() end\n    end" % [oe.lua, "low" if _low(oe) else "high", show])
	else: _say("    " + show)
	if last: _say("    %s:set(bit(shift, 7))" % last.lua)
	_say("end)")
	return true

func _counter() -> bool:
	if not _fits(about, "(?i)counter|divider") or _fits(about, "(?i)up/down|decade|BCD|johnson|10 states|programmable|down|preset|synchronous|div "): return false
	var groups := []
	for u in _units().values():
		var clock := _one("^/?\\d?(CLK|CP|CK|C|CLOCK|A)$", _of_type(["input"], u))
		var bits := _all("^Q[A-H]$|^Q\\d+$|^O\\d+$|^\\dQ[A-D]$|^\\dQ\\d$", _of_type(["output"], u))
		if clock.is_empty() or bits.size() < 2: continue
		bits.sort_custom(func(a, b): return a.key.naturalnocasecmp_to(b.key) < 0)
		groups.append([clock, bits, _one("^/?\\d?(CLR|MR|R|RST|RESET)$", _of_type(["input"], u)), _one("^(ENABLE|EN)$", u)])
	if groups.is_empty(): return false
	for k in groups.size():
		var g: Array = groups[k]
		var falls: bool = _low(g[0]) or _fits(title, "393|4024|4040|4020|4060")
		var clock := _input(g[0])
		if falls: clock = _not(clock)
		if g[3]: clock = _and([clock, _input(g[3])])
		var reset := "" if g[2].is_empty() else _not(_input(g[2])) if _low(g[2]) else _input(g[2])
		var first: int = _pattern("\\d+$").search(g[1][0].key).get_string().to_int() if _pattern("\\d+$").search(g[1][0].key) else 0
		var last: int = _pattern("\\d+$").search(g[1][-1].key).get_string().to_int() if _pattern("\\d+$").search(g[1][-1].key) else g[1].size() - 1
		var place := {}      # number of the bit -> pin. A 4060 has no Q0 to Q2
		for i in g[1].size():
			var n := _pattern("^[QO](\\d+)$").search(g[1][i].key)
			place[n.get_string(1).to_int() - (1 if first == 1 else 0) if n else i] = g[1][i]
		var count: int = place.keys().max() + 1
		var name := "c%d" % k
		for i in count:
			_bit("%sb%d" % [name, i], _not("V(%sb%d)" % [name, i]), clock if i == 0 else _not("V(%sb%d)" % [name, i - 1]), reset)
			if place.has(i): _output(place[i], "V(%sb%d)" % [name, i])
		_say("%s = 0\n%s(%s, function()\n    %s = (%s + 1) %% %d\nend)\nalways(function()" % [name, "falls" if falls else "rises", g[0].lua, name, name, 1 << count])
		if g[2]: _say("    if %s:%s() then %s = 0 end" % [g[2].lua, "low" if _low(g[2]) else "high", name])
		for i in place: _say("    %s:set(bit(%s, %d))" % [place[i].lua, name, i])
		_say("end)\n")
	return true

func _decoder() -> bool:
	if not _fits(about, "(?i)decoder|demultiplexer|demux") or _fits(about, "(?i)segment|latch|BCD"): return false
	var done := false
	_say("always(function()")
	for u in _units().values():
		var i := _of_type(["input"], u)
		var select := _all("^(A|S|\\dA|A\\d|S\\d|\\dA\\d|A[ABC]|B|C)$", i)
		var outs := _all("^/?\\d?[YOQ]\\d+$|^/?\\dY\\d$", _of_type(["output", "open_collector"], u))
		if select.size() < 2 or outs.size() != 1 << select.size(): continue
		select.sort_custom(func(a, b): return a.key < b.key)
		outs.sort_custom(func(a, b): return a.key.naturalnocasecmp_to(b.key) < 0)
		var enables := i.filter(func(p): return p not in select)
		var on: Array = enables.map(func(p): return _not(_input(p)) if _low(p) else _input(p))
		var levels: Array = select.map(_input)
		_say("    local on = %s\n    local n = bits({%s})" % [" and ".join(enables.map(func(p): return "%s:%s()" % [p.lua, "low" if _low(p) else "high"])) if enables else "true", ", ".join(select.map(func(p): return p.lua))])
		for n in outs.size():
			var chosen := _and(range(select.size()).map(func(k): return levels[k] if n >> k & 1 else _not(levels[k])) + on)
			_output(outs[n], _not(chosen) if _low(outs[n]) else chosen)
			_say("    " + _set_lua(outs[n], "%s(on and n == %d)" % ["not " if _low(outs[n]) else "", n]))
		done = true
	_say("end)")
	return done

func _selector() -> bool:
	if not _fits(about, "(?i)multiplex|select|\\bmux") or _fits(about, "(?i)analog|demult|BCD"): return false
	var select := _all("^(S|S\\d|A|B|C|SEL|A/B|/A/B|A\\d)$", _of_type(["input"]))
	var outs := _all("^/?(\\d?[YZQ]|[YZQ][A-D\\d]?|[A-D\\d]Y)$", _of_type(["output", "tri_state"]))
	var oe := _one("^/?(E|G|OE|STROBE|EN)$")
	if select.is_empty() or outs.is_empty(): return false
	select.sort_custom(func(a, b): return a.key < b.key)
	var levels: Array = select.map(_input)
	var jobs := []
	for o in outs:
		var word := _pattern("[YZQ/]").sub(o.key, "", true)
		var data := []
		for n in 1 << select.size():
			var found := _one("^(%sI%d|%sD%d|I%d%s|%s%s|D%d%s)$" % [word, n, word, n, n, word if word else "", word, "ABCDEFGH"[n] if n < 8 and word else "#", n, word], _of_type(["input"]).filter(func(p): return p not in select))
			if found: data.append(found)
		if data.size() != 1 << select.size(): return false
		jobs.append([o, data])
	_say("always(function()\n    local n = bits({%s}) + 1" % ", ".join(select.map(func(p): return p.lua)))
	for j in jobs:
		var terms: Array = range(j[1].size()).map(func(n): return _and(range(select.size()).map(func(k): return levels[k] if n >> k & 1 else _not(levels[k])) + [_input(j[1][n])]))
		var sum := "(%s)" % "+".join(terms)
		var tri: bool = j[0].type == "tri_state"
		var enable := "" if oe.is_empty() else _not(_input(oe)) if _low(oe) else _input(oe)
		if enable and not tri: sum = "%s*%s" % [sum, enable]
		_output(j[0], _not(sum) if _low(j[0]) else sum, enable if tri else "")
		var chosen := "({%s})[n]:high()" % ", ".join(j[1].map(func(p): return p.lua))
		var on := "%s:%s()" % [oe.lua, "low" if _low(oe) else "high"] if oe else ""
		if tri and oe: _say("    if %s then %s:set(%s%s) else %s:release() end" % [on, j[0].lua, "not " if _low(j[0]) else "", chosen, j[0].lua])
		else: _say("    %s:set(%s(%s%s))" % [j[0].lua, "not " if _low(j[0]) else "", chosen, " and " + on if on else ""])
	_say("end)")
	return true

## 74x245 and its like: A to B or B to A.
func _both_ways() -> bool:
	var way := _one("^(DIR|A->B|T/R|S/R|DR|T//R)$")
	var oe := _one("^/?(OE|CE|G|E)$")
	var pairs := []
	for a in _all("^A\\d+$"):
		var b := _one("^/?B%s$" % a.key.substr(1))
		if b: pairs.append([a, b])
	if way.is_empty() or pairs.size() < 2: return false
	var right := _input(way)
	var on := _not(_input(oe)) if oe else "1"
	_say("always(function()\n    local on = %s\n    local right = %s:high()" % [oe.lua + ":low()" if oe else "true", way.lua])
	for p in pairs:
		var levels := [_input(p[0]), _input(p[1])]
		for k in 2:
			var o: Dictionary = p[1 - k]
			_put("Bo%s %s %s I=(V(%s,%s)-%s*V(%s,%s))/{ron}*%s*%s" % [o.id, o.id, _gnd, o.id, _gnd, levels[k], _vcc, _gnd, on, right if k == 0 else _not(right)])
		_say("    if on and right then %s:set(%s:high()) else %s:release() end\n    if on and not right then %s:set(%s:high()) else %s:release() end" % [p[1].lua, p[0].lua, p[1].lua, p[0].lua, p[1].lua, p[0].lua])
	_say("end)")
	return true

## Counters and flip-flops with a program, and in SPICE only a load.
func _digital_only() -> bool:
	_body.clear()
	_params.clear()
	return _johnson() or _loaded_counter() or _jk()

func _johnson() -> bool:
	if not _fits(about, "(?i)johnson|decade counter with 10|10 decoded|4017"): return false
	var outs := range(10).map(func(n): return _one("^Q%d$" % n)).filter(func(p): return not p.is_empty())
	var clock := _clock()
	var reset := _one("^(RESET|R|MR|CLR)$")
	if clock.is_empty() or outs.size() < 8: return false
	var stop := _one("^/?(CKEN|EN|CLKINH|CP1|INH|E)$")
	var carry := _one("^/?(COUT|CO|CARRY|Q5-9)$")
	_say("n = 0\nrises(%s, function()\n    if %s then n = (n + 1) %% %d end\nend)\nalways(function()" % [clock.lua, stop.lua + ":low()" if stop else "true", outs.size()])
	if reset: _say("    if %s:high() then n = 0 end" % reset.lua)
	for i in outs.size(): _say("    %s:set(n == %d)" % [outs[i].lua, i])
	if carry: _say("    %s:set(n < %d)" % [carry.lua, outs.size() / 2])
	_say("end)")
	return true

## 74x160 to 163 and 190 to 193.
func _loaded_counter() -> bool:
	if not _fits(about + title, "(?i)counter|74\\w*1(6[0-3]|9[0-3])$"): return false
	var outs := ["A", "B", "C", "D"].map(func(l): return _one("^Q%s$" % l))
	var ins := ["A", "B", "C", "D"].map(func(l): return _one("^%s$" % l))
	if outs.any(func(p): return p.is_empty()):
		outs = range(4).map(func(n): return _one("^Q%d$" % n))
		ins = range(4).map(func(n): return _one("^[DP]%d$" % n))
	var load_pin := _one("^/?(LOAD|PE|PL|LD)$")
	if (outs + ins).any(func(p): return p.is_empty()) or load_pin.is_empty(): return false
	var up := _one("^(UP|CPU|CU)$")
	var down := _one("^(DOWN|CPD|CD)$")
	var clock := _clock()
	var reset := _one("^/?(CLR|MR|R|RESET)$")
	var top := 10 if _fits(title, "(160|162|190|192)$") or _fits(about, "(?i)BCD|decade") else 16
	var on := _all("^(ENP|ENT|CEP|CET|EP|ET)$")
	var clears := "%s:%s()" % [reset.lua, "low" if _low(reset) else "high"] if reset else "false"
	_say("n = 0\nouts = {%s}\nins = {%s}\n" % [", ".join(outs.map(func(p): return p.lua)), ", ".join(ins.map(func(p): return p.lua))])
	if up and down: _say("rises(%s, function() n = (n + 1) %% %d end)\nrises(%s, function() n = (n - 1) %% %d end)\nalways(function()\n    if %s:low() then n = bits(ins) end\n    if %s then n = 0 end" % [up.lua, top, down.lua, top, load_pin.lua, clears])
	elif clock: _say("rises(%s, function()\n    if %s:low() then n = bits(ins)\n    elseif %s then n = (n + 1) %% %d end\nend)\nalways(function()\n    if %s then n = 0 end" % [clock.lua, load_pin.lua, " and ".join(on.map(func(p): return p.lua + ":high()")) if on else "true", top, clears])
	else: return false
	var carry := _one("^(RCO|TC|CO|CARRY)$")
	_say("    setbits(outs, n)")
	if carry: _say("    %s:set(%s(n == %d))" % [carry.lua, "not " if _low(carry) else "", top - 1])
	_say("end)")
	return true

func _jk() -> bool:
	if not _fits(about, "(?i)J.?K"): return false
	var n := 0
	for u in _units().values():
		var j := _one("^J$", u)
		var k := _one("^/?K$", u)
		var c := _one("^/?(C|CP|CK|CLK)$", u)
		var q = u.filter(func(p): return p.key == "Q" and not _low(p))
		if j.is_empty() or k.is_empty() or c.is_empty() or q.is_empty(): continue
		n += 1
		_say("q%d = false\n%s(%s, function()\n    local j, k = %s:high(), %s:%s()\n    if j and k then q%d = not q%d elseif j then q%d = true elseif k then q%d = false end\nend)\nalways(function()" % [n, "falls" if _low(c) or not _fits(about, "(?i)pos") else "rises", c.lua, j.lua, k.lua, "low" if _low(k) else "high", n, n, n, n])
		for word in [["^/?(R|CLR|RD)$", "false"], ["^/?(S|PRE|PR|SD)$", "true"]]:
			var p := _one(word[0], u)
			if p: _say("    if %s:%s() then q%d = %s end" % [p.lua, "low" if _low(p) else "high", n, word[1]])
		for p in u: if p.key in ["Q", "/Q"] or p == q[0]: _say("    %s:set(%sq%d)" % [p.lua, "not " if _low(p) else "", n])
		_say("end)")
	return n > 0

# ---- From one side to the other ----
## Each input goes to the output of the same number: isolators, level translators, line drivers, gate drivers.
func _through() -> bool:
	var pairs := []
	var ins := _of_type(["input"]).filter(func(p): return not _fits(p.key, "^/?\\d?(OE|EN|E|DIR|SHDN|DISABLE|SEL|G|VREF|RE|DE)\\d?$|^DIR"))
	for o in _of_type(["output", "tri_state", "open_collector"]):
		var m := _pattern("^/?(?:V?O(?:UT)?_?|Y|B|A|Z|Q|TX|T)?([A-H]|\\d*)(?:O|OUT|Y|B|A|YB)?(\\d*)$").search(o.key)
		if not m: continue
		var word := m.get_string(1) + m.get_string(2)
		for p in ins:
			var k := _pattern("^/?(?:V?IN?_?|A|B|D|TX|T)?([A-H]|\\d*)(?:I|IN|A|B|YA)?(\\d*)$").search(p.key)
			if k and k.get_string(1) + k.get_string(2) == word and p != o and p.key != o.key:
				pairs.append([p, o])
				break
	if pairs.is_empty() and ins.size() == 1: for o in _of_type(["output", "tri_state", "open_collector"]): pairs.append([ins[0], o])
	if pairs.is_empty(): return false
	var sides := []      # supply and ground of the two sides
	for n in [["1", "A"], ["2", "B"]]:
		var v := _one("^(VDD|VCC|V)(%s|%s)$" % n)
		var g := _one("^(GND|VSS)(%s|%s|I?%s)$" % [n[0], n[1], n[0]])
		sides.append([v if v else _supply(), g if g else _ground()])
	if sides.any(func(s): return s[0].is_empty() or s[1].is_empty()): return false
	var one := pins.map(func(p): return p.id)
	_param("delay", 20e-9)
	_param("ron", RON)
	_say("always(function()")
	var second: Array = _side_of(sides)
	for pair in pairs:
		var from: Array = sides[1] if pair[0].id in second else sides[0]
		var to: Array = sides[1] if pair[1].id in second or sides[1][0] != sides[0][0] and from == sides[0] else sides[0]
		_vcc = from[0].id
		_gnd = from[1].id
		var level := _input(pair[0])
		_vcc = to[0].id
		_gnd = to[1].id
		var turned := _low(pair[1]) != _low(pair[0]) or _fits(about, "(?i)inverting") and not _fits(about, "(?i)non.?inverting")
		_output(pair[1], _not(level) if turned else level)
		_say("    " + _set_lua(pair[1], ("not " if turned else "") + pair[0].lua + ":high()"))
	_say("end)")
	for s in ([sides[0]] if sides[0][0] == sides[1][0] else sides): _put("Rq%s %s %s 10k" % [s[0].id, s[0].id, s[1].id])
	if sides[0][1] != sides[1][1]: _put("Rf %s %s 1G" % [sides[0][1].id, sides[1][1].id])
	return not one.is_empty()

## The pins of the second side: those on the same half of the package as its supply.
func _side_of(sides: Array) -> Array:
	if sides[0][0] == sides[1][0]: return []
	var half: int = pins.map(func(p): return p.id.to_int()).max() / 2
	var upper: bool = sides[1][0].id.to_int() > half
	return pins.filter(func(p): return (p.id.to_int() > half) == upper).map(func(p): return p.id)

func _gate_driver() -> bool:
	var pairs := []
	for word in [["HIN", "HO"], ["LIN", "LO"], ["HI", "HO"], ["LI", "LO"], ["INH", "HO"], ["INL", "LO"], ["INA", "OUTA"], ["INB", "OUTB"], ["IN1", "OUT1"], ["IN2", "OUT2"], ["IN", "OUT"], ["IN\\+", "OUT"], ["IN", "VO"], ["PWM", "HO"], ["IN", "HO"], ["IN", "LO"]]:
		var i := _one("^/?%s$" % word[0])
		var o := _one("^/?%s$" % word[1])
		if i and o and not pairs.any(func(p): return p[1] == o): pairs.append([i, o])
	var v := _supply()
	var g := _ground()
	if pairs.is_empty(): return _optocoupler() or _through()
	if v.is_empty() or g.is_empty(): return false
	var vb := _one("^(VB|HB|BOOT|BST|VBS|VBOOT|BS)$")
	var vs := _one("^(VS|HS|SW|PHASE|PH|LX)$")
	_param("ron", clampf(12.0 / _value("([\\d.]+)\\s*([m]?)A", 2.0), 0.5, 60))
	_param("delay", 50e-9)
	_say("always(function()")
	for pair in pairs:
		var high: bool = pair[1].key == "HO" and vb and vs
		_put("Bi%s in%s 0 V=0.5+0.5*tanh(5*(V(%s,%s)-1.6))\nRi%s %s %s 1Meg" % [pair[0].id, pair[0].id, pair[0].id, g.id, pair[0].id, pair[0].id, g.id])
		var level := "V(in%s)" % pair[0].id
		_vcc = vb.id if high else v.id
		_gnd = vs.id if high else g.id
		var turned = _low(pair[1]) != _low(pair[0]) or pair[0].key == "IN" and pair[1].key == "LO" or _fits(about, "(?i)(?<!non-)inverting") and not _fits(about, "(?i)non.?inverting")
		_output(pair[1], _not(level) if turned else level)
		if high: _say("    if %s:%s() then %s:volts(%s:volts()) else %s:volts(%s:volts()) end" % [pair[0].lua, "low" if turned else "high", pair[1].lua, vb.lua, pair[1].lua, vs.lua])
		else: _say("    %s:volts(%s:%s() and %s:volts() or 0)" % [pair[1].lua, pair[0].lua, "low" if turned else "high", v.lua])
	_put("Rq %s %s 20k" % [v.id, g.id])
	if vb and vs: _put("Rb %s %s 1Meg" % [vb.id, vs.id])
	_say("end)")
	return true

func _bridges() -> bool:
	var v := _one("^(VM|VS|VCC2|VBB|VMOT|VCC|VDD|VMA|VM1|VSA)$")
	var g := _ground()
	var pairs := []
	for word in [["IN1", "OUT1"], ["IN2", "OUT2"], ["IN3", "OUT3"], ["IN4", "OUT4"], ["AIN1", "AO1"], ["AIN2", "AO2"], ["BIN1", "BO1"], ["BIN2", "BO2"], ["AIN1", "AOUT1"], ["AIN2", "AOUT2"], ["BIN1", "BOUT1"], ["BIN2", "BOUT2"], ["1A", "1Y"], ["2A", "2Y"], ["3A", "3Y"], ["4A", "4Y"], ["FI", "OUT1"], ["RI", "OUT2"], ["INA", "OUTA"], ["INB", "OUTB"], ["IA", "OA"], ["IB", "OB"]]:
		var i := _one("^%s$" % word[0])
		var o := _one("^%s$" % word[1])
		if i and o: pairs.append([i, o])
	if pairs.is_empty() or v.is_empty() or g.is_empty(): return false
	var on := _one("^(EN|/SLEEP|/SLP|STBY|NSLEEP|/STBY|ENABLE|ENA|EN12|SLEEP)$")
	_param("ron", _value("(?i)([\\d.]+)\\s*([m]?)\\s*(?:Ω|Ω|ohms?)", 0.4))
	_param("delay", 200e-9)
	_say("always(function()")
	_vcc = v.id
	_gnd = g.id
	if on: _put("Bon on 0 V=0.5+0.5*tanh(5*(V(%s,%s)-1.5))\nRon %s %s 1Meg" % [on.id, g.id, on.id, g.id])
	for pair in pairs:
		_put("Bi%s in%s 0 V=0.5+0.5*tanh(5*(V(%s,%s)-1.5))\nRi%s %s %s 100k" % [pair[0].id, pair[0].id, pair[0].id, g.id, pair[0].id, pair[0].id, g.id])
		_output(pair[1], "V(in%s)" % pair[0].id, "V(on)" if on else "")
		_say("    if %s then %s:volts(%s:high() and %s:volts() or 0) else %s:release() end" % [on.lua + ":high()" if on else "true", pair[1].lua, pair[0].lua, v.lua, pair[1].lua])
	_put("Rq %s %s 10k" % [v.id, g.id])
	_say("end)")
	return true

func _optocoupler() -> bool:
	if not _fits(about + title, "(?i)opto|photo|solid.state|SSR|relay|CTR"): return false
	var sets := []      # [LED +, LED -, emitter or first contact, collector or second contact, base]
	for u in _units().values():
		var list: Array = u.filter(func(p): return p.key == "" or _fits(p.key, "^(\\d+|A|K|C|E|B|[A-Z]?~|\\+|-)$"))
		if list.any(func(p): return not p.id.is_valid_int()): return false
		list.sort_custom(func(a, b): return a.id.to_int() < b.id.to_int())
		if list.size() == 4: sets.append(list + [{}])
		elif list.size() == 5: sets.append([list[0], list[1], list[2], list[3], list[4]])
		elif list.size() == 3 and sets.is_empty(): return false
	if sets.is_empty(): return false
	var triac := _fits(about, "(?i)triac|solid.state|SSR|relay|mosfet")
	var ac := _fits(about, "(?i)AC/DC|AC opto|AC.input|bidirectional input")
	_param("ctr", clampf(_value("(?i)CTR\\D{0,6}(\\d+)", 100) / 100, 0.1, 20))
	_param("ron", 20)
	_say("-- The output conducts while its LED is lit.\nalways(function()")
	for i in sets.size():
		var s: Array = sets[i]
		_put("V%d %s l%d 0\nD%d l%d %s IR\nF%d f%d 0 V%d -1\nRc%d f%d 0 1k\nCc%d f%d 0 3n" % [i, s[0].id, i, i, i, s[1].id, i, i, i, i, i, i, i])
		if ac: _put("Dr%d %s l%d IR" % [i, s[1].id, i])
		var light := "max(0,V(f%d))/1k" % i if not ac else "abs(V(f%d))/1k" % i
		if triac: _put("Bo%d %s %s I=V(%s,%s)*((0.5+0.5*tanh(4k*(%s-2.5m)))/{ron}+0.01u)" % [i, s[2].id, s[3].id, s[2].id, s[3].id, light])
		else: _put("* the light makes a current that the output lets through until it is saturated\nBo%d %s %s I={ctr}*%s*tanh(max(0,V(%s,%s))/0.1)+V(%s,%s)*1n" % [i, s[3].id, s[2].id, light, s[3].id, s[2].id, s[3].id, s[2].id])
		if s[4]: _put("Rb%d %s %s 10Meg" % [i, s[4].id, s[2].id])
		_put("Rf%d %s %s 1G" % [i, s[1].id, s[2].id])
		_say("    if %s:volts() - %s:volts() > 1 then %s:volts(%s:volts()) else %s:release() end" % [s[0].lua, s[1].lua, s[3].lua, s[2].lua, s[3].lua])
	_put(".model IR D(IS=1e-14 N=1.8 RS=2 CJO=30p BV=6)")
	_say("end)")
	return true

func _relay() -> bool:
	var coil := [pins.filter(func(p): return p.id == "A1" or p.key == "A1"), pins.filter(func(p): return p.id == "A2" or p.key == "A2")]
	if coil[0].is_empty() or coil[1].is_empty(): return false
	var a: Dictionary = coil[0][0]
	var b: Dictionary = coil[1][0]
	var volts := _value("(?i)([\\d.]+)\\s*V?DC", 0)
	if volts == 0: volts = _value("(?i)coil\\D{0,12}([\\d.]+)\\s*V", 12)
	var poles := []      # [common, closed at rest, open at rest]
	for n in range(1, 9):
		var c := pins.filter(func(p): return p.id == "%d1" % n or p.id == "%d3" % n and not pins.any(func(q): return q.id == "%d1" % n))
		if c.is_empty(): continue
		var pole := [c[0], {}, {}]
		for p in pins: if p.id.length() == 2 and p.id[0] == str(n): pole[1 if p.id[1] == "2" else 2 if p.id[1] == "4" else 0] = p if p.id[1] in "24" else pole[0]
		poles.append(pole)
	if poles.is_empty(): return false
	_param("coil", volts)
	_param("rcoil", volts * volts / 0.36)
	_put("* the coil, and x, which is 1 while the contact is pulled in\nRc %s c {rcoil}\nLc c %s 50m\nBx y 0 V=0.5+0.5*tanh(20*(abs(V(%s,%s))/{coil}-0.6))\nRx y x 1k\nCx x 0 3u" % [a.id, b.id, a.id, b.id])
	_say("always(function()\n    local on = math.abs(%s:volts() - %s:volts()) > %s" % [a.lua, b.lua, String.num(volts * 0.6, 1)])
	for i in poles.size():
		var p: Array = poles[i]
		if p[1]:
			_put("Bc%d %s %s I=V(%s,%s)*(10*u(0.4-V(x))+1n)" % [i, p[0].id, p[1].id, p[0].id, p[1].id])
			_say("    if on then %s:release() else %s:volts(%s:volts()) end" % [p[1].lua, p[1].lua, p[0].lua])
		if p[2]:
			_put("Bo%d %s %s I=V(%s,%s)*(10*u(V(x)-0.6)+1n)" % [i, p[0].id, p[2].id, p[0].id, p[2].id])
			_say("    if on then %s:volts(%s:volts()) else %s:release() end" % [p[2].lua, p[0].lua, p[2].lua])
	_say("end)")
	return true

func _contacts() -> bool:
	var pairs := []
	if _fits(title, "^SW_DIP"):
		var n := pins.size() / 2
		var by_number := pins.duplicate()
		by_number.sort_custom(func(a, b): return a.id.to_int() < b.id.to_int())
		for i in n: pairs.append([by_number[i], by_number[2 * n - 1 - i]])
	elif pins.size() == 2: pairs.append([pins[0], pins[1]])
	elif pins.size() == 3 and _fits(title, "SPDT"):
		var c := _one("^(B|C|COM|2)$")
		if c.is_empty(): c = pins[1]
		var rest := pins.filter(func(p): return p != c)
		_param("pos", 0)
		_put("* pos: 0 is one end, 1 the other\nR1 %s %s {10m+1G*pos}\nR2 %s %s {10m+1G*(1-pos)}" % [c.id, rest[0].id, c.id, rest[1].id])
		_say("input(\"position\", 0, 0, 1)\nalways(function()\n    if position < 0.5 then\n        %s:volts(%s:volts()) %s:release()\n    else\n        %s:volts(%s:volts()) %s:release()\n    end\nend)" % [rest[0].lua, c.lua, rest[1].lua, rest[1].lua, c.lua, rest[0].lua])
		return true
	elif _fits(title, "(?i)push|SPST") and pins.size() == 4:
		pairs.append([pins[0], pins[2]] if pins[0].key == pins[1].key else [pins[0], pins[1]])
	if pairs.is_empty(): return false
	_param("on", 0)
	_put("* on: 1 is closed. Between the ends of a time: replace R1 by a switch, such as S1 1 2 c 0 SW")
	for i in pairs.size(): _put("R%d %s %s {on > 0.5 ? 10m : 1G}" % [i + 1, pairs[i][0].id, pairs[i][1].id])
	if pairs.size() > 1:
		for i in pairs.size(): _say("input(\"s%d\", 0, 0, 1)" % (i + 1))
		_say("always(function()")
		for i in pairs.size(): _say("    if s%d > 0.5 then %s:volts(%s:volts()) else %s:release() end" % [i + 1, pairs[i][1].lua, pairs[i][0].lua, pairs[i][1].lua])
		_say("end)")
	else: params = { "behaviour": "Button" if _fits(title, "(?i)push") else "Switch", "a": pairs[0][0].node, "b": pairs[0][1].node }
	return true

func _switches() -> bool:
	var jobs := []      # [a, b, control]
	var g := _ground()
	var v := _supply()
	if g.is_empty() or v.is_empty(): return false
	for u in _units().values():
		var control := _of_type(["input"], u)
		var ends := _of_type(["passive", "bidirectional"], u).filter(func(p): return p not in [g, v] and not _fits(p.key, "^V"))
		if control.size() == 1 and ends.size() == 2: jobs.append([ends[0], ends[1], control[0]])
	if jobs.is_empty(): return _selector_switch(v, g)
	var closed := _fits(about, "(?i)normally.?(closed|ON)\\b")
	_param("ron", _value("(?i)([\\d.]+)\\s*(?:Ω|Ω|ohms?)", 50))
	_say("always(function()")
	for i in jobs.size():
		var j: Array = jobs[i]
		_put("Bs%d %s %s I=V(%s,%s)*((0.5%s0.5*tanh(8*(V(%s,%s)-1.5)))/{ron}+0.1n)\nRc%d %s %s 10Meg" % [i, j[0].id, j[1].id, j[0].id, j[1].id, "-" if closed else "+", j[2].id, g.id, i, j[2].id, g.id])
		_say("    if %s:%s() then %s:volts(%s:volts()) else %s:release() end" % [j[2].lua, "low" if closed else "high", j[1].lua, j[0].lua, j[1].lua])
	_put("Rq %s %s 1Meg" % [v.id, g.id])
	_say("end)")
	return true

## 4051 and its like: one of many.
func _selector_switch(v: Dictionary, g: Dictionary) -> bool:
	var select := _all("^(S\\d|A\\d|A|B|C|SEL)$", _of_type(["input"]))
	if select.is_empty(): return false
	select.sort_custom(func(a, b): return a.key < b.key)
	var off := _one("^/?(E|INH|EN|G)$")
	var groups := []
	for word in [["X|Z|COM|D|A|OUT/IN|COMOUT/IN", "(?:X|Y|CH|S|A|NO|I/O|IN/OUT)"], ["Y", "Y"], ["Z", "Z"], ["1Z|DA|COMA", "(?:1Y|S\\d?A|NOA)"], ["2Z|DB|COMB", "(?:2Y|S\\d?B|NOB)"]]:
		var common := _one("^(%s)$" % word[0], pins.filter(func(p): return p not in select))
		var ends := range(1 << select.size()).map(func(n): return _one("^%s%d$" % [word[1], n], pins.filter(func(p): return p not in select)))
		if common and ends.all(func(p): return not p.is_empty()): groups.append([common, ends])
	if groups.is_empty(): return false
	_param("ron", _value("(?i)([\\d.]+)\\s*(?:Ω|Ω|ohms?)", 80))
	_vcc = v.id
	_gnd = g.id
	var levels: Array = select.map(_input)
	var on := [] if off.is_empty() else [_not(_input(off))] if off.key != "EN" or _low(off) else [_input(off)]
	_say("always(function()\n    local n = bits({%s})%s" % [", ".join(select.map(func(p): return p.lua)), "\n    if %s:%s() then n = -1 end" % [off.lua, "high" if off.key != "EN" or _low(off) else "low"] if off else ""])
	for k in groups.size():
		var c: Dictionary = groups[k][0]
		for n in groups[k][1].size():
			var p: Dictionary = groups[k][1][n]
			_put("Bs%d_%d %s %s I=V(%s,%s)*(%s/{ron}+0.1n)" % [k, n, c.id, p.id, c.id, p.id, _and(range(select.size()).map(func(b): return levels[b] if n >> b & 1 else _not(levels[b])) + on)])
		_say("    local from = ({[0] = %s})[n]\n    if from then %s:volts(from:volts()) else %s:release() end" % [", ".join(groups[k][1].map(func(p): return p.lua)), c.lua, c.lua])
	_put("Rq %s %s 1Meg" % [v.id, g.id])
	_say("end)")
	return true

# ---- Time ----
func _oscillator() -> bool:
	var o := _one("^(OUT|OUTPUT|CLK|Q|FOUT|OUT\\+|CLKOUT|OUT1|RFOUT|F|CLK0|CLK\\+)$")
	if o.is_empty() and _of_type(["output"]).size() == 1: o = _of_type(["output"])[0]
	var v := _supply()
	var g := _ground()
	if o.is_empty() or v.is_empty() or g.is_empty(): return false
	var f := _value("(?i)([\\d.]+)\\s*([kM])Hz", 0)
	if f == 0: f = 10e6
	_param("f", f)
	_put("* a square wave as high as its supply\nVo o 0 PULSE(0 1 0 {0.02/f} {0.02/f} {0.48/f} {1/f})\nBo s 0 V=V(%s)+V(o)*V(%s,%s)\nRo s %s 50\nRq %s %s 1k" % [g.id, v.id, g.id, o.id, v.id, g.id])
	_say("-- The simulation can do up to 5 MHz here.\nhertz = %d\nevery(us(math.max(0.1, 500000 / hertz)), function()\n    %s:set(%s:low())\nend)" % [mini(int(f), 5000000), o.lua, o.lua])
	return true

func _timer() -> bool:
	if not _fits(about + title, "555|556"): return false
	var v := _supply()
	var g := _ground()
	var found := 0
	var first := []
	for u in _units().values():
		var p: Array = ["^(TRIG|TR|TRIGGER)$", "^(OUT|Q|OUTPUT)$", "^/?(RST|R|RESET)$", "^(CONT|CV|CTRL|CONTROL|CVOLT)$", "^(THRES|THR|THRESHOLD)$", "^(DISCH|DIS|DISCHARGE)$"].map(func(n): return _one(n, u))
		if p.any(func(x): return x.is_empty()): continue
		found += 1
		if first.is_empty(): first = p
		_put("X%d %s %s %s %s %s %s %s %s T555" % [found, g.id, p[0].id, p[1].id, p[2].id, p[3].id, p[4].id, p[5].id, v.id])
	if found == 0 or v.is_empty() or g.is_empty(): return false
	_put(".subckt T555 gnd trig out rst cv thr dis vcc\n* the divider with 2/3 and 1/3 of the supply\nR1 vcc cv 5k\nR2 cv low 5k\nR3 low gnd 5k\n* q is the flip-flop: TRIG sets it, THR clears it, and TRIG wins\nBq 0 q I=1m*(u(V(low)-V(trig))*(1-V(q))*10-u(V(thr)-V(cv))*u(V(trig)-V(low))*V(q)*3-u(0.7-V(rst,gnd))*V(q)*20)")
	_put("Cq q 0 100p\nRq q 0 1G\nBo o 0 V=V(gnd)+0.1+(V(vcc,gnd)-1.3)*(0.5+0.5*tanh(20*(V(q)-0.5)))\nRo o out 10\nBd dis gnd I=max(0,V(dis,gnd))*(0.5-0.5*tanh(20*(V(q)-0.5)))/10\nRt trig gnd 100Meg\nRh thr gnd 100Meg\n.ends T555")
	if found == 1: _engine("TLC555" if _fits(about + title, "(?i)CMOS|7555|LMC|TLC") else "NE555", [g, first[0], first[1], first[2], first[3], first[4], first[5], v])
	return true

func _supervisor() -> bool:
	var v := _supply()
	var g := _ground()
	var o := _one("^/?(RESET|RST|OUT|RES|VOUT|RESETOUT|MRES)$", _of_type(["output", "open_collector"]))
	if v.is_empty() or g.is_empty() or o.is_empty(): return false
	var volts := _value("(?i)([\\d.]+)\\s*V(?:nom)?\\s*(?:threshold|reset)", 0)
	if volts == 0: volts = _value("(?i)threshold\\D{0,10}([\\d.]+)\\s*V", 2.93)
	var low = _low(o) or o.key == "OUT" or not _fits(about, "(?i)active.high")
	_param("vth", volts)
	_param("wait", 1e-3)
	_put("* w rises while the supply is good, and falls at once when it is not\nBw 0 w I=1u*(u(V(%s,%s)-{vth})*(1-V(w))*0.7/%s-u({vth}-V(%s,%s))*V(w)*1000)\nCw w 0 1n\nRw w 0 1T" % [v.id, g.id, "({wait}*1000)", v.id, g.id])
	var good := "(0.5+0.5*tanh(50*(V(w)-0.5)))"
	if o.type == "open_collector": _put("Bo %s %s I=V(%s,%s)*(%s)/50+V(%s,%s)*1n" % [o.id, g.id, o.id, g.id, "1-" + good if low else good, o.id, g.id])
	else: _put("Bo %s %s I=(V(%s,%s)-V(%s,%s)*(%s))/50" % [o.id, g.id, o.id, g.id, v.id, g.id, good if low else "1-" + good])
	_put("Rq %s %s 500k" % [v.id, g.id])
	var clear := "%s:%s" % [o.lua, "release()" if o.type == "open_collector" else "set(%s)" % str(low)]
	_say("threshold = %s\nalways(function()\n    if %s:volts() > threshold then %s else %s:set(%s) end\nend)" % [String.num(volts, 3), v.lua, clear, o.lua, str(not low)])
	return true

# ---- Sensors, buses, memories, screens ----
func _analog_sensor() -> bool:
	var v := _supply()
	var g := _ground()
	var o := _one("^(OUT|VOUT|VO|VS|OUTPUT|AOUT|SIG|DOUT|DO|DQ|Q|OUT\\+)$", _of_type(["output", "open_collector", "passive"]))
	if v.is_empty() or g.is_empty() or o.is_empty() or v == o or _one("^(SDA|SCK|SCL|SCLK)$") or _fits(about, "(?i)1-wire|one.wire|digital temp"): return false
	if library == "Sensor_Temperature":
		var slope := _value("(?i)(-?[\\d.]+)\\s*(m)V/", 0.01)
		_param("temp_c", 25)
		_param("slope", slope)
		_param("zero", 0.0 if _fits(title, "LM35|LM34") else 0.5 if slope > 0 else 1.0)
		_put("* temp_c is the temperature, slope the volts for each degree, zero the output at 0 degrees\nBo o 0 V=V(%s)+min(max({zero}+{slope}*{temp_c},0),V(%s,%s))\nRo o %s 100\nRq %s %s 50k" % [g.id, v.id, g.id, o.id, v.id, g.id])
		_say("input(\"temperature\", 25, -40, 125)\nalways(function()\n    %s:volts(clamp(%s + temperature * %s, 0, %s:volts()))\n    show(temperature, \"C\")\nend)" % [o.lua, _params[2].get_slice("=", 1).replace("500m", "0.5"), String.num(slope, 4), v.lua])
		return true
	if o.type == "open_collector" or _fits(about, "(?i)switch|latch|digital|receiver"):
		_param("on", 0)
		_put("* on: 1 while it senses something\nBo %s %s I=V(%s,%s)*({on}/50+10n)\nRu %s %s 10k\nRq %s %s 10k" % [o.id, g.id, o.id, g.id, v.id, o.id, v.id, g.id])
		_say("input(\"active\", 0, 0, 1)\nalways(function()\n    if active > 0.5 then %s:set(false) else %s:%s end\nend)" % [o.lua, o.lua, "pullup()"])
		return true
	_param("level", 0.5)
	_put("* level: what it measures, from 0 to 1\nBo o 0 V=V(%s)+{level}*V(%s,%s)\nRo o %s 100\nRq %s %s 5k" % [g.id, v.id, g.id, o.id, v.id, g.id])
	_say("input(\"level\", 50, 0, 100)\nalways(function()\n    %s:volts(%s:volts() * level / 100)\nend)" % [o.lua, v.lua])
	return true

func _optical() -> bool:
	var a := _one("^A$")
	var k := _one("^K$")
	var c := _one("^C$")
	var e := _one("^E$")
	if c and e:
		_param("light", 1e-3)
		if a and k: _put("V1 %s l 0\nD1 l %s IR\nBo %s %s I=max(0,I(V1))*0.1*tanh(max(0,V(%s,%s))/0.1)\n.model IR D(IS=1e-14 N=1.8 RS=2)" % [a.id, k.id, c.id, e.id, c.id, e.id])
		else: _put("* light is the current that the light makes\nBo %s %s I={light}*tanh(max(0,V(%s,%s))/0.1)" % [c.id, e.id, c.id, e.id])
		_say("input(\"light\", 0, 0, 1)\nalways(function()\n    if light > 0.5 then %s:volts(%s:volts()) else %s:release() end\nend)" % [c.lua, e.lua, c.lua])
		return true
	return a and k and pins.size() <= 3 and _diodes()

func _transceiver() -> bool:
	var v := _supply()
	var g := _ground()
	if v.is_empty() or g.is_empty(): return false
	_vcc = v.id
	_gnd = g.id
	var ro := _one("^(RO|R|RXD|RX|RXO)$", _of_type(["output", "tri_state", "open_collector"]))
	var di := _one("^(DI|D|TXD|TX)$", _of_type(["input"]))
	var a := _one("^(A|CANH|A/Y|DO/RI)$")
	var b := _one("^(B|CANL|B/Z|/DO//RI)$")
	if ro and di and a and b:
		_param("delay", 100e-9)
		_param("ron", 30)
		var can = a.key == "CANH"
		var de := _one("^/?(DE|EN)$")
		var re := _one("^/?RE$")
		var data := _input(di)
		var on := _not(data) if can else _input(de) if de else "1"
		if can: _put("* a 0 at %s drives the pair apart, a 1 lets it go\nBh %s %s I=max(0,V(%s,%s)-1)*%s/{ron}\nBl %s %s I=max(0,V(%s,%s)-1)*%s/{ron}\nRh %s c 15k\nRl %s c 15k\nBc c 0 V=V(%s)+V(%s,%s)/2" % [di.name, v.id, a.id, v.id, a.id, on, b.id, g.id, b.id, g.id, on, a.id, b.id, g.id, v.id, g.id])
		else: _put("* the driver of the pair\nBa %s %s I=(V(%s,%s)-V(%s,%s)*%s)*%s/{ron}\nBb %s %s I=(V(%s,%s)-V(%s,%s)*%s)*%s/{ron}\nRa %s %s 24k\nRb %s %s 24k" % [a.id, g.id, a.id, g.id, v.id, g.id, data, on, b.id, g.id, b.id, g.id, v.id, g.id, _not(data), on, a.id, g.id, b.id, g.id])
		_output(ro, "(0.5%s0.5*tanh(20*(V(%s,%s)%s)))" % ["-" if can else "+", a.id, b.id, "-0.7" if can else "+0.1"], _not(_input(re)) if re else "")
		_put("Rq %s %s 2k" % [v.id, g.id])
		if can: _say("always(function()\n    if %s:low() then %s:volts(3.5) %s:volts(1.5) else %s:release() %s:release() end\n    %s:set(not (%s:volts() - %s:volts() > 0.7))\nend)" % [di.lua, a.lua, b.lua, a.lua, b.lua, ro.lua, a.lua, b.lua])
		else: _say("always(function()\n    if %s then %s:set(%s:high()) %s:set(%s:low()) else %s:release() %s:release() end\n    if %s then %s:set(%s:volts() - %s:volts() > -0.1) else %s:release() end\nend)" % [de.lua + ":high()" if de else "true", a.lua, di.lua, b.lua, di.lua, a.lua, b.lua, re.lua + ":low()" if re else "true", ro.lua, a.lua, b.lua, ro.lua])
		return true
	var pairs := []      # RS-232: its own supplies are +-6 V, and every channel inverts
	for n in ["1", "2", "3", "4", "5"]:
		for word in [["T%sIN", "T%sOUT", true], ["R%sIN", "R%sOUT", false], ["DIN%s", "DOUT%s", true], ["RIN%s", "ROUT%s", false]]:
			var i := _one("^%s$" % (word[0] % n))
			var o := _one("^%s$" % (word[1] % n))
			if i and o: pairs.append([i, o, word[2]])
	if pairs.is_empty(): return false
	_param("delay", 1e-6)
	_param("ron", 300)
	_say("always(function()")
	for p in pairs:
		if p[2]:
			_put("Bt%s t%s 0 V=-5.5*tanh(5*(V(%s,%s)-1.4))\nRt%s t%s %s {ron}\nRi%s %s %s 1Meg" % [p[0].id, p[0].id, p[0].id, g.id, p[0].id, p[0].id, p[1].id, p[0].id, p[0].id, g.id])
			_say("    %s:volts(%s:high() and -5.5 or 5.5)" % [p[1].lua, p[0].lua])
		else:
			_put("Ri%s %s %s 5k" % [p[0].id, p[0].id, g.id])
			_output(p[1], "(0.5-0.5*tanh(5*(V(%s,%s)-1.4)))" % [p[0].id, g.id])
			_say("    %s:set(%s:volts() < 1.4)" % [p[1].lua, p[0].lua])
	_put("Rq %s %s 2k" % [v.id, g.id])
	_say("end)")
	return true

func _parallel_memory() -> bool:
	var address := _all("^A\\d+$", _of_type(["input"]))
	var data := _all("^(I/O|D|Q|DQ|IO|O)\\d+$", _of_type(["bidirectional", "tri_state", "output"]))
	if address.size() < 4 or data.size() < 4: return false
	address.sort_custom(func(a, b): return a.key.naturalnocasecmp_to(b.key) < 0)
	data.sort_custom(func(a, b): return a.key.naturalnocasecmp_to(b.key) < 0)
	var select := _all("^/?(CE|CS|E|CE1|CS1|E1)$")
	var read := _all("^/?(OE|G|RD)$")
	var write := _one("^/?(WE|W|R/W|WR|PGM)$") if library != "Memory_ROM" else {}
	var when := func(list: Array) -> String: return " and ".join(list.map(func(p): return "%s:%s()" % [p.lua, "low" if _low(p) or library == "Memory_RAM" else "low"]))
	_say("memory = {}\naddress = {%s}\ndata = {%s}\n\nalways(function()\n    local selected = %s\n    local at = bits(address)" % [", ".join(address.map(func(p): return p.lua)), ", ".join(data.map(func(p): return p.lua)), when.call(select) if select else "true"])
	if write and library != "Memory_EPROM": _say("    if selected and %s:low() then\n        for i = 1, #data do data[i]:release() end\n        memory[at] = bits(data)\n    elseif selected%s then" % [write.lua, " and " + when.call(read) if read else ""])
	else: _say("    if selected%s then" % (" and " + when.call(read) if read else ""))
	_say("        setbits(data, memory[at] or %s)\n    else\n        for i = 1, #data do data[i]:release() end\n    end\nend)" % ("0" if library == "Memory_RAM" else "(1 << #data) - 1"))
	return true

func _serial_memory() -> bool:
	var size := _value("(?i)([\\d.]+)\\s*([kM])\\s*(?:i?b|bits?)\\b", 0) * 1.024 / 8
	if size == 0: size = 4096
	if _one("^SDA$") and _one("^SCL$"):
		var chip := _all("^A[012]$")
		chip.sort_custom(func(a, b): return a.key < b.key)
		var wide := size > 2100
		_say("-- %d bytes. The first %s written after the start %s the address.\nmemory = {}\nat = 0\nfunction chip()\n    return 0x50%s\nend\ni2c(chip, %s, %s)\n" % [roundi(size), "two bytes" if wide else "byte", "are" if wide else "is", " + bits({%s})" % ", ".join(chip.map(func(p): return p.lua)) if chip else "", _one("^SDA$").lua, _one("^SCL$").lua])
		_say("i2c.receives(function(byte, index)\n    if index == 0 then\n        at = byte\n    %selse\n        memory[at] = byte\n        at = (at + 1) %% %d\n    end\nend)\n\ni2c.sends(function(index)\n    local value = memory[at] or 0xff\n    at = (at + 1) %% %d\n    return value\nend)" % ["elseif index == 1 then\n        at = (at << 8 | byte) %% %d\n    " % roundi(size) if wide else "", roundi(size), roundi(size)])
		return true
	var cs := _one("^/?(CS|S|CE|SS)$")
	var clock := _one("^(SCK|C|SCLK|CLK|SCK/.*)$")
	var from := _one("^(SI|MOSI|DI|D|SDI|DQ0|SI/.*|DI/.*|D/.*)$")
	var to := _one("^(SO|MISO|DO|Q|SDO|DQ1|SO/.*|DO/.*|O1/SO|Q/.*)$")
	if cs.is_empty() or clock.is_empty() or from.is_empty() or to.is_empty(): return false
	var bytes := 1 if size <= 512 else 2 if size <= 65536 else 3
	_say("-- %d bytes, with the usual commands: 3 reads, 2 writes, 6 and 4 allow and forbid it, 5 is the status, 0x9F the maker.\nspi(0, %s, %s, %s, %s)\nmemory = {}\ncommand = 0\nat = 0\nallowed = false\n" % [roundi(size), clock.lua, from.lua, to.lua, cs.lua])
	_say("spi.receives(function(byte, index)\n    if index == 0 then\n        command = byte\n        at = 0\n        if byte == 6 then allowed = true end\n        if byte == 4 then allowed = false end\n        if byte == 5 then return allowed and 2 or 0 end\n        if byte == 0x9f then return 0xef end\n        return 0\n    end\n    if index <= %d then\n        at = at << 8 | byte" % bytes)
	_say("    elseif command == 2 and allowed then\n        memory[at] = byte\n        at = (at + 1) %% %d\n    elseif command == 3 then\n        at = (at + 1) %% %d\n    end\n    if command == 3 and index >= %d then return memory[at] or 0xff end\n    return 0\nend)\n\nspi.stops(function()\n    if command == 2 then allowed = false end\nend)" % [roundi(size), roundi(size), bytes])
	return true

func _segments() -> bool:
	if not _fits(about + title, "(?i)7.?segment|seven.segment"): return false
	var anode := not _fits(about, "(?i)common cathode|CC\\b")
	var commons := _all("CA|CC|^K\\d?$|^A\\d$|COM|DIG\\d$|^C\\.?A|^C\\.?K|^C\\.?C")
	var segments := pins.filter(func(p): return p not in commons and _fits(p.key, "(^|_)([A-G]|DP)\\d?$"))
	if commons.is_empty() or segments.size() < 7: return false
	_put("* one LED for each segment and digit")
	var n := 1
	for c in commons: for s in segments:
		var digit := _pattern("DIG(\\d)").search(c.key)
		if digit and "DIG" in s.key and not s.key.begins_with("DIG" + digit.get_string(1)): continue
		_put("D%d %s %s SEG" % [n, c.id if anode else s.id, s.id if anode else c.id])
		n += 1
	_put(".model SEG D(IS=1e-18 RS=10 N=1.9 CJO=20p)")
	_say("-- Shows the number that is lit now.\nshapes = {[0x3f]=0, [0x06]=1, [0x5b]=2, [0x4f]=3, [0x66]=4, [0x6d]=5, [0x7d]=6, [0x07]=7, [0x7f]=8, [0x6f]=9}")
	var own: Array = ["A", "B", "C", "D", "E", "F", "G"].map(func(l): return _one("(^|_)%s\\d?$" % l, segments))
	if own.all(func(p): return not p.is_empty()):
		_say("always(function()\n    local lit = bits({%s})%s\n    if shapes[lit] and %s:%s() then show(shapes[lit], \"\") end\nend)" % [", ".join(own.map(func(p): return p.lua)), " ~ 0x7f" if anode else "", commons[0].lua, "high" if anode else "low"])
	else: _lua.clear()
	return true

func _screen() -> bool:
	var need := { "RS": "^RS$", "E": "^(E|EN)$", "D4": "^(DB4|D4)$", "D5": "^(DB5|D5)$", "D6": "^(DB6|D6)$", "D7": "^(DB7|D7)$" }
	var found := {}
	for role in need: found[role] = _one(need[role])
	if found.values().any(func(p): return p.is_empty()): return false
	for role in found: found[role] = found[role].node
	var size := _pattern("(\\d+)\\s*[xX]\\s*(\\d+)").search(about + " " + title)
	params = { "behaviour": "Character LCD (parallel)", "roles": found, "screen_size": Vector2i(clampi(size.get_string(1).to_int(), 8, 40), clampi(size.get_string(2).to_int(), 1, 4)) if size else Vector2i(16, 2) }
	return true

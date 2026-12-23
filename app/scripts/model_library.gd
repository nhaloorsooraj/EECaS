class_name ModelLibrary
## The models of the IC engine (engines/icsim/) as symbols, and which model belongs to a symbol of another library.

const NAME := "Simulated parts"
## Groups whose pins are found by name. Those of ICs are found by the number on the package.
const BY_NAME := ["Passive", "Transistors", "Sources", "Loads"]
## Passives where it is the same which pin is which, or where the number says it.
const ANY_WAY := ["R", "C", "L", "POT"]
const PREFIXES := { "R": "R", "POT": "RV", "C": "C", "L": "L", "MOTOR": "M", "BATTERY": "BT", "SINE": "V", "CLOCK": "V", "GENERATOR": "V" }
## Names in KiCad and Eagle libraries -> model. ICs are found by the start of their name.
const ALIASES := {
	"^R(_US|_Small.*)?$": "R", "^R_Potentiometer": "POT", "^(C|CP)(_Polarized.*|_Small.*|1)?$": "C", "^L(_Small.*|_Iron.*)?$": "L",
	"^(D|D_Small.*|1N4148.*|1N400\\d.*|1N914)$": "D", "^(D_Schottky.*|1N581\\d|BAT\\d+.*)$": "SCHOTTKY", "^D_Zener": "ZENER", "^LED(_Small.*)?$": "LED",
	"^(Q_NPN|2N3904|2N2222|BC337|BC54[678]|S8050|TIP12\\d)": "NPN", "^(Q_PNP|2N3906|2N2907|BC327|BC55[678]|S8550)": "PNP",
	"^(Q_NMOS|2N7000|2N7002|BS170|BSS138|IRLZ44|IRF540|IRLB8721|AO3400)": "NMOS", "^(Q_PMOS|AO3401|IRF9540|BS250)": "PMOS",
	"^Battery": "BATTERY", "^Motor_DC": "MOTOR", "^(LM|SA|SE|NA)555": "NE555", "^(ICM7555|LMC555)": "TLC555", "^(CD|HEF)4017": "74HC4017", "^(CD|HEF)4040": "74HC4040",
	"^(AT|M)?24L?C32": "24C32", "^(AT|M)?24L?C256": "24C256", "^LM2904": "LM358", "^LM741|^UA741": "LM741",
}

static var _models := {}
static var _patterns := {}          # RegEx -> model, as a library has thousands of names
static var _logic := RegEx.create_from_string("^(?:SN|MC|MM|CD|M)?74(?:HC|HCT|AHC|AHCT|LS|LVC|F|AC|ACT)(\\d+)")

## name -> { name, title, group, pins: [[name, kind]], params: [[name, value, unit]] }
static func all() -> Dictionary:
	if _models.is_empty():
		var client := EmuClient.new()
		for m in client.models(): _models[m.name] = m
		client.shutdown()
		_models.erase("PORT")
		_models.erase("PULL")
	return _models

## The model that does what this symbol says, or "".
static func find(symbol_name: String) -> String:
	if _patterns.is_empty(): for pattern in ALIASES: _patterns[RegEx.create_from_string(pattern)] = ALIASES[pattern]
	for pattern: RegEx in _patterns: if pattern.search(symbol_name): return _patterns[pattern]
	var logic := _logic.search(symbol_name)
	if logic: return "74HC" + logic.get_string(1) if all().has("74HC" + logic.get_string(1)) else ""
	var best := ""
	for m: String in all(): if m.length() >= 4 and m not in ["SINE", "NMOS", "PMOS", "COUNTER", "PATTERN", "GENERATOR"] and symbol_name.to_upper().begins_with(m) and m.length() > best.length(): best = m
	return best

## Pin names of the part in the order of the model, "" where the part has none. Empty if they do not fit.
static func pins_for(model: String, part: CustomPart) -> Array:
	var m: Dictionary = all().get(model, {})
	if m.is_empty(): return []
	var by_label := {}
	var by_number := {}
	for pin: Pin in part.pins.values():
		by_label[pin.label if pin.label else String(pin.name)] = String(pin.name)
		for n in pin.number.split(","): by_number[n.to_int()] = String(pin.name)
	if m.group in BY_NAME and m.pins.all(func(p): return by_label.has(p[0])): return m.pins.map(func(p): return by_label[p[0]])
	if m.group in BY_NAME and model not in ANY_WAY: return []      # by number a diode could end up the wrong way round
	var out: Array = range(m.pins.size()).map(func(i): return by_number.get(i + 1, ""))
	var missing := range(out.size()).any(func(i): return out[i] == "" and m.pins[i][1] != "unused")
	return [] if missing else out

## The pins of these parts in the order of the model, null where there is none.
static func pins_by_number(model: String, parts: Array) -> Array:
	var by_number := {}
	for part: PartNode in parts: for pin: Pin in part.pins.values(): for n in pin.number.split(","): by_number[n.to_int()] = pin
	return range(all().get(model, { "pins": [] }).pins.size()).map(func(i): return by_number.get(i + 1))

## What the pins must be called, or be numbered: "1 GND".
static func pin_list(model: String) -> Array:
	var m: Dictionary = all()[model]
	return range(m.pins.size()).filter(func(i): return m.pins[i][1] != "unused").map(func(i): return m.pins[i][0] if m.group in BY_NAME else "%d %s" % [i + 1, m.pins[i][0]])

## Like a symbol of SymbolLibrary.
static func symbol(model: String) -> Dictionary:
	var m: Dictionary = all()[model]
	var out := { "name": m.title if m.group in BY_NAME else model, "description": m.title, "prefix": PREFIXES.get(model, "Q" if m.group == "Transistors" else "D" if m.group == "Passive" else "U"),
		"library": m.group, "pins": [], "art": [], "model": model }
	var places := _places(model)
	var count: int = m.pins.size()
	for i in count:
		if m.pins[i][1] == "unused": continue
		var pin := { "number": str(i + 1), "name": m.pins[i][0], "role": { "supply": "Supply", "ground": "Ground" }.get(m.pins[i][1], "Signal"), "side": Pin.Side.LEFT if i < count / 2 else Pin.Side.RIGHT }
		if places:
			var at: Vector2 = places[i]
			pin.at = at
			pin.side = (Pin.Side.LEFT if at.x < 0 else Pin.Side.RIGHT) if absf(at.x) > absf(at.y) else (Pin.Side.UP if at.y < 0 else Pin.Side.DOWN)
			pin.length = 20.0
			pin.hidden = m.pins[i][0] not in ["+", "-"]
		out.pins.append(pin)
	if places: out.art = _drawing(model)
	else:          # like the package: down on the left, up on the right
		var right: Array = out.pins.filter(func(p): return p.side == Pin.Side.RIGHT)
		right.reverse()
		out.pins = out.pins.filter(func(p): return p.side == Pin.Side.LEFT) + right
	return out

# ---- Drawings of parts that are not a box ----
static func _places(model: String) -> Array:
	match model:
		"R", "C", "L", "D", "LED", "SCHOTTKY", "ZENER": return [Vector2(-40, 0), Vector2(40, 0)]
		"POT": return [Vector2(-40, 0), Vector2(0, -40), Vector2(40, 0)]
		"NPN", "NMOS", "PMOS", "PNP": return [Vector2(-40, 0), Vector2(0, -40), Vector2(0, 40)]
		"BATTERY", "SINE", "CLOCK", "GENERATOR", "MOTOR": return [Vector2(0, -40), Vector2(0, 40)]
	return []

static func _line(points: Array) -> Dictionary:
	var shape := PartArt.make("line", Rect2())
	shape.points = PackedVector2Array(points)
	return shape

static func _solid(points: Array) -> Dictionary:
	var shape := _line(points + [points[0]])
	shape.fill = shape.color
	return shape

static func _ring(radius: float) -> Dictionary: return PartArt.make("circle", Rect2(-radius, -radius, radius * 2, radius * 2))

static func _drawing(model: String) -> Array:
	var v := func(numbers: Array) -> Array: return range(numbers.size() / 2).map(func(i): return Vector2(numbers[2 * i], numbers[2 * i + 1]))
	match model:
		"R": return [PartArt.make("box", Rect2(-20, -7, 40, 14))]
		"POT": return [PartArt.make("box", Rect2(-20, -7, 40, 14)), _line(v.call([0, -20, 0, -9])), _solid(v.call([-4, -14, 4, -14, 0, -7]))]
		"C": return [_line(v.call([-20, 0, -4, 0])), _line(v.call([-4, -13, -4, 13])), _line(v.call([4, -13, 4, 13])), _line(v.call([4, 0, 20, 0]))]
		"L": return [_line(range(49).map(func(i): return Vector2(-20 + 10 * floorf(i / 12.0) + 5 - 5 * cos(PI * (i % 12) / 12.0) if i < 48 else 20.0, -5 * sin(PI * (i % 12) / 12.0))))]
		"D", "SCHOTTKY", "ZENER", "LED":
			var out := [_line(v.call([-20, 0, 20, 0])), _solid(v.call([-9, -10, -9, 10, 9, 0]))]
			var bar: Array = { "ZENER": [4, -14, 9, -10, 9, 10, 14, 14], "SCHOTTKY": [4, -6, 4, -10, 9, -10, 9, 10, 14, 10, 14, 6] }.get(model, [9, -10, 9, 10])
			out.append(_line(v.call(bar)))
			if model == "LED": out.append_array([_line(v.call([2, -13, 10, -22])), _line(v.call([10, -11, 18, -20]))])
			return out
		"NPN", "PNP":
			var arrow := [0, 12, -7, 11, -3, 6] if model == "NPN" else [-8, 5.6, -1, 6, -5, 11]
			var leg := func(y: float) -> Array: return v.call([-8, y * 0.35, 0, y * 0.75, 0, y * 1.25])
			return [_ring(20), _line(v.call([-20, 0, -8, 0])), _line(v.call([-8, -12, -8, 12])), _line(leg.call(-16.0)), _line(leg.call(16.0)), _solid(v.call(arrow))]
		"NMOS", "PMOS":
			var out := [_ring(20), _line(v.call([-20, 0, -11, 0])), _line(v.call([-11, -10, -11, 10]))]
			for y in [-9, 0, 9]: out.append(_line(v.call([-7, y - 3, -7, y + 3])))
			out.append_array([_line(v.call([-7, -9, 0, -9, 0, -20])), _line(v.call([-7, 9, 0, 9, 0, 20])), _line(v.call([-7, 0, 0, 0, 0, 9]))])
			out.append(_solid(v.call([-7, 0, -2, -3, -2, 3] if model == "NMOS" else [-1, 0, -6, -3, -6, 3])))
			return out
		"BATTERY": return [_line(v.call([0, -20, 0, -4])), _line(v.call([-14, -4, 14, -4])), _line(v.call([-7, 4, 7, 4])), _line(v.call([0, 4, 0, 20]))]
		"SINE", "GENERATOR": return [_ring(20), _line(range(25).map(func(i): return Vector2(i - 12, -7 * sin(TAU * i / 24.0))))]
		"CLOCK": return [_ring(20), _line(v.call([-12, 6, -12, -6, 0, -6, 0, 6, 12, 6, 12, -6]))]
		"MOTOR": return [_ring(20), PartArt.make("shaft", Rect2(-12, -12, 24, 24))]
	return []

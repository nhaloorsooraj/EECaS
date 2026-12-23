class_name Quantity
## Numbers as one writes them: 4k7, 0.3 mm, 10 mil, 1 oz, 2.4 GHz. Everything inside the calculator is in m, Ohm, V, A, Hz and so on.

const LENGTHS := { "mm": 1e-3, "um": 1e-6, "µm": 1e-6, "mil": 25.4e-6, "in": 25.4e-3, "\"": 25.4e-3, "cm": 1e-2, "m": 1.0, "km": 1e3, "ft": 0.3048, "oz": 34.79e-6 }
const PREFIXES := { "p": 1e-12, "n": 1e-9, "u": 1e-6, "µ": 1e-6, "m": 1e-3, "k": 1e3, "K": 1e3, "M": 1e6, "G": 1e9, "T": 1e12 }

static var _number := RegEx.create_from_string("^\\s*([+-]?\\d*[.,]?\\d*(?:[eE][+-]?\\d+)?)\\s*([^\\d\\s]*)(\\d*)\\s*$")

## NAN if it is not a number. `unit` is what a number without a unit is in.
static func read(text: String, unit: String) -> float:
	var m := _number.search(text)
	if not m or not m.get_string(1).replace(",", ".").is_valid_float(): return NAN
	var value := float(m.get_string(1).replace(",", "."))
	var word := m.get_string(2)
	if LENGTHS.has(unit): return value * LENGTHS[word if word else unit] if word == "" or LENGTHS.has(word) else NAN
	if m.get_string(3): value = float(m.get_string(1) + "." + m.get_string(3))      # 4k7
	var plain := unit.right(-1) if unit.length() > 1 and PREFIXES.has(unit[0]) and unit != "m" else unit
	if word == "": return value * _scale(unit, plain)
	for w: String in [word, word.trim_suffix(plain), word.trim_suffix("R")]:
		if w == "" or w == plain or w == "R" or w == "Ohm": return value
		if PREFIXES.has(w): return value * PREFIXES[w]
	return NAN
static func _scale(unit: String, plain: String) -> float: return PREFIXES[unit[0]] if unit != plain else 1.0

## In the given unit, without zeros at the end.
static func plain_text(value: float, unit := "") -> String:
	var by: float = LENGTHS[unit] if LENGTHS.has(unit) else 1.0
	if unit.length() > 1 and PREFIXES.has(unit[0]) and not LENGTHS.has(unit): by = PREFIXES[unit[0]]
	return digits(value / by)

## Four digits that count.
static func digits(v: float, count := 5) -> String:
	if not is_finite(v): return "-"
	if v == 0: return "0"
	var places := count - 1 - floori(log(absf(v)) / log(10))
	if places > 12 or places < -9: return String.num_scientific(v)
	return String.num(snappedf(v, pow(10, -places)), maxi(places, 0)).trim_suffix(".0")

## 0.0012 A is 1.2 mA.
static func text(v: float, unit: String) -> String:
	if v == 0 or not is_finite(v): return digits(v) + " " + unit
	for p in [["T", 1e12], ["G", 1e9], ["M", 1e6], ["k", 1e3], ["", 1.0], ["m", 1e-3], ["µ", 1e-6], ["n", 1e-9], ["p", 1e-12]]:
		if absf(v) >= p[1] * 0.99999: return "%s %s%s" % [digits(v / p[1], 4), p[0], unit]
	return "%s p%s" % [digits(v / 1e-12, 4), unit]
static func length(v: float) -> String: return "%s mm   %s mil" % [digits(v * 1e3, 4), digits(v / 25.4e-6, 4)]

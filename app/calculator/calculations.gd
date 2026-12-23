class_name Calculations
## The pages of the calculator. The formulas are those of KiCad's calculator, those for lines and insulation run in KiCad's own code (bin/kicad_calc).
##
## A page is { group, about, fields, solve, run }. A field is [key, title, unit, value, choices]. `solve` lists what can be worked out: [title, key].
## `run` gets the values by key, with "solve" as the key to work out. It returns { rows: [[title, text]], set: { key: value }, note, problem, head, table }.
## A cell of a table is a text or a color.

const E24: PackedFloat32Array = [100, 110, 120, 130, 150, 160, 180, 200, 220, 240, 270, 300, 330, 360, 390, 430, 470, 510, 560, 620, 680, 750, 820, 910]
const COLORS := [["black", Color("111111")], ["brown", Color("7a4a1c")], ["red", Color("d02020")], ["orange", Color("f08020")], ["yellow", Color("f0d820")], ["green", Color("208a30")], ["blue", Color("2050c8")], ["violet", Color("8a3ac0")], ["grey", Color("808080")], ["white", Color("f8f8f8")], ["gold", Color("c9a227")], ["silver", Color("c0c0c8")]]
const TOLERANCES := { "0.05 %": 8, "0.1 %": 7, "0.25 %": 6, "0.5 %": 5, "1 %": 1, "2 %": 2, "5 %": 10, "10 %": 11 }
const RESISTIVITIES := [["Copper", 1.72e-8, 3.93e-3], ["Aluminium", 2.62e-8, 4.29e-3], ["Silver", 1.62e-8, 3.8e-3], ["Gold", 2.4e-8, 3.4e-3], ["Nichrome", 100e-8, 0.4e-3], ["Iron", 9.71e-8, 5e-3], ["Tungsten", 5.6e-8, 4.5e-3]]
## Volt up to -> mm. The last row is added for each volt above 500.
const SPACINGS := [[15, 0.05, 0.1, 0.1, 0.075, 0.075, 0.13, 0.13, 0.13], [30, 0.05, 0.1, 0.1, 0.075, 0.075, 0.13, 0.25, 0.25], [50, 0.1, 0.64, 0.64, 0.3, 0.13, 0.13, 0.4, 0.8], [100, 0.1, 0.64, 1.5, 0.3, 0.13, 0.13, 0.5, 1.0],
	[150, 0.2, 0.64, 3.2, 0.8, 0.4, 0.4, 0.8, 1.6], [170, 0.2, 1.25, 3.2, 0.8, 0.4, 0.4, 0.8, 1.6], [250, 0.2, 1.25, 6.4, 0.8, 0.4, 0.4, 0.8, 1.6], [300, 0.2, 1.25, 12.5, 0.8, 0.4, 0.4, 0.8, 1.6], [500, 0.25, 2.5, 12.5, 1.6, 0.8, 0.8, 1.5, 3.0],
	[0, 0.0025, 0.005, 0.025, 0.00305, 0.00305, 0.00305, 0.00305, 0.0061]]
const PLACES := ["B1: inner layers", "B2: outer, bare, up to 3050 m", "B3: outer, bare, above 3050 m", "B4: outer, with solder mask", "A5: outer, coated", "A6: pads and leads, bare, up to 3050 m", "A7: pads and leads, bare, above 3050 m", "A8: pads and leads, coated"]
## Potential against copper, in V.
const METALS := [["Rhodium", -0.60], ["Platinum", -0.57], ["Palladium", -0.50], ["Gold", -0.44], ["Stainless steel 316L", -0.35], ["Inconel", -0.35], ["Indium", -0.34], ["Titanium, passive", -0.32], ["Stainless steel 18-9", -0.32], ["Silver", -0.22], ["Mercury", -0.22],
	["ENEPIG (Ni/Pd/Au)", -0.18], ["ENIG (Ni/Au)", -0.15], ["Nickel", -0.14], ["Carbon", -0.10], ["Copper", 0.0], ["Copper-aluminium", 0.03], ["Brass", 0.08], ["Beryllium copper", 0.15], ["Lead-free solder SAC305", 0.15], ["Phosphor bronze", 0.15], ["Bronze", 0.20],
	["Tin-nickel", 0.21], ["Solder 63/37", 0.21], ["Solder 60/40", 0.22], ["Tin", 0.23], ["Lead", 0.27], ["Aluminium alloy 2xxx", 0.37], ["Cast iron", 0.38], ["Carbon steel", 0.43], ["Aluminium, chromated", 0.50], ["Aluminium, pure", 0.52], ["Cadmium", 0.53], ["Iron", 0.535],
	["Chrome, passive", 0.63], ["Zinc", 0.83], ["Steel, zinc-plated", 0.83], ["Manganese", 0.90], ["Magnesium", 1.38]]
const SAFE_GAP := 0.3        ## V between two metals that touch

static func pages() -> Dictionary:
	var out := {
		"Regulator": { "group": "Parts", "about": "The two resistors that set the voltage of a regulator.", "solve": [["R1", "r1"], ["R2", "r2"], ["Output voltage", "vout"]],
			"fields": [["kind", "Regulator", "", "0", ["R1 to the output, R2 to ground (feedback pin)", "R1 from output to adjust, R2 to ground (LM317)"]], ["vout", "Output voltage", "V", "5"], ["vref", "Reference voltage", "V", "1.25"], ["vtol", "Tolerance of the reference", "%", "2"], ["r1", "R1", "Ohm", "10k"], ["r2", "R2", "Ohm", "3.3k"], ["rtol", "Tolerance of R1 and R2", "%", "1"], ["iadj", "Current of the adjust pin", "uA", "50"]], "run": _regulator },
		"Voltage divider": { "group": "Parts", "about": "Finds pairs of standard resistors for a divider.", "fields": [["vin", "Input voltage", "V", "5"], ["vout", "Output voltage", "V", "3.3"], ["total", "R1 and R2 together", "Ohm", "10k"], ["series", "Series", "", "3", ["E3", "E6", "E12", "E24", "E48", "E96", "E192"]]], "run": _divider },
		"Resistor from others": { "group": "Parts", "about": "Makes a resistor of two, three or four standard ones.", "fields": [["r", "Wanted", "Ohm", "3.14k"], ["series", "Series", "", "2", ["E3", "E6", "E12", "E24"]], ["without", "Without these", "", ""]], "run": _combine },
		"Colour code": { "group": "Parts", "about": "The rings of a resistor.", "fields": [["r", "Resistor", "Ohm", "4.7k"], ["tol", "Tolerance", "", "4", TOLERANCES.keys()]], "run": _rings },
		"E series": { "group": "Parts", "about": "Standard values of one decade. The next value up and down for a number of your own is above the table.", "fields": [["v", "Value", "", "3.5k"], ["series", "Series", "", "3", ["E3", "E6", "E12", "E24", "E48", "E96", "E192"]]], "run": _series_page },
		"Wire": { "group": "Parts", "about": "Resistance, loss and current of a round wire.", "fields": [["awg", "Size", "", "27", _gauges()], ["d", "Diameter, if it is another", "mm", ""], ["metal", "Metal", "", "0", RESISTIVITIES.map(func(m): return m[0])], ["t", "Temperature of the wire", "°C", "20"], ["length", "Length, both ways", "m", "1"], ["i", "Current", "A", "1"], ["density", "Allowed current per mm²", "A", "3"]], "run": _wire },
		"Track width": { "group": "Board", "about": "How wide a track must be for its current (IPC-2221). Good up to 35 A, 100 °C rise and 10 mm.", "solve": [["Width", "w"], ["Current", "i"]],
			"fields": [["i", "Current", "A", "1"], ["w", "Width", "mm", "0.3"], ["rise", "It may get warmer by", "°C", "10"], ["t", "Copper thickness", "um", "35"], ["length", "Length", "mm", "20"], ["layer", "Layer", "", "0", ["Outer", "Inner"]]], "run": _track },
		"Via": { "group": "Board", "about": "What a via does to current and signals.", "fields": [["d", "Hole", "mm", "0.4"], ["plating", "Copper in the hole", "um", "35"], ["length", "Length", "mm", "1.6"], ["pad", "Pad", "mm", "0.6"], ["clear", "Opening in the planes", "mm", "1.0"], ["z", "Impedance of the line", "Ohm", "50"], ["i", "Current", "A", "1"], ["er", "Permittivity of the board", "", "4.5"], ["rise", "It may get warmer by", "°C", "10"], ["edge", "Rise time of the signal", "ns", "1"]], "run": _via },
		"Melting current": { "group": "Board", "about": "When a track melts like a fuse. For short times only: the heat that leaves the track is not counted.", "solve": [["Current", "i"], ["Time", "time"], ["Width", "w"], ["Thickness", "t"]],
			"fields": [["i", "Current", "A", "10"], ["time", "Time", "s", "0.01"], ["w", "Width", "mm", "0.1"], ["t", "Copper thickness", "um", "35"], ["ta", "Temperature before", "°C", "25"], ["tm", "Melting point", "°C", "1084"]], "run": _melt },
		"Distance by voltage": { "group": "Board", "about": "Least distance between copper (IPC-2221, table 6-1).", "fields": [["v", "Voltage, peak or DC", "V", "230"]], "run": _spacing },
		"Insulation for mains": { "group": "Board", "about": "Clearance through air and creepage along the surface (IEC 60664-1:2020). It does not replace the standard, and coated boards and high frequencies need its other parts.",
			"fields": [["rated", "Mains or rated voltage", "V", "230"], ["rms", "Working voltage, RMS", "V", "230"], ["peak", "Repeated peak voltage", "V", "325"], ["transient", "Highest surge, if known", "V", ""], ["category", "Overvoltage category", "", "1", ["I, protected electronics", "II, appliances", "III, fixed installation", "IV, at the meter"]], ["insulation", "Insulation", "", "1", ["Functional", "Basic", "Reinforced"]], ["pollution", "Pollution degree", "", "1", ["1, sealed", "2, indoors", "3, dusty or damp", "4, outdoors"]], ["material", "Material group", "", "2", ["I, CTI 600 and up", "II, CTI 400 to 600", "IIIa, CTI 175 to 400 (FR4)", "IIIb, CTI 100 to 175"]], ["pcb", "Surface", "", "1", ["Other", "Printed board"]], ["altitude", "Altitude", "m", "2000"], ["field", "Shape of the parts", "", "0", ["Any", "Round, even field"]]], "run": _insulation },
		"Classes of boards": { "group": "Board", "about": "What makers call class 1 to 6: the least sizes in mm.", "fields": [], "run": _classes },
		"Metals that touch": { "group": "Board", "about": "Voltage between two metals in contact. Above 0.3 V the one that is less noble corrodes, sooner when it is damp.", "fields": [["a", "First metal", "", "15", METALS.map(func(m): return m[0])], ["b", "Second metal", "", "12", METALS.map(func(m): return m[0])]], "run": _metals },
		"Attenuator": { "group": "Radio", "about": "Resistors that make a signal smaller and keep the impedance.", "fields": [["kind", "Circuit", "", "0", ["PI", "Tee", "Bridged tee", "Splitter in two"]], ["db", "Attenuation", "dB", "6"], ["zin", "Input impedance", "Ohm", "50"], ["zout", "Output impedance", "Ohm", "50"]], "run": _attenuator },
		"Wavelength": { "group": "Radio", "about": "Of a signal in air and in a board.", "fields": [["f", "Frequency", "MHz", "2450"], ["er", "Permittivity", "", "4.5"], ["mu", "Permeability", "", "1"]], "run": _wavelength } }
	out.merge(LineCalculations.pages())
	return out

static func _problem(text: String) -> Dictionary: return { "problem": text }

# ---- Series ----
## The values from 1 to 9.99.
static func series(name: String) -> Array:
	var n := int(name.substr(1))
	if n <= 24: return range(0, 24, 24 / n).map(func(k): return E24[k] / 100.0)
	return range(0, 192, 192 / n).map(func(k): return 9.2 if k == 185 else roundf(100 * pow(10, k / 192.0)) / 100)
const SERIES := ["E3", "E6", "E12", "E24", "E48", "E96", "E192"]

static func _near(v: float, list: Array) -> Array:
	var decade := pow(10, floorf(log(v) / log(10) + 1e-9))
	var all := []
	for d in [decade / 10, decade, decade * 10]: for s in list: all.append(s * d)
	var above := all.find_custom(func(x): return x >= v * 0.999999)
	return [all[above - 1], all[above]] if absf(all[above] - v) > v * 1e-6 else [all[above], all[above]]

static func _series_page(v: Dictionary) -> Dictionary:
	var list := series(SERIES[v.series])
	var rows := []
	if v.v > 0:
		var near := _near(v.v, list)
		for n in [0, 1]: rows.append([["Next below", "Next above"][n], "%s   %+.2f %%" % [Quantity.text(near[n], ""), (near[n] / v.v - 1) * 100]])
	var table := []
	var wide := 6 if list.size() < 50 else 12
	for k in range(0, list.size(), wide): table.append(list.slice(k, k + wide).map(func(s): return "%.2f" % s if list.size() > 24 else "%.1f" % s))
	return { "rows": rows, "table": table }

static func _ohm(r: float) -> String: return Quantity.text(r, "").strip_edges()

static func _divider(v: Dictionary) -> Dictionary:
	if v.vout <= 0 or v.vout >= v.vin: return _problem("The output must be between 0 and the input voltage")
	var ratio: float = v.vout / v.vin
	var list := series(SERIES[v.series])
	var found := {}
	var middle := floorf(log(v.total * ratio) / log(10))
	for d in [middle - 1, middle, middle + 1]:
		for s in list:
			var r2: float = s * pow(10, d)
			for r1 in _near(r2 * (1 / ratio - 1), list): found["%s %s" % [r1, r2]] = [r1, r2, v.vin * r2 / (r1 + r2)]
	var all := found.values()
	# A pair whose sum is far off counts as a bit worse.
	var worth := func(p: Array) -> float: return absf(p[2] / v.vout - 1) + 0.002 * absf(log((p[0] + p[1]) / v.total))
	all.sort_custom(func(a, b): return worth.call(a) < worth.call(b))
	return { "head": ["R1, upper", "R2, lower", "Output", "Error", "Together"], "table": all.slice(0, 12).map(func(p): return [_ohm(p[0]), _ohm(p[1]), Quantity.text(p[2], "V"), "%+.2f %%" % ((p[2] / v.vout - 1) * 100), _ohm(p[0] + p[1])]) }

static func _combine(v: Dictionary) -> Dictionary:
	if not v.r > 0: return _problem("Which resistor?")
	var without := Array(v.without.replace(",", " ").split(" ", false)).map(func(t): return Quantity.read(t, "Ohm"))
	var one := []
	for d in range(1, 7): for s in series(SERIES[v.series]): if s * pow(10, d) <= 1e6: one.append(s * pow(10, d))
	one = one.filter(func(r): return not without.any(func(w): return absf(w - r) < 0.001 * r))
	var pairs := []      # [value, text]
	var values := PackedFloat64Array()
	for a in one.size(): for b in range(a, one.size()):
		pairs.append([one[a] + one[b], a, b, true])
		pairs.append([one[a] * one[b] / (one[a] + one[b]), a, b, false])
	pairs.sort_custom(func(x, y): return x[0] < y[0])
	for p in pairs: values.append(p[0])
	var say := func(p: Array, inside := -1) -> String:
		var t := "%s %s %s" % [_ohm(one[p[1]]), "+" if p[3] else "|", _ohm(one[p[2]])]
		return "(%s)" % t if inside >= 0 and bool(inside) != p[3] else t
	# The pair that is closest to what is still missing.
	var closest := func(want: float) -> int:
		var at := values.bsearch(want)
		return at if at < values.size() and (at == 0 or values[at] - want < want - values[at - 1]) else at - 1
	var best := [["", INF], ["", INF], ["", INF]]
	var try := func(k: int, value: float, text: Callable) -> void:
		if absf(value - v.r) < best[k][1] * 0.999999: best[k] = [text.call(), absf(value - v.r), value]
	var two: Array = pairs[closest.call(v.r)]
	try.call(0, two[0], func(): return say.call(two))
	for k in one.size() + pairs.size():
		var pair := k >= one.size()
		var first: float = pairs[k - one.size()][0] if pair else one[k]
		for plus in [true, false]:
			var rest: float = v.r - first if plus else v.r * first / (first - v.r) if first > v.r else -1.0
			if rest <= 0: continue
			var p: Array = pairs[closest.call(rest)]
			var value: float = first + p[0] if plus else first * p[0] / (first + p[0])
			try.call(2 if pair else 1, value, func(): return "%s %s %s" % [say.call(pairs[k - one.size()], int(plus)) if pair else _ohm(first), "+" if plus else "|", say.call(p, int(plus))])
	var table := []
	for k in 3: if best[k].size() > 2 and (k == 0 or best[k][1] < best[k - 1][1] * 0.999999): table.append([str(k + 2), best[k][0], _ohm(best[k][2]), "%+.3f %%" % ((best[k][2] / v.r - 1) * 100)])
	return { "head": ["Parts", "Connected", "Gives", "Error"], "table": table, "note": "+ is one after the other, | is side by side." }

static func _rings(v: Dictionary) -> Dictionary:
	if not v.r > 0: return _problem("Which resistor?")
	var last: int = TOLERANCES.values()[v.tol]
	var table := []
	for count in [2, 3]:
		var power: int = floori(log(v.r) / log(10) + 1e-9) - count + 1
		var number: int = roundi(v.r / pow(10, power))
		if number >= pow(10, count):
			number /= 10
			power += 1
		if power < -2 or power > 9: continue
		var rings := []
		for d in str(number): rings.append(int(d))
		rings.append(power if power >= 0 else 9 - power)
		rings.append(last)
		var shown: float = number * pow(10, power)
		table.append(["%d rings" % (count + 2)] + rings.map(func(r): return COLORS[r][1]) + (["" ] if count == 2 else []) + ["exact" if absf(shown / v.r - 1) < 1e-6 else "shows " + _ohm(shown)])
		table.append([""] + rings.map(func(r): return COLORS[r][0]) + ([""] if count == 2 else []) + [""])
	return { "table": table } if table else _problem("There are no rings for this value")

# ---- Voltages and currents ----
static func _regulator(v: Dictionary) -> Dictionary:
	if v.solve != "vout" and v.vout <= v.vref: return _problem("The output must be higher than the reference")
	var three: bool = v.kind == 1
	var i: float = v.iadj if three else 0.0
	match v.solve:
		"r1": v.r1 = v.vref * v.r2 / (v.vout - v.vref - v.r2 * i) if three else (v.vout / v.vref - 1) * v.r2
		"r2": v.r2 = (v.vout - v.vref) / (i + v.vref / v.r1) if three else v.r1 / (v.vout / v.vref - 1)
		"vout": v.vout = v.vref * (v.r1 + v.r2) / v.r1 + v.r2 * i if three else v.vref * (v.r1 + v.r2) / v.r2
	if v.r1 <= 0 or v.r2 <= 0: return _problem("That needs a resistor below 0")
	var t: float = v.rtol / 100
	var ends := []
	for s in [-1, 1]:
		var r1: float = v.r1 * (1 - s * t if three else 1 + s * t)
		var r2: float = v.r2 * (1 + s * t if three else 1 - s * t)
		var ref: float = v.vref * (1 + s * v.vtol / 100)
		ends.append(ref * (r1 + r2) / r1 + r2 * i if three else ref * (r1 + r2) / r2)
	var rows := [["Lowest output", Quantity.text(ends[0], "V")], ["Highest output", Quantity.text(ends[1], "V")], ["Error", "%+.2f %% to %+.2f %%" % [(ends[0] / v.vout - 1) * 100, (ends[1] / v.vout - 1) * 100]]]
	if v.solve != "vout": rows.append(["Nearest in E24", " or ".join(_near(v[v.solve], series("E24")).map(_ohm))])
	return { "rows": rows, "set": { v.solve: v[v.solve] } }

static func _track(v: Dictionary) -> Dictionary:
	var k := 0.024 if v.layer else 0.048
	var mil2 := 25.4e-6 * 25.4e-6
	if v.solve == "w": v.w = pow(v.i / (k * pow(v.rise, 0.44)), 1 / 0.725) * mil2 / v.t
	else: v.i = k * pow(v.rise, 0.44) * pow(v.w * v.t / mil2, 0.725)
	var area: float = v.w * v.t
	var r: float = 1.72e-8 * v.length / area
	return { "rows": [["Cross-section", "%s mm²" % Quantity.digits(area * 1e6, 4)], ["Resistance", Quantity.text(r, "Ohm")], ["Voltage lost", Quantity.text(r * v.i, "V")], ["Heat", Quantity.text(r * v.i * v.i, "W")]], "set": { v.solve: v[v.solve] },
		"note": "This is outside what the formula was made for." if v.i > 35 or v.rise > 100 or v.w > 10e-3 else "" }

static func _via(v: Dictionary) -> Dictionary:
	if v.clear <= v.pad: return _problem("The opening in the planes must be larger than the pad")
	var area: float = PI * (v.d + v.plating) * v.plating
	var r: float = 1.72e-8 * v.length / area
	var c: float = 55.51e-12 * v.er * v.length * v.pad / (v.clear - v.pad)
	var l: float = 200e-9 * v.length * (log(4 * v.length / v.d) + 1)
	return { "rows": [["Resistance", Quantity.text(r, "Ohm")], ["Voltage lost", Quantity.text(r * v.i, "V")], ["Heat", Quantity.text(r * v.i * v.i, "W")], ["Current it can carry", Quantity.text(0.048 * pow(v.rise, 0.44) * pow(area / pow(25.4e-6, 2), 0.725), "A")],
		["Thermal resistance", "%s °C/W" % Quantity.digits(2.49e-3 * v.length / area, 4)], ["Capacitance", Quantity.text(c, "F")], ["Makes the edge slower by", Quantity.text(2.2 * c * v.z / 2, "s")], ["Inductance", Quantity.text(l, "H")], ["Reactance for this edge", Quantity.text(PI * l / v.edge, "Ohm")]] }

static func _melt(v: Dictionary) -> Dictionary:
	if v.tm <= v.ta: return _problem("The melting point must be higher than the temperature before")
	var energy: float = 8940.0 * ((v.tm - v.ta) * 385.0 + 205350.0)
	var rho: float = ((v.ta + v.tm) / 2 - 19.85) * 0.00393 * 1.72e-8 + 1.72e-8      # between both ends, at 293 K it is that of 20 degrees
	var k := energy / rho
	match v.solve:
		"i": v.i = v.w * v.t * sqrt(k / v.time)
		"time": v.time = k * pow(v.w * v.t / v.i, 2)
		"w": v.w = v.i / sqrt(k / v.time) / v.t
		"t": v.t = v.i / sqrt(k / v.time) / v.w
	var radius := sqrt(v.w * v.t / PI)
	var heat := 385.0 * 8940 * radius / (5.67e-8 * 0.5 * 0.5 * pow(v.tm + 273.15 + 293, 3) * 2)
	return { "set": { v.solve: v[v.solve] }, "rows": [["Cross-section", "%s mm²" % Quantity.digits(v.w * v.t * 1e6, 4)]], "note": "At this time much heat leaves the track: it holds more current than this." if 2 * v.time >= heat else "" }

static func _spacing(v: Dictionary) -> Dictionary:
	var row: Array = SPACINGS[SPACINGS.size() - 2]
	for s in SPACINGS.slice(0, -1): if v.v <= s[0]:
		row = s
		break
	var over := maxf(0, v.v - 500)
	return { "rows": range(8).map(func(k): return [PLACES[k], Quantity.length((row[k + 1] + SPACINGS[-1][k + 1] * over) * 1e-3)]) }

static func program() -> String: return Install.program("kicad_calc")

## Asks KiCad's code: key -> number, or { problem }.
static func ask(arguments: Array) -> Dictionary:
	var said := []
	if OS.execute(program(), arguments, said) not in [0, 1]: return _problem("bin/kicad_calc is missing")
	var out := {}
	for line: String in said[0].split("\n", false):
		if line.begins_with("problem"): return _problem(line.substr(8).strip_edges())
		out[line.get_slice(" ", 0)] = float(line.get_slice(" ", 1))
	return out

static func _insulation(v: Dictionary) -> Dictionary:
	var given := []
	for key in ["rated", "rms", "peak", "altitude", "pcb", "transient"]: given.append("%s=%s" % [key, v[key] if is_finite(v[key]) else 0])
	for key in ["category", "insulation", "pollution", "material", "field"]: given.append("%s=%d" % [key, v[key] + 1])
	var r := ask(["insulation"] + given)
	if r.has("problem"): return r
	var mm := func(x: float) -> String: return "%s mm" % Quantity.digits(x, 4) if x > 0 else "outside the tables"
	return { "rows": [["Surge that it must hold", Quantity.text(r.impulse, "V") if r.impulse > 0 else "outside the tables"], ["Clearance, through air", mm.call(r.clearance)], ["Creepage, along the surface", mm.call(r.creepage) if r.clearance > 0 else "outside the tables"], ["Slots count from a width of", mm.call(r.groove)]] }

static func _classes(_v: Dictionary) -> Dictionary:
	return { "head": ["", "Class 1", "Class 2", "Class 3", "Class 4", "Class 5", "Class 6"], "table": [["Tracks", "0.8", "0.5", "0.31", "0.21", "0.15", "0.12"], ["Distance", "0.68", "0.5", "0.31", "0.21", "0.15", "0.12"], ["Via: pad minus hole", "-", "-", "0.45", "0.34", "0.24", "0.2"], ["Plated: pad minus hole", "1.19", "0.78", "0.6", "0.49", "0.39", "0.35"], ["Not plated: pad minus hole", "1.57", "1.13", "0.9", "-", "-", "-"]] }

static func _metals(v: Dictionary) -> Dictionary:
	var gap: float = METALS[v.b][1] - METALS[v.a][1]
	var weak: String = METALS[v.b if gap > 0 else v.a][0]
	var table := METALS.map(func(m): return [m[0], "%.2f V" % absf(m[1] - METALS[v.a][1]), "ok" if absf(m[1] - METALS[v.a][1]) <= SAFE_GAP else "corrodes"])
	return { "rows": [["Voltage between them", "%.2f V" % absf(gap)], ["Result", "%s corrodes" % weak if absf(gap) > SAFE_GAP else "They may touch"]], "head": ["With " + METALS[v.a][0], "Voltage", ""], "table": table }

static func _gauges() -> Array: return ["AWG 0000", "AWG 000", "AWG 00"] + range(31).map(func(k): return "AWG %d" % k)
static func _wire(v: Dictionary) -> Dictionary:
	var d: float = v.d if is_finite(v.d) and v.d > 0 else 0.127e-3 * pow(92, (36 - (v.awg - 3)) / 39.0)
	var area := PI * d * d / 4
	var metal: Array = RESISTIVITIES[v.metal]
	var rho: float = metal[1] * (1 + metal[2] * (v.t - 20))
	var r := rho / area
	return { "rows": [["Diameter", Quantity.length(d)], ["Cross-section", "%s mm²" % Quantity.digits(area * 1e6, 4)], ["Resistance", "%s, %s for each m" % [Quantity.text(r * v.length, "Ohm"), Quantity.text(r, "Ohm")]], ["Voltage lost", Quantity.text(r * v.length * v.i, "V")], ["Heat", Quantity.text(r * v.length * v.i * v.i, "W")],
		["Current it can carry", Quantity.text(area * 1e6 * v.density, "A")], ["Used through to the middle up to", Quantity.text(rho / (PI * d * d / 4 * 4e-7 * PI), "Hz")]] }

# ---- Radio ----
static func _attenuator(v: Dictionary) -> Dictionary:
	if v.zin <= 0 or v.zout <= 0: return _problem("The impedances must be above 0")
	if v.kind == 3: return { "rows": [["R1, R2 and R3, in a star", _ohm(v.zout / 3) + " Ohm"], ["Attenuation", "6.02 dB"], ["Impedance everywhere", _ohm(v.zout) + " Ohm"]] }
	var ends: float = maxf(v.zin, v.zout) / minf(v.zin, v.zout)
	var least := 10 * log(2 * ends - 1 + 2 * sqrt(ends * (ends - 1))) / log(10)
	if v.kind != 2 and v.db <= least or v.db <= 0: return _problem("With these impedances it takes more than %.2f dB" % least)
	var l := pow(10, v.db / 10)
	var a := (l + 1) / (l - 1)
	var r := []
	match int(v.kind):
		0:
			var middle: float = (l - 1) / 2 * sqrt(v.zin * v.zout / l)
			r = [["R1, input to ground", 1 / (a / v.zin - 1 / middle)], ["R2, between", middle], ["R3, output to ground", 1 / (a / v.zout - 1 / middle)]]
		1:
			var down: float = 2 * sqrt(l * v.zin * v.zout) / (l - 1)
			r = [["R1, at the input", v.zin * a - down], ["R2, to ground", down], ["R3, at the output", v.zout * a - down]]
		2: r = [["R1, over the bridge", v.zout * (sqrt(l) - 1)], ["R2, to ground", v.zout / (sqrt(l) - 1)], ["The other two", v.zout]]
	return { "rows": r.map(func(x): return [x[0], "%s Ohm   nearest E24: %s" % [_ohm(x[1]), _ohm(_near(x[1], series("E24")).reduce(func(p, q): return p if absf(p - x[1]) < absf(q - x[1]) else q))]]) }

static func _wavelength(v: Dictionary) -> Dictionary:
	if not v.f > 0: return _problem("Which frequency?")
	var air: float = 299792458.0 / v.f
	var inside := air / sqrt(v.er * v.mu)
	return { "rows": [["In air", Quantity.text(air, "m")], ["In the board", Quantity.text(inside, "m")], ["A quarter of it", Quantity.length(inside / 4)], ["Half of it", Quantity.length(inside / 2)], ["Speed in the board", "%.1f %% of light" % (100 / sqrt(v.er * v.mu))], ["One turn takes", Quantity.text(1 / v.f, "s")]] }

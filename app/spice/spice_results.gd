class_name SpiceResults
## What a simulation found: plots with vectors, read from the file of spice_run.

## What a formula may use. s and x are its signals and the axis.
const FUNCTIONS := ["s", "x", "PI", "TAU", "INF", "abs", "sqrt", "exp", "log", "pow", "sin", "cos", "tan", "asin", "acos", "atan", "atan2", "sinh", "cosh", "tanh", "min", "max", "clamp", "sign", "floor", "ceil", "round", "fmod", "deg_to_rad", "rad_to_deg", "linear_to_db", "db_to_linear"]
const UNITS := { 1: "s", 2: "Hz", 3: "V", 4: "A", 21: "W", 13: "°C" }      # by ngspice's types

## [{ title, length, x: name of the first vector, vectors: name -> { real, imag, unit } }]
static func read(path: String) -> Array:
	var bytes := FileAccess.get_file_as_bytes(path)
	var end := 0
	while end + 1 < bytes.size() and not (bytes[end] == 10 and bytes[end + 1] == 10): end += 1
	var out := []
	var at := end + 2
	for row in bytes.slice(0, end).get_string_from_ascii().split("\n", false):
		if row.begins_with("plot "):
			out.append({ "title": row.substr(5), "x": "", "vectors": {} })
			continue
		var words := row.split(" ", true, 3)
		var count := words[2].to_int()
		var pairs := words[0] == "complex"
		var numbers := bytes.slice(at, at + count * (16 if pairs else 8)).to_float64_array()
		at += count * (16 if pairs else 8)
		var v := { "real": numbers, "imag": PackedFloat64Array(), "unit": UNITS.get(words[1].to_int(), "") }
		if pairs:
			v.real = PackedFloat64Array()
			v.real.resize(count)
			v.imag.resize(count)
			for i in count:
				v.real[i] = numbers[2 * i]
				v.imag[i] = numbers[2 * i + 1]
		var title := signal_name(words[3])
		out[-1].vectors[title] = v
	for plot in out: plot.x = _axis(plot)
	return out.filter(func(p): return not p.vectors.is_empty())

## From the tone itself and its second and third harmonic: how large they are, in percent of the tone.
static func distortion(plots: Array) -> Array:
	if plots.size() != 3: return []
	var out := [["2nd harmonic", [1]], ["3rd harmonic", [2]], ["both", [1, 2]]].map(func(o): return { "title": o[0], "part": o[0], "x": plots[0].x, "vectors": { plots[0].x: plots[0].vectors[plots[0].x] }, "of": o[1] })
	for name: String in plots[0].vectors:
		var tone: Dictionary = plots[0].vectors[name]
		if name == plots[0].x or not plots[1].vectors.has(name) or not plots[2].vectors.has(name): continue
		for o in out:
			var y := PackedFloat64Array()
			for i in tone.real.size():
				var sum := 0.0
				for k in o.of: sum += _size2(plots[k].vectors[name], i)
				var whole := _size2(tone, i)
				y.append(100 * sqrt(sum / whole) if whole > 1e-24 else 0.0)
			o.vectors[name] = { "real": y, "imag": PackedFloat64Array(), "unit": "%" }
	return out
static func _size2(v: Dictionary, i: int) -> float: return v.real[i] * v.real[i] + (v.imag[i] * v.imag[i] if v.imag else 0.0)

static func _axis(plot: Dictionary) -> String:
	for name in ["time", "frequency", "v-sweep", "i-sweep", "temp-sweep", "res-sweep"]: if plot.vectors.has(name): return name
	return ""

## ngspice's names for voltages and currents in the way people write them.
static func signal_name(name: String) -> String:
	if name in ["time", "frequency"] or name.ends_with("-sweep"): return name
	if name.begins_with("@"):      # @r1[i], @q1[ic]
		var part := name.get_slice("[", 0).substr(1)
		var what := name.get_slice("[", 1).trim_suffix("]")
		return ("I(%s)" % part if what in ["i", "id"] else "P(%s)" % part if what in ["p", "power"] else "I(%s:%s)" % [part, what.substr(1)] if what.begins_with("i") else name)
	if name.ends_with("#branch"): return "I(%s)" % name.trim_suffix("#branch")
	if name.ends_with(":power"): return "P(%s)" % name.trim_suffix(":power")
	if "#" in name or name.begins_with("onoise") or name.begins_with("inoise") or "(" in name: return name
	return "V(%s)" % name

## The points of a signal, or of a formula with signals such as V(/a)-V(/b) or V(/out)*I(R1). null and a text if it makes no sense.
static func points(plot: Dictionary, formula: String) -> Array:
	var by := {}
	for name: String in plot.vectors: by[name.to_lower()] = plot.vectors[name]
	if by.has(formula.to_lower()): return [by[formula.to_lower()], ""]
	var used := []
	var text := ""
	var i := 0
	while i < formula.length():
		var end := formula.find(")", i)
		if i + 1 < formula.length() and formula[i].to_upper() in ["V", "I", "P"] and formula[i + 1] == "(" and end > 0 and (i == 0 or not formula[i - 1].is_valid_identifier()):
			var name := formula.substr(i, end - i + 1).replace(" ", "").to_lower()
			var pair := name.substr(2, name.length() - 3).split(",")
			if name.begins_with("v(") and pair.size() == 2 and not by.has(name):
				for n in pair: if not by.has("v(%s)" % n): return [null, "There is no signal V(%s)" % n]
				used.append_array([by["v(%s)" % pair[0]], by["v(%s)" % pair[1]]])
				text += "(s[%d]-s[%d])" % [used.size() - 2, used.size() - 1]
			else:
				if not by.has(name): return [null, "There is no signal %s" % formula.substr(i, end - i + 1)]
				used.append(by[name])
				text += "s[%d]" % (used.size() - 1)
			i = end + 1
		else:
			text += formula[i]
			i += 1
	if used.is_empty(): return [null, "It names no signal"]
	if used.any(func(u): return not u.imag.is_empty()): return [null, "A formula works with time and sweeps, not with frequency"]
	# An Expression can call every function of Godot, also those that load files. Formulas may come with a project.
	for word in RegEx.create_from_string("[A-Za-z_]\\w*|[\"'$&^@{}]").search_all(RegEx.create_from_string("\\d[\\d.]*[eE][-+]?\\d+").sub(text, "1", true)):
		if word.get_string() not in FUNCTIONS: return [null, "%s cannot be used here" % word.get_string()]
	var how := Expression.new()
	if how.parse(text, ["s", "x"]) != OK: return [null, how.get_error_text()]
	var count: int = used[0].real.size()
	var axis: PackedFloat64Array = plot.vectors[plot.x].real if plot.x else PackedFloat64Array()
	var out := PackedFloat64Array()
	out.resize(count)
	for k in count:
		var y: Variant = how.execute([used.map(func(u): return u.real[k]), axis[k] if axis else 0.0], null, false)
		if how.has_execute_failed(): return [null, how.get_error_text()]
		out[k] = float(y)
	var units := {}
	for u in used: units[u.unit] = true
	return [{ "real": out, "imag": PackedFloat64Array(), "unit": used[0].unit if units.size() == 1 and "*" not in formula and "/" not in formula.replace("(/", "(") else "W" if units.size() == 2 and "*" in formula and "/" not in formula.replace("(/", "(") else "" }, ""]

## Its frequencies, from 0 up to half the rate. The points are taken anew at even steps, and a Hann window takes the ends away.
static func spectrum(x: PackedFloat64Array, y: PackedFloat64Array, unit: String) -> Dictionary:
	var n := 1
	while n < x.size() and n < 1 << 17: n *= 2
	n = maxi(n, 1024)
	var step := (x[-1] - x[0]) / n
	var re := PackedFloat64Array()
	var im := PackedFloat64Array()
	re.resize(n)
	im.resize(n)
	var k := 0
	for i in n:
		var t := x[0] + i * step
		while k < x.size() - 2 and x[k + 1] < t: k += 1
		var part := (t - x[k]) / (x[k + 1] - x[k]) if x[k + 1] > x[k] else 0.0
		re[i] = lerpf(y[k], y[k + 1], part) * (1 - cos(TAU * i / n))      # the window has a mean of 1
	_fft(re, im)
	var half := n / 2
	var f := PackedFloat64Array()
	f.resize(half)
	for i in half: f[i] = i / (n * step)
	re = re.slice(0, half)
	im = im.slice(0, half)
	for i in half:
		var by := (1.0 if i == 0 else 2.0) / n
		re[i] *= by
		im[i] *= by
	return { "title": "Spectrum", "x": "frequency", "vectors": { "frequency": { "real": f, "imag": PackedFloat64Array(), "unit": "Hz" }, "y": { "real": re, "imag": im, "unit": unit } } }

static func _fft(re: PackedFloat64Array, im: PackedFloat64Array) -> void:
	var n := re.size()
	var j := 0
	for i in range(1, n):
		var bit := n >> 1
		while j & bit:
			j ^= bit
			bit >>= 1
		j ^= bit
		if i < j:
			var t := re[i]
			re[i] = re[j]
			re[j] = t
			t = im[i]
			im[i] = im[j]
			im[j] = t
	var size := 2
	while size <= n:
		var half := size / 2
		for k in half:
			var c := cos(-TAU * k / size)
			var s := sin(-TAU * k / size)
			for a in range(k, n, size):
				var b := a + half
				var r := re[b] * c - im[b] * s
				var q := re[b] * s + im[b] * c
				re[b] = re[a] - r
				im[b] = im[a] - q
				re[a] += r
				im[a] += q
		size *= 2

class_name IbisFile
## IBIS files: how the pins of a chip behave, measured, as makers of chips give them. A pin becomes a subcircuit for SPICE with
## the pins "low" and "pin", or "low", "pin" and "other" for a pair of pins. The fields of the symbol are KiCad's.
## What drives the pin is found from the curves of the file: at each moment, how far the upper and the lower transistor are open.

# === CONTROL KNOBS ===
const MOST_POINTS := 20000        ## of a signal
const EDGE_POINTS := 200          ## about so many for one edge
const MOST_OPEN := 4.0            ## times as far as the table of a transistor says. More than 1 where the table has too few points to fit the measured edges
const RAMP_PART := 0.6            ## a ramp is measured from 20 % to 80 %

const UNITS := { "T": 1e12, "G": 1e9, "M": 1e6, "k": 1e3, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15 }
const CORNERS := ["typ", "min", "max"]
const TABLES := { "pulldown": "pulldown", "pullup": "pullup", "gnd clamp": "gnd_clamp", "power clamp": "power_clamp" }
const REFERENCES := { "pulldown reference": "pulldown", "pullup reference": "pullup", "gnd clamp reference": "gnd_clamp", "power clamp reference": "power_clamp" }
## Models that only listen.
const INPUTS := ["input", "input_ecl", "terminator", ""]

static var _read := {}            # path -> [time of the file, what is in it]

## { components: name -> { package, pins: number -> { signal, model, r, l, c }, pairs: number -> { other, inverted } }, models: name -> model, selectors: name -> [names of models] }
static func read(path: String) -> Dictionary:
	var time := FileAccess.get_modified_time(path)
	if _read.get(path, [-1])[0] != time: _read[path] = [time, parse(SpiceLibrary.text_of(path))]
	return _read[path][1]

static func parse(text: String) -> Dictionary:
	var out := { "components": {}, "models": {}, "selectors": {}, "submodels": {} }
	var comment := "|"
	var section := ""
	var component := {}
	var model := {}
	var table := []               # rows go there
	var names := PackedStringArray()
	for line in text.replace("\r\n", "\n").replace("\r", "\n").replace("\t", " ").split("\n"):
		var row := line.get_slice(comment, 0).strip_edges()
		if row == "": continue
		if row[0] == "[":
			section = row.get_slice("]", 0).substr(1).to_lower().replace("_", " ").strip_edges()
			row = row.substr(row.find("]") + 1).strip_edges()
			names = PackedStringArray()
			table = []
			match section:
				"comment char": comment = row.left(1) if row else "|"
				"component":
					component = { "package": {}, "pins": {}, "pairs": {} }
					out.components[row] = component
				"model":
					model = { "name": row, "type": "", "inverts": false, "values": {}, "tables": {}, "references": {}, "waves": { true: [], false: [] }, "ramp": {}, "left_out": [], "submodels": [] }
					out.models[row] = model
				"submodel":
					model = { "type": "", "values": {}, "tables": {}, "references": {}, "waves": { true: [], false: [] }, "ramp": {}, "left_out": [], "submodels": [] }
					out.submodels[row] = model
				"model selector": out.selectors[row] = table
				"voltage range": model.supply = _three(row)
				"rising waveform", "falling waveform":
					if model: model.waves[section[0] == "r"].append({ "table": table })
				"r series", "series current", "series mosfet", "external model": if model: model.left_out.append(section)
			if model and TABLES.has(section): model.tables[TABLES[section]] = table
			if model and REFERENCES.has(section): model.references[REFERENCES[section]] = _three(row)
			if section == "pin" or section == "diff pin": names = _words(row.to_lower())
			continue
		var words := _words(row)
		match section:
			"package": component.package[words[0].to_lower()] = _three(" ".join(words.slice(1)))
			"pin":
				if words.size() < 3: continue
				var pin := { "signal": words[1], "model": words[2] }
				for i in range(3, words.size()): if i - 1 < names.size(): pin[names[i - 1].left(1)] = value(words[i])      # R_pin, L_pin, C_pin
				component.pins[words[0]] = pin
			"diff pin":
				if words.size() < 2: continue
				component.pairs[words[0]] = { "other": words[1], "inverted": false }
				component.pairs[words[1]] = { "other": words[0], "inverted": true }
			"model selector": table.append(words[0])
			"add submodel": if words.size() > 1: model.submodels.append([words[0], words[1].to_lower()])
			"ramp": if words[0].to_lower() in ["dv/dt_r", "dv/dt_f"]: model.ramp[words[0].to_lower()[-1] == "r"] = Array(words.slice(1)).map(_ramp_time)
			"model":
				var key := words[0].get_slice("=", 0).to_lower()
				var rest := row.substr(words[0].length() if "=" not in words[0] else words[0].find("=")).replace("=", " ").strip_edges()
				if key == "model_type": model.type = rest.to_lower()
				elif key == "polarity": model.inverts = rest.to_lower() == "inverting"
				else: model.values[key] = _three(rest)
			"rising waveform", "falling waveform":
				if "=" in row:
					var wave: Dictionary = model.waves[section[0] == "r"][-1]
					wave[row.get_slice("=", 0).strip_edges().to_lower()] = value(_words(row.get_slice("=", 1))[0])
				else: table.append(Array(words).map(value))
			_: if TABLES.has(section): table.append(Array(words).map(value))
	for m in out.models.values() + out.submodels.values(): for t in m.tables: m.tables[t].sort_custom(func(a, b): return a[0] < b[0])
	return out

static func _words(row: String) -> PackedStringArray: return row.split(" ", false)
## Usual, least and most.
static func _three(row: String) -> Array: return Array(_words(row)).map(value)
static func _ramp_time(text: String) -> float: return value(text.get_slice("/", 1)) / RAMP_PART if "/" in text else NAN

## 5.0V, -50.0m, 200mA. In IBIS M is a million.
static func value(text: String) -> float:
	var found := RegEx.create_from_string("^([-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?)([TGMkmunpf])?").search(text)
	return found.get_string(1).to_float() * UNITS.get(found.get_string(2), 1.0) if found else NAN

## One of three values. The usual one stands for those that are not given.
static func _at(list: Variant, corner: int, instead := 0.0) -> float:
	if not list is Array or list.is_empty(): return instead
	var v: float = list[corner] if corner < list.size() else NAN
	return v if not is_nan(v) else list[0] if not is_nan(list[0]) else instead

## [[x, y]] of a table for one corner, x rising.
static func _curve(table: Variant, corner: int) -> Array:
	var out := []
	for row in table if table is Array else []:
		var y := _at(row.slice(1), corner, NAN)
		if not is_nan(row[0]) and not is_nan(y) and (out.is_empty() or row[0] > out[-1][0]): out.append([row[0], y])
	return out

static func _look(curve: Array, x: float) -> float:
	if curve.is_empty(): return 0.0
	if x <= curve[0][0]: return curve[0][1]
	for i in range(1, curve.size()): if x <= curve[i][0]: return remap(x, curve[i - 1][0], curve[i][0], curve[i - 1][1], curve[i][1])
	return curve[-1][1]

# ---- As a subcircuit ----
## `fields`: those of the symbol. Returns { text, pins, problem }.
static func subcircuit(path: String, title: String, fields: Dictionary, params: Dictionary) -> Dictionary:
	var file := read(path)
	var result := { "text": "", "pins": ["GND", "IN/OUT"], "problem": "", "left_out": [] }
	var component: Dictionary = file.components.get(fields.get("Sim.Name", ""), {})
	if component.is_empty():
		result.problem = "there is no component %s in %s" % [fields.get("Sim.Name", ""), path.get_file()]
		return result
	var number: String = fields.get("Sim.Ibis.Pin", "")
	if not component.pins.has(number):
		result.problem = "choose the pin of %s in its simulation model" % fields.get("Sim.Name", "")
		return result
	var model: Dictionary = file.models.get(fields.get("Sim.Ibis.Model", ""), {})
	if model.is_empty(): model = file.models.get(models_of(file, component.pins[number].model)[0], {})
	if model.is_empty():
		result.problem = "there is no model %s in %s" % [fields.get("Sim.Ibis.Model", component.pins[number].model), path.get_file()]
		return result
	if "series" in model.type:
		result.problem = "IBIS models between two pins of a chip (%s) are not simulated" % model.type
		return result
	result.left_out = model.left_out
	var corner := maxi(0, CORNERS.find(params.get("vcc", "typ").to_lower()))
	var kind: String = fields.get("Sim.Type", "").to_upper()
	var bits := []                # [[second, 1 or 0]], empty: it does not drive
	if model.type not in INPUTS: bits = _bits(kind, params)
	var both: bool = fields.get("Sim.Ibis.Diff", "") == "1" and component.pairs.has(number)
	var rows := PackedStringArray([".subckt %s low pin%s" % [title, " other" if both else ""]])
	_add_pin(rows, "a", "pin", component, number, model, corner, params, bits, file.submodels)
	if both:
		result.pins = ["GND", "+", "-"]
		_add_pin(rows, "b", "other", component, component.pairs[number].other, model, corner, params, bits.map(func(b): return [b[0], 1 - b[1]]), file.submodels)
	rows.append(".ends")
	result.text = "\n".join(rows)
	return result

## The names of the models that a pin may have.
static func models_of(file: Dictionary, name: String) -> Array: return file.selectors.get(name, [name])

static func _bits(kind: String, params: Dictionary) -> Array:
	var p := func(key: String, instead: float) -> float: return SimulatorWindow.in_units(params[key]) if params.get(key, "") else instead
	match kind:
		"DCDRIVER", "IBISDRIVERDC": return { "high": [[0.0, 1]], "low": [[0.0, 0]] }.get(params.get("dc", "hi-Z"), [])
		"RECTDRIVER", "IBISDRIVERRECT":
			var on: float = p.call("ton", 0.0)
			var off: float = p.call("toff", 0.0)
			if on <= 0 or off <= 0: return []
			var out := [[0.0, 0]]
			for i in clampi(int(p.call("n", 1.0)), 1, MOST_POINTS / 4): out.append_array([[p.call("td", 0.0) + i * (on + off), 1], [p.call("td", 0.0) + i * (on + off) + on, 0]])
			return out
		"PRBSDRIVER", "IBISDRIVERPRBS":
			var rate: float = p.call("f0", 0.0)
			if rate <= 0: return []
			var out := []
			var state := 0x12      # KiCad's row of bits, x^7 + x^6 + 1
			for i in clampi(int(p.call("n", 1.0)), 1, MOST_POINTS / 4):
				out.append([p.call("td", 0.0) + i / rate if i else 0.0, state & 1])
				state = state >> 1 ^ (0x60 if state & 1 else 0)
			return out
	return []

static func _add_pin(rows: PackedStringArray, id: String, outside: String, component: Dictionary, number: String, model: Dictionary, corner: int, params: Dictionary, bits: Array, submodels: Dictionary) -> void:
	var pin: Dictionary = component.pins.get(number, {})
	var part := func(key: String) -> float:      # of the way from the pin to the chip
		var own: float = pin.get(key, NAN)
		return own if not is_nan(own) else _at(component.package.get(key + "_pkg"), maxi(0, CORNERS.find(params.get(key + "pin", "typ").to_lower())))
	var die := "die" + id
	rows.append("R%s %s in%s %s" % [id, outside, id, _text(maxf(part.call("r"), 1e-6))])
	rows.append("L%s in%s %s %s" % [id, id, die, _text(maxf(part.call("l"), 1e-15))])
	rows.append("C%s %s low %s" % [id, outside, _text(part.call("c"))])
	var held := _held(model)
	rows.append("Cdie%s %s low %s" % [id, die, _text(held)])
	var supply := _at(model.get("supply"), corner, 5.0)
	var curves := {}
	for t in TABLES.values(): curves[t] = _curve(model.tables.get(t), corner)
	var all := curves.keys().map(func(t): return [t, curves[t], t])      # name, curve, table that it is from
	for s in model.submodels:      # terminators and clamps that work always, or only while it listens
		if s[1] == "driving" and bits.is_empty() or s[1] == "non-driving" and bits: continue
		for t in ["gnd_clamp", "power_clamp"]: all.append(["%s_%d" % [t, all.size()], _curve(submodels.get(s[0], { "tables": {} }).tables.get(t), corner), t])
	for one in all:
		var t: String = one[2]
		var curve: Array = one[1]
		if curve.is_empty() or t in ["pullup", "pulldown"] and bits.is_empty(): continue
		var high: bool = t in ["pullup", "power_clamp"]      # these are measured down from the supply
		var from := _at(model.references.get(t), corner, supply if high else 0.0)
		var rail := "%s_%s" % [one[0], id]
		rows.append("V%s %s low %s" % [rail, rail, _text(from)])
		var across := "v(%s,%s)" % [rail, die] if high else "v(%s,%s)" % [die, rail]
		var points := ",".join((curve if curve.size() > 1 else [[0.0, curve[0][1]], [1.0, curve[0][1]]]).map(func(c): return "%s,%s" % [_text(c[0]), _text(c[1])]))
		var open := "" if t in ["gnd_clamp", "power_clamp"] else "v(open_%s,low)*" % rail
		rows.append("B%s %s %s i=%spwl(%s,%s)" % [rail, die, rail, open, across, points])
	if bits.is_empty(): return
	if model.inverts: bits = bits.map(func(b): return [b[0], 1 - b[1]])
	var edges := { true: _edge(model, curves, true, corner, supply, held), false: _edge(model, curves, false, corner, supply, held) }
	for side in 2:
		var t: String = ["pullup", "pulldown"][side]
		if not curves[t].is_empty(): rows.append("Vopen_%s_%s open_%s_%s low PWL(%s)" % [t, id, t, id, _signal(bits, edges, side)])

static func _held(model: Dictionary) -> float:
	var v: Dictionary = model.values
	if v.has("c_comp"): return _at(v.c_comp, 0)
	return ["c_comp_pullup", "c_comp_pulldown", "c_comp_gnd_clamp", "c_comp_power_clamp"].reduce(func(sum, k): return sum + _at(v.get(k), 0), 0.0)

static func _text(v: float) -> String: return String.num_scientific(v)

## The edges one after the other. Where the next one comes early, the last one is cut off.
static func _signal(bits: Array, edges: Dictionary, side: int) -> String:
	var first: Array = edges[bits[0][1] == 1][-1]      # as it is long after an edge
	var out := PackedStringArray(["0", _text(first[1 + side])])
	var last := 0.0
	var now: int = bits[0][1]
	var changes := []
	for b in bits.slice(1): if b[1] != now:
		now = b[1]
		changes.append(b)
	for i in changes.size():
		for point: Array in edges[changes[i][1] == 1]:
			var t: float = changes[i][0] + point[0]
			if i + 1 < changes.size() and t >= changes[i + 1][0]: break
			if t <= last + 1e-15: continue
			if point == edges[changes[i][1] == 1][0]:      # until here all stays as it was
				out.append_array([_text(t), out[-1]])
				last = t
				continue
			out.append_array([_text(t), _text(point[1 + side])])
			last = t
	return " ".join(out)

## How far the upper and the lower transistor are open during an edge: [[second, upper, lower]].
static func _edge(model: Dictionary, curves: Dictionary, rises: bool, corner: int, supply: float, held: float) -> Array:
	var done := [1.0, 0.0] if rises else [0.0, 1.0]
	var waves := []
	for w in model.waves[rises]:
		var curve := _curve(w.table, corner)
		if curve.size() > 2 and w.get("r_fixture", 0.0) > 0: waves.append({ "v": curve, "r": w.r_fixture, "c": held + w.get("c_fixture", 0.0), "to": _fixture(w, corner) })
	if waves.is_empty():
		return [[0.0, 1 - done[0], 1 - done[1]], [maxf(_at(model.ramp.get(rises), corner, 1e-9), 1e-12), done[0], done[1]]]
	var times := {}
	for w in waves: for p in w.v: times[p[0]] = true
	var given := times.keys()
	given.sort()
	var all := []      # some files have only a few points, and between them the transistors do not open evenly
	var fine := maxi(1, EDGE_POINTS / given.size())
	for i in given.size() - 1: for k in fine: all.append(lerpf(given[i], given[i + 1], float(k) / fine))
	all.append(given[-1])
	var out := []
	for t: float in all:
		# For each measurement: upper * a + lower * b = c. All of them together, with the least error.
		var s := [0.0, 0.0, 0.0, 0.0, 0.0]
		for w in waves:
			var v := _look(w.v, t)
			var a := _look(curves.pullup, _at(model.references.get("pullup"), corner, supply) - v)
			var b := _look(curves.pulldown, v - _at(model.references.get("pulldown"), corner))
			var c: float = (w.to - v) / w.r - w.c * _rise(w.v, t) - _look(curves.gnd_clamp, v - _at(model.references.get("gnd_clamp"), corner)) - _look(curves.power_clamp, _at(model.references.get("power_clamp"), corner, supply) - v)
			s = [s[0] + a * a, s[1] + a * b, s[2] + b * b, s[3] + a * c, s[4] + b * c]
		var both: float = s[0] * s[2] - s[1] * s[1]
		var up := 0.0
		var down := 0.0
		if curves.pullup.is_empty(): down = s[4] / s[2] if s[2] > 0 else 0.0
		elif curves.pulldown.is_empty(): up = s[3] / s[0] if s[0] > 0 else 0.0
		elif waves.size() > 1 and both > 1e-3 * s[0] * s[2] and both > 0:
			up = (s[3] * s[2] - s[4] * s[1]) / both
			down = (s[4] * s[0] - s[3] * s[1]) / both
		else:      # one measurement is not enough for two unknowns: as one opens, the other closes
			var d: float = s[0] - 2 * s[1] + s[2]
			up = (s[3] - s[4] - s[1] + s[2]) / d if d > 0 else done[0]
			down = 1 - up
		out.append([t - all[0], clampf(up, -MOST_OPEN, MOST_OPEN), clampf(down, -MOST_OPEN, MOST_OPEN)])
	return out

static func _fixture(wave: Dictionary, corner: int) -> float:
	var own: float = wave.get("v_fixture_" + CORNERS[corner], NAN)
	return own if not is_nan(own) else wave.get("v_fixture", 0.0)

static func _rise(curve: Array, t: float) -> float:
	for i in range(1, curve.size()): if t <= curve[i][0]: return (curve[i][1] - curve[i - 1][1]) / (curve[i][0] - curve[i - 1][0])
	return 0.0

class_name SpiceNetlist
extends RefCounted
## The schematic as SPICE sees it. A part says in KiCad's fields what it is there: Sim.Device, Sim.Type, Sim.Params, Sim.Pins, and
## Sim.Library with Sim.Name for a model from a file. Without them R, C, L, V and I are taken by their value, and parts that the
## IC engine knows get a simple model.

const COMMANDS := ["ac", "dc", "tran", "op", "disto", "noise", "pz", "sens", "tf", "sp"]
const DIRECTIVES := ["ac", "control", "csparam", "disto", "dc", "else", "elseif", "end", "endc", "endif", "ends", "four", "func", "global", "ic", "if", "inc", "include", "lib", "meas", "measure",
	"model", "nodeset", "noise", "op", "option", "options", "param", "params", "plot", "print", "probe", "pz", "save", "sens", "sp", "subckt", "temp", "tf", "title", "tran", "width"]
## Device -> [first letter, pins in the order of SPICE, type of its .model]
const DEVICES := {
	"R": ["R", ["+", "-"], ""], "C": ["C", ["+", "-"], ""], "L": ["L", ["+", "-"], ""], "K": ["K", [], ""],
	"D": ["D", ["A", "K"], "D"], "NPN": ["Q", ["C", "B", "E", "S"], "NPN"], "PNP": ["Q", ["C", "B", "E", "S"], "PNP"],
	"NJFET": ["J", ["D", "G", "S"], "NJF"], "PJFET": ["J", ["D", "G", "S"], "PJF"], "NMES": ["Z", ["D", "G", "S"], "NMF"], "PMES": ["Z", ["D", "G", "S"], "PMF"],
	"NMOS": ["M", ["D", "G", "S", "B"], "NMOS"], "PMOS": ["M", ["D", "G", "S", "B"], "PMOS"],
	"V": ["V", ["+", "-"], ""], "I": ["I", ["+", "-"], ""], "E": ["E", ["+", "-", "C+", "C-"], ""], "G": ["G", ["+", "-", "C+", "C-"], ""],
	"F": ["F", ["+", "-"], ""], "H": ["H", ["+", "-"], ""], "SW": ["S", ["no+", "no-", "ctrl+", "ctrl-"], "SW"], "TLINE": ["O", ["1+", "1-", "2+", "2-"], "LTRA"] }
## Type of a .model -> device
const OWN := { "d": "D", "npn": "NPN", "pnp": "PNP", "njf": "NJFET", "pjf": "PJFET", "nmos": "NMOS", "pmos": "PMOS", "nmf": "NMES", "pmf": "PMES", "sw": "SW", "vdmos": "NMOS", "r": "R", "c": "C", "l": "L", "ltra": "TLINE" }
## Type of a transistor -> level of its model
const LEVELS := { "VBIC": 4, "GUMMELPOON": 0, "HICUML2": 8, "SHICHMANHODGES": 0, "PARKERSKELLERN": 2, "STATZ": 0, "YTTERDAL": 2, "HFET1": 5, "HFET2": 6, "MOS1": 0, "MOS2": 2, "MOS3": 3,
	"BSIM1": 4, "BSIM2": 5, "MOS6": 6, "BSIM3": 8, "MOS9": 9, "B4SOI": 10, "BSIM4": 14, "B3SOIFD": 55, "B3SOIDD": 56, "B3SOIPD": 57, "HISIM2": 68, "HISIMHV1": 73, "HISIMHV2": 73 }
## Parameters that stand in the line of the part. All others belong to its model.
const OF_PART := ["area", "areab", "areac", "m", "temp", "dtemp", "off", "ic", "w", "l", "ad", "as", "pd", "ps", "nrd", "nrs", "pj", "thermal"]
## Type of a source -> [function, its values in order]. y is v or i.
const SOURCES := {
	"SIN": ["SIN", ["dc", "ampl", "f", "td", "theta", "phase"]], "PULSE": ["PULSE", ["y1", "y2", "td", "tr", "tf", "tw", "per", "np"]],
	"EXP": ["EXP", ["y1", "y2", "td1", "tau1", "td2", "tau2"]], "AM": ["AM", ["vo", "vmo", "vma", "fm", "fc", "td", "phasem", "phasec"]],
	"SFFM": ["SFFM", ["vo", "va", "fm", "mdi", "fc", "phasem", "phasec"]],
	"WHITENOISE": ["TRNOISE", ["rms", "dt", "=0 0 0 0 0"]], "PINKNOISE": ["TRNOISE", ["=0", "dt", "slope", "rms", "=0 0 0"]], "BURSTNOISE": ["TRNOISE", ["=0 0 0 0", "ampl", "tcapt", "temit"]],
	"RANDUNIFORM": ["TRRANDOM", ["=1", "ts", "td", "range", "offset"]], "RANDGAUSSIAN": ["TRRANDOM", ["=2", "ts", "td", "stddev", "mean"]],
	"RANDEXP": ["TRRANDOM", ["=3", "ts", "td", "mean", "offset"]], "RANDPOISSON": ["TRRANDOM", ["=4", "ts", "td", "lambda", "offset"]] }
## Values that a source has when they are not given.
const DEFAULTS := { "range": "1", "stddev": "1", "lambda": "1", "slope": "1" }
## Model of the IC engine -> [device, .model of it or subcircuit]
const KNOWN := {
	"D": ["D", ".model EECAS_D D(IS=2.5n RS=0.57 N=1.75 CJO=4p TT=12n BV=100 IBV=100u)"], "SCHOTTKY": ["D", ".model EECAS_SCHOTTKY D(IS=30u RS=0.04 N=1.05 CJO=110p BV=40 IBV=1m)"],
	"LED": ["D", ".model EECAS_LED D(IS=1e-18 RS=5 N=1.9 CJO=20p)"],
	"NPN": ["NPN", ".model EECAS_NPN NPN(IS=1e-14 BF=200 VAF=100 CJE=8p CJC=4p TF=0.4n TR=50n)"], "PNP": ["PNP", ".model EECAS_PNP PNP(IS=1e-14 BF=200 VAF=100 CJE=8p CJC=4p TF=0.4n TR=50n)"],
	"NMOS": ["NMOS", ".model EECAS_NMOS VDMOS(NCHAN VTO=2 KP=0.5 RD=1 CGS=50p CGDMAX=30p CGDMIN=5p IS=1p)"], "PMOS": ["PMOS", ".model EECAS_PMOS VDMOS(PCHAN VTO=-2 KP=0.5 RD=1 CGS=50p CGDMAX=30p CGDMIN=5p IS=1p)"] }
const OPAMPS := { "LM358": 1e6, "LM324": 1e6, "TL072": 3e6, "MCP6002": 1e6, "LM741": 1e6 }
const OPAMP := ".subckt EECAS_OPAMP inp inn vcc vee out gbw=1Meg\nRin inp inn 10Meg\nGm 0 a inp inn 1m\nRa a 0 100Meg\nCa a 0 {1m/(6.2831853*gbw)}\nDh a h EECAS_LIMIT\nDl l a EECAS_LIMIT\nBh h 0 V=V(vcc)-1\nBl l 0 V=V(vee)+0.02\nEo o 0 a 0 1\nRo o out 50\n.model EECAS_LIMIT D(N=0.05)\n.ends"

var lines := PackedStringArray()      ## one for each part
var models := {}                      ## text -> true
var includes := {}                    ## path -> true
var directives := PackedStringArray() ## from the texts of the sheets, without the command
var command := ""                     ## what to calculate, as it stands on a sheet
var problems := PackedStringArray()
var items := {}                       ## reference -> { name, pins: [names of the model's pins], kind }: what a current is called
var nets := {}                        ## net number -> its name for SPICE
var _folder := ""
var _texts := {}                      # name of a .subckt -> the text of the part that it came from

## `folder`: where the files of the project are.
static func of(sheet: Sheet, folder: String) -> SpiceNetlist:
	var n := SpiceNetlist.new()
	n._folder = folder
	sheet.trace_nets()
	var packages := {}
	for p: PartNode in CircuitSync.real_parts(sheet).values(): packages.get_or_add(p.package_ref(), []).append(p)
	var refs := packages.keys()
	refs.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	for pin: Pin in sheet.pins(): if not n.nets.has(pin.net):
		var title := sheet.net_title(pin.net)
		n.nets[pin.net] = net_name(title) if title != "not connected" else "NC-%s-%s" % [pin.part().package_ref(), pin.number if pin.number else String(pin.name)]
	for ref: String in refs: n._part(ref, packages[ref])
	var grounded := false if sheet.schematic else n._supplies(sheet)
	for note: Note in sheet.notes(): if note.kind() in ["text", "text_box"] and "(exclude_from_sim yes)" not in note.raw: n._read_text(str(note.get("text")))
	if not grounded and "0" not in n.nets.values() and not n.nets.values().any(func(t): return t.to_lower() == "gnd"): n.problems.append("There is no ground. SPICE needs a net with the name GND or 0")
	return n

## In the playground a power symbol and the supply pins of a board make a voltage, as in the digital simulation. In a
## schematic they only have a name, as in KiCad. True if a board brings the ground.
func _supplies(sheet: Sheet) -> bool:
	var there := {}
	for l in lines: if l.begins_with("V"): for i in [1, 2]: there[l.get_slice(" ", i)] = true
	var count := {}
	for pin: Pin in sheet.pins(): count[pin.net] = count.get(pin.net, 0) + 1
	var grounded := false
	for part: PartNode in sheet.parts():
		var levels := {}
		if part is BoardPart or part is OwnBoard:
			for p in part.pins: if "GND" in p: levels[p] = 0.0
			if part is BoardPart: levels.merge(part.power)
			else: for role in [["3.3 V out", 3.3], ["5 V out", 5.0]]: for p in part.with_role(role[0]): levels[p] = role[1]
		elif part.is_drawn_only() and "voltage" in part: levels = part.sources()
		for p in levels:
			var net: String = nets[part.pins[p].net]
			if count[part.pins[p].net] < 2 or there.has(net) or net == "0" or net.to_lower() == "gnd": continue
			there[net] = true
			grounded = grounded or levels[p] == 0
			_put("Supply%d" % there.size(), "V", [net, "0"], "DC %s" % number(str(levels[p])))
	return grounded

## Can SPICE calculate it? `part` is in the tree.
static func knows(part: PartNode) -> bool:
	var fields := fields_of(part)
	if fields:
		if is_left_out(part, fields): return false
		for key in ["Sim.Device", "Sim.Library", "Spice_Primitive"]: if fields.get(key, "") != "": return true
		if part.pins.size() == 2 and part.prefix.left(1).to_upper() in ["R", "C", "L", "V", "I"]: return true
	elif part.resistors(): return true
	if part is CustomPart and part.spice: return true
	if part is KicadPart: return part.is_model() and knows_model(part.model)
	var engine := part.engine_model()
	return not engine.is_empty() and knows_model(engine[0])

static func knows_model(model: String) -> bool: return model in ["R", "C", "L", "BATTERY", "ZENER"] or KNOWN.has(model) or OPAMPS.has(model)

## Only this part, with other fields: what it would become.
static func of_part(sheet: Sheet, folder: String, ref: String, units: Array, fields: Dictionary) -> SpiceNetlist:
	var n := SpiceNetlist.new()
	n._folder = folder
	for pin: Pin in sheet.pins(): n.nets.get_or_add(pin.net, net_name(sheet.net_title(pin.net)))
	n._part(ref, units, fields)
	return n

## What a part is in SPICE, as text that can be edited. "" if there is nothing.
static func text_of(part: CustomPart) -> String:
	if part.spice: return part.spice
	var n := SpiceNetlist.new()
	var numbers := {}
	var k := 0
	for pin: Pin in part.pins.values():
		var number := pin.number.get_slice(",", 0) if pin.number else String(pin.name)
		pin.net = k
		n.nets[k] = number
		numbers[number] = pin.label if pin.label else String(pin.name)
		k += 1
	n._own("1", [part], {})
	if n.lines.is_empty() or not n.problems.is_empty(): return ""
	var title := RegEx.create_from_string("[^A-Za-z0-9_]").sub(part.part_name, "_", true)
	return "* %s\n* Pins: %s\n.subckt %s %s\n%s\n.ends %s\n" % [part.part_name, ", ".join(numbers.keys().map(func(i): return "%s %s" % [i, numbers[i]])), title, " ".join(numbers.keys()), "\n".join(n.lines + PackedStringArray(n.models.keys())), title]

## `run`: the command, such as ".tran 1u 10m". "" takes the one of the sheet.
func text(run := "") -> String:
	var out := PackedStringArray([".title EECaS"])
	for path in includes: out.append(".include \"%s\"" % path)
	out.append_array(PackedStringArray(models.keys()))
	out.append_array(lines)
	out.append_array(directives)
	out.append_array([".save all", ".probe alli", run if run else command, ".end"])
	return "\n".join(out) + "\n"

## The same circuit with another value of a resistor, capacitor, inductor or source. null if it is something else.
func with_value(ref: String, value: String) -> SpiceNetlist:
	var item: Dictionary = {}
	for r in items: if r.to_lower() == ref.to_lower(): item = items[r]
	if item.is_empty() or item.kind not in ["R", "C", "L", "V", "I"]: return null
	var new := SpiceNetlist.new()
	for key in ["models", "includes", "directives", "command", "items", "nets"]: new.set(key, get(key))
	new.lines = lines.duplicate()
	var rest: String = item.what
	if item.kind in ["V", "I"]: rest = "DC %s %s" % [number(value), rest.trim_prefix("DC ").substr(rest.trim_prefix("DC ").find(" ") + 1) if rest.begins_with("DC ") and rest.count(" ") > 1 else "" if rest.begins_with("DC ") or rest == "0" else rest]
	else: rest = number(value)
	new.lines[item.line] = "%s %s %s" % [item.name, " ".join(item.on), rest.strip_edges()]
	new.items = items.duplicate()
	new.items[items.find_key(item)] = item.merged({ "what": rest.strip_edges() }, true)
	return new

## The same circuit, with one source that gives a pure tone of this amplitude and all others without one. null if it is no source.
func with_distortion(ref: String, level: String) -> SpiceNetlist:
	for r in items: if items[r].name.to_lower() == ref.to_lower(): ref = r      # its name in SPICE is as good
	var new := with_value(ref, "0")
	var ac := RegEx.create_from_string("(?i)\\s*\\bac\\s+[-+.\\w]+(\\s+[-+]?[\\d.]\\S*)?")
	if not new: return null
	for r in items:
		var item: Dictionary = items[r]
		if item.kind not in ["V", "I"]: continue
		var chosen: bool = r.to_lower() == ref.to_lower()
		if chosen or ac.search(item.what): new.lines[item.line] = "%s %s %s%s" % [item.name, " ".join(item.on), ac.sub(item.what, " ", true).strip_edges(), " AC %s DISTOF1 %s" % [level, level] if chosen else ""]
		elif item.line < new.lines.size(): new.lines[item.line] = lines[item.line]
	return new if new.items.keys().any(func(r): return r.to_lower() == ref.to_lower() and new.items[r].kind in ["V", "I"]) else null

static func net_name(title: String) -> String:
	var out := title.replace("~{", "~").replace("_{", "").replace("^{", "").replace("}", "")
	for c in "%(),[]<>~ {": out = out.replace(c, "_")
	if out.get_slice("/", out.count("/")).to_lower() in ["0", "gnd"]: return out.get_slice("/", out.count("/"))
	return "/root/" + out.substr(2) if out.begins_with("//") else out

## SPICE takes M for milli, KiCad's fields say mega with it.
static func number(value: String) -> String:
	var v := value.strip_edges().replace("µ", "u").replace("μ", "u")
	var found := RegEx.create_from_string("^([-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?)([MPE])$").search(v)
	return v if not found else found.get_string(1) + { "M": "Meg", "P": "e15", "E": "e18" }[found.get_string(2)]

## `a=1 b="x y" c` as a dictionary. A word alone is a flag.
static func params_of(text: String) -> Dictionary:
	var out := {}
	for m in RegEx.create_from_string("([^\\s=\"']+)\\s*(?:=\\s*(\"(?:[^\"\\\\]|\\\\.)*\"|'[^']*'|\\{[^}]*\\}|[^\\s]+))?").search_all(text):
		var value := m.get_string(2)
		if value.length() > 1 and value[0] == "\"": value = value.substr(1, value.length() - 2).c_unescape()
		out[m.get_string(1)] = value
	return out

## The other way round, as KiCad writes it.
static func params_text(params: Dictionary) -> String:
	return " ".join(params.keys().filter(func(k): return str(params[k]) != "").map(func(k): return "%s=%s" % [k, params[k] if " " not in str(params[k]) and "\"" not in str(params[k]) else "\"%s\"" % str(params[k]).c_escape()]))

static func fields_of(part: PartNode) -> Dictionary:
	var out := {}
	if part is KicadPart:
		for key in part.props: out[key] = str(part.props[key].value)
		out.Value = part.value
		var by := RegEx.create_from_string("\\$\\{([^}]+)\\}")
		for key in out: for m in by.search_all(out[key]): for other in out: if other.to_lower() == m.get_string(1).to_lower() and other != key: out[key] = out[key].replace(m.get_string(), out[other])
	return out

static func is_left_out(part: PartNode, fields: Dictionary) -> bool:
	return fields.get("Sim.Enable", "") == "0" or fields.get("Spice_Netlist_Enabled", "").to_upper().left(1) in ["N", "0"] or part is KicadPart and Array(part.extra).any(func(l): return l.strip_edges().replace("\"", "") == "(exclude_from_sim yes)")

# ---- Parts ----
func _part(ref: String, units: Array, instead := {}) -> void:
	var fields := {}
	var at := {}           # number of a pin -> net
	for u: PartNode in units:
		fields.merge(fields_of(u))
		for pin: Pin in u.pins.values(): for k in (pin.number if pin.number else String(pin.name)).split(","): at[k.strip_edges()] = nets[pin.net]
	fields.merge(instead, true)
	if instead.is_empty() and is_left_out(units[0], fields): return
	if fields.get("Spice_Primitive", ""): return _old(ref, fields, at)
	var device: String = fields.get("Sim.Device", "")
	var type: String = fields.get("Sim.Type", "")
	var params := params_of(fields.get("Sim.Params", ""))
	var value: String = fields.get("Value", "")
	var library: String = fields.get("Sim.Library", "")
	var numbers := at.keys()
	numbers.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	var letter := ref.left(1).to_upper()
	if device == "" and library == "":
		if fields.is_empty() or units[0].prefix.left(1).to_upper() not in ["R", "C", "L", "V", "I"] or at.size() != 2 or value == "": return _own(ref, units, at)
		device = letter if letter in ["R", "C", "L", "V", "I"] else units[0].prefix.left(1).to_upper()
	if device == "SPICE": return _raw(ref, params, _in_order(fields, at, numbers))
	if device in ["R", "C", "L"] and type == "" and params.is_empty(): params = { device.to_lower(): plain_value(value) }
	if device in ["V", "I"] and type in ["", "DC"] and params.is_empty():
		type = "DC"
		if value.to_upper().begins_with("AC "): params = { "ac": plain_value(value.substr(3)) }
		else: params = { "dc": plain_value(value.trim_prefix("DC ").trim_prefix("dc ")) }
	if library or device == "SUBCKT": return _from_file(ref, fields, at, device, library, params)
	if device == "V" and type in ["VCL", "CCL"] or device == "I" and type in ["VCL", "CCL"]: device = { "VVCL": "E", "VCCL": "H", "IVCL": "G", "ICCL": "F" }[device + type]
	if not DEVICES.has(device): return _miss(ref, "the simulation has no device \"%s\"" % device)
	var on := _pins(ref, fields, at, DEVICES[device][1], numbers)
	if on.is_empty() and device != "K": return
	if device == "TLINE": return _line(ref, on, params, type)
	if device == "R" and type == "POT": return _pot(ref, fields, at, params, value)
	if device in ["V", "I"] or DEVICES[device][2] == "": return _put(ref, device, on, _source(device, type, params) if device in ["V", "I"] else _passive(device, params, type))
	var title := "%s_%s" % [ref, device]
	var kind: String = DEVICES[device][2]
	if type == "VDMOS": kind = "VDMOS %s" % ("NCHAN" if device == "NMOS" else "PCHAN")
	if device == "SW" and type == "I":
		kind = "CSW"
		_put(ref + "_ctrl", "V", [on[2], on[3]], "0")
		_put(ref, "W", on.slice(0, 2), "%s %s %s" % [items[ref + "_ctrl"].name, title, params.get("ic", "")])
	else: _put(ref, device, _cut(on, device, type), title + _of_part(params, device))
	var level: int = LEVELS.get(type, 0)
	_model(".model %s %s(%s%s)" % [title, kind, "level=%d " % level if level else "", _of_model(params, device)])

## Names of nets in the order of the model's pins.
func _pins(ref: String, fields: Dictionary, at: Dictionary, wanted: Array, numbers: Array) -> Array:
	var given := pin_map(fields)
	var out := []
	out.resize(wanted.size())
	if given.is_empty(): for i in mini(numbers.size(), wanted.size()): out[i] = at[numbers[i]]
	for n in given:
		var i := wanted.find(given[n])
		if i < 0: i = wanted.map(func(w): return w.to_lower()).find(given[n].to_lower())
		if i < 0 and given[n].is_valid_int(): i = given[n].to_int() - 1
		if i < 0 or i >= wanted.size():
			if given[n] not in ["~", ""]: _miss(ref, "its model has no pin \"%s\"" % given[n])
			continue
		if at.has(n): out[i] = at[n]
	for i in out.size(): if out[i] == null: out[i] = "" if wanted[i] in ["S", "B"] and i == 3 else "NC-%s-m%d" % [ref, i]
	return out

static func pin_map(fields: Dictionary) -> Dictionary: return params_of(fields.get("Sim.Pins", ""))

## The substrate or bulk need not be connected.
func _cut(on: Array, device: String, type: String) -> Array:
	if on.size() < 4 or device not in ["NPN", "PNP", "NMOS", "PMOS"]: return on
	if type == "VDMOS" or type == "" and on[3] == "": return on.slice(0, 3)
	if on[3] == "" and device in ["NMOS", "PMOS"]: return on.slice(0, 3) + [on[2]]
	return on if on[3] else on.slice(0, 3)

func _put(ref: String, device: String, on: Array, what: String) -> void:
	var letter: String = DEVICES[device][0] if DEVICES.has(device) else device
	var title := ref if ref.to_upper().begins_with(letter) else letter + ref
	title = title.replace(" ", "_")
	items[ref] = { "name": title, "pins": DEVICES[device][1].slice(0, on.size()) if DEVICES.has(device) else [], "kind": letter }
	items[ref].merge({ "line": lines.size(), "on": on, "what": what })
	lines.append(("%s %s %s" % [title, " ".join(on), what]).strip_edges())

func _model(text: String) -> void: models[text] = true
func _miss(ref: String, why: String) -> void: problems.append("%s: %s" % [ref, why])

func _of_part(params: Dictionary, device: String) -> String:
	var out := ""
	for p in params: if p.to_lower() in OF_PART and not (device in ["D", "NPN", "PNP"] and p.to_lower() in ["as", "l", "w"]): out += " %s=%s" % [p, number(params[p])] if params[p] != "" else " " + p
	return out
func _of_model(params: Dictionary, device: String) -> String:
	var names := { "thr": "vt", "his": "vh" } if device == "SW" else {}
	return " ".join(params.keys().filter(func(p): return p.to_lower() not in OF_PART or device == "D" and p.to_lower() == "as").map(func(p): return "%s=%s" % [names.get(p, p.trim_suffix("_")), number(params[p])] if params[p] != "" else p))

func _passive(device: String, params: Dictionary, type: String) -> String:
	match device:
		"K": return "%s %s %s" % [params.get("l1", ""), params.get("l2", ""), number(params.get("k", "1"))]
		"E", "G": return number(params.get("gain", "1"))
		"F", "H": return "%s %s" % [params.get("control", ""), number(params.get("gain", "1"))]
	var main: String = params.get(device.to_lower(), "")
	return (("%s = %s" % [device, main]) if type == "=" and "=" not in main else number(main)) + "".join(params.keys().filter(func(p): return p != device.to_lower()).map(func(p): return " %s=%s" % [p, number(params[p])]))

func _source(device: String, type: String, params: Dictionary) -> String:
	if type == "=": return "%s=%s" % [device, number(params.get(device.to_lower(), "0"))]
	var out := ""
	var y := device.to_lower()
	var get := func(key: String) -> String: return number(params.get(key, params.get(key.replace("y", y), DEFAULTS.get(key, ""))))
	if "(" in get.call("dc"): out += get.call("dc") + " "      # the value has the whole function
	elif get.call("dc"): out += "DC %s " % get.call("dc")
	if type == "PWL": out += "PWL(%s) " % " ".join(Array(params.get("pwl", "").split(" ", false)).map(number))
	elif SOURCES.has(type):
		var wanted: Array = SOURCES[type][1]
		var last := 0
		for i in wanted.size(): if wanted[i][0] == "=" or get.call(wanted[i]): last = i
		var values := wanted.slice(0, last + 1).map(func(w): return w.substr(1) if w[0] == "=" else get.call(w) if get.call(w) else "0")
		if type == "PULSE" and get.call("per") == "" and get.call("np") == "": values = values + range(6 - values.size()).map(func(_i): return "0") + ["0", "1"]      # one pulse, not a row of them
		out += "%s(%s) " % [SOURCES[type][0], " ".join(values)]
	if get.call("ac"): out += "AC %s %s " % [get.call("ac"), get.call("ph")]
	if params.has("portnum"): out += "portnum %s z0 %s" % [params.portnum, number(params.get("z0", "50"))]
	return out.strip_edges() if out else "0"

func _line(ref: String, on: Array, params: Dictionary, type: String) -> void:
	var p := func(key: String) -> String: return number(params.get(key, "0"))
	if type != "RLGC":
		return _put(ref, "T", on, "Z0=%s TD=%s" % [p.call("z0"), p.call("td")])
	_put(ref, "TLINE", on, ref + "_TLINE")
	_model(".model %s_TLINE LTRA(r=%s l=%s g=%s c=%s len=%s)" % [ref, p.call("r"), p.call("l"), p.call("g"), p.call("c"), p.call("len")])

## Two resistors do it. Position 0 is at r0.
func _pot(ref: String, fields: Dictionary, at: Dictionary, params: Dictionary, value: String) -> void:
	var on := _pins(ref, fields, at, ["r0", "wiper", "r1"], at.keys())
	var r := number(params.get("r", plain_value(value)))
	var share := clampf(params.get("pos", "0.5").to_float(), 0.0001, 0.9999)
	_put(ref + "_a", "R", [on[0], on[1]], "{%s*%s}" % [r, share])
	_put(ref + "_b", "R", [on[1], on[2]], "{%s*%s}" % [r, 1 - share])

static func plain_value(value: String) -> String:
	var v := value.strip_edges().replace("µ", "u").replace("μ", "u")
	var found := RegEx.create_from_string("^([\\d., ]+)\\s*([fpnumkKMGT]|[mM][eE][gG])?\\s*(?:F|H|Ω|Ω|V|A|R|r|[oO]hms?)?\\s*(\\d*)\\s*(?:F|H|Ω|Ω|V|A|R|r|[oO]hms?)?(?:\\s*[/;,].*|\\s+.*)?$").search(v)
	if not found: return v
	var digits := found.get_string(1).replace(" ", "")
	digits = digits.replace(",", "") if "." in digits or RegEx.create_from_string("^[1-9]\\d*(,\\d{3})+$").search(digits) else digits.replace(",", ".")
	if found.get_string(3) and "." not in digits: digits += "." + found.get_string(3)
	return digits + found.get_string(2)

# ---- Models from files ----
func _from_file(ref: String, fields: Dictionary, at: Dictionary, device: String, library: String, params: Dictionary) -> void:
	var title: String = fields.get("Sim.Name", "")
	var numbers := at.keys()
	if title == "kicad_builtin_opamp":      # KiCad's own file with it is not needed then
		models[KICAD_OPAMP] = true
		library = ""
	var found := {}
	if library:
		var path := path_of(library, _folder)
		if path == "": return _miss(ref, "the file %s is missing" % library)
		if path.get_extension().to_lower() == "ibs": return _from_ibis(ref, path, fields, at, params, numbers)
		found = SpiceLibrary.read(path).get(title.to_lower(), {})
		if found.is_empty(): return _miss(ref, "there is no model %s in %s" % [title, library.get_file()])
		includes[path] = true
	elif title == "kicad_builtin_opamp": found = { "kind": "subckt", "pins": ["in+", "in-", "vcc", "vee", "out"], "name": title }
	else: for text in directives: found = SpiceLibrary.parse(text).get(title.to_lower(), found)
	if found.is_empty(): found = { "kind": "subckt", "pins": pin_map(fields).values(), "name": title }
	if found.kind == "subckt":
		var on := _pins(ref, fields, at, found.pins, numbers)
		_put(ref, "X", on, found.name + "".join(params.keys().map(func(p): return " %s=%s" % [p, number(params[p])])))
		items[ref].pins = found.pins
		return
	var own: String = OWN.get(found.kind, device)
	if not DEVICES.has(own): return _miss(ref, "models of the kind %s are not known here" % found.kind)
	var on := _pins(ref, fields, at, DEVICES[own][1], numbers)
	var use: String = found.name
	var changed := _of_model(params, own)
	if changed:      # a model of its own, with these values instead
		use = "%s.%s" % [ref, found.name]
		_model(".model %s %s(%s %s)" % [use, found.kind, found.values, changed])
	_put(ref, own, _cut(on, own, "VDMOS" if found.kind == "vdmos" else ""), use + _of_part(params, own))

func _from_ibis(ref: String, path: String, fields: Dictionary, at: Dictionary, params: Dictionary, numbers: Array) -> void:
	var got := IbisFile.subcircuit(path, ref + "_IBIS", fields, params)
	if got.problem: return _miss(ref, got.problem)
	if got.left_out: _miss(ref, "calculated without this of its model: " + ", ".join(got.left_out))
	_put(ref, "X", _pins(ref, fields, at, got.pins, numbers), ref + "_IBIS")
	items[ref].pins = got.pins
	_model(got.text)

const KICAD_OPAMP := ".subckt kicad_builtin_opamp in+ in- vcc vee out params: POLE=20 GAIN=20k VOFF=10m ROUT=10\n* add offset voltage\nVoff in+ inoff dc {VOFF}\n* gain stage with RC pole\nG10 0 int inoff in- 100u\nRP1 int 0 {GAIN/100u}\nCP1 int 0 {1/(6.28 * (GAIN/100u) * POLE)}\n* output decoupling, output resistance\nEout 2 int2 int 0 1\nVlim int2 0 0\nRout 2 out0 {ROUT}\n* output limited to the supply\nBout out 0 V=max(min(V(out0), V(vcc)), V(vee))\n.ends"

static func path_of(library: String, folder: String) -> String:
	var name := library.replace("\\", "/").replace("${KIPRJMOD}", folder)
	for p in [name, folder.path_join(name), SymbolLibrary.folder().path_join("spice").path_join(name.get_file()), Install.root().path_join("libraries/spice").path_join(name.get_file())]: if p.is_absolute_path() and FileAccess.file_exists(p): return p
	return ""

## Sim.Device = SPICE: the line is written by hand.
func _raw(ref: String, params: Dictionary, on: Array) -> void:
	var library: String = params.get("lib", "")
	if library:
		var path := path_of(library, _folder)
		if path == "": return _miss(ref, "the file %s is missing" % library)
		includes[path] = true
	_put(ref, params.get("type", "X"), on, params.get("model", ""))

func _in_order(fields: Dictionary, at: Dictionary, numbers: Array) -> Array:
	var given := pin_map(fields)
	if given.is_empty(): return numbers.map(func(n): return at[n])
	var order := given.keys().filter(func(n): return at.has(n) and given[n] != "~")
	order.sort_custom(func(a, b): return given[a].naturalnocasecmp_to(given[b]) < 0)
	return order.map(func(n): return at[n])

## The fields of KiCad 6 and older.
func _old(ref: String, fields: Dictionary, at: Dictionary) -> void:
	var numbers := at.keys()
	numbers.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	var order: PackedStringArray = fields.get("Spice_Node_Sequence", "").replace(",", " ").replace(";", " ").split(" ", false)
	var on: Array = Array(order).filter(func(i): return i.is_valid_int() and i.to_int() >= 1 and i.to_int() <= numbers.size()).map(func(i): return at[numbers[i.to_int() - 1]]) if order else numbers.map(func(n): return at[n])
	_raw(ref, { "type": fields.Spice_Primitive, "model": fields.get("Spice_Model", fields.get("Value", "")), "lib": fields.get("Spice_Lib_File", "") }, on)

## A part of the workbench, or one that the IC engine knows.
func _own(ref: String, units: Array, at: Dictionary) -> void:
	for u: PartNode in units: if u is CustomPart and u.spice: return _own_text(ref, u.spice, units)
	var done := false
	for u: PartNode in units:
		for r in u.resistors() if not u is KicadPart else []:
			_put(ref if not done else ref + "_2", "R", [nets[u.pins[r[0]].net], nets[u.pins[r[1]].net]], str(r[2]))
			done = true
		var engine := u.engine_model()
		if engine.is_empty(): continue
		var model: String = engine[0]
		var on: Array = engine[2].map(func(p): return nets[u.pin_of(p).net] if p else "NC-%s" % ref)
		var params := {}
		for pair: String in engine[1].split(";", false): params[pair.get_slice("=", 0)] = pair.get_slice("=", 1)
		var first: String = number(plain_value(str(params.values()[0]))) if params else ""
		done = true
		match model:
			"R", "C", "L": _put(ref, model, on, first)
			"BATTERY": _put(ref, "V", on, "DC " + first)
			"ZENER":
				_put(ref, "D", on, "EECAS_ZENER_" + ref)
				_model(".model EECAS_ZENER_%s D(IS=1f N=1 RS=1 BV=%s IBV=5m)" % [ref, first])
			"NPN", "PNP", "NMOS", "PMOS", "D", "SCHOTTKY", "LED":
				var kind: Array = KNOWN[model]
				if on.size() == 3: on = [on[1], on[0], on[2]]      # the engine says base, collector, emitter
				_put(ref, kind[0], on, kind[1].get_slice(" ", 1))
				_model(kind[1])
			_:
				done = OPAMPS.has(model)
				if done: _opamps(ref, model, u, on)
	if done: return
	# A symbol of a KiCad project without a model gets the one that its library part would have.
	var made := ModelMaker.of_units(units) if units[0] is KicadPart else null
	if made and made.spice and not made.basic: _own_text(ref, made.spice, units)
	else: _miss(ref, "it has no simulation model")

## The text of a part: its pins are numbers of the part's pins, or their names.
func _own_text(ref: String, spice: String, units: Array) -> void:
	var head := ModelMaker.head_of(spice)
	if head.is_empty(): return _miss(ref, "its SPICE text has no .subckt")
	var by_name := {}
	for u: PartNode in units: for pin: Pin in u.pins.values():
		by_name.get_or_add(String(pin.name).to_lower(), pin.net)
		for n in pin.number.split(","): by_name[n.strip_edges().to_lower()] = pin.net
	var on := []
	for p: String in head.pins:
		if not by_name.has(p.to_lower()): return _miss(ref, "its SPICE text has a pin %s, and the part has none" % p)
		on.append(nets[by_name[p.to_lower()]])
	# Two parts may have the same name and another text.
	var title: String = head.name
	while _texts.get(title, spice) != spice: title += "_"
	_texts[title] = spice
	_model(spice if title == head.name else RegEx.create_from_string("(?im)^(\\.subckt|\\.ends)\\s+%s\\b" % head.name).sub(spice, "$1 " + title, true))
	_put(ref, "X", on, title)

func _opamps(ref: String, model: String, _u: PartNode, on: Array) -> void:
	_model(OPAMP)
	var pins: Array = ModelLibrary.all()[model].pins.map(func(p): return str(p[0]))
	var rail := func(kind: String) -> String:
		for i in pins.size(): if ModelLibrary.all()[model].pins[i][1] == kind: return on[i]
		return "0"
	var amps := {}
	for i in pins.size():
		var found := RegEx.create_from_string("^(OUT|IN\\+|IN-|\\+IN|-IN|INP|INN|O|P|N)?\\s*([A-D1-4])?(OUT|IN\\+|IN-|\\+|-)?$").search(pins[i].to_upper())
		if not found or not (found.get_string(1) or found.get_string(3)): continue
		var what := found.get_string(1) + found.get_string(3)
		amps.get_or_add(found.get_string(2), {})["out" if what.begins_with("O") else "inp" if "+" in what or what.ends_with("P") else "inn"] = on[i]
	for a in amps: if amps[a].size() == 3: _put(ref + ("_" + a if amps.size() > 1 else ""), "X", [amps[a].inp, amps[a].inn, rail.call("supply"), rail.call("ground"), amps[a].out], "EECAS_OPAMP gbw=%d" % OPAMPS[model])

# ---- Texts of the sheet ----
func _read_text(text: String) -> void:
	var rows := text.replace("\\n", "\n").replace("\r", "").split("\n")
	var is_one := func(row: String) -> bool:
		var words := row.strip_edges().split(" ", false)
		if words.is_empty(): return false
		if words[0].begins_with("."): return words[0].substr(1).to_lower() in DIRECTIVES
		return words.size() >= 4 and words[0].to_upper().begins_with("K") and words[1].to_upper().begins_with("L") and words[2].to_upper().begins_with("L")
	if not Array(rows).any(is_one): return
	var inside := false      # .control and .subckt go through untouched
	var rest := PackedStringArray()
	for row in rows:
		var word := row.strip_edges().get_slice(" ", 0).trim_prefix(".").to_lower() if row.strip_edges().begins_with(".") else ""
		if word in ["control", "subckt"]: inside = true
		if not inside and word in COMMANDS:
			if command == "": command = row.strip_edges()
		elif not inside and word in ["inc", "include", "lib"] and row.count(" ") >= 1:
			var path := path_of(row.strip_edges().get_slice(" ", 1).replace("\"", ""), _folder)
			rest.append(row.replace(row.strip_edges().get_slice(" ", 1), "\"%s\"" % path) if path else row)
		elif word != "end": rest.append(row)
		if word in ["endc", "ends"]: inside = false
	if "".join(rest).strip_edges(): directives.append("\n".join(rest))

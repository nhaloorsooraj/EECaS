class_name SimulatorWindow
extends Window
## Calculates the schematic with ngspice and shows the curves. The settings are kept next to the project in KiCad's .wbk file.

signal said(text: String)
signal finished

const PANE := preload("res://spice/plot_pane.tscn")

const KINDS := ["Over time", "Over frequency", "Sweep of a source", "Working point", "Noise", "Distortion", "Own command"]
const DISTORTION := 5
const OWN := 6
## [name, title, value]. A value with a unit reads as such, a word is taken as it is.
const FIELDS := [
	[["end", "Until", "10m"], ["step", "Step", "10u"], ["start", "Show from", "0"]],
	[["from", "From, Hz", "10"], ["to", "To, Hz", "1Meg"], ["points", "Points per decade", "50"]],
	[["source", "Source", "V1"], ["from", "From", "0"], ["to", "To", "5"], ["step", "Step", "0.05"]],
	[],
	[["output", "Output", "V(/out)"], ["source", "Input source", "V1"], ["from", "From, Hz", "10"], ["to", "To, Hz", "100k"], ["points", "Points per decade", "20"]],
	[["source", "Input source", "V1"], ["level", "Its amplitude", "10m"], ["from", "From, Hz", "10"], ["to", "To, Hz", "100k"], ["points", "Points per decade", "20"]],
	[["text", "Command", ".tran 10u 10m"]] ]
const NOISE := ["Reference value", "file spinit"]      ## what ngspice says without need
const COMMANDS := [".tran {step} {end} {start}", ".ac dec {points} {from} {to}", ".dc {source} {from} {to} {step}", ".op", ".noise {output} {source} dec {points} {from} {to}", ".ac dec {points} {from} {to}\n.disto dec {points} {from} {to}", "{text}"]

## Gives the sheet and the folder of the project: func() -> [Sheet, String, path of the project]
var project: Callable
var pane: PlotPane            ## the plot that the left side belongs to
## Of this plot, see PlotPane.
var plots: Array:
	get: return pane.plots
	set(v): pane.plots = v
var shown: Dictionary:
	get: return pane.shown
	set(v): pane.shown = v
var _given: Dictionary:
	get: return pane.given
	set(v): pane.given = v
var netlist: SpiceNetlist
var _names := {}          # reference.pin -> its net in the last run
var _inputs := {}
var _tuned_again := false
var _running := {}            # { pane, pid, pipe, folder, left: [[label, text]], label }
var _read_for: Variant           # project whose workbook was read
var _colors := {}

func _ready() -> void:
	for k in KINDS: %Kind.add_item(k)
	add_plot()
	set_process(false)

# ---- Plots side by side ----
func panes() -> Array: return %Plots.get_children()

func add_plot() -> void:
	var new: PlotPane = PANE.instantiate()
	%Plots.add_child(new)
	new.chosen.connect(func(): use(new))
	new.closed.connect(close_plot.bind(new))
	new.view.rulers_moved.connect(func(view):
		use(new)
		%Values.show_curves(view))
	use(new)

func close_plot(which: PlotPane) -> void:
	if panes().size() < 2: return
	if _running and _running.pane == which: stop()
	var left := panes().filter(func(p): return p != which)
	%Plots.remove_child(which)
	which.queue_free()
	pane = null
	use(left[0])

## The left side shows what belongs to this plot.
func use(which: PlotPane) -> void:
	if which != pane:
		pane = which
		%Kind.select(pane.kind)
		%Spectrum.set_pressed_no_signal(pane.spectrum)
		%Phase.set_pressed_no_signal(pane.phase)
		_show_fields(pane.kind)
		_refresh_plots()
	_mark()

func _mark() -> void:
	%Plots.columns = 1 if panes().size() < 2 else 2
	for p: PlotPane in panes(): p.mark(KINDS[p.kind] + (": " + ", ".join(p.shown.get(p.plots[0].plot.x, [])) if p.plots else ""), p == pane, panes().size() < 2)
	%Rulers.set_pressed_no_signal(not is_nan(pane.view.rulers[0]))

func toggle_rulers() -> void: pane.view.toggle_rulers()
func zoom_to_fit() -> void: pane.view.zoom_to_fit()
func _on_look() -> void:
	pane.spectrum = %Spectrum.button_pressed
	pane.phase = %Phase.button_pressed
	_draw_curves()

func open() -> void:
	_from_sheet()
	popup_centered()

func _exit_tree() -> void: stop()

# ---- What to calculate ----
## Another project is open: the results of the old one say nothing about it.
func forget() -> void:
	_read_for = null
	%StepPart.text = ""      # the next circuit may have a part of that name too
	%StepValues.text = ""
	_clear()

func _clear() -> void:
	for p in panes().slice(1): close_plot(p)
	plots = []
	shown = {}
	_given = {}
	_refresh_plots()

func _from_sheet() -> void:
	var now: Array = project.call()
	netlist = SpiceNetlist.of(now[0], now[1])
	_log(netlist.problems)
	if _read_for == now[2]: return
	_read_for = now[2]
	_clear()
	if netlist.command: set_command(netlist.command)
	else: _show_fields(0)
	if now[2] and FileAccess.file_exists(now[2].get_basename() + ".wbk"): _read_workbook(now[2].get_basename() + ".wbk")

## Puts a SPICE command into the fields.
func set_command(text: String) -> void:
	var words := text.strip_edges().split(" ", false)
	var kind := [".tran", ".ac", ".dc", ".op", ".noise", ".disto"].find(words[0].to_lower()) if words else OWN
	var given := { "text": text }
	match kind:
		0:
			if words.size() < 3 or words.size() > 4: kind = OWN
			else: given = { "step": words[1], "end": words[2], "start": words[3] if words.size() > 3 else "0" }
		1:
			if words.size() != 5 or words[1].to_lower() != "dec": kind = OWN
			else: given = { "points": words[2], "from": words[3], "to": words[4] }
		2:
			if words.size() != 5: kind = OWN
			else: given = { "source": words[1], "from": words[2], "to": words[3], "step": words[4] }
		4:
			if words.size() != 7 or words[3].to_lower() != "dec": kind = OWN
			else: given = { "output": words[1], "source": words[2], "points": words[4], "from": words[5], "to": words[6] }
		DISTORTION:
			if words.size() != 5 or words[1].to_lower() != "dec": kind = OWN
			else: given = { "points": words[2], "from": words[3], "to": words[4] }
		-1: kind = OWN
	_given[kind] = given
	%Kind.select(kind)
	_show_fields(kind)

func command() -> String:
	var out: String = COMMANDS[%Kind.selected]
	for key in _inputs: out = out.replace("{%s}" % key, SpiceNetlist.number(_inputs[key].text.replace(" ", "") if key != "text" else _inputs[key].text))
	return out

## The whole text for ngspice.
func circuit(of: SpiceNetlist) -> String:
	var with := of.with_distortion(_inputs.source.text.strip_edges(), SpiceNetlist.number(_inputs.level.text)) if %Kind.selected == DISTORTION else of
	return with.text(command()) if with else ""

func _show_fields(kind: int) -> void:
	pane.kind = kind
	_mark()
	for old in %Fields.get_children():
		%Fields.remove_child(old)
		old.queue_free()
	_inputs = {}
	for f in FIELDS[kind]:
		var title := Label.new()
		title.text = f[1]
		title.theme_type_variation = "MutedLabel"
		var input := LineEdit.new()
		input.text = _given.get(kind, {}).get(f[0], f[2])
		input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		input.text_changed.connect(func(t): _given.get_or_add(kind, {})[f[0]] = t)
		input.text_submitted.connect(func(_t): run())
		%Fields.add_child(title)
		%Fields.add_child(input)
		_inputs[f[0]] = input

# ---- Running ----
static func engine() -> String:
	for folder: String in [Install.root().path_join("bin/ngspice"), OS.get_user_data_dir().path_join("ngspice")]:
		for name in ["ngspice.dll", "libngspice-0.dll", "bin/ngspice.dll", "Spice64_dll/dll-vs/ngspice.dll", "libngspice.so"]: if FileAccess.file_exists(folder.path_join(name)): return folder.path_join(name)
	for name in ["/usr/lib/x86_64-linux-gnu/libngspice.so.0", "/usr/lib/x86_64-linux-gnu/libngspice.so", "/usr/lib64/libngspice.so.0", "/usr/lib/libngspice.so.0", "/usr/lib/libngspice.so"]: if FileAccess.file_exists(name): return name
	return ""

## Also tells it whether circuits may have commands for ngspice, see engines/spice/guard.h.
static func _program() -> String:
	if Settings.value("spice/commands"): OS.set_environment("SPICE_ALLOW_COMMANDS", "1")
	else: OS.unset_environment("SPICE_ALLOW_COMMANDS")
	return Install.program("spice_run")

func run() -> void:
	if _running: return stop()
	var now: Array = project.call()
	netlist = SpiceNetlist.of(now[0], now[1])
	%Log.clear()
	_log(netlist.problems)
	if netlist.lines.is_empty(): return _log(["There is nothing to calculate on this sheet"])
	if engine() == "": return _log(["ngspice is missing. Chapter 2.4 of the manual says how to get it"])
	_names.clear()
	for pin: Pin in now[0].pins(): _names["%s.%s" % [pin.part().name, pin.name]] = netlist.nets.get(pin.net, "")
	if circuit(netlist) == "": return _log(["%s is not a source of voltage or current" % _inputs.source.text])
	var runs := [["", circuit(netlist)]]
	var values: PackedStringArray = %StepValues.text.replace(",", " ").split(" ", false)
	if %StepPart.text.strip_edges() and values:
		runs = []
		for v in values:
			var changed := netlist.with_value(%StepPart.text.strip_edges(), v)
			if not changed: return _log(["%s is not a part whose value can be changed" % %StepPart.text])
			runs.append(["%s = %s" % [%StepPart.text.strip_edges(), v], circuit(changed)])
	plots = []
	var folder := OS.get_cache_dir().path_join("eecas-spice-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(folder)
	_running = { "pane": pane, "distortion": %Kind.selected == DISTORTION, "folder": folder, "left": runs, "pid": 0 }
	_next()

func _next() -> void:
	if _running.left.is_empty():
		var of: PlotPane = _running.pane
		_running = {}
		_finished(of)
		finished.emit()
		return
	var one: Array = _running.left.pop_front()
	_running.label = one[0]
	_running.circuit = one[1]
	var file := FileAccess.open(_running.folder.path_join("circuit.cir"), FileAccess.WRITE)
	file.store_string(one[1])
	file.close()
	var out: String = _running.folder.path_join("result.bin")
	DirAccess.remove_absolute(out)
	var models := ""
	for m in [engine().get_base_dir(), engine().get_base_dir().path_join("lib/ngspice"), engine().get_base_dir().path_join("../lib/ngspice").simplify_path(), engine().get_base_dir().path_join("../../lib/ngspice").simplify_path(), "/usr/lib/x86_64-linux-gnu/ngspice", "/usr/lib/ngspice"]: if FileAccess.file_exists(m.path_join("analog.cm")): models = m
	var program := _program()
	OS.set_environment("NGSPICE_INPUT_DIR", str(project.call()[1]))      # where digital parts look for their files
	var got := OS.execute_with_pipe(program, [engine(), models if models else "-", _running.folder.path_join("circuit.cir"), out], false)
	if got.is_empty():
		_running = {}
		return _log(["%s does not start" % program])
	_running.erase("ended")
	_running.merge({ "pid": got.pid, "pipe": got.stdio, "errors": got.stderr, "text": "" }, true)
	%Run.text = "Stop"
	set_process(true)

func _process(_dt: float) -> void:
	if not _running: return set_process(false)
	var alive := OS.is_process_running(_running.pid)
	for i in 1000:
		var bytes: PackedByteArray = _running.pipe.get_buffer(4096)
		if bytes.is_empty(): break
		_running.text += bytes.get_string_from_utf8()
	while "\n" in _running.text:
		var row: String = _running.text.get_slice("\n", 0).strip_edges()
		_running.text = _running.text.substr(_running.text.find("\n") + 1)
		if row.begins_with("at "): %Progress.text = "%s %%" % row.substr(3)
		elif not NOISE.any(func(n): return n in row): _log_row(row)
		if ".probe alli' and digital" in row: _running.digital = true
	if alive: return
	if not _running.has("ended"):      # its last words may come a moment later
		_running.ended = true
		return
	if _running.get("digital"):      # ngspice cannot measure all currents then, so once more without
		_running.erase("digital")
		%Log.clear()
		_log(Array(netlist.problems) + ["This circuit has digital parts: only the currents of sources and coils are calculated"])
		_running.left.push_front([_running.label, _running.circuit.replace(".probe alli\n", "")])
		return _next()
	var path: String = _running.folder.path_join("result.bin")
	if FileAccess.file_exists(path):
		var found := SpiceResults.read(path)
		if _running.distortion: found = SpiceResults.distortion(found)
		for p in found: _running.pane.plots.append({ "run": "  ".join([_running.label, p.get("part", "")]).strip_edges(), "plot": _named(p) })
	_next()

## ngspice makes all names small. The sheet has them as they are.
func _named(plot: Dictionary) -> Dictionary:
	var real := {}
	for n in netlist.nets.values(): real[n.to_lower()] = n
	for ref in netlist.items: real[netlist.items[ref].name.to_lower()] = ref
	var out := {}
	for name: String in plot.vectors:
		var inner := name.get_slice("(", 1).trim_suffix(")")
		var new := "%s(%s%s)" % [name.left(1), real[inner.get_slice(":", 0)], ":" + inner.get_slice(":", 1) if ":" in inner else ""] if "(" in name and real.has(inner.get_slice(":", 0)) else name
		if not out.has(new): out[new] = plot.vectors[name]
	plot.vectors = out
	return plot

func stop() -> void:
	if _running and _running.pid: OS.kill(_running.pid)
	_running = {}
	%Run.text = "Run"
	%Progress.text = ""

func _finished(of: PlotPane) -> void:
	set_process(false)
	%Run.text = "Run"
	%Progress.text = ""
	if _tuned_again:      # the slider went on meanwhile
		_tuned_again = false
		return run()
	if of.plots.is_empty(): _log(["No result. See the messages above"])
	if of == pane: return _refresh_plots()
	var other := pane      # another plot was chosen meanwhile
	use(of)
	use(other)

# ---- Tuning ----
const PREFIXES := { "f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3, "k": 1e3, "meg": 1e6, "g": 1e9, "t": 1e12 }

func _on_tuned_part(_text: String) -> void:
	%Tune.set_value_no_signal(0)
	%TuneValue.text = ""

func _on_tune(by: float) -> void:
	var now: Array = project.call()
	var ref: String = %StepPart.text.strip_edges()
	var parts: Dictionary = SpiceNetlist.of(now[0], now[1]).items
	for r in parts: if r.to_lower() == ref.to_lower() and parts[r].kind in ["R", "C", "L", "V", "I"]:
		var usual := in_units(parts[r].what.trim_prefix("DC "))
		if usual == 0: break
		%StepValues.text = with_prefix(usual * pow(10, by))
		%TuneValue.text = %StepValues.text
		if _running: _tuned_again = true
		else: run()
		return
	%TuneValue.text = "no value"

static func in_units(text: String) -> float:
	var found := RegEx.create_from_string("(?i)^([-+]?[\\d.]+(?:e[-+]?\\d+)?)\\s*(meg|[fpnumkgt])?").search(SpiceNetlist.number(text))
	return found.get_string(1).to_float() * PREFIXES.get(found.get_string(2).to_lower(), 1.0) if found else 0.0

static func with_prefix(value: float) -> String:
	for key in ["t", "g", "meg", "k", "", "m", "u", "n", "p", "f"]:
		var unit: float = PREFIXES.get(key, 1.0)
		if absf(value) >= unit * 0.9995: 
			var text := String.num(value / unit, 3 - clampi(int(log(absf(value) / unit * 1.0001) / log(10)) + 1, 0, 3))
			return (text.rstrip("0").trim_suffix(".") if "." in text else text) + key
	return str(value)

func _log(rows: Array) -> void: for r in rows: _log_row(str(r))
func _log_row(row: String) -> void:
	for skip in ["say Note: No compatibility", "say ******", "say ** ", "say Reducing trtol", "say Doing analysis", "say Using ", "say Circuit:", "say No. of Data", "say Supplies reduced", "say Note: can't find init", "say Warning: can't find the init"]: if row.begins_with(skip): return
	if row.trim_prefix("say").strip_edges(): %Log.add_text(row.trim_prefix("say ").trim_prefix("error ") + "\n")

# ---- Signals ----
## Which of the plots there are: time, frequency ...
func axis() -> String: return plots[0].plot.x if plots else ""

func _refresh_plots() -> void:
	var tree: Tree = %Signals
	tree.clear()
	var root := tree.create_item()
	tree.columns = 2 if plots and axis() == "" else 1
	if plots.is_empty(): return _draw_curves()
	var plot: Dictionary = plots[0].plot
	if not shown.has(axis()): shown[axis()] = _first_signals(plot)
	var names := Array(plot.vectors.keys()).filter(func(n): return n != plot.x)
	names.sort_custom(func(a, b): return [["V", "I", "P"].find(a.left(1)), "Net-_" in a or "NC-" in a, a.to_lower()] < [["V", "I", "P"].find(b.left(1)), "Net-_" in b or "NC-" in b, b.to_lower()])
	for name in shown[axis()] + names.filter(func(n): return n not in shown[axis()]):
		if %Filter.text and %Filter.text.to_lower() not in name.to_lower(): continue
		var row := tree.create_item(root)
		row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		row.set_editable(0, plot.x != "")
		row.set_checked(0, name in shown[axis()])
		row.set_text(0, name)
		row.set_metadata(0, name)
		if plot.x == "": row.set_text(1, PlotView.label(plot.vectors[name].real[0], plot.vectors[name].unit))
	_draw_curves()

func _first_signals(plot: Dictionary) -> Array:
	var labelled: Array = plot.vectors.keys().filter(func(n): return n.begins_with("V(") and "Net-_" not in n and "NC-" not in n)
	var own := labelled.filter(func(n): return "." not in n)      # without what is inside of a model
	if own: labelled = own
	var named := labelled.filter(func(n): return n.begins_with("V(/"))      # labels of the drawing before supplies
	if named: labelled = named
	labelled.sort_custom(func(a, b): return ["out" in a.to_lower(), a] > ["out" in b.to_lower(), b])
	return (labelled if labelled else plot.vectors.keys().filter(func(n): return n != plot.x)).slice(0, 2)

func _on_signal_edited() -> void:
	var row: TreeItem = %Signals.get_edited()
	set_shown(row.get_metadata(0), row.is_checked(0))

func set_shown(name: String, on: bool) -> void:
	var list: Array = shown.get_or_add(axis(), [])
	list.erase(name)
	if on: list.append(name)
	_refresh_plots.call_deferred()

## A voltage between two nets or a power, such as V(/a)-V(/b) or V(/out)*I(R1).
func _on_formula(text: String) -> void:
	if text.strip_edges() == "" or plots.is_empty(): return
	var got := SpiceResults.points(plots[0].plot, text.strip_edges())
	if got[1]: return _log([got[1]])
	set_shown(text.strip_edges(), true)
	%Formula.clear()

## The net or the part that was clicked on the schematic.
func probe(items: Array) -> void:
	if not visible or not %Probe.button_pressed or items.size() != 1 or not netlist: return
	var name := ""
	if items[0] is Wire:
		for pin: Pin in items[0].get_parent().get_parent().pins(): if pin.net == items[0].net: name = "V(%s)" % netlist.nets.get(pin.net, "")
	elif items[0] is PartNode:
		if items[0].is_drawn_only() and items[0].pins: name = "V(%s)" % netlist.nets.get(items[0].pins.values()[0].net, "")
		elif netlist.items.has(items[0].package_ref()): name = "I(%s)" % items[0].package_ref()
	if name == "" or plots.is_empty(): return
	if SpiceResults.points(plots[0].plot, name)[1]:
		var many := Array(plots[0].plot.vectors.keys()).filter(func(n): return n.begins_with(name.trim_suffix(")") + ":"))
		if many.is_empty():
			said.emit("There is no result for " + name)
			return
		for n in many: if n not in shown.get(axis(), []): set_shown(n, true)
	elif name not in shown.get(axis(), []): set_shown(name, true)
	said.emit(name)

# ---- Probes on the sheet ----
## Name of the net of a pin, as in the last run. A pin keeps it while the drawing changes.
func net_of(pin: Pin) -> String:
	var name: String = _names.get("%s.%s" % [pin.part().name, pin.name], "")
	return "0" if name.to_lower() == "gnd" else name

## [signal or formula, ""] in the last run. A chip has one current for each pin.
func _found(formula: String) -> Array:
	if plots.is_empty() or formula == "": return []
	var got := SpiceResults.points(plots[0].plot, formula)
	if got[0] != null: return [formula, got[0]]
	if formula.begins_with("I("):
		for n: String in plots[0].plot.vectors: if n.begins_with(formula.trim_suffix(")") + ":"): return [n, plots[0].plot.vectors[n]]
	return []

## What the last run says: one value, or the range over time.
func value_of(formula: String) -> String:
	var got := _found(formula)
	if got.is_empty() or got[1].real.is_empty(): return ""
	var y: PackedFloat64Array = got[1].real.duplicate()
	if got[1].imag: for i in y.size(): y[i] = Vector2(y[i], got[1].imag[i]).length()
	var a := Array(y).min() as float
	var b := Array(y).max() as float
	for v in [a, b]: if is_nan(v): return ""
	if absf(b - a) <= 1e-4 * maxf(absf(a), absf(b)): return PlotView.label(b, got[1].unit)
	return "%s … %s" % [PlotView.label(_short(a, b - a), got[1].unit), PlotView.label(_short(b, b - a), got[1].unit)]

static func _short(v: float, span: float) -> float: return snappedf(v, pow(10, floorf(log(span) / log(10)) - 2))

## Puts the curves of all probes into the plot.
func show_probes(formulas: Array) -> void:
	if plots.is_empty() or axis() == "": return
	for f in formulas:
		var got := _found(f)
		if got and got[0] not in shown.get(axis(), []): set_shown(got[0], true)

func _draw_curves() -> void:
	var view := pane.view
	var out := []
	var units := []
	for name: String in shown.get(axis(), []) if plots and axis() else []:
		for p in plots:
			var got := SpiceResults.points(p.plot, name)
			if got[0] == null: continue
			var v: Dictionary = got[0]
			var x: PackedFloat64Array = p.plot.vectors[p.plot.x].real
			if %Spectrum.button_pressed and p.plot.x == "time" and x.size() > 2:
				var s := SpiceResults.spectrum(x, v.real, v.unit)
				x = s.vectors.frequency.real
				v = s.vectors.y
			var title: String = name + ("  " + p.run if p.run else "")
			var color: Color = _colors.get_or_add(title, PlotView.COLORS[_colors.size() % PlotView.COLORS.size()])
			if v.imag.is_empty(): out.append({ "name": title, "x": x, "y": v.real, "unit": v.unit, "color": color, "side": 0 })
			else:
				var both := bode(v)
				if %Spectrum.button_pressed: both[0] = _floored(both[0])
				out.append({ "name": title, "x": x, "y": both[0], "unit": "dB", "color": color, "side": 0 })
				if %Phase.button_pressed and not %Spectrum.button_pressed: out.append({ "name": title + " phase", "x": x, "y": both[1], "unit": "°", "color": color.lightened(0.45), "side": 1 })
	for c in out: if c.unit not in units: units.append(c.unit)
	for c in out: c.side = mini(units.find(c.unit), 1)
	view.log_x = axis() == "frequency" or %Spectrum.button_pressed and axis() == "time"
	view.x_unit = "Hz" if view.log_x else { "time": "s", "v-sweep": "V", "i-sweep": "A", "temp-sweep": "°C", "res-sweep": "Ohm" }.get(axis(), "")
	view.message = "Choose what to calculate, then Run" if plots.is_empty() else "The working point is in the list" if axis() == "" else "Choose signals in the list"
	var empty := view.curves.is_empty()
	view.curves = out
	var scale_of := [axis(), view.log_x]
	if empty or scale_of != pane.scale_of: view.zoom_to_fit()
	else: view.fit_heights()
	pane.scale_of = scale_of
	%Phase.visible = axis() == "frequency"
	%Spectrum.visible = axis() == "time"
	%Values.show_curves(view)
	_mark()

## Rounding errors far below everything else would only make the plot higher.
static func _floored(sizes: PackedFloat64Array) -> PackedFloat64Array:
	var least := -INF
	for v in sizes: least = maxf(least, v)
	for i in sizes.size(): sizes[i] = maxf(sizes[i], least - 140)
	return sizes

## Size in dB and phase in degrees, without jumps by 360.
static func bode(v: Dictionary) -> Array:
	var size := PackedFloat64Array()
	var phase := PackedFloat64Array()
	size.resize(v.real.size())
	phase.resize(v.real.size())
	var last := 0.0
	for i in size.size():
		var r: float = v.real[i]
		var q: float = v.imag[i]
		size[i] = 10 * log(maxf(r * r + q * q, 1e-40)) / log(10)
		var a := rad_to_deg(atan2(q, r))
		if i: a -= 360 * roundf((a - last) / 360)
		phase[i] = a
		last = a
	return [size, phase]

# ---- Saving ----
func _on_export(path: String) -> void:
	if path.get_extension().to_lower() == "png":
		said.emit("Saved " + path.get_file() if await _picture(path) else "Could not save " + path.get_file())
		return
	if path.get_extension().to_lower() in ["cir", "net", "sp"]: return _write(path, circuit(netlist))
	var curves := pane.view.curves
	if curves.is_empty(): return _log(["There is nothing to save"])
	var out := PackedStringArray([",".join([axis()] + curves.map(func(c): return "\"%s (%s)\"" % [c.name, c.unit]))])
	for i in curves[0].x.size(): out.append(",".join([String.num_scientific(curves[0].x[i])] + curves.map(func(c): return String.num_scientific(c.y[i] if c.x == curves[0].x else PlotView.value_at(c, curves[0].x[i])))))
	_write(path, "\n".join(out) + "\n")

func _picture(path: String) -> bool:
	await RenderingServer.frame_post_draw
	return get_texture().get_image().get_region(Rect2i(%Plots.get_global_rect())).save_png(path) == OK

func _write(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	said.emit("Saved " + path.get_file() if file and file.store_string(text) else "Could not save " + path.get_file())

func _on_save() -> void:
	var now: Array = project.call()
	if now[2] == "": return _log(["Save the project first"])
	var used := pane
	var tabs := []
	for p in panes():
		use(p)
		tabs.append(_tab())
	use(used)
	_write(now[2].get_basename() + ".wbk", JSON.stringify({ "version": 6, "last_sch_text_sim_command": netlist.command, "tabs": tabs,
		"user_defined_signals": shown.get(axis(), []).filter(func(n): return n.count("(") > 1) }, "  ") + "\n")

func _tab() -> Dictionary:
	var more := { "eecas_distortion": { "source": _inputs.source.text, "level": _inputs.level.text } } if %Kind.selected == DISTORTION else {}
	return more.merged({ "analysis": ["TRAN", "AC", "DC", "OP", "NOISE", "DISTO", "TRAN"][%Kind.selected], "commands": [command().get_slice("\n", command().count("\n")), ".kicad adjustpaths", ".save all", ".probe alli"], "showGrid": true, "measurements": [], "dottedSecondary": false,
		"traces": shown.get(axis(), []).filter(func(n): return n.count("(") == 1).map(func(n): return { "signal": n, "trace_type": 257 if n[0] == "V" else 258, "color": "rgb(%d, %d, %d)" % [_colors.get(n, Color.BLACK).r8, _colors.get(n, Color.BLACK).g8, _colors.get(n, Color.BLACK).b8] }) })

func _read_workbook(path: String) -> void:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not data is Dictionary or not data.get("tabs") is Array or data.tabs.is_empty(): return
	for i in data.tabs.size():
		if not data.tabs[i] is Dictionary: continue
		if i: add_plot()
		_read_tab(data.tabs[i], data.get("user_defined_signals", []) if i == 0 else [])
	use(panes()[0])

func _read_tab(tab: Dictionary, own: Array) -> void:
	var commands: Array = tab.get("commands", [])
	for c in commands: if str(c).get_slice(" ", 0).to_lower() in [".tran", ".ac", ".dc", ".op", ".noise", ".disto"]: set_command(str(c))
	if %Kind.selected == DISTORTION and tab.get("eecas_distortion") is Dictionary: for key in ["source", "level"]:
		_inputs[key].text = str(tab.eecas_distortion.get(key, _inputs[key].text))
		_given[DISTORTION][key] = _inputs[key].text
	var on: Array = tab.get("traces", []).filter(func(t): return t is Dictionary and t.has("signal")).map(func(t): return str(t.signal).trim_suffix(" (gain)").trim_suffix(" (phase)"))
	var names := []
	for n in on + own.map(func(n): return str(n)): if n not in names: names.append(n)
	shown[["time", "frequency", "v-sweep", "", "frequency", "frequency", "time"][%Kind.selected]] = names

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

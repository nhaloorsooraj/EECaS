class_name SpiceEditor
extends Window
## Edits what a part does: ngspice text for the SPICE simulation, and a program for the digital one.

enum { SPICE, DIGITAL }

## Lines that one often needs. # is where the pins go.
const SNIPPETS := [["Resistor", "R1 1 2 10k"], ["Capacitor", "C1 1 2 100n"], ["Inductor", "L1 1 2 10u"], ["Diode", "D1 1 2 DX\n.model DX D(IS=1n RS=0.1 BV=100)"],
	["Transistor: collector, base, emitter", "Q1 1 2 3 QX\n.model QX NPN(BF=200)"], ["MOSFET: drain, gate, source", "M1 1 2 3 MX\n.model MX VDMOS(NCHAN VTO=2 KP=10 RD=50m RS=10m)"],
	["Voltage by a formula", "B1 1 2 V=2*V(3,2)"], ["Current by a formula", "B1 1 2 I=V(1,2)/1k"], ["Switch, on above 2.5 V", "S1 1 2 3 0 SX\n.model SX SW(VT=2.5 VH=0.2 RON=0.1 ROFF=100Meg)"],
	["Pulses", "V1 1 2 PULSE(0 5 0 10n 10n 5u 10u)"], ["Delay of 1 us", "R1 1 d 1k\nC1 d 0 1n"]]
const STEPS := "\n.op\n.end\n"

var _part: CustomPart
var _units := []
var _done: Callable
var _texts := ["", ""]
var _shown := SPICE

## `done` gets { spice, program }. `both`: with the program.
func open(caption: String, part: CustomPart, units: Array, done: Callable, both := true, folder := "") -> void:
	title = caption
	_part = part
	_units = units
	_done = done
	_texts = [_of_file(part, folder) if part is KicadPart else SpiceNetlist.text_of(part), part.program]
	%Side.set_tab_hidden(DIGITAL, not both)
	%Side.current_tab = SPICE
	_show(SPICE)
	if _texts[SPICE] == "": _on_make()
	popup_centered_clamped(Vector2i(860, 640), 0.95)
	%Code.grab_focus()

func _show(side: int) -> void:
	_shown = side
	%Code.text = _texts[side]
	%Code.clear_undo_history()
	%Code.syntax_highlighter = [preload("res://spice/highlight_spice.tres"), preload("res://ui/highlight_behaviour.tres")][side]
	%Code.delimiter_comments = PackedStringArray(["*" if side == SPICE else "--"])
	%Snippets.visible = side == SPICE
	%Check.visible = side == SPICE
	%Help.text = ["ngspice text with one .subckt. Its pins are the numbers of the part's pins.", "Lua. The menu Help of the part editor lists all that a program can do."][side]
	%Pins.clear()
	%Pins.add_item("Pins")
	for u: CustomPart in (_units if side == SPICE else [_part]):
		var names := u.pin_names()
		var pins := u.pins.values()
		for i in pins.size(): %Pins.add_item("%s   %s" % [pins[i].number, names[i]])
	%Snippets.clear()
	%Snippets.add_item("Insert")
	for s in SNIPPETS: %Snippets.add_item(s[0])
	_say("")

func _on_side_changed(side: int) -> void:
	_texts[_shown] = %Code.text
	_show(side)

func _say(text: String, good := false) -> void:
	%Problem.text = text
	%Problem.add_theme_color_override("font_color", Color("007000") if good else Color("c00000"))

func _on_pin_chosen(index: int) -> void:
	%Pins.select(0)
	if index == 0: return
	var words: PackedStringArray = %Pins.get_item_text(index).split("   ")
	%Code.insert_text_at_caret(words[0].get_slice(",", 0) if _shown == SPICE else 'pin("%s")' % words[1])
	%Code.grab_focus()

## Goes into the .subckt that the cursor is in, on a line of its own.
func _on_snippet_chosen(index: int) -> void:
	%Snippets.select(0)
	if index == 0: return
	var line: int = %Code.get_caret_line()
	%Code.set_caret_column(%Code.get_line(line).length())
	%Code.insert_text_at_caret(("\n" if %Code.get_line(line).strip_edges() else "") + SNIPPETS[index - 1][1])
	%Code.grab_focus()

## Ctrl+Z brings the old text back.
func _on_make() -> void:
	var made := ModelMaker.of_part(_part, _units)
	var text: String = made.spice if _shown == SPICE else made.program
	if text == "":
		if _shown == DIGITAL: return _say("There is no program for this kind of part. The simulation has a model for it, or it only connects")
		var numbers = _units.map(func(u): return u.pins.values().map(func(p): return p.number.get_slice(",", 0))).reduce(func(a, b): return a + b)
		var plain := RegEx.create_from_string("[^A-Za-z0-9_]").sub(_part.part_name, "_", true)
		text = "* %s\n.subckt %s %s\n\n.ends %s\n" % [_part.part_name, plain, " ".join(numbers), plain]
	%Code.select_all()
	%Code.insert_text_at_caret(text)
	_say("")

func _on_check() -> void:
	var found := check(%Code.text, _units)
	_say(found if found else "✓ ngspice runs it", found == "")

## Runs the part alone, with a resistor at each pin. "" or what ngspice says.
static func check(text: String, units: Array) -> String:
	var head := ModelMaker.head_of(text)
	if head.is_empty(): return "There is no .subckt line"
	var numbers := {}
	for u: PartNode in units: for pin: Pin in u.pins.values():
		numbers[String(pin.name).to_lower()] = true
		for n in pin.number.split(","): numbers[n.strip_edges().to_lower()] = true
	for p: String in head.pins: if not numbers.has(p.to_lower()): return "The part has no pin %s" % p
	if SimulatorWindow.engine() == "": return "ngspice is missing. It belongs into the folder bin/ngspice"
	var circuit := ".title check\n%s\nXcheck %s %s\n" % [text, " ".join(range(head.pins.size()).map(func(i): return "n%d" % i)), head.name]
	for i in head.pins.size(): circuit += "Rcheck%d n%d 0 10k\n" % [i, i]
	var path := OS.get_cache_dir().path_join("eecas-check-%d.cir" % OS.get_process_id())
	var out := path.get_basename() + ".bin"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file: return "Could not write to " + path
	file.store_string(circuit + STEPS)
	file.close()
	var said := []
	OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", path, out], said, true)
	var good := FileAccess.file_exists(out)
	for f in [path, out]: if FileAccess.file_exists(f): DirAccess.remove_absolute(f)
	# From version 42 on, ngspice leaves out a line that it does not understand and calculates the rest.
	if good and not said.any(func(s): return "correct the input file" in s or "ignored!" in s): return ""
	var rows := Array("\n".join(said).split("\n")).map(func(r): return r.replace("stderr ", "").replace("stdout ", "").strip_edges()).filter(func(r): return r and not r.begins_with("Note") and not SimulatorWindow.NOISE.any(func(n): return n in r) and not r.begins_with("at "))
	return "\n".join(rows.slice(0, 5)) if rows else "ngspice does not run it"

func _on_ok() -> void:
	_texts[_shown] = %Code.text
	if _texts[SPICE].strip_edges():
		var head := ModelMaker.head_of(_texts[SPICE])
		if head.is_empty(): return _say("There is no .subckt line in the SPICE text")
	hide()
	_done.call({ "spice": _texts[SPICE].strip_edges() + "\n" if _texts[SPICE].strip_edges() else "", "program": _texts[DIGITAL] })

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

# ---- Symbols of a KiCad project: KiCad wants the text in a file ----
static func _of_file(part: KicadPart, folder: String) -> String:
	var fields := SpiceNetlist.fields_of(part)
	var path := SpiceNetlist.path_of(fields.get("Sim.Library", ""), folder) if fields.get("Sim.Library", "") else ""
	if path == "" or path.get_extension().to_lower() == "ibs": return ""
	var m := RegEx.create_from_string("(?ims)^\\s*\\.subckt\\s+%s\\b.*?^\\s*\\.ends[^\\n]*" % fields.get("Sim.Name", "")).search(SpiceLibrary.text_of(path))
	return m.get_string().strip_edges() + "\n" if m else ""

## Writes the text next to the project, where KiCad finds it too. "" or what went wrong.
static func to_fields(new: Dictionary, part: KicadPart, units: Array, folder: String) -> String:
	var fields := { KicadPart.PROGRAM: new.program }
	if new.spice:
		if folder == "": return "Save the project first: the SPICE text goes into a file next to it"
		var head := ModelMaker.head_of(new.spice)
		var place := "models/%s.lib" % part.package_ref()
		DirAccess.make_dir_recursive_absolute(folder.path_join("models"))
		var file := FileAccess.open(folder.path_join(place), FileAccess.WRITE)
		if not file or not file.store_string(new.spice): return "Could not write " + folder.path_join(place)
		fields.merge({ "Sim.Device": "SUBCKT", "Sim.Library": place, "Sim.Name": head.name, "Sim.Pins": " ".join(head.pins.map(func(p): return "%s=%s" % [p, p])), "Sim.Type": "", "Sim.Params": "" })
	for u: KicadPart in units:
		var props: Dictionary = u.props.duplicate(true)
		for key in fields:
			if key == KicadPart.PROGRAM and u != part: continue
			if fields[key] == "": props.erase(key)
			else: props[key] = { "value": fields[key], "at": Vector2.ZERO, "upright": false, "align": Vector2.ZERO, "hidden": true, "size": 1.27 }
		u.props = props
	return ""

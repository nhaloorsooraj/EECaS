class_name GerberViewer
extends Window
## Looks at the files that go to a board factory: Gerber and drill files, also as a zip.

signal said(text: String)

const ENDINGS := ["zip", "gbrjob"]
const HIGHLIGHTS := [["C", "Part"], ["N", "Net"], ["AperFunction", "Purpose"], ["code", "Aperture"]]
const COMPARED := [Color(1, 0, 0), Color(0, 1, 0.2), Color(0, 0.3, 1)]      ## two layers that are the same show yellow

var _paths := []             # what was opened, for Reload
var own := Callable()        ## gives the files of the board in this project: name -> text

@onready var canvas: GerberCanvas = %Canvas

func _ready() -> void:
	%Ribbon.current = func(b): return [0.0, 1.0, 2.54, 5.0, 10.0].find(canvas.grid) if b == "Grid" else -1
	%OpenDialog.filters = ["*.gbr,*.gb?,*.gt?,*.gko,*.gm?,*.g?,*.g??,*.ger,*.pho,*.art,*.drl,*.xln,*.exc,*.txt,*.zip,*.gbrjob;Gerber, drill, zip", "*;All files"]
	files_dropped.connect(open_files)

func open() -> void:
	popup_centered()
	await get_tree().process_frame
	canvas.zoom_to_fit()

func open_files(paths: Array) -> void:
	var problems := PackedStringArray()
	for path: String in paths:
		if path not in _paths: _paths.append(path)
		problems.append_array(show_all(contents(path)))
	_after(problems)

## name -> text of what is in a file, a zip or a job file.
static func contents(path: String) -> Dictionary:
	match path.get_extension().to_lower():
		"zip":
			var out := {}
			var zip := ZIPReader.new()
			if ProjectFile.unpacked_size(path) > ProjectFile.MOST_UNPACKED or zip.open(path): return {}
			for name in zip.get_files():
				if name.ends_with("/"): continue
				var text := zip.read_file(name).get_string_from_utf8()
				if GerberFile.may_be(text): out[name.get_file()] = text
			return out
		"gbrjob":
			var out := {}
			var job: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
			if job is Dictionary: for f in job.get("FilesAttributes", []):
				var file := path.get_base_dir().path_join(f.get("Path", ""))
				if FileAccess.file_exists(file): out[file.get_file()] = FileAccess.get_file_as_string(file)
			return out
	return { path.get_file(): FileAccess.get_file_as_string(path) } if FileAccess.file_exists(path) else {}

## Says what went wrong.
func show_all(files: Dictionary) -> PackedStringArray:
	var problems := PackedStringArray()
	if files.is_empty(): problems.append("There is no Gerber file in it")
	for name in files:
		var old := canvas.layers.find_custom(func(l): return l.file.title == name)
		if old >= 0: canvas.remove(old)
		var f := GerberFile.read(name, files[name])
		if f.problem: problems.append(f.problem)
		else: canvas.add_file(f)
		if f.warnings: problems.append("%s: not understood: %s" % [name, ", ".join(f.warnings.keys())])
	return problems

func _after(problems: PackedStringArray) -> void:
	canvas.sort()
	canvas.zoom_to_fit()
	_list()
	_fill_highlights()
	_on_picked({}, {})
	%Problem.text = "\n".join(problems)

# ---- The list of layers ----
func _list() -> void:
	var tree: Tree = %Layers
	tree.clear()
	var top := tree.create_item()
	for k in canvas.layers.size():
		var l: Dictionary = canvas.layers[k]
		var item := tree.create_item(top)
		item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		item.set_checked(0, l.on)
		item.set_editable(0, true)
		item.set_custom_bg_color(1, l.color)
		item.set_text(2, l.file.title)
		item.set_tooltip_text(2, "%s\n%s\n%d objects" % [l.file.title, l.file.function().replace(",", ", "), l.file.objects.size()])
		if k == canvas.active: item.select(2)
	for k in 3: tree.set_column_expand(k, k == 2)
	tree.set_column_custom_minimum_width(0, 30)
	tree.set_column_custom_minimum_width(1, 18)

func _on_layer_edited() -> void:
	var item: TreeItem = %Layers.get_edited()
	canvas.layers[item.get_index()].on = item.is_checked(0)
	canvas.refresh()
func _on_layer_selected() -> void:
	canvas.active = %Layers.get_selected().get_index()
	canvas.refresh()
func _on_layer_clicked(_at: Vector2, _button: int) -> void:
	if %Layers.get_selected_column() != 1: return
	%Color.color = canvas.layers[canvas.active].color
	%ColorPopup.popup(Rect2i(get_mouse_position(), Vector2i.ZERO))
func _on_color(c: Color) -> void:
	canvas.layers[canvas.active].color = c
	%Layers.get_root().get_child(canvas.active).set_custom_bg_color(1, c)
	canvas.refresh()
func _on_all(on: bool) -> void:
	for l in canvas.layers: l.on = on
	canvas.refresh()
	_list()
func _on_up(by: int) -> void:
	if canvas.layers: canvas.move(canvas.active, by)
	_list()
func _on_remove() -> void:
	if canvas.layers: canvas.remove(canvas.active)
	_after([])

# ---- What is lit ----
func _fill_highlights() -> void:
	%What.clear()
	for h in HIGHLIGHTS: %What.add_item(h[1])
	_on_what(0)

static func _value(o: Dictionary, key: String) -> String:
	if key == "code": return "D%d" % o.code if o.kind != "region" else ""
	return o.about.get(key, "")

func _on_what(index: int) -> void:
	var values := {}
	for l in canvas.layers: for o in l.file.objects: values[_value(o, HIGHLIGHTS[index][0])] = true
	values.erase("")
	var names := values.keys()
	names.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	%Which.clear()
	%Which.add_item("Nothing" if names else "The files do not say")
	for n in names: %Which.add_item(n)
	_on_which(0)
func _on_which(index: int) -> void:
	var key: String = HIGHLIGHTS[%What.selected][0]
	var name: String = %Which.get_item_text(index)
	canvas.lit = (func(o): return _value(o, key) == name) if index else Callable()
	canvas.queue_redraw_over()

func _on_picked(layer: Dictionary, o: Dictionary) -> void:
	%Facts.text = "Click something to see what it is." if canvas.layers else "Open the files, drop them here, or look at the ones of your board."
	if o.is_empty(): return
	var rows := PackedStringArray([layer.file.title])
	var a: Dictionary = layer.file.apertures.get(o.code, {})
	var what: String = { "flash": "Hole" if layer.file.drill else "Pad", "line": "Slot" if layer.file.drill else "Line", "arc": "Bend", "region": "Area" }[o.kind]
	rows.append(what + ("" if o.dark else ", takes away"))
	if a and o.kind != "region": rows.append("%s%d   %s" % ["T" if layer.file.drill else "D", o.code, a.title])
	for key in [["N", "Net"], ["C", "Part"], ["P", "Pin"], ["AperFunction", "Purpose"]]: if o.about.has(key[0]): rows.append("%s: %s" % [key[1], o.about[key[0]].replace(",", ", ")])
	if o.has("pts"): rows.append("From %s to %s" % [_point(o.pts[0]), _point(o.pts[-1])])
	else: rows.append("At %s" % _point(o.box.get_center()))
	%Facts.text = "\n".join(rows)
static func _point(p: Vector2) -> String: return "%.3f, %.3f" % [p.x, p.y]

func _on_cursor(at: Vector2) -> void: %Where.text = "X %.3f   Y %.3f mm" % [at.x, at.y]

# ---- The strip ----
func _on_ribbon(button: String) -> void:
	match button:
		"Select", "Measure":
			canvas.tool = button
			%Ribbon.tool = button
		"Open": %OpenDialog.popup_centered()
		"Own": _show_own()
		"Reload":
			canvas.clear()
			if _paths: open_files(_paths)
			else: _show_own()
		"Clear":
			canvas.clear()
			_paths.clear()
			_after([])
		"Fit": canvas.zoom_to_fit()
		"Flip": canvas.flipped = not canvas.flipped
		"Compare": _compare()
		"Apertures": _show_apertures()
		"Board": if canvas.layers: %BoardDialog.popup_centered()

func _on_chosen(button: String, index: int) -> void:
	match button:
		"Grid": canvas.grid = [0.0, 1.0, 2.54, 5.0, 10.0][index]
		"Look": match index:
			0: canvas.outlined = not canvas.outlined
			1: canvas.codes = not canvas.codes
			2: canvas.clear_seen = not canvas.clear_seen
			3: canvas.dimmed = not canvas.dimmed
	canvas.queue_redraw()

func _show_own() -> void:
	canvas.clear()
	_paths.clear()
	_after(show_all(own.call()))

## The layers in red, green and blue: where two are the same, one sees yellow.
func _compare() -> void:
	canvas.compared = not canvas.compared
	var k := 0
	for l in canvas.layers:
		l.color = l.file.color()
		if canvas.compared and l.on:
			l.color = COMPARED[k % 3]
			k += 1
	canvas.refresh()
	_list()
	%Problem.text = "Shown layers in red, green and blue. Where red and green are the same, it is yellow." if canvas.compared else ""

func _show_apertures() -> void:
	if canvas.layers.is_empty(): return
	var f: GerberFile = canvas.layers[canvas.active].file
	var tree: Tree = %ApertureList
	tree.clear()
	var top := tree.create_item()
	for k in 4: tree.set_column_title(k, ["Code", "Shape, mm", "Used", "Purpose"][k])
	for code in f.apertures:
		var item := tree.create_item(top)
		var a: Dictionary = f.apertures[code]
		var row := [("T%d" if f.drill else "D%d") % code, a.title, str(a.used), a.about.get("AperFunction", "").replace(",", ", ")]
		for k in 4: item.set_text(k, row[k])
	%Source.text = f.text
	%ApertureDialog.title = f.title
	%ApertureDialog.popup_centered()

func _on_board(path: String) -> void:
	if path.get_extension() != "kicad_pcb": path += ".kicad_pcb"
	var why := GerberBoard.save(path, canvas.layers.filter(func(l): return l.on).map(func(l): return l.file))
	%Problem.text = why if why else "Saved " + path.get_file()
	if why == "": said.emit("Saved " + path.get_file())

func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if canvas.chosen or canvas._ruler or canvas.tool != "Select":
			canvas.cancel()
			_on_ribbon("Select")
		else: hide()

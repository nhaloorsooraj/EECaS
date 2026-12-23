class_name FootprintPage
extends VBoxContainer
## Makes and changes a footprint: in a window of its own, and as a page of the part editor. Pads and drawings lie on a
## PcbCanvas, as on a board.

signal saved(title: String)
signal named(title: String)

const FIELDS := { "pins": "%Pins", "pitch": "%Pitch", "row": "%RowDistance", "width": "%PadWidth", "length": "%PadLength", "hole": "%Hole", "middle": "%Middle" }

var _before := ""            # everything as it was when it was opened
var _f := {}                 # see FootprintFile
var _opened := ""            # the name it had

func new_footprint() -> void: open(FootprintFile.empty())

## A footprint of the library, or as a part of a board has it.
func edit(f: Dictionary) -> void: open(FootprintFile.open(f))

func open_file(path: String) -> void:
	var f := KicadBoard.footprint(FileAccess.get_file_as_string(path))
	if f.is_empty(): %Problem.text = "%s is not a KiCad footprint" % path.get_file()
	else: edit(f)

func _ready() -> void:
	for kind in FootprintFile.KINDS: %Kind.add_item(FootprintFile.KINDS[kind])
	for kind in PackageMaker.KINDS: %Package.add_item(kind)
	_on_package_chosen(0)

func open(f: Dictionary) -> void:
	_f = f
	_opened = f.name
	named.emit("Footprint " + f.name if f.name else "New footprint")
	%FootprintName.text = f.name
	%About.text = f.about
	%Kind.select(FootprintFile.KINDS.keys().find(f.kind))
	%Problem.text = ""
	var board := PcbBoard.new()
	board.pads = f.pads
	board.drawings = f.art
	board.zones = f.keeps
	board.update()
	%Editor.canvas.show_board(board)
	for layer in ["F.Fab", "F.CrtYd", "F.Mask"]: %Editor.canvas.show_layer(layer, layer != "F.Mask")
	await get_tree().process_frame
	%Editor.canvas.zoom_to_fit()
	_before = _state()

func to_text() -> String:
	var board: PcbBoard = %Editor.canvas.board
	_f.merge({ "name": %FootprintName.text.strip_edges(), "about": %About.text.strip_edges(), "kind": FootprintFile.KINDS.keys()[%Kind.selected], "pads": board.pads, "art": board.drawings, "keeps": board.zones }, true)
	for k in _f.keeps: if k.layer & PcbBoard.BOTH == PcbBoard.BOTH: k.layer = PcbLayers.EVERY      # also on inner layers
	for d in _f.art: if d.get("role") == "Value" and d.text in ["", _opened]: d.text = _f.name
	return FootprintFile.text(_f)

## Has something changed since it was opened?
func is_changed() -> bool: return _state() != _before

func _state() -> String:
	var board: PcbBoard = %Editor.canvas.board
	return var_to_str([%FootprintName.text, %About.text, %Kind.selected, board.pads, board.drawings, board.zones])

## Its name, or "" if it cannot be saved: the page says why.
func save() -> String:
	var wanted: String = %FootprintName.text.strip_edges()
	var path := Footprints.folder().path_join(wanted + ".kicad_mod")
	if wanted == "" or not wanted.is_valid_filename(): %Problem.text = "Give it a name"
	elif %Editor.canvas.board.pads.is_empty() and %Editor.canvas.board.drawings.all(func(d): return d.shape == "text"): %Problem.text = "It has no pads and no drawing"
	elif wanted != _opened and FileAccess.file_exists(path): %Problem.text = "There is already a footprint " + wanted
	else:
		DirAccess.make_dir_recursive_absolute(Footprints.folder())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			%Problem.text = "Could not save: " + error_string(FileAccess.get_open_error())
			return ""
		file.store_string(to_text())
		file.close()
		_opened = wanted
		_before = _state()
		%Problem.text = ""
		saved.emit(wanted)
		return wanted
	return ""

func undo() -> void: %Editor.undo()
func redo() -> void: %Editor.redo()

# ---- Pads from the measures of a package ----
## Another number of pins to start with, as the part has them.
func set_pins(count: int) -> void: %Pins.value = count

func _on_package_chosen(_index: int) -> void:
	var start: Dictionary = PackageMaker.KINDS[%Package.text][1]
	for key in FIELDS: if key != "pins" or start.pins == 2 or %Pins.value < 2: get_node(FIELDS[key]).value = start[key]

func _on_make_pads() -> void:
	var v := {}
	for key in FIELDS: v[key] = get_node(FIELDS[key]).value
	%Problem.text = PackageMaker.problem(%Package.text, v)
	if %Problem.text: return
	var made := PackageMaker.make(%Package.text, v)
	var board: PcbBoard = %Editor.canvas.board
	var area := Rect2()
	for d in made.art: for p in d.p: area = area.expand(PcbBoard.vec(p))
	board.pads = made.pads
	var texts := board.drawings.filter(func(d): return d.shape == "text")
	for t in texts:
		if t.get("role") == "Reference": t.p = [[0.0, snappedf(area.position.y - 1, 0.01)]]
		if t.get("role") == "Value": t.p = [[0.0, snappedf(area.end.y + 1, 0.01)]]
	board.drawings = texts + made.art
	board.zones = []
	%Kind.select(0 if v.hole > 0 else 1)
	board.update()
	%Editor.canvas.selection = []
	%Editor.canvas.commit()
	%Editor.canvas.zoom_to_fit()

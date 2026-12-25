extends ConfirmationDialog
## Everything that can be made from a board for others: the factory, a mechanic, another program.

signal saved(path: String)
signal failed(why: String)

## [title, ending, what it is for, does one choose layers]
const FORMATS := [
	["Gerber and drill", "zip", "What every board factory takes. Copper, masks, silkscreen, holes, the netlist for the test, parts list and part positions in one zip.", false],
	[PANEL, "zip", "Several copies of the board in one frame, with tabs that break off. Gerber and drill files, parts list and part positions for all of them in one zip.", false],
	["IPC-2581", "xml", "The whole board in one file, with parts and nets. Newer factories take it in place of Gerber files.", false],
	["ODB++", "zip", "The whole board as an ODB++ job, with parts and nets.", false],
	["Netlist for the board test", "d356", "IPC-D-356A: which pads belong together, so that the factory can test bare boards.", false],
	["Part positions", "csv", "Where each part goes, for the machine that places them.", false],
	["Parts list", "csv", "Which parts to buy, and how many.", false],
	["Interactive parts list", "html", "A web page for soldering by hand. A click on a line shows where its parts go on the board, and you tick what is done. It works without internet.", false],
	["PDF", "pdf", "Layers to print or to look at.", true],
	["SVG", "svg", "Layers as a picture.", true],
	["DXF", "dxf", "Layers for a CAD program, for a case or a front panel.", true],
	["STEP", "step", "The board with its parts as a 3D model for a CAD program. Parts whose model file is not there get a simple body.", false],
	["IGES", "igs", "The same 3D model for older CAD programs that read no STEP. It has the surfaces of all bodies, take STEP where you can.", false],
	["Specctra", "dsn", "For a router program such as FreeRouting. Its result comes back with Auto route, Open a routed session.", false] ]
const PANEL := "Panel of several boards"
const FIRST_LAYERS := ["F.Cu", "F.SilkS", "Edge.Cuts"]

var _board: PcbBoard
var _title := ""
var models := PartModels.new()

func _ready() -> void:
	for f in FORMATS: %Formats.add_item(f[0])
	%Formats.select(0)
	_on_format(0)
	%MakeAll.reparent(get_ok_button().get_parent())      # it is a way to end, next to Save
	_show_kept()
	for box: Range in _panel_boxes(): box.value_changed.connect(func(_v): _show_panel())

func _panel_boxes() -> Array: return %ForPanel.find_children("*", "SpinBox", true, false)

## As in BoardPanel.FIRST: each box has its key.
func _panel_numbers() -> Dictionary:
	var out := { "marks": %Marks.button_pressed }
	for box: Range in _panel_boxes(): out[box.get_meta("key")] = box.value
	return out

func _show_panel(_on := true) -> void:
	if not _board or FORMATS[%Formats.get_selected_items()[0]][0] != PANEL: return
	var panel := BoardPanel.of(_board, _panel_numbers())
	%PanelView.panel = panel
	%PanelSize.text = panel.problem if panel.problem else "%d boards, %.1f × %.1f mm" % [panel.shifts.size(), panel.size.x, panel.size.y]

func open(board: PcbBoard, title: String, ending := "") -> void:
	_board = board
	_title = title
	var was: Array = _layers() if %LayerList.item_count else FIRST_LAYERS
	%LayerList.clear()
	for name in PcbLayers.list(board.copper()).map(PcbLayers.name_of) + PcbLayers.OTHERS.keys():
		var at: int = %LayerList.add_item(PcbLayers.title(PcbLayers.bit(name)) if PcbLayers.bit(name) else PcbLayers.OTHERS[name][0])
		%LayerList.set_item_metadata(at, name)
		if name in was: %LayerList.select(at, false)
	for k in FORMATS.size(): if FORMATS[k][1] == ending:
		%Formats.select(k)
		_on_format(k)
	_show_panel()
	popup_centered()

func _on_format(index: int) -> void:
	%WhatFor.text = FORMATS[index][2]
	%ForLayers.visible = FORMATS[index][3]
	for b in [%Black, %Mirrored, %Apart]: b.visible = FORMATS[index][1] != "dxf"
	%ForPanel.visible = FORMATS[index][0] == PANEL
	_show_panel()

# ---- Outputs that are kept with their settings ----
## What is chosen now: { name, format, layers, black, mirrored, apart }
func chosen() -> Dictionary:
	var f: Array = FORMATS[%Formats.get_selected_items()[0]]
	var out := { "format": f[0], "name": f[0] }
	if f[3]:
		out.merge({ "layers": _layers(), "black": %Black.button_pressed, "mirrored": %Mirrored.button_pressed, "apart": %Apart.button_pressed })
		out.name = "%s of %s" % [f[0], ", ".join(out.layers)]
	if f[0] == PANEL: out.panel = _panel_numbers()
	return out

func choose(output: Dictionary) -> void:
	var k := FORMATS.find_custom(func(f): return f[0] == output.format)
	%Formats.select(k)
	if output.has("panel"):
		for box: Range in _panel_boxes(): box.set_value_no_signal(output.panel[box.get_meta("key")])
		%Marks.set_pressed_no_signal(output.panel.marks)
	_on_format(k)
	if not FORMATS[k][3]: return
	%LayerList.deselect_all()
	for i in %LayerList.item_count: if %LayerList.get_item_metadata(i) in output.layers: %LayerList.select(i, false)
	%Black.button_pressed = output.black
	%Mirrored.button_pressed = output.mirrored
	%Apart.button_pressed = output.apart

static func kept() -> Array: return Settings.value("outputs/kept").duplicate(true)

func _show_kept() -> void:
	%Kept.clear()
	for o in kept(): %Kept.add_item(o.name)
	%Remove.disabled = true
	%MakeAll.disabled = %Kept.item_count == 0

func _on_kept(index: int) -> void:
	choose(kept()[index])
	%KeptName.text = kept()[index].name
	%Remove.disabled = false

func _on_keep() -> void:
	var one := chosen()
	if one.has("layers") and one.layers.is_empty(): return failed.emit("Choose a layer first")
	if %KeptName.text.strip_edges(): one.name = %KeptName.text.strip_edges()
	var all := kept().filter(func(o): return o.name != one.name)
	Settings.set_value("outputs/kept", all + [one])
	%KeptName.clear()
	_show_kept()

func _on_remove() -> void:
	var all := kept()
	all.remove_at(%Kept.get_selected_items()[0])
	Settings.set_value("outputs/kept", all)
	_show_kept()

func _on_make_all() -> void: %Folder.popup_centered()

## Writes all of them into a folder, under the name of the board and their own.
func make_all(folder: String) -> void:
	var before := chosen()
	for o in kept():
		var f: Array = FORMATS[FORMATS.find_custom(func(k): return k[0] == o.format)]
		choose(o)
		var path := folder.path_join(("%s-%s.%s" % [_title, o.name, f[1]]).validate_filename())
		if f[3] and _layers().is_empty() or not _write(make(f[0], path)):
			failed.emit("Could not make " + o.name)
			choose(before)
			return
	choose(before)
	hide()
	saved.emit(folder)

func _write(files: Dictionary) -> bool:
	for to in files:
		var file := FileAccess.open(to, FileAccess.WRITE)
		if files[to].is_empty() or not file or not file.store_buffer(files[to]): return false
	return true

func _layers() -> Array: return Array(%LayerList.get_selected_items()).map(func(i): return %LayerList.get_item_metadata(i))

func _on_confirmed() -> void:
	var f: Array = FORMATS[%Formats.get_selected_items()[0]]
	if f[3] and _layers().is_empty(): return failed.emit("Choose a layer first")
	%SaveAs.filters = ["*.%s;%s" % [f[1], f[0]]]
	%SaveAs.current_file = "%s%s.%s" % [_title, { "Part positions": "-positions", "Parts list": "-bom", "Interactive parts list": "-parts", "ODB++": "-odb", PANEL: "-panel" }.get(f[0], ""), f[1]]
	%SaveAs.popup_centered()

func _on_path(path: String) -> void:
	var f: Array = FORMATS[%Formats.get_selected_items()[0]]
	if path.get_extension().to_lower() != f[1]: path += "." + f[1]
	if _write(make(f[0], path)): saved.emit(path)
	else: failed.emit("Could not save " + path.get_file())

## path -> its bytes
func make(format: String, path: String) -> Dictionary:
	var title := path.get_file().get_basename()
	match format:
		"Gerber and drill": return { path: Gerber.zip(Gerber.files(_board, title)) }
		PANEL:
			var panel := BoardPanel.of(_board, _panel_numbers())
			return { path: PackedByteArray() if panel.problem else Gerber.zip(Gerber.files(_board, title, panel)) }
		"ODB++": return { path: Gerber.zip(OdbFile.files(_board, title)) }
		"IPC-2581": return { path: Ipc2581File.text(_board, title).to_utf8_buffer() }
		"Netlist for the board test": return { path: D356File.text(_board, title).to_ascii_buffer() }
		"Part positions": return { path: Gerber.positions(_board).to_utf8_buffer() }
		"Parts list": return { path: Gerber.parts_list(_board).to_utf8_buffer() }
		"Interactive parts list": return { path: PartsPage.text(_board, title).to_utf8_buffer() }
		"STEP": return { path: StepFile.bytes(_board, title, models) }
		"IGES": return { path: StepFile.iges(_board, title, models) }
		"Specctra": return { path: SpecctraFile.text(_board, title).to_utf8_buffer() }
		"DXF": return { path: DxfFile.text(_board, _layers()).to_utf8_buffer() }
	# The first one in the list lies on top.
	var layers := _layers()
	layers.reverse()
	var pages := []
	if %Apart.button_pressed: for l in layers: pages.push_front(BoardPlot.of(_board, ["Edge.Cuts", l] if l != "Edge.Cuts" else [l], %Black.button_pressed, %Mirrored.button_pressed))
	else: pages = [BoardPlot.of(_board, layers, %Black.button_pressed, %Mirrored.button_pressed)]
	if format == "PDF": return { path: PdfFile.bytes(pages) }
	var out := {}
	for k in pages.size(): out[path if pages.size() == 1 else "%s-%s.svg" % [path.get_basename(), pages[k].title.get_slice(" and ", pages[k].title.count(" and ")).replace(".", "_")]] = SvgFile.text(pages[k]).to_utf8_buffer()
	return out

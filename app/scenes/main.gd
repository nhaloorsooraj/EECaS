extends Control
## Connects the panels. Layout, looks and signal connections are in Main.tscn.
##
## Menu items call the function with the item's name ("Save Circuit" calls save_circuit) here or
## on the drawing that is shown. Shortcuts come from the Input Map action of that name (Project Settings).

const PROJECTS := ["prj", "ply", "sch", "pcb", "tscn", "kicad_sch", "kicad_pcb", "kicad_pro"]

## The interface is not made larger than so that this much of it has room.
const COMFORTABLE := Vector2(1440, 840)
const LEAST := Vector2(1200, 600)      ## below this it gets smaller, but not less than SMALLEST
const SMALLEST := 0.6

## Bytes: larger projects are opened in the background.
@export var slow_from := 3_000_000
## Circuit shown at start.
@export_file("*.tscn") var start_circuit := "res://circuits/blank.tscn"
@export_file("*.tscn") var blank_circuit := "res://circuits/blank.tscn"

var project_path := ""
var _to_fit := {}            # drawings that were not shown yet
var _panels := [true, true]  # code and console, as they were in the playground
var _properties := true      # shown in the playground and the schematic
var unsaved := false:
	set(v):
		unsaved = v
		if not v and is_node_ready(): %Recovery.forget()
		_update_title()
var _after_discard: Callable

@onready var canvas: SchematicCanvas = %Canvas            ## the playground
@onready var schematic: SchematicCanvas = %Schematic
@onready var pcb: PcbEditor = %Pcb
@onready var view: BoardView = %View3D
@onready var editor: Control = canvas                     ## the tab that is shown: canvas, schematic or pcb
@onready var simulator: Simulator = %Simulator

func _ready() -> void:
	get_tree().auto_accept_quit = false
	canvas.twin = schematic
	schematic.twin = canvas
	%PartLibrary.project = func() -> Sheet: return _drawing().sheet
	get_window().size_changed.connect(_fit_window)
	get_window().files_dropped.connect(func(files): _open_file(files[0]))
	Settings.load_keys()
	if not OS.has_feature("movie"): _on_setting("interface/size")
	_on_setting("interface/code_size")
	for menu: PopupMenu in get_tree().get_nodes_in_group("command_menu"): menu.index_pressed.connect(func(i): _on_menu(menu, i))
	for menu: PopupMenu in %MenuBar.get_children():
		%Preferences.commands[menu.name] = range(menu.item_count).filter(func(i): return not menu.is_item_separator(i)).map(func(i): return menu.get_item_text(i))
	%Preferences.commands.Board = Settings.BOARD_KEYS
	_on_setting("keys")
	await get_tree().process_frame      # containers have their final size from here on
	%GerberViewer.own = _board_files
	for c: SchematicCanvas in [canvas, schematic]:
		var probes: Probes = c.get_node("%Probes")
		probes.spice = %Spice.value_of
		probes.net_name = %Spice.net_of
		c.probes_changed.connect(_show_probes)
	%Spice.finished.connect(_show_probes)
	%Spice.project = func(): return [_drawing().sheet, project_path.get_base_dir(), project_path]
	%Oscilloscope.host = simulator.host
	%LogicAnalyser.host = simulator.host
	%Phone.host = simulator.host
	%Recovery.project = _for_recovery
	%RecoverDialog.add_button("Delete the copy", false, "delete")
	var given := Array(OS.get_cmdline_args()).filter(func(a): return a.get_extension().to_lower() in PROJECTS and not a.begins_with("res://") and FileAccess.file_exists(a))
	_show_project(given[0] if given else start_circuit)
	if given and given[0].get_extension().to_lower() == "kicad_pcb": pcb_tab()      # so does the button in KiCad
	%Plugins.start(self, %MenuBar.get_node("Plugins"))
	if get_tree().current_scene != self or OS.has_feature("movie"): return
	if not offer_recovery() and not given and StartPage.is_wanted(): start_page()

## How large the interface can be in a window of this size. `percent` is the wish, 0 leaves it to the screen. A small laptop screen has many dots
## for each inch, but no room to make everything larger.
static func scale_for(window: Vector2, percent: int, dpi: float, least: Vector2) -> float:
	var tight := minf(window.x / least.x, window.y / least.y)
	if percent: return maxf(SMALLEST, minf(percent / 100.0, tight))
	var roomy := minf(window.x / COMFORTABLE.x, window.y / COMFORTABLE.y)
	return maxf(SMALLEST, minf(maxf(1.0, dpi / 96.0), maxf(roomy, minf(1.0, tight))))

func _fit_window() -> void:
	var window := get_window()
	var least: Vector2 = $Layout.get_combined_minimum_size().max(LEAST)
	var now := scale_for(window.size, Settings.value("interface/size"), DisplayServer.screen_get_dpi(window.current_screen), least)
	if not is_equal_approx(window.content_scale_factor, now): window.content_scale_factor = now
	var all := Rect2i(Vector2i.ZERO, Vector2i(window.size / now))
	for w in window.get_embedded_subwindows():
		if w is PopupMenu or all.encloses(Rect2i(w.position, w.size)): continue
		w.size = w.size.min(Vector2i(all.size * 0.95))
		w.move_to_center()

func _on_setting(key: String) -> void:
	match key:
		"interface/size":
			_fit_window()
		"interface/code_size": preload("res://theme/workbench.tres").set_font_size("font_size", "CodeEdit", Settings.value(key))
		"keys":
			for menu: PopupMenu in get_tree().get_nodes_in_group("command_menu"): _show_keys(menu)
			for part: Control in [%Toolbar, %ToolStrip, canvas, schematic, %CodePanel]: Settings.show_in_hints(part.find_children("*", "Button", true, false), false)
			Settings.show_in_hints(pcb.find_children("*", "Button", true, false), true)

## The lines of plugins bring what they call.
func _on_menu(menu: PopupMenu, index: int) -> void:
	var own: Variant = menu.get_item_metadata(index)
	if own is Callable: own.call()
	else: run_command(menu.get_item_text(index))

func _show_keys(menu: PopupMenu) -> void:
	for i in menu.item_count:
		if menu.get_item_metadata(i) is Callable: continue
		var action := _command(menu.get_item_text(i))
		var shortcut: Shortcut = null
		if InputMap.has_action(action) and InputMap.action_get_events(action):
			shortcut = Shortcut.new()
			shortcut.events = InputMap.action_get_events(action)
		menu.set_item_shortcut(i, shortcut)

static func _command(title: String) -> String: return Preferences.action_of(title)

## These belong to a drawing on paper: the playground has none of it.
const ON_PAPER := ["draw_sheet", "place_sheet_pin", "update_sheet_pins", "place_sheet_label", "place_class_label", "add_rule_area"]

func run_command(title: String) -> void:
	var command := _command(title)
	if editor == canvas and command in ON_PAPER: return say("This works in the Schematic tab")
	var target: Object = self if has_method(command) else editor
	if target.has_method(command): target.call(command)
	else: say("This does not work in the %s tab" % %Tabs.get_tab_title(%Tabs.current_tab))

# ---- Preferences and help ----
func preferences() -> void: %Preferences.open(0)
func keyboard_shortcuts() -> void: %Preferences.open(1)
func user_guide() -> void: %Manual.open("res://help/guide", "EECaS User Manual")
func making_parts() -> void: %Manual.open("res://help/making_parts.md", "Making Parts")
func behavior_language() -> void: %Manual.open()
func manage_plugins() -> void: %Plugins.open()
func feedback() -> void: %Feedback.open()
func about_eecas() -> void: %About.popup_centered(Vector2i(560, 430))
func ngspice_manual() -> void: OS.shell_open("https://ngspice.sourceforge.io/docs.html")

func rp2040_reference() -> void: %Manual.open("res://help/rp2040", "RP2040 Emulator Reference")

# ---- File ----
func new_project() -> void: _unless_unsaved(_show_project.bind(blank_circuit))
func open_project() -> void: _unless_unsaved(%OpenDialog.popup_centered)
func quit() -> void: _unless_unsaved(get_tree().quit)
func save_project_as() -> void: %SaveDialog.popup_centered()

func save_project() -> void:
	if project_path and not StartPage.is_example(project_path): _save_to(project_path)      # an example stays as it came
	else: save_project_as()

## Saves the project, or only one drawing if the name ends with .ply, .sch or .pcb.
func _save_to(path: String) -> void:
	if StartPage.is_example(path): return say("The examples stay as they are. Choose another folder")
	if StartPage.is_example(project_path): StartPage.copy_beside(project_path.get_base_dir(), path.get_base_dir())
	editor.cancel()      # a part that is not placed yet does not count
	pcb.follow(schematic.sheet)
	var only: PackedByteArray
	match path.get_extension().to_lower():
		"ply": only = ProjectFile.sheet_bytes(canvas)
		"sch": only = ProjectFile.sheet_bytes(schematic)
		"pcb": only = pcb.to_text().to_utf8_buffer()
		"kicad_sch", "kicad_pcb", "kicad_pro": return _save_for_kicad(path)
		"prj": pass
		_: path += ".prj"
	var failed := OK
	if only:
		var file := FileAccess.open(path, FileAccess.WRITE)
		failed = OK if file and file.store_buffer(only) else ERR_FILE_CANT_WRITE
	else: failed = ProjectFile.save(path, canvas, schematic, pcb.to_text())
	if failed: return say("Could not save: " + error_string(failed))
	if not only:
		project_path = path
		StartPage.remember(path)
		unsaved = false
		_keep_picture()
	say("Saved " + path.get_file())

## The schematic, the board and the settings of a KiCad project belong together and have the same name.
func _save_for_kicad(path: String) -> void:
	var base := path.get_basename()
	var board := pcb.canvas.board
	var trouble := ""
	# A board that was not opened here, could not be read, or was changed in KiCad since, is not written over by saving the schematic.
	var there := base + ".kicad_pcb"
	var strange := FileAccess.file_exists(there) and FileAccess.get_file_as_string(there).replace("\r\n", "\n") != board.source.replace("\r\n", "\n")
	if strange and path != project_path and path.get_extension() == "kicad_pcb": strange = false      # chosen in the dialog, which asked
	if not schematic.sheet.parts().is_empty() or path.get_extension() == "kicad_sch": trouble = KicadSchematic.save(base + ".kicad_sch", schematic.sheet)
	if not trouble and not strange and (board.parts or board.outline or board.drawings or path.get_extension() == "kicad_pcb"): trouble = KicadBoardWriter.save(base + ".kicad_pcb", board)
	if not trouble: trouble = NetClasses.save_to(schematic.sheet, base + ".kicad_pro", board.rules)
	if not trouble and not strange and (board.own_rules or FileAccess.file_exists(base + ".kicad_dru")):
		var file := FileAccess.open(base + ".kicad_dru", FileAccess.WRITE)
		if not file or not file.store_string(board.own_rules): trouble = "%s.kicad_dru cannot be written" % base.get_file()
	if strange and not trouble: trouble = "%s is another board, so ours was not saved. Save under another name" % there.get_file()
	if trouble: return say(trouble)
	project_path = path
	StartPage.remember(path)
	unsaved = false
	_keep_picture()
	say("Saved %s for KiCad. Firmware and the playground are only in a .prj" % base.get_file())

## `original`: the project that `path` is a recovery copy of. False if it was not opened.
func _show_project(path: String, original: Variant = null) -> bool:
	if path.get_extension().to_lower() == "pcb":
		_open_board(path)
		return true
	if %Loading.visible: return false
	var slow := ProjectFile.weight(path) > slow_from
	var project: ProjectFile
	if slow:
		%Loading.start(path.get_file())
		project = await Background.run(self, ProjectFile.read.bind(path))
		await %Loading.step("Making the drawing")
		await project.draw(%Loading.breathe)
	else: project = ProjectFile.open(path)
	if project.problem:
		%Loading.hide()
		say(project.problem)
		return false
	simulator.sheet = null
	%Spice.forget()
	Board.close_all()
	var play := project.playground if project.playground else ProjectFile.empty_sheet(false)
	var picos := play.picos()
	if picos and (play.firmware or play.code): _adopt_old_code(play, picos[0])
	for pico in picos: _start_pico(pico, project.folder)
	if slow:
		await %Loading.step("Drawing the schematic")
		%Editors.hide()      # a half finished drawing is drawn anew all the time
	canvas.show_sheet(play, false)
	schematic.show_sheet(project.schematic if project.schematic else ProjectFile.empty_sheet(true), false)
	# The one that is missing is drawn from the other.
	var both := [canvas.sheet, schematic.sheet]
	if project.playground: both.reverse()
	if slow:
		await %Loading.step("Drawing the playground")
		await CircuitSync.update(both[0], both[1], %Loading.breathe)
	else: CircuitSync.update(both[0], both[1])
	for c: SchematicCanvas in [canvas, schematic]:
		if slow: await %Loading.breathe()
		c.restart_history()
		_to_fit[c] = true
	if slow:
		await %Loading.step("Drawing the board")
		await pcb.show_board(project, schematic.sheet, true)
	else: pcb.show_board(project, schematic.sheet)
	_to_fit[pcb] = true
	picos = canvas.sheet.picos()
	simulator.activate(picos[0].board if picos else null)
	# A copy of a KiCad project has no file of its own yet: Save asks, and does not write over KiCad's files.
	if original != null: path = original if original else blank_circuit
	if original and path.get_extension().to_lower() != "prj":
		%SaveDialog.current_path = path.get_basename() + ".prj"
		path = blank_circuit
	# Circuits that come with the app, and single drawings, are starting points: Save asks where to put the project.
	project_path = path if path.get_extension().to_lower() in ["prj", "kicad_sch", "kicad_pcb", "kicad_pro"] and not path.begins_with("res://") else ""
	if not path.begins_with("res://") and not StartPage.is_example(path): %SaveDialog.current_path = path.get_basename() + ".prj"
	if project_path: StartPage.remember(project_path)
	unsaved = false
	%Editors.show()
	%Loading.hide()
	_fit()
	_keep_picture()
	if project.messages: say("%s%s" % [project.messages[0], " (and %d more)" % (project.messages.size() - 1) if project.messages.size() > 1 else ""])
	return true

## The board or the playground, if it is shown, for the start page. That draws the schematic itself.
func _keep_picture() -> void:
	var path := project_path
	if not path or editor == schematic or StartPage.is_example(path) or DisplayServer.get_name() == "headless": return
	for i in 2: await RenderingServer.frame_post_draw      # the first may still have the last project
	if path == project_path: StartPage.keep_picture(path, picture())

func picture() -> Image:
	var all := get_viewport().get_texture().get_image()
	var scale_now := Vector2(all.get_size()) / get_viewport_rect().size
	var place: Rect2 = (pcb.canvas if _on_board() else editor).get_global_rect()
	return StartPage.fit(all.get_region(Rect2i(place.position * scale_now, place.size * scale_now)))

## A single .pcb goes with the circuit that is open.
func _open_board(path: String) -> void:
	pcb.show_board(ProjectFile.of_board(FileAccess.get_file_as_string(path)), schematic.sheet)
	_to_fit[pcb] = true
	unsaved = true
	pcb_tab()
	_fit()

## A drawing gets its size when its tab is shown for the first time.
func _fit() -> void:
	if _to_fit.erase(editor): editor.zoom_to_fit()

# ---- Drawings and lists for other programs ----
func export_pdf() -> void: _ask_export("pdf", "PDF, all sheets in one file")
func export_svg() -> void: _ask_export("svg", "SVG, a file for each sheet")
func export_netlist() -> void: _ask_export("net", "KiCad netlist")
func board_setup() -> void: pcb.board_setup()
func net_classes() -> void: %NetClasses.open(_drawing())

func _title() -> String: return project_path.get_file().get_basename() if project_path else "Untitled"

func _ask_export(ending: String, what: String) -> void:
	if _on_board() and ending in ["pdf", "svg"]: return pcb.export_files(ending)
	_drawing().cancel()
	%ExportDialog.filters = ["*.%s;%s" % [ending, what]]
	%ExportDialog.current_file = _title() + "." + ending
	%ExportDialog.popup_centered()

func _export(path: String) -> void:
	var ending: String = %ExportDialog.filters[0].get_slice(";", 0).trim_prefix("*.")
	if path.get_extension().to_lower() != ending: path += "." + ending
	var files := {}
	match ending:
		"net":
			pcb.follow(schematic.sheet)
			files[path] = Netlist.text(schematic.sheet, pcb.canvas.board, _title()).to_utf8_buffer()
		"pdf": files[path] = PdfFile.bytes(_drawing().plots())
		"svg":
			var plots := _drawing().plots()
			for i in plots.size(): files[path if i == 0 else "%s-%s.svg" % [path.get_basename(), plots[i].title.validate_filename()]] = SvgFile.text(plots[i]).to_utf8_buffer()
	for to in files:
		var file := FileAccess.open(to, FileAccess.WRITE)
		if not file or not file.store_buffer(files[to]): return say("Could not save " + to.get_file())
	say("Saved %s" % (path.get_file() if files.size() == 1 else "%d files" % files.size()))

## The PDF opens in the program for PDF files, which prints it.
func print_drawing() -> void:
	_drawing().cancel()
	var path := ProjectSettings.globalize_path("user://print.pdf")
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file or not file.store_buffer(PdfFile.bytes(_drawing().plots())): return say("Close the last print first")
	file.close()
	OS.shell_open(path)

# ---- Tabs ----
func playground() -> void: %Tabs.current_tab = 0
func schematic_tab() -> void: %Tabs.current_tab = 1

func pcb_tab() -> void: %Tabs.current_tab = 2
func board_in_3d() -> void: %Tabs.current_tab = 3
func _on_board() -> bool: return editor in [pcb, view]

func _on_tab_changed(tab: int) -> void:
	var names: Array = editor.selected_parts()
	if editor == canvas: _panels = [%CodePanel.visible, %Console.visible]
	editor.hide()
	editor = [canvas, schematic, pcb, view][tab]
	if _on_board(): pcb.follow(schematic.sheet, true)
	if editor == view:
		view.show_board(pcb.canvas.board)
		%Hint.text = "Drag to turn.   Right-drag to move.   Click a part to choose it.   F other side"
		%Cursor.text = ""
	editor.show()
	%Properties.visible = not _on_board() and _properties
	%ToolStrip.visible = not _on_board()
	%Pages.visible = not _on_board()
	%CodePanel.visible = editor == canvas and _panels[0]
	%Console.visible = editor == canvas and _panels[1]
	await get_tree().process_frame      # the containers give it its size
	_fit()
	if not _on_board(): %ToolStrip.tool = editor.tool
	editor.select_parts(names)
	(pcb.canvas if editor == pcb else view.get_node("%Picture") if editor == view else editor).grab_focus()

## Parts are added to the circuit, the board takes them from there.
func place_part(path: String, again := false) -> void:
	if _on_board(): playground()
	editor.place_part(path, again)

func place_parts(paths: Array) -> void:
	if _on_board(): playground()
	editor.place_parts(paths)

## Right click on the sheet: a list at the mouse.
func add_part() -> void:
	if _on_board(): return add_symbol()
	%QuickAdd.open()

func _start_pico(pico: PartNode, folder: String) -> void:
	pico.board_id = 0
	pico.placed()
	pico.board.language = pico.language
	pico.board.code = pico.code.duplicate()
	for of: String in pico.board.languages:      # a file can have anything there
		var lines: Variant = pico.breakpoints.get(of)
		if lines is Array: pico.board.breakpoints[of] = lines.filter(func(l): return l is int and l > 0 and l < 1 << 24)
	var file: String = pico.firmware
	if file.replace("\\", "/").begins_with("//"):      # only opening a project may not call another computer
		return say("%s: programs from the network are not loaded with a project" % pico.name)
	if file and file.is_relative_path():
		file = folder.path_join(file)
		if not FileAccess.file_exists(file): file = Install.root().path_join(pico.firmware)
	if not pico.board.load_firmware(file): say("%s: %s" % [pico.name, pico.board.emu.last_error])

func _adopt_old_code(sheet: Sheet, pico: PartNode) -> void:
	for p in ["firmware", "language", "code"]: pico.set(p, sheet.get(p))
	sheet.firmware = ""
	sheet.code = {}

func _open_file(path: String) -> void:
	if %Loading.visible: return
	if path.get_extension().to_lower() in SymbolLibrary.FILES + ["kicad_mod"]: %PartLibrary.import([path])
	elif path.get_extension().to_lower() in PROJECTS: _unless_unsaved(_show_project.bind(path))
	elif path.get_extension().to_lower() == "kicad_wks":
		drawing_sheet_editor()
		%FrameEditor._on_open(path)
	elif path.get_extension().to_lower() in GerberViewer.ENDINGS or GerberFile.may_be(FileAccess.get_file_as_string(path)):
		gerber_viewer()
		for i in 2: await get_tree().process_frame      # it has its size then
		%GerberViewer.open_files([path])
	else: choose_firmware(path)

func _unless_unsaved(action: Callable) -> void:
	_after_discard = action
	if unsaved: %DiscardDialog.popup_centered()
	else: action.call()

func _on_discard_confirmed() -> void: _after_discard.call()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST: quit()

# ---- After a crash ----
var _offered := {}

## Asks about the newest copy of a project that was not saved when EECaS ended. False if there is none.
func offer_recovery() -> bool:
	var left: Array = %Recovery.left()
	if left.is_empty(): return false
	_offered = left[0]
	var time := Time.get_datetime_string_from_unix_time(_offered.time + Time.get_time_zone_from_system().bias * 60, true).left(16)
	%RecoverDialog.dialog_text = "EECaS did not end properly. There is a copy of a project with changes that were not saved:\n\n%s\nfrom %s%s%s" % [_offered.path if _offered.path else "Untitled", time, "\n\nThe project file itself is as you saved it last." if _offered.path else "", "\n\n%d older copies are offered at the next start." % (left.size() - 1) if left.size() > 1 else ""]
	%RecoverDialog.popup_centered()
	return true

func _on_recover() -> void: _unless_unsaved(_recover)
func _recover() -> void:
	if not await _show_project(_offered.copy, _offered.path): return
	unsaved = true
	if %Recovery.keep(): Recovery.remove(_offered.copy)      # not before there is a new one
	say("Recovered. Save the project to keep it")

func _on_recover_action(action: StringName) -> void:
	if action != "delete": return
	%RecoverDialog.hide()
	Recovery.remove(_offered.copy)
	offer_recovery()

## {} while something is being moved or drawn: that is not a state to come back to.
func _for_recovery() -> Dictionary:
	const MOVING := [SchematicCanvas.Mode.FLOAT, SchematicCanvas.Mode.SLIDE, SchematicCanvas.Mode.END, SchematicCanvas.Mode.HANDLE]
	if %Loading.visible or canvas.mode in MOVING or schematic.mode in MOVING or pcb.canvas._drawn or pcb.canvas._dragging: return {}
	return { "play": canvas, "drawing": schematic, "pcb": pcb.to_text, "path": project_path }

# ---- Simulation ----
func load_firmware() -> void: %FirmwareDialog.popup_centered()
func remove_firmware() -> void: choose_firmware("")
func build_and_run() -> void: %CodePanel.build_and_run()
func build_and_debug() -> void: %CodePanel.build_and_debug()
func toggle_breakpoint() -> void: %CodePanel.toggle_breakpoint()
func debug_continue() -> void: %CodePanel.step(EmuClient.GO)
func step_into() -> void: %CodePanel.step(EmuClient.INTO)
func step_over() -> void: %CodePanel.step(EmuClient.OVER)
func step_out() -> void: %CodePanel.step(EmuClient.OUT)

const UNITS := [1e-6, 1e-3, 1.0]      ## s, in the order of the list beside Step
const SPEEDS := [0.01, 0.1, 0.5, 1.0, 2.0, 5.0, 10.0, 50.0]

func run_or_pause() -> void: _pause(not simulator.paused)
func step_forward() -> void:
	simulator.step(%StepTime.value * UNITS[%StepUnit.selected])
	_pause(true)
func run_faster() -> void: _set_speed(%Speed.selected + 1)
func run_slower() -> void: _set_speed(%Speed.selected - 1)

## Everything starts from the beginning, and runs.
func reset_run() -> void:
	simulator.restart()
	_pause(false)

func _set_speed(index: int) -> void:
	%Speed.selected = clampi(index, 0, SPEEDS.size() - 1)
	simulator.speed = SPEEDS[%Speed.selected]

func _pause(on: bool) -> void:
	simulator.paused = on
	_show_board()
	if not on: %CodePanel.show_running()

func _on_held(board: Board) -> void:
	simulator.activate(board)
	_show_board()
	%CodePanel.show_state()

func _boards() -> Array: return canvas.sheet.picos().map(func(p): return p.board)

func _sim_text() -> String:
	var text := "%s   %.3f s" % ["Paused" if simulator.paused else "Running", simulator.time]
	if not simulator.paused and (simulator.speed > 1 or simulator.reached < 0.5): text += "   %s× real time" % String.num(simulator.reached, 1 if simulator.reached > 0.5 else 5)
	if simulator.active and not simulator.active.is_live(): text += "   %s %s" % [%Boards.text, simulator.active.status()]
	return text

## Loads firmware into the active Pico, or into `board`.
func choose_firmware(path: String, board := simulator.active) -> void:
	if not board: return say("Place a chip that runs a program first")
	if board.load_firmware(path):
		say("Loaded " + path.get_file() if path else "No firmware")
		if path: simulator.paused = false
	else: say("Firmware error: " + board.emu.last_error)
	unsaved = true
	_show_board()

func _on_built(board: Board, elf: String) -> void: choose_firmware(elf, board)

func _on_python_ready(board: Board, code: String) -> void:
	if board.run_python(code): simulator.paused = false
	else: say("firmware/micropython.uf2 is missing")
	_show_board()

func _on_console_typed(bytes: PackedByteArray) -> void:
	if simulator.active: simulator.active.send(bytes)

## Selecting a Pico on the sheet makes it the active one.
func _on_selection_changed(items: Array) -> void:
	var part := canvas.sheet.get_node_or_null("Parts/" + items[0].name) if items.size() == 1 and items[0] is PartNode else null
	if part and "board" in part and part.board: simulator.activate(part.board)
	%Spice.probe(items)
	if editor == canvas:
		%Oscilloscope.probe(items)
		%LogicAnalyser.probe(items)

func _on_board_chosen(index: int) -> void: simulator.activate(canvas.sheet.picos()[index].board)

## Shows the active Pico in the toolbar, the console and the code editor.
func _show_board() -> void:
	var board := simulator.active
	%Firmware.text = board.firmware.get_file() if board and board.firmware else "No firmware"
	%Run.icon = preload("res://icons/play.svg") if simulator.paused else preload("res://icons/pause.svg")
	%Console.show_text(board.console if board else "")
	if %CodePanel.board != board: %CodePanel.show_board(board)

func _list_boards() -> void:
	var names := canvas.sheet.picos().map(func(p): return String(p.name))
	if range(%Boards.item_count).map(%Boards.get_item_text) != names:
		%Boards.clear()
		for n in names: %Boards.add_item(n)
	%Boards.selected = _boards().find(simulator.active)
	%Boards.disabled = names.is_empty()

# ---- View ----
func add_symbol() -> void:
	if _on_board():
		playground()
		for i in 2: await get_tree().process_frame      # the tab takes the focus first
	%ToolStrip.open(%Symbol)

func new_part() -> void: %PartEditor.new_part()
func new_footprint() -> void: %FootprintEditor.new_footprint()
func _on_footprint_saved(title: String) -> void:
	pcb.use_footprint(title)
	say("Saved the footprint " + title)
func part_library() -> void: %PartLibrary.open()
func library_manager() -> void: part_library()

func _on_refs_requested(refs: Array) -> void:
	if _on_board(): schematic_tab()
	_drawing().select_parts(refs)

func _on_footprint_wanted(title: String) -> void:
	pcb_tab()
	if pcb.canvas.selected_parts().is_empty(): return say("Select parts on the board first")
	for r in pcb.canvas.selected_parts(): pcb.canvas.board.set_footprint(r, title)
	pcb.canvas.commit()
	say("The selected parts have the footprint " + title)

func edit_part() -> void:
	var some := _drawing().selection
	var part = some[0] if some.size() == 1 else null
	if part is KicadPart: say("This symbol belongs to the KiCad schematic. Its fields are in Properties")
	elif part is CustomPart: %PartEditor.edit_part(part.scene_file_path)
	else: say("Select a custom part first. The other parts are made in the Godot editor")

func _on_part_saved(path: String, is_new: bool) -> void:
	ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
	%Symbols.reload()
	for c: SchematicCanvas in [canvas, schematic]: c.reload_parts()
	say("Saved to " + path)
	if is_new: place_part(path)

func toggle_code() -> void: %CodePanel.visible = not %CodePanel.visible
func toggle_console() -> void: %Console.visible = not %Console.visible

func toggle_properties() -> void:
	_properties = not _properties
	%Properties.visible = not _on_board() and _properties

# ---- Tools ----
func start_page() -> void: %StartPage.open()
func calculator() -> void: %Calculator.open()
func _show_probes() -> void:
	var probes: Probes = _drawing().get_node("%Probes")
	%Spice.show_probes(_drawing().sheet.probes.map(probes.formula))

func spice_simulation() -> void: %Spice.open()
func simulation_model() -> void: %SpiceModel.open(_drawing(), project_path.get_base_dir())
## Of the part that is selected: its ngspice text, and its program for the digital simulation.
func edit_behavior() -> void:
	if _on_board(): return say("Select a part in the playground or in the schematic")
	var chosen: Array = editor.selected_parts()
	var part := editor.sheet.get_node_or_null("Parts/" + chosen[0]) as CustomPart if chosen.size() == 1 else null
	if not part or part.is_drawn_only(): return say("Select one part first. Boards are programmed in the code panel")
	if part is KicadPart:
		var units: Array = CircuitSync.real_parts(editor.sheet).values().filter(func(p): return p is KicadPart and p.package_ref() == part.package_ref())
		%SpiceEditor.open("Behavior of " + part.package_ref(), part, units, _keep_behavior.bind(part, units), true, project_path.get_base_dir())
	else: %SpiceEditor.open("Behavior of %s, for all of its kind" % part.part_name, part, [part], _keep_behavior.bind(part, [part]))

func _keep_behavior(new: Dictionary, part: CustomPart, units: Array) -> void:
	if part is KicadPart:
		var trouble := SpiceEditor.to_fields(new, part, units, project_path.get_base_dir())
		if trouble: return say(trouble)
		editor.commit()
		return editor.reload_parts()
	var path := part.component()
	var file: CustomPart = load(path).instantiate()
	%Canvas.add_child(file)
	file.hide()
	file.spice = new.spice
	if new.program != file.program:
		file.program = new.program
		file.behaviour = CustomPart.OWN
	var failed := PartFile.write(file, path)
	file.free()
	if failed: return say("Could not save %s: %s" % [path, error_string(failed)])
	_on_part_saved(path, false)

func oscilloscope() -> void: %Oscilloscope.open()
func logic_analyser() -> void: %LogicAnalyser.open()
func phone() -> void: %Phone.open()
func gerber_viewer() -> void: %GerberViewer.open()
func picture_converter() -> void: %PictureConverter.open()
func drawing_sheet_editor() -> void: %FrameEditor.open(schematic.sheet.frame, schematic.sheet)

func _board_files() -> Dictionary:
	pcb.follow(schematic.sheet)
	var all := Gerber.files(pcb.canvas.board, _title())
	for file: String in all.keys(): if file.get_extension() in ["csv", "d356"]: all.erase(file)      # nothing to see in them
	return all

func _on_frame_accepted(text: String) -> void:
	for c: SchematicCanvas in [canvas, schematic]:
		c.cancel()
		c.sheet.frame = text
		c.commit()
	unsaved = true
	schematic_tab()
	say("The sheets have this frame now")

func _on_symbol_made(path: String) -> void: %PartLibrary.import([path])

func _on_art_made(areas: Array, layer: String) -> void:
	pcb_tab()
	await get_tree().process_frame
	pcb.canvas.add_picture(areas, layer)

func _on_reference_made(image: Image, wide: float, layer: String) -> void:
	pcb_tab()
	await get_tree().process_frame
	pcb.canvas.add_reference(image, wide, layer)

func _on_frame_made(item: Array) -> void:
	if not %FrameEditor.visible: await %FrameEditor.open(schematic.sheet.frame, schematic.sheet)
	%FrameEditor.canvas.add(item, %FrameEditor.canvas.paper / 2)

# ---- Inspect ----
## The drawing that is shown, or the schematic from the PCB tab.
func _drawing() -> SchematicCanvas: return schematic if _on_board() else editor

func electrical_check() -> void:
	_drawing().cancel()
	%Report.show_check(ElectricalCheck.run(_drawing().sheet))

func parts_list() -> void:
	_drawing().cancel()
	pcb.follow(schematic.sheet)
	%Report.show_parts(PartsList.make(schematic.sheet, pcb.canvas.board))

func find_and_replace() -> void: %Find.open(_drawing())
func edit_fields() -> void:
	_drawing().cancel()
	%FieldTable.open(_drawing())

func number_parts() -> void: %Number.open(not _drawing().selected_parts().is_empty())

func _on_numbering_chosen(by_column: bool, step: int, only_selected: bool) -> void:
	var drawing := _drawing()
	var names := drawing.selected_parts() if only_selected else []
	drawing.cancel()
	var plan := Numbering.plan(drawing.sheet, by_column, step, names)
	say("%d parts have a new number" % plan.size() if drawing.rename_parts(plan) else "The parts are in order already")

func _on_parts_renamed(names: Dictionary) -> void: pcb.rename_parts(names)
func _on_reference_typed(names: Dictionary) -> void: _drawing().rename_parts(names)

func page_settings() -> void:
	if _on_board():
		pcb.canvas.frame = schematic.sheet.frame
		return %Page.open_board(pcb.canvas)
	schematic_tab()
	schematic.cancel()
	%Page.open(schematic)

func _on_report_picked(parts: Array, at: Variant) -> void:
	if _on_board() and at != null: schematic_tab()
	editor.select_parts(parts)
	if at != null: _drawing().show_point(at)

# ---- Ribbon ----
## The choices are the names of commands.
func _on_strip(button: String) -> void:
	if button in ["Select", "Lasso"]: _drawing().lasso = button == "Lasso"

func _on_chosen(button: String, index: int) -> void: run_command(%ToolStrip.get_node("%" + button).choices[index])
func _on_tool_changed(tool: String) -> void: %ToolStrip.tool = tool

func say(message: String) -> void:
	%Message.text = message
	%MessageTimer.start()

func _on_edited() -> void:
	unsaved = true
	%Find._on_drawing_changed()

func _on_part_changed() -> void: editor.commit()

func _update_title() -> void:
	pcb.project = _title()
	view.folder = project_path.get_base_dir()
	pcb.folder = view.folder
	%CircuitName.text = (project_path.get_file().get_basename() if project_path else "Untitled") + ("  •" if unsaved else "")
	get_window().title = "%s — EECaS" % %CircuitName.text

func _process(_dt: float) -> void:
	simulator.sheet = canvas.sheet
	%Oscilloscope.sheet = canvas.sheet
	%LogicAnalyser.sheet = canvas.sheet
	%Phone.sheet = canvas.sheet
	if not canvas.sheet: return
	if not _on_board(): %Pages.follow(editor)
	_list_boards()
	%Status.text = _sim_text()
	var shorts := canvas.sheet.short_count
	%Shorts.visible = shorts > 0
	%Shorts.text = "Short circuit on %d net%s" % [shorts, "" if shorts == 1 else "s"]

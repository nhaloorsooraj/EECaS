extends AcceptDialog
## The library manager: every part and footprint there is, from all sources. Find it, look at it, place it.

signal place_requested(paths: Array)                     ## component scenes, to be placed one after the other
signal new_requested
signal edit_requested(path: String, step: int)
signal copy_requested(path: String)
signal symbol_edit_requested(symbol: Dictionary, step: int)
signal symbol_picked(symbol: Dictionary)                 ## after pick()
signal parts_changed
signal part_changed(path: String)                        ## one part that may be on the sheets
signal refs_requested(refs: Array)                       ## show these on the sheet
signal new_footprint_requested
signal footprint_edit_requested(footprint: Dictionary)
signal footprint_use_requested(title: String)            ## for the parts that are selected on the board
signal footprint_picked(title: String)                   ## after pick_footprint()

enum Use { PLACE, SYMBOL, FOOTPRINT }
enum More { COPY, SHOW, EXPORT, FOLDER, REMOVE }

const MOST := 500                 ## rows in the list; search narrows it down
const OWN := PartCatalog.OWN
const FAVOURITES := "Favorites"
const RECENT := "Placed last"
const PROJECT := "In this project"
const FOOTPRINTS := "Footprints"
const OWN_FOOTPRINTS := "Footprints/Your footprints"
const STANDARD := "Footprints/Standard"
const COLLECTION := "KiCad libraries"
const READ_FOR := 12              ## ms in each frame for libraries that were not read yet
const COLUMNS := ["Name", "Description", "Group", "Simulation"]

var project := Callable()         ## gives the sheet that is open

var _use := Use.PLACE
var _sorted := -1                 # column, or -1 for the best match first
var _down := false
var _shown := ""                  # key of the part in the preview
var _marked := {}                 # key -> entry: what OK places
var _reading := true               # there are libraries that were not read yet
var _said := ""                   # what an import did: shown again after the reading
var _import: KicadImport          # that runs in a thread
var _thread: Thread

func _ready() -> void:
	get_ok_button().text = "Close"
	for column in 4:
		%Parts.set_column_title(column, COLUMNS[column])
		%Parts.set_column_title_alignment(column, HORIZONTAL_ALIGNMENT_LEFT)
		%Parts.set_column_expand_ratio(column, [4, 6, 3, 2][column])
		%Parts.set_column_clip_content(column, true)
	%More.get_popup().id_pressed.connect(_on_more)
	%Import.get_popup().id_pressed.connect(_on_import_chosen)

func open() -> void: _open(Use.PLACE)
## Opens the manager to choose one symbol, for the part editor.
func pick() -> void: _open(Use.SYMBOL)
func pick_footprint() -> void: _open(Use.FOOTPRINT)

func _open(use: Use) -> void:
	_use = use
	title = ["Library Manager", "Choose a symbol", "Choose a footprint"][use]
	%Create.visible = use == Use.PLACE
	_marked = {}
	_reading = true
	if not visible: popup_centered_clamped(Vector2i(1240, 760), 0.95)
	_list_libraries(FOOTPRINTS if use == Use.FOOTPRINT else "")
	%Search.grab_focus()
	%Search.select_all()

# ---- Groups ----
static func files() -> Array: return PartCatalog.files()

func _list_libraries(chosen := "") -> void:
	var before: String = chosen if chosen else _chosen_library()
	%Libraries.clear()
	var root: TreeItem = %Libraries.create_item()
	if _use != Use.FOOTPRINT:
		_add_group(root, "Everything", "")
		if _use == Use.PLACE: _add_group(root, PROJECT, PROJECT)
		_add_group(root, FAVOURITES, FAVOURITES)
		_add_group(root, RECENT, RECENT)
		for source in [[OWN, PartCatalog.own()], [ModelLibrary.NAME, PartCatalog.models()]]:
			var top := _add_group(root, source[0], source[0])
			var groups := {}
			for e in source[1]: groups[e.group] = true
			var names := groups.keys()
			names.sort()
			for g in names: _add_group(top, g, source[0] + "/" + g)
			top.collapsed = true
		for large in [false, true]:
			var some := files().filter(func(f): return ("/" in f) == large)
			if some.is_empty(): continue
			var top := _add_group(root, COLLECTION if large else "Imported libraries", COLLECTION if large else "")
			top.set_selectable(0, large)
			for f: String in some: _add_group(top, f.get_file().get_basename().replace("_", " "), f)
			top.collapsed = large
	if _use != Use.SYMBOL:
		var top := _add_group(root, FOOTPRINTS, FOOTPRINTS)
		_add_group(top, "Your footprints", OWN_FOOTPRINTS)
		_add_group(top, "Standard", STANDARD)
		for library: String in Footprints.libraries(): if library: _add_group(top, library.replace("_", " "), FOOTPRINTS + "/" + library)
		top.collapsed = _use != Use.FOOTPRINT
	var item := _group_item(root, before)
	if not item: item = root.get_first_child()
	if item.get_parent() != root: item.get_parent().collapsed = false
	item.select(0)
	%Libraries.scroll_to_item(item)
	_list_parts()

func _add_group(top: TreeItem, text: String, key: String) -> TreeItem:
	var item: TreeItem = %Libraries.create_item(top)
	item.set_text(0, text)
	item.set_metadata(0, key)
	return item

func _group_item(top: TreeItem, key: String) -> TreeItem:
	for item in top.get_children():
		if item.get_metadata(0) == key and item.is_selectable(0): return item
		var deeper := _group_item(item, key)
		if deeper: return deeper
	return null

func _chosen_library() -> String:
	var item: TreeItem = %Libraries.get_selected()
	return item.get_metadata(0) if item else ""

func _on_group_selected() -> void:
	_sorted = -1
	_list_parts()

# ---- The list ----
func _parts() -> Array:
	var from := _chosen_library()
	var all: Array
	if from.begins_with(FOOTPRINTS): all = _footprints(from)
	elif from == "": all = PartCatalog.all()
	elif from == PROJECT: all = PartCatalog.on_sheet(project.call()) if project.is_valid() else []
	elif from == FAVOURITES: all = PartCatalog.favourites()
	elif from == RECENT: all = PartCatalog.recent()
	elif from in files(): all = PartCatalog.of_file(from)
	elif from == COLLECTION:      # on lines of its own: an else after "for: if" on one line would belong to that if
		var unread := PartCatalog.unread()
		for f in files(): if "/" in f and f not in unread: all += PartCatalog.of_file(f)
	else:
		all = PartCatalog.own() if from.begins_with(OWN) else PartCatalog.models()
		if "/" in from: all = all.filter(func(e): return e.group == from.get_slice("/", 1))
	if %Filter.selected > 0 and not from.begins_with(FOOTPRINTS): all = all.filter(func(e): return ["", PartCatalog.DIGITAL, PartCatalog.SPICE][%Filter.selected] in e.state)
	var found := PartCatalog.find(%Search.text, all)
	if _sorted >= 0:
		found = found.duplicate()
		var key: String = ["name", "about", "group", "state"][_sorted]
		found.sort_custom(func(a, b): return a[key].naturalnocasecmp_to(b[key]) * (-1 if _down else 1) < 0)
	return found

static func _footprints(from: String) -> Array:
	var out := []
	for list in [[Footprints.own(), "Your footprints", OWN_FOOTPRINTS], [Footprints.standard(), "Standard", STANDARD]]:
		if from not in [FOOTPRINTS, list[2]]: continue
		for n in list[0]: out.append(PartCatalog._entry("footprint:" + n, n, "", "", list[1], ""))
	var large := Footprints.libraries()
	for library: String in large: if from in [FOOTPRINTS, FOOTPRINTS + "/" + library]:
		for n in large[library]: out.append(PartCatalog._entry("footprint:" + n, n, "", "", library, ""))
	for e in out: e.footprint = e.name
	return out

func _list_parts() -> void:
	%SearchTimer.stop()
	var before: String = _part().get("key", "")
	%Parts.clear()
	var root: TreeItem = %Parts.create_item()
	var parts := _parts()
	var chosen: TreeItem = null
	for p in parts.slice(0, MOST):
		var item: TreeItem = %Parts.create_item(root)
		for column in 4:
			if column == 0 and _use == Use.PLACE and not p.has("footprint"):
				item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
				item.set_editable(0, true)
				item.set_checked(0, _marked.has(p.key))
			item.set_text(column, [p.name, p.about, p.group, p.state][column])
			if column: item.set_custom_color(column, Color("505050"))
		item.set_tooltip_text(1, p.about)
		if STATE_COLORS.has(p.state): item.set_custom_color(3, STATE_COLORS[p.state])
		item.set_metadata(0, p)
		if p.key == before and %Search.text == "": chosen = item
	%Status.text = "%d %s" % [parts.size(), "found" if %Search.text else "parts" if not _chosen_library().begins_with(FOOTPRINTS) else "footprints"] if parts.size() <= MOST else "The first %d of %d. Search to narrow it down." % [MOST, parts.size()]
	if not chosen: chosen = root.get_first_child()
	if chosen:
		chosen.select(0)
		%Parts.scroll_to_item(chosen)
	_show_part()

func _on_title_clicked(column: int, button: int) -> void:
	if button != MOUSE_BUTTON_LEFT: return
	_down = _sorted == column and not _down
	_sorted = column
	_list_parts()

## Libraries that were not read yet, some in each frame, so that the window stays usable.
func _process(_dt: float) -> void:
	if _import: return _follow_import()
	if not visible or _use == Use.FOOTPRINT: return
	if not _reading: return
	var left := PartCatalog.read_some(READ_FOR)
	_reading = left > 0
	%Status.text = "Reading the libraries, %d to go" % left
	if _reading: return
	_list_parts()
	if _said: %Status.text = _said
	_said = ""

func _part() -> Dictionary:
	var item: TreeItem = %Parts.get_next_selected(null)
	return item.get_metadata(0) if item else {}

## All rows that are marked.
func _chosen() -> Array:
	var out := []
	var item: TreeItem = %Parts.get_next_selected(null)
	while item:
		out.append(item.get_metadata(0))
		item = %Parts.get_next_selected(item)
	return out

# ---- The part that is chosen ----
func _symbol() -> Dictionary: return PartCatalog.symbol(_part(), %Preview/Holder)
func _build(symbol: Dictionary) -> CustomPart: return PartCatalog.build(symbol, %Preview/Holder)

func _show_part() -> void:
	var p := _part()
	var is_footprint := p.has("footprint")
	var editable: bool = not p.is_empty() and (is_footprint or p.has("file") or p.get("custom", false))
	%Place.visible = _use == Use.PLACE and not is_footprint
	%Place.disabled = p.is_empty() and _marked.is_empty()
	%Place.text = "Place on the sheet" if _marked.is_empty() else "OK, place %d part%s" % [_marked.size(), "" if _marked.size() == 1 else "s"]
	%Marked.visible = %Place.visible and not _marked.is_empty()
	%MarkedNames.text = ", ".join(_marked.values().map(func(e): return e.name))
	%MarkedNames.tooltip_text = %MarkedNames.text
	%Use.visible = _use != Use.PLACE or is_footprint
	%Use.disabled = p.is_empty()
	%Use.text = "Use this symbol" if _use == Use.SYMBOL else "Use this footprint" if _use == Use.FOOTPRINT else "Use for the selected parts"
	%Edit.disabled = not editable
	%Behavior.visible = not is_footprint
	%Behavior.disabled = not editable
	%Behavior.tooltip_text = "Edit its behavior" if p.get("state") in STATE_COLORS else "Add behavior: what it does in the simulation"
	%Actions.visible = _use == Use.PLACE
	%Star.visible = not p.is_empty() and not is_footprint
	%Star.icon = STARS[int(not p.is_empty() and PartCatalog.is_favourite(p))]
	var menu: PopupMenu = %More.get_popup()
	menu.set_item_disabled(More.COPY, not p.has("path"))
	menu.set_item_disabled(More.SHOW, not p.has("refs"))
	menu.set_item_disabled(More.EXPORT, p.is_empty() or is_footprint)
	menu.set_item_disabled(More.REMOVE, _to_remove() == "")
	menu.set_item_text(More.REMOVE, "Remove this footprint" if is_footprint else "Remove the library %s" % _chosen_library().get_basename() if _chosen_library() in files() else "Remove this part")
	%PartTitle.text = p.get("name", "Nothing found")
	%About.text = p.get("about", "")
	%About.visible = %About.text != ""
	%Preview.visible = not p.is_empty() and not is_footprint
	%FootprintRow.visible = %Preview.visible
	%Look.visible = not p.is_empty()
	%Facts.text = ""
	if p.is_empty(): return
	if is_footprint:
		%Look.show_named(p.name)
		var there := {}
		for pad in %Look.footprint.get("pads", []): if str(pad.number): there[str(pad.number)] = true
		%Facts.text = "%d pads" % there.size()
		return
	if p.key != _shown: %Preview.fit.call_deferred()
	_shown = p.key
	var part := PartCatalog.show(p, %Preview/Holder)
	part.get_node("Reference").hide()
	%Preview.show_part(part)
	var custom := part as CustomPart
	%Facts.text = "%d pins   ·   %s" % [part.pins.size(), STATES[p.state]]
	if p.has("refs"): %Facts.text += "\nUsed by " + ", ".join(p.refs)
	%Datasheet.visible = custom != null and custom.datasheet.begins_with("http")
	if %Datasheet.visible: %Datasheet.uri = custom.datasheet
	_list_footprints(part)

const STATE_COLORS := { PartCatalog.DIGITAL: Color("007000"), PartCatalog.SPICE: Color("0055a5"), PartCatalog.BOTH: Color("006a6a"), PartCatalog.BASIC: Color("8a5a00") }
const STATES := { PartCatalog.DIGITAL: "runs in the digital simulation, SPICE has no model for it", PartCatalog.SPICE: "only SPICE calculates it, the digital simulation has no model for it", PartCatalog.BOTH: "runs in the digital simulation and in SPICE",
	PartCatalog.BASIC: "a basic model: it only loads its supply and pins. What it does is yours to write", PartCatalog.WIRING: "connects, but does nothing", PartCatalog.SYMBOL: "has no behavior yet: it can be placed and wired, and you can add what it does" }
const STARS := [preload("res://icons/star.svg"), preload("res://icons/star_on.svg")]

func _on_star() -> void:
	var p := _part()
	PartCatalog.set_favourite(p, not PartCatalog.is_favourite(p))
	parts_changed.emit()
	if _chosen_library() == FAVOURITES: _list_parts()
	else: _show_part()

func _list_footprints(part: PartNode) -> void:
	%Footprint.clear()
	var names := Footprints.choices(part.component(), part.pins.size())
	var asked: String = part.footprint if part is CustomPart else ""
	var own := Footprints.for_kicad(asked, part.pins.size())
	if own:
		var at := names.find(own)
		if at >= 0: names.remove_at(at)
		names.insert(0, own)
	for n in names: %Footprint.add_item(n)
	%Footprint.disabled = not part is CustomPart or _part().has("made")
	%Footprint.tooltip_text = "%s is not in the library. This one fits the number of pins" % asked if asked and not own else "What the part gets on the board"
	%Look.show_named(names[0])

## The choice stays with the part. A library symbol keeps it when it is placed.
func _on_footprint_chosen(index: int) -> void:
	var name: String = %Footprint.get_item_text(index)
	%Look.show_named(name)
	var p := _part()
	if not p.get("custom", false): return
	%Preview.part.footprint = name
	PartFile.write(%Preview.part, p.path)
	part_changed.emit(p.path)

# ---- Buttons ----
## Places what is marked, or else the part that is shown.
func _on_place() -> void:
	var shown := _part()
	if _marked.is_empty() and shown.has("footprint"): return _on_use()
	var wanted: Array = _marked.values() if _marked else [shown] if shown else []
	var paths := []
	for p: Dictionary in wanted:
		if p.has("made") and ModelLibrary.find(p.name) == "" and p.made[1].is_empty(): continue
		var path := PartCatalog.take(p, %Preview/Holder, %Footprint.get_item_text(%Footprint.selected) if p.key == shown.get("key") and %Footprint.selected > 0 else "")
		if path == "":
			%Status.text = "Could not save " + PartFile.file_for(p.name)
			return
		paths.append(path)
	if paths.is_empty(): return
	if wanted.any(func(p): return not p.has("path")): parts_changed.emit()
	hide()
	place_requested.emit(paths)

## A click on a check mark. The marks stay while one searches for the next part.
func _on_marked() -> void:
	var item: TreeItem = %Parts.get_edited()
	var p: Dictionary = item.get_metadata(0)
	if item.is_checked(0): _marked[p.key] = p
	else: _marked.erase(p.key)
	_show_part()

func _on_unmark() -> void:
	_marked = {}
	_list_parts()

func _on_edit(step: int) -> void:
	var p := _part()
	if p.is_empty(): return
	hide()
	if p.has("footprint"): footprint_edit_requested.emit(Footprints.make(p.name).merged({ "name": p.name }, true))
	elif p.has("path"): edit_requested.emit(p.path, step)
	else: symbol_edit_requested.emit(_symbol(), step)

func _on_use() -> void:
	var p := _part()
	if p.is_empty(): return
	hide()
	if _use == Use.SYMBOL: symbol_picked.emit(_symbol())
	else: (footprint_picked if _use == Use.FOOTPRINT else footprint_use_requested).emit(p.name)

func _on_part_activated() -> void:
	if _use == Use.PLACE: _on_place()
	else: _on_use()

func _on_new() -> void:
	hide()
	if _chosen_library().begins_with(FOOTPRINTS): new_footprint_requested.emit()
	else: new_requested.emit()

func _on_list_clicked(_at: Vector2, button: int) -> void:
	if button == MOUSE_BUTTON_RIGHT and _use == Use.PLACE: %More.get_popup().popup(Rect2i(Vector2i(%Parts.get_screen_transform() * %Parts.get_local_mouse_position()), Vector2i.ZERO))

func _on_more(id: int) -> void:
	match id:
		More.COPY:
			hide()
			if _part().custom: copy_requested.emit(_part().path)
			else: symbol_edit_requested.emit(_symbol(), 0)
		More.SHOW:
			hide()
			refs_requested.emit(_part().refs)
		More.EXPORT:
			%ExportDialog.current_file = _part().name.validate_filename() + ".kicad_sym" if _chosen().size() < 2 else "parts.kicad_sym"
			%ExportDialog.popup_centered()
		More.FOLDER:
			var place := Footprints.folder() if _part().has("footprint") else SymbolLibrary.folder() if _part().has("file") else PartFile.folder()
			OS.shell_open(ProjectSettings.globalize_path(place))
		More.REMOVE:
			%RemoveDialog.dialog_text = "Move %s to the recycle bin?" % _to_remove().get_file()
			%RemoveDialog.popup_centered()

func _on_export(path: String) -> void:
	var list := _chosen()
	if list.is_empty(): list = [_part()]
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file and file.store_string(PartCatalog.to_kicad(list, %Preview/Holder)): %Status.text = "Saved %d parts to %s" % [list.size(), path.get_file()]
	else: %Status.text = "Could not save " + path.get_file()

## The file that Remove would take away, or "".
func _to_remove() -> String:
	var p := _part()
	if p.has("footprint"): return Footprints.folder().path_join(p.name + ".kicad_mod") if p.group == "Your footprints" else ""
	if p.get("custom", false): return p.path
	return SymbolLibrary.folder().path_join(_chosen_library()) if _chosen_library() in files() else ""

func _on_remove_confirmed() -> void:
	var failed := OS.move_to_trash(ProjectSettings.globalize_path(_to_remove()))
	_list_libraries()
	if failed: %Status.text = "Could not remove it: " + error_string(failed)
	parts_changed.emit()

func _on_search_changed(_text: String) -> void: %SearchTimer.start()

## The arrow keys go to the list while one types, and Enter places.
func _on_search_key(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.keycode not in [KEY_UP, KEY_DOWN]: return
	var item: TreeItem = %Parts.get_next_selected(null)
	if not item: return
	var next := item.get_next() if event.keycode == KEY_DOWN else item.get_prev()
	if next:
		%Parts.deselect_all()
		next.select(0)
		%Parts.scroll_to_item(next)
	%Search.accept_event()

func _on_search_submitted(_text: String) -> void:
	if not %SearchTimer.is_stopped(): _list_parts()
	_on_part_activated()

# ---- Import ----
func _on_import_chosen(id: int) -> void:
	if id == 1: return %FolderDialog.popup_centered()
	# Starts in the libraries of an installed KiCad.
	for root in ["C:/Program Files/KiCad", OS.get_environment("LOCALAPPDATA").path_join("Programs/KiCad"), "/usr"]:
		var versions := DirAccess.get_directories_at(root) if DirAccess.dir_exists_absolute(root) else PackedStringArray()
		var place: String = "/usr/share/kicad/symbols" if root == "/usr" else root.path_join(versions[-1]).path_join("share/kicad/symbols") if versions else ""
		if %ImportDialog.current_dir == "" and DirAccess.dir_exists_absolute(place): %ImportDialog.current_dir = place
	%ImportDialog.popup_centered()

## Everything in a folder, and in the .pretty folders inside it.
func _on_folder_chosen(folder: String) -> void:
	var work := KicadImport.work_in(folder)
	if work.is_empty():
		%Status.text = "There are no libraries in " + folder.get_file()
		return
	_keep_from_godot()
	ModelLibrary.all()      # it has to be asked for outside of a thread once
	_import = KicadImport.new()
	_thread = Thread.new()
	_thread.start(_import.run.bind(work))
	%Progress.start("Importing", "What came so far stays")

func _follow_import() -> void:
	%Progress.step("Importing: %d libraries, %d footprints" % [_import.symbols, _import.footprints], _import.done, _import.all)
	if _thread.is_alive(): return
	_thread.wait_to_finish()
	var done := _import
	_import = null
	%Progress.hide()
	Footprints.forget()
	PartCatalog.forget()
	_reading = true
	_list_libraries()
	parts_changed.emit()
	%Status.text = ", ".join(PackedStringArray(["%d libraries and %d footprints came" % [done.symbols, done.footprints]]) + done.problems.slice(0, 4))
	_said = %Status.text

func _on_import_stopped() -> void: if _import: _import.stopped = true

func _exit_tree() -> void:
	if not _import: return
	_import.stopped = true
	_thread.wait_to_finish()

static func _keep_from_godot() -> void:
	for folder in [SymbolLibrary.folder(), Footprints.folder()]: DirAccess.make_dir_recursive_absolute(folder)
	if not FileAccess.file_exists(SymbolLibrary.folder().path_join(".gdignore")):
		FileAccess.open(SymbolLibrary.folder().path_join(".gdignore"), FileAccess.WRITE)      # these are not files for Godot

func _on_import(paths: PackedStringArray) -> void: import(paths)

## Copies library files and footprints into the workbench and shows the last one.
func import(paths: PackedStringArray) -> void:
	_keep_from_godot()
	var messages := PackedStringArray()
	var last := ""
	var footprints := 0
	for path in paths:
		var is_footprint := path.get_extension() == "kicad_mod"
		var problem := ""
		if is_footprint: problem = "" if KicadBoard.footprint(FileAccess.get_file_as_string(path)) else "This is not a KiCad footprint."
		else: problem = SymbolLibrary.open(path).problem if paths.size() < 10 else ""      # many are read later, one by one
		if problem == "": problem = KicadImport.copy(path, (Footprints.folder() if is_footprint else SymbolLibrary.folder()).path_join(path.get_file()))
		if problem: messages.append("%s: %s" % [path.get_file(), problem])
		elif is_footprint: footprints += 1
		else:
			last = path.get_file()
			if paths.size() < 10: messages.append("%s: %d symbols" % [last, PartCatalog.of_file(last).size()])
	if footprints: messages.append("%d footprints" % footprints)
	if not visible: open()
	%Search.text = ""
	_list_libraries(last if last else OWN_FOOTPRINTS if footprints else "")
	parts_changed.emit()
	%Status.text = ", ".join(messages.slice(0, 6)) if messages else "%d libraries" % paths.size()
	if _reading: _said = %Status.text

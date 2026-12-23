class_name StartPage
extends Window
## The first window: the projects that were open last and the examples, with a picture of each, and the ways to begin.
## It is there when EECaS starts, unless one does not want it.

signal project_chosen(path: String)

# === CONTROL KNOBS ===
const MOST := 20                       ## projects that are remembered
const PICTURE := Vector2i(640, 400)    ## of a project

const MEMORY := "user://recent.cfg"
const PICTURES := "user://pictures"
const LAST := "Last projects"
const SCHEMATIC := "schematic.png"      ## the first picture of a project
const OTHER := "other.png"              ## and its board or playground, as it was last seen
const ABOUT := "about.txt"
const LOGO := preload("res://icons/app.svg")

# ---- What was open last ----
static func recent() -> Array:
	var memory := ConfigFile.new()
	memory.load(MEMORY)
	return memory.get_value("recent", "projects", [])

static func remember(path: String) -> void:
	path = path.replace("\\", "/")
	if is_example(path): return
	_change("projects", ([path] + recent().filter(func(p): return p != path)).slice(0, MOST))

static func is_wanted() -> bool:
	var memory := ConfigFile.new()
	memory.load(MEMORY)
	return memory.get_value("recent", "at_start", true)

static func set_wanted(on: bool) -> void: _change("at_start", on)

static func _change(key: String, value: Variant) -> void:
	var memory := ConfigFile.new()
	memory.load(MEMORY)
	memory.set_value("recent", key, value)
	memory.save(MEMORY)

# ---- Examples ----
## A folder for each kind, and in it one for each example: its files, a picture and what it shows.
static func examples() -> String: return Install.root().path_join("examples")

static func is_example(path: String) -> bool: return path.replace("\\", "/").begins_with(examples() + "/")

static func _project_in(folder: String) -> String:
	for ending in ["prj", "kicad_pro"]: for f in DirAccess.get_files_at(folder): if f.get_extension() == ending: return folder.path_join(f)
	return ""

## Files that a project of KiCad needs beside it, such as models. Files that are there already stay.
static func copy_beside(from: String, to: String) -> void:
	for f in DirAccess.get_files_at(from):
		if f in [SCHEMATIC, OTHER, ABOUT] or f.get_extension() in ["prj", "kicad_pro", "kicad_sch", "kicad_pcb", "import"] or FileAccess.file_exists(to.path_join(f)): continue
		var failed := DirAccess.copy_absolute(from.path_join(f), to.path_join(f))
		if failed: push_error("%s could not be copied: %s" % [f, error_string(failed)])

# ---- Pictures ----
static func picture_file(path: String, kind: String) -> String:
	return path.get_base_dir().path_join(kind) if is_example(path) else PICTURES.path_join(path.md5_text() + "-" + kind)

static func keep_picture(path: String, picture: Image, kind := OTHER) -> void:
	path = path.replace("\\", "/")
	DirAccess.make_dir_recursive_absolute(PICTURES)
	var failed := picture.save_png(picture_file(path, kind))
	if failed: push_error("The picture of %s could not be saved: %s" % [path.get_file(), error_string(failed)])

## All of a picture, in the shape that all have. What it does not fill gets the color of its corner.
static func fit(picture: Image) -> Image:
	var by := minf(PICTURE.x / float(picture.get_width()), PICTURE.y / float(picture.get_height()))
	picture.convert(Image.FORMAT_RGB8)
	picture.resize(int(picture.get_width() * by), int(picture.get_height() * by), Image.INTERPOLATE_LANCZOS)
	var out := Image.create(PICTURE.x, PICTURE.y, false, Image.FORMAT_RGB8)
	out.fill(picture.get_pixel(2, 2))
	out.blit_rect(picture, Rect2i(Vector2i.ZERO, picture.get_size()), (PICTURE - picture.get_size()) / 2)
	return out

static func _picture(path: String, kind := SCHEMATIC) -> Texture2D:
	var file := picture_file(path, kind)
	var image := Image.load_from_file(file) if FileAccess.file_exists(file) else null
	return ImageTexture.create_from_image(image) if image else null

## Is its schematic newer than the picture?
static func _is_old(path: String) -> bool:
	if not FileAccess.file_exists(path): return false
	var drawn := FileAccess.get_modified_time(picture_file(path, SCHEMATIC)) if FileAccess.file_exists(picture_file(path, SCHEMATIC)) else 0
	if is_example(path): return drawn == 0
	var paper := path.get_basename() + ".kicad_sch"
	return drawn < FileAccess.get_modified_time(paper if path.get_extension().begins_with("kicad") and FileAccess.file_exists(paper) else path)

## Draws what is missing, one after the other, while the window is open.
func _draw_missing() -> void:
	if _drawing or DisplayServer.get_name() == "headless": return
	_drawing = true
	while visible:
		var next: Array = range(%Projects.item_count).filter(func(i): return %Projects.get_item_metadata(i) not in _tried and _is_old(%Projects.get_item_metadata(i)))
		if next.is_empty(): break
		var path: String = %Projects.get_item_metadata(next[0])
		_tried.append(path)
		var picture: Image = await %Painter.of_file(path)
		if not picture: continue
		keep_picture(path, picture, SCHEMATIC)
		for i in %Projects.item_count: if %Projects.get_item_metadata(i) == path: %Projects.set_item_icon(i, _picture(path))
		_show_chosen(0)
	_drawing = false

# ---- The window ----
var _drawing := false
var _tried := []          # paths that were drawn since the window opened: one that cannot be read is not tried for ever

func open() -> void:
	_tried.clear()
	%Always.set_pressed_no_signal(is_wanted())
	%Version.text = "Version " + ProjectSettings.get_setting("application/config/version")
	%Groups.clear_tabs()
	%Groups.add_tab(LAST)
	for folder in DirAccess.get_directories_at(examples()) if DirAccess.dir_exists_absolute(examples()) else PackedStringArray(): %Groups.add_tab(folder)
	%Groups.current_tab = 0 if recent() or %Groups.tab_count == 1 else 1
	_list()
	popup_centered_clamped(size, 0.95)
	%Projects.grab_focus()
	_draw_missing()

func _group() -> String: return %Groups.get_tab_title(%Groups.current_tab)

func _on_group(_index: int) -> void:
	_list()
	if visible: _draw_missing()

func _list() -> void:
	%Projects.clear()
	var paths := recent()
	if _group() != LAST:
		var folder := examples().path_join(_group())
		paths = Array(DirAccess.get_directories_at(folder)).map(func(f): return _project_in(folder.path_join(f))).filter(func(p): return p)
	for path: String in paths:
		var picture := _picture(path)
		%Projects.add_item(_title(path), picture if picture else LOGO)
		%Projects.set_item_metadata(-1, path)
		%Projects.set_item_tooltip(-1, path)
		%Projects.set_item_disabled(-1, not FileAccess.file_exists(path))
	%Empty.visible = %Projects.item_count == 0
	if %Projects.item_count: %Projects.select(0)
	_show_chosen(0)

static func _title(path: String) -> String: return path.get_base_dir().get_file() if is_example(path) else path.get_file().get_basename()

## The chosen project, large.
func _show_chosen(_index: int) -> void:
	var chosen: PackedInt32Array = %Projects.get_selected_items()
	%Shown.visible = not chosen.is_empty()
	if chosen.is_empty(): return
	var path: String = %Projects.get_item_metadata(chosen[0])
	var there := FileAccess.file_exists(path)
	var picture := _picture(path)
	%Picture.texture = picture
	%NoPicture.visible = picture == null
	%Other.texture = _picture(path, OTHER)
	%Other.visible = %Other.texture != null
	%Title.text = _title(path)
	var about := path.get_base_dir().path_join(ABOUT)
	if is_example(path): %About.text = FileAccess.get_file_as_string(about).strip_edges() if FileAccess.file_exists(about) else ""
	elif not there: %About.text = "%s\nIt is not there any more." % path
	else: %About.text = "%s\n\nChanged %s" % [path, Time.get_datetime_string_from_unix_time(FileAccess.get_modified_time(path) + Time.get_time_zone_from_system().bias * 60, true).left(16)]
	%OpenChosen.disabled = not there
	%Forget.visible = not is_example(path)

func _on_open_chosen() -> void: _on_project(%Projects.get_selected_items()[0])

func _on_project(index: int) -> void:
	if %Projects.is_item_disabled(index): return
	hide()
	project_chosen.emit(%Projects.get_item_metadata(index))

## Takes it from the list. The file stays.
func _on_forget() -> void:
	var path: String = %Projects.get_item_metadata(%Projects.get_selected_items()[0])
	_change("projects", recent().filter(func(p): return p != path))
	for kind in [SCHEMATIC, OTHER]: if FileAccess.file_exists(picture_file(path, kind)): DirAccess.remove_absolute(picture_file(path, kind))
	_list()

func _on_always(on: bool) -> void: set_wanted(on)
func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"): hide()
	elif event.is_action_pressed("ui_text_delete") and %Projects.is_anything_selected() and _group() == LAST: _on_forget()

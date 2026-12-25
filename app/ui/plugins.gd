class_name Plugins
extends Window
## The plugins: folders with a plugin.json, which says what it is, and a plugin.gd, see EecasPlugin. A plugin is a program that can do
## all that the user can. So none of its code is read before the user allows it, and one whose files changed has to be allowed again.

signal said(message: String)

# === CONTROL KNOBS ===
const MOST_FILES := 2000     ## of a plugin

var app: Control
var menu: PopupMenu          ## gets a line for each command of a plugin
var folders: Array = []      ## where to look
var _found := []             ## { folder, name, about, version, sum }
var _running := {}           # folder -> EecasPlugin
var _fixed := 0              # lines of the menu that are not ours

static func usual_folders() -> Array:
	var own := Install.own("plugins")
	var with_app := Install.root().path_join("plugins")
	return [with_app] if own == with_app else [with_app, own]

func start(in_app: Control, in_menu: PopupMenu) -> void:
	app = in_app
	menu = in_menu
	_fixed = menu.item_count
	if folders.is_empty(): folders = usual_folders()
	look()

func open() -> void:
	look()
	popup_centered_clamped(size, 0.95)

func _exit_tree() -> void: for folder in _running.keys(): _stop(folder)

## Looks for plugins, and starts those that are allowed.
func look() -> void:
	_found.clear()
	for place: String in folders:
		if not DirAccess.dir_exists_absolute(place): continue
		for name in DirAccess.get_directories_at(place):
			var folder := place.path_join(name)
			if not FileAccess.file_exists(folder.path_join("plugin.json")): continue
			var json := JSON.new()
			var about: Variant = json.data if json.parse(FileAccess.get_file_as_string(folder.path_join("plugin.json"))) == OK else null
			if not about is Dictionary: about = { "about": "Its plugin.json cannot be read." }
			var text := func(key: String, usual: String) -> String: return str(about.get(key, usual)).left(500)
			_found.append({ "folder": folder, "name": text.call("name", name).replace("\n", " ").left(60), "about": text.call("about", ""), "version": text.call("version", "?"), "sum": sum(folder) })
	for folder in _running.keys(): if not _found.any(func(p): return p.folder == folder and is_allowed(p)): _stop(folder)
	for p in _found: if is_allowed(p) and not _running.has(p.folder): _start(p)
	_list()

## Of all files with their names. "" if there are too many, or a link: what it leads to can change without notice.
static func sum(folder: String) -> String:
	var files := []
	if not _collect(folder, "", files): return ""
	files.sort()
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	for f in files: hash.update(("%s:%s\n" % [f, FileAccess.get_sha256(folder.path_join(f))]).to_utf8_buffer())
	return hash.finish().hex_encode()

static func _collect(folder: String, inside: String, files: Array) -> bool:
	var here := DirAccess.open(folder.path_join(inside))
	if not here: return true
	here.include_hidden = true
	for f in here.get_files():
		if here.is_link(f): return false
		if f.get_extension() != "uid": files.append(inside.path_join(f))
	if files.size() > MOST_FILES: return false
	return Array(here.get_directories()).all(func(d): return not here.is_link(d) and _collect(folder, inside.path_join(d), files))

static func is_allowed(p: Dictionary) -> bool: return p.sum != "" and Settings.value("plugins/allowed").get(p.folder) == p.sum

func allow(p: Dictionary, on: bool) -> void:
	var allowed: Dictionary = Settings.value("plugins/allowed").duplicate()
	if on: allowed[p.folder] = p.sum
	else: allowed.erase(p.folder)
	Settings.set_value("plugins/allowed", allowed)
	look()

func _start(p: Dictionary) -> void:
	var script := GDScript.new()
	script.source_code = FileAccess.get_file_as_string(p.folder.path_join("plugin.gd"))
	var plugin: Variant = script.new() if script.source_code and script.reload() == OK and script.can_instantiate() and script.get_base_script() == EecasPlugin else null
	if not plugin is EecasPlugin:
		p.problem = "Its plugin.gd cannot be started. It must begin with: extends EecasPlugin"
		return
	plugin.app = app
	plugin.folder = p.folder
	_running[p.folder] = plugin
	_fill_menu()

func _stop(folder: String) -> void:
	_running[folder].stop()
	_running.erase(folder)
	_fill_menu()

func _fill_menu() -> void:
	if not is_instance_valid(menu): return
	while menu.item_count > _fixed: menu.remove_item(menu.item_count - 1)
	for folder in _running:
		var commands: Dictionary = _running[folder].commands()
		if commands: menu.add_separator()
		for title in commands:
			menu.add_item(str(title))
			menu.set_item_metadata(-1, commands[title])

# ---- The window ----
func _chosen() -> Dictionary: return _found[%List.get_selected_items()[0]] if %List.is_anything_selected() else {}

func _list() -> void:
	var was: int = %List.get_selected_items()[0] if %List.is_anything_selected() else 0
	%List.clear()
	for p in _found: %List.add_item(p.name + ("" if _running.has(p.folder) else "  (off)"))
	if _found: %List.select(mini(was, _found.size() - 1))
	_show_chosen(0)

func _show_chosen(_index: int) -> void:
	var p := _chosen()
	%Allow.visible = not p.is_empty()
	%Name.text = p.get("name", "No plugins")
	%About.text = "Put the folder of a plugin into the plugin folder, and press Look again." if p.is_empty() else "%s\n\nVersion %s\n%s" % [p.about, p.version, p.folder]
	if p.is_empty(): return
	%Allow.set_pressed_no_signal(is_allowed(p))
	if Settings.value("plugins/allowed").has(p.folder) and not is_allowed(p): %About.text += "\n\nIts files changed since you allowed it, so it is off."
	if not p.sum: %About.text += "\n\nIt has links or more than %d files, so it cannot be allowed." % MOST_FILES
	%Allow.disabled = p.sum == ""
	if p.has("problem"): %About.text += "\n\n" + p.problem

func _on_allow(on: bool) -> void:
	if not on: return allow(_chosen(), false)
	%Allow.set_pressed_no_signal(false)
	%Sure.dialog_text = "\"%s\" is a program. It can do all that you can do on this computer: read, change and send your files.\n\nOnly allow plugins from people that you trust." % _chosen().name
	%Sure.popup_centered()

func _on_sure() -> void:
	# What was shown is what is allowed: a plugin that changed meanwhile has another sum.
	allow(_chosen(), true)

func _on_folder() -> void:
	DirAccess.make_dir_recursive_absolute(folders[-1])
	if OS.shell_open(folders[-1]): said.emit("The plugin folder is " + folders[-1])

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

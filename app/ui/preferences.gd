class_name Preferences
extends Window
## Settings and the keys of all commands. A change counts at once.

signal changed(key: String)       ## a setting, or "keys"

var commands := {}                ## name of a menu -> titles of its commands

var _waiting := ""                ## the action that gets the next key

func _ready() -> void:
	for box: Control in get_tree().get_nodes_in_group("setting"):
		if not is_ancestor_of(box): continue
		var key: String = box.get_meta("key")
		if box is SpinBox: box.value_changed.connect(func(to): _store(key, int(to)))
		else: box.toggled.connect(func(to): _store(key, to))

func open(page := 0) -> void:
	%Pages.current_tab = page
	_show_values()
	_list()
	if not visible: popup_centered_clamped(size, 0.95)
	else: grab_focus()

# ---- General ----
func _show_values() -> void:
	for box: Control in get_tree().get_nodes_in_group("setting"):
		if not is_ancestor_of(box): continue
		if box is SpinBox: box.set_value_no_signal(Settings.value(box.get_meta("key")))
		else: box.set_pressed_no_signal(Settings.value(box.get_meta("key")))
	var size_now: int = Settings.value("interface/size")
	%Size.select(maxi(0, %Size.get_item_index(size_now)))
	%StartPage.set_pressed_no_signal(StartPage.is_wanted())
	%Models.text = PartModels.library()

func _store(key: String, to: Variant) -> void:
	Settings.set_value(key, to)
	changed.emit(key)

func _on_size(index: int) -> void: _store("interface/size", %Size.get_item_id(index))
func _on_start_page(on: bool) -> void: StartPage.set_wanted(on)
func _on_browse() -> void: %ModelFolder.popup_centered_clamped(Vector2i(900, 600), 0.9)
func _on_models(path: String) -> void:
	PartModels.set_library(path)
	%Models.text = path

func _on_usual_values() -> void:
	for key in Settings.DEFAULTS: if key != "plugins/allowed" and Settings.value(key) != Settings.DEFAULTS[key]: _store(key, Settings.DEFAULTS[key])
	_show_values()

# ---- Keys ----
static func action_of(title: String) -> String: return title.to_lower().replace(" ", "_")

func _list() -> void:
	var search: String = %Search.text.strip_edges().to_lower()
	%Keys.clear()
	%Keys.set_column_expand_ratio(0, 2)
	var root: TreeItem = %Keys.create_item()
	for menu in commands:
		var group: TreeItem = %Keys.create_item(root)
		group.set_text(0, menu)
		group.set_selectable(0, false)
		group.set_selectable(1, false)
		for title in commands[menu]:
			var action: String = title if menu == "Board" else action_of(title)
			var shown: String = title.trim_prefix("pcb_").capitalize() if menu == "Board" else title
			if search and search not in shown.to_lower() and search not in Settings.keys_text(action).to_lower(): continue
			var item: TreeItem = %Keys.create_item(group)
			item.set_text(0, shown)
			item.set_text(1, "Press the new key" if action == _waiting else Settings.keys_text(action))
			item.set_metadata(0, action)
			if Settings.keys(action) != Settings.usual_keys(action): item.set_custom_color(1, get_theme_color("font_hover_color", "LinkButton"))
			if action == %Keys.get_meta("chosen", ""): item.select(0)
		if not group.get_first_child(): group.free()
	_enable()

func _chosen() -> String:
	var item: TreeItem = %Keys.get_selected()
	return item.get_metadata(0) if item else ""

func _enable() -> void:
	var action := _chosen()
	%Change.disabled = action == ""
	%NoKey.disabled = action == "" or Settings.keys(action).is_empty()
	%Usual.disabled = action == "" or Settings.keys(action) == Settings.usual_keys(action)

func _on_selected() -> void:
	%Keys.set_meta("chosen", _chosen())
	if _waiting and _waiting != _chosen(): _stop_waiting.call_deferred()
	_enable()

func _on_search(_text: String) -> void: _list()
func _on_page(_page: int) -> void: if _waiting: _stop_waiting()

func _on_change() -> void:
	_waiting = _chosen()
	%Said.text = "Press the new key, with Ctrl, Shift or Alt if you like. Esc keeps the old one."
	_list()

func _stop_waiting() -> void:
	_waiting = ""
	%Said.text = ""
	_list()

func _input(event: InputEvent) -> void:
	if not _waiting or not event is InputEventKey: return
	set_input_as_handled()
	if not event.pressed or event.echo or event.keycode in [KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META, KEY_CAPSLOCK, KEY_NUMLOCK, KEY_NONE]: return
	var action := _waiting
	_stop_waiting()
	if event.keycode != KEY_ESCAPE: give(action, event.get_keycode_with_modifiers())

## A key has one command. The board has keys of its own, and they come first on the PCB tab.
func give(action: String, code: int) -> void:
	var said := "%s is now %s." % [name_of(action), Settings.text(code)]
	for other in _actions():
		if other == action or code not in Settings.keys(other): continue
		if other.begins_with("pcb_") == action.begins_with("pcb_"):
			Settings.set_keys(other, Settings.keys(other).filter(func(k): return k != code))
			said += " %s had that key and has lost it." % name_of(other)
		else: said += " On the PCB tab it is %s." % name_of(other if other.begins_with("pcb_") else action)
	Settings.set_keys(action, [code])
	_tell(said)

func _actions() -> Array:
	var out := []
	for menu in commands: for title in commands[menu]: out.append(title if menu == "Board" else action_of(title))
	return out

static func name_of(action: String) -> String: return action.trim_prefix("pcb_").capitalize()

func _tell(said: String) -> void:
	changed.emit("keys")
	_list()
	%Said.text = said

func _on_no_key() -> void:
	var action := _chosen()
	Settings.set_keys(action, [])
	_tell("%s has no key." % name_of(action))

func _on_usual() -> void:
	var action := _chosen()
	var usual := Settings.usual_keys(action)
	if usual.size() == 1: return give(action, usual[0])
	Settings.set_keys(action, usual)
	_tell("%s has its usual keys." % name_of(action))

func _on_all_usual() -> void:
	for action in _actions(): if Settings.keys(action) != Settings.usual_keys(action): Settings.set_keys(action, Settings.usual_keys(action))
	_tell("All commands have their usual keys.")

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel") and not _waiting: hide()

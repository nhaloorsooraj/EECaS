class_name Settings
## What the user has set in Preferences: a few values, and the keys of the commands.

const FILE := "user://settings.cfg"
const DEFAULTS := {
	"interface/size": 0,            ## percent. 0: what the screen asks for
	"interface/code_size": 14,
	"mouse/step": 15,               ## percent for one step of the wheel
	"mouse/reversed": false,
	"files/recovery_minutes": 3,    ## between two copies of a project that is not saved, see Recovery. 0: none
	"pcb/route_seconds": 240,
	"spice/commands": false,        ## circuits may have commands for ngspice, which can start programs
	"plugins/allowed": {},          ## folder of a plugin -> the sum of its files when the user allowed it
	"outputs/kept": [],             ## outputs of a board with their settings, see FactoryDialog
}
## Keys of the board, which have no menu.
const BOARD_KEYS := ["pcb_flip", "pcb_place_via", "pcb_fill_areas", "pcb_highlight_net", "pcb_front_layer", "pcb_back_layer", "pcb_next_layer", "pcb_previous_layer"]
const SHORT := { "Delete": "Del", "QuoteLeft": "`", "Equal": "+", "Minus": "-", "Slash": "/", "BackSlash": "\\", "Comma": ",", "Period": ".", "Semicolon": ";", "Apostrophe": "'" }

static var _values := {}
static var _usual := {}          ## action -> its keys before the user changed them

static func value(key: String) -> Variant:
	if _values.is_empty(): _read()
	return _values[key]

static func set_value(key: String, to: Variant) -> void:
	assert(DEFAULTS.has(key), key)
	_values[key] = to
	_write(key.get_slice("/", 0), key.get_slice("/", 1), to if to != DEFAULTS[key] else null)

static func _read() -> void:
	var file := ConfigFile.new()
	file.load(FILE)
	for key in DEFAULTS: _values[key] = file.get_value(key.get_slice("/", 0), key.get_slice("/", 1), DEFAULTS[key])

## Reads the file each time, because others keep their settings in it too. null takes it out.
static func _write(section: String, key: String, to: Variant) -> void:
	var file := ConfigFile.new()
	file.load(FILE)
	file.set_value(section, key, to)
	var failed := file.save(FILE)
	if failed: push_error("Settings could not be saved: " + error_string(failed))

## The factor for one step of the wheel.
static func zoom(up: bool) -> float:
	var step: float = 1 + value("mouse/step") / 100.0
	return step if up != value("mouse/reversed") else 1 / step

# ---- Keys ----
static func load_keys() -> void:
	var file := ConfigFile.new()
	file.load(FILE)
	for action in file.get_section_keys("keys") if file.has_section("keys") else PackedStringArray(): _put(action, file.get_value("keys", action))

## Keys with their Ctrl, Shift and Alt, as numbers.
static func keys(action: String) -> Array:
	return InputMap.action_get_events(action).map(func(e): return e.get_keycode_with_modifiers()) if InputMap.has_action(action) else []

static func usual_keys(action: String) -> Array: return _usual.get(action, keys(action))

static func set_keys(action: String, to: Array) -> void:
	_put(action, to)
	_write("keys", action, to if to != _usual[action] else null)

static func _put(action: String, to: Array) -> void:
	if not _usual.has(action): _usual[action] = keys(action)
	if not InputMap.has_action(action): InputMap.add_action(action)
	InputMap.action_erase_events(action)
	for code in to:
		var event := InputEventKey.new()
		event.keycode = code & KEY_CODE_MASK
		event.ctrl_pressed = code & KEY_MASK_CTRL
		event.shift_pressed = code & KEY_MASK_SHIFT
		event.alt_pressed = code & KEY_MASK_ALT
		event.meta_pressed = code & KEY_MASK_META
		InputMap.action_add_event(action, event)

static func text(code: int) -> String:
	var name := OS.get_keycode_string(code & KEY_CODE_MASK)
	return ("Ctrl+" if code & KEY_MASK_CTRL else "") + ("Alt+" if code & KEY_MASK_ALT else "") + ("Shift+" if code & KEY_MASK_SHIFT else "") + ("Win+" if code & KEY_MASK_META else "") + SHORT.get(name, name)

static func keys_text(action: String) -> String: return ", ".join(keys(action).map(text))

## The buttons name their keys in brackets: "Draw wires (W)". The hint as it was made stays in "hint".
static func show_in_hints(buttons: Array, board: bool) -> void:
	var names := {}
	for action in InputMap.get_actions():
		if action.begins_with("ui_") or action.begins_with("pcb_") and not board: continue
		for code in usual_keys(action): if not names.has(text(code)) or action.begins_with("pcb_"): names[text(code)] = action
	var word := RegEx.create_from_string("[^\\s,()]+")
	for button: Button in buttons:
		var hint: String = button.get_meta("hint", button.tooltip_text)
		var from := hint.rfind("(")
		if from < 0 or not hint.ends_with(")"): continue
		button.set_meta("hint", hint)
		var out := hint.left(from)
		var at := from
		for found in word.search_all(hint, from):
			var action: String = names.get(found.get_string(), "")
			out += hint.substr(at, found.get_start() - at) + ((keys_text(action) if keys(action) else "no key") if action and keys(action) != usual_keys(action) else found.get_string())
			at = found.get_end()
		button.tooltip_text = out + hint.substr(at)

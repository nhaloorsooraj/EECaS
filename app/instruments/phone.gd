class_name PhoneWindow
extends Window
## The phone that Bluetooth modules (HC-05) of the circuit talk to: a chat with one of them, as a serial terminal app shows it.

const MOST := 8000          ## letters of the chat that are kept

var host: PartHost
var sheet: Sheet
var _chats := {}            # name of the part -> its text
var _part := ""

func open() -> void:
	popup()
	_find()

func _process(_dt: float) -> void:
	if not sheet: return
	for part in modules():
		if part.said.is_empty() or part.get("param_talks_to") != "phone": continue
		add(part.name, part.said.get_string_from_utf8())
		part.said.clear()
	if visible: _find()

func modules() -> Array: return sheet.parts().filter(func(p): return p is CustomPart and p.is_model() and p.model == "HC-05")

func _find() -> void:
	var all := modules()
	var names := all.map(func(p): return String(p.name))
	if names != range(%Module.item_count).map(func(i): return %Module.get_item_text(i)):
		%Module.clear()
		for n in names: %Module.add_item(n)
		%Module.select(names.find(_part) if _part in names else mini(0, names.size() - 1))
		_show(maxi(%Module.selected, 0))
	var part: CustomPart = all[%Module.selected] if %Module.selected >= 0 else null
	var to: String = part.get("param_talks_to") if part else ""
	%State.text = "Connected"
	if not part: %State.text = "There is no HC-05 on the sheet"
	elif to != "phone": %State.text = "It talks to %s. Choose \"phone\" in its properties" % to.replace("_", " ")
	elif not host.knows(part): %State.text = "It has no power or does not run"
	%Send.disabled = %State.text != "Connected"

func _show(index: int) -> void:
	_part = %Module.get_item_text(index) if %Module.item_count else ""
	%Chat.text = _chats.get(_part, "")
	%Chat.scroll_vertical = %Chat.get_line_count()

func add(part: String, text: String) -> void:
	_chats[part] = (_chats.get(part, "") + text.replace("\r", "")).right(MOST)
	if part == _part: _show(%Module.selected)

func _on_send(_text := "") -> void:
	if %Send.disabled: return
	var text: String = %Text.text
	var before: String = _chats.get(_part, "")
	add(_part, ("" if before == "" or before.ends_with("\n") else "\n") + "> " + text + "\n")
	host.hear(sheet.get_node("Parts/" + _part), (text + ["", "\n", "\r\n"][%Ending.selected]).to_utf8_buffer())
	%Text.clear()

func _on_clear() -> void:
	_chats.erase(_part)
	%Chat.text = ""

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

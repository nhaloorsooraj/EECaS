extends PanelContainer
## Serial console of the active Pico. Click it and type to send.

signal typed(bytes: PackedByteArray)

func append(text: String) -> void:
	%Output.text = (%Output.text + text).right(8000)
	%Output.scroll_vertical = %Output.get_line_count()

func clear() -> void: show_text("")

func show_text(text: String) -> void:
	%Output.text = text
	%Output.scroll_vertical = %Output.get_line_count()

func _on_output_gui_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed) or event.ctrl_pressed and event.keycode != KEY_C: return
	var byte: int = { KEY_ENTER: 10, KEY_KP_ENTER: 10, KEY_BACKSPACE: 8, KEY_TAB: 9 }.get(event.keycode, event.unicode)
	if event.ctrl_pressed:
		if %Output.has_selection(): return      # Ctrl+C copies selected text, otherwise interrupts the firmware
		byte = 3
	if byte <= 0 or byte > 126: return
	typed.emit(PackedByteArray([byte]))
	%Output.accept_event()

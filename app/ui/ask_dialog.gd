class_name AskDialog
extends ConfirmationDialog
## Asks for one text, of one line or of several.

var _then: Callable

func _ready() -> void:
	confirmed.connect(_on_confirmed)
	%Line.text_submitted.connect(func(_text):
		hide()
		_on_confirmed())

func ask(question: String, text: String, lines: bool, then: Callable) -> void:
	title = question
	_then = then
	%Line.visible = not lines
	%Lines.visible = lines
	var field: Control = %Lines if lines else %Line
	field.text = text
	popup_centered(Vector2i(360, 180 if lines else 90))
	field.grab_focus()
	field.select_all()

func _on_confirmed() -> void:
	var text: String = (%Lines.text if %Lines.visible else %Line.text).strip_edges()
	if text: _then.call(text)

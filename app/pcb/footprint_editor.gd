class_name FootprintEditor
extends ConfirmationDialog
## The window around a FootprintPage.

signal saved(title: String)

@onready var page: FootprintPage = %Page

func new_footprint() -> void:
	page.new_footprint()
	popup_centered()

## A footprint of the library, or as a part of a board has it.
func edit(f: Dictionary) -> void:
	page.edit(f)
	popup_centered()

func _on_save() -> void:
	var title_now := page.save()
	if title_now == "": return
	hide()
	saved.emit(title_now)

func _on_window_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_undo"): page.undo()
	elif event.is_action_pressed("ui_redo"): page.redo()

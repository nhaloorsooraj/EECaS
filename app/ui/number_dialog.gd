extends ConfirmationDialog
## How the parts are numbered.

signal chosen(by_column: bool, step: int, only_selected: bool)

const STEPS := [0, 100, 1000]

func open(some_selected: bool) -> void:
	%Only.disabled = not some_selected
	%Only.button_pressed = false
	popup_centered()

func _on_confirmed() -> void: chosen.emit(%Order.selected == 1, STEPS[%Numbers.selected], %Only.button_pressed)

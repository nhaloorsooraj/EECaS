@tool
extends PartNode

var down := false

func connects() -> Array: return [["1", "2"]] if down else []
func on_press() -> void: _press(true)
func on_release() -> void: _press(false)

func _press(on: bool) -> void:
	down = on
	for n in ["Plunger", "Bar"]: get_node("Symbol/" + n).position.y = 8 if on else 0

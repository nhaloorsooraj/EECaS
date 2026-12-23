@tool
extends PartNode

@export var closed := false

func connects() -> Array: return [["1", "2"]] if closed else []
func value_text() -> String: return "ON" if closed else "OFF"

func on_click() -> void:
	closed = not closed
	refresh()

func refresh_visual() -> void:
	$Symbol/Arm.set_point_position(1, Vector2(16, 0) if closed else Vector2(14, -15))

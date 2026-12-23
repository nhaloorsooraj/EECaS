@tool
extends PartNode

const COLORS := { "red": Color("ff4d4d"), "green": Color("43e97b"), "blue": Color("4d8dff"), "yellow": Color("ffd84d"), "white": Color("f4f7ff") }

@export_enum("red", "green", "blue", "yellow", "white") var color := "red"

var light := 0.0

func value_text() -> String: return color

func engine_model() -> Array: return ["LED", "", ["A", "K"]]

func update_part(dt: float) -> void:
	var lit := volts("A") - volts("K") >= 1.8      # false while either pin floats
	light = move_toward(light, 1.0 if lit else 0.0, dt * 60)
	refresh_visual()

func refresh_visual() -> void:
	$Symbol/Body.color = Color(COLORS[color], 0.22 + 0.78 * light)
	$Symbol/Glow.visible = light > 0.02
	$Symbol/Glow.modulate = Color(COLORS[color], light)

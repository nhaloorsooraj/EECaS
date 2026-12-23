class_name RibbonButton
extends Button
## A button of the ribbon. With choices or a panel it has a small corner, and that opens next to it.

@export var title := ""
@export var choices: PackedStringArray
## Opens instead of a list of choices.
@export var panel: Control

func opens() -> bool: return panel != null or not choices.is_empty()

func _draw() -> void:
	if opens(): draw_colored_polygon([size - Vector2(9, 3), size - Vector2(3, 3), size - Vector2(3, 9)], get_theme_color("font_color"))

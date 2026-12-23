@tool
class_name Junction
extends Node2D
## A dot that joins every wire and pin under it, also where two wires cross.

var net := -1
var hovered := false
var selected := false:
	set(v):
		selected = v
		$Halo.visible = v

func bounds() -> Rect2: return Rect2(position - Vector2(4, 4), Vector2(8, 8))

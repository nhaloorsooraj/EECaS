class_name PcbLayerView
extends Node2D
## One layer of the board on the screen. It keeps its picture while you move around, and is drawn anew only when the board changes.

var canvas: PcbCanvas
var layer: Variant           ## a copper layer (a number), the name of another layer, or "holes"
var due := false          ## its turn to be drawn has come, see PcbCanvas.redraw_board()

func _draw() -> void: if due: canvas.paint(self, layer)

func draw_anew() -> void:
	due = true
	queue_redraw()

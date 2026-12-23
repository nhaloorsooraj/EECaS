@tool
class_name Pin
extends Marker2D
## One pin of a symbol. Drag it in the 2D editor: wires connect at its origin.

enum Side { LEFT, RIGHT, UP, DOWN }
const DIRECTIONS := [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]

## Name shown inside the body. Leave empty to hide it.
@export var label := "":
	set(v):
		label = v
		queue_redraw()
@export var number := "":
	set(v):
		number = v
		queue_redraw()
## Where the pin points, seen from the body.
@export var side := Side.LEFT:
	set(v):
		side = v
		queue_redraw()
@export var length := 20.0:
	set(v):
		length = v
		queue_redraw()
## Draw a gold solder pad where the pin meets the body.
@export var pad := false:
	set(v):
		pad = v
		queue_redraw()

## KiCad draws no numbers on resistors and the like.
var show_number := true
## What KiCad calls the pin: input, output, passive, power_in... "" for parts of the workbench.
@export_storage var type := ""
## The name also where it is not shown.
var net_label := ""
var connected := false:
	set(v):
		if v != connected:
			connected = v
			queue_redraw()
var net := -1
var node := -1       ## same for pins joined by wires or closed switches
var volts := NAN
var weak := false
var shorted := false

func part() -> PartNode:
	return get_parent().get_parent() as PartNode

func sheet_position() -> Vector2:
	return part().transform * (get_parent() as Node2D).transform * position

## The way it points on the sheet.
func outward() -> Vector2: return part().orientation().basis_xform(DIRECTIONS[side]).round()

func describe() -> String:
	var v := "short circuit" if shorted else ("floating" if is_nan(volts) else "%.2f V" % volts)
	return "%s   %s" % [label if label else String(name), v]

func _draw() -> void: paint(self)

## Draws it on a CanvasItem, or for a file on a SheetPlot.
func paint(on: Object) -> void:
	# Draw in sheet orientation, so text stays readable when the part is rotated or mirrored.
	var basis := part().orientation() if part() else Transform2D.IDENTITY
	var out: Vector2 = basis.basis_xform(DIRECTIONS[side])
	var turn := -PI / 2 if absf(out.y) > 0.5 else 0.0
	on.draw_set_transform_matrix(basis.affine_inverse() * Transform2D(turn, Vector2.ZERO))
	var dir := signf(out.rotated(-turn).x)
	if length > 0: on.draw_line(Vector2.ZERO, Vector2(-dir * length, 0), Palette.STROKE, 1.6)
	if pad: on.draw_circle(Vector2(-dir * (length + 6), 0), 3.6, Palette.PAD)
	if not connected: on.draw_arc(Vector2.ZERO, 3.0, 0, TAU, 20, Palette.STROKE, 1.2)
	var inside: Vector2 = position - DIRECTIONS[side] * (length + 8)
	_text(on, label, -dir * (length + (14.0 if pad else 4.0)), 3.2, 9, dir, Palette.PIN_NAME_ON_DARK if part() and part().is_dark_at(inside) else Palette.PIN_NAME)
	if show_number: _text(on, number, -dir * (length - 2), -3.0, 7, -dir, Palette.PIN_NUMBER)

## `dir` > 0 puts the end of the text at x, `dir` < 0 its start.
func _text(on: Object, text: String, x: float, y: float, font_size: int, dir: float, color: Color) -> void:
	if text == "": return
	var width := Palette.FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	on.draw_string(Palette.FONT, Vector2(x - (width if dir > 0 else 0.0), y), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)

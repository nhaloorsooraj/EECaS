class_name DrawTool
## Makes the drawings of a board from clicks: lines, shapes, texts, tables and dimensions. See PcbArt for what they are.

## The points each one needs. 0: until a double click, or a click on the first point.
const SHAPES := { "line": 2, "rect": 2, "circle": 2, "arc": 3, "poly": 0, "curve": 4, "text": 1, "text_box": 2, "table": 2, "barcode": 1, "point": 1, "orthogonal": 3, "aligned": 3, "center": 2, "radial": 3, "leader": 2 }
const HINTS := {
	"line": "Click the points of the line. Double-click or Esc ends it", "rect": "Click two corners", "circle": "Click the middle, then the edge", "arc": "Click the start, the end, then a point between",
	"poly": "Click the corners. Double-click ends", "curve": "Click the start, the end, then where the curve is pulled to at both ends", "text": "Click where the text goes", "text_box": "Click two corners of the box",
	"point": "Click where the point goes. It is only a mark to build on", "barcode": "Click where the barcode goes", "table": "Click two corners of the table", "orthogonal": "Click two points, then the place of the line", "aligned": "Click two points, then the place of the line", "center": "Click the middle, then the end of the cross",
	"radial": "Click the middle, a point on the circle, then the place of the text", "leader": "Click what is meant, then the place of the text" }
const DIMENSIONS := ["orthogonal", "aligned", "center", "radial", "leader"]
const ASKS := ["text", "text_box", "leader", "barcode"]

var shape := "line"
var points := []             ## as clicked, Vector2
var style := { "layer": "F.SilkS", "width": 0.15, "fill": false, "size": 1.0 }
var measure := { "layer": "Dwgs.User", "width": 0.15, "fill": false, "size": 1.0 }      ## the style of dimensions

func current() -> Dictionary: return measure if shape in DIMENSIONS else style

## Takes a click. The points of a finished shape, or [].
func click(at: Vector2, double: bool) -> Array:
	var need: int = SHAPES[shape]
	if double or points and at == points[-1]:
		var done := points.duplicate()
		if not double: return []
		points.clear()
		return done if need == 0 and done.size() > 2 else []
	if need == 0 and points.size() > 2 and at == points[0]:
		var done := points.duplicate()
		points.clear()
		return done
	points.append(at)
	if need == 0 or points.size() < need: return []
	var done := points.duplicate()
	points = [at] if shape == "line" else []      # lines go on
	return done if done[0] != done[1 if need > 1 else 0] or need == 1 else []

## What is seen while it is drawn.
func draft(at: Vector2) -> Dictionary:
	var all := points.duplicate()
	if all.is_empty() or all[-1] != at: all.append(at)
	if all.size() < 2: return {}
	if SHAPES[shape] == 0 or all.size() < SHAPES[shape] and shape in ["arc", "curve", "orthogonal", "aligned", "radial"]: return { "shape": "path", "layer": current().layer, "p": all.map(PcbBoard.arr), "width": current().width }
	if shape in ["text", "text_box", "table"]: return { "shape": "rect", "layer": current().layer, "p": [PcbBoard.arr(all[0]), PcbBoard.arr(all[1])], "width": current().width }
	return make(shape, all, current(), "" if shape != "leader" else "Text")

static func make(what: String, at: Array, look: Dictionary, words := "") -> Dictionary:
	var p := at.map(PcbBoard.arr)
	var text := { "size": [look.size, look.size], "pen": snappedf(look.size * 0.15, 0.001), "angle": 0.0, "mirror": String(look.layer).begins_with("B."), "italic": false }
	var d := { "layer": look.layer, "shape": what, "p": p, "width": look.width }
	match what:
		"point": return { "layer": look.layer, "shape": "point", "p": p, "size": 1.0 }
		"barcode": return Barcode.make(look.layer, at[0], words)
		"rect", "circle", "poly": d.fill = look.fill
		"arc": d.p = [p[0], p[2], p[1]]
		"curve": d.p = [p[0], p[2], p[3], p[1]]
		"text":
			d.merge(text)
			d.merge({ "text": words, "align": [0, 0] })
			d.erase("width")
		"text_box":
			var area := Rect2(at[0], Vector2.ZERO).expand(at[1])
			d.merge(text)
			d.merge({ "p": [PcbBoard.arr(area.position), PcbBoard.arr(area.end)], "text": words, "align": [-1, -1], "margins": [0.75, 0.75, 0.75, 0.75], "border": true }, true)
		"table":
			var area := Rect2(at[0], Vector2.ZERO).expand(at[1])
			var many := Vector2i(maxi(1, roundi(area.size.x / (look.size * 10))), maxi(1, roundi(area.size.y / (look.size * 3))))
			var cell := area.size / Vector2(many)
			d.merge(text)
			d.merge({ "p": [], "cells": [], "columns": many.x, "align": [-1, -1], "margins": [0.75, 0.75, 0.75, 0.75], "lines": [true, true, true, true] }, true)
			for r in many.y: for c in many.x:
				d.p.append_array([PcbBoard.arr(area.position + Vector2(c, r) * cell), PcbBoard.arr(area.position + Vector2(c + 1, r + 1) * cell)])
				d.cells.append("")
		_ when what in DIMENSIONS: return _dimension(what, at, d, text, words)
	return d

static func _dimension(kind: String, at: Array, d: Dictionary, text: Dictionary, words: String) -> Dictionary:
	d.merge(text)
	d.merge(Dimension.STYLE)
	d.merge({ "shape": "dimension", "kind": kind }, true)
	match kind:
		"aligned", "orthogonal":
			var a: Vector2 = at[0]
			var b: Vector2 = at[1]
			var from_middle: Vector2 = (at[2] - (a + b) / 2).abs() - (b - a).abs() / 2
			d.p.resize(2)
			d.upright = kind == "orthogonal" and from_middle.x > from_middle.y
			d.height = snappedf(Dimension.height_at(d, at[2]), 1e-4)
		"radial":
			d.before = "R "
			d.place = 2
		"leader":
			d.own = words
			d.place = 2
			var end: Vector2 = at[1]
			d.p.append(PcbBoard.arr(end + Vector2(signf(end.x - at[0].x) * (StrokeFont.width(words) / 2 + 1) * d.size[0], 0)))
	return d

@tool
class_name Wire
extends Line2D
## A wire. It connects to every pin or wire end that touches it, as in KiCad.

const HALO := Color(0, 0.404, 0.753, 0.6)
const LIT := Color(1, 0.35, 0.9, 0.75)

var net := -1
var selected := false:
	set(v):
		selected = v
		_show_halo()
## Under the mouse.
var hovered := false:
	set(v):
		if v == hovered: return
		hovered = v
		_show_halo()

## On the net that is highlighted.
var lit := false:
	set(v):
		if v == lit: return
		lit = v
		_show_halo()

## Turns a wire that was moved as a node in the Godot editor into plain sheet coordinates.
func bake() -> void:
	points = transform * points
	transform = Transform2D.IDENTITY

func ends() -> Array[Vector2]:
	return [points[0], points[-1]]

func bounds() -> Rect2:
	var r := Rect2(points[0], Vector2.ZERO)
	for p in points: r = r.expand(p)
	return r

## Index of the segment within `reach` of p, or -1.
## The point of the wire that is next to `p`.
func closest(p: Vector2) -> Vector2:
	var best := points[0]
	for i in points.size() - 1:
		var q := Geometry2D.get_closest_point_to_segment(p, points[i], points[i + 1])
		if q.distance_to(p) < best.distance_to(p): best = q
	return best

func segment_at(p: Vector2, reach := 0.5) -> int:
	for i in points.size() - 1:
		if Geometry2D.get_closest_point_to_segment(p, points[i], points[i + 1]).distance_to(p) <= reach: return i
	return -1

## A part of this wire runs along the line from a to b, and does not only touch it.
func lies_along(a: Vector2, b: Vector2) -> bool:
	var way := (b - a).normalized()
	for i in points.size() - 1:
		var p := points[i] - a
		var q := points[i + 1] - a
		if absf(p.cross(way)) < 0.5 and absf(q.cross(way)) < 0.5 \
			and minf(maxf(p.dot(way), q.dot(way)), a.distance_to(b)) - maxf(minf(p.dot(way), q.dot(way)), 0) > 0.5: return true
	return false

func is_end(p: Vector2) -> bool:
	return p.distance_to(points[0]) < 0.5 or p.distance_to(points[-1]) < 0.5

## Moves one end and keeps the wire at right angles.
func move_end(first: bool, to: Vector2) -> void:
	var pts := points.duplicate()
	if not first: pts.reverse()
	var horizontal := absf(pts[0].y - pts[1].y) < 0.5
	var vertical := absf(pts[0].x - pts[1].x) < 0.5
	if pts.size() == 2 and ((horizontal and absf(to.y - pts[1].y) > 0.5) or (vertical and absf(to.x - pts[1].x) > 0.5)):
		var mid := ((to + pts[1]) / 2).snappedf(10.0)
		pts.insert(1, Vector2(mid.x, pts[1].y) if horizontal else Vector2(pts[1].x, mid.y))
		pts.insert(1, pts[1])
	if pts.size() > 2:
		if horizontal: pts[1].y = to.y
		elif vertical: pts[1].x = to.x
	pts[0] = to
	if not first: pts.reverse()
	points = pts
	_show_halo()

## Slides a segment sideways to p. Ends listed in `fixed` (0 first, 1 last) stay put.
func slide(segment: int, p: Vector2, fixed: Array) -> void:
	var pts := points      # a copy: writing to points[i] directly is lost
	var horizontal := is_horizontal(segment)
	if segment == pts.size() - 2 and 1 in fixed: pts.append(pts[-1])
	if segment == 0 and 0 in fixed:
		pts.insert(0, pts[0])
		segment = 1
	for i in [segment, segment + 1]:
		if horizontal: pts[i].y = p.y
		else: pts[i].x = p.x
	points = pts
	_show_halo()

func is_horizontal(segment: int) -> bool:
	return absf(points[segment].y - points[segment + 1].y) < 0.5

## Drops repeated points, points in the middle of a straight run, and stubs where the wire runs past a corner and back.
## A stub that reaches a point of `joined` stays: it connects something.
func simplify(joined: Array = []) -> void:
	points = straight(points, joined)
	_show_halo()

static func straight(way: PackedVector2Array, joined: Array = []) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in way:
		while out.size() > 1:
			var tip := out[-1]
			var back := out[-2]
			if Geometry2D.get_closest_point_to_segment(tip, back, p).distance_to(tip) >= 0.5:
				if absf((tip - back).normalized().cross(p - tip)) >= 0.5 or (tip - back).dot(p - tip) >= 0: break
				var corner := back if back.distance_to(tip) < p.distance_to(tip) else p
				if joined.any(func(j): return j.distance_to(corner) >= 0.5 \
					and Geometry2D.get_closest_point_to_segment(j, corner, tip).distance_to(j) < 0.5): break
			out.resize(out.size() - 1)
		if out.is_empty() or out[-1].distance_to(p) >= 0.5: out.append(p)
	return out

func _show_halo() -> void:
	$Halo.visible = selected or hovered or lit
	$Halo.modulate.a = 1.0 if selected or lit else 0.45
	$Halo.default_color = LIT if lit and not selected else HALO
	$Halo.points = points

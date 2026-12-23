class_name Lasso
## Selecting with a line drawn by hand, as in KiCad: clockwise takes what is fully inside, the other way whatever it touches.

const LEAST := 4.0      ## pixels between two points

static func add(ring: PackedVector2Array, at: Vector2, scale: float) -> PackedVector2Array:
	if ring.is_empty() or ring[-1].distance_to(at) * scale >= LEAST: ring.append(at)
	return ring

## `line`: what is around a thing, closed, or the line that it is.
static func takes(ring: PackedVector2Array, line: PackedVector2Array) -> bool:
	if ring.size() < 3 or line.is_empty(): return false
	var closed := ring + PackedVector2Array([ring[0]])
	var crossed := false
	for i in line.size() - 1:
		for k in closed.size() - 1: if Geometry2D.segment_intersects_segment(line[i], line[i + 1], closed[k], closed[k + 1]) != null: crossed = true
	var inside := Geometry2D.is_point_in_polygon(line[0], ring)
	if _is_clockwise(ring): return inside and not crossed
	return inside or crossed or line.size() > 3 and line[0] == line[-1] and Geometry2D.is_point_in_polygon(ring[0], line)

## As it looks on the screen, where y points down.
static func _is_clockwise(ring: PackedVector2Array) -> bool:
	var area := 0.0
	for i in ring.size(): area += ring[i - 1].cross(ring[i])
	return area > 0

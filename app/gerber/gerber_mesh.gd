class_name GerberMesh
## The objects of a Gerber file as meshes, one for each run of dark or clear ones.

static var _half := {}       # corners -> triangles of the right half of a circle

static func _half_circle(count: int) -> PackedVector2Array:
	if not _half.has(count):
		var out := PackedVector2Array()
		for k in count: out.append_array([Vector2.ZERO, Vector2.from_angle(PI * k / count - PI / 2), Vector2.from_angle(PI * (k + 1) / count - PI / 2)])
		_half[count] = out
	return _half[count]

const BAR: PackedVector2Array = [Vector2(0, -1), Vector2(1, -1), Vector2(1, 1), Vector2(0, -1), Vector2(1, 1), Vector2(0, 1)]

static func add(out: PackedVector2Array, o: Dictionary) -> void:
	if o.has("shape"):
		out.append_array(o.at * o.shape.soup)
		return
	var end := _half_circle(clampi(int(sqrt(o.r) * 16), 3, 24))
	for k in o.pts.size() - 1:
		var a: Vector2 = o.pts[k]
		var b: Vector2 = o.pts[k + 1]
		var way: Vector2 = (b - a).normalized() * o.r if a != b else Vector2(o.r, 0)
		var side := Vector2(-way.y, way.x)
		out.append_array(Transform2D(b - a, side, a) * BAR)
		out.append_array(Transform2D(way, side, b) * end)
		out.append_array(Transform2D(-way, side, a) * end)

## [[mesh, is it dark]]
static func of(objects: Array) -> Array:
	var out := []
	var points := PackedVector2Array()
	for k in objects.size():
		add(points, objects[k])
		if k == objects.size() - 1 or objects[k + 1].dark != objects[k].dark:
			out.append([mesh(points), objects[k].dark])
			points = PackedVector2Array()
	return out

static func mesh(points: PackedVector2Array, kind := Mesh.PRIMITIVE_TRIANGLES) -> ArrayMesh:
	var m := ArrayMesh.new()
	if points.is_empty(): return m
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	data[Mesh.ARRAY_VERTEX] = points
	m.add_surface_from_arrays(kind, data)
	return m

## Only the lines around the objects.
static func outlines(objects: Array) -> ArrayMesh:
	var points := PackedVector2Array()
	for o in objects: for ring in GerberFile.outlines(o): for k in ring.size() - 1: points.append_array([ring[k], ring[k + 1]])
	return mesh(points, Mesh.PRIMITIVE_LINES)

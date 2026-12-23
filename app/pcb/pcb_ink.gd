class_name PcbInk
## Collects the shapes of one color and draws them as a few big pieces: a large board has more shapes than Godot can keep one by one.

# === CONTROL KNOBS ===
const MOST := 60000          ## corners in one piece
const ROUND := 20            ## corners of a circle
const FINE := 0.4            ## mm: the ends of thinner lines are square

static var _circle := range(ROUND).map(func(i): return Vector2.from_angle(TAU * i / ROUND))

var _on: CanvasItem
var _color: Color
var _points := PackedVector2Array()
var _corners := PackedInt32Array()

func _init(on: CanvasItem, color: Color) -> void:
	_on = on
	_color = color

func add(points: PackedVector2Array, corners: PackedInt32Array) -> void:
	if _points.size() + points.size() > MOST: finish()
	var first := _points.size()
	_points.append_array(points)
	if first == 0: _corners.append_array(corners)
	else: for c in corners: _corners.append(first + c)

func outline(points: PackedVector2Array) -> void: for piece in PcbCanvas.triangles(points): add(piece[0], piece[1])

func circle(at: Vector2, radius: float) -> void:
	var ring := PackedVector2Array()
	for p: Vector2 in _circle: ring.append(at + p * radius)
	_fan(ring)

func line(a: Vector2, b: Vector2, width: float) -> void:
	var along := (b - a).normalized() * width / 2
	if along == Vector2.ZERO: along = Vector2(width / 2, 0)
	var across := along.orthogonal()
	if width < FINE: return _fan([a - along + across, b + along + across, b + along - across, a - along - across])
	var ring := PackedVector2Array()
	for i in ROUND / 2 + 1: ring.append(b + across.rotated(PI * i / (ROUND / 2)))
	for i in ROUND / 2 + 1: ring.append(a - across.rotated(PI * i / (ROUND / 2)))
	_fan(ring)

func way(points: PackedVector2Array, width: float) -> void: for i in points.size() - 1: line(points[i], points[i + 1], width)

## A shape of the board, see PcbBoard.
func shape(s: Dictionary) -> void:
	match s.pts.size():
		1: circle(s.pts[0], s.r)
		2: line(s.pts[0], s.pts[1], s.r * 2)
		_: outline(PcbBoard.polygon(s))

func finish() -> void:
	if _corners: RenderingServer.canvas_item_add_triangle_array(_on.get_canvas_item(), _corners, _points, [_color])
	_points = PackedVector2Array()
	_corners = PackedInt32Array()

func _fan(ring: PackedVector2Array) -> void:
	if _points.size() + ring.size() > MOST: finish()
	var first := _points.size()
	_points.append_array(ring)
	for i in range(2, ring.size()):
		_corners.append(first)
		_corners.append(first + i - 1)
		_corners.append(first + i)

class_name BoardPanel
## Several copies of a board in one frame, for a factory that makes and places them together. A slot goes around each copy. Tabs hold it,
## with a row of small holes along the edge of the board where it breaks off. Fiducials in the frame show a machine where the panel lies.

# === CONTROL KNOBS, in mm ===
const TAB := 5.0
const HOLE := 0.5            ## along the edge of the board, and the distance between them
const PITCH := 0.8
const OUTWARD := 0.1         ## how far the middle of the holes is outside the board: what stays of the tab does not stick out much
const MARK := 1.0            ## a fiducial, and the opening of the mask around it
const MARK_OPENING := 2.0
const FIRST := { "columns": 2, "rows": 2, "gap": 2.0, "frame": 8.0, "tabs": 1, "marks": true }

var size := Vector2.ZERO
var shifts := []             ## from the place on the board to that on the panel, of each copy
var slots := []              ## what is milled away around the copies
var holes := []              ## Vector2, without copper
var marks := []              ## Vector2
var problem := ""

static var _cutter := TrackRouter.new()

## `numbers`: as FIRST. `tabs`: on each of the four sides of a copy.
static func of(board: PcbBoard, numbers: Dictionary) -> BoardPanel:
	var out := BoardPanel.new()
	if board.outline.size() < 3:
		out.problem = "Draw the board outline first"
		return out
	var n := FIRST.merged(numbers, true)
	var one := PcbBoard.box({ "pts": board.outline, "r": 0.0 })
	var step: Vector2 = one.size + Vector2.ONE * n.gap
	var opening := Rect2(Vector2.ONE * n.frame, step * Vector2(n.columns, n.rows) + Vector2.ONE * n.gap)
	out.size = opening.size + Vector2.ONE * 2 * n.frame
	var tabs := []
	var bites := []
	for side in 4: for k in int(n.tabs): _add_tab(board.outline, one, side, (k + 0.5) / n.tabs, n, tabs, bites)
	var cuts := []
	for y in int(n.rows): for x in int(n.columns):
		var shift: Vector2 = opening.position + Vector2.ONE * n.gap + step * Vector2(x, y) - one.position
		out.shifts.append(shift)
		var move := Transform2D(0, shift)
		for pts in [board.outline] + tabs: cuts.append({ "pts": move * pts, "r": 0.0 })
		for b in bites: out.holes.append(b + shift)
	var got := _cutter.pour(PcbBoard.corners(opening), 0.0, cuts, [])
	out.problem = got.problem
	out.slots = got.areas
	if n.marks:
		var in_frame: Vector2 = Vector2.ONE * n.frame / 2
		# Three, not four: then a panel that lies the wrong way round is noticed.
		for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1)]: out.marks.append(in_frame + corner * (out.size - 2 * in_frame))
	return out

## side: 0 above, 1 right, 2 below, 3 left. `part`: where along it, from 0 to 1.
static func _add_tab(outline: PackedVector2Array, one: Rect2, side: int, part: float, n: Dictionary, tabs: Array, bites: Array) -> void:
	var out: Vector2 = [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT][side]
	var along := Vector2(absf(out.y), absf(out.x))
	var long := one.size.dot(along)
	var half := minf(TAB, long / n.tabs * 0.6) / 2
	var middle := one.position + along * long * part + Vector2(maxf(out.x, 0), maxf(out.y, 0)) * one.size
	# The edge of the board need not be straight: each hole looks for it.
	var deep := func(at: float) -> float:
		var from := middle + along * at + out
		var reach := one.size.dot(out.abs()) + 2
		var least := INF
		for line in Geometry2D.intersect_polyline_with_polygon([from, from - out * reach], outline): for p in line: least = minf(least, (from - p).dot(out) - 1)
		return least
	var most := 0.0
	for k in 9:
		var d: float = deep.call(lerpf(-half, half, k / 8.0))
		if d < INF: most = maxf(most, d)
	var a := middle - along * half - out * (most + 0.1)
	var b := middle + along * half - out * (most + 0.1)
	var far: Vector2 = out * (most + 0.2 + n.gap)
	tabs.append(PackedVector2Array([a, b, b + far, a + far]))
	var count := floori(2 * half / PITCH)
	for k in count + 1:
		var at := (k - count / 2.0) * PITCH
		var d: float = deep.call(at)
		if d < INF: bites.append(middle + along * at - out * (d - OUTWARD))

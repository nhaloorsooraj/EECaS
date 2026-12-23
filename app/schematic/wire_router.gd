class_name WireRouter
## Finds a right-angled way for a wire on the 10 px grid: around bodies, never over foreign pins or wire ends,
## and across foreign wires only straight.

const GRID := 10.0
const WAYS: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN, Vector2i.UP]
const BEND := 4
const CROSS := 3
const BODY := 25               # a way through a body is the last resort
const LIMIT := 15000           # points looked at before giving up

var _body := {}                # cell -> true
var _closed := {}              # cell: a foreign pin, wire end or corner
var _lines := {}               # cell -> 1 a foreign wire runs across, 2 up and down, 3 both

static func cell(p: Vector2) -> Vector2i: return Vector2i((p / GRID).round())

## `own` are the pins and wires of the net that is being joined.
func _init(sheet: Sheet, own: Array) -> void:
	for p: PartNode in sheet.parts():
		var area := p.bounds().grow(-1)
		for x in range(ceili(area.position.x / GRID), floori(area.end.x / GRID) + 1):
			for y in range(ceili(area.position.y / GRID), floori(area.end.y / GRID) + 1): _body[Vector2i(x, y)] = true
	for pin in sheet.pins(): if pin not in own: _closed[cell(pin.sheet_position())] = true
	for w: Wire in sheet.wires():
		if w in own: continue
		for p in w.points: _closed[cell(p)] = true
		for i in w.points.size() - 1:
			var kind := 1 if w.is_horizontal(i) else 2
			for c in cells_between(w.points[i], w.points[i + 1]): _lines[c] = _lines.get(c, 0) | kind

static func cells_between(a: Vector2, b: Vector2) -> Array[Vector2i]:
	var from := cell(a)
	var to := cell(b)
	var out: Array[Vector2i] = []
	var n := maxi(absi(to.x - from.x), absi(to.y - from.y))
	for i in n + 1: out.append(Vector2i((Vector2(from).lerp(Vector2(to), float(i) / maxi(n, 1))).round()))
	return out

## `starts` and `goals` map cells to the way they point (Vector2i.ZERO for any). Returns corners, or nothing.
func route(starts: Dictionary, goals: Dictionary) -> PackedVector2Array:
	var queue := {}            # cost -> [[cell, way, steps so far]]
	var best := {}             # [cell, way] -> cost
	var from := {}
	var corner := Vector2i(1 << 20, 1 << 20)
	var far := -corner
	for g in goals:
		corner = corner.min(g)
		far = far.max(g)
	var guess := func(c: Vector2i) -> int:
		return maxi(0, maxi(corner.x - c.x, c.x - far.x)) + maxi(0, maxi(corner.y - c.y, c.y - far.y))
	for s in starts:
		for way in 4:
			var penalty := 0 if starts[s] in [Vector2i.ZERO, WAYS[way]] else 2 * BEND
			var key := Vector3i(s.x, s.y, way)
			best[key] = penalty
			queue.get_or_add(penalty + guess.call(s), []).append([key, penalty])
	var rank := 0
	var highest: int = queue.keys().max() if queue else -1
	var seen := 0
	while rank <= highest:
		if not queue.get(rank):
			rank += 1
			continue
		var entry: Array = queue[rank].pop_back()
		var key: Vector3i = entry[0]
		var cost: int = entry[1]
		if best[key] < cost: continue
		var at := Vector2i(key.x, key.y)
		if goals.has(at) and not starts.has(at): return _way_back(key, from)
		seen += 1
		if seen > LIMIT: break
		for way in 4:
			if WAYS[way] == -WAYS[key.z]: continue
			var bend := way != key.z
			if bend and _lines.has(at): continue               # corners do not sit on foreign wires
			var next := at + WAYS[way]
			if _closed.has(next) or _lines.get(next, 0) & (1 if way < 2 else 2): continue
			var more := 1 + (BEND if bend else 0) + (CROSS if _lines.has(next) else 0)
			if _body.has(next) and not goals.has(next): more += BODY
			if goals.has(next):
				if _lines.has(next): continue
				if goals[next] != Vector2i.ZERO and goals[next] != -WAYS[way]: more += 2 * BEND
			var to := Vector3i(next.x, next.y, way)
			if best.get(to, 1 << 30) <= cost + more: continue
			best[to] = cost + more
			from[to] = key
			var total: int = cost + more + guess.call(next)
			queue.get_or_add(total, []).append([to, cost + more])
			highest = maxi(highest, total)
			rank = mini(rank, total)
	return PackedVector2Array()

static func _way_back(key: Vector3i, from: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	while true:
		out.append(Vector2(key.x, key.y) * GRID)
		if not from.has(key): break
		key = from[key]
	out.reverse()
	return out

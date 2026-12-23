class_name Arrange
## Puts selected things of the board in their places: in line, evenly spread, in a grid or circle, in groups. `what` is a selection as in PcbCanvas.

const LISTS := { "track": "tracks", "via": "vias", "zone": "zones", "drawing": "drawings", "handle": "drawings", "pad": "pads" }
const SIDES := ["left", "middle", "right", "top", "center", "bottom"]

static func thing(board: PcbBoard, s: Array) -> Dictionary:
	if s[0] == "part": return board.parts[s[1]]
	return board.get(LISTS[s[0]])[s[1]] if LISTS.has(s[0]) else {}

static func all(board: PcbBoard) -> Array:
	var out := board.parts.keys().map(func(r): return ["part", r])
	for kind in ["track", "via", "zone", "drawing", "pad"]: out.append_array(range(board.get(LISTS[kind]).size()).map(func(i): return [kind, i]))
	return out

static func box(board: PcbBoard, s: Array) -> Rect2:
	var t := thing(board, s)
	match s[0]:
		"part": return board.box_of(s[1])
		"track": return PcbBoard.box(PcbBoard.line_shape(PcbBoard.vec(t.a), PcbBoard.vec(t.b), t.width))
		"pad": return PcbBoard.box(PcbBoard.pad_shape(t, Transform2D.IDENTITY))
		"via": return Rect2(PcbBoard.vec(t.at), Vector2.ZERO).grow(t.size / 2)
		"zone": return PcbBoard.box({ "pts": PcbBoard.points(t.pts), "r": 0.0 })
	return PcbArt.bounds(t)

static func box_of_all(board: PcbBoard, what: Array) -> Rect2: return what.map(func(s): return box(board, s)).reduce(func(a, b): return a.merge(b))

## Moves one thing. Tracks that are joined to it follow.
static func shift(board: PcbBoard, s: Array, by: Vector2) -> void:
	if by.is_zero_approx(): return
	var hold := board.take_hold([s])
	_put(thing(board, s), s[0], Transform2D(0, by))
	board.carry(hold, by)
	board.update(false)

## Tracks are left to PcbBoard.carry.
static func _put(t: Dictionary, kind: String, by: Transform2D, tracks := false) -> void:
	var move := func(p: Array) -> Array: return PcbBoard.arr(by * PcbBoard.vec(p))
	var turned := -rad_to_deg(by.get_rotation())
	match kind:
		"part", "via", "pad":
			t.at = move.call(t.at)
			if kind != "via": t.angle = fposmod(snappedf(t.angle + turned, 0.001), 360)
		"zone":
			t.pts = t.pts.map(move)
			t.erase("filled")
		"track": if tracks: for key in ["a", "b", "mid"]: if t.has(key): t[key] = move.call(t[key])
		_:
			if t.shape == "rect" and fmod(absf(turned), 90) > 0.01: t.merge({ "shape": "poly", "p": PcbBoard.corners(Rect2(PcbBoard.vec(t.p[0]), PcbBoard.vec(t.p[1]) - PcbBoard.vec(t.p[0])).abs()) }, true)
			t.p = Array(t.p).map(func(p): return PcbBoard.arr(by * (p if p is Vector2 else PcbBoard.vec(p))))
			if t.has("angle"): t.angle = fposmod(snappedf(t.angle + turned, 0.001), 360)

## Turns all as one.
static func turn(board: PcbBoard, what: Array, by: float) -> void:
	var around := box_of_all(board, what).get_center().snappedf(0.01)
	var t := Transform2D(0, around) * Transform2D(-deg_to_rad(by), Vector2.ZERO) * Transform2D(0, -around)
	var hold := board.take_hold(what.filter(func(s): return s[0] == "part"))
	var own := what.filter(func(s): return s[0] == "track").map(func(s): return s[1])
	var turned := {}
	for s in what:
		if s[0] in ["drawing", "handle"] and is_equal_approx(absf(by), 90): PcbArt.turn(thing(board, s), around, by > 0)
		elif s[0] != "track": _put(thing(board, s), s[0], t)
	for i in own:
		turned[i] = board.tracks[i].duplicate(true)
		_put(turned[i], "track", t, true)
	board.carry(hold)
	for i in own: board.tracks[i] = turned[i]

## `side` as in SIDES. A locked thing is what the others go to, or else the one that is furthest out.
static func align(board: PcbBoard, what: Array, side: String) -> void:
	if what.size() < 2: return
	var down := side in ["top", "center", "bottom"]
	var at := func(r: Rect2) -> float:
		var part: float = { "left": 0.0, "top": 0.0, "middle": 0.5, "center": 0.5 }.get(side, 1.0)
		return lerpf(r.position.y, r.end.y, part) if down else lerpf(r.position.x, r.end.x, part)
	var fixed := what.filter(func(s): return thing(board, s).get("locked", false))
	var to: float = at.call(box(board, fixed[0]) if fixed else box_of_all(board, what))
	for s in what:
		if s in fixed: continue
		var by: float = to - at.call(box(board, s))
		shift(board, s, Vector2(0, by) if down else Vector2(by, 0))

## The same space between all of them. The first and the last stay.
static func spread(board: PcbBoard, what: Array, down: bool) -> void:
	if what.size() < 3: return
	var axis := 1 if down else 0
	var row := what.duplicate()
	row.sort_custom(func(a, b): return box(board, a).get_center()[axis] < box(board, b).get_center()[axis])
	var boxes := row.map(func(s): return box(board, s))
	var space: float = boxes[-1].end[axis] - boxes[0].position[axis]
	for b in boxes: space -= b.size[axis]
	space /= row.size() - 1
	var at: float = boxes[0].end[axis] + space
	for k in range(1, row.size() - 1):
		var by := Vector2.ZERO
		by[axis] = at - boxes[k].position[axis]
		shift(board, row[k], by)
		at += boxes[k].size[axis] + space

static func grid(columns: int, rows: int, step: Vector2) -> Array:
	var out := []
	for r in rows: for c in columns: out.append(Transform2D(0, Vector2(c, r) * step))
	return out

## `sweep` is the angle from the first to the last, 360 is a full circle.
static func circle(count: int, middle: Vector2, sweep: float) -> Array:
	var each := deg_to_rad(sweep) / (count if is_equal_approx(absf(sweep), 360) else maxi(1, count - 1))
	return range(count).map(func(i): return Transform2D(0, middle) * Transform2D(-each * i, Vector2.ZERO) * Transform2D(0, -middle))

## Parts are in the schematic, so they are only put into the pattern, one at each place. All else is copied. The new selection.
static func pattern(board: PcbBoard, what: Array, places: Array) -> Array:
	var parts := what.filter(func(s): return s[0] == "part")
	parts.sort_custom(func(a, b): return a[1].naturalnocasecmp_to(b[1]) < 0)
	if parts:
		var first: Dictionary = board.parts[parts[0][1]].duplicate(true)
		for k in mini(parts.size(), places.size()):
			var hold := board.take_hold([parts[k]])
			var p: Dictionary = board.parts[parts[k][1]]
			p.at = first.at
			p.angle = first.angle
			_put(p, "part", places[k])
			board.carry(hold)
			board.update(false)
	return what + copy(board, what, places.slice(1))

static func copy(board: PcbBoard, what: Array, places: Array) -> Array:
	var out := []
	for place in places:
		var groups := {}
		var last: int = board.pads.reduce(func(n, p): return maxi(n, p.number.to_int()), 0)
		for s in what:
			if s[0] == "part" or not LISTS.has(s[0]): continue
			var new := thing(board, s).duplicate(true)
			new.erase("id")
			new.erase("locked")
			if s[0] == "pad" and new.number.is_valid_int():      # they are counted on
				last += 1
				new.number = str(last)
			if new.has("group"): new.group = groups.get_or_add(new.group, Sexpr.new_id())
			_put(new, s[0], place, true)
			var list: Array = board.get(LISTS[s[0]])
			list.append(new)
			out.append(["drawing" if s[0] == "handle" else s[0], list.size() - 1])
	return out

# ---- Groups and locks ----
static func with_groups(board: PcbBoard, what: Array) -> Array:
	var groups := {}
	for s in what: if thing(board, s).has("group"): groups[thing(board, s).group] = true
	return what + all(board).filter(func(s): return s not in what and groups.has(thing(board, s).get("group", ""))) if groups else what

static func group(board: PcbBoard, what: Array, on: bool) -> void:
	var id := Sexpr.new_id()
	for s in what:
		if on: thing(board, s).group = id
		else: thing(board, s).erase("group")

static func lock(board: PcbBoard, what: Array, on: bool) -> void:
	for s in what:
		if on: thing(board, s).locked = true
		else: thing(board, s).erase("locked")

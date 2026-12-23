class_name Constraints
## Rules between drawings that hold when one of them is moved: parallel, the same length, joined ends and so on.
##
## One is { type, of: [[id of a drawing, feature], ...], value } with KiCad's names. A feature is "whole", "start", "end" or "center".
## KiCad 10 has none of its own yet, so they are kept in a property of the board that it does not touch.

# === CONTROL KNOBS ===
const EXACT := 0.0005        ## mm that count as fulfilled
const ROUNDS := 40
const HEAVY := 0.02          ## how much what was just moved gives way, compared to the others

const PROPERTY := "EECaS constraints"
## As in the list of the ribbon: [type, mark on the board]
const TYPES := [["horizontal", "H"], ["vertical", "V"], ["parallel", "//"], ["perpendicular", "L"], ["collinear", "--"], ["equal", "="], ["coincident", "o"], ["concentric", "(o)"],
	["tangent", "T"], ["point_on_line", "-o-"], ["midpoint", "-m-"], ["fixed_length", "mm"], ["angular_dimension", "<"], ["fixed_position", "x"]]

# ---- Making them ----
## What `type` means for these drawings, or a text that says what to select.
static func make(board: PcbBoard, type: String, which: Array) -> Variant:
	var lines := which.filter(func(d): return d.shape == "line")
	var round_ones := which.filter(func(d): return d.shape in ["circle", "arc"])
	var points := which.filter(func(d): return d.shape == "point")
	var all := func(list: Array, feature := "whole") -> Array: return list.map(func(d): return [_id(d), feature])
	match type:
		"horizontal", "vertical":
			if lines.size() == which.size() and lines: return lines.map(func(l): return { "type": type, "of": all.call([l]) })
			return "Select lines"
		"parallel", "perpendicular", "collinear", "angular_dimension":
			if lines.size() < 2 or lines.size() != which.size() or type in ["perpendicular", "angular_dimension"] and lines.size() > 2: return "Select two lines"
			return range(1, lines.size()).map(func(i):
				var c := { "type": type, "of": all.call([lines[0], lines[i]]) }
				if type == "angular_dimension": c.value = snappedf(rad_to_deg(_way(lines[0]).angle_to(_way(lines[i]))), 0.001)
				return c)
		"equal":
			var same: Array = lines if lines.size() == which.size() else round_ones if round_ones.size() == which.size() else []
			if same.size() < 2: return "Select lines, or circles and arcs"
			return range(1, same.size()).map(func(i): return { "type": "equal_length" if same == lines else "equal_radius", "of": all.call([same[0], same[i]]) })
		"coincident":
			if which.size() != 2 or not which.all(func(d): return d.shape in ["line", "arc", "point"]): return "Select two lines, arcs or points"
			var best := []
			var least := INF
			for a in _ends(which[0]): for b in _ends(which[1]):
				var far := feature(which[0], a).distance_to(feature(which[1], b))
				if far < least:
					least = far
					best = [a, b]
			return [{ "type": type, "of": [[_id(which[0]), best[0]], [_id(which[1]), best[1]]] }]
		"concentric":
			if round_ones.size() < 2 or round_ones.size() != which.size(): return "Select circles or arcs"
			return range(1, which.size()).map(func(i): return { "type": type, "of": all.call([which[0], which[i]], "center") })
		"tangent":
			if which.size() != 2 or round_ones.is_empty() or lines.size() + round_ones.size() != 2: return "Select a line and a circle, or two circles"
			var c := { "type": type, "of": all.call(lines + round_ones) }
			if lines.is_empty(): c.inside = feature(which[0], "center").distance_to(feature(which[1], "center")) < maxf(_radius(which[0]), _radius(which[1]))
			return [c]
		"point_on_line", "midpoint":
			if which.size() != 2 or lines.size() != 1 or round_ones.size() + points.size() != 1: return "Select a line and a circle, arc or point"
			return [{ "type": type, "of": [[_id((round_ones + points)[0]), "center"], [_id(lines[0]), "whole"]] }]
		"fixed_length":
			if which.is_empty() or lines.size() + round_ones.size() != which.size(): return "Select lines, circles or arcs"
			return which.map(func(d): return { "type": "fixed_length" if d.shape == "line" else "fixed_radius", "of": all.call([d]), "value": snappedf(_size(d), 0.0001) })
		"fixed_position":
			if which.is_empty(): return "Select drawings"
			return which.map(func(d): return { "type": type, "of": all.call([d]), "at": d.p.duplicate(true) })
	return "Unknown"

static func _id(d: Dictionary) -> String:
	if not d.get("id"): d.id = Sexpr.new_id()
	return d.id

## Without those whose drawing is gone.
static func tidy(board: PcbBoard) -> void:
	if board.constraints.is_empty(): return
	var there := {}
	for d in board.drawings: there[d.get("id", "")] = true
	board.constraints = board.constraints.filter(func(c): return c.of.all(func(m): return there.has(m[0])))

static func of_drawings(board: PcbBoard, which: Array) -> Array:
	var ids := which.map(func(d): return d.get("id", "-"))
	return board.constraints.filter(func(c): return c.of.any(func(m): return m[0] in ids))

## Its size was typed in: that is the size it keeps from now on.
static func keep_size(board: PcbBoard, d: Dictionary) -> void:
	for c in of_drawings(board, [d]): if c.type in ["fixed_length", "fixed_radius"]: c.value = snappedf(_size(d), 0.0001)

static func mark(c: Dictionary) -> String:
	var type: String = { "equal_length": "equal", "equal_radius": "equal", "fixed_radius": "fixed_length" }.get(c.type, c.type)
	var at := TYPES.find_custom(func(t): return t[0] == type)
	return TYPES[at][1] if at >= 0 else "?"

# ---- Geometry ----
static func _ends(d: Dictionary) -> Array: return ["center"] if d.shape == "point" else ["start", "end"]
static func _way(d: Dictionary) -> Vector2: return PcbBoard.vec(d.p[1]) - PcbBoard.vec(d.p[0])
static func _size(d: Dictionary) -> float: return _way(d).length() if d.shape == "line" else _radius(d)
static func _radius(d: Dictionary) -> float: return PcbBoard.vec(d.p[0]).distance_to(PcbBoard.vec(d.p[1]) if d.shape == "circle" else feature(d, "center"))

static func feature(d: Dictionary, name: String) -> Vector2:
	if name == "start": return PcbBoard.vec(d.p[0])
	if name == "end": return PcbBoard.vec(d.p[-1])
	if d.shape != "arc": return PcbBoard.vec(d.p[0])
	var a := PcbBoard.vec(d.p[0])      # the middle of the circle through three points
	var b := PcbBoard.vec(d.p[1]) - a
	var c := PcbBoard.vec(d.p[2]) - a
	var twice := 2 * b.cross(c)
	if absf(twice) < 1e-6: return a + b
	return a + Vector2(c.y * b.length_squared() - b.y * c.length_squared(), b.x * c.length_squared() - c.x * b.length_squared()) / twice

## How far it is from being fulfilled, in mm.
static func _errors(c: Dictionary, by_id: Dictionary) -> Array:
	var a: Dictionary = by_id[c.of[0][0]]
	var b: Dictionary = by_id[c.of[-1][0]]
	match c.type:
		"horizontal": return [_way(a).y]
		"vertical": return [_way(a).x]
		"parallel": return [_way(a).normalized().cross(_way(b))]
		"perpendicular": return [_way(a).normalized().dot(_way(b))]
		"collinear":
			var along := _way(a).normalized()
			return [along.cross(PcbBoard.vec(b.p[0]) - PcbBoard.vec(a.p[0])), along.cross(PcbBoard.vec(b.p[1]) - PcbBoard.vec(a.p[0]))]
		"equal_length", "equal_radius": return [_size(a) - _size(b)]
		"fixed_length", "fixed_radius": return [_size(a) - c.value]
		"angular_dimension": return [wrapf(_way(a).angle_to(_way(b)) - deg_to_rad(c.value), -PI, PI) * _size(b)]
		"coincident", "concentric":
			var off := feature(a, c.of[0][1]) - feature(b, c.of[1][1])
			return [off.x, off.y]
		"midpoint":
			var off := feature(a, "center") - (PcbBoard.vec(b.p[0]) + PcbBoard.vec(b.p[1])) / 2
			return [off.x, off.y]
		"point_on_line": return [_way(b).normalized().cross(feature(a, "center") - PcbBoard.vec(b.p[0]))]
		"tangent":
			if a.shape == "line": return [absf(_way(a).normalized().cross(feature(b, "center") - PcbBoard.vec(a.p[0]))) - _radius(b)]
			var far := feature(a, "center").distance_to(feature(b, "center"))
			return [far - (absf(_radius(a) - _radius(b)) if c.get("inside") else _radius(a) + _radius(b))]
		"fixed_position":
			var out := []
			for i in a.p.size(): out.append_array([a.p[i][0] - c.at[i][0], a.p[i][1] - c.at[i][1]])
			return out
	return []

# ---- Solving ----
## Moves the drawings so that all constraints hold, and those of `moved` as little as possible. False if there is no way: then nothing changes.
static func solve(board: PcbBoard, moved := []) -> bool:
	if board.constraints.is_empty(): return true
	var by_id := {}
	for d in board.drawings: if d.get("id"): by_id[d.id] = d
	var left: Array = board.constraints.duplicate()
	var fine := true
	while left:      # those that share drawings belong together
		var group := [left.pop_back()]
		var ids := {}
		var grown := true
		while grown:
			grown = false
			for c in group: for m in c.of: ids[m[0]] = true
			for c in left.duplicate(): if c.of.any(func(m): return ids.has(m[0])):
				group.append(c)
				left.erase(c)
				grown = true
		fine = _solve_group(group, ids.keys().map(func(id): return by_id[id]), by_id, moved) and fine
	return fine

static func _solve_group(group: Array, things: Array, by_id: Dictionary, moved: Array) -> bool:
	const STEP := 0.01
	var now := func() -> Array:
		var out := []
		for c in group: out.append_array(_errors(c, by_id))
		return out
	var worst := func(list: Array) -> float: return list.reduce(func(m, e): return maxf(m, absf(e)), 0.0)
	var errors: Array = now.call()
	if worst.call(errors) < EXACT: return true
	var before := things.map(func(d): return d.p.duplicate(true))
	for round_now in ROUNDS:
		# One row for each number that may change: how the errors follow it, times how easily it gives way.
		var rows := []
		for d in things:
			var ease: float = HEAVY if moved.any(func(m): return is_same(m, d)) else 1.0
			for point in d.p: for k in 2:
				var was: float = point[k]
				point[k] = was + STEP
				var there: Array = now.call()
				point[k] = was - STEP
				var back: Array = now.call()
				point[k] = was
				rows.append([point, k, ease, range(errors.size()).map(func(i): return (there[i] - back[i]) / (2 * STEP))])
		# The smallest change that takes the errors away: J W J' x = errors.
		var n := errors.size()
		var system := []
		for i in n:
			var line := []
			for j in n: line.append(rows.reduce(func(sum, r): return sum + r[2] * r[3][i] * r[3][j], 0.0) + (1e-7 if i == j else 0.0))
			system.append(line + [errors[i]])
		var x := _eliminate(system)
		for r in rows:
			var by := 0.0
			for i in n: by += r[3][i] * x[i]
			r[0][r[1]] -= clampf(by * r[2], -20.0, 20.0)
		errors = now.call()
		if worst.call(errors) < EXACT / 5: break
	if worst.call(errors) < EXACT:
		for d in things: d.p = d.p.map(func(p): return [snappedf(p[0], 1e-4), snappedf(p[1], 1e-4)])
		return true
	for i in things.size(): things[i].p = before[i]
	return false

## Gauss. A row that says nothing new gets 0.
static func _eliminate(m: Array) -> Array:
	var n := m.size()
	for i in n:
		var best := i
		for k in range(i, n): if absf(m[k][i]) > absf(m[best][i]): best = k
		var row: Array = m[best]
		m[best] = m[i]
		m[i] = row
		if absf(row[i]) < 1e-12: continue
		for k in n:
			if k == i or m[k][i] == 0: continue
			var by: float = m[k][i] / row[i]
			for j in range(i, n + 1): m[k][j] -= by * row[j]
	return range(n).map(func(i): return m[i][n] / m[i][i] if absf(m[i][i]) >= 1e-12 else 0.0)

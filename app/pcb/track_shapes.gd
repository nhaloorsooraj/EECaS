class_name TrackShapes
## Teardrops, where a track gets wider into its pad or via, and round corners. The sizes are KiCad's own (pcbnew/teardrop).

const LENGTH := [0.5, 1.0]        ## of a teardrop: part of the pad's size, and mm at most
const HEIGHT := [1.0, 2.0]
const LEAST_STEP := 0.9           ## a track that is wider than this part of the pad needs none
const FIRST := 30000              ## priority

## Makes them anew for all pads and vias with a hole, and for other pads.
static func teardrops(board: PcbBoard, on: bool) -> void:
	board.zones = board.zones.filter(func(z): return not z.has("teardrop"))
	if not on: return
	var ends := board.items.filter(func(i): return i.kind != "track" and not i.get("pad", {}).get("plain", false))
	for i in ends:
		for t in board.near(i.box):
			if t.kind != "track" or not t.layers & i.layers or t.net != board.net_name(i) or t.net == "": continue
			var track: Dictionary = board.tracks[t.index]
			if track.has("mid"): continue
			var a := PcbBoard.vec(track.a)
			var b := PcbBoard.vec(track.b)
			for way in [[a, b], [b, a]]:
				if not _is_in(i.shape, way[0]) or _is_in(i.shape, way[1]): continue
				var pts := _teardrop(i, way[0], way[1], track.width)
				if pts and not board.in_the_way({ "pts": pts, "r": 0.0 }, track.layer, t.net, i.group):
					board.zones.append({ "layer": track.layer, "pad": "", "net": board.file_name(t.net), "pts": Array(pts).map(PcbBoard.arr), "teardrop": true, "connect": "yes", "priority": FIRST, "clearance": 0.0, "least": 0.0254 })

static func _is_in(shape: Dictionary, p: Vector2) -> bool: return PcbBoard.gap({ "pts": PackedVector2Array([p]), "r": 0.0 }, shape) <= 0

static func _teardrop(i: Dictionary, from: Vector2, to: Vector2, width: float) -> PackedVector2Array:
	var along := (to - from).normalized()
	var across := along.orthogonal()
	var high := 2 * minf(_reach(i.shape, i.at, across), _reach(i.shape, i.at, -across))
	if width >= high * LEAST_STEP: return []
	high = minf(high * HEIGHT[0], HEIGHT[1])
	var edge := _reach(i.shape, from, along)
	var length := minf(minf(high * LENGTH[0], LENGTH[1]), from.distance_to(to) - edge)
	if length < 0.05: return []
	var tip := from + along * (edge + length)
	return [tip + across * width / 2, i.at + across * high / 2, i.at - along * 0.01, i.at - across * high / 2, tip - across * width / 2]

## How far a pad goes from a point into a direction.
static func _reach(shape: Dictionary, at: Vector2, way: Vector2) -> float:
	var far := 0.0
	for line in Geometry2D.intersect_polyline_with_polygon([at, at + way * 100], PcbBoard.polygon(shape)): for p in line: far = maxf(far, p.distance_to(at))
	return far

## Puts arcs in the corners of these tracks. Where a pad, a via or a third track is, the corner stays. The number of new arcs.
static func round_corners(board: PcbBoard, which: Array, radius: float) -> int:
	var ends := {}
	for i in board.tracks.size():
		var t: Dictionary = board.tracks[i]
		for key in ["a", "b"]: ends.get_or_add([t.layer, t[key]], []).append([i, key])
	var made := []
	var lengths := {}      # as they were, so that both ends of a track get their share
	for i in which: lengths[i] = PcbBoard.vec(board.tracks[i].a).distance_to(PcbBoard.vec(board.tracks[i].b))
	for at in ends:
		var two: Array = ends[at]
		if two.size() != 2 or two[0][0] not in which or two[1][0] not in which: continue
		var s: Dictionary = board.tracks[two[0][0]]
		var t: Dictionary = board.tracks[two[1][0]]
		var corner := PcbBoard.vec(at[1])
		if s.has("mid") or t.has("mid") or s.width != t.width: continue
		if board.near(Rect2(corner, Vector2.ZERO)).any(func(i): return i.kind != "track" and i.layers & at[0] and _is_in(i.shape, corner)): continue
		var ways := two.map(func(e): return (PcbBoard.vec(board.tracks[e[0]]["b" if e[1] == "a" else "a"]) - corner).normalized())
		var half := absf(ways[0].angle_to(ways[1])) / 2
		if half < 0.05 or half > PI / 2 - 0.01: continue
		var back := minf(radius / tan(half), minf(lengths[two[0][0]], lengths[two[1][0]]) * 0.499)
		var r := back * tan(half)
		var middle: Vector2 = corner + (ways[0] + ways[1]).normalized() * r / sin(half)
		var arc := { "layer": s.layer, "width": s.width, "a": PcbBoard.arr(corner + ways[0] * back), "b": PcbBoard.arr(corner + ways[1] * back), "mid": PcbBoard.arr(middle + (corner - middle).normalized() * r) }
		if s.has("net"): arc.net = s.net
		s[two[0][1]] = arc.a
		t[two[1][1]] = arc.b
		made.append(arc)
	board.tracks.append_array(made)
	return made.size()

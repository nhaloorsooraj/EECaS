class_name RuleTable
## What one's own rules (BoardRules) and the net classes ask for, worked out once for the routers: they know numbers, no conditions.
## Copper for which all conditions have the same answer is one family. A place is 0, or 1 + an area that the rules name.
## What a rule asks about a single track, such as its width, is taken from the usual one. The rule check looks at the finished tracks.

# === CONTROL KNOBS ===
const MOST_FAMILIES := 40
const MOST_STATES := 160      ## families times places: the table has the square of that
const MOST_WIDTHS := 8
const MOST_AREAS := 40

var places := []              ## the areas: { title, layer, pts }
var families := []            ## one piece of copper of each
var of_item := PackedInt32Array()      ## family of each item of the board
var of_net := {}              ## net -> [family of its tracks, of its vias]
var layers := []              ## sums of layers that are asked about apart
var more := {}                ## places that ask for more than the rest of the board
var less := {}                ## and for less

var _board: PcbBoard
var _asked: Dictionary
var _known := {}

## null if all copper keeps the same distance. `classes`: the net classes count too.
static func of(board: PcbBoard, nets: Array, classes := true) -> RuleTable:
	var differ := func(i: Dictionary) -> bool: return not is_equal_approx(board._clearance(i), board.rules.clearance)
	if board._own.rules.is_empty() and not (classes and (board.items.any(differ) or nets.any(func(n): return not is_equal_approx(board.clearance_of(n), board.rules.clearance)))): return null
	var out := RuleTable.new()
	out._board = board
	out._asked = board._own.asked()
	out.layers = PcbLayers.list(board.copper()) if out._asked.layers else [board.copper()]
	for z in board.zones:
		if z.get("title") and out.places.size() < MOST_AREAS and out._asked.areas.any(func(a): return str(z.title).matchn(a)): out.places.append({ "title": str(z.title), "layer": z.layer & board.copper(), "pts": PcbBoard.points(z.pts) })
	for n in nets: out.of_net[n] = [out._family(out.track(n)), out._family(out.via(n))]
	for i in board.items: out.of_item.append(out._family(i))
	return out

func track(net: String) -> Dictionary: return { "kind": "track", "ref": "", "layers": _board.copper(), "net": net, "shape": { "pts": PackedVector2Array([Vector2.ZERO, Vector2.ZERO]), "r": _board.sizes_of(net).track / 2 }, "drill": 0.0, "at": Vector2.ZERO }
func via(net: String) -> Dictionary:
	var size := _board.sizes_of(net, Vector2.INF, true)
	return { "kind": "via", "ref": "", "layers": _board.copper(), "net": net, "shape": { "pts": PackedVector2Array([Vector2.ZERO]), "r": size.via / 2 }, "drill": size.drill, "at": Vector2.ZERO }

func _family(i: Dictionary) -> int:
	var key := [_board._clearance(i), i.kind == "track", i.layers if _asked.layers and i.kind != "track" else 0]
	for leaf in _asked.leaves: key.append_array(_board._own.answers(leaf, _board, i))
	if _known.has(key): return _known[key]
	# More are not told apart. The rule check after routing still finds what that breaks.
	if families and (families.size() == MOST_FAMILIES or (families.size() + 1) * (places.size() + 1) > MOST_STATES): return families.size() - 1
	_known[key] = families.size()
	families.append(i)
	return families.size() - 1

## The copper as it would be on this layer, in this place.
func _put(i: Dictionary, layer: int, place: int) -> Dictionary:
	return i.merged({ "layers": layer if i.kind == "track" else i.layers, "places": [places[place - 1].title] if place else [] }, true)

func gap(layer: int, place: int, family: int, other_place: int, other: int) -> float:
	return _board.clearance_between(_put(families[family], layer, place), _put(families[other], layer, other_place))

## [layer, place, family, other place, other family, distance] where it is not `usual`. Two things that both stay are left out.
func gaps(usual: float) -> Array:
	var moving := {}
	for pair in of_net.values(): for f in pair: moving[f] = true
	var out := []
	for layer in layers: for a in places.size() + 1: for f in families.size(): for b in places.size() + 1: for g in families.size():
		if a * families.size() + f > b * families.size() + g or not (moving.has(f) or moving.has(g)): continue
		var least := gap(layer, a, f, b, g)
		if is_equal_approx(least, usual): continue
		out.append([layer, a, f, b, g, least])
	return out

func _compare(place: int, here: float, outside: float) -> void:
	if here > outside + 0.001: more[place] = true
	elif here < outside - 0.001: less[place] = true

## Fills `more` and `less`.
func compare(nets: Array) -> void:
	for layer in layers: for p in range(1, places.size() + 1):
		for f in families.size():
			for g in range(f, families.size()): for q in [0, p]: _compare(p, gap(layer, p, f, q, g), gap(layer, 0, f, 0, g))
			var rim := func(place: int) -> float: return _board._own.limit("edge_clearance", _board, _put(families[f], layer, place)).get("min", _board.rules.edge)
			_compare(p, rim.call(p), rim.call(0))
		for net in nets:
			var wide := func(place: int) -> float: return _board._own.limit("track_width", _board, _put(track(net), layer, place)).get("min", _board.rules.min_track)
			_compare(p, wide.call(p), wide.call(0))
			_compare(p, float(track_barred(net, layer, p)), float(track_barred(net, layer, 0)))
			_compare(p, float(via_barred(net, p)), float(via_barred(net, 0)))

## What touches an area that asks for more counts as in it. For one that asks for less, it has to be inside with all of its copper.
func border(place: int, by: float) -> PackedVector2Array:
	var pts: PackedVector2Array = places[place - 1].pts
	if more.has(place) == less.has(place): return pts
	var best := PackedVector2Array([pts[0], pts[0], pts[0]])
	for ring in Geometry2D.offset_polygon(pts, by if more.has(place) else -by): if PcbBoard.area_of(ring) > PcbBoard.area_of(best): best = ring
	return best

## Of a piece of copper that stays. -1 if only its middle counts.
func place_of(i: Dictionary) -> int:
	for p in range(places.size(), 0, -1):
		var a: Dictionary = places[p - 1]
		if not i.layers & a.layer: continue
		if more.has(p) and less.has(p): return -1
		if less.has(p): if Geometry2D.clip_polygons(PcbBoard.polygon(i.shape), a.pts).is_empty(): return p
		if not less.has(p) and _board._touches(a.pts, i): return p
	return 0

## [layer, place, family, distance to the edge] where it is not that of the board.
func rims() -> Array:
	var out := []
	for layer in layers: for a in places.size() + 1: for f in families.size():
		var own: Dictionary = _board._own.limit("edge_clearance", _board, _put(families[f], layer, a))
		if own.has("min") and not is_equal_approx(own.min, _board.rules.edge): out.append([layer, a, f, own.min])
	return out

func _barred(i: Dictionary) -> bool:
	var word: Variant = _board._own.limit("disallow", _board, i)
	return word is Array and i.kind in word

func track_barred(net: String, layer: int, place: int) -> bool: return _barred(_put(track(net), layer, place))
func via_barred(net: String, place: int) -> bool: return _barred(_put(via(net), _board.copper(), place))

## The sizes of a via of this net in each place, 0 where none may be.
func via_sizes(net: String) -> Array:
	return range(places.size() + 1).map(func(p): return 0.0 if via_barred(net, p) else _board.sizes_of(net, Vector2.ZERO, true, [places[p - 1].title] if p else []).via)

## `usual`: widths that the router would take. Returns { widths, allow: [[layer, place, bits]] }.
func widths(net: String, usual: Array) -> Dictionary:
	var may := []
	var all := {}
	for layer in layers: for p in places.size() + 1:
		var here := []
		if not track_barred(net, layer, p):
			var own: Dictionary = _board._own.limit("track_width", _board, _put(track(net), layer, p))
			var least: float = own.get("min", _board.rules.min_track)
			var most: float = own.get("max", INF)
			var wish: Array = usual if p or not own.has("opt") else [own.opt] + usual.filter(func(w): return w < own.opt)
			here = wish.filter(func(w): return w >= least - 1e-4 and w <= most + 1e-4)
			if own.has("opt") and not here.has(own.opt): here.append(own.opt)
			if here.is_empty(): here = [clampf(usual[0], least, most)]
		for w in here: all[snappedf(w, 1e-4)] = true
		may.append([layer, p, here])
	var list := all.keys()
	list.sort()
	list.reverse()
	if list.size() > MOST_WIDTHS: list = list.slice(0, MOST_WIDTHS - 1) + [list[-1]]
	if list.is_empty(): list = usual
	return { "widths": list, "allow": may.map(func(m): return [m[0], m[1], range(list.size()).reduce(func(sum, k): return sum | (1 << k if m[2].any(func(w): return is_equal_approx(snappedf(w, 1e-4), list[k])) else 0), 0)]) }

## Names of the rules that ask more of these nets than the board does: they can leave them no way.
static func blame(board: PcbBoard, nets: Array) -> PackedStringArray:
	var table := of(board, nets)
	var out := PackedStringArray()
	if not table or board._own.rules.is_empty(): return out
	var add := func(kind: String, usual: float, a: Dictionary, b := {}) -> void:
		var got: Variant = board._own.limit(kind, board, a, b)
		if not (table._barred(a) if kind == "disallow" else got.get("min", 0.0) > usual + 0.001): return
		for rule in board._own.rules: if is_same(rule.limits.get(kind), got) and not rule.name in out: out.append(rule.name)
	var seen := {}
	for net in nets:
		if seen.has(table.of_net[net]): continue
		seen[table.of_net[net]] = true
		for layer in table.layers: for p in table.places.size() + 1:
			for thing in [table.track(net), table.via(net)]:
				var a: Dictionary = table._put(thing, layer, p)
				add.call("disallow", 0.0, a)
				add.call("edge_clearance", board.rules.edge, a)
				for q in table.places.size() + 1: for other in table.families: if board.net_name(other) != net: add.call("clearance", board.rules.clearance, a, table._put(other, layer, q))
			add.call("track_width", board.sizes_of(net).track, table._put(table.track(net), layer, p))
	return out

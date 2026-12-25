class_name TrackRouter
extends RefCounted
## Draws and moves tracks with KiCad's router: bin/pns_router, made of ../thirdparty/kicad. The commands are described in ../thirdparty/kicad/pns_server.cpp.
## An item has its index in PcbBoard.items as its number there.

const MISSING := "The track router did not start. Is bin/pns_router there?"

var _pid := -1
var _pipe: FileAccess
var net := ""               ## the one that is drawn, for its sizes
var _stack := []           # the copper layers from the front to the back, as the program counts them

static func program() -> String: return Install.program("pns_router")

func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _pid != -1: OS.kill(_pid)

func _is_running() -> bool:
	if _pipe and OS.is_process_running(_pid): return true
	var made := OS.execute_with_pipe(program(), []) if FileAccess.file_exists(program()) else {}
	if made.is_empty(): return false
	_pid = made.pid
	_pipe = made.stdio
	return true

## Fills an area. `cuts` are shapes that are taken out of it, `bars` lines that join pads to it. A hole is joined to the edge by a slit.
func pour(area: PackedVector2Array, least: float, cuts: Array, bars: Array) -> Dictionary:
	if not _is_running(): return { "problem": MISSING, "areas": [] }
	var out := PackedStringArray(["pour %f %d %s" % [least, area.size(), AutoRouter._points(area)]])
	for c in cuts: out.append("cut %f %d %s" % [c.r, c.pts.size(), AutoRouter._points(c.pts)])
	for b in bars: out.append("bar %f %s" % [b.r, AutoRouter._points(b.pts)])
	_pipe.store_string("\n".join(out) + "\npoured\n")
	_pipe.flush()
	var areas := []
	for line in _pipe.get_line().split(";", false).slice(1):
		var n := line.split_floats(" ")
		var pts := PackedVector2Array()
		for i in range(2, n.size() - 1, 2): pts.append(Vector2(n[i], n[i + 1]))
		areas.append(pts)
	return { "problem": "", "areas": areas }

## `command` is route, pair, tune, tunepair, tuneskew or drag.
func start(board: PcbBoard, command: String, at: Vector2, layer: int) -> Dictionary:
	if not _is_running(): return read("fail;" + MISSING)
	_pipe.store_string(describe(board))
	_pipe.flush()
	_pipe.get_line()
	use_rules(board, at)
	return ask("%s %f %f %d" % [command, at.x, at.y, number_of(layer)])

## Sizes of what is drawn next from this place, and the length to reach.
func use_rules(board: PcbBoard, at := Vector2.INF) -> Dictionary:
	var r := board.sizes_of(net, at)
	var ends := PcbLayers.list(board.via_layers({ "layers": r.get("via_layers", PcbLayers.EVERY) }))
	if ends.size() > 1: _pipe.store_line("vialayers %d %d" % [number_of(ends[0]), number_of(ends[-1])])
	_pipe.store_line("size %f %f %f %f %f" % [r.track, r.via, r.drill, r.pair, r.pair_gap])
	return ask("meander %f %f %f %f 0" % [r.length, r.wave / 4, r.wave, r.wave_gap])

func ask(command: String) -> Dictionary:
	_pipe.store_line(command)
	_pipe.flush()
	return read(_pipe.get_line())

func ask_at(command: String, at: Vector2) -> Dictionary: return ask("%s %f %f" % [command, at.x, at.y])

func number_of(layer: int) -> int: return _stack.find(layer)
func layer_of(number: int) -> int: return _stack[number]

## Copper that is joined to no pad is a net of its own.
static func _net(i: Dictionary) -> String:
	var name: String = i.net if i.kind != "pad" else PcbBoard._net(i)
	return name if name else "loose %d" % i.group

func describe(board: PcbBoard) -> String:
	var r := board.rules
	_stack = PcbLayers.list(board.copper() | PcbBoard.BOTH)
	var out := PackedStringArray(["board %d %f %f %f %f" % [_stack.size(), r.clearance, r.edge, r.clearance, r.min_track]])
	var nets := {}
	for i in board.items:
		var name := _net(i)
		if nets.has(name): continue
		nets[name] = nets.size()
		out.append("net %d %s" % [nets[name], name])
		if board.net_rules.has(name): out.append("rule %d %f" % [nets[name], board.clearance_of(name)])
	for k in board.items.size():
		var i: Dictionary = board.items[k]
		var number: int = nets[_net(i)]
		match i.kind:
			"pad":
				var layer := -1 if i.drill > 0 or i.layers == 0 else number_of(i.layers)
				for pts in convex(i.shape.pts): out.append("pad %d %d %d %f %f %f %d %f %d %s" % [k, number, layer, i.at.x, i.at.y, i.drill, int(i.layers != 0), i.shape.r, pts.size(), AutoRouter._points(pts)])
			"track":
				var ends: PackedVector2Array = i.shape.pts
				if ends.size() > 1: out.append("track %d %d %d %f %s" % [k, number, number_of(i.layers), i.shape.r * 2, AutoRouter._points(ends)])
			"via":
				var through := PcbLayers.list(i.layers)
				if through: out.append("via %d %d %f %f %f %f %d %d" % [k, number, i.at.x, i.at.y, i.shape.r * 2, i.drill, number_of(through[0]), number_of(through[-1])])
	for z in board.keepouts():
		if not z.keepout.tracks and not z.keepout.vias: continue      # it has sizes only, or keeps out something else
		for layer in PcbLayers.list(z.layer & board.copper()):
			for pts in Geometry2D.decompose_polygon_in_convex(PcbBoard.points(z.pts)):
				out.append("keepout %d %d %d %d %s" % [number_of(layer), int(z.keepout.tracks), int(z.keepout.vias), pts.size(), AutoRouter._points(pts)])
	if board._own.rules: _tell_rules(board, nets, out)
	for g in board.graphics():
		for layer in PcbLayers.list(g.layers & board.copper()):
			for pts in convex(PcbBoard.polygon(g.shape, board.rules.clearance)): out.append("keepout %d 1 1 %d %s" % [number_of(layer), pts.size(), AutoRouter._points(pts)])
	for ring in [board.outline] + board.cutouts:
		for k in ring.size(): out.append("edge " + AutoRouter._points([ring[k], ring[(k + 1) % ring.size()]]))
	out.append("mode " + r.way)
	return "\n".join(out) + "\nsync\n"

## One's own rules as numbers, see RuleTable. What may not be there at all is closed for the net that is drawn.
func _tell_rules(board: PcbBoard, nets: Dictionary, out: PackedStringArray) -> void:
	var table := RuleTable.of(board, nets.keys())
	for k in table.places.size():
		for layer in PcbLayers.list(table.places[k].layer): out.append("place %d %d %d %s" % [k + 1, number_of(layer), table.places[k].pts.size(), AutoRouter._points(table.places[k].pts)])
	out.append("families %d %d" % [table.families.size(), table.places.size()])
	for name in nets: out.append("kin %d %d %d" % [nets[name], table.of_net[name][0], table.of_net[name][1]])
	for k in table.of_item.size(): out.append("member %d %d" % [k, table.of_item[k]])
	for g in table.gaps(-1.0):
		for layer in PcbLayers.list(g[0]): out.append("gap %d %d %d %d %d %f" % ([number_of(layer)] + g.slice(1)))
	for e in table.rims():
		for layer in PcbLayers.list(e[0]): out.append("rim %d %d %d %f" % ([number_of(layer)] + e.slice(1)))
	if not table.of_net.has(net): return
	for p in table.places.size() + 1:
		var no_via := table.via_barred(net, p)
		for sum in table.layers:
			var no_track := table.track_barred(net, sum, p)
			if not no_track and not no_via: continue
			var on: int = sum & (table.places[p - 1].layer if p else board.copper())
			for layer in PcbLayers.list(on): for pts in convex(table.places[p - 1].pts if p else board.outline):
				if pts.size() > 2: out.append("keepout %d %d %d %d %s" % [number_of(layer), int(no_track), int(no_via), pts.size(), AutoRouter._points(pts)])

## The program takes only areas that bulge outwards.
static func convex(pts: PackedVector2Array) -> Array:
	if pts.size() < 4: return [pts]
	var pieces := Geometry2D.decompose_polygon_in_convex(pts)
	return pieces if pieces else [pts]

## { ok, problem, done, hide: { item: true }, gone: [item], tracks and vias as in PcbBoard with head and bad, layer, via, length, state }
func read(answer: String) -> Dictionary:
	var lines := answer.split(";", false)
	var out := { "ok": lines.size() > 0 and lines[0] == "ok", "problem": "", "done": false, "hide": {}, "gone": [], "tracks": [], "vias": [], "layer": 0, "via": false, "length": 0.0, "state": "" }
	if not out.ok: out.problem = lines[1] if lines.size() > 1 else MISSING
	for line in lines.slice(1):
		var w := line.split(" ")
		match w[0]:
			"done": out.done = true
			"hide": out.hide[w[1].to_int()] = true
			"gone": out.gone.append(w[1].to_int())
			"track": out.tracks.append({ "head": w[1] == "1", "bad": w[2] == "1", "layer": layer_of(w[3].to_int()), "width": w[4].to_float(), "a": _place(w, 6), "b": _place(w, 8) })
			"via": out.vias.append({ "head": w[1] == "1", "bad": w[2] == "1", "size": w[3].to_float(), "drill": w[4].to_float(), "at": _place(w, 6), "from": layer_of(w[8].to_int()), "to": layer_of(w[9].to_int()) })
			"end":
				out.layer = layer_of(w[3].to_int())
				out.via = w[4] == "1"
			"length":
				out.length = w[1].to_float()
				out.state = w[2]
	return out

static func _place(w: PackedStringArray, at: int) -> Array: return [snappedf(w[at].to_float(), 1e-4), snappedf(w[at + 1].to_float(), 1e-4)]

## Puts the result of a finished route on the board.
static func apply(result: Dictionary, board: PcbBoard) -> void:
	var gone := { "track": [], "via": [] }
	# Micro-vias that were pushed aside come back as new ones: known by their hole.
	var laser: Array = result.gone.map(func(k): return board.items[k]).filter(func(i): return i.get("micro")).map(func(i): return i.drill)
	if board.sizes_of("").micro: laser.append(board.sizes_of(result.get("net", "")).drill)
	for k in result.gone: gone[board.items[k].kind].append(board.items[k].index)
	for kind in gone:
		gone[kind].sort()
		gone[kind].reverse()
		for i in gone[kind]: board.get(kind + "s").remove_at(i)
	for t in result.tracks: board.tracks.append({ "layer": t.layer, "width": t.width, "a": t.a, "b": t.b })
	for v in result.vias:
		var via := { "at": v.at, "size": v.size, "drill": v.drill }
		if v.from != PcbBoard.FRONT or v.to != PcbBoard.BACK: via.layers = PcbLayers.between(v.from, v.to, board.copper())
		if PcbLayers.count(board.via_layers(via)) == 2 and laser.any(func(d): return absf(d - v.drill) < 0.0005): via.micro = true
		board.vias.append(via)

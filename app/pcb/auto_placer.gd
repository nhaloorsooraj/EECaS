class_name AutoPlacer
extends RefCounted
## Lets bin/autoplace.exe (../engines/router/autoplace.c) put parts on the board, close to what they are connected to.
## Several of them try it at the same time, each in another way. The auto router then tries each result, and the one that is
## easiest to route is taken. All this is on copies, so the window stays alive.

signal progress(done: int, all: int)     ## of 100
signal finished(result: Dictionary)      ## { places: reference -> [x, y, angle], left: [references], open: connections that the router did not find, problem, stopped }

# === CONTROL KNOBS ===
const SECONDS := 20           ## at most, for the places
const SPREADS := [1.0, 1.0, 1.5, 1.5, 2.2, 3.0]      ## one try for each: times the usual space between parts
const TRIAL := 8              ## seconds at most to route each of them
const VIA_LENGTH := 5.0       ## a via is as bad as so many mm of track
const OPEN_LENGTH := 10000.0  ## and a connection without a way as this
const GRID := 0.5             ## mm
const POWER_WEIGHT := 0.1     ## supplies become areas or wide tracks anyway, so their length counts less
const NEAR_WEIGHT := 1.5      ## of a capacitor and the supply pin that it belongs to
const AT_EDGE := "^(J|P|CN|CON|USB|X)\\d"
const GROUND := "GND|VSS|EARTH"

var _thread := Thread.new()
var _stopped := false

static func program() -> String: return AutoRouter.program().replace("autoroute", "autoplace")

func start(board: PcbBoard, refs: Array) -> void:
	var copy := PcbBoard.new()
	copy.set_state(board.state())
	for key in ["footprints", "circuit", "net_of", "net_rules"]: copy.set(key, board.get(key).duplicate())
	_thread.start(_run.bind(copy, describe(board, refs), board.parts.keys()))

## The parts stay where they were.
func stop() -> void:
	_stopped = true
	FileAccess.open(_base() + "-trial.in.stop", FileAccess.WRITE)      # the router looks for it

static func _base() -> String: return OS.get_user_data_dir().path_join("autoplace-%d" % OS.get_process_id())


## `refs`: the parts that may move.
static func describe(board: PcbBoard, refs: Array) -> String:
	var out := PackedStringArray(["board %f %f %d" % [GRID, board.rules.edge, SECONDS], "outline %d %s" % [board.outline.size(), AutoRouter._points(board.outline)]])
	for hole in board.cutouts: out.append("hole %d %s" % [hole.size(), AutoRouter._points(hole)])
	for z in board.zones: if z.get("keepout", {}).get("parts") or z.get("keepout", {}).get("pads"): out.append("hole %d %s" % [z.pts.size(), AutoRouter._points(PcbBoard.points(z.pts))])
	for i in board.items: if i.kind != "pad" or i.ref == "":
		for box in _pieces(i.shape): out.append("block %d %f %f %f %f" % [_sides(i.layers), box.position.x, box.position.y, box.end.x, box.end.y])
	var numbers := {}
	var is_power := {}
	var parts := {}      # reference -> its pads: [place, net]
	var all := board.parts.keys()
	for ref in all:
		parts[ref] = []
		for pad in board.footprint(ref).pads:
			var net: String = board.net_of.get(board.circuit.get(ref, {}).get("pins", {}).get(pad.number, ""), "")
			parts[ref].append([PcbBoard.box(PcbBoard.pad_shape(pad, Transform2D.IDENTITY)).get_center(), net])
			if net and not numbers.has(net):
				numbers[net] = numbers.size()
				is_power[net] = AutoRouter.is_power(board, net)
				out.append("net %d %f" % [numbers[net], POWER_WEIGHT if is_power[net] else 1.0])
	var at_edge := RegEx.create_from_string(AT_EDGE)
	for i in all.size():
		var ref: String = all[i]
		var moves := ref in refs
		var p: Dictionary = board.parts[ref]
		var t := (Transform2D.FLIP_X if p.back else Transform2D.IDENTITY) if moves else board.place(ref)
		var box := t * board.size_of(ref)
		var through: bool = board.footprint(ref).pads.any(func(pad): return pad.get("drill", 0) > 0)
		var pads: Array = parts[ref].map(func(a): return "%f %f %d" % [(t * a[0]).x, (t * a[0]).y, numbers.get(a[1], -1)])
		out.append("part %d %d %d %d %f %f %f %f %f %d %s" % [i, int(not moves), PcbBoard.BOTH if through else PcbBoard.BACK if p.back else PcbBoard.FRONT, int(at_edge.search(ref.to_upper()) != null),
			clampf(0.2 * sqrt(pads.size()), 0.3, 1.5), box.position.x, box.position.y, box.end.x, box.end.y, pads.size(), " ".join(pads)])
	out.append_array(_near(parts, all, is_power))
	return "\n".join(out) + "\nend\n"

## A small part between a supply and ground belongs to a supply pin of a chip. The pins take turns.
static func _near(parts: Dictionary, all: Array, is_power: Dictionary) -> PackedStringArray:
	var out := PackedStringArray()
	var ground := RegEx.create_from_string(GROUND)
	var pins := {}      # supply -> [part, pad, ground pad of the part or -1]
	for i in all.size():
		var pads: Array = parts[all[i]]
		if pads.size() <= 3: continue
		var low := pads.find_custom(func(a): return ground.search(a[1].to_upper()) != null)
		for k in pads.size(): if is_power.get(pads[k][1]) and not ground.search(pads[k][1].to_upper()): pins.get_or_add(pads[k][1], []).append([i, k, low])
	var turns := {}
	for i in all.size():
		var pads: Array = parts[all[i]]
		if pads.size() != 2 or not is_power.get(pads[0][1]) or not is_power.get(pads[1][1]): continue
		var high := 1 if ground.search(pads[0][1].to_upper()) else 0
		if not pins.has(pads[high][1]) or not ground.search(pads[1 - high][1].to_upper()): continue
		var list: Array = pins[pads[high][1]]
		var pin: Array = list[turns.get(pads[high][1], 0) % list.size()]
		turns[pads[high][1]] = turns.get(pads[high][1], 0) + 1
		out.append("near %d %d %d %d %f" % [i, high, pin[0], pin[1], NEAR_WEIGHT])
		if pin[2] >= 0: out.append("near %d %d %d %d %f" % [i, 1 - high, pin[0], pin[2], NEAR_WEIGHT * 0.2])
	return out

static func _sides(layers: int) -> int: return int(layers & PcbBoard.FRONT > 0) | (2 if layers & PcbBoard.BACK else 0)

## The box of a sloping track would cover far too much.
static func _pieces(shape: Dictionary) -> Array:
	if shape.pts.size() != 2: return [PcbBoard.box(shape)]
	var count := maxi(1, ceili(shape.pts[0].distance_to(shape.pts[1]) / 2)) if minf(absf(shape.pts[0].x - shape.pts[1].x), absf(shape.pts[0].y - shape.pts[1].y)) > 0.1 else 1
	return range(count).map(func(k): return Rect2(shape.pts[0].lerp(shape.pts[1], float(k) / count), Vector2.ZERO).expand(shape.pts[0].lerp(shape.pts[1], (k + 1.0) / count)).grow(shape.r))

func _run(board: PcbBoard, text: String, names: Array) -> void:
	var base := _base()
	var file := FileAccess.open(base + ".in", FileAccess.WRITE)
	file.store_string(text)
	file.close()
	var running := []
	for k in SPREADS.size():
		DirAccess.remove_absolute(base + ".out%d" % k)
		running.append(OS.execute_with_pipe(program(), [base + ".in", base + ".out%d" % k, str(k), str(SPREADS[k])], false))
	running = running.filter(func(r): return r and OS.is_process_running(r.pid))
	while running:
		if _stopped:
			for r in running: OS.kill(r.pid)      # waits for them too
			break
		var rows: PackedStringArray = running[0].stdio.get_buffer(4096).get_string_from_utf8().split("\n", false)
		for r in running.slice(1): r.stdio.get_buffer(4096)      # a full pipe would hold it up
		if rows: progress.emit.call_deferred(rows[-1].get_slice(" ", 1).to_int() / 2, 100)
		OS.delay_msec(20)
		running = running.filter(func(r): return OS.is_process_running(r.pid))      # asked only until it ends: Linux forgets it then
	var best := { "places": {}, "left": [], "problem": "The parts could not be placed. Is bin/autoplace.exe there?", "stopped": _stopped }
	var least := INF
	for k in SPREADS.size():
		progress.emit.call_deferred(50 + 50 * k / SPREADS.size(), 100)
		if FileAccess.file_exists(base + ".out%d" % k) and not _stopped:
			var one := _read(FileAccess.get_file_as_string(base + ".out%d" % k), names)
			var bad := _trial(board, one, base)
			if bad < least:
				least = bad
				best = one
		DirAccess.remove_absolute(base + ".out%d" % k)
	for end in [".in", "-trial.in.stop"]: DirAccess.remove_absolute(base + end)
	best.stopped = _stopped
	if _stopped: best.problem = ""
	_done.call_deferred(best)

static func _read(text: String, names: Array) -> Dictionary:
	var result := { "places": {}, "left": [], "open": 0, "problem": "", "stopped": false }
	for line in text.split("\n", false):
		var w := line.split(" ")
		if w[0] == "part": result.places[names[w[1].to_int()]] = [w[2].to_float(), w[3].to_float(), w[4].to_int()]
		elif w[0] == "left": result.left.append(names[w[1].to_int()])
	return result

## Routes a copy with these places. Returns how bad that is, in mm of track.
func _trial(board: PcbBoard, result: Dictionary, base: String) -> float:
	for ref in result.places: board.parts[ref].merge({ "at": result.places[ref].slice(0, 2), "angle": float(result.places[ref][2]) }, true)
	board.update(false)
	if board.ratsnest.is_empty(): return result.left.size() * OPEN_LENGTH
	var got := AutoRouter.work(AutoRouter.describe(board, TRIAL), AutoRouter.program(), base + "-trial", func(_done, _all): pass)
	result.open = got.left
	var length := 0.0
	for t in got.tracks: length += PcbBoard.vec(t.a).distance_to(PcbBoard.vec(t.b))
	return length + got.vias.size() * VIA_LENGTH + (got.left + result.left.size()) * OPEN_LENGTH

func _done(result: Dictionary) -> void:
	_thread.wait_to_finish()
	finished.emit(result)

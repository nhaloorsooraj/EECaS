class_name AutoRouter
extends RefCounted
## Lets bin/autoroute.exe (../engines/router/autoroute.c) draw the missing tracks. Works on a copy of the board's text, so the window stays alive.

signal progress(done: int, all: int)     ## nets
signal finished(result: Dictionary)      ## { tracks, vias, nets_of_vias, problem }

const POWER := "^(A|D|P)?(GND|VCC|VDD|VSS|VEE|VBUS|VSYS|VIN|VM|VS|VBAT)|^[+-]?\\d+(V\\d*|\\.\\d+V)|^V\\+|^\\+V"
const FINE := 0.4             ## mm: pads as narrow as this need the finer grid
const MOST_CELLS := 16e6      ## 40 bytes of memory each

var _thread := Thread.new()
var _base := OS.get_user_data_dir().path_join("autoroute-%d" % OS.get_process_id())

static func program() -> String: return Install.program("autoroute")

## A net that feeds parts gets the wide track.
static func is_power(board: PcbBoard, net: String) -> bool:
	var pattern := RegEx.create_from_string(POWER)
	if pattern.search(net.to_upper()): return true
	for key in board.net_of: if board.net_of[key] == net and pattern.search(key.get_slice("/", 1).to_upper()): return true
	return false

## Track widths of a net, from what it should have down to what is allowed where there is no room.
static func widths(board: PcbBoard, net: String) -> Array:
	var normal: float = board.sizes_of(net).track
	var thin := maxf(board.rules.min_track, minf(normal, 0.2))
	var out := [normal, thin]
	if is_power(board, net) and board.rules.power > normal: out = [board.rules.power, (board.rules.power + normal) / 2, normal, thin]
	return out.filter(func(w): return out.count(w) == 1 or w != thin) + ([thin] if out.count(thin) > 1 else [])

func start(board: PcbBoard) -> void:
	_thread.start(_run.bind(describe(board, Settings.value("pcb/route_seconds")), program()))

## `seconds`: when it has to be done.
static func describe(board: PcbBoard, seconds := 240) -> String:
	var area := PcbBoard.box({ "pts": board.outline, "r": 0.0 })
	# The pads of small chips are 0.5 mm apart, others 2.54 mm: the grid has to meet them.
	var step := 0.1 if board.items.any(func(i): return i.kind == "pad" and minf(i.box.size.x, i.box.size.y) < FINE) else 0.127
	var numbers := numbers_of(board)
	var open := {}
	for n in board.ratsnest: if numbers.has(n[2]): open[n[2]] = true
	var table := RuleTable.of(board, open.keys())
	var heavy := 1.0 + (table.families.size() / 2.0 if table else 0.0)      # each family has its own map
	while heavy * area.get_area() / (step * step) * PcbLayers.list(board.copper()).size() > MOST_CELLS: step *= 1.25
	# Pads 2.54 mm apart lie on the grid if the part with most of them does.
	var biggest := {}
	for ref in board.refs(): if biggest.is_empty() or board.footprint(ref).pads.size() > board.footprint(biggest.ref).pads.size(): biggest = { "ref": ref }
	var pad: Dictionary = board.items.filter(func(i): return i.kind == "pad" and i.ref == biggest.ref)[0]
	var start_at: Vector2 = area.position - Vector2(step, step) + (pad.at - area.position).posmod(step)
	var r := board.rules
	var out := PackedStringArray(["board %f %f %f %f %f %d %f %f %f %d" % [start_at.x, start_at.y, area.end.x + step, area.end.y + step, step, board.copper(), r.clearance, r.edge, r.via, seconds],
		"outline %d %s" % [board.outline.size(), _points(board.outline)]])
	var nobody := 0      # a family for what only keeps others away
	if table:
		var gaps := table.gaps(r.clearance)
		table.compare(open.keys())
		# From the middle of a pad to the grid a track is a little off its way.
		for g in gaps: if g[5] > r.clearance and table.families[g[2]].kind == "track" and table.families[g[4]].kind == "track": g[5] += step * 1.42
		for k in table.places.size():
			var a: Dictionary = table.places[k]
			var pts := table.border(k + 1, maxf(r.via, r.power) / 2 + step * 1.42)
			out.append("area %d %f %f 0 %d %s" % [a.layer, r.clearance, r.via, pts.size(), _points(pts)])
		nobody = table.families.size()
		out.append("families %d" % (nobody + 1))
		for g in gaps: out.append("gap %d %d %d %d %d %f" % g)
		for e in table.rims(): out.append("rim %d %d %d %f" % e)
	for net in open:
		var wide := widths(board, net)
		if not table:
			out.append("net %d %d %s" % [numbers[net], wide.size(), _numbers(wide)])
			continue
		var may := table.widths(net, wide)
		out.append("family %d\nnet %d %d %s" % [table.of_net[net][0], numbers[net], may.widths.size(), _numbers(may.widths)])
		out.append("vias %d %s" % [table.of_net[net][1], _numbers(table.via_sizes(net))])
		for m in may.allow: out.append("allow %d %d %d" % m)
	for k in board.items.size():
		var i: Dictionary = board.items[k]
		if table: out.append("family %d\nwithin %d" % [table.of_item[k], table.place_of(i)])
		var net: int = numbers.get(board.net_name(i), -1)
		if i.kind == "pad" and i.pad.get("plain"): net = -1
		out.append("item %d %d %d %d %d %f %f %f %d %s" % [net, i.group, i.layers, int(i.drill > 0), 2 if i.kind == "track" else 1, i.at.x, i.at.y, i.shape.r, i.shape.pts.size(), _points(i.shape.pts)])
	if table: out.append("family %d\nwithin -1" % nobody)
	# Holes in the board, and where no tracks may go: as copper of no net.
	var closed := board.cutouts.map(func(c): return [c, board.copper()]) + board.keepouts().filter(func(z): return z.keepout.get("tracks")).map(func(z): return [PcbBoard.points(z.pts), z.layer & board.copper()])
	for g in board.graphics(): closed.append([PcbBoard.polygon(g.shape), g.layers])
	var group := board.items.size()
	for one in closed:
		for pts in TrackRouter.convex(one[0]):
			out.append("item -1 %d %d 0 1 %f %f 0 %d %s" % [group, one[1], pts[0].x, pts[0].y, pts.size(), _points(pts)])
			group += 1
	for f in board.fills:
		if numbers.has(f.net): out.append("plane %d %d %d %d %s" % [numbers[f.net], board.items[f.held].group if f.held >= 0 else -2, f.layer, f.pts.size(), _points(f.pts)])
	return "\n".join(out) + "\nend\n"

static func _numbers(list: Array) -> String: return " ".join(list.map(func(w): return "%f" % w))
## The numbers that the nets have in the text for the program.
static func numbers_of(board: PcbBoard) -> Dictionary:
	var out := {}
	for i in board.items:
		var net := board.net_name(i)
		if net and not out.has(net): out[net] = out.size()
	return out

static func _points(pts: PackedVector2Array) -> String: return " ".join(Array(pts).map(func(p): return "%f %f" % [p.x, p.y]))

func _run(text: String, exe: String) -> void:
	_done.call_deferred(work(text, exe, _base, func(done, all): progress.emit.call_deferred(done, all)))

## Routes, and waits for it. `report` gets the nets that are done and all of them. When the file base.in.stop is there, it ends soon.
static func work(text: String, exe: String, base: String, report: Callable) -> Dictionary:
	var result := { "tracks": [], "vias": [], "nets_of_vias": [], "left": 0, "problem": "", "stopped": false }
	DirAccess.remove_absolute(base + ".in.stop")
	var file := FileAccess.open(base + ".in", FileAccess.WRITE)
	file.store_string(text)
	file.close()
	DirAccess.remove_absolute(base + ".out")
	var got := OS.execute_with_pipe(exe, [base + ".in", base + ".out"], false)
	while got and OS.is_process_running(got.pid):
		var rows: PackedStringArray = got.stdio.get_buffer(4096).get_string_from_utf8().split("\n", false)
		var w: PackedStringArray = rows[-1].split(" ") if rows else PackedStringArray()
		if w.size() == 3: report.call(w[1].to_int(), w[2].to_int())
		OS.delay_msec(20)
	if not FileAccess.file_exists(base + ".out"): result.problem = "The auto router did not work. Is bin/autoroute.exe there?"
	else:
		for line in FileAccess.get_file_as_string(base + ".out").split("\n", false):
			var w := line.split(" ")
			if w[0] == "track": result.tracks.append({ "layer": w[2].to_int(), "width": w[3].to_float(), "a": [w[4].to_float(), w[5].to_float()], "b": [w[6].to_float(), w[7].to_float()] })
			elif w[0] == "left": result.left = w[1].to_int()
			elif w[0] == "via":
				result.vias.append(Vector2(w[2].to_float(), w[3].to_float()))
				result.nets_of_vias.append(w[1].to_int())
	result.stopped = FileAccess.file_exists(base + ".in.stop")
	for end in [".in", ".out", ".in.stop"]: DirAccess.remove_absolute(base + end)
	return result

## It ends soon, with the tracks that it has.
func stop() -> void: FileAccess.open(_base + ".in.stop", FileAccess.WRITE)

func _done(result: Dictionary) -> void:
	_thread.wait_to_finish()
	finished.emit(result)

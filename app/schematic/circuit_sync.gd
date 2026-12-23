class_name CircuitSync
## Keeps two drawings of one circuit in step. Each has its own layout, so only what differs is changed: parts are
## matched by their reference (R1), connections by which pins are joined. Power symbols belong to the circuit, as they
## give a net its voltage. Net labels are a way of drawing, and stay in the drawing they were made in.

const LABEL := "res://components/net_label.tscn"

var to: Sheet
var from: Sheet
var _is_copy := false

## Called now and then in long work, to let the window go on. Without it, all is done at once.
var breathe: Callable

## Changes `target` until it is the same circuit as `source`.
static func update(target: Sheet, source: Sheet, pause := Callable()) -> void:
	var sync := CircuitSync.new()
	sync.breathe = pause
	sync.to = target
	sync.from = source
	if pause: await sync._run()
	else: sync._run()

## True if both drawings show the same circuit.
static func same(a: Sheet, b: Sheet) -> bool:
	return circuit(a) == circuit(b)

## The circuit as data: parts, and for each net its pins and power symbols.
static func circuit(sheet: Sheet) -> Array:
	var nets := nets_of(sheet)
	var out := []
	for n in nets.values():
		var entry: Array = n.pins.keys() + n.power.keys()
		if n.pins and entry.size() > 1:
			entry.sort()
			out.append(entry)
	out.sort()
	var real := real_parts(sheet)
	var names := real.keys()
	names.sort()
	return [names.map(func(n): return [n, real[n].component(), real[n].field_values()]), out]

static func is_real(part: PartNode) -> bool: return not part.is_drawn_only()
static func is_power(part: PartNode) -> bool: return part.net_name() != "" and "voltage" in part
static func power_key(part: PartNode) -> String: return "%s %s %s" % [part.component(), part.net_name(), part.get("voltage")]

static func real_parts(sheet: Sheet) -> Dictionary:
	var out := {}
	for p: PartNode in sheet.parts(): if is_real(p): out[String(p.name)] = p
	return out

## Net number -> { pins: {"R1/1": Pin}, power: {key: [PartNode]}, labels: [PartNode], wires: [Wire] }
static func nets_of(sheet: Sheet) -> Dictionary:
	if sheet.dirty: sheet.trace_nets()
	var out := {}
	var net := func(n: int) -> Dictionary: return out.get_or_add(n, { "pins": {}, "power": {}, "labels": [], "wires": [] })
	for p: PartNode in sheet.parts():
		for pin: Pin in p.pins.values():
			if is_real(p): net.call(pin.net).pins["%s/%s" % [p.name, pin.name]] = pin
			elif is_power(p): net.call(pin.net).power.get_or_add(power_key(p), []).append(p)
			else: net.call(pin.net).labels.append(p)
	for w: Wire in sheet.wires(): net.call(w.net).wires.append(w)
	return out

func _run() -> void:
	to.pages = from.pages.duplicate()
	to.page_info = from.page_info.duplicate()
	to.pitch = from.pitch
	to.bus_aliases = from.bus_aliases
	to.net_settings = from.net_settings
	to.symbols.merge(from.symbols)
	var loose := _loose_wires()
	if breathe: await _match_parts()
	else: _match_parts()
	if breathe: await breathe.call()
	if not _is_copy and not same(to, from):
		_cut()
		_join()
	_trim(loose)
	to.prune_junctions()
	for sheet in [to, from]: if not sheet.schematic: sheet.dirty = true      # its voltages start anew

# ---- Parts ----
func _match_parts() -> void:
	var theirs := real_parts(from)
	var mine := real_parts(to)
	var all_new := to.items().is_empty()
	_is_copy = all_new and from.buses().all(func(b): return b.members == "")
	for n in mine:
		if theirs.has(n) and mine[n].component() == theirs[n].component(): _copy_fields(theirs[n], mine[n])
		else: to.remove(mine[n])
	for n in theirs:
		if breathe: await breathe.call()
		if to.has_node("Parts/" + n) and is_real(to.get_node("Parts/" + n)): continue
		if to.has_node("Parts/" + n): to.get_node("Parts/" + n).name = "Moved" + n
		var part := _copy_part(theirs[n])
		if not all_new: _find_room(part)
	if not all_new: return
	for p: PartNode in from.parts():
		if is_real(p): continue
		if breathe: await breathe.call()
		_copy_part(p)
	for item in from.buses().filter(func(b): return b.members == "") + from.wires() + from.junctions():
		if breathe: await breathe.call()
		var copy: Node2D = load(item.scene_file_path).instantiate()
		if item is Wire: copy.points = item.points
		else: copy.position = item.position
		if item is Bus: copy.members = item.members
		to.take(copy)

func _copy_part(part: PartNode) -> PartNode:
	var copy: PartNode = load(part.symbol).instantiate() if to.schematic and part.symbol else part.make_twin()
	copy.transform = part.transform
	to.add_part(copy, part.name)
	if to.schematic or not part is KicadPart: _copy_fields(part, copy)      # a twin of a KiCad part has them already
	return copy

static func _copy_fields(source: PartNode, target: PartNode) -> void:
	if source.field_values() == target.field_values(): return
	for f in source.fields(): target.set(f.name, source.get(f.name))
	target.refresh()
	target.owner.dirty = true

## Puts a part at its own place, or else at the nearest free one.
func _find_room(part: PartNode) -> void:
	var home := part.position
	var steps := [Vector2.ZERO]
	for ring in range(1, 40):
		for i in range(-ring, ring + 1): steps.append_array([Vector2(ring, i), Vector2(-ring, i), Vector2(i, ring), Vector2(i, -ring)])
	for step in steps:
		part.position = home + step * 20
		if _is_free(part): return
	part.position = home

func _is_free(part: PartNode) -> bool:
	var area := part.bounds()
	for pin: Pin in part.pins.values(): area = area.expand(pin.sheet_position())
	area = area.grow(9)
	for p: PartNode in to.parts():
		if p == part: continue
		if p.bounds().intersects(area) or p.pins.values().any(func(pin): return area.has_point(pin.sheet_position())): return false
	for w: Wire in to.wires(): if _runs_through(w, area): return false
	return true

static func _runs_through(wire: Wire, area: Rect2) -> bool:
	for i in wire.points.size() - 1:
		if Rect2(wire.points[i].min(wire.points[i + 1]), (wire.points[i] - wire.points[i + 1]).abs()).grow(0.1).intersects(area): return true
	return false

# ---- Cutting what must not be joined ----
func _cut() -> void:
	for turn in 1000:
		var theirs := nets_of(from)
		var colour := {}          # pin or power key -> net it belongs to
		for n in theirs:
			for k in theirs[n].pins.keys() + theirs[n].power.keys(): colour[k] = n
		if not _cut_one(nets_of(to), colour): return

func _cut_one(nets: Dictionary, colour: Dictionary) -> bool:
	for net: Dictionary in nets.values():
		for key in net.power:
			if colour.has(key): continue
			for p in net.power[key]: to.remove(p)
			return true
		var found := {}
		for k in net.pins.keys() + net.power.keys(): found[colour[k]] = true
		if found.size() < 2: continue
		# Where both drawings look the same, the wire that the other one lost is the one to go.
		var extra: Array = net.wires.filter(func(w): return not _has_twin(w, from))
		if extra and extra.size() * 2 <= net.wires.size():
			to.remove(extra[0])
			return true
		return _cut_between(net, colour)
	return false

## Walks from every pin along the wires. Where two nets meet, one piece is taken out.
func _cut_between(net: Dictionary, colour: Dictionary) -> bool:
	var owner := {}
	var queue := []
	for k in net.pins:
		owner[net.pins[k]] = colour[k]
		queue.append(net.pins[k])
	for k in net.power:
		for p in net.power[k]:
			owner[p.pins.values()[0]] = colour[k]
			queue.append(p.pins.values()[0])
	var rest: Array = net.labels.map(func(l): return l.pins.values()[0]) + net.wires
	var dots := to.junctions()
	while queue:
		var item: Node2D = queue.pop_front()
		for other: Node2D in owner.keys() + rest:
			if other == item or not _touch(item, other, dots): continue
			if not owner.has(other):
				owner[other] = owner[item]
				rest.erase(other)
				queue.append(other)
			elif owner[other] != owner[item]:
				_take_out(item, other)
				return true
	return false

func _take_out(a: Node2D, b: Node2D) -> void:
	var virtual := [a, b].filter(func(i): return i is Pin and not is_real(i.part()))
	if virtual: return to.remove(virtual[0].part())
	var wires := [b, a].filter(func(i): return i is Wire)
	if wires: return to.remove(wires[1] if wires.size() > 1 and _has_twin(wires[0], from) and not _has_twin(wires[1], from) else wires[0])
	_find_room(b.part())          # two parts touched each other
	to.dirty = true

static func _touch(a: Node2D, b: Node2D, dots: Array) -> bool:
	if a is Pin and b is Pin:
		return a.sheet_position().distance_to(b.sheet_position()) < Sheet.SNAP or a.part().pin_net(a) != "" and a.part().pin_net(a) == b.part().pin_net(b)
	if a is Pin: return b.segment_at(a.sheet_position()) >= 0
	if b is Pin: return a.segment_at(b.sheet_position()) >= 0
	return a.ends().any(func(e): return b.segment_at(e) >= 0) or b.ends().any(func(e): return a.segment_at(e) >= 0) \
		or dots.any(func(d): return a.segment_at(d.position) >= 0 and b.segment_at(d.position) >= 0)

static func _turned(points: PackedVector2Array) -> PackedVector2Array:
	var back := points.duplicate()
	back.reverse()
	return back

static func _has_twin(wire: Wire, sheet: Sheet) -> bool:
	var back := _turned(wire.points)
	return sheet.wires().any(func(w): return w.points == wire.points or w.points == back)

# ---- Joining what is missing ----
func _join() -> void:
	var theirs := nets_of(from)
	for net: Dictionary in theirs.values():
		if net.pins.is_empty() or net.pins.size() + net.power.size() < 2: continue
		if _pieces(net).size() < 2 and _lacks(net).is_empty(): continue
		_copy_wiring(net)
		for key in _lacks(net): _add_power(net.power[key][0], _pieces(net)[0])
		while true:
			var pieces := _pieces(net)
			if pieces.size() < 2: break
			_connect_pieces(net, pieces)

## The pins of their net, grouped by what is already joined here.
func _pieces(net: Dictionary) -> Array:
	var mine := nets_of(to)
	var out := []
	for n in mine: if net.pins.keys().any(func(k): return mine[n].pins.has(k)): out.append(mine[n])
	return out

## Power symbols that their net has and ours does not.
func _lacks(net: Dictionary) -> Array:
	var pieces := _pieces(net)
	return net.power.keys().filter(func(k): return not pieces.any(func(p): return p.power.has(k)))

## Where both drawings look the same, the new wires and symbols are the same too.
func _copy_wiring(net: Dictionary) -> void:
	var added := []
	for p: PartNode in net.labels + net.power.values().reduce(func(a, b): return a + b, []):
		if to.parts().any(func(q): return q.component() == p.component() and q.transform.is_equal_approx(p.transform)): continue
		added.append(_copy_part(p))
	for w: Wire in net.wires: if not _has_twin(w, to): added.append(to.add_wire(w.points))
	for j: Junction in from.junctions():
		if not to.junction_at(j.position) and net.wires.any(func(w): return w.segment_at(j.position) >= 0): added.append(to.add_junction(j.position))
	if added.is_empty(): return
	var removed := true
	while removed:
		removed = false
		for i in added.duplicate():
			var ends: Array = i.ends() if i is Wire else i.pins.values().map(func(p): return p.sheet_position()) if i is PartNode else []
			if ends.all(func(e): return _is_held(i, e)): continue
			to.remove(i)
			added.erase(i)
			removed = true
	var bad := added.any(func(i): return i is PartNode and not _is_free_of_bodies(i))
	if not bad:
		for piece in _pieces(net):
			if piece.pins.keys().any(func(k): return not net.pins.has(k)) or piece.power.keys().any(func(k): return not net.power.has(k)): bad = true
	if bad: for i in added: to.remove(i)

func _is_free_of_bodies(part: PartNode) -> bool:
	return not to.parts().any(func(p): return p != part and p.bounds().grow(-2).intersects(part.bounds().grow(-2)))

## Something other than `item` is joined to this point.
func _is_held(item: Node2D, at: Vector2) -> bool:
	return to.pins().any(func(p): return p.part() != item and p.sheet_position().distance_to(at) < Sheet.SNAP) \
		or to.wires().any(func(w): return w != item and w.segment_at(at) >= 0)

func _connect_pieces(net: Dictionary, pieces: Array) -> void:
	pieces.sort_custom(func(a, b): return a.pins.size() > b.pins.size())
	for key in net.power:          # another symbol of the same name does it
		for piece in pieces:
			if piece.power.has(key): continue
			_add_power(net.power[key][0], piece)
			return
	# The two pieces that are closest to each other.
	var best := []
	var least := INF
	for i in pieces.size():
		for j in i:
			for a: Pin in pieces[i].pins.values():
				for b: Pin in pieces[j].pins.values():
					var d := a.sheet_position().distance_to(b.sheet_position())
					if d < least:
						least = d
						best = [pieces[i], pieces[j]]
	if least < 1500 and _draw_wire(best[0], best[1]): return
	var label: String = ""
	for piece in best: for l in piece.labels: label = l.net_name()
	if label == "": label = best[0].pins.keys()[0].replace("/", "_")
	for piece in best: if piece.labels.is_empty(): _add_symbol(LABEL, { "net": label }, piece)
	if _pieces(net).size() >= pieces.size():      # two different names meet: one more label joins them
		_add_symbol(LABEL, { "net": label }, best[0] if best[1].labels.any(func(l): return l.net_name() == label) else best[1])

func _draw_wire(a: Dictionary, b: Dictionary) -> bool:
	var own: Array = a.pins.values() + b.pins.values() + a.wires + b.wires
	for p in a.labels + b.labels: own.append_array(p.pins.values())
	var starts := {}
	for pin: Pin in a.pins.values(): starts[WireRouter.cell(pin.sheet_position())] = _way(pin)
	var goals := {}
	for w: Wire in b.wires:
		for i in w.points.size() - 1: for c in WireRouter.cells_between(w.points[i], w.points[i + 1]): goals[c] = Vector2i.ZERO
	for pin: Pin in b.pins.values(): goals[WireRouter.cell(pin.sheet_position())] = _way(pin)
	var path := WireRouter.new(to, own).route(starts, goals)
	if path.size() < 2: return false
	var wire := to.add_wire(path)
	for pin: Pin in a.pins.values() + b.pins.values():         # pins that are not on the grid
		for i in 2:
			if pin.sheet_position().distance_to(path[-i]) < 8 and pin.sheet_position() != path[-i]: wire.move_end(i == 0, pin.sheet_position())
	to.dirty = true
	return true

static func _way(pin: Pin) -> Vector2i:
	return Vector2i((pin.part().orientation().basis_xform(Pin.DIRECTIONS[pin.side])).round())

func _add_power(example: PartNode, piece: Dictionary) -> void:
	_add_symbol(example.component(), { "net": example.net_name(), "voltage": example.get("voltage") }, piece)

## Puts a power symbol or a label next to a pin of this piece, with a short wire.
func _add_symbol(path: String, values: Dictionary, piece: Dictionary) -> void:
	var part: PartNode = load(path).instantiate()
	for v in values: part.set(v, values[v])
	to.add_part(part)
	var foot: Pin = part.pins.values()[0]
	var keep := [Transform2D.IDENTITY] if path != LABEL else [Transform2D.IDENTITY, Transform2D.FLIP_X]
	var fallback: Pin = piece.pins.values()[0]
	for pin: Pin in piece.pins.values():
		var at := pin.sheet_position()
		var out := Vector2(_way(pin))
		for distance in [20, 40, 60, 80, 110, 140]:
			for drop in [0, 20, -20]:
				for look in keep:
					part.transform = look
					var corner: Vector2 = at + out * distance
					var end: Vector2 = corner + Vector2(0, drop) if out.y == 0 else corner
					if drop and out.y != 0: continue
					part.position = end - look.basis_xform(foot.position)
					if not _is_free(part): continue
					var way := PackedVector2Array([at, corner, end]) if drop else PackedVector2Array([at, end])
					if not _is_clear(way, piece, pin): continue
					to.add_wire(way)
					return
	part.position = fallback.sheet_position() - foot.position

## Nothing foreign lies under this way.
func _is_clear(way: PackedVector2Array, piece: Dictionary, start: Pin) -> bool:
	var probe: Wire = Sheet.WIRE.instantiate()
	probe.points = way
	var ok := true
	for pin in to.pins(): if pin != start and probe.segment_at(pin.sheet_position()) >= 0 and pin.sheet_position() != way[-1]: ok = false
	for w: Wire in to.wires():
		if not ok: break
		if w in piece.wires and w.is_end(way[0]):
			if w.lies_along(way[0], way[1]): ok = false
		elif w.ends().any(func(e): return probe.segment_at(e) >= 0) or Array(way.slice(1)).any(func(p): return w.segment_at(p) >= 0): ok = false
		else: for i in way.size() - 1: if w.lies_along(way[i], way[i + 1]): ok = false
	for p: PartNode in to.parts():
		if p == start.part() or not is_real(p): continue
		if _runs_through(probe, p.bounds()): ok = false
	probe.free()
	return ok

# ---- Wires left over after something was removed ----
func _loose_wires() -> Array:
	return to.loose_wires()

## Removes wires that lost what they were joined to, unless the other drawing has them too.
func _trim(before: Array) -> void:
	var twins := {}
	for w in from.wires():
		twins[w.points] = true
		twins[_turned(w.points)] = true
	var known := {}
	for w in before: known[w] = true
	while true:
		var now := _loose_wires().filter(func(w): return not known.has(w) and not twins.has(w.points))
		if now.is_empty(): return
		for w in now: to.remove(w)

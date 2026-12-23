@tool
class_name Sheet
extends Node2D
## A circuit. Open one from res://circuits in the Godot editor to move parts by hand:
## instances of res://components go under Parts, wire.tscn instances under Wires.

const WIRE := preload("res://schematic/wire.tscn")
const JUNCTION := preload("res://schematic/junction.tscn")
const BUS := preload("res://schematic/bus.tscn")
const SNAP := 0.5
## The sheets of a drawing lie next to each other, this far apart.
@export_storage var pitch := 1300.0
## For each sheet that came from KiCad: { file, scope, uuid, block, size, paper, version, extra }.
@export_storage var page_info := []
## The library symbols of KiCad parts, as text: name -> symbol.
@export_storage var symbols := {}
## The frame around the sheets, see FrameDesign: "", "kicad" or the text of a .kicad_wks file.
@export_storage var frame := ""
## Texts that a drawing can use as ${name}, from KiCad's project file.
@export_storage var variables := {}
## KiCad's names for groups of wires: name -> members.
@export_storage var bus_aliases := {}

# Read from circuits that were saved when a sheet had only one Pico.
@export_storage var firmware := ""
@export_storage var language := "c"
@export_storage var code := {}

## A schematic is only a drawing: it has symbols instead of boards, and no voltages.
@export_storage var schematic := false
## Names of the sheets. Net labels reach across all of them.
@export_storage var pages := PackedStringArray(["Sheet 1"])

## What is measured here, see Probes.
@export_storage var probes := []

## The net classes, as in KiCad's project file, see NetClasses.
@export_storage var net_settings := {}

var dirty := true          ## set after any edit: the nets are traced again
var short_count := 0
var _net_count := 0
var _titles := {}          # net -> its name
var _traced := 0           ## how often the nets were traced, and which of these the schematic shows
var _drawn := 0
var _junctions := {}       ## position -> net
var _next_number := {}     ## where take_part() starts to look
var _pin_track := {}       ## editor only: pin -> last position, so wires follow moved parts

@onready var _dots := Node2D.new()

func _ready() -> void:
	add_child(_dots, false, INTERNAL_MODE_BACK)
	_dots.draw.connect(_draw_junctions)
	if Engine.is_editor_hint(): return
	for w in wires() + buses(): w.bake()

func parts() -> Array: return $Parts.get_children().filter(func(n): return n is PartNode and not n.is_queued_for_deletion())
func picos() -> Array: return parts().filter(func(p): return "board" in p)
func wires() -> Array: return $Wires.get_children().filter(func(n): return n is Wire and not n is Bus and not n.is_queued_for_deletion())
func buses() -> Array: return $Wires.get_children().filter(func(n): return n is Bus and not n.is_queued_for_deletion())
func junctions() -> Array: return $Wires.get_children().filter(func(n): return n is Junction and not n.is_queued_for_deletion())
func notes() -> Array: return $Wires.get_children().filter(func(n): return n is Note and not n.is_queued_for_deletion())
func items() -> Array: return notes() + buses() + wires() + junctions() + parts()

func pins() -> Array[Pin]:
	var out: Array[Pin] = []
	for p in parts(): out.append_array(p.pins.values())
	return out

# ---- Editing ----
func add_part(part: PartNode, wanted := "") -> void:
	if wanted == "" or $Parts.has_node(wanted):
		var n := 1
		while $Parts.has_node(part.prefix + str(n)): n += 1
		wanted = part.prefix + str(n)
	part.name = wanted
	$Parts.add_child(part)
	part.owner = self
	part.placed()
	dirty = true

func add_wire(points: PackedVector2Array) -> Wire:
	var w: Wire = WIRE.instantiate()
	w.points = points
	adopt(w)
	return w

func add_bus(points: PackedVector2Array) -> Bus:
	var b: Bus = BUS.instantiate()
	b.points = points
	adopt(b)
	return b

func bus_at(at: Vector2) -> Bus:
	for b in buses(): if b.segment_at(at) >= 0: return b
	return null

## The next name of the bus that no wire on it has.
func free_name(bus: Bus) -> String:
	trace_nets()
	var nets := wires().filter(func(w): return w.ends().any(func(e): return bus.segment_at(e) >= 0)).map(func(w): return w.net)
	var used := parts().filter(func(p): return p.net_name() and p.pins.values()[0].net in nets).map(func(p): return p.net_name())
	for n in bus.names(): if n not in used: return n
	return ""

# ---- Pages ----
func page_of(at: Vector2) -> int: return clampi(roundi(at.x / pitch), 0, pages.size() - 1)
func info(page: int) -> Dictionary: return page_info[page] if page < page_info.size() else {}
## The sheet as an area of the drawing.
func page_area(page: int) -> Rect2:
	var size: Vector2 = info(page).get("size", Vector2(1200, 840))
	return Rect2((Vector2(page * pitch, 0) - size / 2).snappedf(10), size)
func items_on(page: int) -> Array: return items().filter(func(i): return page_of(i.bounds().get_center()) == page)

## Only an empty one. What is on the sheets behind it moves up.
func remove_page(page: int) -> bool:
	if pages.size() < 2 or items_on(page): return false
	var block := Hierarchy.block_of(self, page)
	if block: remove(block)
	var by := Transform2D(0, Vector2(-pitch, 0))
	for i in range(page + 1, pages.size()):
		for item in items_on(i):
			if item is Wire: item.points = by * item.points
			else: item.position = by * item.position
	pages.remove_at(page)
	page_info = page_info.duplicate()      # the undo history holds the old one
	if page < page_info.size(): page_info.remove_at(page)
	dirty = true
	return true

func add_junction(at: Vector2) -> Junction:
	var j: Junction = JUNCTION.instantiate()
	j.position = at
	adopt(j)
	return j

func junction_at(at: Vector2) -> Junction:
	for j in junctions(): if j.position.distance_to(at) < SNAP: return j
	return null

## Takes in a wire or a junction.
func adopt(item: Node2D) -> void:
	_name(item)
	$Wires.add_child(item, true)
	item.owner = self
	if item is Wire: item.simplify(_joints())
	dirty = true

## Takes in a wire, a junction or a note as it is.
func take(item: Node2D) -> void:
	_name(item)
	$Wires.add_child(item, true)
	item.owner = self
	dirty = true

## Godot looks for a free name from the start each time, which takes long in a big drawing.
func _name(item: Node2D) -> void:
	var base := String(item.name).rstrip("0123456789")
	var n: int = _next_number.get(base, 1)
	while $Wires.has_node(base + str(n)): n += 1
	_next_number[base] = n + 1
	item.name = base + str(n)

## Takes in a part as it is, under this reference, or under the next free one. Returns the one it got.
func take_part(part: PartNode, ref: String) -> String:
	var wanted := ref.validate_node_name()
	if wanted == "" or "?" in wanted or $Parts.has_node(wanted):
		var base := wanted.replace("?", "").rstrip("0123456789")
		if base == "": base = part.prefix
		var n: int = _next_number.get(base, 1)
		while $Parts.has_node(base + str(n)): n += 1
		_next_number[base] = n + 1
		wanted = base + str(n)
	part.name = wanted
	$Parts.add_child(part)
	part.owner = self
	dirty = true
	return wanted

## Gives parts other references: old one -> new one. The units of a chip keep their letters.
func rename_parts(names: Dictionary) -> void:
	var wanted := {}
	for part in parts():
		var ref: String = part.package_ref()
		if names.has(ref) and not part.is_drawn_only(): wanted[part] = names[ref] + String(part.name).trim_prefix(ref)
	for part in wanted: part.name = "Moved" + part.name       # two may change places
	for part in wanted:
		if $Parts.has_node(wanted[part]): $Parts.get_node(wanted[part]).name = "Moved" + wanted[part]       # a label or power symbol
		part.name = wanted[part]
	_next_number.clear()
	dirty = true

## Straightens all wires, and removes those that shrank to a point.
func tidy_wires() -> void:
	var joints := _joints()
	for w: Wire in wires():
		w.simplify(joints)
		if w.points.size() < 2: remove(w)

## Every point where something can be joined to a wire.
func _joints() -> Array:
	var out: Array = pins().map(func(p): return p.sheet_position()) + junctions().map(func(j): return j.position)
	for w in wires(): out.append_array(w.ends())
	return out

## Removes junctions that no longer sit on a wire.
func prune_junctions() -> void:
	var dots := {}         # part of the sheet -> junctions that are not on a wire so far
	for j in junctions(): dots.get_or_add(_cell(j.position), []).append([j.position, j])
	var held := {}
	for w in wires(): for near in _near(w, dots): if not held.has(near[1]) and w.segment_at(near[0]) >= 0: held[near[1]] = true
	for j in junctions(): if not held.has(j): remove(j)

## Which ends of a wire (0 first, 1 last) are joined to a pin or another wire.
func joined_ends(wire: Wire) -> Array:
	return [0, 1].filter(func(i): return _meets(wire, wire.ends()[i]))

## Nothing is joined to the wire anywhere, so it can be moved as a whole.
func is_loose(wire: Wire) -> bool:
	if joined_ends(wire): return false
	if pins().any(func(p): return wire.segment_at(p.sheet_position()) >= 0): return false
	if junctions().any(func(j): return wire.segment_at(j.position) >= 0): return false
	return not wires().any(func(w): return w != wire and w.ends().any(func(e): return wire.segment_at(e) >= 0))

func _meets(wire: Wire, at: Vector2) -> bool:
	return pins().any(func(p): return p.sheet_position().distance_to(at) < SNAP) \
		or wires().any(func(w): return w != wire and w.segment_at(at) >= 0)

## Where all wires and junctions are, for restore_wiring().
func wiring() -> Dictionary:
	var out := {}
	for w in wires(): out[w] = w.points
	for j in junctions(): out[j] = j.position
	return out

func restore_wiring(was: Dictionary) -> void:
	for i in was: i.set("points" if i is Wire else "position", was[i])

## Slides a segment of a wire; wires and junctions joined to that segment come along.
## A wire lying under the segment stays.
func slide_wire(wire: Wire, segment: int, to: Vector2) -> void:
	var horizontal := wire.is_horizontal(segment)
	var run := [wire.points[segment], wire.points[segment + 1]]
	var fixed := joined_ends(wire)
	var moved := func(p: Vector2) -> Vector2: return Vector2(p.x, to.y) if horizontal else Vector2(to.x, p.y)
	var stays := fixed.map(func(i): return wire.ends()[i])
	var along := func(p: Vector2) -> bool:
		return Geometry2D.get_closest_point_to_segment(p, run[0], run[1]).distance_to(p) < SNAP \
			and not stays.any(func(s): return s.distance_to(p) < SNAP)
	var moves := {}
	for w in wires():
		if w != wire and not w.lies_along(run[0], run[1]):
			for e in w.ends(): if along.call(e): moves[_key(e)] = moved.call(e)
	for p in pins(): moves.erase(_key(p.sheet_position()))
	for j in junctions(): if along.call(j.position): j.position = moved.call(j.position)
	wire.slide(segment, to, fixed)
	follow(moves, [wire])

func remove(item: Node) -> void:
	item.get_parent().remove_child(item)
	item.queue_free()
	dirty = true

## Wire ends that sit on a moved pin follow it. `moves` maps old to new positions.
func follow(moves: Dictionary, skip: Array = []) -> void:
	for w: Wire in wires():
		if w in skip: continue
		var ends := w.ends()
		var to := ends.map(func(e): return moves.get(_key(e)))
		if to[0] != null and to[1] != null and (to[0] - ends[0]).is_equal_approx(to[1] - ends[1]):
			w.points = Transform2D(0, to[0] - ends[0]) * w.points
		else:
			for i in 2:
				if to[i] != null: w.move_end(i == 0, to[i])
	dirty = true

func _process(_dt: float) -> void:
	if not Engine.is_editor_hint(): return
	var moves := {}
	for pin in pins():
		var now := pin.sheet_position()
		if _pin_track.has(pin) and not _pin_track[pin].is_equal_approx(now): moves[_key(_pin_track[pin])] = now
		_pin_track[pin] = now
	if moves: follow(moves)

static func _key(p: Vector2) -> Vector2i: return Vector2i(p.round())

# ---- Nets: what is joined to what ----
func trace_nets() -> void:
	dirty = false
	Hierarchy.update_scopes(self)
	_traced += 1
	_titles.clear()
	var all_pins := pins()
	var all_wires := wires()
	var dots := junctions()
	var parent := range(all_pins.size() + all_wires.size() + dots.size())
	var arms := {}         # point -> wires and pins meeting there
	var first_at := {}     # point or net name -> index
	var cells := {}        # part of the sheet -> [[position, index]] of what is there: big drawings have thousands
	var put := func(at: Vector2, index: int) -> void: cells.get_or_add(_cell(at), []).append([at, index])
	var joints := _name_joints()
	for i in all_pins.size():
		var pin := all_pins[i]
		var at := pin.sheet_position()
		put.call(at, i)
		pin.connected = first_at.has(_key(at))
		if pin.connected:
			_join(parent, i, first_at[_key(at)])
			all_pins[first_at[_key(at)]].connected = true
		else: first_at[_key(at)] = i
		if not pin.part() is SheetLabel: arms[_key(at)] = arms.get(_key(at), 0) + 1
		var label := pin.part().pin_net(pin)
		if label: _join(parent, i, first_at.get_or_add("net " + _joint(joints, label), i))
	var ends := {}         # part of the sheet -> ends of wires
	for wi in all_wires.size(): for e: Vector2 in all_wires[wi].ends(): ends.get_or_add(_cell(e), []).append([e, all_pins.size() + wi])
	# Wires that meet on a bus are not joined there.
	var on_bus := {}
	for b in buses(): for near in _near(b, ends): if b.segment_at(near[0], SNAP) >= 0: on_bus[near[0]] = true
	for part_of in ends.values():
		for e in part_of:
			if on_bus.has(e[0]): continue
			arms[_key(e[0])] = arms.get(_key(e[0]), 0) + 1
			put.call(e[0], e[1])
	for k in dots.size(): put.call(dots[k].position, all_pins.size() + all_wires.size() + k)
	for wi in all_wires.size():
		var w: Wire = all_wires[wi]
		var node := all_pins.size() + wi
		var crossed := {}
		for near in _near(w, cells):
			if near[1] == node or w.segment_at(near[0], SNAP) < 0: continue
			_join(parent, node, near[1])
			if near[1] < all_pins.size(): all_pins[near[1]].connected = true
			if not w.is_end(near[0]): crossed[_key(near[0])] = true
		for at in crossed: if arms.has(at): arms[at] += 2
	for k in dots.size():
		for near in cells.get(_cell(dots[k].position), []):
			if near[1] < all_pins.size() and near[0].distance_to(dots[k].position) < SNAP: _join(parent, all_pins.size() + all_wires.size() + k, near[1])
	var ids := {}
	for i in parent.size():
		var net: int = ids.get_or_add(_root(parent, i), ids.size())
		if i < all_pins.size(): all_pins[i].net = net
		else: (all_wires[i - all_pins.size()] if i < all_pins.size() + all_wires.size() else dots[i - all_pins.size() - all_wires.size()]).net = net
	_net_count = ids.size()
	_junctions.clear()
	for w in all_wires:
		for e in w.ends():
			if arms.get(_key(e), 0) > 2: _junctions[_key(e)] = w.net
	for at in arms:
		if arms[at] > 2 and first_at.has(at): _junctions[at] = all_pins[first_at[at]].net

const CELL := 100.0
static func _cell(p: Vector2) -> Vector2i: return Vector2i((p / CELL).floor())

## What is in the parts of the sheet that a wire runs through.
static func _near(w: Wire, cells: Dictionary) -> Array:
	var out := []
	var seen := {}
	for i in w.points.size() - 1:
		var from := _cell(w.points[i].min(w.points[i + 1]) - Vector2.ONE)
		var to := _cell(w.points[i].max(w.points[i + 1]) + Vector2.ONE)
		for x in range(from.x, to.x + 1):
			for y in range(from.y, to.y + 1):
				var c := Vector2i(x, y)
				if seen.has(c): continue
				seen[c] = true
				out.append_array(cells.get(c, []))
	return out

## Wires with an end that nothing else is joined to.
func loose_wires() -> Array:
	var cells := {}
	for p in pins(): cells.get_or_add(_cell(p.sheet_position()), []).append([p.sheet_position(), null])
	var all := wires()
	var ends := {}         # part of the sheet -> [[end, wire]]
	for w in all: for e: Vector2 in w.ends(): ends.get_or_add(_cell(e), []).append([e, w])
	var held := {}
	for w in all: for near in _near(w, ends): if near[1] != w and w.segment_at(near[0]) >= 0: held[[near[1], near[0]]] = true
	var on_pin := func(e: Vector2) -> bool:
		for x in [-1, 1]: for y in [-1, 1]:
			for near in cells.get(_cell(e + Vector2(x, y) * SNAP), []): if near[0].distance_to(e) < SNAP: return true
		return false
	return all.filter(func(w): return w.ends().any(func(e): return not held.has([w, e]) and not on_pin.call(e)))

## Names of one net that are spelled differently: a bus can carry D3 of one sheet as DATA3 of the next.
## Name -> another name of the same net, see _joint().
func _name_joints() -> Dictionary:
	var out := {}
	# KiCad: a global name and a local one that is spelled the same are one net if both are on one sheet.
	if page_info:
		for p: PartNode in parts():
			if p is KicadPart and p.power and p.value or p is SheetLabel and p.kind == "Global":
				_name_joint(out, p.net_name(), p.scope + p.net_name() if p is SheetLabel else info(page_of(p.position)).get("scope", "/") + p.net_name())
	var lines := buses()
	if lines.is_empty(): return out
	var parent := range(lines.size())
	for i in lines.size():
		var area: Rect2 = lines[i].bounds().grow(1)
		for j in lines.size():
			if i != j and lines[j].ends().any(func(e): return area.has_point(e) and lines[i].segment_at(e) >= 0): _join(parent, i, j)
	var labels := {}       # bus -> the label that says what is in it, as member -> net
	var named := {}        # bus -> what its first pin calls its members
	var ports := {}        # bus -> the same for each pin of a sheet symbol
	for p: PartNode in parts():
		if not (p is SheetLabel or p is SheetBlock): continue
		for pin: Pin in p.pins.values():
			var text: String = p.net if p is SheetLabel else pin.net_label
			if not Bus.is_bus(text): continue
			var at := pin.sheet_position()
			var line := lines.find_custom(func(l): return l.bounds().grow(1).has_point(at) and l.segment_at(at) >= 0)
			if line < 0: continue
			var members := Bus.members_of(text, bus_aliases)
			var bare := members.duplicate()
			for m in members: members[m] = ("" if p is SheetLabel and p.kind == "Global" else p.scope) + members[m]
			line = _root(parent, line)
			if p is SheetBlock:
				ports.get_or_add(line, []).append(members)
				# Without a label the bus is called like the pin.
				var outside: String = info(page_of(p.position)).get("scope", "/")
				for m in bare: bare[m] = outside + bare[m]
				named.get_or_add(line, bare)
			else:
				if members.size() > labels.get(line, {}).size(): labels[line] = members
				if p.kind == "Global": for m in members: _name_joint(out, members[m], p.scope + bare[m])       # wires that leave a global bus have local names
	for line in ports:
		var known: Dictionary = labels.get(line, named[line])
		for port in ports[line]:
			for m in port: _name_joint(out, known.get_or_add(m, port[m]), port[m])
	return out

static func _joint(joints: Dictionary, label: String) -> String:
	while joints.has(label): label = joints[label]
	return label

static func _name_joint(joints: Dictionary, a: String, b: String) -> void:
	a = _joint(joints, a)
	b = _joint(joints, b)
	if a != b: joints[b] = a

static func _root(parent: Array, i: int) -> int:
	while parent[i] != i:
		parent[i] = parent[parent[i]]
		i = parent[i]
	return i

static func _join(parent: Array, a: int, b: int) -> void:
	parent[_root(parent, a)] = _root(parent, b)

# ---- Voltages: strong sources win, weak ones and resistors fill in, two different strong ones short ----
var links := []            ## resistances between nodes: [node, node, ohms]
var _drives := []          # [node, volts, part, pin]
var _pulls := []           # the same, and ohms
var measured := {}         ## pin -> volts, or "short", from the IC engine: it calculates these nets itself
var _known := {}           # the same by node
var _last := {}            # node -> volts, where the next calculation starts

func solve(dt: float) -> void:
	if dirty:
		trace_nets()
		_last.clear()
	var all := parts()
	var parent := range(_net_count)
	for p: PartNode in all:
		for pair in p.connects(): _join(parent, p.pins[pair[0]].net, p.pins[pair[1]].net)
	_drives.clear()
	_pulls.clear()
	links.clear()
	_known.clear()
	for pin in measured: if is_instance_valid(pin): _known[_root(parent, pin.net)] = measured[pin]
	for p: PartNode in all:
		var driven := p.sources()
		for pin in driven: _drives.append([_root(parent, p.pins[pin].net), driven[pin], p, pin])
		var pulled := p.weak()
		for pin in pulled: _pulls.append([_root(parent, p.pins[pin].net), pulled[pin], p, pin, p.pull_ohms()])
		for r in p.resistors():
			var ends := [_root(parent, p.pins[r[0]].net), _root(parent, p.pins[r[1]].net)]
			if ends[0] != ends[1]: links.append(ends + [maxf(r[2], 0.001)])
	var result := _levels(_drives, _pulls)
	var level: Dictionary = result[0]
	var is_weak: Dictionary = result[1]
	var shorted: Dictionary = result[2]
	_last = level
	short_count = shorted.size()
	for p: PartNode in all:
		for pin: Pin in p.pins.values():
			var n := _root(parent, pin.net)
			pin.shorted = shorted.has(n)
			pin.volts = NAN if pin.shorted else level.get(n, NAN)
			pin.weak = is_weak.has(n)
			pin.node = n
		p.update_part(dt)
	for w: Wire in wires():
		var n := _root(parent, w.net)
		w.default_color = Palette.net(level.get(n, NAN), shorted.has(n))
	for j: Junction in junctions():
		var n := _root(parent, j.net)
		j.get_node("Dot").color = Palette.net(level.get(n, NAN), shorted.has(n))
	_dots.set_meta("colors", _junctions.keys().map(func(at):
		var n := _root(parent, _junctions[at])
		return Palette.net(level.get(n, NAN), shorted.has(n))))
	_dots.queue_redraw()

## Shows wires and dots without voltages.
func show_plain() -> void:
	if dirty: trace_nets()
	if _drawn == _traced: return
	_drawn = _traced
	var classes := NetClasses.of(self)
	for w: Wire in wires():
		var color := NetClasses.color(NetClasses.find(self, classes[w.net])) if classes.has(w.net) else Color.TRANSPARENT
		w.default_color = color if color.a > 0 else Palette.IDLE
	for j: Junction in junctions(): j.get_node("Dot").color = Palette.IDLE
	_dots.set_meta("colors", _junctions.keys().map(func(_at): return Palette.IDLE))
	_dots.queue_redraw()

## Name of a pin's net as KiCad writes it: the label or power symbol on it, or else its first pin.
func net_title(net: int) -> String:
	if _titles.is_empty():
		var rank := {}
		var count := {}
		for p: PartNode in parts():
			for pin: Pin in p.pins.values():
				# As in KiCad: a global name wins over one of a sheet, and the sheet above over the one inside.
				var own := p.pin_net(pin)
				var weight := 1000 - own.count("/") if own else 0
				if not own and p.is_drawn_only(): continue
				count[pin.net] = count.get(pin.net, 0) + (2 if own else 1)
				if rank.get(pin.net, -1) >= weight: continue
				rank[pin.net] = weight
				_titles[pin.net] = own if own else "Net-(%s-%s)" % [p.name, pin.label if pin.label else String(pin.name)]
		for n in count: if count[n] < 2: _titles.erase(n)
	return _titles.get(net, "not connected")

func node_count() -> int: return _net_count

## Weak sources: [node, volts, part, pin, ohms]
func pulls() -> Array: return _pulls

## Voltage that the live pins of other parts put on a node, or NAN.
func driven_without(node: int, parts_out: Array) -> float:
	for d in _drives: if d[0] == node and d[2] not in parts_out: return d[1]
	return NAN

## Nodes with their voltage, held by something other than the live pins of `without`: ground, supplies, switches to them.
func fixed_nodes(without: Array) -> Dictionary:
	var out := {}
	for d in _drives: if not (d[2] in without and d[3] in d[2].live_pins()): out[d[0]] = d[1]
	return out

## Node voltages as they would be without the live pins of these parts. Nodes that float are missing.
func levels_without(parts_out: Array) -> Dictionary:
	var keep := func(d): return not (d[2] in parts_out and d[3] in d[2].live_pins())
	return _levels(_drives.filter(keep), _pulls.filter(keep))[0]

## [node -> volts, nodes that are only pulled, nodes with a short circuit]
func _levels(drives: Array, pulls: Array) -> Array:
	var level := {}
	var shorted := {}
	var weak := {}
	for n in _known:
		if _known[n] is String: shorted[n] = true
		else: level[n] = _known[n]
	for d in drives:
		if not _known.has(d[0]) and absf(level.get_or_add(d[0], d[1]) - d[1]) > 0.05: shorted[d[0]] = true
	if links.is_empty() and pulls.is_empty(): return [level, weak, shorted]
	var near := {}         # node that nothing holds -> [[other node or null, volts, 1 / ohms]]
	for p in pulls: if not level.has(p[0]): near.get_or_add(p[0], []).append([null, p[1], 1.0 / p[4]])
	for l in links:
		for i in 2: if not level.has(l[i]): near.get_or_add(l[i], []).append([l[1 - i], level.get(l[1 - i]), 1.0 / l[2]])
	# What a source reaches through resistors, first from the strong ones, then from the pulls.
	var reached := {}
	for strong in [true, false]:
		var todo := []
		for n in near:
			if not reached.has(n) and near[n].any(func(c): return c[1] != null and (c[0] != null) == strong): todo.append(n)
		while todo:
			var n = todo.pop_back()
			if reached.has(n): continue
			reached[n] = _last.get(n, 0.0)
			if not strong: weak[n] = true
			for c in near[n]: if c[1] == null and not reached.has(c[0]): todo.append(c[0])
	for turn in 100:
		var change := 0.0
		for n in reached:
			var current := 0.0
			var conductance := 0.0
			for c in near[n]:
				current += c[2] * (c[1] if c[1] != null else reached[c[0]])
				conductance += c[2]
			change = maxf(change, absf(current / conductance - reached[n]))
			reached[n] = current / conductance
		if change < 0.0005: break
	level.merge(reached)
	return [level, weak, shorted]

## Reads 220, 4.7k, 4k7, 1M or 10 kΩ.
static func ohms(text: String) -> float:
	var m := RegEx.create_from_string("([\\d.]+) ?([kKMR]?)(\\d*)").search(text)
	if not m: return 0.0
	var number := (m.get_string(1) + ("." + m.get_string(3) if m.get_string(3) else "")).to_float()
	return number * { "k": 1e3, "K": 1e3, "M": 1e6 }.get(m.get_string(2), 1.0)

func _draw_junctions() -> void:
	var colors: Array = _dots.get_meta("colors", [])
	for i in colors.size(): _dots.draw_circle(Vector2(_junctions.keys()[i]), 3.2, colors[i], true, -1, true)

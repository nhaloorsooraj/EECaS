class_name KicadBoardWriter
## Writes a board as a KiCad file. A board that came from one keeps its text: only what was changed in the workbench is written anew,
## so nothing gets lost that the workbench does not know.
##
## PcbBoard.sums has a number for each thing as it was in the file. If it is another one now, the thing was changed.

const NEW_FILE := """(kicad_pcb
	(version 20241229)
	(generator "eecas")
	(generator_version "1.0")
	(general
		(thickness 1.6)
		(legacy_teardrops no)
	)
	(paper "A3")
	(layers)
	(setup
		(pad_to_mask_clearance 0)
		(allow_soldermask_bridges_in_footprints no)
	)
	(net 0 "")
	(embedded_fonts no)
)
"""
## Layers of a new board: KiCad's number and name.
const OTHER_LAYERS := { 9: "F.Adhes", 11: "B.Adhes", 13: "F.Paste", 15: "B.Paste", 5: "F.SilkS", 7: "B.SilkS", 1: "F.Mask", 3: "B.Mask", 17: "Dwgs.User", 19: "Cmts.User", 21: "Eco1.User", 23: "Eco2.User", 25: "Edge.Cuts", 27: "Margin",
	31: "F.CrtYd", 29: "B.CrtYd", 35: "F.Fab", 33: "B.Fab" }
const ORIGINS := [["origin", "aux_axis_origin"], ["grid_at", "grid_origin"]]
const NAMED_NETS := 20251028      ## since this version a net has no number

var board: PcbBoard
var _chunks: PackedStringArray    # the text of each thing in the file, without its first bracket
var _place := {}                  # id -> its chunk
var _named := false
var _numbers := {}                # net -> number, in files before KiCad 10
var _added := PackedStringArray()

## Returns what went wrong, or "".
static func save(path: String, own: PcbBoard) -> String:
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if not file or not file.store_string(text(own)): return "%s cannot be written" % path.get_file()
	file.close()
	var failed := DirAccess.rename_absolute(path + ".new", path)
	return "%s: %s" % [path.get_file(), error_string(failed)] if failed else ""

## The board afterwards has this text as its source.
static func text(own: PcbBoard) -> String:
	var w := KicadBoardWriter.new()
	w.board = own
	own.source = w._text()
	return own.source

## What is compared with the file.
static func sum(thing: Dictionary) -> int:
	if thing.has("footprint"): return JSON.stringify(_plain([thing.at, thing.angle, thing.back] + (["locked"] if thing.get("locked") else []))).hash()      # the rest of a part is compared in _write_part
	var plain := thing.duplicate()
	for key in ["net", "filled", "id", "group"]: plain.erase(key)
	return JSON.stringify(_plain(plain), "", true).hash()

static func _plain(value: Variant) -> Variant:
	if value is int: return float(value)
	if value is Array or value is PackedVector2Array: return Array(value).map(_plain)
	if value is Dictionary:
		var out := {}
		for key in value: out[key] = _plain(value[key])
		return out
	return value

func _text() -> String:
	_split(board.source if board.source else NEW_FILE)
	_write_layers()
	_write_origins()
	_write_page()
	for ref in board.parts: _write_part(ref)
	var net := {}
	for i in board.items: if i.kind != "pad": net["%s %d" % [i.kind, i.index]] = "" if i.net.begins_with("unconnected-(") else board.file_name(i.net)
	for i in board.tracks.size(): _write(board.tracks[i], "segment", _put_track, net.get("track %d" % i, ""))
	for i in board.vias.size(): _write(board.vias[i], "via", _put_via, net.get("via %d" % i, ""))
	for i in board.zones.size(): _write_zone(i)
	for d in board.drawings: _write(d, d.shape if d.shape in ["table", "dimension", "image", "barcode", "point"] else "gr_" + d.shape, _put_drawing, "", "gr_")
	for t in board.texts:
		var d := { "layer": "B.SilkS" if t.back else "F.SilkS", "shape": "text", "text": t.text, "p": [t.at], "size": [t.height, t.height], "pen": 0.15, "angle": 0.0, "align": [0, 0], "mirror": bool(t.back), "italic": false }
		if t.has("id"): d.id = t.id
		_write(d, "gr_text", _put_drawing, "", "gr_")
		t.id = d.id
	_write_edge()
	_write_groups()
	_write_constraints()
	# What is still in its place was not found on the board: somebody deleted it.
	for id in _place: if board.sums.has(id):
		_chunks[_place[id]] = ""
		board.sums.erase(id)
	var out := PackedStringArray()
	for c in _chunks: if c: out.append(c)
	var tail := out.size()
	if out[-1].begins_with("embedded_fonts"): tail -= 1
	out = out.slice(0, tail) + _added + out.slice(tail)
	return "\n\t(".join(out) + "\n)\n"

# ---- The text in pieces ----
func _split(source: String) -> void:
	source = source.replace("\r\n", "\n").strip_edges()
	_chunks = source.trim_suffix("\n)").split("\n\t(")
	# Written by another program or an old KiCad, or with files inside, which KiCad does not indent as the rest.
	if _chunks.size() < 2 or Array(_chunks.slice(1)).any(func(c): return not _is_whole(c)):
		_chunks = Sexpr.write(Sexpr.parse(source)).trim_suffix("\n)").split("\n\t(")
	for n in range(1, _chunks.size()):
		var c := _chunks[n]
		if c.begins_with("version"): _named = c.get_slice(" ", 1).to_int() >= NAMED_NETS
		elif c.begins_with("net "):
			var item := _parse(c)
			_numbers[str(item[2])] = str(item[1])
		else:
			var id := _id_in(c)
			_place["#%d" % n if id == "" or _place.has(id) else id] = n

static func _is_whole(chunk: String) -> bool:
	if chunk.count("(") + 1 == chunk.count(")"): return true
	var depth := 1
	for m in Sexpr._token.search_all(chunk):
		var word := m.get_string()
		if word == "(": depth += 1
		elif word == ")": depth -= 1
	return depth == 0

static func _id_in(chunk: String) -> String:
	for key in ["\n\t\t(uuid ", "\n\t\t(tstamp ", " (uuid ", " (tstamp "]:
		var at := chunk.find(key)
		if at >= 0: return chunk.substr(at + key.length(), 60).get_slice(")", 0).trim_prefix("\"").trim_suffix("\"")
	return ""

static func _parse(chunk: String) -> Array: return Sexpr.parse("(" + chunk)
static func _chunk(item: Array) -> String: return Sexpr.write(item, 1).substr(1)

# ---- One thing ----
## `put` gets the list to fill in. `key` is what the sum is kept under.
func _write(thing: Dictionary, kind: String, put: Callable, net := "", family := "") -> void:
	var id: String = thing.get("id", "")
	var k: int = _place.get(id, -1)
	_place.erase(id)
	var now := sum(thing)
	var has_net := family == ""
	if k >= 0 and not id.begins_with("#") and int(board.sums.get(id, 0)) == now and (not has_net or thing.get("net", "") == net or net == ""): return
	var item := _parse(_chunks[k]) if k >= 0 else [StringName(kind)]
	if family == "": item[0] = StringName("arc" if thing.has("mid") else kind)
	put.call(item, thing)
	_put_lock(item, thing)
	if has_net: _put_net(item, net)
	_finish(thing, item, k, now)
	if has_net: thing.net = net

static func _put_lock(item: Array, thing: Dictionary) -> void:
	item.erase(&"locked")      # how KiCad 7 said it
	drop(item, "locked")
	if thing.get("locked"): item.insert(2 if str(item[0]) in ["footprint", "gr_text", "gr_text_box"] else 1, [&"locked", &"yes"])

func _finish(thing: Dictionary, item: Array, k: int, now: int) -> void:
	if k < 0 or thing.get("id", "#").begins_with("#"):
		var old: String = thing.get("id", "")
		board.sums.erase(old)
		thing.id = Sexpr.new_id()
		for c in board.constraints: for m in c.of: if m[0] == old: m[0] = thing.id
		put(item, "uuid", [thing.id])
	board.sums[thing.id] = now
	if k >= 0: _chunks[k] = _chunk(item)
	else: _added.append(_chunk(item))

## Sets the values after a key.
static func put(list: Array, key: String, values: Array) -> void:
	var found := Sexpr.child(list, key)
	if found: found.resize(1)
	else:
		found = [StringName(key)]
		list.append(found)
	found.append_array(values.map(func(v): return StringName(Sexpr.number(v)) if v is float or v is int else v))

static func drop(list: Array, key: String) -> void:
	for k in range(list.size() - 1, 0, -1): if Sexpr.is_list(list[k], key): list.remove_at(k)

func _put_net(item: Array, net: String) -> void:
	if net == "":
		if not str(Sexpr.child(item, "net").slice(-1)).contains("unconnected-("): drop(item, "net")      # KiCad has such a name for a pin that is not wired
		return
	if _named: return put(item, "net", [net])
	put(item, "net", [_number_of(net), net] if str(item[0]) == "pad" else [_number_of(net)])

func _number_of(net: String) -> int:
	if not _numbers.has(net):
		var most := 0
		for n in _numbers.values(): most = maxi(most, n.to_int())
		_numbers[net] = str(most + 1)
		var last := 0
		for k in _chunks.size(): if _chunks[k].begins_with("net "): last = k
		_chunks[last] += "\n\t(net %d %s)" % [most + 1, Sexpr.write(net)]
	return _numbers[net].to_int()

# ---- Copper ----
func _put_track(item: Array, t: Dictionary) -> void:
	put(item, "start", t.a)
	if t.has("mid"): put(item, "mid", t.mid)
	else: drop(item, "mid")
	put(item, "end", t.b)
	put(item, "width", [t.width])
	put(item, "layer", [PcbLayers.name_of(t.layer)])

func _put_via(item: Array, via: Dictionary) -> void:
	put(item, "at", via.at)
	put(item, "size", [via.size])
	put(item, "drill", [via.drill])
	var through := PcbLayers.list(board.via_layers(via) if via.has("layers") else PcbBoard.BOTH)
	put(item, "layers", [PcbLayers.name_of(through[0]), PcbLayers.name_of(through[-1])])
	var word: bool = item.size() > 1 and item[1] is StringName
	if word: item.remove_at(1)
	if via.get("micro") or via.has("layers"): item.insert(1, &"micro" if via.get("micro") else &"blind")

func _write_zone(index: int) -> void:
	var zone: Dictionary = board.zones[index]
	var net := board.file_name(board.zone_net(zone))
	var k: int = _place.get(zone.get("id", ""), -1)
	if k >= 0 and not zone.id.begins_with("#") and (zone.has("filled") or zone.has("keepout")) and int(board.sums.get(zone.id, 0)) == sum(zone) and (net == zone.get("net", "") or net == ""):
		_place.erase(zone.id)
		return
	board.sums.erase(zone.get("id", ""))      # its areas were filled anew
	_write(zone, "zone", _put_zone.bind(index), net)

func _put_zone(item: Array, zone: Dictionary, index: int) -> void:
	drop(item, "net_name")
	if not _named: put(item, "net_name", [board.file_name(board.zone_net(zone))])
	put_area(item, zone, board.copper(), board.rules.clearance)
	if zone.has("filled"): return
	drop(item, "filled_polygon")
	for f in board.fills:
		if f.zone == index: item.append([&"filled_polygon", [&"layer", PcbLayers.name_of(f.layer)], _points(PcbBoard._list(f.pts))])

## All of a zone but its net and the copper it is filled with.
static func put_area(item: Array, zone: Dictionary, copper: int, clearance: float) -> void:
	var layers := PcbLayers.list(zone.layer & copper).map(PcbLayers.name_of)
	if copper == PcbLayers.EVERY and zone.layer == PcbLayers.EVERY: layers = ["*.Cu"]
	drop(item, "layers")
	drop(item, "layer")
	put(item, "layer" if layers.size() == 1 and layers[0] != "*.Cu" else "layers", layers)
	if zone.get("title"): put(item, "name", [zone.title])
	else: drop(item, "name")
	if not Sexpr.child(item, "hatch"): put(item, "hatch", [&"edge", 0.5])
	if zone.get("priority", 0): put(item, "priority", [int(zone.priority)])
	else: drop(item, "priority")
	var way: String = zone.get("connect", "thermal")
	put(item, "connect_pads", ([] if way == "thermal" else [StringName(way)]) + [[&"clearance", float(zone.get("clearance", clearance))]])
	put(item, "min_thickness", [zone.get("least", 0.2)])
	if zone.has("keepout"):
		var may := func(key: String) -> StringName: return &"not_allowed" if zone.keepout.get(key) else &"allowed"
		put(item, "keepout", [[&"tracks", may.call("tracks")], [&"vias", may.call("vias")], [&"pads", may.call("pads")], [&"copperpour", may.call("fill")], [&"footprints", may.call("parts")]])
	else: drop(item, "keepout")
	var fill := Sexpr.child(item, "fill")
	if not fill:
		fill = [&"fill"]
		item.append(fill)
	if not zone.has("keepout") and not (fill.size() > 1 and fill[1] is StringName): fill.insert(1, &"yes")
	put(fill, "thermal_gap", [zone.get("gap", 0.4)])
	put(fill, "thermal_bridge_width", [zone.get("bridge", 0.5)])
	put(item, "polygon", [_points(zone.pts)])
	if zone.has("teardrop"): put(item, "attr", [[&"teardrop", [&"type", &"padvia"]]])

static func _points(pts: Array) -> Array: return [&"pts"] + pts.map(func(p): return [&"xy", StringName(Sexpr.number(p[0])), StringName(Sexpr.number(p[1]))])

# ---- Drawings ----
## For gr_ and fp_ items.
static func _put_drawing(item: Array, d: Dictionary) -> void:
	if d.shape == "image":
		put(item, "at", d.p[0])
		put(item, "layer", [d.layer])
		put(item, "scale", [float(d.scale)])
		put(item, "data", range(0, d.data.length(), 76).map(func(k): return d.data.substr(k, 76)))
		return
	if d.shape == "barcode": return Barcode.put(item, d)
	if d.shape == "point":
		put(item, "at", d.p[0])
		put(item, "size", [d.size])
		put(item, "layer", [d.layer])
		return
	if d.shape == "text":
		_put_text(item, d, d.angle)
		return
	match d.shape:
		"text_box": return _put_text_box(item, d)
		"table": return _put_table(item, d)
		"dimension": return _put_dimension(item, d)
	match d.shape:
		"circle":
			put(item, "center", d.p[0])
			put(item, "end", d.p[1])
		"arc":
			drop(item, "angle")
			put(item, "start", d.p[0])
			put(item, "mid", d.p[1])
			put(item, "end", d.p[2])
		"poly", "curve":
			drop(item, "pts")
			item.append(_points(d.p))
		_:
			put(item, "start", d.p[0])
			put(item, "end", d.p[1])
	drop(item, "width")
	put(item, "stroke", [[&"width", float(d.width)], [&"type", StringName(Sexpr.value(Sexpr.child(item, "stroke"), "type", "solid"))]])
	if d.shape in ["rect", "circle", "poly"]: put(item, "fill", [&"yes" if d.get("fill") else &"no"])
	put(item, "layer", [d.layer])

static func _stroke(width: float) -> Array: return [&"stroke", [&"width", StringName(Sexpr.number(width))], [&"type", &"solid"]]
static func _yes(on: bool) -> StringName: return &"yes" if on else &"no"

static func _put_text_box(item: Array, d: Dictionary) -> void:
	_put_text(item, d, 0)
	drop(item, "at")
	put(item, "start", d.p[0])
	put(item, "end", d.p[1])
	put(item, "margins", d.margins)
	if d.angle: put(item, "angle", [d.angle])
	else: drop(item, "angle")
	if d.shape != "text_box": return
	put(item, "border", [_yes(d.border)])
	put(item, "stroke", _stroke(d.width).slice(1))

static func _put_table(item: Array, d: Dictionary) -> void:
	put(item, "layer", [d.layer])
	put(item, "column_count", [d.columns])
	put(item, "border", [[&"external", _yes(d.lines[0])], [&"header", _yes(d.lines[1])], _stroke(d.width)])
	put(item, "separators", [[&"rows", _yes(d.lines[2])], [&"cols", _yes(d.lines[3])], _stroke(d.width)])
	var sizes := range(d.cells.size()).map(func(k): return (PcbBoard.vec(d.p[2 * k + 1]) - PcbBoard.vec(d.p[2 * k])).abs())
	if d.angle in [90.0, 270.0]: sizes = sizes.map(func(s): return Vector2(s.y, s.x))
	if not Sexpr.child(item, "column_widths"):
		put(item, "column_widths", range(d.columns).map(func(c): return float(sizes[c].x)))
		put(item, "row_heights", range(0, d.cells.size(), d.columns).map(func(k): return float(sizes[k].y)))
	var old := Sexpr.children(Sexpr.child(item, "cells"), "table_cell")
	var cells := []
	for k in d.cells.size():
		var cell: Array = old[k] if k < old.size() else [&"table_cell"]
		var one := d.duplicate()
		one.merge({ "text": d.cells[k], "p": [d.p[2 * k], d.p[2 * k + 1]] }, true)
		_put_text_box(cell, one)
		if not Sexpr.child(cell, "span"): put(cell, "span", [1, 1])
		if not Sexpr.child(cell, "uuid"): put(cell, "uuid", [Sexpr.new_id()])
		cells.append(cell)
	put(item, "cells", cells)

static func _put_dimension(item: Array, d: Dictionary) -> void:
	put(item, "type", [StringName(d.kind)])
	put(item, "layer", [d.layer])
	put(item, "pts", _points(d.p.slice(0, 2)).slice(1))
	if d.kind in ["aligned", "orthogonal"]: put(item, "height", [d.height])
	if d.kind == "orthogonal": put(item, "orientation", [int(d.upright)])
	if d.kind == "radial": put(item, "leader_length", [d.leader])
	if d.kind != "center":
		put(item, "format", [[&"prefix", d.before], [&"suffix", d.after], [&"units", StringName(str(int(d.units)))], [&"units_format", StringName(str(int(d.suffix_kind)))], [&"precision", StringName(str(int(d.digits)))]]
			+ ([[&"override_value", d.own]] if d.own else []) + ([[&"suppress_zeroes", &"yes"]] if d.get("short") else []))
	var style := [&"style"]
	for pair in [["thickness", d.width], ["arrow_length", d.arrow], ["text_position_mode", int(d.place)]]: put(style, pair[0], [pair[1]])
	if d.kind in ["aligned", "orthogonal"]:
		put(style, "arrow_direction", [&"inward" if d.get("inward") else &"outward"])
		put(style, "extension_height", [d.ext])
	if d.kind == "leader": put(style, "text_frame", [int(d.get("frame", 0))])
	put(style, "extension_offset", [d.offset])
	if d.get("straight", true): put(style, "keep_text_aligned", [&"yes"])
	put(item, "style", style.slice(1))
	if d.kind == "center": return
	var words := Sexpr.child(item, "gr_text")
	if not words:
		words = [&"gr_text", ""]
		item.append(words)
	var label := Dimension.label(d)
	_put_text(words, label, label.angle)

static func _put_text(item: Array, d: Dictionary, angle: float) -> void:
	var place := 2 if str(item[0]) in ["fp_text", "property"] else 1
	if item.size() <= place: item.append(d.text)
	else: item[place] = d.text
	put(item, "at", [d.p[0][0], d.p[0][1], angle])
	put(item, "layer", [d.layer])
	var effects := Sexpr.child(item, "effects")
	if not effects:
		effects = [&"effects"]
		item.append(effects)
	var font := Sexpr.child(effects, "font")
	if not font:
		font = [&"font"]
		effects.append(font)
	put(font, "size", [d.size[1], d.size[0]])
	put(font, "thickness", [d.pen])
	drop(font, "italic")
	if d.get("italic"): put(font, "italic", [&"yes"])
	var align: Array = d.get("align", [0, 0])
	var words := []
	if align[0]: words.append(&"left" if align[0] < 0 else &"right")
	if align[1]: words.append(&"top" if align[1] < 0 else &"bottom")
	if d.get("mirror"): words.append(&"mirror")
	drop(effects, "justify")
	if words: put(effects, "justify", words)

func _write_edge() -> void:
	var ids: Array = board.edge.get("ids", [])
	if board.edge and int(board.edge.sum) == board.edge_sum():
		for id in ids: _place.erase(id)
		return
	board.edge = { "ids": [], "sum": board.edge_sum() }
	for ring in [board.outline] + board.cutouts:
		for k in ring.size():
			var d := { "layer": "Edge.Cuts", "shape": "line", "p": [PcbBoard.arr(ring[k]), PcbBoard.arr(ring[(k + 1) % ring.size()])], "width": 0.05 }
			_write(d, "gr_line", _put_drawing, "", "gr_")
			board.edge.ids.append(d.id)

## A group in the file keeps the members that are not things here: other groups, and the edge.
func _write_groups() -> void:
	var members := {}
	var known := {}
	for s in Arrange.all(board):
		var t := Arrange.thing(board, s)
		known[t.get("id", "")] = true
		if t.has("group"): members.get_or_add(t.group, []).append(t.id)
	for k in _chunks.size():
		if not _chunks[k].begins_with("group"): continue
		var item := _parse(_chunks[k])
		var id := KicadBoard.id_of(item)
		var was := Sexpr.child(item, "members").slice(1).map(func(m): return str(m))
		var now := was.filter(func(m): return m in members.get(id, []) or not known.has(m) and not board.sums.has(m))
		now.append_array(members.get(id, []).filter(func(m): return m not in was))
		members.erase(id)
		if now == was: continue
		put(item, "members", now)
		_chunks[k] = _chunk(item) if now else ""
	for id in members: _added.append(_chunk([&"group", "", [&"uuid", id], [&"members"] + members[id]]))

func _write_constraints() -> void:
	Constraints.tidy(board)
	var start := "property \"%s\"" % Constraints.PROPERTY
	var now := _chunk([&"property", Constraints.PROPERTY, JSON.stringify(board.constraints)]) if board.constraints else ""
	for k in _chunks.size(): if _chunks[k].begins_with(start):
		_chunks[k] = now
		return
	if now: _added.append(now)

func _write_page() -> void:
	if board.page.is_empty(): return
	var at := -1
	var block := -1
	for k in _chunks.size():
		if _chunks[k].begins_with("paper") or _chunks[k].begins_with("page "): at = k
		if _chunks[k].begins_with("title_block"): block = k
	var now: String = board.page.get("block", "")
	if at < 0 or Sexpr.write([&"paper"] + _parse(_chunks[at]).slice(1)) == board.page.paper and (Sexpr.write(_parse(_chunks[block])) if block >= 0 else "") == now: return
	if block >= 0: _chunks[block] = ""
	_chunks[at] = _chunk(Sexpr.parse(board.page.paper))
	if now and Sexpr.parse(now).size() > 1: _chunks[at] += "\n\t(" + _chunk(Sexpr.parse(now))

func _write_origins() -> void:
	for k in _chunks.size():
		if not _chunks[k].begins_with("setup"): continue
		var item := _parse(_chunks[k])
		var changed := false
		for pair in ORIGINS:
			if PcbBoard.arr(Sexpr.point(item, pair[1]) if Sexpr.child(item, pair[1]) else Vector2.ZERO) == board.rules[pair[0]]: continue
			put(item, pair[1], board.rules[pair[0]])
			changed = true
		if changed: _chunks[k] = _chunk(item)

# ---- Layers ----
func _write_layers() -> void:
	var k := 0
	while not _chunks[k].begins_with("layers"): k += 1
	var item := _parse(_chunks[k])
	var wanted := PcbLayers.list(board.copper() | PcbBoard.BOTH).map(PcbLayers.name_of)
	var there := item.slice(1).filter(func(l): return str(l[1]).ends_with(".Cu"))
	if there.map(func(l): return str(l[1])) == wanted: return
	var old := there.any(func(l): return str(l[1]) == "B.Cu" and str(l[0]) == "31")      # before KiCad 9
	var rest := item.slice(1).filter(func(l): return l not in there)
	if item.size() == 1: for n in OTHER_LAYERS: rest.append([StringName(str(n)), OTHER_LAYERS[n], &"user"])
	var copper := wanted.map(func(name):
		var same := there.filter(func(l): return str(l[1]) == name)
		var n: int = 0 if name == "F.Cu" else (31 if old else 2) if name == "B.Cu" else name.trim_prefix("In").to_int() * (1 if old else 2) + (0 if old else 2)
		return same[0] if same else [StringName(str(n)), name, &"signal"])
	_chunks[k] = _chunk([&"layers"] + copper + rest)
	for s in _chunks.size():
		if not _chunks[s].begins_with("setup"): continue
		var setup := _parse(_chunks[s])
		drop(setup, "stackup")      # it describes other layers; KiCad makes a new one
		_chunks[s] = _chunk(setup)

# ---- Parts ----
func _write_part(ref: String) -> void:
	var p: Dictionary = board.parts[ref]
	if not board.circuit.has(ref) and not p.has("id"): return      # it left the circuit
	var k: int = _place.get(p.get("id", ""), -1)
	_place.erase(p.get("id", ""))
	var now := sum(p)
	var item := []
	var made := false
	if k < 0 or p.get("file_footprint") != p.footprint:
		item = _new_part(board.footprints[p.footprint], ref)
		_place_part(item, { "at": [0.0, 0.0], "angle": 0.0, "back": false }, p)
		_put_lock(item, p)
		made = true
	elif int(board.sums.get(p.id, 0)) != now:
		item = _parse(_chunks[k])
		var at := Sexpr.child(item, "at")
		_place_part(item, { "at": PcbBoard.arr(Sexpr.vec(at)), "angle": str(at[3]).to_float() if at.size() > 3 else 0.0, "back": Sexpr.value(item, "layer") == "B.Cu" }, p)
		_put_lock(item, p)
	# Most parts are as they were: look before the text is taken apart.
	var circuit: Dictionary = board.circuit.get(ref, {})
	var shown: String = p.get("title", ref)
	var nets := _nets_of(ref)
	var value: String = circuit.get("value", p.get("value", "")) if circuit.get("component") else p.get("value", "")
	var is_new: bool = p.get("file_ref", shown) != shown or p.get("value", "") != value or p.get("nets", {}) != nets or p.get("id", "#").begins_with("#")
	if item.is_empty() and not is_new: return
	if item.is_empty(): item = _parse(_chunks[k])
	for i in item:
		if Sexpr.is_list(i, "pad"):
			var net: String = nets.get(str(i[1]), "")
			if net: _put_net(i, net)
			elif not Sexpr.value(i, "net", "").begins_with("unconnected") and p.get("nets", {}).get(str(i[1]), "") != "": drop(i, "net")
		elif (Sexpr.is_list(i, "property") or Sexpr.is_list(i, "fp_text")) and i.size() > 2:
			if str(i[1]).to_lower() == "reference": i[2] = shown
			elif str(i[1]).to_lower() == "value": i[2] = value
	p.nets = nets
	p.value = value
	p.file_ref = shown
	p.file_footprint = p.footprint
	if made and k >= 0:
		put(item, "uuid", [p.id])
		drop(item, "path")
		var path := Sexpr.child(_parse(_chunks[k]), "path")
		if path: item.append(path)
	_finish(p, item, k, sum(p))

## Pad number -> net, by its name in the file.
func _nets_of(ref: String) -> Dictionary:
	var p: Dictionary = board.parts[ref]
	var out: Dictionary = p.get("nets", {}).duplicate()
	if not board.circuit.has(ref): return out
	for pad in board.footprint(ref).pads:
		var key: String = board.circuit[ref].pins.get(pad.number, "")
		var net: String = board.net_of.get(key, "") if key else ""
		if net: out[pad.number] = board.file_name(net)
		elif out.has(pad.number): out[pad.number] = ""
	return out

## A footprint as in a library: from the front, at (0, 0).
func _new_part(f: Dictionary, ref: String) -> Array:
	var item := Sexpr.parse(f.get("source", ""))
	if item:
		for key in ["version", "generator", "generator_version"]: drop(item, key)
		item[1] = f.name
		_give_ids(item)
	else:
		item = [&"footprint", f.get("lib", f.name), [&"layer", "F.Cu"]]
		var top := PcbBoard.bounds_of(f).position.y - 0.75
		for role in ["Reference", "Value"]:
			var text := [&"property", role, ""]
			_put_text(text, { "text": "", "p": [[0.0, top]], "layer": "F.SilkS" if role == "Reference" else "F.Fab", "size": [1.0, 1.0], "pen": 0.15 }, 0.0)
			item.append(text)
		item.append([&"attr", &"through_hole" if f.pads.any(func(pad): return pad.drill > 0) else &"smd"])
		for line in f.silk:
			for k in line.size() - 1:
				var own := [&"fp_line"]
				_put_drawing(own, { "shape": "line", "layer": "F.SilkS", "p": [line[k], line[k + 1]], "width": 0.15 })
				item.append(own)
		for d in f.get("art", []):
			var own := [StringName("fp_" + d.shape)]
			if d.shape == "text": own.append(&"user")
			_put_drawing(own, d)
			item.append(own)
		for pad in f.pads: item.append(_pad(pad))
		for k in f.get("keeps", []):
			var own := [&"zone"]
			put_area(own, k, PcbLayers.EVERY, 0.0)
			item.append(own)
		_give_ids(item)
	put(item, "layer", ["F.Cu"])
	var part := board.parts[ref] as Dictionary
	put(item, "at", [0, 0])
	if part.get("path"): put(item, "path", [part.path])
	return item

static func _give_ids(item: Array) -> void:
	for i in item:
		if i is Array and i and (str(i[0]) in ["pad", "property", "zone"] or str(i[0]).begins_with("fp_")):
			drop(i, "tstamp")
			put(i, "uuid", [Sexpr.new_id()])

static func _pad(pad: Dictionary) -> Array:
	var hole: bool = pad.drill > 0
	var shape: String = pad.shape
	var item := [&"pad", pad.number, &"np_thru_hole" if pad.get("plain") else &"thru_hole" if hole else &"smd", StringName(shape)]
	put(item, "at", pad.at + ([pad.angle] if pad.angle else []))
	put(item, "size", pad.size)
	if hole: put(item, "drill", [&"oval"] + pad.slot if pad.has("slot") else [pad.drill])
	if pad.has("offset"):
		if not hole: item.append([&"drill"])
		Sexpr.child(item, "drill").append([&"offset"] + pad.offset.map(func(v): return StringName(Sexpr.number(v))))
	var side := "B" if pad.get("back") else "F"
	put(item, "layers", pad.on if pad.has("on") else ["*.Cu", "*.Mask"] if hole else [side + ".Cu", side + ".Paste", side + ".Mask"])
	if pad.round: put(item, "roundrect_rratio", [pad.round / minf(pad.size[0], pad.size[1])])
	if pad.has("clearance"): put(item, "clearance", [pad.clearance])
	if pad.has("join"): put(item, "zone_connect", [["no", "thermal", "yes", "thru_hole_only"].find(pad.join)])
	if shape == "custom":
		# KiCad wants the middle of the pad on its copper.
		var small := 0.1
		put(item, "size", [small, small])
		item.append([&"options", [&"clearance", &"outline"], [&"anchor", &"circle"]])
		item.append([&"primitives", [&"gr_poly", _points(pad.area), [&"width", &"0"], [&"fill", &"yes"]]])
	return item

## Puts a footprint in another place, turned and on another side. In the file its angles are those on the board.
static func _place_part(item: Array, was: Dictionary, now: Dictionary) -> void:
	var flip: bool = bool(was.back) != bool(now.back)
	var move := _transform(now) * _transform(was).affine_inverse()
	put(item, "at", now.at + ([now.angle] if now.angle else []))
	put(item, "layer", ["B.Cu" if now.back else "F.Cu"])
	for i in item:
		if not i is Array or i.is_empty(): continue
		match str(i[0]):
			"at", "layer", "model", "path", "attr": pass
			"zone": _move_points(i, move, flip)      # it has the coordinates of the board
			_:
				var at := Sexpr.child(i, "at")
				if at:
					var angle := (str(at[3]).to_float() if at.size() > 3 else 0.0) - float(was.angle)
					angle = fposmod(angle * (-1 if flip else 1) + now.angle, 360)
					var own := Array(Sexpr.child(i, "at")).filter(func(w): return str(w) == "unlocked")
					put(i, "at", [str(at[1]).to_float(), str(at[2]).to_float()] + ([angle] if angle or str(i[0]) != "pad" else []) + own)
				if flip: _turn_over(i)

static func _transform(p: Dictionary) -> Transform2D: return Transform2D(deg_to_rad(-p.angle), PcbBoard.vec(p.at)) * (Transform2D.FLIP_X if p.back else Transform2D.IDENTITY)

static func _move_points(item: Array, move: Transform2D, flip: bool) -> void:
	for i in item:
		if not i is Array or i.is_empty(): continue
		match str(i[0]):
			"xy", "start", "mid", "end": _set_point(i, move * Sexpr.vec(i))
			"layer", "layers":
				if flip: _swap_layers(i)
			_: _move_points(i, move, flip)

static func _set_point(point: Array, to: Vector2) -> void:
	point[1] = StringName(Sexpr.number(to.x))
	point[2] = StringName(Sexpr.number(to.y))

static func _swap_layers(names: Array) -> void: for k in range(1, names.size()): if names[k] is String: names[k] = PcbLayers.other_side(names[k])

static func _turn_over(item: Array) -> void:
	for i in item:
		if not i is Array or i.is_empty(): continue
		match str(i[0]):
			"at", "xy", "start", "mid", "end", "center", "offset": i[1] = StringName(str(i[1]).trim_prefix("-") if str(i[1]).begins_with("-") or str(i[1]) == "0" else "-" + str(i[1]))      # all its digits stay
			"layer", "layers": _swap_layers(i)
			"chamfer": for k in range(1, i.size()): i[k] = StringName(str(i[k]).replace("left", "-").replace("right", "left").replace("-", "right"))
			"effects":
				var words := Sexpr.child(i, "justify").slice(1)
				if &"mirror" in words: words.erase(&"mirror")
				else: words.append(&"mirror")
				drop(i, "justify")
				if words: put(i, "justify", words)
			_: _turn_over(i)

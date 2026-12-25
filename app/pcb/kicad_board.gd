class_name KicadBoard
## Reads KiCad's board files, .kicad_pcb. PcbBoard.source keeps the text, so that KicadBoardWriter can write back what the workbench does not know.
##
## In the file a part on the back is described as you see it through the board. A footprint of the workbench is always seen from the front,
## so its places, angles and layers are turned over here.

const NOT_SHOWN := { "dimension": "old dimensions", "target": "targets" }
const JOIN := 0.05            ## mm between ends of the edge that still count as closed

var board := PcbBoard.new()
var problem := ""
var messages := PackedStringArray()

var _nets := {}               # number -> name, in files before KiCad 10
var _is_library := false
var _locked := {}             # ids
var _edges := []              # drawings on the edge of the board

static func is_board(text: String) -> bool: return text.strip_edges().left(12).begins_with("(kicad_pcb")

static func read(text: String) -> KicadBoard:
	var file := KicadBoard.new()
	var list := Sexpr.parse(text)
	if not Sexpr.is_list(list, "kicad_pcb"): file.problem = "This is not a KiCad board"
	elif "\n\t\t(transform" in text: file.problem = "This board is from a KiCad newer than 10. Save it with KiCad 10 to open it here"
	else: file._read(list, text)
	return file

func _read(list: Array, text: String) -> void:
	board.source = text
	board.rules.sides = 0
	for l in Sexpr.child(list, "layers").slice(1): if l is Array and l.size() > 1: board.rules.sides |= PcbLayers.bit(str(l[1]))
	board.rules.thickness = Sexpr.value(Sexpr.child(list, "general"), "thickness", "1.6").to_float()
	for pair in KicadBoardWriter.ORIGINS: if Sexpr.child(Sexpr.child(list, "setup"), pair[1]): board.rules[pair[0]] = PcbBoard.arr(Sexpr.point(Sexpr.child(list, "setup"), pair[1]))
	for item in list:
		if Sexpr.is_list(item, "net") and item.size() > 2: _nets[str(item[1])] = str(item[2])
	var left := {}
	var number := 0
	var seen := {}
	for item in list:
		if not item is Array or item.is_empty(): continue
		number += 1
		var id := id_of(item)
		if id == "" or seen.has(id):      # files before KiCad 6, and copies: its place in the file, as in KicadBoardWriter
			KicadBoardWriter.drop(item, "tstamp")
			KicadBoardWriter.put(item, "uuid", ["#%d" % number])
		seen[id] = true
		if Sexpr.has_flag(item, "locked"): _locked[id_of(item)] = true
		var kind := str(item[0])
		match kind:
			"footprint", "module": _read_part(item)
			"segment", "arc": _read_track(item)
			"via": _read_via(item)
			"zone": _read_zone(item)
			"paper", "page":
				KicadBoardWriter.drop(item, "uuid")      # the number that it got above
				board.page.paper = Sexpr.write([&"paper"] + item.slice(1))
			"title_block":
				KicadBoardWriter.drop(item, "uuid")
				board.page.block = Sexpr.write(item)
			"image": board.drawings.append({ "id": id_of(item), "layer": Sexpr.value(item, "layer", "F.SilkS"), "shape": "image", "p": [PcbBoard.arr(Sexpr.point(item, "at"))], "scale": Sexpr.value(item, "scale", "1").to_float(), "data": "".join(Sexpr.child(item, "data").slice(1).map(func(w): return str(w))) })
			"point": board.drawings.append({ "id": id_of(item), "layer": Sexpr.value(item, "layer"), "shape": "point", "p": [PcbBoard.arr(Sexpr.point(item, "at"))], "size": _number(item, "size", 1.0) })
			"property":
				if str(item[1]) == Constraints.PROPERTY:
					var kept = JSON.parse_string(str(item[2]))
					if kept is Array: board.constraints = kept
			"barcode": board.drawings.append(Barcode.read(item, id_of(item)))
			_:
				var d := drawing(item) if kind.begins_with("gr_") or kind in ["dimension", "table"] else {}
				if d and Sexpr.child(item, "net"): d.net = _net(item)
				if d.is_empty() and NOT_SHOWN.has(kind): left[kind] = left.get(kind, 0) + 1
				else:
					if d and d.layer == "Edge.Cuts": _edges.append(d)
					elif d: board.drawings.append(d)
	_find_outline()
	_read_groups(list)
	Constraints.tidy(board)
	for d in board.tracks + board.vias + board.zones + board.drawings + board.parts.values(): board.sums[d.id] = KicadBoardWriter.sum(d)
	for id in board.edge.get("ids", []): board.sums[id] = 0
	for kind in left: messages.append("%d %s are kept, but not shown yet" % [left[kind], NOT_SHOWN[kind]])

func _read_groups(list: Array) -> void:
	var group_of := {}
	for g in Sexpr.children(list, "group"): for m in Sexpr.child(g, "members").slice(1): group_of[str(m)] = id_of(g)
	for s in Arrange.all(board):
		var t := Arrange.thing(board, s)
		if group_of.has(t.id): t.group = group_of[t.id]
		if _locked.has(t.id): t.locked = true

# ---- Small things ----
static func id_of(item: Array) -> String: return Sexpr.value(item, "uuid", Sexpr.value(item, "tstamp"))
static func _number(item: Array, key: String, otherwise := 0.0) -> float: return Sexpr.value(item, key, str(otherwise)).to_float()

## A net without a wire is none.
func _net(item: Array) -> String:
	var net := Sexpr.child(item, "net")
	if net.size() < 2: return ""
	var name: String = str(net[2]) if net.size() > 2 else _nets.get(str(net[1]), "") if net[1] is StringName else str(net[1])
	return "" if name.begins_with("unconnected-(") else name

## The points of (pts (xy 1 2) (arc ...) ...).
static func points_of(item: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in Sexpr.child(item, "pts").slice(1):
		if Sexpr.is_list(p, "xy"): out.append(Sexpr.vec(p))
		elif Sexpr.is_list(p, "arc"): out.append_array(PackedVector2Array(SymbolLibrary._arc(Sexpr.point(p, "start"), Sexpr.point(p, "mid"), Sexpr.point(p, "end"))))
	return out

## A gr_ or fp_ item as a drawing, see PcbArt. { } if it is something else.
static func drawing(item: Array) -> Dictionary:
	var shape := str(item[0]).trim_prefix("gr_").trim_prefix("fp_")
	var d := { "layer": Sexpr.value(item, "layer"), "shape": shape, "id": id_of(item) }
	if shape == "text": return _text(d, item, str(item[2] if str(item[0]) == "fp_text" else item[1]))
	if shape == "text_box": return _text_box(d, item)
	if shape == "table": return _table(d, item)
	if shape == "dimension": return _dimension(d, item) if Sexpr.child(item, "type") else {}
	var p := []
	match shape:
		"line", "rect": p = [Sexpr.point(item, "start"), Sexpr.point(item, "end")]
		"circle": p = [Sexpr.point(item, "center"), Sexpr.point(item, "end")]
		"arc":
			p = [Sexpr.point(item, "start"), Sexpr.point(item, "mid"), Sexpr.point(item, "end")]
			if Sexpr.child(item, "angle"):      # before KiCad 6: the middle, the start and how far it goes
				var turn := deg_to_rad(_number(item, "angle"))
				p = [p[2], p[0] + (p[2] - p[0]).rotated(turn / 2), p[0] + (p[2] - p[0]).rotated(turn)]
		"poly", "curve": p = Array(points_of(item))
		_: return {}
	d.p = p.map(PcbBoard.arr)
	d.width = _number(Sexpr.child(item, "stroke"), "width") if Sexpr.child(item, "stroke") else _number(item, "width")
	var filled: bool = d.layer != "Edge.Cuts" if shape == "poly" else d.width == 0 and shape in ["rect", "circle"]      # what KiCad takes if it is not said
	d.fill = Sexpr.value(item, "fill", "yes" if filled else "no") in ["yes", "solid"]
	return d

static func _text(d: Dictionary, item: Array, text: String) -> Dictionary:
	var effects := Sexpr.child(item, "effects")
	var font := Sexpr.child(effects, "font")
	var size := Sexpr.point(font, "size") if Sexpr.child(font, "size") else Vector2.ONE      # its height comes first
	var words := Sexpr.child(effects, "justify").map(str)
	var at := Sexpr.child(item, "at")
	d.merge({ "shape": "text", "text": text, "p": [PcbBoard.arr(Sexpr.vec(at))], "size": PcbBoard.arr(Vector2(size.y, size.x)), "pen": _number(font, "thickness", size.x * 0.15), "angle": str(at[3]).to_float() if at.size() > 3 else 0.0,
		"align": [-1 if "left" in words else 1 if "right" in words else 0, -1 if "top" in words else 1 if "bottom" in words else 0],
		"mirror": "mirror" in words, "italic": Sexpr.has_flag(font, "italic") }, true)
	return d

static func _text_box(d: Dictionary, item: Array) -> Dictionary:
	if Sexpr.child(item, "pts"): return {}      # one that is turned by an odd angle
	_text(d, item, str(item[1]))
	d.merge({ "shape": "text_box", "p": [PcbBoard.arr(Sexpr.point(item, "start")), PcbBoard.arr(Sexpr.point(item, "end"))], "angle": _number(item, "angle"), "border": Sexpr.value(item, "border", "yes") == "yes",
		"width": _number(Sexpr.child(item, "stroke"), "width"), "margins": Sexpr.child(item, "margins").slice(1).map(func(v): return str(v).to_float()) }, true)
	if d.margins.size() < 4: d.margins = [0.75, 0.75, 0.75, 0.75]
	return d

## Its cells look alike here: as the first one.
static func _table(d: Dictionary, item: Array) -> Dictionary:
	var cells := Sexpr.children(Sexpr.child(item, "cells"), "table_cell")
	if cells.is_empty(): return {}
	var first := _text_box({ "layer": d.layer }, cells[0])
	if first.is_empty(): return {}
	d.merge(first)
	var border := Sexpr.child(item, "border")
	var between := Sexpr.child(item, "separators")
	d.merge({ "shape": "table", "columns": int(_number(item, "column_count", 1)), "p": [], "cells": [], "spans": [], "width": _number(Sexpr.child(border if Sexpr.child(border, "stroke") else between, "stroke"), "width", 0.1),
		"lines": [[border, "external"], [border, "header"], [between, "rows"], [between, "cols"]].map(func(w): return Sexpr.value(w[0], w[1]) == "yes") }, true)
	d.erase("text")
	d.erase("border")
	for c in cells:
		d.p.append_array([PcbBoard.arr(Sexpr.point(c, "start")), PcbBoard.arr(Sexpr.point(c, "end"))])
		d.cells.append(str(c[1]))
		var span := Sexpr.child(c, "span")
		d.spans.append([str(span[1]).to_int(), str(span[2]).to_int()] if span else [1, 1])
	return d

static func _dimension(d: Dictionary, item: Array) -> Dictionary:
	var words := Sexpr.child(item, "gr_text")
	var format := Sexpr.child(item, "format")
	var style := Sexpr.child(item, "style")
	var kind := Sexpr.value(item, "type")
	d.merge(Dimension.STYLE)
	if words: d.merge(_text({}, words, str(words[1])))
	else: d.merge({ "size": [1.0, 1.0], "pen": 0.15, "angle": 0.0, "mirror": false })
	d.erase("text")
	d.erase("align")
	d.merge({ "shape": "dimension", "kind": kind, "p": Array(points_of(item)).map(PcbBoard.arr) + ([PcbBoard.arr(Sexpr.point(words, "at"))] if words and (kind in ["radial", "leader"] or _number(style, "text_position_mode") == 2) else []),
		"width": _number(style, "thickness"), "arrow": _number(style, "arrow_length"), "offset": _number(style, "extension_offset"), "ext": _number(style, "extension_height"), "height": _number(item, "height"),
		"place": int(_number(style, "text_position_mode")), "units": clampi(int(_number(format, "units")), 0, 3), "suffix_kind": int(_number(format, "units_format")), "digits": int(_number(format, "precision")),
		"before": Sexpr.value(format, "prefix"), "after": Sexpr.value(format, "suffix"), "own": Sexpr.value(format, "override_value"), "upright": _number(item, "orientation") == 1, "leader": _number(item, "leader_length"),
		"straight": Sexpr.value(style, "keep_text_aligned") == "yes", "short": Sexpr.value(format, "suppress_zeroes") == "yes", "inward": Sexpr.value(style, "arrow_direction") == "inward", "frame": int(_number(style, "text_frame")) }, true)
	return d

# ---- Parts ----
## A footprint from a library, see Footprints. { } if the text is something else.
static func footprint(text: String) -> Dictionary:
	var list := Sexpr.parse(text)
	if not (Sexpr.is_list(list, "footprint") or Sexpr.is_list(list, "module")) or list.size() < 2: return {}
	var file := KicadBoard.new()
	file._is_library = true
	for i in list: if i is Array and i and id_of(i) == "" and FootprintFile._is_known(i): KicadBoardWriter.put(i, "uuid", [Sexpr.new_id()])      # old files
	file._read_part(list)
	var f: Dictionary = file.board.footprints.values()[0]
	f.texts = file.board.parts.values()[0].texts
	f.source = Sexpr.write(list)
	for key in ["sum", "lib"]: f.erase(key)
	return f

func _read_part(item: Array) -> void:
	var at := Sexpr.child(item, "at")
	var back := Sexpr.value(item, "layer") == "B.Cu"
	var turned := str(at[3]).to_float() if at.size() > 3 else 0.0
	var lib := str(item[1])
	var f := { "name": lib.get_slice(":", lib.count(":")), "lib": lib, "pads": [], "silk": [], "art": [] }
	var part := { "at": PcbBoard.arr(Sexpr.vec(at)), "angle": fposmod(turned, 360), "back": back, "id": id_of(item), "value": "", "nets": {}, "texts": [] }
	if not Sexpr.child(item, "path"): part.loose = true      # not in the schematic: a hole, a logo
	if Sexpr.child(item, "clearance"): f.clearance = _number(item, "clearance")
	var models := PartModels.named(item)
	if models: part.models = models
	var ref := ""
	for i in item:
		if not i is Array or i.is_empty(): continue
		match str(i[0]):
			"pad": _read_pad(f, part, i, back, turned)
			"property", "fp_text":
				if i.size() < 3 or i[2] is Array: continue
				var role := str(i[1]).to_lower()
				if role == "reference": ref = str(i[2])
				elif role == "value": part.value = str(i[2])
				if Sexpr.has_flag(i, "hide") or Sexpr.has_flag(Sexpr.child(i, "effects"), "hide") or not Sexpr.child(i, "at"): continue
				var d := turn_over(_text({ "layer": Sexpr.value(i, "layer"), "id": id_of(i) }, i, "${REFERENCE}" if role == "reference" or str(i[2]) == "%R" else str(i[2])), back, turned)
				d.upright = not Sexpr.has_flag(i, "unlocked") and not Sexpr.has_flag(Sexpr.child(i, "at"), "unlocked")
				if str(i[0]) == "fp_text" and role == "user": f.art.append(d)
				else: part.texts.append(d)
			"zone":
				# On a board it has the places of the board.
				var zone := _zone(i, PcbLayers.EVERY)
				if not zone.has("keepout"): continue
				var here := PcbBoard.place_of(part).affine_inverse()
				var pts: Array = Array(here * PcbBoard.points(zone.pts)).map(PcbBoard.arr)
				f.get_or_add("keeps", []).append({ "layer": PcbLayers.turned(zone.layer) if back else zone.layer, "keepout": zone.keepout, "pts": pts, "id": zone.id })
			_:
				if str(i[0]).begins_with("fp_"):
					var d := turn_over(drawing(i), back, turned)
					if d: f.art.append(d)
	var key := ref
	var n := 2
	while key == "" or board.parts.has(key) or "*" in key:
		key = "%s#%d" % [ref.replace("*", ""), n]
		n += 1
	if key != ref: part.title = ref
	part.footprint = _keep(f)
	part.file_footprint = part.footprint
	part.file_ref = ref
	board.parts[key] = part

## Parts with the same footprint share it, unless somebody changed one of them.
func _keep(f: Dictionary) -> String:
	var plain := func(one: Dictionary) -> int: return str(one.pads, (one.art + one.get("keeps", [])).map(func(d): return d.merged({ "id": "" }, true))).hash()
	var title: String = f.name
	var n := 2
	f.sum = plain.call(f)
	while board.footprints.has(title) and board.footprints[title].sum != f.sum:
		title = "%s#%d" % [f.name, n]
		n += 1
	if not board.footprints.has(title): board.footprints[title] = f
	return title

## From the file to the front view, and back again.
static func turn_over(d: Dictionary, back: bool, turned: float) -> Dictionary:
	if d.is_empty(): return d
	if d.shape == "text": d.angle = fposmod((d.angle - turned) * (-1 if back else 1), 360)
	elif d.shape == "text_box" and back: d.angle = fposmod(-d.angle, 360)
	if not back: return d
	d.layer = PcbLayers.other_side(d.layer)
	d.p = d.p.map(func(p): return [-p[0], p[1]])
	if d.has("mirror"): d.mirror = not d.mirror
	return d

func _read_pad(f: Dictionary, part: Dictionary, item: Array, back: bool, turned: float) -> void:
	var at := Sexpr.child(item, "at")
	if item.size() < 4 or at.size() < 3: return messages.append("A pad is damaged and was left out")
	var side := -1 if back else 1
	var size := Sexpr.point(item, "size")
	var kind := str(item[2])
	var on := Array(Sexpr.child(item, "layers").slice(1)).map(func(l): return PcbLayers.other_side(str(l)) if back else str(l))
	var pad := { "number": str(item[1]), "shape": str(item[3]), "at": [snappedf(str(at[1]).to_float() * side, 1e-4), snappedf(str(at[2]).to_float(), 1e-4)], "size": PcbBoard.arr(size),
		"angle": fposmod(((str(at[3]).to_float() if at.size() > 3 else 0.0) - turned) * side, 360), "drill": 0.0, "round": 0.0, "on": on }
	var drill := Sexpr.child(item, "drill")
	if drill and kind in ["thru_hole", "np_thru_hole"]:
		var sizes := drill.filter(func(d): return d is StringName and str(d).is_valid_float()).map(func(d): return str(d).to_float())
		if sizes: pad.drill = sizes.min()
		if sizes.size() > 1 and sizes[0] != sizes[1]: pad.slot = sizes
	if _is_library: pad.id = id_of(item)
	if Sexpr.child(drill, "offset"): pad.offset = [Sexpr.point(drill, "offset").x * side, Sexpr.point(drill, "offset").y]
	if kind == "np_thru_hole": pad.plain = true
	if _number(item, "clearance", f.get("clearance", 0.0)) > 0: pad.clearance = _number(item, "clearance", f.get("clearance", 0.0))
	if Sexpr.child(item, "zone_connect"): pad.join = ["no", "thermal", "yes", "thru_hole_only"][clampi(int(_number(item, "zone_connect")), 0, 3)]
	if Sexpr.has_flag(item, "remove_unused_layers"): pad.bare = true
	match pad.shape:
		"roundrect":
			pad.round = minf(size.x, size.y) * _number(item, "roundrect_rratio", 0.25)
			if Sexpr.child(item, "chamfer"): _cut_corners(pad, _number(item, "chamfer_ratio"), Sexpr.child(item, "chamfer").map(str), back)
		"trapezoid":
			var d := Sexpr.point(item, "rect_delta") / 2
			var h := size / 2
			pad.shape = "custom"
			pad.area = PackedVector2Array([Vector2(-h.x + d.y, -h.y - d.x), Vector2(h.x - d.y, -h.y + d.x), Vector2(h.x + d.y, h.y - d.x), Vector2(-h.x - d.y, h.y + d.x)])
		"custom": _read_custom(pad, item)
	if pad.has("area"): pad.area = Array(pad.area).map(func(p): return PcbBoard.arr(Vector2(p.x * side, p.y)))
	if kind in ["smd", "connect"] and not on.any(func(l): return l.ends_with(".Cu")):      # only paste or mask
		var shape := PcbBoard.pad_shape(pad, Transform2D.IDENTITY)
		for l in on: f.art.append({ "layer": l, "shape": "poly", "p": Array(PcbBoard.polygon(shape)).map(PcbBoard.arr), "width": 0.0, "fill": true, "id": id_of(item) })
		return
	if kind in ["smd", "connect"] and "B.Cu" in on: pad.back = true
	f.pads.append(pad)
	if Sexpr.child(item, "net"): part.nets[pad.number] = _net(item)      # "": a pin that is not wired

static func _cut_corners(pad: Dictionary, ratio: float, which: Array, back: bool) -> void:
	var h := PcbBoard.vec(pad.size) / 2
	var c := minf(pad.size[0], pad.size[1]) * ratio
	var out := PackedVector2Array()
	for corner in [["top_left", Vector2(-1, -1), true], ["top_right", Vector2(1, -1), false], ["bottom_right", Vector2(1, 1), true], ["bottom_left", Vector2(-1, 1), false]]:
		var at: Vector2 = h * corner[1]
		if corner[0] not in which: out.append(at)
		else:
			var two := [at - Vector2(0, c * corner[1].y), at - Vector2(c * corner[1].x, 0)]
			if not corner[2]: two.reverse()
			out.append_array(two)
	pad.merge({ "shape": "custom", "area": out, "round": 0.0 }, true)

## The shape of a pad that is put together from others: all of them in one outline.
static func _read_custom(pad: Dictionary, item: Array) -> void:
	var basic := { "shape": "circle" if Sexpr.value(Sexpr.child(item, "options"), "anchor") == "circle" else "rect", "at": [0, 0], "size": pad.size, "angle": 0.0 }
	var areas := [PcbBoard.polygon(PcbBoard.pad_shape(basic, Transform2D.IDENTITY))]
	for i in Sexpr.child(item, "primitives").slice(1):
		if not i is Array: continue
		var d := drawing(i)
		if d.is_empty() or d.shape == "text": continue
		var line := PcbArt.path(d)
		if d.shape == "poly" or d.fill: areas.append(PcbBoard.polygon({ "pts": line.slice(0, -1), "r": d.width / 2 }))
		elif d.width > 0: for k in line.size() - 1: areas.append(PcbBoard.polygon(PcbBoard.line_shape(line[k], line[k + 1], d.width)))
	pad.area = PcbBoard.merged(areas)

# ---- Copper ----
func _read_track(item: Array) -> void:
	var t := { "layer": PcbLayers.bit(Sexpr.value(item, "layer")), "width": _number(item, "width"), "a": PcbBoard.arr(Sexpr.point(item, "start")), "b": PcbBoard.arr(Sexpr.point(item, "end")), "net": _net(item), "id": id_of(item) }
	if str(item[0]) == "arc": t.mid = PcbBoard.arr(Sexpr.point(item, "mid"))
	board.tracks.append(t)

func _read_via(item: Array) -> void:
	var via := { "at": PcbBoard.arr(Sexpr.point(item, "at")), "size": _number(item, "size"), "drill": _number(item, "drill", 0.3), "net": _net(item), "id": id_of(item) }
	var ends := Sexpr.child(item, "layers")
	if ends.size() > 2:
		var through := PcbLayers.between(PcbLayers.bit(str(ends[1])), PcbLayers.bit(str(ends[2])), board.copper())
		if through != board.copper(): via.layers = through
	if str(item[1]) == "micro": via.micro = true
	if Sexpr.has_flag(item, "remove_unused_layers"): via.bare = true
	board.vias.append(via)

func _read_zone(item: Array) -> void:
	var zone := _zone(item, board.copper())
	if zone: board.zones.append(zone)

func _zone(item: Array, all: int) -> Dictionary:
	var names := Sexpr.child(item, "layers") if Sexpr.child(item, "layers") else Sexpr.child(item, "layer")
	var layers := 0
	for name in names.slice(1):
		if str(name) in ["*.Cu", "F&B.Cu"]: layers |= all if str(name) == "*.Cu" else PcbBoard.BOTH
		layers |= PcbLayers.bit(str(name))
	if layers == 0: return {}
	var fill := Sexpr.child(item, "fill")
	var pads := Sexpr.child(item, "connect_pads")
	var zone := { "layer": layers, "pad": "", "net": Sexpr.value(item, "net_name", _net(item)), "id": id_of(item), "priority": int(_number(item, "priority")), "clearance": _number(pads, "clearance"),
		"connect": str(pads[1]) if pads.size() > 1 and not pads[1] is Array else "thermal", "least": _number(item, "min_thickness", 0.25), "gap": _number(fill, "thermal_gap", 0.5), "bridge": _number(fill, "thermal_bridge_width", 0.5),
		"pts": Array(points_of(Sexpr.child(item, "polygon"))).map(PcbBoard.arr) }
	if Sexpr.value(item, "name"): zone.title = Sexpr.value(item, "name")
	if Sexpr.child(Sexpr.child(item, "attr"), "teardrop"): zone.teardrop = true
	var keep := Sexpr.child(item, "keepout")
	if keep: zone.keepout = { "tracks": Sexpr.value(keep, "tracks") == "not_allowed", "vias": Sexpr.value(keep, "vias") == "not_allowed", "pads": Sexpr.value(keep, "pads") == "not_allowed",
		"fill": Sexpr.value(keep, "copperpour") == "not_allowed", "parts": Sexpr.value(keep, "footprints") == "not_allowed" }
	else:
		zone.filled = Sexpr.children(item, "filled_polygon").map(func(p): return { "layer": PcbLayers.bit(Sexpr.value(p, "layer", str(names[1]))), "pts": points_of(p) })
	return zone if zone.pts.size() > 2 else {}

# ---- Edge of the board ----
## The biggest closed line is the board, those inside are holes. What does not close stays a drawing.
func _find_outline() -> void:
	for ref in board.parts:      # a connector can bring a piece of the edge with it
		var p: Dictionary = board.parts[ref]
		for d in board.footprints[p.footprint].art:
			if d.layer == "Edge.Cuts" and d.shape != "text": _edges.append({ "line": board.place(ref) * PcbArt.path(d), "shape": "", "id": "" })
	var rings := []      # [points, ids]
	var open := []
	for d in _edges:
		if d.shape == "text":
			board.drawings.append(d)
			continue
		var line: PackedVector2Array = d.line if d.has("line") else PcbArt.path(d)
		if line[0].distance_to(line[-1]) < 0.001 and line.size() > 3: rings.append([line.slice(0, -1), [d]])
		elif line.size() > 1: open.append([line, [d]])
	while open:
		var chain: Array = open.pop_back()
		var grown := true
		while grown and chain[0][0].distance_to(chain[0][-1]) > JOIN:
			grown = false
			for k in open.size():
				var other: PackedVector2Array = open[k][0].duplicate()
				if other[-1].distance_to(chain[0][-1]) < JOIN: other.reverse()
				elif other[0].distance_to(chain[0][-1]) >= JOIN: continue
				chain[0].append_array(other.slice(1))
				chain[1].append_array(open[k][1])
				open.remove_at(k)
				grown = true
				break
		if chain[0][0].distance_to(chain[0][-1]) <= JOIN and chain[0].size() > 3: rings.append([chain[0].slice(0, -1), chain[1]])
		else: _keep_lines(chain[1])
	if rings.is_empty(): return
	rings.sort_custom(func(a, b): return PcbBoard.area_of(a[0]) > PcbBoard.area_of(b[0]))
	board.outline = rings[0][0]
	var ids: Array = rings[0][1].map(func(d): return d.id)
	for r in rings.slice(1):
		if Geometry2D.is_point_in_polygon(r[0][0], board.outline):
			board.cutouts.append(r[0])
			ids.append_array(r[1].map(func(d): return d.id))
		else: _keep_lines(r[1])
	board.edge = { "ids": ids, "sum": board.edge_sum() }

## Lines of a part are drawn with it.
func _keep_lines(lines: Array) -> void: board.drawings.append_array(lines.filter(func(d): return not d.has("line")))

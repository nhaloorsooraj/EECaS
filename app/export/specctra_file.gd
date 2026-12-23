class_name SpecctraFile
## Gives a board to a router program as a Specctra .dsn, and takes the .ses that comes back. Lengths are in 1/1000 mm, Y goes up.
## A part on the back is mirrored left to right first and then turned, as here.

static func text(board: PcbBoard, title: String) -> String:
	var stack := PcbLayers.list(board.copper())
	var names := stack.map(PcbLayers.name_of)
	var stacks := {}         # name -> its shapes
	var structure := [&"structure"]
	for k in names.size(): structure.append([&"layer", names[k], [&"type", &"signal"], [&"property", [&"index", k]]])
	var edge := board.outline if board.outline else PcbBoard.corners(BoardPlot.area(board))
	structure.append([&"boundary", [&"path", &"pcb", 0] + _flat(PcbBoard.closed(edge))])
	for c in board.cutouts: structure.append([&"keepout", "", [&"polygon", &"signal", 0] + _flat(PcbBoard.closed(c))])
	for z in board.zones:
		for l in stack:
			if not int(z.layer) & l: continue
			var ring := [&"polygon", PcbLayers.name_of(l), 0] + _flat(PcbBoard.closed(PcbBoard.points(z.pts)))
			if z.has("keepout"): if z.keepout.get("tracks"): structure.append([&"keepout", "", ring])
			var net: String = "" if z.has("keepout") else board.zone_net(z)
			if net: structure.append([&"plane", net, ring])
	var via := _via(0, stack.size() - 1, board.rules.via, board.rules.drill, names, stacks)
	structure.append([&"via", via])
	structure.append([&"rule", [&"width", _u(board.rules.track)], [&"clearance", _u(board.rules.clearance)]])
	var placed := {}         # footprint -> its parts
	var images := {}
	for ref in board.refs():
		var p: Dictionary = board.parts[ref]
		placed.get_or_add(p.footprint, [&"component", p.footprint]).append([&"place", ref] + _flat([PcbBoard.vec(p.at)]) + [&"back" if p.back else &"front", _f(p.angle), [&"PN", str(board.circuit[ref].value)]])
		if images.has(p.footprint): continue
		var image := [&"image", p.footprint]
		var pads: Array = board.footprint(ref).pads
		for k in pads.size():
			if pads[k].get("plain"):
				image.append([&"keepout", "", [&"circle", &"signal", _u(maxf(pads[k].size[0], pads[k].drill))] + _flat([PcbBoard.vec(pads[k].at)])])
				continue
			var pin := [&"pin", _pad_stack(pads[k], names, stacks)]
			if pads[k].angle: pin.append([&"rotate", _f(pads[k].angle)])
			image.append(pin + [pin_name(pads, k)] + _flat([PcbBoard.vec(pads[k].at)]))
		images[p.footprint] = image
	var nets := {}
	for i in board.items: if i.kind == "pad" and i.net: nets.get_or_add(i.net, []).append("%s-%s" % [i.ref, pin_name(board.footprint(i.ref).pads, board.footprint(i.ref).pads.find(i.pad))])
	var network := [&"network"]
	for net in nets: network.append([&"net", net, [&"pins"] + nets[net]])
	var classes := {}
	for net in nets:
		var size := board.sizes_of(net)
		classes.get_or_add([size.track, board.clearance_of(net), size.via, size.drill], []).append(net)
	for rule in classes:
		network.append([&"class", "class_%d" % network.size()] + classes[rule] + [[&"circuit", [&"use_via", _via(0, stack.size() - 1, rule[2], rule[3], names, stacks)]], [&"rule", [&"width", _u(rule[0])], [&"clearance", _u(rule[1])]]])
	var wiring := [&"wiring"]
	for i in board.items:
		if i.kind == "pad": continue
		var end := [[&"net", i.net]] if i.net else []
		if (board.tracks if i.kind == "track" else board.vias)[i.index].get("locked"): end.append([&"type", &"protect"])
		if i.kind == "track": wiring.append([&"wire", [&"path", PcbLayers.name_of(i.layers), _u(i.shape.r * 2)] + _flat(i.shape.pts)] + end)
		else:
			var on := range(stack.size()).filter(func(k): return i.layers & stack[k])
			wiring.append([&"via", _via(on[0], on[-1], i.shape.r * 2, i.drill, names, stacks)] + _flat([i.at]) + end)
	var library := [&"library"] + images.values()
	for name in stacks: library.append([&"padstack", name] + stacks[name] + [[&"attach", &"off"]])
	return Sexpr.write([&"pcb", title + ".dsn", [&"parser", [&"string_quote", &"\""], [&"space_in_quoted_tokens", &"on"], [&"host_cad", "EECaS"], [&"host_version", "1"]],
		[&"resolution", &"um", 10], [&"unit", &"um"], structure, [&"placement"] + placed.values(), library, network, wiring]) + "\n"

## The tracks and vias of the file take the place of those on the board that are not locked. "" or what is wrong.
static func read(board: PcbBoard, file: String) -> String:
	var list := Sexpr.parse(RegEx.create_from_string("\\(string_quote\\s*\\S\\)").sub(file, ""))
	if not Sexpr.is_list(list, "session"): return "This is not a Specctra session"
	var routes := Sexpr.child(list, "routes")
	var unit := _unit(routes)
	var tracks := []
	var vias := []
	for net in Sexpr.children(Sexpr.child(routes, "network_out"), "net"):
		for i in net:
			if Sexpr.is_list(i, "wire"):
				var path := Sexpr.child(i, "path")
				if path.is_empty(): continue
				var layer := PcbLayers.bit(str(path[1]))
				if not layer & board.copper(): return "The board has no layer %s" % path[1]
				var at := []
				for k in range(3, path.size() - 1, 2): at.append(_back(path[k], path[k + 1], unit))
				for k in at.size() - 1: if at[k] != at[k + 1]: tracks.append({ "layer": layer, "width": snappedf(str(path[2]).to_float() * unit, 1e-4), "a": at[k], "b": at[k + 1] })
			elif Sexpr.is_list(i, "via"):
				var size := RegEx.create_from_string("^Via\\[(\\d+)-(\\d+)\\]_([\\d.]+):([\\d.]+)_um").search(str(i[1]))
				var one := { "at": _back(i[2], i[3], unit), "size": board.rules.via, "drill": board.rules.drill }
				if size:
					var stack := PcbLayers.list(board.copper())
					one.merge({ "size": size.get_string(3).to_float() / 1000, "drill": size.get_string(4).to_float() / 1000 }, true)
					if size.get_string(1).to_int() > 0 or size.get_string(2).to_int() < stack.size() - 1: one.layers = PcbLayers.between(stack[size.get_string(1).to_int()], stack[mini(size.get_string(2).to_int(), stack.size() - 1)], board.copper())
				vias.append(one)
	var places := Sexpr.child(list, "placement")
	for c in Sexpr.children(places, "component"): for p in Sexpr.children(c, "place"):
		if p.size() < 6 or not board.parts.has(str(p[1])): continue
		var part: Dictionary = board.parts[str(p[1])]
		part.at = _back(p[2], p[3], _unit(places))
		part.back = str(p[4]) == "back"
		part.angle = fposmod(str(p[5]).to_float(), 360)
	board.tracks = _with_locked(board.tracks, tracks)
	board.vias = _with_locked(board.vias, vias)
	return ""

## The locked ones came back in the file too.
static func _with_locked(old: Array, new: Array) -> Array:
	var keep := old.filter(func(t): return t.get("locked"))
	var spot := func(t: Dictionary) -> Array: 
		var ends: Array = [t.at] if t.has("at") else [t.a, t.b]
		ends = ends.map(PcbBoard.vec)
		ends.sort()
		return [t.get("layer", 0)] + ends
	var there := {}
	for t in keep: there[spot.call(t)] = true
	return keep + new.filter(func(t): return not there.has(spot.call(t)))

static func _unit(list: Array) -> float:
	var r := Sexpr.child(list, "resolution")
	if r.size() < 3: return 0.0001
	return { "um": 0.001, "mm": 1.0, "cm": 10.0, "inch": 25.4, "mil": 0.0254 }.get(str(r[1]), 0.001) / str(r[2]).to_float()

static func _back(x: Variant, y: Variant, unit: float) -> Array: return [snappedf(str(x).to_float() * unit, 1e-4), snappedf(-str(y).to_float() * unit, 1e-4)]

## Pads with the same number, or none, need names of their own.
static func pin_name(pads: Array, k: int) -> String:
	var number: String = pads[k].number
	var before := pads.slice(0, k).filter(func(p): return p.number == number).size()
	return number if number and before == 0 else "%s@%d" % [number, before + 1]

static func _via(from: int, to: int, size: float, drill: float, names: Array, stacks: Dictionary) -> String:
	var name := "Via[%d-%d]_%s:%s_um" % [from, to, _plain(size), _plain(drill)]
	stacks[name] = names.slice(from, to + 1).map(func(l): return [&"shape", [&"circle", l, _u(size)]])
	return name

static func _pad_stack(pad: Dictionary, names: Array, stacks: Dictionary) -> String:
	var on := names if pad.drill > 0 else ["B.Cu" if pad.get("back") else "F.Cu"]
	var by := PcbBoard.vec(pad.get("offset", [0, 0]))
	var ends := _flat([by])
	var name := "%s_%s_%sx%s" % ["All" if pad.drill > 0 else on[0], pad.shape, _plain(pad.size[0]), _plain(pad.size[1])]
	if pad.has("offset") or pad.shape == "custom" or pad.round > 0: name += "_%d" % (str([pad.get("offset"), pad.get("area"), pad.round]).hash() % 100000)
	var shape: Callable
	match pad.shape:
		"circle": shape = func(l): return [&"circle", l, _u(pad.size[0])] + (ends if pad.has("offset") else [])
		"oval":
			var way := PcbBoard.pad_shape({ "shape": "oval", "at": PcbBoard.arr(by), "size": pad.size, "angle": 0.0 }, Transform2D.IDENTITY)
			var line: PackedVector2Array = way.pts if way.pts.size() > 1 else PackedVector2Array([way.pts[0], way.pts[0]])
			shape = func(l): return [&"path", l, _u(way.r * 2)] + _flat(line)
		_:
			var ring := PcbBoard.polygon(PcbBoard.pad_shape(pad.merged({ "at": [0, 0], "angle": 0.0 }, true), Transform2D.IDENTITY))
			shape = func(l): return [&"polygon", l, 0] + _flat(PcbBoard.closed(ring))
	stacks[name] = on.map(func(l): return [&"shape", shape.call(l)])
	return name

static func _flat(points: Variant) -> Array:
	var out := []
	for p: Vector2 in (points if not points is Array or points.is_empty() or points[0] is Vector2 else PcbBoard.points(points)): out.append_array([_u(p.x), _u(-p.y)])
	return out

static func _u(mm: float) -> StringName: return StringName(_plain(mm))
static func _f(v: float) -> StringName: return StringName(String.num(v, 4).trim_suffix(".0"))
static func _plain(mm: float) -> String: return String.num(snappedf(mm * 1000, 0.1), 1).trim_suffix(".0") if absf(mm) > 0.00005 else "0"

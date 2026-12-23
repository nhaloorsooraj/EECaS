class_name OdbFile
## Writes a board as an ODB++ 8.1 job: a folder of text files, in one zip. Lengths are in mm, sizes of symbols in 1/1000 mm, Y goes up.
## Turning goes clockwise there.

const KINDS := { "Mask": "SOLDER_MASK", "Paste": "SOLDER_PASTE", "SilkS": "SILK_SCREEN", "Cuts": "DOCUMENT" }

var _board: PcbBoard
var _origin := Vector2.ZERO
var _files := {}
var _symbols := {}       # of the layer that is written: name -> number
var _lines := PackedStringArray()
var _count := 0          # its features
var _own_symbols := {}   # points of a pad with its own shape -> name
var _found := {}         # "net" -> [[what, layer, feature]], for the nets of eda/data
var _layers := []        # the names of all layers, as they are in the file

## file -> text
static func files(board: PcbBoard, title: String) -> Dictionary:
	var file := OdbFile.new()
	file._board = board
	file._origin = PcbBoard.vec(board.rules.origin)
	var out := {}
	var made := file._write()
	for name in made: out["%s/%s" % [_legal(title), name]] = made[name]
	return out

func _write() -> Dictionary:
	var stack := PcbLayers.list(_board.copper())
	var rows := []           # [name there, name here, context, type, more]
	if _on_side(false): rows.append(["comp_+_top", "", "BOARD", "COMPONENT", {}])
	for l in ["F.Paste", "F.SilkS", "F.Mask"]: rows.append([_legal(l), l, "BOARD", KINDS[l.get_slice(".", 1)], {}])
	for l in stack: rows.append([_legal(PcbLayers.name_of(l)), PcbLayers.name_of(l), "BOARD", "SIGNAL", {}])
	for l in ["B.Mask", "B.SilkS", "B.Paste"]: rows.append([_legal(l), l, "BOARD", KINDS[l.get_slice(".", 1)], {}])
	if _on_side(true): rows.append(["comp_+_bot", "", "BOARD", "COMPONENT", {}])
	var spans := {}
	for i in _board.items: if i.drill > 0: spans.get_or_add(_span(i, stack), []).append(i)
	for span in spans: rows.append([_span_name(span), span, "BOARD", "DRILL", { "START_NAME": _legal(PcbLayers.name_of(stack[span[0] - 1])), "END_NAME": _legal(PcbLayers.name_of(stack[span[1] - 1])) }])
	rows.append([_legal("Edge.Cuts"), "Edge.Cuts", "MISC", "DOCUMENT", {}])
	_layers = rows.map(func(r): return r[0])
	var matrix := "STEP {\n    COL=1\n    NAME=pcb\n}\n\n"
	for k in rows.size():
		var r: Array = rows[k]
		matrix += "LAYER {\n    ROW=%d\n    CONTEXT=%s\n    TYPE=%s\n    NAME=%s\n    POLARITY=POSITIVE\n    START_NAME=%s\n    END_NAME=%s\n    OLD_NAME=\n}\n\n" % [k + 1, r[2], r[3], r[0].to_upper(), r[4].get("START_NAME", "").to_upper(), r[4].get("END_NAME", "").to_upper()]
	var now := Time.get_datetime_string_from_system().replace("-", "").replace(":", "").replace("T", ".")
	_files["matrix/matrix"] = matrix
	_files["misc/info"] = "JOB_NAME=job\nUNITS=MM\nODB_VERSION_MAJOR=8\nODB_VERSION_MINOR=1\nODB_SOURCE=EECaS\nCREATION_DATE=%s\nSAVE_DATE=%s\nSAVE_APP=EECaS\nMAX_UID=0\n" % [now, now]
	_files["steps/pcb/stephdr"] = "UNITS=MM\nX_DATUM=0\nY_DATUM=0\nX_ORIGIN=0\nY_ORIGIN=0\nTOP_ACTIVE=0\nBOTTOM_ACTIVE=0\nRIGHT_ACTIVE=0\nLEFT_ACTIVE=0\nAFFECTING_BOM=\nAFFECTING_BOM_CHANGED=0\n"
	for k in rows.size():
		if rows[k][3] == "COMPONENT": continue
		_lines.clear()
		_symbols.clear()
		_count = 0
		if rows[k][3] == "DRILL": _drill(rows[k][0], spans[rows[k][1]], k)
		else: _layer(rows[k][1], k)
		_files["steps/pcb/layers/%s/features" % rows[k][0]] = _features()
	if _board.outline:
		_lines.clear()
		_symbols.clear()
		_count = 0
		_surface([_moved(_board.outline)] + _board.cutouts.map(_moved))
		_files["steps/pcb/profile"] = _features()
	_parts_and_nets()
	return _files

func _on_side(back: bool) -> bool: return _board.refs().any(func(r): return bool(_board.parts[r].back) == back)
static func _span(i: Dictionary, stack: Array) -> Array:
	var on := stack.filter(func(l): return i.layers & l)
	return [1, stack.size()] if i.kind == "pad" or on.is_empty() else [stack.find(on[0]) + 1, stack.find(on[-1]) + 1]
static func _span_name(span: Array) -> String: return "drill_%d-%d" % span

func _features() -> String:
	return "UNITS=MM\n#\n#Num Features\n#\nF %d\n\n#\n#Feature symbol names\n#\n%s\n#\n#Layer features\n#\n%s\n" % [_count, "".join(_symbols.keys().map(func(s): return "$%d %s\n" % [_symbols[s], s])), "\n".join(_lines)]

# ---- What is on the layers ----
func _layer(layer: String, row: int) -> void:
	var bit := PcbLayers.bit(layer)
	var kind := layer.get_slice(".", 1)
	var side := PcbBoard.FRONT if layer.begins_with("F") else PcbBoard.BACK
	if bit:
		for f in _board.fills: if f.layer == bit:
			_note(f.get("net", ""), "PLN S E 0", row)
			_surface([_moved(f.pts)])
		for i in _board.items:
			if not i.layers & bit: continue
			_note(i.net, _pin_key(i) if i.kind == "pad" else "VIA" if i.kind == "via" else "TRC", row)
			match i.kind:
				"pad": _pad(i, 0.0)
				"via": _dot(i.at, "r%s" % _um(i.shape.r * 2))
				_: _way(i.shape.pts, i.shape.r * 2)
	elif kind in ["Mask", "Paste"]:
		for i in _board.items:
			if i.kind != "pad" or kind == "Paste" and i.drill > 0: continue
			if i.layers & side or i.pad.get("plain"): _pad(i, 0.1 if kind == "Mask" else 0.0)
	elif layer == "Edge.Cuts": for ring in [_board.outline] + _board.cutouts: if ring: _way(PcbBoard.closed(ring), 0.1)
	if layer != "Edge.Cuts":
		for s in _board.art(layer):
			if s[0].is_empty(): continue
			if s[2]: _surface([_moved(s[0])])
			if s[1] > 0: _way(s[0], s[1])

func _drill(name: String, items: Array, row: int) -> void:
	var tools := {}
	for i in items:
		var plating := "VIA" if i.kind == "via" else "NON_PLATED" if i.pad.get("plain") or PcbLayers.count(_board.copper()) < 2 else "PLATED"
		tools.get_or_add([_um(i.drill), plating], tools.size() + 1)
		var way := BoardPlot.hole(_board, i)
		_note(i.net, _pin_key(i) if i.kind == "pad" else "VIA", row, "H")
		if way[0] == way[-1]: _dot(way[0], "r%s" % _um(i.drill))
		else: _way(way, i.drill)
	var out := "UNITS=MM\nTHICKNESS=0\nUSER_PARAMS=\n"
	for t in tools: out += "TOOLS {\n    NUM=%d\n    TYPE=%s\n    TYPE2=STANDARD\n    MIN_TOL=0\n    MAX_TOL=0\n    BIT=\n    FINISH_SIZE=%s\n    DRILL_SIZE=%s\n}\n\n" % [tools[t], t[1], t[0], t[0]]
	_files["steps/pcb/layers/%s/tools" % name] = out

func _pin_key(i: Dictionary) -> String: return "TOP %s %s %d" % ["B" if _board.parts[i.ref].back else "T", i.ref, _board.footprint(i.ref).pads.find(i.pad)]

## The next feature belongs to this net.
func _note(net: String, what: String, row: int, kind := "C") -> void:
	_found.get_or_add(net, []).append([what, "FID %s %d %d" % [kind, row, _count]])

func _use(symbol: String) -> int: return _symbols.get_or_add(symbol, _symbols.size())
func _feature(text: String) -> void:
	_lines.append(text)
	_count += 1

func _dot(at: Vector2, symbol: String, angle := 0.0) -> void:
	var turned := fposmod(-angle, 360)
	_feature("P %s %d P 0 %s" % [_xy(at - _origin), _use(symbol), "0" if turned < 0.0001 or turned > 359.9999 else "8 " + _n(turned)])

func _way(points: PackedVector2Array, width: float) -> void:
	var symbol := "r%s" % _um(width)
	if points.size() == 1: return _dot(points[0], symbol)
	# A net gets each piece of its track.
	for k in points.size() - 1: _feature("L %s %s %d P 0" % [_xy(points[k] - _origin), _xy(points[k + 1] - _origin), _use(symbol)])

## The first ring is the outside, the others are holes in it.
func _surface(rings: Array) -> void:
	if rings[0].size() < 3: return
	var out := PackedStringArray(["S P 0"])
	for k in rings.size():
		var ring := PcbBoard.closed(rings[k])
		if Geometry2D.is_polygon_clockwise(ring) == (k > 0): ring.reverse()      # the outside goes clockwise, holes the other way
		out.append("OB %s %s" % [_xy(ring[0]), "H" if k else "I"])
		for p in ring.slice(1): out.append("OS " + _xy(p))
		out.append("OE")
	out.append("SE")
	_feature("\n".join(out))

func _pad(i: Dictionary, more: float) -> void:
	var at := BoardPlot.pad_at(i.pad, _board.place(i.ref), more)
	var symbol: String
	match at.shape:
		"circle": symbol = "r" + _um(at.size[0])
		"oval": symbol = "oval%sx%s" % [_um(at.size[0]), _um(at.size[1])]
		"custom": symbol = _own_symbol(at.pts)
		_: symbol = "rect%sx%s%s" % [_um(at.size[0]), _um(at.size[1]), "xr" + _um(at.round) if at.round > 0 else ""]
	_dot(at.at, symbol, at.angle)

func _own_symbol(points: PackedVector2Array) -> String:
	var key := str(points)
	if not _own_symbols.has(key):
		_own_symbols[key] = "pad_%d" % (_own_symbols.size() + 1)
		var keep := [_lines, _symbols, _count]
		_lines = PackedStringArray()
		_symbols = {}
		_count = 0
		_surface([points])
		_files["symbols/%s/features" % _own_symbols[key]] = _features()
		_lines = keep[0]
		_symbols = keep[1]
		_count = keep[2]
	return _own_symbols[key]

# ---- Parts and nets ----
func _parts_and_nets() -> void:
	var nets := _found.keys().filter(func(n): return n != "")
	nets.push_front("$NONE$")
	_found["$NONE$"] = _found.get("", [])
	var numbers := {}        # a part -> its place in the list of its side
	var sides := [[], []]
	for ref in _board.refs():
		var side := int(bool(_board.parts[ref].back))
		numbers[ref] = sides[side].size()
		sides[side].append(ref)
	var data := PackedStringArray(["HDR EECaS", "UNITS=MM", "LYR " + " ".join(_layers)])
	var place := {}          # "TOP T R1 0" -> "net subnet"
	for n in nets.size():
		data.append("NET " + (nets[n] if n == 0 else _word(nets[n])))
		var subnets := {}
		for f in _found[nets[n]]:
			# Each pin is a subnet of its own, and so is each track, via and area.
			var key: String = f[0] if f[0].begins_with("TOP") else "%s %d" % [f[0], subnets.size()]
			subnets.get_or_add(key, [f[0], []])[1].append(f[1])
		for key in subnets:
			var what: String = subnets[key][0]
			if what.begins_with("TOP"):
				place[what] = "%d %d" % [n, subnets.keys().find(key)]
				var words := what.split(" ")
				what = "TOP %s %d %s" % [words[1], numbers[words[2]], words[3]]
			data.append("SNT " + what)
			data.append_array(subnets[key][1])
	var packages := {}
	for ref in _board.refs():
		var title: String = _board.parts[ref].footprint
		if packages.has(title): continue
		packages[title] = packages.size()
		data.append(_package(title, _board.footprint(ref)))
	_files["steps/pcb/eda/data"] = "\n".join(data) + "\n"
	for side in 2: if sides[side]:
		var out := PackedStringArray(["UNITS=MM"])
		for ref in sides[side]:
			var p: Dictionary = _board.parts[ref]
			var mirror := "M" if p.back else "N"
			out.append("# CMP %d" % numbers[ref])
			out.append("CMP %d %s %s %s %s %s ;" % [packages[p.footprint], _xy(PcbBoard.vec(p.at) - _origin), _n(fposmod(-p.angle, 360)), mirror, _word(ref), _word("%s_%s" % [_board.circuit[ref].value, p.footprint])])
			out.append("PRP VALUE '%s'" % str(_board.circuit[ref].value).replace("'", ""))
			var pads: Array = _board.footprint(ref).pads
			for k in pads.size():
				var at := BoardPlot.pad_at(pads[k], _board.place(ref))
				out.append("TOP %d %s %s %s %s %s" % [k, _xy(at.at - _origin), _n(fposmod(-at.angle, 360)), mirror, place.get("TOP %s %s %d" % ["B" if p.back else "T", ref, k], "0 0"), _word(pads[k].number) if pads[k].number else str(k + 1)])
			out.append("#")
		_files["steps/pcb/layers/comp_+_%s/components" % ("bot" if side else "top")] = "\n".join(out) + "\n"
	_files["steps/pcb/netlists/cadnet/netlist"] = _netlist(nets)

func _package(title: String, f: Dictionary) -> String:
	var area := PcbBoard.bounds_of(f)
	var pitch := INF
	for a in f.pads.size(): for b in range(a + 1, mini(f.pads.size(), a + 3)): pitch = minf(pitch, maxf(PcbBoard.vec(f.pads[a].at).distance_to(PcbBoard.vec(f.pads[b].at)), 0.01))
	var out := PackedStringArray(["PKG %s %s %s %s %s %s" % [_word(title), _n(pitch if is_finite(pitch) else 1.0), _n(area.position.x), _n(-area.end.y), _n(area.end.x), _n(-area.position.y)],
		"RC %s %s %s %s" % [_n(area.position.x), _n(-area.end.y), _n(area.size.x), _n(area.size.y)]])
	for k in f.pads.size():
		var pad: Dictionary = f.pads[k]
		var at := PcbBoard.vec(pad.at)
		var hole: bool = pad.drill > 0
		out.append("PIN %s %s %s 0 %s %s" % [_word(pad.number) if pad.number else str(k + 1), "T" if hole else "S", _xy(at), "M" if pad.get("plain") else "E", "H" if pad.get("plain") else "T" if hole else "S"])
		out.append("CR %s %s" % [_xy(at), _n(minf(pad.size[0], pad.size[1]) / 2)])
	return "\n".join(out)

func _netlist(nets: Array) -> String:
	var out := PackedStringArray(["H optimize n staggered n", "UNITS=MM"])
	var numbers := {}
	for n in nets.size():
		numbers[nets[n]] = n
		out.append("$%d %s" % [n, nets[n] if n == 0 else _word(nets[n])])
	out.append("#\n#Netlist points\n#")
	for i in _board.items:
		if i.kind == "track": continue
		var side := "B" if i.layers & PcbBoard.BOTH == PcbBoard.BOTH or i.drill > 0 and i.kind == "pad" else "T" if i.layers & PcbBoard.FRONT else "D" if i.layers & PcbBoard.BACK else ""
		if side == "": continue
		var size := "" if i.drill > 0 else " %s %s" % [_n(i.pad.size[0]), _n(i.pad.size[0] if i.pad.shape == "circle" else i.pad.size[1])]
		out.append("%d %s %s %s%s %s e%s" % [numbers.get(i.net, 0), _n(i.drill / 2) if i.drill > 0 else "0", _xy(i.at - _origin), side, size, "m" if i.kind == "via" else "e", " staggered 0 0 0" + (" v" if i.kind == "via" else "")])
	return "\n".join(out) + "\n"

# ---- Words and numbers ----
func _moved(points: Variant) -> PackedVector2Array: return Transform2D(0, -_origin) * (points if points is PackedVector2Array else PcbBoard.points(points))
static func _xy(p: Vector2) -> String: return "%s %s" % [_n(p.x), _n(-p.y)]
static func _n(v: float) -> String: return String.num(v, 5) if absf(v) > 0.000005 else "0"
static func _um(mm: float) -> String: return String.num(mm * 1000, 3).trim_suffix(".0")
## Names of files have small letters only, and no dots.
static func _legal(name: String) -> String: return RegEx.create_from_string("[^a-z0-9_+-]").sub(name.to_lower(), "_", true).left(64)
static func _word(text: String) -> String: return RegEx.create_from_string("[\\s;]").sub(text, "_", true) if text else "_"

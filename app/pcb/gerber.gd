class_name Gerber
## Writes the files a board factory needs: Gerber X2 for each layer, Excellon drill files, parts list and placement.

const LAYERS := {
	"F_Cu.gtl": "Copper,L1,Top", "B_Cu.gbl": "Copper,L2,Bot", "F_Mask.gts": "Soldermask,Top", "B_Mask.gbs": "Soldermask,Bot",
	"F_Paste.gtp": "Paste,Top", "B_Paste.gbp": "Paste,Bot", "F_Silkscreen.gto": "Legend,Top", "B_Silkscreen.gbo": "Legend,Bot", "Edge_Cuts.gm1": "Profile,NP" }

var _apertures := {}         # size -> code
var _body := PackedStringArray()
var _aperture := 0
var _owner := ["", "", ""]
var _origin := Vector2.ZERO      # what the board calls 0, 0
var _shift := Vector2.ZERO       # of the copy that is written, on a panel
var _panel: BoardPanel

static func _new(panel: BoardPanel) -> Gerber:
	var out := Gerber.new()
	out._panel = panel
	return out

## file name -> text. With a panel, all of its copies.
static func files(board: PcbBoard, title: String, panel: BoardPanel = null) -> Dictionary:
	var out := {}
	var stack := PcbLayers.list(board.copper())
	for k in stack.size():
		if stack[k] & ~PcbBoard.BOTH: out["%s-%s.g%d" % [title, PcbLayers.name_of(stack[k]).replace(".", "_"), k]] = _new(panel)._layer(board, "Cu", stack[k], "Copper,L%d,Inr" % (k + 1))
	for layer in LAYERS:
		var side := PcbBoard.FRONT if layer.begins_with("F") else PcbBoard.BACK if layer.begins_with("B") else 0
		if side & ~board.copper() and "Silk" not in layer: continue      # a single-sided board
		out["%s-%s" % [title, layer]] = _new(panel)._layer(board, layer.get_slice("_", 1).get_slice(".", 0), side if side else PcbBoard.BACK, "Copper,L%d,Bot" % maxi(stack.size(), 2) if layer == "B_Cu.gbl" else LAYERS[layer])
	var drills := _drills(board, panel)
	for name in drills: out["%s-%s.drl" % [title, name]] = drills[name]
	if not panel: out[title + ".d356"] = D356File.text(board, title)
	out[title + "-bom.csv"] = parts_list(board, panel)
	out[title + "-positions.csv"] = positions(board, panel)
	return out

## All files in one zip, as the factories take it.
static func zip(all: Dictionary) -> PackedByteArray:
	var path := OS.get_cache_dir().path_join("workbench-%d.zip" % Time.get_ticks_usec())
	var packer := ZIPPacker.new()
	if packer.open(path): return PackedByteArray()
	for file in all:
		packer.start_file(file)
		packer.write_file(all[file].to_utf8_buffer())
		packer.close_file()
	packer.close()
	var out := FileAccess.get_file_as_bytes(path)
	DirAccess.remove_absolute(path)
	return out

func _layer(board: PcbBoard, kind: String, side: int, about: String) -> String:
	_origin = PcbBoard.vec(board.rules.origin)
	if _panel:
		_origin = Vector2(0, _panel.size.y)
		for shift in _panel.shifts:
			_shift = shift
			_draw_board(board, kind, side)
		_shift = Vector2.ZERO
		_draw_frame(kind)
	else: _draw_board(board, kind, side)
	var head := PackedStringArray(["%TF.GenerationSoftware,EECaS*%", "%%TF.FileFunction,%s*%%" % about,
		"%%TF.FilePolarity,%s*%%" % ("Negative" if kind == "Mask" else "Positive"), "%FSLAX46Y46*%", "%MOMM*%", "%LPD*%", "G01*"])
	for size in _apertures: head.append("%%ADD%dC,%s*%%" % [_apertures[size], size])
	return "\n".join(head + _body) + "\nM02*\n"

func _draw_board(board: PcbBoard, kind: String, side: int) -> void:
	match kind:
		"Cu":
			for f in board.fills:
				if f.layer != side: continue
				_belongs(f.get("net", ""))
				_region(f.pts)
			for i in board.items:
				if not i.layers & side: continue
				_belongs(i.net, i.ref, str(i.pad.number) if i.kind == "pad" else "")
				_shape(i.shape)
			_belongs("")
			_art(board.art(PcbLayers.name_of(side)))
		"Mask", "Paste":
			for i in board.items:
				if i.kind != "pad" or kind == "Paste" and i.drill > 0: continue
				if i.layers & side or i.pad.get("plain"): _shape(i.shape, 0.05 if kind == "Mask" else 0.0)
		"Silkscreen": _art(board.art("F.SilkS" if side == PcbBoard.FRONT else "B.SilkS"))
		"Cuts": for ring in ([] if _panel else [board.outline]) + board.cutouts: if ring: _line(PcbBoard.closed(ring), 0.1)

func _draw_frame(kind: String) -> void:
	match kind:
		"Cu", "Mask": for m in _panel.marks: _shape({ "pts": PackedVector2Array([m]), "r": (BoardPanel.MARK if kind == "Cu" else BoardPanel.MARK_OPENING) / 2 })
		"Cuts": for ring in [PcbBoard.corners(Rect2(Vector2.ZERO, _panel.size))] + _panel.slots: _line(PcbBoard.closed(ring), 0.1)

## The net, part and pin of what follows, for the tests of the factory.
func _belongs(net: String, ref := "", pin := "") -> void:
	var now := [net, ref, pin] if not _panel else ["", "", ""]      # the copies have the same names
	if now == _owner: return
	if _owner != ["", "", ""]: _body.append("%TD*%")
	_owner = now
	if net: _body.append("%%TO.N,%s*%%" % _safe(net))
	if ref: _body.append("%%TO.C,%s*%%" % _safe(ref))
	if ref and pin: _body.append("%%TO.P,%s,%s*%%" % [_safe(ref), _safe(pin)])

## The characters that mean something in these files, and those outside ASCII, are written by their number.
static func _safe(text: String) -> String:
	var out := ""
	for c in text: out += "\\u%04X" % c.unicode_at(0) if c in "*%\\," or c.unicode_at(0) > 126 or c.unicode_at(0) < 32 else c
	return out

func _art(drawn: Array) -> void:
	for d in drawn:
		if d[2]: _region(d[0])
		if d[1] > 0: _line(d[0], d[1])

func _shape(shape: Dictionary, more := 0.0) -> void:
	var r: float = shape.r + more
	if shape.pts.size() == 1:
		_use(r * 2)
		_body.append(_at(shape.pts[0]) + "D03*")
	elif shape.pts.size() == 2: _line(shape.pts, r * 2)
	else:
		_region(shape.pts)
		if r > 0: _line(shape.pts + PackedVector2Array([shape.pts[0]]), r * 2)

func _line(points: PackedVector2Array, width: float) -> void:
	_use(width)
	for i in points.size(): _body.append(_at(points[i]) + ("D01*" if i else "D02*"))

func _region(points: PackedVector2Array) -> void:
	_body.append("G36*")
	for i in points.size(): _body.append(_at(points[i]) + ("D01*" if i else "D02*"))
	_body.append(_at(points[0]) + "D01*")
	_body.append("G37*")

func _use(size: float) -> void:
	var code: int = _apertures.get_or_add("%.4f" % size, 10 + _apertures.size())
	if code == _aperture: return
	_aperture = code
	_body.append("D%d*" % code)

## Y goes up in Gerber files.
func _at(p: Vector2) -> String: return "X%dY%d" % [roundi((p.x + _shift.x - _origin.x) * 1e6), roundi((_origin.y - p.y - _shift.y) * 1e6)]

## One file for each pair of layers that holes go between, and one for the holes without copper.
static func _drills(board: PcbBoard, panel: BoardPanel = null) -> Dictionary:
	var stack := PcbLayers.list(board.copper())
	var kinds := {}      # end of the file name -> [what it is, items]
	for i in board.items:
		if i.drill <= 0: continue
		var plated: bool = stack.size() > 1 and not i.get("pad", {}).get("plain", false)
		var on := stack.filter(func(l): return i.layers & l)
		var from := 1
		var to := stack.size()
		if i.kind == "via" and on:
			from = stack.find(on[0]) + 1
			to = stack.find(on[-1]) + 1
		var whole := from == 1 and to == stack.size()
		var name := "NPTH" if not plated else "PTH" if whole else "L%d-L%d%s" % [from, to, "-laser" if i.get("micro") else ""]
		var about := "%s,%d,%d,%s" % ["Plated" if plated else "NonPlated", from, to, "NPTH" if not plated else "PTH" if whole else "Blind" if from == 1 or to == stack.size() else "Buried"]
		kinds.get_or_add(name, [about, []])[1].append(i)
	var out := {}
	if panel and panel.holes: kinds.get_or_add("NPTH", ["NonPlated,1,%d,NPTH" % stack.size(), []])
	for name in kinds: out[name] = _drill(board, kinds[name][1], kinds[name][0], panel, panel.holes if panel and name == "NPTH" else [])
	return out

static func _drill(board: PcbBoard, items: Array, about: String, panel: BoardPanel = null, bites := []) -> String:
	var tools := {}
	for shift in panel.shifts if panel else [Vector2.ZERO]: for i in items: tools.get_or_add("%.3f" % i.drill, []).append(Array(BoardPlot.hole(board, i)).map(func(p): return p + shift))
	for b in bites: tools.get_or_add("%.3f" % BoardPanel.HOLE, []).append([b])
	var origin := Vector2(0, panel.size.y) if panel else PcbBoard.vec(board.rules.origin)
	var out := PackedStringArray(["M48", "; #@! TF.FileFunction," + about, "FMAT,2", "METRIC"])
	var sizes := tools.keys()
	sizes.sort()
	for k in sizes.size(): out.append("T%dC%s" % [k + 1, sizes[k]])
	out.append_array(["%", "G90", "G05"])
	var spot := func(p: Vector2) -> String: return "X%.3fY%.3f" % [p.x - origin.x, origin.y - p.y]
	for k in sizes.size():
		out.append("T%d" % (k + 1))
		for way in tools[sizes[k]]: out.append(spot.call(way[0]) + ("" if way[0] == way[-1] else "G85" + spot.call(way[-1])))
	return "\n".join(out) + "\nM30\n"

## On a panel R1 of the second copy is R1_2, in both lists.
static func _ref(ref: String, k: int, panel: BoardPanel) -> String: return "%s_%d" % [ref, k + 1] if panel else ref

static func parts_list(board: PcbBoard, panel: BoardPanel = null) -> String:
	var rows := {}
	for k in panel.shifts.size() if panel else 1: for ref in board.refs(): rows.get_or_add([board.circuit[ref].value, board.parts[ref].footprint], []).append(_ref(ref, k, panel))
	var out := "References,Value,Footprint,Quantity\n"
	for r in rows: out += "\"%s\",\"%s\",%s,%d\n" % [" ".join(rows[r]), r[0].replace("\"", "\"\""), r[1], rows[r].size()]
	return out

static func positions(board: PcbBoard, panel: BoardPanel = null) -> String:
	var out := "Ref,Val,Package,PosX,PosY,Rot,Side\n"
	var origin := Vector2(0, panel.size.y) if panel else PcbBoard.vec(board.rules.origin)
	for k in panel.shifts.size() if panel else 1: for ref in board.refs():
		var p: Dictionary = board.parts[ref]
		var at: Vector2 = PcbBoard.vec(p.at) + (panel.shifts[k] if panel else Vector2.ZERO)
		out += "%s,\"%s\",%s,%.4f,%.4f,%.1f,%s\n" % [_ref(ref, k, panel), board.circuit[ref].value.replace("\"", "\"\""), p.footprint, at.x - origin.x, origin.y - at.y, p.angle, "bottom" if p.back else "top"]
	return out

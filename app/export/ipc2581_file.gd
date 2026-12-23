class_name Ipc2581File
## Writes a board as IPC-2581C: copper, holes, masks, parts and nets in one XML file, instead of Gerber and drill files.
## Lengths are in mm, Y goes up. The schema is in LOOKUP, qa/data/pcbnew/ipc2581/IPC-2581C.xsd.

const TOL := " plusTol=\"0.0\" minusTol=\"0.0\""
const KINDS := { "Cu": "CONDUCTOR", "Mask": "SOLDERMASK", "Paste": "SOLDERPASTE", "SilkS": "SILKSCREEN", "Cuts": "BOARD_OUTLINE" }

var _board: PcbBoard
var _shapes := {}        # text of a shape -> its name
var _stacks := {}        # text of a padstack -> its name
var _packages := {}      # name -> text
var _origin := Vector2.ZERO

static func text(board: PcbBoard, title: String) -> String:
	var file := Ipc2581File.new()
	file._board = board
	file._origin = PcbBoard.vec(board.rules.origin)
	return file._write(title)

func _write(title: String) -> String:
	var stack := PcbLayers.list(_board.copper())
	var copper: Array = stack.map(PcbLayers.name_of)
	var layers := ["F.SilkS", "F.Paste", "F.Mask"] + copper + ["B.Mask", "B.Paste", "B.SilkS", "Edge.Cuts"]
	var spans := {}          # "DRILL_1-2" -> [items]
	for i in _board.items: if i.drill > 0: spans.get_or_add(_span(i, stack), []).append(i)
	var nets := _nets()
	var parts := _parts(copper)
	var features := PackedStringArray()
	for layer in layers: features.append(_layer(layer))
	for span in spans: features.append(_holes(span, spans[span]))
	var now := Time.get_datetime_string_from_system(true)
	var board := _x(title)
	var defs := ""
	for l in layers:
		var side := "ALL" if l == "Edge.Cuts" else "TOP" if l.begins_with("F.") else "BOTTOM" if l.begins_with("B.") else "INTERNAL"
		defs += "<Layer name=\"%s\" layerFunction=\"%s\" side=\"%s\" polarity=\"POSITIVE\"/>\n" % [l, KINDS[l.get_slice(".", 1)], side]
	for k in copper.size() - 1: defs += "<Layer name=\"CORE_%d\" layerFunction=\"DIELCORE\" side=\"INTERNAL\" polarity=\"POSITIVE\"/>\n" % (k + 1)
	for span in spans:
		var ends: PackedStringArray = span.get_slice("_", 1).split("-")
		defs += "<Layer name=\"%s\" layerFunction=\"DRILL\" side=\"ALL\" polarity=\"POSITIVE\"><Span fromLayer=\"%s\" toLayer=\"%s\"/></Layer>\n" % [span, copper[ends[0].to_int() - 1], copper[ends[1].to_int() - 1]]
	var stackup := ""
	var core: float = (_board.rules.thickness - 0.035 * copper.size()) / maxi(copper.size() - 1, 1)
	for k in copper.size() * 2 - 1:
		stackup += "<StackupLayer layerOrGroupRef=\"%s\" thickness=\"%s\" tolPlus=\"0.0\" tolMinus=\"0.0\" sequence=\"%d\"/>\n" % [copper[k / 2] if k % 2 == 0 else "CORE_%d" % (k / 2 + 1), _n(0.035 if k % 2 == 0 else core), k + 1]
	var tol := "tolPlus=\"0.0\" tolMinus=\"0.0\""
	var out := PackedStringArray(["<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
		"<IPC-2581 revision=\"C\" xmlns=\"http://webstds.ipc.org/2581\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">",
		"<Content roleRef=\"Owner\"><FunctionMode mode=\"USERDEF\"/><StepRef name=\"%s\"/>" % board])
	for l in layers + spans.keys(): out.append("<LayerRef name=\"%s\"/>" % l)
	out.append("<BomRef name=\"%s_BOM\"/>\n<DictionaryStandard units=\"MILLIMETER\">" % board)
	for shape in _shapes: out.append("<EntryStandard id=\"%s\">%s</EntryStandard>" % [_shapes[shape], shape])
	out.append_array(["</DictionaryStandard></Content>",
		"<LogisticHeader><Role id=\"Owner\" roleFunction=\"SENDER\"/><Enterprise id=\"UNKNOWN\" code=\"NONE\"/><Person name=\"UNKNOWN\" enterpriseRef=\"UNKNOWN\" roleRef=\"Owner\"/></LogisticHeader>",
		"<HistoryRecord number=\"1\" origination=\"%s\" software=\"EECaS\" lastChange=\"%s\"><FileRevision fileRevisionId=\"1\" comment=\"\" label=\"\"><SoftwarePackage name=\"EECaS\" vendor=\"NONE\" revision=\"1\"><Certification certificationStatus=\"SELFTEST\"/></SoftwarePackage></FileRevision></HistoryRecord>" % [now, now],
		_bom(board), "<Ecad name=\"Design\"><CadHeader units=\"MILLIMETER\"/><CadData>", defs,
		"<Stackup name=\"Stackup\" overallThickness=\"%s\" %s whereMeasured=\"METAL\" stackupStatus=\"PROPOSED\"><StackupGroup name=\"Stackup_Group\" thickness=\"%s\" %s>" % [_n(_board.rules.thickness), tol, _n(_board.rules.thickness), tol], stackup, "</StackupGroup></Stackup>",
		"<Step name=\"%s\" type=\"BOARD\">" % board])
	for s in _stacks: out.append("<PadStackDef name=\"%s\">%s</PadStackDef>" % [_stacks[s], s])
	out.append("<Datum x=\"0.0\" y=\"0.0\"/>")
	if _board.outline:
		var cuts := _board.cutouts.map(func(c): return "<Cutout>%s</Cutout>" % _ring(_moved(c)))
		out.append("<Profile><Polygon>%s</Polygon>%s</Profile>" % [_ring(_moved(_board.outline)), "".join(cuts)])
	out.append_array(_packages.values())
	out.append_array([parts, nets, "".join(features), "</Step></CadData></Ecad>\n</IPC-2581>\n"])
	return "\n".join(out)

# ---- Parts and nets ----
func _bom(board: String) -> String:
	if _board.refs().is_empty(): return ""
	var rows := {}
	for ref in _board.refs(): rows.get_or_add(_part_name(ref), []).append(ref)
	var out := "<Bom name=\"%s_BOM\"><BomHeader assembly=\"%s\" revision=\"1.0\"><StepRef name=\"%s\"/></BomHeader>\n" % [board, board, board]
	for part in rows:
		out += "<BomItem OEMDesignNumberRef=\"%s\" quantity=\"%d\" pinCount=\"%d\" category=\"ELECTRICAL\">" % [part, rows[part].size(), _board.footprint(rows[part][0]).pads.size()]
		for ref in rows[part]: out += "<RefDes name=\"%s\" packageRef=\"%s\" populate=\"true\" layerRef=\"%s\"/>" % [_x(ref), _x(_board.parts[ref].footprint), _side(ref)]
		out += "<Characteristics category=\"ELECTRICAL\"><Textual definitionSource=\"WORKBENCH\" textualCharacteristicName=\"Value\" textualCharacteristicValue=\"%s\"/></Characteristics></BomItem>\n" % _x(_board.circuit[rows[part][0]].value)
	return out + "</Bom>"

func _part_name(ref: String) -> String: return _x("%s_%s" % [_board.circuit[ref].value if _board.circuit[ref].value else "PART", _board.parts[ref].footprint])
func _side(ref: String) -> String: return "B.Cu" if _board.parts[ref].back else "F.Cu"

func _parts(_copper: Array) -> String:
	var out := ""
	for ref in _board.refs():
		var p: Dictionary = _board.parts[ref]
		var f := _board.footprint(ref)
		if not _packages.has(p.footprint): _packages[p.footprint] = _package(p.footprint, f)
		var by_hole: bool = f.pads.any(func(pad): return pad.drill > 0)
		out += "<Component refDes=\"%s\" packageRef=\"%s\" part=\"%s\" layerRef=\"%s\" mountType=\"%s\"><Xform rotation=\"%s\"%s/>%s</Component>\n" % [
			_x(ref), _x(p.footprint), _part_name(ref), _side(ref), "THMT" if by_hole else "SMT", _n(fposmod(p.angle, 360)), " mirror=\"true\"" if p.back else "", _spot(PcbBoard.vec(p.at) - _origin)]
	return out

func _package(title: String, f: Dictionary) -> String:
	var out := "<Package name=\"%s\" type=\"OTHER\" pinOne=\"%s\" pinOneOrientation=\"OTHER\"><Outline><Polygon>%s</Polygon><LineDesc lineEnd=\"ROUND\" lineWidth=\"0.1\"/></Outline><PickupPoint x=\"0.0\" y=\"0.0\"/>" % [
		_x(title), _x(f.pads[0].number) if f.pads else "1", _ring(PcbBoard.points(PcbBoard.corners(PcbBoard.bounds_of(f))))]
	var seen := {}
	for k in f.pads.size():
		var pad: Dictionary = f.pads[k]
		var number := _pin(pad.number, k)
		if seen.has(number): continue      # several pads can be one pin
		seen[number] = true
		var at := BoardPlot.pad_at(pad, Transform2D.IDENTITY)
		out += "<Pin number=\"%s\" type=\"%s\" electricalType=\"%s\">%s%s%s</Pin>" % [number, "THRU" if pad.drill > 0 else "SURFACE", "MECHANICAL" if pad.get("plain") else "ELECTRICAL", _turn(at.angle), _spot(at.at), _shape(at)]
	return out + "</Package>"

func _pin(number: String, k: int) -> String: return _x(number) if number else "NONE_%d" % (k + 1)

func _nets() -> String:
	var nets := {}
	for i in _board.items: if i.kind == "pad" and i.net:
		var ref := "<PinRef componentRef=\"%s\" pin=\"%s\"/>" % [_x(i.ref), _pin(i.number, _board.footprint(i.ref).pads.find(i.pad))]
		nets.get_or_add(i.net, {})[ref] = true      # several pads can be one pin
	return "".join(nets.keys().map(func(n): return "<LogicalNet name=\"%s\">%s</LogicalNet>\n" % [_x(n), "".join(nets[n].keys())]))

# ---- What is on the layers ----
func _layer(layer: String) -> String:
	var sets := PackedStringArray()
	var bit := PcbLayers.bit(layer)
	var kind := layer.get_slice(".", 1)
	var side := PcbBoard.FRONT if layer.begins_with("F") else PcbBoard.BACK
	if bit:
		for f in _board.fills: if f.layer == bit: sets.append(_drawn(f.get("net", ""), _contour(_moved(f.pts))))
		for i in _board.items:
			if not i.layers & bit: continue
			match i.kind:
				"pad": sets.append(_pad(i, 0.0))
				"via": sets.append("<Set%s padUsage=\"VIA\"><Pad padstackDefRef=\"%s\">%s%s</Pad></Set>\n" % [_net(i), _via_stack(i), _spot(i.at - _origin), _shape({ "shape": "circle", "size": [i.shape.r * 2, 0] })])
				_: sets.append(_drawn(i.net, _polyline(_moved(i.shape.pts), i.shape.r * 2)))
	elif kind in ["Mask", "Paste"]:
		for i in _board.items:
			if i.kind != "pad" or kind == "Paste" and i.drill > 0: continue
			if i.layers & side or i.pad.get("plain"): sets.append(_pad(i, 0.1 if kind == "Mask" else 0.0))
	elif layer == "Edge.Cuts": for ring in [_board.outline] + _board.cutouts: if ring: sets.append(_drawn("", _polyline(_moved(PcbBoard.closed(ring)), 0.1)))
	if layer != "Edge.Cuts":
		for s in _board.art(layer):
			if s[0].is_empty(): continue
			if s[2]: sets.append(_drawn("", _contour(_moved(s[0]))))
			if s[1] > 0: sets.append(_drawn("", _polyline(_moved(s[0]), s[1])))
	return "<LayerFeature layerRef=\"%s\">\n%s</LayerFeature>\n" % [layer, "".join(sets)] if "".join(sets) else ""

func _drawn(net: String, feature: String) -> String:
	return "<Set%s><Features>%s</Features></Set>\n" % [" net=\"%s\"" % _x(net) if net else "", feature] if feature else ""

func _net(i: Dictionary) -> String: return " net=\"%s\"" % _x(i.net) if i.net else ""

## `more`: how much bigger it is, for the mask.
func _pad(i: Dictionary, more: float) -> String:
	var at := BoardPlot.pad_at(i.pad, _board.place(i.ref), more)
	var number := _pin(i.number, _board.footprint(i.ref).pads.find(i.pad))
	return "<Set%s componentRef=\"%s\"><Pad>%s%s%s<PinRef componentRef=\"%s\" pin=\"%s\"/></Pad></Set>\n" % [_net(i), _x(i.ref), _turn(at.angle), _spot(at.at - _origin), _shape(at), _x(i.ref), number]

func _via_stack(i: Dictionary) -> String:
	var out := "<PadstackHoleDef name=\"H%d\" diameter=\"%s\" platingStatus=\"VIA\"%s x=\"0.0\" y=\"0.0\"/>" % [roundi(i.drill * 1000), _n(i.drill), TOL]
	for l in PcbLayers.list(i.layers): out += "<PadstackPadDef layerRef=\"%s\" padUse=\"REGULAR\"><Location x=\"0.0\" y=\"0.0\"/>%s</PadstackPadDef>" % [PcbLayers.name_of(l), _shape({ "shape": "circle", "size": [i.shape.r * 2, 0] })]
	return _stacks.get_or_add(out, "VIA_%d" % (_stacks.size() + 1))

static func _span(i: Dictionary, stack: Array) -> String:
	var on := stack.filter(func(l): return i.layers & l)
	return "DRILL_1-%d" % stack.size() if i.kind == "pad" or on.is_empty() else "DRILL_%d-%d" % [stack.find(on[0]) + 1, stack.find(on[-1]) + 1]

func _holes(span: String, items: Array) -> String:
	var out := PackedStringArray(["<LayerFeature layerRef=\"%s\">\n" % span])
	for k in items.size():
		var i: Dictionary = items[k]
		var plating := "VIA" if i.kind == "via" else "NONPLATED" if i.pad.get("plain") or PcbLayers.count(_board.copper()) < 2 else "PLATED"
		var way := BoardPlot.hole(_board, i)
		var body := "<Hole name=\"H%d\" diameter=\"%s\" platingStatus=\"%s\"%s x=\"%s\" y=\"%s\"/>" % [k + 1, _n(i.drill), plating, TOL, _n(i.at.x - _origin.x), _n(_origin.y - i.at.y)]
		if way[0] != way[-1]:
			body = "<SlotCavity name=\"H%d\" platingStatus=\"%s\"%s>%s%s<Oval width=\"%s\" height=\"%s\"/></SlotCavity>" % [k + 1, plating, TOL, _spot((way[0] + way[-1]) / 2 - _origin), _turn(-rad_to_deg((way[-1] - way[0]).angle())), _n(way[0].distance_to(way[-1]) + i.drill), _n(i.drill)]
		out.append("<Set%s%s>%s</Set>\n" % [_net(i), " geometry=\"%s\"" % _via_stack(i) if i.kind == "via" else "", body])
	return "".join(out) + "</LayerFeature>\n"

# ---- Shapes ----
## A shape from the list of shapes, by its name.
func _shape(s: Dictionary) -> String:
	var w := _n(s.size[0])
	var out: String
	match s.shape:
		"circle": out = "<Circle diameter=\"%s\"/>" % w
		"oval": out = "<Oval width=\"%s\" height=\"%s\"/>" % [w, _n(s.size[1])]
		"custom": out = _contour(s.pts)
		_:
			var corners := " upperRight=\"true\" upperLeft=\"true\" lowerRight=\"true\" lowerLeft=\"true\""
			out = "<RectRound width=\"%s\" height=\"%s\" radius=\"%s\"%s/>" % [w, _n(s.size[1]), _n(s.round), corners] if s.round > 0 else "<RectCenter width=\"%s\" height=\"%s\"/>" % [w, _n(s.size[1])]
	return "<StandardPrimitiveRef id=\"%s\"/>" % _shapes.get_or_add(out, "SHAPE_%d" % (_shapes.size() + 1))

static func _contour(points: PackedVector2Array) -> String: return "<Contour><Polygon>%s</Polygon></Contour>" % _ring(points) if points.size() > 2 else ""

## The last point is the first one again.
static func _ring(points: PackedVector2Array) -> String: return _steps(PcbBoard.closed(points))

static func _steps(points: PackedVector2Array) -> String:
	var out := PackedStringArray()
	for k in points.size(): out.append("<%s x=\"%s\" y=\"%s\"/>" % ["PolyStepSegment" if k else "PolyBegin", _n(points[k].x), _n(-points[k].y)])
	return "".join(out)

static func _polyline(points: PackedVector2Array, width: float) -> String:
	if points.size() == 1: points = PackedVector2Array([points[0], points[0]])
	return "<Polyline>%s<LineDesc lineEnd=\"ROUND\" lineWidth=\"%s\"/></Polyline>" % [_steps(points), _n(width)]

func _moved(points: Variant) -> PackedVector2Array: return Transform2D(0, -_origin) * (points if points is PackedVector2Array else PcbBoard.points(points))
static func _spot(at: Vector2) -> String: return "<Location x=\"%s\" y=\"%s\"/>" % [_n(at.x), _n(-at.y)]
static func _turn(angle: float) -> String: return "<Xform rotation=\"%s\"/>" % _n(fposmod(angle, 360)) if fposmod(angle, 360) > 0.0001 else ""
static func _n(v: float) -> String: return String.num(v + 0.0, 5) if absf(v) > 0.000005 else "0.0"
## Names must not have a colon there.
static func _x(text: String) -> String: return text.replace(":", "_").xml_escape(true)

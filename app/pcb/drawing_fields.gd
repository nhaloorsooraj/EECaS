class_name DrawingFields
## What can be changed on a drawing of the board, for FieldEditor. See PcbArt.

const ALIGN := ["Left", "Middle", "Right"]
const UNITS := ["inch", "mils", "mm"]

var d := {}
var layers := {}             # title -> name

func _init(drawing: Dictionary) -> void:
	d = drawing
	for name in PcbLayers.OTHERS: layers[PcbLayers.OTHERS[name][0]] = name
	if PcbLayers.bit(d.layer): layers[PcbLayers.title(PcbLayers.bit(d.layer))] = d.layer

func title() -> String:
	if not d.has("shape"): return "New drawing"
	return { "poly": "Polygon", "rect": "Rectangle", "text_box": "Text box", "dimension": "Dimension", "image": "Picture", "barcode": "Barcode" }.get(d.shape, d.shape.capitalize())

func fields() -> Array:
	var out := []
	var add := func(key: String, label: String, type: int, hint := PROPERTY_HINT_NONE, choices := "") -> void: out.append({ "name": key, "label": label, "type": type, "hint": hint, "hint_string": choices })
	var kind: String = d.get("kind", "")
	if d.has("cells"): add.call("cells", "Cells", TYPE_STRING, PROPERTY_HINT_MULTILINE_TEXT)
	elif d.has("text"): add.call("text", "Text", TYPE_STRING, PROPERTY_HINT_MULTILINE_TEXT)
	add.call("layer", "Layer", TYPE_STRING, PROPERTY_HINT_ENUM, ",".join(layers.keys()))
	if d.get("shape") == "barcode":
		add.call("code", "Kind", TYPE_STRING, PROPERTY_HINT_ENUM, ",".join(Barcode.CODES.values()))
		if "qr" in d.code: add.call("level", "Repair", TYPE_STRING, PROPERTY_HINT_ENUM, ",".join(Barcode.LEVELS.values()))
		add.call("across", "Width", TYPE_FLOAT)
		add.call("high", "Height", TYPE_FLOAT)
		add.call("shown", "Text below", TYPE_BOOL)
		if d.shown: add.call("letters", "Text size", TYPE_FLOAT)
		add.call("knockout", "Light on dark", TYPE_BOOL)
	if d.has("scale"): add.call("scale", "Scale", TYPE_FLOAT)
	if d.has("width"): add.call("width", "Line width", TYPE_FLOAT)
	if d.has("fill"): add.call("fill", "Filled", TYPE_BOOL)
	if d.has("size") and kind != "center": add.call("size", "Size" if d.get("shape") == "point" else "Text size", TYPE_FLOAT)
	if d.get("shape") in ["line", "circle", "arc"]: add.call("length", "Length" if d.shape == "line" else "Radius", TYPE_FLOAT)
	if d.has("pen") and kind != "center": add.call("pen", "Text line", TYPE_FLOAT)
	if d.has("angle") and kind == "": add.call("angle", "Turned", TYPE_FLOAT)
	if d.has("align"): add.call("align", "Aligned", TYPE_STRING, PROPERTY_HINT_ENUM, ",".join(ALIGN))
	if kind in ["aligned", "orthogonal", "radial"]:
		add.call("units", "Unit", TYPE_STRING, PROPERTY_HINT_ENUM, ",".join(UNITS))
		add.call("digits", "Decimals", TYPE_INT)
		add.call("before", "Text before", TYPE_STRING)
		add.call("after", "Text after", TYPE_STRING)
	if kind in ["aligned", "orthogonal", "radial", "leader"]: add.call("own", "Text" if kind == "leader" else "Own text", TYPE_STRING)
	return out

func _get(property: StringName) -> Variant:
	if property == &"length": return snappedf(Constraints._size(d), 0.001)
	if property in [&"across", &"high"]: return d.box[int(property == &"high")]
	if property != &"cells" and not d.has(property): return null
	match property:
		&"code": return Barcode.CODES.get(d.code)
		&"level": return Barcode.LEVELS.get(d.level)
		&"layer": return layers.find_key(d.layer)
		&"size": return d.size[1] if d.size is Array else d.size
		&"align": return ALIGN[d.align[0] + 1]
		&"units": return UNITS[mini(d.units, 2)]
		&"cells":
			var one := (d.cells as Array).map(func(c): return c.replace("\n", " "))
			return "\n".join(range(0, one.size(), d.columns).map(func(i): return " | ".join(one.slice(i, i + d.columns))))
	return d[property]

func _set(property: StringName, to: Variant) -> bool:
	if property == &"length":      # its start or middle stays
		var from := PcbBoard.vec(d.p[0]) if d.shape != "arc" else Constraints.feature(d, "center")
		var by := maxf(to, 0.01) / maxf(Constraints._size(d), 1e-6)
		d.p = d.p.map(func(p): return PcbBoard.arr(from + (PcbBoard.vec(p) - from) * by))
		return true
	if property in [&"across", &"high"]:
		d.box[int(property == &"high")] = maxf(to, 0.5)
		if "code" not in d.code: d.box = [maxf(to, 0.5), maxf(to, 0.5)]      # these are square
		return true
	if property != &"cells" and not d.has(property): return false
	match property:
		&"code":
			d.code = Barcode.CODES.find_key(to)
			d.box = [30.0, 6.0] if "code" in d.code else [10.0, 10.0]
		&"level": d.level = Barcode.LEVELS.find_key(to)
		&"letters": d.letters = maxf(to, 0.1)
		&"layer":
			d.layer = layers[to]
			if d.has("mirror"): d.mirror = d.layer.begins_with("B.")
		&"scale": d.scale = maxf(to, 0.001)
		&"size":
			to = maxf(to, 0.1)
			if d.size is Array:
				d.pen = snappedf(d.pen * to / d.size[1], 0.001)
				d.size = [to, to]
			else: d.size = to
		&"width", &"pen": d[property] = maxf(to, 0.01)
		&"angle": d.angle = fposmod(to, 360)
		&"align": d.align[0] = ALIGN.find(to) - 1
		&"units": d.units = UNITS.find(to)
		&"digits": d.digits = clampi(to, 0, 5)
		&"cells":
			var rows: PackedStringArray = str(to).split("\n")
			for i in d.cells.size():
				var row := rows[i / int(d.columns)].split("|") if i / int(d.columns) < rows.size() else PackedStringArray()
				d.cells[i] = row[i % int(d.columns)].strip_edges() if i % int(d.columns) < row.size() else ""
		_: d[property] = to
	return true

class_name PadFields
## What can be changed on a pad in the footprint editor, for FieldEditor.

const KINDS := ["Through hole", "Surface on the front", "Surface on the back", "Hole without copper"]
const SHAPES := { "circle": "Round", "oval": "Oval", "rect": "Rectangle", "roundrect": "Round corners", "custom": "Own shape" }

var d := {}

func _init(pad: Dictionary) -> void: d = pad
func title() -> String: return "Pad"

func fields() -> Array:
	var out := []
	var add := func(key: String, label: String, type: int, choices := "") -> void: out.append({ "name": key, "label": label, "type": type, "hint": PROPERTY_HINT_ENUM if choices else PROPERTY_HINT_NONE, "hint_string": choices })
	add.call("number", "Number", TYPE_STRING)
	add.call("kind", "Kind", TYPE_STRING, ",".join(KINDS))
	add.call("shape", "Shape", TYPE_STRING, ",".join(SHAPES.values()))
	add.call("x", "X", TYPE_FLOAT)
	add.call("y", "Y", TYPE_FLOAT)
	if d.shape != "custom":
		add.call("width", "Width", TYPE_FLOAT)
		if d.shape != "circle": add.call("height", "Height", TYPE_FLOAT)
	if d.shape == "roundrect": add.call("round", "Corner radius", TYPE_FLOAT)
	if d.drill > 0:
		add.call("hole", "Hole", TYPE_FLOAT)
		add.call("hole_length", "Hole length", TYPE_FLOAT)
	add.call("angle", "Turned", TYPE_FLOAT)
	return out

func _get(property: StringName) -> Variant:
	match property:
		&"number", &"angle", &"round": return d[property]
		&"kind": return KINDS[3 if d.get("plain") else 0 if d.drill > 0 else 2 if d.get("back") else 1]
		&"shape": return SHAPES[d.shape]
		&"x": return d.at[0]
		&"y": return d.at[1]
		&"width": return d.size[0]
		&"height": return d.size[1]
		&"hole": return d.slot[0] if d.has("slot") else d.drill
		&"hole_length": return d.slot[1] if d.has("slot") else d.drill
	return null

func _set(property: StringName, to: Variant) -> bool:
	match property:
		&"number": d.number = to
		&"angle": d.angle = fposmod(to, 360)
		&"round": d.round = clampf(to, 0, minf(d.size[0], d.size[1]) / 2)
		&"kind":
			var kind := KINDS.find(to)
			for key in ["on", "plain", "back", "slot"]: d.erase(key)
			d.drill = 0.0 if kind in [1, 2] else maxf(d.drill, snappedf(minf(d.size[0], d.size[1]) * 0.6, 0.01))
			if kind == 2: d.back = true
			if kind == 3:
				d.plain = true
				d.number = ""
				d.on = ["*.Cu", "*.Mask"]
		&"shape":
			var shape: String = SHAPES.find_key(to)
			if shape == "custom" and not d.has("area"): return true      # it can only come from a file
			d.shape = shape
			d.round = snappedf(minf(d.size[0], d.size[1]) * 0.25, 0.001) if shape == "roundrect" else 0.0
			if shape == "circle": d.size = [d.size[0], d.size[0]]
		&"x": d.at = [to, d.at[1]]
		&"y": d.at = [d.at[0], to]
		&"width": d.size = [maxf(to, 0.05), maxf(to, 0.05) if d.shape == "circle" else d.size[1]]
		&"height": d.size = [d.size[0], maxf(to, 0.05)]
		&"hole", &"hole_length":
			var hole := [_get(&"hole"), _get(&"hole_length")]
			hole[int(property == &"hole_length")] = maxf(to, 0.05)
			if property == &"hole" and not d.has("slot"): hole[1] = hole[0]
			d.drill = minf(hole[0], hole[1])
			if hole[0] == hole[1]: d.erase("slot")
			else: d.slot = hole
		_: return false
	return true

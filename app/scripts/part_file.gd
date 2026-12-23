class_name PartFile
## Builds a CustomPart from the part editor's values and writes it as a component scene.

const BASE := preload("res://schematic/custom_part.tscn")
const PROPERTIES := ["part_name", "category", "description", "prefix", "behaviour", "body_color", "color", "screen_size", "controller", "address", "voltage", "ohms", "min_size", "box", "program", "model", "model_map", "spice", "params", "art", "free_layout", "label_at", "footprint", "datasheet", "keywords"]
const BOX := ["offset_left", "offset_top", "offset_right", "offset_bottom"]

static func folder() -> String:
	return "res://components" if Install.from_source() else Install.own("components")

## A board has more to it than other parts.
static func _base(behaviour: String) -> PackedScene: return OwnBoard.BASE if OwnBoard.CHIPS.has(behaviour) else BASE

static func file_for(part_name: String) -> String:
	return folder().path_join(part_name.strip_edges().to_snake_case().validate_filename() + ".tscn")

## `values` holds PROPERTIES; a pin is { number, name, side, role }, and with a free layout also { at, length, hidden }. The part is added to `parent`.
static func build(values: Dictionary, pins: Array, parent: Node) -> CustomPart:
	var part: CustomPart = _base(values.get("behaviour", "")).instantiate()
	for p in values: part.set(p, values[p])
	for data: Dictionary in pins:
		var pin := Pin.new()
		pin.name = _node_name(part, data.name if data.name else "Pin" + data.number)
		pin.label = "" if data.get("hidden", false) else data.name
		pin.number = data.number
		pin.side = data.side
		pin.position = data.get("at", Vector2.ZERO)
		pin.length = data.get("length", 20.0)
		pin.type = data.get("type", "")
		part.get_node("Pins").add_child(pin)
		part.roles[String(pin.name)] = data.role
	parent.add_child(part)
	part.arrange()
	return part

## Reads a part back: [values, pins].
static func read(part: CustomPart) -> Array:
	var values := {}
	for p in PROPERTIES: values[p] = part.get(p)
	return [values, read_pins(part)]

## Works for every part, also those drawn in Godot.
static func read_pins(part: PartNode) -> Array:
	var roles: Dictionary = part.roles if part is CustomPart else {}
	return part.get_node("Pins").get_children().map(func(p):
		return { "number": p.number, "name": _shown_name(p), "at": p.position, "length": p.length, "hidden": p.label == "" and _shown_name(p) != "", "side": p.side, "type": p.type, "role": roles.get(String(p.name), PinTable.guess_role(_shown_name(p))) })

static func write(part: CustomPart, path: String) -> Error:
	var text := """[gd_scene format=3]

[ext_resource type="PackedScene" path="%s" id="base"]
[ext_resource type="Script" path="res://schematic/pin.gd" id="pin"]
""" % _base(part.behaviour).resource_path
	var root := part.part_name.to_pascal_case().validate_node_name()
	text += _node('name=%s instance=ExtResource("base")' % var_to_str(root), part, PROPERTIES + ["roles", "part_size"])
	for n in ["Title", "Screen"]: text += _node('name="%s" parent="Symbol"' % n, part.get_node("Symbol/" + n), BOX)
	text += _node('name="Light" parent="Symbol"', part.get_node("Symbol/Light"), ["position"])
	for pin in part.get_node("Pins").get_children():
		text += _node('name=%s type="Marker2D" parent="Pins"' % var_to_str(String(pin.name)), pin, ["position", "label", "number", "side", "length"] + (["type"] if pin.type else []), 'script = ExtResource("pin")\n')
	for n in ["Reference", "Value"]: text += _node('name="%s" parent="."' % n, part.get_node(n), BOX)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file: return FileAccess.get_open_error()
	file.store_string(text)
	return OK

static func _node(header: String, node: Node, properties: Array, extra := "") -> String:
	var text := "\n[node %s]\n%s" % [header, extra]
	for p in properties: text += "%s = %s\n" % [p, var_to_str(node.get(p))]
	return text

## A pin without a label has its name in the node's name, unless that only repeats its number.
static func _shown_name(pin: Pin) -> String:
	return pin.label if pin.label or String(pin.name) in [pin.number, "Pin" + pin.number] else String(pin.name)

## A module often has several GND pins: GND, GND2, GND3.
static func _node_name(part: Node, label: String) -> String:
	var base := label.validate_node_name()
	var unique := base
	var n := 2
	while part.get_node("Pins").has_node(unique):
		unique = base + str(n)
		n += 1
	return unique

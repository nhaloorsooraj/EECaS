@tool
class_name KicadPart
extends CustomPart
## A symbol of a KiCad schematic, one unit of it. Its drawing and pins come from the library symbol that the drawing
## carries (Sheet.symbols), so nothing has to be installed. Where the IC engine knows the part, it is simulated.

const SCENE := "res://schematic/kicad_part.tscn"
const PROGRAM := "EECaS.Program"      ## the field with what it does in the digital simulation
## What is saved per part, and copied to the other drawing.
const STORED := ["lib", "lib_id", "unit", "style", "value", "footprint", "voltage", "props", "extra", "uuid", "params"]

## Name in Sheet.symbols.
@export_storage var lib := ""
@export_storage var lib_id := ""
@export_storage var unit := 1
@export_storage var style := 1
@export var value := ""
## Name -> { value, at, upright, align, hidden, size }. `at` is seen from the part, before it is turned.
@export_storage var props := {}
## Lines of the KiCad file that the workbench does not use, to be written back.
@export_storage var extra := PackedStringArray()
@export_storage var uuid := ""

var power := false            ## a power symbol: its value is the name of a net
var drawn_only := false       ## power symbols and flags, that nobody buys
var units := 1

static var _looks := {}       # [text, unit, style] -> what look() found

func _ready() -> void:
	_build()
	super()

func _build() -> void:
	for p in $Pins.get_children():
		$Pins.remove_child(p)
		p.free()
	roles.clear()
	free_layout = true
	box = false
	var sheet := get_parent().get_parent() as Sheet if get_parent() else null
	var seen := look(sheet.symbols.get(lib, "") if sheet else "", unit, style)
	part_name = lib_id.get_slice(":", 1) if ":" in lib_id else lib_id
	description = seen.description
	prefix = seen.prefix
	power = seen.power
	drawn_only = power or prefix.begins_with("#")
	units = seen.units
	art = seen.art
	for data: Dictionary in seen.pins:
		var pin := Pin.new()
		pin.name = PartFile._node_name(self, data.name if data.name else "Pin" + data.number)
		pin.label = "" if data.hidden else data.name
		pin.number = data.number
		pin.show_number = not data.no_number
		pin.side = data.side
		pin.position = data.at
		pin.length = data.length
		pin.type = data.type
		pin.visible = not data.invisible
		pin.net_label = data.name
		$Pins.add_child(pin)
		roles[String(pin.name)] = data.role
	part_size = local_area().size
	model = "" if drawn_only else ModelLibrary.find(part_name)
	behaviour = MODEL if model else "Wiring only"
	program = props.get(PROGRAM, {}).get("value", "")
	if program:
		model = ""
		behaviour = OWN

func refresh_visual() -> void:
	if behaviour == MODEL and model_pins().is_empty(): behaviour = "Wiring only"      # the name fits, the pins do not
	var main := _main_param()
	if main and value and (value[0].is_valid_int() or value[0] == "."): params[main] = value.get_slice(" ", 0).replace(",", ".")
	super()
	for n in ["Reference", "Value"]: get_node(n).visible = not props.get(n, {}).get("hidden", false)

## The value of the model that stands in the field Value.
func _main_param() -> String:
	if behaviour != MODEL: return ""
	var list: Array = ModelLibrary.all().get(model, {}).get("params", [])
	return list[0][0] if list else ""

# ---- What it is ----
func component() -> String: return "kicad:%s:%d:%d" % [lib, unit, style]
func package() -> String: return "kicad:" + lib
func is_drawn_only() -> bool: return drawn_only
func net_name() -> String: return SheetLabel.plain(value) if power else ""
func value_text() -> String: return state.error if state.get("error") else readable(value)

## Older symbols have invisible supply pins, which join the net of their name.
func pin_net(pin: Pin) -> String: return net_name() if power else pin.net_label if pin.type == "power_in" and not pin.visible else ""

func sources() -> Dictionary:
	return { pins.keys()[0]: voltage } if power and pins and not is_nan(voltage) else {}

## U1 for its units U1A and U1B.
func package_ref() -> String: return String(name).trim_suffix(unit_letter(unit)) if units > 1 else String(name)

static func unit_letter(number: int) -> String:
	var out := ""
	while number > 0:
		out = char(65 + (number - 1) % 26) + out
		number = (number - 1) / 26
	return out

## All units of this chip that are on the sheet.
func pack() -> Array:
	if units < 2 or not get_parent(): return [self]
	return range(1, units + 1).map(func(k): return get_parent().get_node_or_null(package_ref() + unit_letter(k))).filter(func(p): return p is KicadPart and p.lib == lib)

## Of a chip with several units: "" for the pins that belong to the others.
func model_pins() -> Array:
	if units < 2 or model == "": return super()
	var here := ModelLibrary.pins_by_number(model, [self])
	return here.map(func(p): return String(p.name) if p else "") if here.any(func(p): return p) else []

## The first unit speaks for the whole chip.
func engine_model() -> Array:
	if units < 2: return super()
	if not is_model() or pack()[0] != self: return []
	return [model, model_params(), ModelLibrary.pins_by_number(model, pack())]

func make_twin() -> PartNode:
	var copy: KicadPart = load(SCENE).instantiate()
	for p in STORED: copy.set(p, get(p).duplicate(true) if get(p) is Dictionary else get(p))
	return copy

## The voltage that the name of a supply tells, NAN if it tells none.
static func volts_of(net: String) -> float:
	if RegEx.create_from_string("(?i)^(gnd|vss|earth|0v$|[adp]gnd)").search(net): return 0.0
	var m := RegEx.create_from_string("(?i)^([+-]?)(\\d+)(?:v(\\d*)|\\.(\\d+)v)$").search(net)
	if not m: return NAN
	return ("%s%s.%s" % [m.get_string(1), m.get_string(2), m.get_string(3) + m.get_string(4)]).to_float()

## KiCad's marks for a bar and for a slash.
static func readable(text: String) -> String:
	return RegEx.create_from_string("~\\{([^}]*)\\}").sub(text.replace("{slash}", "/"), "/$1", true)

# ---- Fields, for Properties ----
func fields() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{ "name": "value", "label": "Net" if power else "Value", "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "" }]
	if power:
		out.append({ "name": "voltage", "label": "Voltage", "type": TYPE_FLOAT, "hint": PROPERTY_HINT_NONE, "hint_string": "" })
		return out
	out.append({ "name": "footprint", "label": "Footprint", "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "" })
	for n in props:
		if n not in ["Reference", "Value", "Footprint", PROGRAM]: out.append({ "name": "prop_" + n, "label": n, "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "" })
	if behaviour == MODEL: out.append_array(super().filter(func(f): return f.name.begins_with("param_") and f.name != "param_" + _main_param()))
	return out

func _get(property: StringName) -> Variant:
	return props.get(property.trim_prefix("prop_"), {}).get("value") if property.begins_with("prop_") else null

func _set(property: StringName, to: Variant) -> bool:
	if not property.begins_with("prop_") or not props.has(property.trim_prefix("prop_")): return false
	props[property.trim_prefix("prop_")].value = str(to)
	return true

# ---- Looks ----
func local_area() -> Rect2:
	var out := Rect2()
	for shape in art: out = PartArt.bounds(shape) if out == Rect2() else out.merge(PartArt.bounds(shape))
	for p in $Pins.get_children():
		if not p.visible: continue
		var inner: Vector2 = p.position - Pin.DIRECTIONS[p.side] * p.length
		out = Rect2(inner, Vector2.ZERO) if out == Rect2() else out.expand(inner)
	return out.grow(2)

## Reference and value stand where KiCad put them.
func _layout() -> void:
	_last_orientation = orientation()
	var back := _last_orientation.affine_inverse()
	for n in ["Reference", "Value"]:
		var field: Label = get_node(n)
		var home: Dictionary = props.get(n, {})
		field.add_theme_font_size_override("font_size", clampi(roundi(home.get("size", 1.27) * SymbolLibrary.MM), 5, 60))
		field.reset_size()
		var along := Vector2.UP if home.get("upright", false) else Vector2.RIGHT
		var align: Vector2 = home.get("align", Vector2.ZERO)
		var down := Vector2(-along.y, along.x)
		var middle: Vector2 = home.get("at", Vector2.ZERO) + along * align.x * field.size.x / 2 + down * align.y * field.size.y / 2
		var turn := -PI / 2 if absf(_last_orientation.basis_xform(along).y) > 0.5 else 0.0
		field.pivot_offset = field.size / 2
		var shown := back * Transform2D(turn, Vector2.ZERO)
		field.rotation = shown.get_rotation()
		field.scale = shown.get_scale()
		field.position = middle - field.size / 2
	for p: Pin in pins.values(): p.queue_redraw()

## Reads one unit of a library symbol: { pins, art, prefix, description, power, units }.
static func look(text: String, unit_number: int, style_number: int) -> Dictionary:
	var key := [text.hash(), unit_number, style_number]
	if not _looks.has(key): _looks[key] = _read_look(text, unit_number, style_number)
	var found: Dictionary = _looks[key].duplicate()
	found.art = found.art.duplicate(true)
	return found

static func _read_look(text: String, unit_number: int, style_number: int) -> Dictionary:
	var out := { "pins": [], "art": [], "prefix": "U", "description": "", "power": false, "units": 1 }
	if text == "": return out
	var list: Array = SymbolLibrary.parse_list(text)[0]
	var is_hidden := func(key: String) -> bool: return Sexpr.has_flag(SymbolLibrary._child(list, key).map(func(i): return StringName(i) if i is String else i), "hide")
	var no_names: bool = is_hidden.call("pin_names")
	var no_numbers: bool = is_hidden.call("pin_numbers")
	for item in list:
		if not item is Array or item.size() < 2 or not item[0] is String or not item[1] is String: continue
		if item[0] == "property" and item.size() < 3: continue
		if item[0] == "property" and item[1] == "Reference": out.prefix = item[2]
		if item[0] == "property" and item[1] in ["Description", "ki_description"]: out.description = item[2]
		if item[0] != "symbol": continue
		var ids: PackedStringArray = item[1].rsplit("_", true, 2)
		if ids.size() < 3: continue
		out.units = maxi(out.units, ids[1].to_int())
		if ids[1].to_int() not in [0, unit_number] or ids[2].to_int() not in [0, style_number]: continue
		var unit_now := { "pins": [], "art": [] }
		SymbolLibrary.read_kicad_shapes(item, unit_now)
		out.art.append_array(unit_now.art)
		for shape in item:
			if not shape is Array or shape.size() < 2 or not shape[0] is String or shape[0] != "pin": continue
			var at := SymbolLibrary._child(shape, "at")
			var pin := SymbolLibrary._pin(SymbolLibrary._word(SymbolLibrary._child(shape, "name")), SymbolLibrary._word(SymbolLibrary._child(shape, "number")), SymbolLibrary._point(at),
				SymbolLibrary._number(SymbolLibrary._child(shape, "length")), at[3].to_int() if at.size() > 3 else 0, shape[1], no_names)
			pin.at = SymbolLibrary._point(at)             # exactly there: wires end on it
			pin.length = SymbolLibrary._number(SymbolLibrary._child(shape, "length"))
			var hide := SymbolLibrary._child(shape, "hide")
			pin.merge({ "type": shape[1], "no_number": no_numbers, "invisible": "hide" in shape or hide.size() > 1 and hide[1] == "yes" })
			out.pins.append(pin)
	out.power = not SymbolLibrary._child(list, "power").is_empty() and out.pins.size() > 0 and out.pins[0].type == "power_in"
	return out

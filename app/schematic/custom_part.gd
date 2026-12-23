@tool
class_name CustomPart
extends PartNode
## A part made in the part editor: a body, pins with roles, and one of the behaviours below.

## The behavior that is a program of the user, see help/behavior_language.md.
const OWN := "Write your own"
## The behavior that is a model of the IC engine, see ModelLibrary.
const MODEL := "Simulation model"
const BEHAVIOURS := ["Wiring only", "Write your own", "Simulation model", "Board with RP2040", "Board with ATmega328P", "Board with ATmega2560", "Board with ATmega32U4", "Board with ATmega1284P", "Board with ATtiny85", "LED", "Button", "Switch", "Resistor", "Sensor", "OLED display (I2C)", "Character LCD (I2C)", "Character LCD (parallel)"]
## What a pin does. Roles after "5 V out" are used by the behaviours.
const ROLES := ["Signal", "Ground", "Supply", "3.3 V out", "5 V out", "A", "B", "Output", "SDA", "SCL", "RS", "RW", "E", "D0", "D1", "D2", "D3", "D4", "D5", "D6", "D7"]
## Roles that a behaviour cannot work without.
const NEEDS := {
	"LED": ["A", "B"], "Button": ["A", "B"], "Switch": ["A", "B"], "Resistor": ["A", "B"], "Sensor": ["Output"],
	"OLED display (I2C)": ["SDA", "SCL"], "Character LCD (I2C)": ["SDA", "SCL"],
	"Character LCD (parallel)": ["RS", "E", "D4", "D5", "D6", "D7"],
}
const FIXED := ["behaviour", "model", "roles", "body_color", "screen_size", "controller", "min_size", "box", "program", "model_map", "spice", "art", "free_layout", "label_at"]
const GAP := 20.0          # between pins
const MARGIN := 20.0

@export_enum("Wiring only", "Write your own", "Simulation model", "Board with RP2040", "Board with ATmega328P", "Board with ATmega2560", "Board with ATmega32U4", "Board with ATmega1284P", "Board with ATtiny85", "LED", "Button", "Switch", "Resistor", "Sensor", "OLED display (I2C)", "Character LCD (I2C)", "Character LCD (parallel)") var behaviour := "Wiring only"
## Pin name -> role.
@export var roles := {}
@export var body_color := Color("ffffc2")
## Pixels of an OLED, columns and rows of a character LCD.
@export var screen_size := Vector2i(128, 64)
@export_enum("SSD1306", "SH1106") var controller := "SSD1306"

## The body is at least this large.
@export var min_size := Vector2.ZERO
## Draw a box around the part.
@export var box := true
## What the part does, for the behavior "Write your own".
@export_multiline var program := "":
	set(v):
		program = v
		_inputs_known = false
		_has_code = Array(v.split("\n")).any(func(l): return l.strip_edges() != "" and not l.strip_edges().begins_with("--"))
## For the behavior "Simulation model".
@export var model := ""
## Names of the part's pins in the order of the model, for a part whose pins are in another order. [] finds them by name.
@export_storage var model_map := []
## What the part does in SPICE: ngspice text with one .subckt, whose pins are the numbers of the part's pins.
@export_multiline var spice := ""
## Values of the model that differ from its own: name -> text.
@export_storage var params := {}
## Shapes drawn on the part, see PartArt.
@export var art: Array = []
## Pins stay where they were put, and the body is drawn in `art`. Otherwise both follow from the pin list.
@export var free_layout := false
## Name of the footprint that it gets on a board, "" for the usual one.
@export_storage var footprint := ""
@export_storage var datasheet := ""
## More words that find it in the library.
@export_storage var keywords := ""
## Where "Reference" and "Value" were moved to by hand: name -> centre.
@export var label_at := {}

# These are shown in Properties, for the behaviours that use them.
@export var address := "0x3C"
@export var voltage := 1.65
@export var closed := false
@export var color := Color("ff4d4d")
@export var ohms := "1k"
## Values of the program's inputs that differ from its own.
@export_storage var inputs := {}

var light := 0.0
var _pressed := false
var _shown := -1
var state := {}                ## what the program does now: pins, pulls, angle, light, color, text, error
var picture: ImageTexture      ## the program's screen
var _held := {}                # inputs of buttons that are pressed
var _inputs := {}              # name -> { value, from, to }, read from the program
var _inputs_known := false
var _has_code := false         # there is more than comments in the program
var _encoded := ""

func has_screen() -> bool:
	return screen_of(program) != Vector2i.ZERO if is_programmed() else "OLED" in behaviour or "LCD" in behaviour
func is_programmed() -> bool: return behaviour == OWN and _has_code
func is_model() -> bool: return behaviour == MODEL and not model_pins().is_empty()
## False for a part that only has a symbol so far.
func simulates() -> bool: return is_programmed() or is_model() or behaviour not in [OWN, MODEL, "Wiring only"]

func with_role(role: String) -> Array: return pins.keys().filter(func(p): return roles.get(p) == role)

func connects() -> Array:
	var joined := []
	if behaviour == "Button" and _pressed or behaviour == "Switch" and closed:
		for a in with_role("A"): for b in with_role("B"): joined.append([a, b])
	for role in ["A", "B"]:      # pins with the same contact role are one contact
		var same := with_role(role)
		for i in range(1, same.size()): joined.append([same[0], same[i]])
	return joined

func resistors() -> Array:
	return [[with_role("A")[0], with_role("B")[0], Sheet.ohms(ohms)]] if behaviour == "Resistor" and with_role("A") and with_role("B") else []

## Pin names in the order of the model.
func model_pins() -> Array: return model_map if model_map and ModelLibrary.all().has(model) else ModelLibrary.pins_for(model, self)

func engine_model() -> Array:
	if behaviour == "LED" and with_role("A") and with_role("B"): return ["LED", "", [with_role("A")[0], with_role("B")[0]]]
	return [model, model_params(), model_pins()] if is_model() else []

func model_params() -> String:
	var text := PackedStringArray()
	for p in params: text.append("%s=%s" % [p, str(params[p]).replace("µ", "u").replace("μ", "u").replace(" ", "").replace(";", "")])
	return ";".join(text)

func live_pins() -> Array:
	return pins.keys().filter(func(p): return not roles.get(p, "").ends_with("V out")) if is_programmed() else []

func sources() -> Dictionary:
	if behaviour == MODEL: return {}
	var out := _by_name("pins")
	for p in with_role("3.3 V out"): out[p] = 3.3
	for p in with_role("5 V out"): out[p] = 5.0
	if behaviour == "Sensor" and has_power():
		for p in with_role("Output"): out[p] = voltage
	return out

## I2C modules carry pull-up resistors.
func weak() -> Dictionary:
	var out := _by_name("pulls")
	if "I2C" in behaviour and has_power():
		for role in ["SDA", "SCL"]: for p in with_role(role): out[p] = 3.3
	return out

## True if every supply pin has a voltage and every ground pin is at 0 V.
func has_power() -> bool:
	if is_programmed():      # chips often have several of each
		var up := with_role("Supply")
		var down := with_role("Ground")
		return (up.is_empty() or up.any(func(p): return volts(p) > 1.6)) and (down.is_empty() or down.any(func(p): return volts(p) < 0.4))
	return with_role("Supply").all(func(p): return volts(p) > 2.6) and with_role("Ground").all(func(p): return volts(p) < 0.4)

func update_part(dt: float) -> void:
	if behaviour != "LED": return
	var a := with_role("A")
	var b := with_role("B")
	var lit: bool = a and b and volts(a[0]) - volts(b[0]) >= 1.8
	light = move_toward(light, 1.0 if lit else 0.0, dt * 60)
	_show_light()

func value_text() -> String:
	match behaviour:
		"Resistor": return ohms + " Ω"
		"Sensor": return "%.2f V" % voltage
		"Switch": return "ON" if closed else "OFF"
		OWN: if state.get("error"): return state.error
		MODEL:
			if state.get("error"): return state.error
			if state.get("text"): return state.text
			var main: Array = ModelLibrary.all().get(model, {}).get("params", [])
			if main:
				var unit: String = "" if "|" in main[0][2] else main[0][2].replace("ohm", "Ω")
				return str(params.get(main[0][0], main[0][1])).trim_suffix(unit) + unit
	return "" if not free_layout or art.any(func(s): return s.has("title")) else part_name

func on_press() -> void:
	_pressed = true
	for shape in art:
		if shape.kind == "button" and shape.rect.has_point(get_local_mouse_position()): _held[shape.text] = true
	$Symbol/Art.queue_redraw()

func on_release() -> void:
	_pressed = false
	_held.clear()
	$Symbol/Art.queue_redraw()

func is_held(input: String) -> bool: return _held.has(input)

# ---- A program of its own (see PartHost and engines/api/behaviour.c) ----
## Names that the program uses: the label, or the node's name if two pins share it, or P1 for pin 1 without a name.
func pin_names() -> PackedStringArray:
	var labels := pins.values().map(func(p): return p.label)
	return PackedStringArray(pins.values().map(func(p):
		var own := String(p.name)
		if p.label and labels.count(p.label) == 1: own = p.label
		return "P" + own if own.is_valid_int() else own))

## Pin names and program as the emulator takes them.
func encoded() -> String:
	program_inputs()      # a new program clears the old text
	if _encoded == "": _encoded = "%s %s" % ["\n".join(pin_names()).uri_encode(), program.replace("\r", "").uri_encode()]
	return _encoded

func supply() -> float:
	var levels := with_role("Supply").map(volts).filter(func(v): return not is_nan(v) and v > 0)
	return levels.min() if levels else 3.3

func program_inputs() -> Dictionary:
	if not _inputs_known:
		_inputs_known = true
		_encoded = ""
		_inputs.clear()
		var line := RegEx.create_from_string("(?m)^\\s*input\\s*\\(\\s*[\"'](\\w+)[\"']\\s*,\\s*(-?[\\d.]+)\\s*,\\s*(-?[\\d.]+)\\s*,\\s*(-?[\\d.]+)\\s*\\)")
		for m in line.search_all(program):
			_inputs[m.get_string(1)] = { "value": m.get_string(2).to_float(), "from": m.get_string(3).to_float(), "to": m.get_string(4).to_float() }
	return _inputs

func input_values() -> Dictionary:
	var out := {}
	for n in program_inputs(): out[n] = _inputs[n].to if _held.has(n) else inputs.get(n, _inputs[n].value)
	return out

func show_state(new_state: Dictionary) -> void:
	var looks := func(s): return [s.get("angle"), s.get("light"), s.get("color"), s.get("text"), s.get("error")]
	var changed: bool = looks.call(state) != looks.call(new_state)
	state = new_state
	if state.is_empty() and picture: show_frame({})
	if not changed: return
	$Symbol/Art.queue_redraw()
	var text := value_text()
	if text == $Value.text: return
	$Value.text = text
	$Value.modulate = Color(3, 0.2, 0.2) if state.get("error") else Color.WHITE
	_layout()

## What the IC engine says about the part.
var said := PackedByteArray()      ## to the user, until somebody takes it, see PhoneWindow
func show_values(values: Dictionary) -> void:
	said.append_array(values.get("talk", "").hex_decode())
	var now := { "error": values.get("note", "") }
	if values.has("hertz"): now.text = "%s\n%d" % [Quantity.text(values.hertz, "Hz"), values.count]
	if values.has("rpm"):
		now.text = "%d rpm" % roundi(values.rpm)
		now.angle = snappedf(fposmod(values.turns, 1) * 360, 1)
	show_state(now)

func _by_name(key: String) -> Dictionary:
	var out := {}
	var names := pins.keys()
	var levels: Dictionary = state.get(key, {})
	for i in levels: out[names[int(i)]] = levels[i]
	return out

## Size of the screen that a program asks for, or zero.
static func screen_of(code: String) -> Vector2i:
	var m := RegEx.create_from_string("(?m)^\\s*screen\\s*\\(\\s*(\\d+)\\s*,\\s*(\\d+)\\s*\\)").search(code)
	return Vector2i(m.get_string(1).to_int(), m.get_string(2).to_int()) if m else Vector2i.ZERO

## The live shapes that a program uses.
static func shapes_of(code: String) -> Array:
	var out := []
	if screen_of(code): out.append("screen")
	for pair in [["spin|turn", "shaft"], ["light", "lamp"], ["show", "readout"]]:
		if RegEx.create_from_string("(?m)^(?:(?!--).)*\\b(%s)\\s*\\(" % pair[0]).search(code): out.append(pair[1])
	return out

## The body is the automatic one, or the largest filled shape.
func is_dark_at(at: Vector2) -> bool:
	if not free_layout: return box and body_color.get_luminance() < 0.45
	var dark := false
	for shape in art:
		if shape.get("fill", Color.TRANSPARENT).a >= 0.5 and PartArt.bounds(shape).has_point(at): dark = shape.fill.get_luminance() < 0.45
	return dark

func on_click() -> void:
	if model == "RC522" and is_model(): params["card"] = "away" if params.get("card") == "on_the_reader" else "on_the_reader"      # puts the card there
	if behaviour != "Switch": return
	closed = not closed
	refresh()

# ---- Displays (see Simulator) ----
## Describes this display to the emulator of the Pico whose GPIOs are given by net node, or "" if it is not wired to it.
func device_line(gpio: Dictionary) -> String:
	if not has_screen() or not has_power(): return ""
	var at := func(role: String) -> int:
		for p in with_role(role): if gpio.has(pins[p].node): return gpio[pins[p].node]
		return -1
	for role in NEEDS[behaviour]: if at.call(role) < 0: return ""
	var screen := "%d %d" % [screen_size.x, screen_size.y]
	match behaviour:
		"OLED display (I2C)": return "oled %x %d %d %s %d" % [_address(), at.call("SDA"), at.call("SCL"), screen, 2 if controller == "SH1106" else 0]
		"Character LCD (I2C)": return "lcdi2c %x %d %d %s" % [_address(), at.call("SDA"), at.call("SCL"), screen]
	var wires := ["RS", "RW", "E", "D0", "D1", "D2", "D3", "D4", "D5", "D6", "D7"].map(func(r): return at.call(r))
	return "lcd %s %s" % [" ".join(wires), screen]

func _address() -> int: return address.hex_to_int() if address.begins_with("0x") else address.to_int()

func show_frame(frame: Dictionary) -> void:
	if not has_screen() or frame.get("version", 0) == _shown: return
	_shown = frame.get("version", 0)
	if is_programmed():
		picture = null
		if frame.get("rgb", false) and frame.pixels.size() == frame.width * frame.height * 3:
			picture = ImageTexture.create_from_image(Image.create_from_data(frame.width, frame.height, false, Image.FORMAT_RGB8, frame.pixels))
		$Symbol/Art.queue_redraw()
		return
	var screen: TextureRect = $Symbol/Screen
	var size := _pixels()
	var pixels: PackedByteArray = frame.get("pixels", PackedByteArray())
	if pixels.size() != size.x * size.y: pixels.resize(size.x * size.y)
	screen.texture = ImageTexture.create_from_image(Image.create_from_data(size.x, size.y, false, Image.FORMAT_L8, pixels))
	var lit: bool = frame.get("light", false)
	if "LCD" in behaviour:
		screen.material.set_shader_parameter("back", color if lit else color.darkened(0.6))
		screen.material.set_shader_parameter("front", Color("f2f7ff") if color.get_luminance() < 0.35 else Color("101a12"))
	else:
		screen.material.set_shader_parameter("back", Color("05070c"))
		screen.material.set_shader_parameter("front", color)

func _pixels() -> Vector2i: return screen_size * Vector2i(6, 9) if "LCD" in behaviour else screen_size

# ---- Looks ----
func refresh_visual() -> void:
	$Symbol/Body.size = part_size
	$Symbol/Body.position = -part_size / 2
	$Symbol/Body.self_modulate = body_color
	$Symbol/Title.text = part_name
	$Symbol/Title.add_theme_color_override("font_color", Color.WHITE if is_dark_at(Vector2.ZERO) else Palette.STROKE)
	$Symbol/Body.visible = box and not free_layout
	$Symbol/Title.visible = not free_layout
	$Symbol/Art.queue_redraw()
	$Symbol/Screen.visible = has_screen() and not is_programmed()
	$Symbol/Light.visible = behaviour == "LED"
	if has_screen() and not is_programmed():
		_shown = -1
		show_frame({})
	_show_light()

func _show_light() -> void:
	$Symbol/Light.modulate = Color(color, 0.2 + 0.8 * light)

## Puts the pins of each side in a row, in order, and makes the body large enough. Used by the part editor.
func arrange() -> void:
	if free_layout: return _keep_layout()
	var sides := [[], [], [], []]
	for pin: Pin in pins.values(): sides[pin.side].append(pin)
	var text := sides.map(func(side): return side.reduce(func(w, p): return maxf(w, _text_width(p.label, 9) + 10), 0.0))
	var screen := Vector2.ZERO
	if has_screen() and not is_programmed(): screen = Vector2(_pixels()) * (1.5 if "OLED" in behaviour else 2.0)
	if behaviour == "LED": screen = Vector2(28, 28)
	var middle := Vector2(maxf(screen.x, _text_width(part_name, 10)) + MARGIN, screen.y + 14 + MARGIN)
	if art:      # drawn around the origin, so both sides get the same room
		text = [maxf(text[0], text[1]), maxf(text[0], text[1]), maxf(text[2], text[3]), maxf(text[2], text[3])]
		for shape in art:
			var area := PartArt.bounds(shape)
			var reach := 2 * area.position.abs().max(area.end.abs())
			middle = middle.max(reach + Vector2(MARGIN, 2 * 14 + MARGIN))
			screen.y = maxf(screen.y, reach.y + 14)
	var size := Vector2(text[0] + middle.x + text[1], text[2] + middle.y + text[3]).max(min_size)
	for i in 2: size[1 - i] = maxf(size[1 - i], (maxi(sides[2 * i].size(), sides[2 * i + 1].size()) + 1) * GAP)
	size = (size / 40).ceil() * 40       # pins land on the 10 px grid
	part_size = size
	for side in 4:
		var out: Vector2 = Pin.DIRECTIONS[side]
		var along := Vector2(absf(out.y), absf(out.x))
		var n: int = sides[side].size()
		for i in n: sides[side][i].position = out * (size / 2 + Vector2(20, 20)) + along * (i * GAP - floorf((n - 1) / 2.0) * GAP)
	# What is inside the body sits between the pin names.
	var centre := Vector2(text[0] - text[1], text[2] - text[3]) / 2
	$Symbol/Title.position = centre + Vector2(-$Symbol/Title.size.x / 2, -(screen.y + 14) / 2 - 1)
	$Symbol/Screen.size = screen
	$Symbol/Screen.position = centre + Vector2(-screen.x / 2, 7 - screen.y / 2)
	$Symbol/Light.position = centre + Vector2(0, 8)
	_place_texts(40.0 if sides[2] else 14.0, 40.0 if sides[3] else 14.0)

func _place_texts(above: float, below: float) -> void:
	$Reference.position = Vector2(-$Reference.size.x / 2, -part_size.y / 2 - above - 4)
	$Value.position = Vector2(-$Value.size.x / 2, part_size.y / 2 + below - 8)
	for n in label_at: get_node(n).position = label_at[n] - get_node(n).size / 2
	find_fields()
	refresh()

## The clickable body of a free layout reaches around its shapes and the inner ends of its pins.
func _keep_layout() -> void:
	var half := Vector2(10, 10)
	var sides := [false, false, false, false]
	for shape in art:
		var area := PartArt.bounds(shape)
		half = half.max(area.position.abs()).max(area.end.abs())
		if shape.kind == "screen":
			$Symbol/Screen.position = area.position
			$Symbol/Screen.size = area.size
		if shape.kind == "lamp": $Symbol/Light.position = area.get_center()
	for pin: Pin in pins.values():
		half = half.max((pin.position - Pin.DIRECTIONS[pin.side] * pin.length).abs())
		sides[pin.side] = true
	part_size = half * 2
	_place_texts(40.0 if sides[2] else 14.0, 40.0 if sides[3] else 14.0)

## Turns the automatic body into shapes, so that everything can be moved by hand.
func free_the_layout() -> void:
	if free_layout: return
	free_layout = true
	var body := PartArt.make("box", Rect2(-part_size / 2, part_size), Palette.STROKE)
	body.fill = body_color
	body.auto = true      # an automatic layout draws its own again
	var title: Control = $Symbol/Title
	var text := PartArt.make("text", Rect2(title.position, title.size), title.get_theme_color("font_color"))
	text.text = part_name
	text.merge({ "auto": true, "title": true })
	var live := []
	if not is_programmed():
		if has_screen(): live.append(PartArt.make("screen", Rect2($Symbol/Screen.position, $Symbol/Screen.size)))
		if behaviour == "LED": live.append(PartArt.make("lamp", Rect2($Symbol/Light.position - Vector2(12, 12), Vector2(24, 24)), color))
	for shape in live: shape.auto = true
	art = ([body] if box else []) + [text] + art + live

static func _text_width(text: String, font_size: int) -> float:
	return Palette.FONT.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x

## Properties only offers what this behaviour uses.
func fields() -> Array[Dictionary]:
	var used := []
	if "I2C" in behaviour: used.append("address")
	if has_screen() or behaviour == "LED": used.append("color")
	if behaviour == "Sensor": used.append("voltage")
	if behaviour == "Switch": used.append("closed")
	if behaviour == "Resistor": used.append("ohms")
	var out := super().filter(func(p): return p.name in used)
	if is_programmed():
		for n in program_inputs():
			var i: Dictionary = _inputs[n]
			var span: float = i.to - i.from
			out.append({ "name": "in_" + n, "label": n.capitalize(), "type": TYPE_FLOAT, "hint": PROPERTY_HINT_RANGE, "usage": PROPERTY_USAGE_EDITOR,
				"hint_string": "%s,%s,%s" % [i.from, i.to, 1 if span > 1000 or i.from == 0 and i.to == 1 else 0.1 if span > 10 else 0.01] })
	if behaviour == MODEL:
		for p in ModelLibrary.all().get(model, {}).get("params", []):
			var choice: bool = "|" in p[2]
			var field := { "name": "param_" + p[0], "label": p[0].capitalize() + (" (%s)" % p[2].replace("ohm", "Ω") if p[2] and not choice else ""), "type": TYPE_STRING,
				"hint": PROPERTY_HINT_ENUM if choice else PROPERTY_HINT_NONE, "hint_string": p[2].replace("|", ",") if choice else "", "usage": PROPERTY_USAGE_EDITOR }
			if p[2] == "%": field.merge({ "type": TYPE_FLOAT, "hint": PROPERTY_HINT_RANGE, "hint_string": "0,100,1" }, true)
			out.append(field)
	return out

func _get(property: StringName) -> Variant:
	if property.begins_with("param_"):
		for p in ModelLibrary.all().get(model, {}).get("params", []):
			if p[0] == property.trim_prefix("param_"): return float(params.get(p[0], p[1])) if p[2] == "%" else params.get(p[0], p[1])
	return input_values().get(property.trim_prefix("in_")) if property.begins_with("in_") else null

func _set(property: StringName, value: Variant) -> bool:
	if property.begins_with("param_"):
		params[property.trim_prefix("param_")] = str(value).strip_edges()
		return true
	if not property.begins_with("in_"): return false
	inputs[property.trim_prefix("in_")] = value
	return true

func _validate_property(property: Dictionary) -> void:
	if not Engine.is_editor_hint() and property.name in FIXED: property.usage &= ~PROPERTY_USAGE_STORAGE

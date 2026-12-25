extends ConfirmationDialog
## Makes and edits components. Pins, drawing and properties are on one page, what the part does is on the other.

signal part_saved(path: String, is_new: bool)
signal library_requested
signal footprint_requested
signal footprint_saved(title: String)

enum { SYMBOL, BEHAVIOR, FOOTPRINT }
const ROW := preload("res://ui/pin_row.tscn")
## Rows that only some behaviours use. The nodes are in groups named setting_screen, setting_color, ...
const SETTINGS := {
	"LED": ["color"], "Sensor": ["voltage"], "Resistor": ["ohms"], "OLED display (I2C)": ["screen", "controller", "address", "color"],
	"Character LCD (I2C)": ["screen", "address", "color"], "Character LCD (parallel)": ["screen", "color"],
	CustomPart.OWN: ["program"], CustomPart.MODEL: ["model"],
}
## What a newly chosen behaviour starts with.
const DEFAULTS := {
	"LED": { "color": Color("ff4d4d") },
	"OLED display (I2C)": { "screen_size": Vector2i(128, 64), "address": "0x3C", "color": Color("bfe9ff") },
	"Character LCD (I2C)": { "screen_size": Vector2i(16, 2), "address": "0x27", "color": Color("8fce3c") },
	"Character LCD (parallel)": { "screen_size": Vector2i(16, 2), "color": Color("8fce3c") },
}

var _path := ""            # file being edited, empty for a new part
var _part: CustomPart
var _art := []
var _free := false
var _labels := {}          # texts that were moved by hand, see CustomPart.label_at
var _live := []            # live shapes that the program asked for and that were added
var _saved := ""           # everything as it was when the editor opened
var _history := []         # drawing and pins after every change
var _now := -1
var _taken := {}           # name and description that came from a library symbol
var _showing := false
var _copy_button: Button
var _params := {}          # of the model, set in Properties
var _map := []             # pins of the part in the order of the model
var _spice := ""

func _ready() -> void:
	for b in CustomPart.BEHAVIOURS: %Behaviour.add_item(b)
	for m in ModelLibrary.all().values(): %Model.add_item("%s   %s" % [m.name, m.title])
	for i in %Model.item_count: %Model.set_item_metadata(i, ModelLibrary.all().keys()[i])
	for e in BehaviourExamples.LIST: %Examples.add_item(e.title)
	%InsertPin.get_popup().index_pressed.connect(_on_insert_pin)
	for role in CustomPart.ROLES: %PinRole.add_item(role)
	get_ok_button().theme_type_variation = "AccentButton"
	_copy_button = add_button("Save as a new part", false, "copy")

func new_part() -> void: _open("", PartFile.BASE)

func edit_part(path: String, step := SYMBOL) -> void:
	_open(path, load(path))
	%Steps.current_tab = step

func copy_part(path: String) -> void:
	_open("", load(path))
	%PartName.text = _free_name(%PartName.text)
	_update()

## A new part that starts from a library symbol.
func new_from_symbol(symbol: Dictionary, step := SYMBOL) -> void:
	new_part()
	use_symbol(symbol)
	%Canvas.fit()
	%Steps.current_tab = step

func _open(path: String, scene: PackedScene) -> void:
	_path = path
	%Footprints.remove_meta("open")
	title = "Edit part" if path else "New part"
	%Table.text = ""
	var part: CustomPart = scene.instantiate()
	if scene == PartFile.BASE:
		part.part_name = ""
		part.behaviour = CustomPart.OWN
		part.box = false
	var contents := PartFile.read(part)
	part.free()
	popup_centered_clamped(Vector2i(1360, 820), 0.95)
	_history.clear()
	_taken = {}
	_now = -1
	_part = null
	_art = contents[0].art.duplicate(true)
	_free = contents[0].free_layout
	_labels = contents[0].label_at.duplicate()
	_live = _art.map(func(s): return s.kind)
	%Canvas.selected = -1
	%Canvas.selected_pin = -1
	%Canvas.tool = "select"
	_on_tool_ended()
	%Steps.current_tab = SYMBOL
	_show_values(contents[0])
	_show_pins(contents[1])
	_copy_button.visible = path != ""
	_on_step_changed(SYMBOL)
	_on_shape_selected()
	%Canvas.fit()
	_saved = _everything()
	%PartName.grab_focus()

## "Resistor 2" when there already is a Resistor.
func _free_name(wanted: String) -> String:
	var out := wanted
	var n := 2
	while FileAccess.file_exists(PartFile.file_for(out)):
		out = "%s %d" % [wanted, n]
		n += 1
	return out

## Takes pins and drawing from a library symbol. A name or behavior that is already there stays.
func use_symbol(symbol: Dictionary) -> void:
	if %PartName.text.strip_edges() in ["", _taken.get("name")]: %PartName.text = _free_name(symbol.name) if _path == "" else symbol.name
	if %Description.text.strip_edges() in ["", _taken.get("description")]: %Description.text = symbol.description
	_taken = { "name": %PartName.text, "description": symbol.description }
	%Prefix.text = symbol.prefix
	if symbol.get("footprint"): %Footprint.text = symbol.footprint.get_slice(":", symbol.footprint.count(":"))
	if symbol.get("datasheet"): %Datasheet.text = symbol.datasheet
	if symbol.get("keywords"): %Keywords.text = symbol.keywords
	_art = symbol.art.duplicate(true)
	for s in _art: s.auto = true
	_free = not _art.is_empty()
	_labels = {}
	_live.clear()
	if symbol.get("model") and %Code.text.strip_edges() == "":
		%Behaviour.select(CustomPart.BEHAVIOURS.find(CustomPart.MODEL))
		_show_model(symbol.model)
	_show_pins(symbol.pins)
	# What it does comes along: a part without a model gets one.
	if %Code.text.strip_edges() or symbol.get("model"): return
	var chip := OwnBoard.behavior_for(symbol.name)
	if chip:
		%Behaviour.select(CustomPart.BEHAVIOURS.find(chip))
		return _update()
	PartCatalog.give_model(_part, ModelMaker.make(symbol))
	var v: Dictionary = PartFile.read(_part)[0]
	for key in ["behaviour", "program", "model", "model_map", "spice", "params", "screen_size"]: _taken[key] = v[key]
	_show_values(_values().merged(_taken.merged({ "part_name": %PartName.text }, true), true))
	_show_pins(PartFile.read(_part)[1])

# ---- Values ----
func _show_values(v: Dictionary) -> void:
	%PartName.text = v.part_name
	%Category.text = v.category
	%Prefix.text = v.prefix
	%Description.text = v.description
	%Footprint.text = v.footprint
	%Datasheet.text = v.datasheet
	%Keywords.text = v.keywords
	%Behaviour.select(CustomPart.BEHAVIOURS.find(v.behaviour))
	%BodyColor.color = v.body_color
	%HasBox.set_pressed_no_signal(v.box)
	%Width.set_value_no_signal(v.min_size.x)
	%Height.set_value_no_signal(v.min_size.y)
	%Controller.select(0 if v.controller == "SSD1306" else 1)
	%Voltage.set_value_no_signal(v.voltage)
	%Ohms.text = v.ohms
	_show_model(v.model)
	_params = v.params.duplicate()
	_map = v.model_map.duplicate()
	_spice = v.spice
	_showing = true
	%Code.text = v.program
	%Code.clear_undo_history()
	_showing = false
	_show_settings(v)

func _show_model(model: String) -> void:
	%Model.select(ModelLibrary.all().keys().find(model))

func _show_settings(v: Dictionary) -> void:
	%ScreenWidth.max_value = 40 if "LCD" in %Behaviour.text else 128
	%ScreenHeight.max_value = 4 if "LCD" in %Behaviour.text else 64
	if v.has("screen_size"):
		%ScreenWidth.set_value_no_signal(v.screen_size.x)
		%ScreenHeight.set_value_no_signal(v.screen_size.y)
	if v.has("address"): %Address.text = v.address
	if v.has("color"): %Color.color = v.color

func _values() -> Dictionary:
	return {
		"part_name": %PartName.text.strip_edges(), "category": %Category.text.strip_edges(), "prefix": %Prefix.text.strip_edges(),
		"description": %Description.text.strip_edges(), "behaviour": %Behaviour.text, "body_color": %BodyColor.color, "color": %Color.color,
		"screen_size": Vector2i(int(%ScreenWidth.value), int(%ScreenHeight.value)), "controller": %Controller.text,
		"address": %Address.text.strip_edges(), "voltage": %Voltage.value, "ohms": %Ohms.text.strip_edges(), "model": %Model.get_selected_metadata() if %Model.selected >= 0 and %Behaviour.text == CustomPart.MODEL else "", "params": _params, "model_map": _map, "spice": _spice,
		"box": %HasBox.button_pressed, "min_size": Vector2(%Width.value, %Height.value), "program": %Code.text, "art": _art, "free_layout": _free, "label_at": _labels.duplicate(),
		"footprint": %Footprint.text.strip_edges(), "datasheet": %Datasheet.text.strip_edges(), "keywords": %Keywords.text.strip_edges(),
	}

func _everything() -> String: return var_to_str([_values(), _pins()])

func _on_behaviour_chosen(_index: int) -> void:
	_map = []
	_show_settings(DEFAULTS.get(%Behaviour.text, {}))
	_update()

# ---- Pins ----
func _show_pins(pins: Array) -> void:
	for row in %Rows.get_children(): row.free()
	for pin in pins: _add_row().show_pin(pin)
	_update()

func _add_row() -> PinRow:
	var row: PinRow = ROW.instantiate()
	%Rows.add_child(row)
	row.changed.connect(_update)
	row.chosen.connect(_on_row_chosen.bind(row))
	return row

func _pins() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for row: PinRow in %Rows.get_children(): out.append(row.pin())
	return out

func _on_add_pin() -> void:
	var row := _add_row()
	row.start(%Rows.get_child_count())
	if _free:      # below the other pins
		var lowest := 0.0
		for pin in _pins(): lowest = maxf(lowest, pin.get("at", Vector2.ZERO).y)
		row.place = { "at": Vector2(-_part.part_size.x / 2 - 20, lowest + 20).snappedf(10), "length": 20.0, "hidden": false }
	_update()

## The pin tool: the pin points away from the middle of the drawing.
func _on_pin_placed(at: Vector2) -> void:
	_part.free_the_layout()
	_on_drawn()
	var row := _add_row()
	row.get_node("%Number").text = str(%Rows.get_child_count())
	var body := Rect2()
	for s in _art: body = PartArt.bounds(s) if body == Rect2() else body.merge(PartArt.bounds(s))
	var off := (at - body.get_center()) / (body.size / 2).max(Vector2.ONE)
	row.get_node("%Side").select((Pin.Side.LEFT if off.x < 0 else Pin.Side.RIGHT) if absf(off.x) >= absf(off.y) else Pin.Side.UP if off.y < 0 else Pin.Side.DOWN)
	row.place = { "at": at, "length": 20.0, "hidden": false }
	_update()
	%Canvas.selected_pin = %Rows.get_child_count() - 1
	%Canvas._type({ "pin": %Canvas.selected_pin }, Rect2(at, Vector2.ZERO), "")

func _on_pins_removed(indices: Array) -> void:
	%Canvas.select(-1)
	for row in indices.map(func(i): return %Rows.get_child(i)): row.free()
	_update()

func _on_pins_added(pins: Array) -> void:
	for pin in pins:
		var row := _add_row()
		row.show_pin(pin)
		row.get_node("%Number").text = str(%Rows.get_child_count())
	_update()

## The field of a pin in the list was clicked: show the pin.
func _on_row_chosen(row: PinRow) -> void:
	if %Canvas.selected_pin != row.get_index(): %Canvas.choose([], [row.get_index()])

func _on_paste_pins() -> void:
	var text := DisplayServer.clipboard_get()
	if PinTable.parse(text).size() > 1 and text.length() < 20000: %Table.text = text
	%PinWindow.popup_centered()
	%Table.grab_focus()

func _on_pins_pasted() -> void:
	if _art.is_empty() and not _free: %HasBox.set_pressed_no_signal(true)      # a list of pins is a chip
	_on_read_pins()

## The fields next to the drawing change the row of the pin.
func _on_pin_edited(field: String) -> void:
	if _showing or %Canvas.selected_pin < 0: return
	var row: PinRow = %Rows.get_child(%Canvas.selected_pin)
	match field:
		"PinNumber": row.get_node("%Number").text = %PinNumber.text
		"PinLabel": row.get_node("%PinName").text = %PinLabel.text
		"PinRole":
			row.get_node("%Role").select(%PinRole.selected)
			row._role_chosen = true
		"PinSide": row.get_node("%Side").select(%PinSide.selected)
		_:      # only a pin with a place of its own has these
			var length: float = %PinLength.value
			var hidden: bool = not %PinShown.button_pressed
			_part.free_the_layout()
			_on_drawn()
			row.place.length = length
			row.place.hidden = hidden
	_update()

func _on_read_pins() -> void:
	var pins := PinTable.parse(%Table.text)
	if pins.is_empty():
		%Problem.text = "No pins found. Write one pin per line, like: 1  GND  Ground"
		return
	if pins.any(func(p): return p.side < 0):
		pins = PinTable.arrange(pins, "Top" if SETTINGS.get(%Behaviour.text, []).has("screen") else "Left" if pins.size() <= 4 else "Both sides")
	_draw_automatically()
	_show_pins(pins)

func _on_file_chosen(path: String) -> void:
	%Table.text = FileAccess.get_file_as_string(path)
	_on_read_pins()

## The first entry is the button's caption.
func _on_arrange_chosen(index: int) -> void:
	if index > 0:
		_draw_automatically()
		_show_pins(PinTable.arrange(_pins(), %Arrange.get_item_text(index)))
	%Arrange.select(0)

## Back to a body that follows from the pin list. Shapes that were drawn by hand stay.
func _draw_automatically() -> void:
	if not _free: return
	_free = false
	_art = _art.filter(func(s): return not s.has("auto"))
	for row: PinRow in %Rows.get_children(): row.place = {}
	%Canvas.select(-1)

# ---- Steps ----
func _on_step_changed(step: int) -> void:
	%SymbolPage.visible = step == SYMBOL
	%Inspector.visible = step == SYMBOL
	%BehaviorPage.visible = step == BEHAVIOR
	%Columns.visible = step != FOOTPRINT
	%FootprintSide.visible = step == FOOTPRINT
	if step == FOOTPRINT: _open_footprint()
	%Ribbon.visible = step != BEHAVIOR
	%Pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL if step == BEHAVIOR else Control.SIZE_FILL      # the program needs the room
	%TryBench.visible = step == BEHAVIOR and %Behaviour.text == CustomPart.OWN
	%Canvas.running = step == BEHAVIOR
	if step == BEHAVIOR: %Canvas.select(-1)
	if _part: _update()

func _update() -> void:
	var own: bool = %Behaviour.text == CustomPart.OWN
	var used: Array = SETTINGS.get(%Behaviour.text, [])
	for setting in ["screen", "controller", "address", "color", "voltage", "ohms", "model", "program"]:
		for node in get_tree().get_nodes_in_group("setting_" + setting): node.visible = setting in used
	for node in get_tree().get_nodes_in_group("automatic_body"): node.visible = not _free
	for node in get_tree().get_nodes_in_group("body_box"): node.visible = not _free and %HasBox.button_pressed
	%ScreenLabel.text = "Columns, rows" if "LCD" in %Behaviour.text else "Pixels"
	%TryBench.visible = own and %Steps.current_tab == BEHAVIOR
	for s in _art: if s.has("title"): s.text = %PartName.text
	if own or OwnBoard.CHIPS.has(%Behaviour.text): _add_live_shapes()
	var first := _part == null
	if _part and _part.free_layout and not _free: %Canvas.select(-1)      # its box was only clicked
	_part = PartFile.build(_values(), _pins(), %Canvas/Holder)
	%Canvas.show_part(_part, _free and not first)
	_part.name = (_part.prefix if _part.prefix else "U") + "1"      # the old part had this name until now
	%BoardPins.visible = _part is OwnBoard
	if _part is OwnBoard: %BoardPins.text = "It is programmed like the Pico and the Arduino, in the code panel. Pins of the processor: %s. Reset: %s. The names of the pins decide which is which." % [", ".join(_part.gpio.keys()) if _part.gpio else "none", _part.reset_pin if _part.reset_pin else "none"]
	_list_pin_names()
	_remember()
	_check_program()
	%SpiceState.text = "Only loads its pins" if ModelMaker.is_basic(_spice) else "Has a model of its own" if _spice else "Follows from the behavior" if SpiceNetlist.knows(_part) else "None"
	_show_footprint()
	_show_pin()
	%Problem.text = _problem()
	get_ok_button().disabled = %Problem.text != ""
	_copy_button.disabled = get_ok_button().disabled
	if %Problem.text == "": %Problem.text = _advice()

## What is missing before the part can be saved, or "".
func _problem() -> String:
	if %PartName.text.strip_edges() == "": return "Give the part a name."
	if %Rows.get_child_count() == 0: return "Add pins, paste them from the datasheet, or start from a symbol of the library."
	var has := _pins().map(func(p): return p.role)
	var missing: Array = CustomPart.NEEDS.get(%Behaviour.text, []).filter(func(r): return r not in has)
	if _part is OwnBoard and _part.gpio.is_empty(): return "Name the pins of the processor as it does: %s." % ("GP0, GP1, GP26" if _part.chip == "rp2040" else "D0 to D13 and A0 to A7, or PD0, PB0, PC0")
	if missing: return "%s: choose which pin is %s." % [%Behaviour.text, ", ".join(missing)]
	if %Behaviour.text == CustomPart.MODEL:
		if %Model.selected < 0: return "Choose the model that simulates this part."
		if _part.model_pins().is_empty():
			return "The pins do not fit the model. It needs: " + ", ".join(ModelLibrary.pin_list(%Model.get_selected_metadata()))
	if _path == "" and FileAccess.file_exists(_file()): return "There already is a part called %s." % %PartName.text
	return ""

## What may be a mistake, but can be saved.
func _advice() -> String:
	var numbers := {}
	for pin in _pins():
		if pin.number and numbers.has(pin.number): return "Two pins have the number %s." % pin.number
		numbers[pin.number] = true
	for pin: Pin in _part.pins.values(): if pin.position != pin.position.snappedf(10): return "Pin %s is not on the grid. Wires cannot reach it well." % pin.name
	if %Look.footprint:
		var pads := {}
		for pad in %Look.footprint.pads: pads[str(pad.number)] = true
		var missing := numbers.keys().filter(func(n): return n and not pads.has(n) and "," not in n)
		if missing: return "The footprint has no pad for pin %s." % ", ".join(missing.slice(0, 6))
	elif %Footprint.text: return "%s is not in the library of footprints." % %Footprint.text
	return ""

func use_footprint(title: String) -> void:
	%Footprint.text = title
	_update()
	if %FootprintSide.visible: _open_footprint()

# ---- The page with the footprint ----
## Opens what the part has, or an empty one with as many pads as it has pins.
func _open_footprint() -> void:
	if not _part: return
	var title: String = %Look.get_meta("shown", "")
	if %Footprints.get_meta("open", "") == title and title: return
	%Footprints.set_meta("open", title)
	if not %Footprints.get_node("%Editor").canvas.edited.is_connected(_check_pads): %Footprints.get_node("%Editor").canvas.edited.connect(_check_pads)
	if title and %Footprint.text.strip_edges(): %Footprints.edit(Footprints.make(title))
	else: _on_new_footprint()
	%Footprints.set_pins(_part.pins.size())
	_check_pads()

func _on_new_footprint() -> void:
	var f := FootprintFile.empty()
	f.name = %PartName.text.strip_edges().validate_filename()
	%Footprints.set_meta("open", "")
	%Footprints.open(f)
	%Footprints.set_pins(_part.pins.size())

func _on_footprint_saved(title: String) -> void:
	%Footprints.set_meta("open", title)
	%Look.set_meta("shown", "")
	use_footprint(title)
	footprint_saved.emit(title)

## Pins of the part without a pad, and the other way round.
func _check_pads() -> void:
	if not _part or not %FootprintSide.visible: return
	var pads := {}
	for p in %Footprints.get_node("%Editor").canvas.board.pads: if str(p.number): pads[str(p.number)] = true
	var pins := {}
	for pin: Pin in _part.pins.values(): for n in pin.number.split(",", false): pins[n.strip_edges()] = true
	var without: Array = pins.keys().filter(func(n): return not pads.has(n))
	var more: Array = pads.keys().filter(func(n): return not pins.has(n))
	%PadCheck.text = "✓ Every pin has its pad" if without.is_empty() and more.is_empty() else ("Pins without a pad: %s.  " % ", ".join(without.slice(0, 12)) if without else "") + ("Pads without a pin: %s." % ", ".join(more.slice(0, 12)) if more else "")
	%PadCheck.add_theme_color_override("font_color", Color("007000") if without.is_empty() and more.is_empty() else Color("8a5a00"))

func _show_footprint() -> void:
	var wanted := Footprints.for_kicad(%Footprint.text.strip_edges(), _part.pins.size()) if %Footprint.text else Footprints.choices("", _part.pins.size())[0] if _part.pins else ""
	if %Look.get_meta("shown", "") != wanted: %Look.show_named(wanted)
	%Look.set_meta("shown", wanted)
	%Look.visible = wanted != ""
	%Look.tooltip_text = wanted
	%Footprint.placeholder_text = wanted if wanted else "The usual one"

# ---- Drawing ----
## A screen, shaft, lamp or readout appears as soon as the program uses it.
func _add_live_shapes() -> void:
	var wanted := CustomPart.shapes_of(%Code.text) if %Behaviour.text == CustomPart.OWN else ["lamp"]
	_art = _art.filter(func(s): return not s.has("own") or s.kind in wanted)
	_live = _live.filter(func(k): return k in wanted or _art.any(func(s): return s.kind == k))
	for kind in wanted:
		if kind in _live: continue
		_live.append(kind)
		if _art.any(func(s): return s.kind == kind): continue
		var shape := PartArt.make(kind, Rect2(), Color("5fd3ff") if kind == "readout" else Palette.STROKE)
		shape.own = true      # until it is moved by hand
		_art.append(shape)
	var own := _art.filter(func(s): return s.has("own"))
	var height := 0.0
	for s in own:
		s.rect.size = _live_size(s.kind)
		height += s.rect.size.y + 8
	var y := -(height - 8) / 2
	for s in own:
		s.rect.position = Vector2(-s.rect.size.x / 2, y)
		y += s.rect.size.y + 8

func _live_size(kind: String) -> Vector2:
	if kind != "screen": return PartCanvas.START_SIZES[kind]
	var pixels := Vector2(CustomPart.screen_of(%Code.text)).max(Vector2.ONE)
	return pixels * clampf(160 / maxf(pixels.x, pixels.y), 0.5, 8)

func _on_drawn() -> void:
	if %Canvas.selected >= 0: %Canvas.shape().erase("own")
	_art = _part.art
	_free = _part.free_layout
	_labels = _part.label_at
	var pins := _part.pins.values()
	if _free: for i in pins.size():
		%Rows.get_child(i).get_node("%Side").select(pins[i].side)
		%Rows.get_child(i).place = { "at": pins[i].position, "length": pins[i].length, "hidden": %Rows.get_child(i).place.get("hidden", false) }
	_update()

func _on_tool_ended() -> void: %Ribbon.tool = "Select"

## The tools have the names of the shapes they draw.
func _on_ribbon(button: String) -> void:
	if button == "Delete": %Canvas.delete_selected()
	if not %Tools.get_node(button).toggle_mode: return
	%Canvas.tool = button.to_lower()
	%Ribbon.tool = button

func _on_prefix_typed(text: String) -> void:
	%Prefix.text = text.strip_edges().rstrip("0123456789?")
	_update()

func _on_pin_typed(index: int, text: String) -> void:
	var row: PinRow = %Rows.get_child(index)
	row.get_node("%PinName").text = text
	row._on_renamed(text)

func _on_shape_selected() -> void:
	var s: Dictionary = %Canvas.shape() if _part else {}
	var several: int = %Canvas.group_shapes.size() + %Canvas.group_pins.size()
	%ShapeSettings.visible = not s.is_empty()
	%GroupSettings.visible = several > 0
	%GroupTitle.text = "%d things" % several
	%Change.visible = %Canvas.targets() != [[], []]
	_show_pin()
	if s.is_empty(): return
	%ShapeTitle.text = s.kind.capitalize()
	for node in get_tree().get_nodes_in_group("shape_text"): node.visible = s.kind in ["text", "button", "box"]
	for node in get_tree().get_nodes_in_group("shape_line"): node.visible = s.kind in ["box", "circle", "line"]
	%ShapeTextLabel.text = "Presses input" if s.kind == "button" else "Text"
	if %ShapeText.text != s.text: %ShapeText.text = s.text
	%ShapeColor.color = s.color
	%ShapeFill.color = s.fill
	%ShapeWidth.set_value_no_signal(s.width)

func _show_pin() -> void:
	var index: int = %Canvas.selected_pin
	%PinSettings.visible = index >= 0
	%PartSettings.visible = %Canvas.targets() == [[], []]
	for row: PinRow in %Rows.get_children(): row.marked = row.get_index() == index or row.get_index() in %Canvas.group_pins
	if index < 0 or index >= %Rows.get_child_count(): return
	var row: PinRow = %Rows.get_child(index)
	%Scroll.ensure_control_visible(row)
	var pin := row.pin()
	_showing = true
	for pair in [[%PinNumber, pin.number], [%PinLabel, pin.name]]: if pair[0].text != pair[1]: pair[0].text = pair[1]
	%PinRole.select(maxi(0, CustomPart.ROLES.find(pin.role)))
	%PinSide.select(pin.side)
	%PinLength.set_value_no_signal(pin.get("length", 20))
	%PinShown.set_pressed_no_signal(not pin.get("hidden", false))
	_showing = false

func _on_shape_edited() -> void:
	var s: Dictionary = %Canvas.shape()
	if s.is_empty(): return
	if s.text != %ShapeText.text: s.erase("title")
	s.text = %ShapeText.text
	s.color = %ShapeColor.color
	s.fill = %ShapeFill.color
	s.width = %ShapeWidth.value
	_on_drawn()

func _move_shape(to_front: bool) -> void:
	var s: Dictionary = %Canvas.shape()
	_art.erase(s)
	_art.insert(_art.size() if to_front else 0, s)
	%Canvas.select(_art.find(s))
	_update()

func _remember() -> void:
	var state := var_to_str([_art, _free, _pins(), _labels])
	if _now >= 0 and _history[_now] == state: return
	_history.resize(_now + 1)
	_history.append(state)
	_now += 1

func undo() -> void: _go_to(_now - 1)
func redo() -> void: _go_to(_now + 1)

func _go_to(step: int) -> void:
	if step < 0 or step >= _history.size(): return
	_now = step
	var state: Array = str_to_var(_history[step])
	_art = state[0]
	_free = state[1]
	_labels = state[3]
	%Canvas.select(-1)
	_show_pins(state[2])

# ---- Behavior ----
func _on_code_changed() -> void: if not _showing: _update()

func _check_program() -> void:
	for i in %Code.get_line_count(): %Code.set_line_background_color(i, Color.TRANSPARENT)
	%TryBench.show_part(_part)
	%CodeProblem.text = ""
	if not _part.is_programmed(): return
	var error: String = %TryBench.check(_part)
	%CodeProblem.text = error if error else "✓ No mistakes"
	%CodeProblem.add_theme_color_override("font_color", Color("c00000") if error else Color("007000"))
	var line := error.get_slice(":", 0).trim_prefix("line ").to_int() - 1 if error.begins_with("line ") else -1
	if line >= 0 and line < %Code.get_line_count(): %Code.set_line_background_color(line, Color(1, 0.3, 0.3, 0.16))

func _list_pin_names() -> void:
	var menu: PopupMenu = %InsertPin.get_popup()
	menu.clear()
	for n in _part.pin_names(): menu.add_item(n)

func _on_insert_pin(index: int) -> void:
	%Code.insert_text_at_caret(BehaviourExamples.written(_part.pin_names()[index], _part.pin_names()))
	%Code.grab_focus()

## The first entry is the button's caption. Ctrl+Z in the program brings the old one back.
## The same window as for a part on the sheet.
func _on_spice() -> void:
	%SpiceEditor.open("SPICE model of " + (%PartName.text if %PartName.text else "the new part"), _part, [_part], func(new: Dictionary):
		_spice = new.spice
		_update(), false)

func _on_example_chosen(index: int) -> void:
	%Examples.select(0)
	if index == 0: return
	_use_example(BehaviourExamples.LIST[index - 1])

func _use_example(example: Dictionary) -> void:
	%Behaviour.select(CustomPart.BEHAVIOURS.find(CustomPart.OWN))
	%Steps.current_tab = BEHAVIOR
	if %Rows.get_child_count() == 0: _show_pins(BehaviourExamples.pins_of(example))
	%Code.select_all()
	%Code.insert_text_at_caret(BehaviourExamples.program_for(example, _part.pin_names()))
	%Code.grab_focus()

# ---- Saving ----
func _file() -> String:
	return _path if _path else PartFile.file_for(%PartName.text)

func _on_save() -> void:
	if %FootprintSide.visible and %Footprints.is_changed() and %Footprints.save() == "":      # stays open, the page says why
		show.call_deferred()
		return
	var path := _file()
	var is_new := _path == ""
	var failed := PartFile.write(_part, path)
	if failed: OS.alert("Could not save %s: %s" % [path, error_string(failed)])
	else: part_saved.emit(path, is_new)

func _on_copy(_action: StringName) -> void:
	_path = ""
	if FileAccess.file_exists(_file()): %PartName.text = _free_name(%PartName.text)
	_update()
	_on_save()
	hide()

func _on_window_input(event: InputEvent) -> void:
	if %FootprintSide.visible and event.is_action_pressed("ui_undo"): %Footprints.undo()
	elif %FootprintSide.visible and event.is_action_pressed("ui_redo"): %Footprints.redo()
	if event is InputEventKey and event.pressed and event.ctrl_pressed and event.keycode == KEY_S and not get_ok_button().disabled: get_ok_button().pressed.emit()

## Cancel and the close button ask first when something would be lost.
func _on_canceled() -> void:
	if _everything() == _saved and not (%Footprints.has_meta("open") and %Footprints.is_changed()): return
	await get_tree().process_frame
	show()
	%Discard.popup_centered()

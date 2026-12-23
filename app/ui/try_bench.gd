class_name TryBench
extends VBoxContainer
## Runs the part that is being edited on its own. Clicking a pin puts a level on it.

const LEVELS := ["open", "0 V", "3.3 V", "5 V", "2 Hz"]

var part: CustomPart
var emu := EmuClient.new()
var _levels := {}            # pin name -> index in LEVELS
var _chosen := {}            # input values set here
var _inputs := ""            # the inputs that have a slider now
var _pin_names := PackedStringArray()

func _exit_tree() -> void: emu.shutdown()

func show_part(new_part: CustomPart) -> void:
	part = new_part
	part.inputs = _chosen.duplicate()
	_list_pins()
	_list_inputs()

## "" if the program can be used, or "line 3: ...".
func check(with: CustomPart) -> String:
	if not emu.is_open and not emu.open_firmware(""): return emu.last_error
	return emu.check_behaviour(with.pin_names(), with.program)

func restart() -> void: emu.reset()

func _list_pins() -> void:
	var names := part.pin_names()
	if names == _pin_names: return
	_pin_names = names
	%Pins.clear()
	var root: TreeItem = %Pins.create_item()
	for i in names.size():
		var item: TreeItem = %Pins.create_item(root)
		var role: String = part.roles.get(part.pins.keys()[i], "")
		if not _levels.has(names[i]): _levels[names[i]] = 1 if role == "Ground" else 2 if role == "Supply" else 0
		item.set_text(0, names[i])
		item.set_text(1, LEVELS[_levels[names[i]]])
		item.set_tooltip_text(1, "Click to change what is connected to this pin")

func _list_inputs() -> void:
	var wanted := str(part.program_inputs())
	if wanted == _inputs: return
	_inputs = wanted
	for c in %Inputs.get_children(): c.queue_free()
	for field in part.fields():
		if not field.has("label"): continue
		var label := Label.new()
		label.text = field.label
		label.theme_type_variation = "MutedLabel"
		%Inputs.add_child(label)
		# The part is built again after every edit, so this looks it up.
		var editor := FieldEditor.make(self, field, func(v): set(field.name, v))
		editor.size_flags_horizontal = SIZE_EXPAND_FILL
		%Inputs.add_child(editor)

func _get(property: StringName) -> Variant:
	return part.get(property) if property.begins_with("in_") and is_instance_valid(part) else null

func _set(property: StringName, value: Variant) -> bool:
	if not property.begins_with("in_"): return false
	_chosen[property.trim_prefix("in_")] = value
	if is_instance_valid(part): part.set(property, value)
	return true

func _on_pin_clicked(_at: Vector2, button: int) -> void:
	var item: TreeItem = %Pins.get_selected()
	if not item or button != MOUSE_BUTTON_LEFT: return
	var pin := item.get_text(0)
	_levels[pin] = (_levels[pin] + 1) % LEVELS.size()
	item.set_text(1, LEVELS[_levels[pin]])
	item.deselect(0)
	item.deselect(1)

func _volts(pin: String) -> float:
	return [NAN, 0.0, 3.3, 5.0, 3.3 if Time.get_ticks_msec() % 500 < 250 else 0.0][_levels[pin]]

func _process(delta: float) -> void:
	if not is_visible_in_tree() or not is_instance_valid(part) or not emu.is_open: return
	if not part.is_programmed():
		emu.set_devices("")
		return
	var wires := PackedStringArray()
	var nets := PackedStringArray()
	for i in _pin_names.size():
		var v := _volts(_pin_names[i])
		wires.append("%d:-1" % i)
		nets.append("%d:%s" % [i, "-" if is_nan(v) else "%.2f" % v])
	emu.set_devices("part 3.3 %s U1 %s" % [",".join(wires), part.encoded()])
	emu.set_nets(" ".join(nets))
	var values := part.input_values()
	for n in values: emu.set_input(0, n, values[n])
	emu.start_run(minf(delta, 0.05) * 1e6)
	emu.finish_run()
	part.show_state(emu.read_parts().get("0", {}))
	if part.has_screen(): part.show_frame(emu.read_frame(0))
	%Error.text = part.state.get("error", "")
	%Error.visible = %Error.text != ""
	var items: Array = %Pins.get_root().get_children() if %Pins.get_root() else []
	for i in items.size():
		var drives = part.state.get("pins", {}).get(str(i))
		var outside := _volts(_pin_names[i])
		var now: float = drives if drives != null else outside if not is_nan(outside) else part.state.get("pulls", {}).get(str(i), NAN)
		items[i].set_text(2, "—" if is_nan(now) else "%.2f V" % now)
		items[i].set_custom_color(2, Palette.net(now, false))

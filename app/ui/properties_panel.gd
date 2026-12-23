extends PanelContainer
## Edits the @export properties of the selected part and shows its pin voltages.

signal part_changed
signal reference_typed(names: Dictionary)      ## old reference -> new one

## A part, or a bus.
var part: Node2D

func show_items(items: Array) -> void:
	part = items[0] if items.size() == 1 and items[0].has_method("fields") else null
	%Title.text = "Nothing selected" if items.is_empty() else "Wire" if items.size() == 1 else "%d items" % items.size()
	%Description.text = "" if items else "Click a part or a wire on the sheet."
	if part:
		%Title.text = "%s   %s" % [part.name, part.part_name] if part is PartNode else part.part_name
		%Description.text = part.description
	for c in %Fields.get_children(): c.queue_free()
	%Pins.clear()
	%Pins.visible = part is PartNode
	if not part: return
	if part is PartNode and CircuitSync.is_real(part): _add_reference()
	for field in part.fields(): _add_field(field)
	if not part is PartNode: return
	var root: TreeItem = %Pins.create_item()
	for pin: Pin in part.pins.values(): %Pins.create_item(root).set_metadata(0, pin)
	_update_pins()

func _add_reference() -> void:
	var label := Label.new()
	label.text = "Reference"
	label.theme_type_variation = "MutedLabel"
	%Fields.add_child(label)
	var ref: String = part.package_ref()
	var line := LineEdit.new()
	line.text = ref
	line.size_flags_horizontal = SIZE_EXPAND_FILL
	line.text_submitted.connect(func(text): reference_typed.emit({ ref: text.strip_edges() }))
	%Fields.add_child(line)

func _add_field(field: Dictionary) -> void:
	var label := Label.new()
	label.text = field.get("label", field.name.capitalize())
	label.theme_type_variation = "MutedLabel"
	%Fields.add_child(label)
	field.was = part.get(field.name)
	var editor := FieldEditor.make(part, field, _set_field.bind(field))
	editor.size_flags_horizontal = SIZE_EXPAND_FILL
	%Fields.add_child(editor)

func _set_field(value: Variant, field: Dictionary) -> void:
	if not is_instance_valid(part) or field.was == value: return
	field.was = value
	part.set(field.name, value)
	part.refresh()
	part_changed.emit()

## Called by the Timer in the scene.
func _update_pins() -> void:
	if not is_instance_valid(part) or not part is PartNode: return
	for item in %Pins.get_root().get_children():
		if not is_instance_valid(item.get_metadata(0)): continue      # a sheet symbol got other pins
		var pin: Pin = item.get_metadata(0)
		item.set_text(0, pin.label if pin.label else String(pin.name))
		var sheet := part.get_parent().get_parent() as Sheet
		if sheet and sheet.schematic:
			item.set_text(1, sheet.net_title(pin.net))
			continue
		item.set_text(1, "SHORT" if pin.shorted else "—" if is_nan(pin.volts) else "%.2f V" % pin.volts)
		item.set_custom_color(1, Palette.net(pin.volts, pin.shorted))

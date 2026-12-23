class_name FieldEditor
## Makes the control that edits one property: a switch, a slider, a list, a color or a text field.

## `done` is called with the value when the user is finished. A slider also sets the property while it moves.
static func make(object: Object, field: Dictionary, done: Callable) -> Control:
	var value = object.get(field.name)
	if field.type == TYPE_BOOL: return _switch(value, done)
	if field.type == TYPE_COLOR:
		var picker := ColorPickerButton.new()
		picker.color = value
		picker.edit_alpha = false
		picker.custom_minimum_size.y = 28
		picker.popup_closed.connect(func(): done.call(picker.color))
		return picker
	if field.hint == PROPERTY_HINT_ENUM:
		var list := OptionButton.new()
		var choices: PackedStringArray = field.hint_string.split(",")
		for c in choices: list.add_item(c)
		list.select(choices.find(str(value)))
		list.item_selected.connect(func(i): done.call(choices[i]))
		return list
	if field.hint == PROPERTY_HINT_RANGE: return _slider(object, field, value, done)
	if field.hint == PROPERTY_HINT_MULTILINE_TEXT:
		var area := TextEdit.new()
		area.text = str(value)
		area.custom_minimum_size.y = 90
		area.focus_exited.connect(func(): done.call(area.text))
		return area
	var line := LineEdit.new()
	line.text = str(value)
	line.text_submitted.connect(func(text): done.call(type_convert(text, field.type)))
	line.focus_exited.connect(func(): done.call(type_convert(line.text, field.type)))
	return line

static func _switch(on: bool, done: Callable) -> CheckButton:
	var button := CheckButton.new()
	button.button_pressed = on
	button.toggled.connect(done)
	return button

static func _slider(object: Object, field: Dictionary, value: float, done: Callable) -> Control:
	var limits: PackedStringArray = field.hint_string.split(",")
	if field.hint_string == "0.0,1.0,1": return _switch(value > 0, func(on): done.call(float(on)))
	var row := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = limits[0].to_float()
	slider.max_value = limits[1].to_float()
	slider.step = limits[2].to_float()
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var number := LineEdit.new()
	number.text = String.num(value, 2)
	number.custom_minimum_size.x = 62
	slider.value_changed.connect(func(v):
		object.set(field.name, v)
		number.text = String.num(v, 2))
	slider.drag_ended.connect(func(_changed): done.call(slider.value))
	number.text_submitted.connect(func(text):
		slider.value = text.to_float()
		done.call(slider.value))
	row.add_child(slider)
	row.add_child(number)
	return row

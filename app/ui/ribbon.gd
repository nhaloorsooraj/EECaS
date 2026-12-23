class_name Ribbon
extends PanelContainer
## The column of icons next to a drawing. What a button opens lies over the drawing until it is used or
## something else is clicked. Buttons that can stay pressed are tools, and `tool` names the one in use.

signal used(button: String)                    ## by the name of its node
signal chosen(button: String, index: int)

const FLYOUT := preload("res://ui/flyout.tscn")

## Says which choice of a button is in use: name -> index, or -1.
var current := func(_button: String) -> int: return -1
var tool := "Select":
	set(v):
		tool = v
		for b in buttons(): if b.toggle_mode: b.set_pressed_no_signal(String(b.name) == v)
		if opened and opened.toggle_mode and String(opened.name) != v: close()
var opened: RibbonButton
var choices: Control

func _ready() -> void:
	choices = FLYOUT.instantiate()
	add_child(choices)
	for b in buttons(): b.pressed.connect(_on_pressed.bind(b))
	hidden.connect(close)
	tool = tool

func buttons() -> Array: return find_children("*", "Button", true, false).filter(func(b): return b is RibbonButton)

func _on_pressed(button: RibbonButton) -> void:
	var again := opened == button
	close()
	used.emit(String(button.name))
	tool = tool      # a click on the tool in use does not end it
	if button.opens() and not again: open(button)

func open(button: RibbonButton) -> void:
	close()
	opened = button
	var panel := button.panel if button.panel else choices
	if not button.panel: _list(button)
	panel.reset_size()
	if button.panel: panel.size.y = size.y - 8
	panel.global_position = global_position + Vector2(-panel.size.x - 4, clampf(button.global_position.y - global_position.y, 4, maxf(4, size.y - panel.size.y - 4)))
	panel.show()

func close() -> void:
	if not opened: return
	(opened.panel if opened.panel else choices).hide()
	opened = null

func _list(button: RibbonButton) -> void:
	choices.get_node("%Title").text = button.title
	var list: Node = choices.get_node("%Choices")
	for old in list.get_children(): old.free()
	for i in button.choices.size():
		var choice := Button.new()
		choice.text = button.choices[i]
		choice.alignment = HORIZONTAL_ALIGNMENT_LEFT
		choice.focus_mode = FOCUS_NONE
		choice.theme_type_variation = "ToolButton"
		choice.toggle_mode = true
		choice.button_pressed = i == current.call(String(button.name))
		choice.pressed.connect(_on_chosen.bind(String(button.name), i))
		list.add_child(choice)

func _on_chosen(button: String, index: int) -> void:
	close()
	chosen.emit(button, index)

func _input(event: InputEvent) -> void:
	if not opened: return
	if event.is_action_pressed("ui_cancel"): return close()
	if not event is InputEventMouseButton or not event.pressed: return
	var panel := opened.panel if opened.panel else choices
	if not panel.get_global_rect().has_point(event.position) and not get_global_rect().has_point(event.position): close()

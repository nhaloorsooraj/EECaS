class_name PinRow
extends HBoxContainer
## One pin in the part editor.

signal changed
signal chosen

var place := {}                 ## where the pin is in a free layout: { at, length, hidden }
var _role_chosen := false      # chosen by hand: typing a name no longer changes it

func _ready() -> void:
	if %Role.item_count == 0: for role in CustomPart.ROLES: %Role.add_item(role)

## A new, empty row.
func start(number: int) -> void:
	%Number.text = str(number)
	%PinName.grab_focus()

## A pin is { number, name, side, role }.
func show_pin(pin: Dictionary) -> void:
	%Number.text = pin.number
	%PinName.text = pin.name
	%Side.select(pin.side)
	%Role.select(maxi(0, CustomPart.ROLES.find(pin.role)))
	place = { "at": pin.at, "length": pin.length, "hidden": pin.get("hidden", false) } if pin.has("at") else {}
	_role_chosen = true

func pin() -> Dictionary:
	var out := { "number": %Number.text.strip_edges(), "name": %PinName.text.strip_edges(), "side": %Side.selected, "role": CustomPart.ROLES[maxi(0, %Role.selected)] }
	out.merge(place)
	return out

func _on_edited() -> void: changed.emit()

func _on_renamed(text: String) -> void:
	if not _role_chosen: %Role.select(CustomPart.ROLES.find(PinTable.guess_role(text)))
	changed.emit()

func _on_role_chosen() -> void:
	_role_chosen = true
	changed.emit()

var marked := false:
	set(v):
		if v == marked: return
		marked = v
		queue_redraw()

func _draw() -> void: if marked: draw_rect(Rect2(Vector2(-2, -2), size + Vector2(4, 4)), Color(0, 0.404, 0.753, 0.25))

func _get_drag_data(_at: Vector2) -> Variant: return self
func _can_drop_data(_at: Vector2, data: Variant) -> bool: return data is PinRow and data.get_parent() == get_parent()
func _drop_data(_at: Vector2, data: Variant) -> void:
	get_parent().move_child(data, get_index())
	changed.emit()

func _on_remove() -> void:
	get_parent().remove_child(self)
	changed.emit()
	queue_free()

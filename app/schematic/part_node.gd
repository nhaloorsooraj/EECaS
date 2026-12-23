@tool
class_name PartNode
extends Node2D
## Base of every symbol. Make a part with "New Inherited Scene" from part_base.tscn,
## draw it under Symbol, add Pin nodes under Pins, and extend this script for its behaviour.
## Every @export of the extending script becomes a field in the workbench's Properties panel.

@export var part_name := "Component"
@export var category := "Other"
@export_multiline var description := ""
## Letter of the reference: R gives R1, R2, ...
@export var prefix := "U"
## The body is dark, so the pin names inside it are white.
@export var dark_body := false
## Clickable size, centred on the origin.
@export var part_size := Vector2(60, 60)

## Scene that stands for this part in the schematic, if that should look different.
@export_file("*.tscn") var symbol := "":      # it is loaded, and may come from another's file
	set(v): symbol = v if DrawingGuard.is_own(v, "tscn") else ""
## For such a symbol: the component it stands for.
@export_file("*.tscn") var stands_for := "":
	set(v): stands_for = v if DrawingGuard.is_own(v, "tscn") else ""

var pins := {}
var selected := false: set = _set_selected
var _field_home := {}
var _last_orientation := Transform2D.IDENTITY
static var _own := {}         ## names of the properties that every part has

# ---- Behaviour: override what the part needs ----
func connects() -> Array: return []          ## Pins joined inside the part: [["1", "2"]]
func sources() -> Dictionary: return {}      ## Voltages the part drives: {"OUT": 3.3}
func weak() -> Dictionary: return {}         ## Same, but only if nothing else drives the net (pull-ups)
func resistors() -> Array: return []         ## Resistances between pins: [["1", "2", 220.0]]
## The part in the IC engine, if it is wired to a chip there: ["LED", "drop=2", ["A", "K"]]. A pin that is not connected is "".
## A chip whose units are several parts gives the pins themselves, see pin_of().
func engine_model() -> Array: return []
func pin_of(which: Variant) -> Pin: return which if which is Pin else pins.get(which) if which else null
func net_name() -> String: return ""         ## Pins of all parts with the same net name are joined
## The same for one pin, for parts whose pins are on nets of different names.
func pin_net(_pin: Pin) -> String: return net_name()
## It only exists on paper, such as a label or a power symbol: it is not bought and not on the board.
func is_drawn_only() -> bool: return net_name() != ""
## The part as it is bought. In KiCad's drawings several symbols can be one package: U1A and U1B are U1.
func package_ref() -> String: return String(name)
func package() -> String: return component()
## Another one like this, for the other drawing.
func make_twin() -> PartNode: return load(component()).instantiate()
func update_part(_dt: float) -> void: pass   ## Runs every simulation step; read pins with volts("A")
func refresh_visual() -> void: pass          ## Runs when a property changed
## Texts there are light.
func is_dark_at(_at: Vector2) -> bool: return dark_body
func value_text() -> String: return part_name
func component() -> String: return stands_for if stands_for else scene_file_path
func placed() -> void: pass                  ## Runs once, when the part is new on a sheet
func on_click() -> void: pass
func on_press() -> void: pass
func on_release() -> void: pass

## Pins that the emulator drives by itself, at its own speed. The rest of their net comes from the sheet.
func live_pins() -> Array: return []
## Resistance behind the voltages of weak().
func pull_ohms() -> float: return 4700.0

## Voltage on a pin; NAN while nothing drives it.
func volts(pin: String) -> float:
	return pins[pin].volts

# ---- Used by the sheet and the canvas ----
func _ready() -> void:
	for p in $Pins.get_children():
		if p is Pin: pins[String(p.name)] = p
	find_fields()
	if not Engine.is_editor_hint():
		for c in find_children("*", "Control", true, false): c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	renamed.connect(refresh)
	set_notify_local_transform(true)
	refresh()

## Remembers where the reference and value were placed around the body.
func find_fields() -> void:
	for field: Label in [$Reference, $Value]:
		var centre := field.position + field.size / 2
		var axis := Vector2(signf(centre.x), 0) if absf(centre.x) > absf(centre.y) else Vector2(0, signf(centre.y))
		var along := centre.dot(axis)
		_field_home[field] = { "axis": axis, "gap": along - axis.abs().dot(field.size / 2), "rest": centre - axis * along }

func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and not orientation().is_equal_approx(_last_orientation):
		_layout()

func refresh() -> void:
	refresh_visual()
	if Engine.is_editor_hint() and get_tree().edited_scene_root == self: return
	$Reference.text = name
	$Value.text = value_text()
	_layout()

func orientation() -> Transform2D:
	return Transform2D(transform.x.normalized(), transform.y.normalized(), Vector2.ZERO)

func bounds() -> Rect2:
	return transform * local_area()

func local_area() -> Rect2: return Rect2(-part_size / 2, part_size)

## The part's own @export properties, as Godot property dictionaries.
func fields() -> Array[Dictionary]:
	if _own.is_empty(): for p in (PartNode as Script).get_script_property_list(): _own[p.name] = true
	return get_property_list().filter(func(p):
		return p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and p.usage & PROPERTY_USAGE_EDITOR and not _own.has(p.name))

func field_values() -> Array:
	return fields().map(func(p): return get(p.name))

func _set_selected(on: bool) -> void:
	selected = on
	$Selection.visible = on
	$Selection.position = local_area().position - Vector2(4, 4)
	$Selection.size = local_area().size + Vector2(8, 8)

## Keeps the reference and value upright and clear of the body, whatever the part's orientation.
func _layout() -> void:
	_last_orientation = orientation()
	var inverse := _last_orientation.affine_inverse()
	for field: Label in _field_home:
		var home: Dictionary = _field_home[field]
		var dir := _last_orientation.basis_xform(home.axis)
		field.reset_size()
		var half := field.size / 2
		var centre: Vector2 = dir * (home.gap + dir.abs().dot(half)) + _last_orientation.basis_xform(home.rest)
		field.pivot_offset = half
		field.rotation = inverse.get_rotation()
		field.scale = inverse.get_scale()
		field.position = inverse.basis_xform(centre) - half
	for p: Pin in pins.values(): p.queue_redraw()

## Saved circuits keep only what differs per part, so later edits to a symbol reach old circuits.
func _validate_property(property: Dictionary) -> void:
	if not Engine.is_editor_hint() and property.name in ["part_name", "category", "description", "prefix", "dark_body", "part_size", "symbol", "stands_for"]:
		property.usage &= ~PROPERTY_USAGE_STORAGE

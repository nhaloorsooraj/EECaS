@tool
class_name Bus
extends Wire
## A thick line that stands for many wires, as in KiCad. It joins nothing by itself: the wires that end on it carry net
## labels, and equal labels are one net.

## What the bus holds: D[0..7], or names with spaces between them.
@export var members := "D[0..7]":
	set(v):
		members = v
		if is_node_ready(): _place_name()

# As for a part, so that Properties can edit it.
static var _range := RegEx.create_from_string("^(.*)\\[(\\d+)\\.\\.(\\d+)\\](.*)$")
static var _group := RegEx.create_from_string("^((?:[^{}]|[_^~]\\{[^}]*\\})*)(?<![_^~])\\{(.*)\\}$")      # not the marks for a bar or small letters

var part_name := "Bus"
var description := "Wires that end on the bus take the next free name from it."
var pins := {}

func _ready() -> void: _place_name()

func fields() -> Array: return [{ "name": "members", "label": "Wires, such as D[0..7] or SDA SCL", "type": TYPE_STRING, "hint": PROPERTY_HINT_NONE, "hint_string": "" }]
func refresh() -> void: _place_name()

## D[0..2] SCK becomes D0, D1, D2, SCK.
func names() -> PackedStringArray:
	return expand(members)

static func expand(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	for word in text.replace(",", " ").split(" ", false):
		var range_in := _range.search(word)
		if not range_in:
			out.append(word)
			continue
		var from := range_in.get_string(2).to_int()
		var to := range_in.get_string(3).to_int()
		for i in mini(absi(to - from), 255) + 1: out.append(range_in.get_string(1) + str(from + i * signi(to - from)) + range_in.get_string(4))
	return out

## KiCad's names for buses: D[0..7], {SCL SDA} and USB{DP DM}. 
static func is_bus(text: String) -> bool: return _range.search(text) != null or _group.search(text) != null

## What a bus label stands for: member -> net. The members of a sheet pin and of the bus outside belong together if they are
## called the same here: the first, second... of D[0..7], and DP and DM of USB{DP DM}. `aliases`: name of a group -> its members.
static func members_of(text: String, aliases := {}) -> Dictionary:
	var out := {}
	var group := _group.search(text)
	if group:
		var before := group.get_string(1) + "." if group.get_string(1) else ""
		for word in group.get_string(2).replace(",", " ").split(" ", false):
			for name_in in expand(" ".join(aliases.get(word, [word]))): out[name_in] = before + name_in
	else:
		var all := expand(text)
		for i in all.size(): out[i] = all[i]
	return out

func _place_name() -> void:
	$Name.text = members
	$Name.position = points[0] + Vector2(6, -18)

func _show_halo() -> void:
	super()
	_place_name()

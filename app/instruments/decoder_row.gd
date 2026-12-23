class_name DecoderRow
extends VBoxContainer
## One decoder of the logic analyser: which one, on which wires, with which setting.

signal changed
signal removed

const SETTINGS := { "I2C": [], "SPI": ["Mode 0", "Mode 1", "Mode 2", "Mode 3"], "Serial": ["auto", "9600", "115200", "9600 8E1"], "CAN": ["auto", "125k", "250k", "500k"] }

var _names := []

func _ready() -> void: for k in LogicDecoder.KINDS: %Kind.add_item(k)

func kind() -> String: return %Kind.get_item_text(%Kind.selected)
func setting() -> String: return %Setting.text.replace("Mode ", "").replace("auto", "")

func choose(name_of_kind: String) -> void:
	%Kind.select(LogicDecoder.KINDS.keys().find(name_of_kind))
	_on_kind()

## The wires that are recorded. Wires with a fitting name are chosen.
func show_wires(names: Array) -> void:
	if names == _names: return
	var chosen := wires().map(func(i): return _names[i] if i >= 0 and i < _names.size() else "")
	_names = names.duplicate()
	var inputs: Array = LogicDecoder.KINDS[kind()]
	for i in 4:
		var list: OptionButton = %Wires.get_child(i * 2 + 1)
		%Wires.get_child(i * 2).visible = i < inputs.size()
		list.visible = i < inputs.size()
		list.clear()
		if i >= inputs.size(): continue
		%Wires.get_child(i * 2).text = inputs[i]
		list.add_item("-")
		for n in names: list.add_item(n)
		var at: int = names.find(chosen[i]) if i < chosen.size() and chosen[i] else -1
		for word in LogicDecoder.NAMES.get(kind(), LogicDecoder.NAMES.get(inputs[i])): for k in names.size(): if at < 0 and word in names[k].to_upper(): at = k
		if at < 0 and i < 2 and inputs.size() <= 2: at = i if i < names.size() else -1
		list.select(at + 1)

## For each input the number of its wire, -1 for none.
func wires() -> Array:
	var out := []
	for i in LogicDecoder.KINDS[kind()].size(): out.append(%Wires.get_child(i * 2 + 1).selected - 1)
	return out

func _on_kind() -> void:
	var names := _names
	_names = []
	var choices: Array = SETTINGS[kind()]
	%SettingRow.visible = not choices.is_empty()
	%Setting.text = choices[0] if choices else ""
	%Choices.get_popup().clear()
	for c in choices: %Choices.get_popup().add_item(c)
	show_wires(names)
	changed.emit()

func _on_setting(_text := "") -> void: changed.emit()
func _on_wire(_index := 0) -> void: changed.emit()
func _on_remove() -> void: removed.emit()
func _enter_tree() -> void: (func(): if is_inside_tree() and not %Choices.get_popup().index_pressed.is_connected(_on_choice): %Choices.get_popup().index_pressed.connect(_on_choice)).call_deferred()
func _on_choice(index: int) -> void:
	%Setting.text = %Choices.get_popup().get_item_text(index)
	changed.emit()

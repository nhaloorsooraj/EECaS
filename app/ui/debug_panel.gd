extends VBoxContainer
## Follows the program of the active board: where it is held, the functions that were called, and all variables.

signal line_shown(line: int)      ## 0: nowhere
signal step_wanted(how: int)      ## see EmuClient.debug_step
signal closed

const CHANGED := Color("c00000")

var board: Board
var _frame := 0
var _open := { "Functions": true, "Variables here": true, "Variables of the program": true }
var _before := {}                 # path -> value at the last stop

func show_board(new_board: Board) -> void:
	board = new_board
	_frame = 0
	_before.clear()
	refresh()

## Shows the state after the board was held, or went on.
func refresh() -> void:
	visible = board != null and board.debugging
	if not visible:
		line_shown.emit(0)
		return
	var held := board.emu.held
	for button: Button in [%Into, %Over, %Out]: button.disabled = not held
	%Tree.modulate.a = 1.0 if held else 0.45
	%Go.disabled = not held
	%Hold.disabled = held or not board.is_live()
	if not held:
		_frame = 0
		%Where.text = "Running" if board.is_live() else board.status()
		line_shown.emit(0)
		return
	var state := board.emu.debug_state(_frame)
	var stack: Array = state.get("stack", [])
	var here: Dictionary = stack[_frame] if _frame < stack.size() else { "f": "", "line": state.get("line", 0) }
	%Where.text = ("Line %d" % here.line if here.line else "Outside your code") + (", " + here.f if here.f else "") + (", core %d" % state.core if state.get("core", 0) else "")
	line_shown.emit(int(here.line))
	_fill(state, stack)

func _fill(state: Dictionary, stack: Array) -> void:
	var tree: Tree = %Tree
	tree.clear()
	var values := {}
	var root := tree.create_item()
	var calls := _group(root, "Functions")
	for i in stack.size():
		var item := tree.create_item(calls)
		item.set_text(0, stack[i].f)
		item.set_text(1, "line %d" % stack[i].line if stack[i].line else "")
		item.set_metadata(0, i)
		if i == _frame: item.set_custom_bg_color(0, Color(Palette.HIGH, 0.15))
	for group in [["Variables here", "locals"], ["Variables of the program", "globals"]]:
		var parent := _group(root, group[0])
		for v in state.get(group[1], []): _add(parent, v, "%s/%d" % [group[1], _frame if group[1] == "locals" else 0], values)
	var registers := _group(root, "Registers")
	for r in state.get("registers", []): _add(registers, { "n": r[0], "v": r[1], "t": "" }, "registers", values)
	_before = values

func _group(root: TreeItem, title: String) -> TreeItem:
	var item: TreeItem = %Tree.create_item(root)
	item.set_text(0, title)
	item.set_metadata(0, title)
	item.collapsed = not _open.get(title, false)
	return item

func _add(parent: TreeItem, v: Dictionary, path: String, values: Dictionary) -> void:
	var item: TreeItem = %Tree.create_item(parent)
	var key := "%s/%s" % [path, v.n]
	var text = v.get("v")
	item.set_text(0, v.n)
	item.set_text(1, text if text != null else "not kept by the compiler")
	item.set_tooltip_text(1, item.get_text(1))
	item.set_text(2, v.t)
	item.set_metadata(0, key)
	values[key] = text
	if _before.has(key) and _before[key] != text: item.set_custom_color(1, CHANGED)
	for part in v.get("c", []): _add(item, part, key, values)
	item.collapsed = not _open.get(key, false)

func _on_collapsed(item: TreeItem) -> void: _open[item.get_metadata(0)] = not item.collapsed

func _on_selected() -> void:
	var chosen = %Tree.get_selected().get_metadata(0)
	if chosen is not int or chosen == _frame: return
	_frame = chosen
	refresh.call_deferred()

func _on_step(how: int) -> void: step_wanted.emit(how)
func _on_closed() -> void: closed.emit()

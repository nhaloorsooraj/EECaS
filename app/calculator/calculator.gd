class_name Calculator
extends Window
## A list of calculations. Each has fields and shows its result while one types.

const MEMORY := "user://calculator.cfg"

var _pages := Calculations.pages()
var _page := ""
var _inputs := {}            # key -> LineEdit or OptionButton
var _given := {}             # page -> { key: text }

func _ready() -> void:
	var memory := ConfigFile.new()
	memory.load(MEMORY)
	for page in memory.get_sections(): if _pages.has(page): for key in memory.get_section_keys(page): _given.get_or_add(page, {})[key] = memory.get_value(page, key)
	var group := ""
	for g in ["Parts", "Board", "Lines", "Radio"]: for name in _pages:
		if _pages[name].group != g: continue
		if g != group:
			%Pages.add_item(g, null, false)
			%Pages.set_item_custom_fg_color(-1, get_theme_color("font_color", "MutedLabel"))
			group = g
		%Pages.add_item("   " + name)
		%Pages.set_item_metadata(-1, name)
	show_page("Track width")

func open() -> void: popup_centered()

func show_page(name: String) -> void:
	_page = name
	for k in %Pages.item_count: if %Pages.get_item_metadata(k) == name: %Pages.select(k)
	var page: Dictionary = _pages[name]
	%PageTitle.text = name
	%About.text = page.about
	for old in %Fields.get_children(): old.free()
	_inputs.clear()
	var given: Dictionary = _given.get_or_add(name, {})
	if page.has("solve"): _add(["solve", "Work out", "", "0", page.solve.map(func(s): return s[0])], given)
	for f in page.fields: _add(f, given)
	calculate()

func _add(f: Array, given: Dictionary) -> void:
	var label := Label.new()
	label.text = f[1]
	label.theme_type_variation = "MutedLabel"
	%Fields.add_child(label)
	var value: String = given.get(f[0], f[3])
	if f.size() > 4:
		var list := OptionButton.new()
		for c in f[4]: list.add_item(c)
		list.select(clampi(int(value), 0, list.item_count - 1))
		list.fit_to_longest_item = false
		list.item_selected.connect(func(_i): calculate())
		_inputs[f[0]] = list
	else:
		var edit := LineEdit.new()
		edit.text = value
		edit.placeholder_text = "none" if f[3] == "" else ""
		edit.tooltip_text = "Other units work too: 0.3 mm, 10 mil, 1 oz" if Quantity.LENGTHS.has(f[2]) else "4.7k and 4k7 work too" if f[2] == "Ohm" else ""
		edit.text_changed.connect(func(_t): calculate())
		_inputs[f[0]] = edit
	_inputs[f[0]].custom_minimum_size.x = 230
	%Fields.add_child(_inputs[f[0]])
	var unit := Label.new()
	unit.text = f[2]
	%Fields.add_child(unit)

func calculate() -> void:
	var page: Dictionary = _pages[_page]
	var values := {}
	var problem := ""
	if page.has("solve"): values.solve = page.solve[_inputs.solve.selected][1]
	for f in page.fields:
		var input: Control = _inputs[f[0]]
		if input is OptionButton: values[f[0]] = input.selected
		else:
			input.editable = values.get("solve") != f[0]
			values[f[0]] = Quantity.read(input.text, f[2]) if f[0] != "without" else input.text
			if f[0] != "without" and is_nan(values[f[0]]) and f[3] != "" and input.editable: problem = "%s is not a number" % f[1]
	var result: Dictionary = page.run.call(values) if problem == "" else { "problem": problem }
	for key in result.get("set", {}):
		var f: Array = page.fields[page.fields.find_custom(func(x): return x[0] == key)]
		_inputs[key].text = Quantity.plain_text(result.set[key], f[2])
	%Note.text = result.get("problem", result.get("note", ""))
	_show_result(result)
	for key in _inputs: _given[_page][key] = str(_inputs[key].selected) if _inputs[key] is OptionButton else _inputs[key].text

func _show_result(result: Dictionary) -> void:
	var tree: Tree = %Result
	tree.clear()
	var table: Array = result.get("table", [])
	var rows: Array = result.get("rows", [])
	tree.columns = maxi(2, table.map(func(r): return r.size()).max() if table else 2)
	tree.column_titles_visible = result.has("head") and rows.is_empty()
	var top := tree.create_item()
	for k in tree.columns:
		tree.set_column_title(k, result.head[k] if result.has("head") and k < result.head.size() else "")
		tree.set_column_expand(k, true)
	for row in rows + ([result.head] if rows and result.has("head") else []) + table:
		var item := tree.create_item(top)
		for k in row.size():
			if row[k] is Color: item.set_custom_bg_color(k, row[k])
			else: item.set_text(k, row[k])

func to_text() -> String:
	var lines := PackedStringArray([_page])
	for f in _pages[_page].fields: lines.append("%s: %s %s" % [f[1], _inputs[f[0]].text, f[2]])
	for item in %Result.get_root().get_children(): lines.append("\t".join(range(%Result.columns).map(func(k): return item.get_text(k))).strip_edges())
	return "\n".join(lines)

func _on_page(index: int) -> void: show_page(%Pages.get_item_metadata(index))
func _on_copy() -> void: DisplayServer.clipboard_set(to_text())
func _on_defaults() -> void:
	_given.erase(_page)
	show_page(_page)
func _on_close() -> void:
	var memory := ConfigFile.new()
	for page in _given: for key in _given[page]: memory.set_value(page, key, _given[page][key])
	memory.save(MEMORY)
	hide()
func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): _on_close()

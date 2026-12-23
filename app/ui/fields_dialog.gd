extends AcceptDialog
## A table of all parts and their fields, to edit many at once.

signal said(message: String)

const MIXED := "<different>"

var _canvas: SchematicCanvas
var _columns := []       # labels
var _rows := []          # [[part]]: the units of a chip, or equal parts, share a row
var _table := []         # the same as text, for the CSV file

func open(canvas: SchematicCanvas) -> void:
	_canvas = canvas
	refresh()
	popup_centered()

static func _fields(part: PartNode) -> Dictionary:
	var out := {}
	for f in part.fields(): if f.type in [TYPE_STRING, TYPE_INT, TYPE_FLOAT]: out[f.get("label", f.name.capitalize())] = f
	return out

func refresh(_changed = null) -> void:
	var real := CircuitSync.real_parts(_canvas.sheet)
	var names := real.keys()
	names.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	var groups := {}
	_columns = []
	for n in names:
		var part: PartNode = real[n]
		groups.get_or_add([part.package(), PartsList._value(part)] if %Group.button_pressed else part.package_ref(), []).append(part)
		for label in _fields(part): if label not in _columns: _columns.append(label)
	_rows = groups.values()
	var titles := ["Reference", "Part"] + _columns
	_table = [titles]
	%List.clear()
	%List.columns = titles.size()
	for i in titles.size():
		%List.set_column_title(i, titles[i])
		%List.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		%List.set_column_custom_minimum_width(i, 110)
	var root: TreeItem = %List.create_item()
	for row in _rows:
		var refs := {}
		for p in row: refs[p.package_ref()] = true
		var cells := [", ".join(refs.keys()), row[0].part_name]
		var line: TreeItem = %List.create_item(root)
		for i in _columns.size():
			var texts := {}
			for p in row:
				var f = _fields(p).get(_columns[i])
				if f: texts[str(p.get(f.name))] = f
			cells.append("" if texts.is_empty() else texts.keys()[0] if texts.size() == 1 else MIXED)
			line.set_editable(i + 2, texts.size() > 0 and texts.values()[0].hint != PROPERTY_HINT_ENUM)
		for i in cells.size():
			line.set_text(i, cells[i])
			line.set_tooltip_text(i, cells[i])
		_table.append(cells)
	%AddField.disabled = not real.values().any(func(p): return p is KicadPart)

func _on_edited() -> void:
	var line: TreeItem = %List.get_edited()
	var column: int = %List.get_edited_column()
	var text := line.get_text(column)
	if text == MIXED or text == _table[line.get_index() + 1][column]: return
	for part in _rows[line.get_index()]:
		var f = _fields(part).get(_columns[column - 2])
		if f: SheetText.put(part, f.name, text)
	_canvas.commit()
	refresh.call_deferred()

func _on_add_field() -> void: %Ask.ask("Name of the new field", "", false, add_field)

## Parts of the workbench have fixed fields, KiCad's symbols take any.
func add_field(title: String) -> void:
	for part in CircuitSync.real_parts(_canvas.sheet).values(): if part is KicadPart and not part.props.has(title):
		part.props = part.props.merged({ title: { "value": "", "at": Vector2.ZERO, "upright": false, "align": Vector2.ZERO, "hidden": true, "size": 1.27 } })
	_canvas.commit()
	refresh()

func _on_save_pressed() -> void: %CsvDialog.popup_centered()

func _on_csv_path(path: String) -> void:
	if path.get_extension() == "": path += ".csv"
	var file := FileAccess.open(path, FileAccess.WRITE)
	var ok := file and file.store_string("\ufeff" + "".join(_table.map(func(r): return ",".join(r.map(PartsList._cell)) + "\r\n")))
	said.emit("Saved " + path.get_file() if ok else "Could not save " + path.get_file())

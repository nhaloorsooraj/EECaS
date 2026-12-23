extends AcceptDialog
## Shows the electrical check or the parts list. A click on a line shows its parts in the drawing.

signal picked(parts: Array, at: Variant)      ## `at` is null if only the parts are known
signal said(message: String)

const ERROR := Color("c00000")
const WARNING := Color("8a5a00")

var _lines := []          # of the parts list

func show_check(problems: Array) -> void:
	_start("Electrical check", ["Problem"], "No problems" if problems.is_empty() else "%d to look at. Click one to see it" % problems.size(), false)
	for p in problems: _add([p.text], [p.parts, p.at]).set_custom_color(0, WARNING if p.warning else ERROR)

func show_parts(lines: Array) -> void:
	_lines = lines
	_start("Parts list", ["Quantity", "References", "Value", "Part", "Footprint"], "%d parts" % lines.reduce(func(n, l): return n + l.count, 0), true)
	for l in lines: _add([str(l.count), ", ".join(l.refs), l.value, l.name, l.footprint], [l.refs, null])

func _start(heading: String, columns: Array, status: String, can_save: bool) -> void:
	title = heading
	%Status.text = status
	%Save.visible = can_save
	%List.clear()
	%List.columns = columns.size()
	%List.column_titles_visible = columns.size() > 1
	for i in columns.size():
		%List.set_column_title(i, columns[i])
		%List.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
		%List.set_column_expand_ratio(i, 1 if i == 0 and columns.size() > 1 else 3)
	%List.create_item()
	if visible: return
	popup_centered()
	# At the bottom, so that the part shows in the middle of the drawing.
	position.y += (get_parent().get_window().size.y - size.y) / 2 - 30

func _add(cells: Array, data: Array) -> TreeItem:
	var item: TreeItem = %List.create_item()
	for i in cells.size():
		item.set_text(i, cells[i])
		item.set_tooltip_text(i, cells[i])
	item.set_metadata(0, data)
	return item

func _on_selected() -> void:
	var data: Array = %List.get_selected().get_metadata(0)
	picked.emit(data[0], data[1])

func _on_save_pressed() -> void: %CsvDialog.popup_centered()

func _on_csv_path(path: String) -> void:
	if path.get_extension() == "": path += ".csv"
	var file := FileAccess.open(path, FileAccess.WRITE)
	# The mark at the start makes Excel read Ω and µ correctly.
	var ok := file and file.store_string("\ufeff" + PartsList.to_csv(_lines))
	said.emit("Saved " + path.get_file() if ok else "Could not save " + path.get_file())

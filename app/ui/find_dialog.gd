extends AcceptDialog
## Finds and replaces text on the drawing. It stays open while one works on the drawing.

var _canvas: SchematicCanvas
var _found := []

func open(canvas: SchematicCanvas) -> void:
	_canvas = canvas
	if not visible:
		popup_centered()
		position.y += (get_parent().get_window().size.y - size.y) / 2 - 30
	%What.grab_focus()
	%What.select_all()
	search()

func _pattern() -> RegEx: return SheetText.pattern(%What.text, %Case.button_pressed, %Whole.button_pressed)

func search(_changed = null) -> void:
	_found = []
	%List.clear()
	var root: TreeItem = %List.create_item()
	if %What.text:
		var wanted := _pattern()
		_found = SheetText.entries(_canvas.sheet, %Pins.button_pressed).filter(func(e): return wanted.search(e.text) != null)
	for i in _found.size():
		var e: Dictionary = _found[i]
		var line: TreeItem = %List.create_item(root)
		line.set_metadata(0, i)
		line.set_text(0, e.text.replace("\n", " "))
		line.set_text(1, e.label)
		line.set_text(2, "%s  %s" % [e.item.name if e.item is PartNode and CircuitSync.is_real(e.item) else e.item.part_name, _canvas.sheet.pages[_canvas.sheet.page_of(e.item.bounds().get_center())]])
	%Status.text = "" if %What.text == "" else "%d found" % _found.size()
	%Replace.disabled = true
	%ReplaceAll.disabled = _found.all(func(e): return e.fixed)

func _on_selected() -> void:
	var e: Dictionary = _found[%List.get_selected().get_metadata(0)]
	if not is_instance_valid(e.item): return search()
	_canvas.cancel()
	_canvas._select([e.item])
	_canvas.show_point(e.item.bounds().get_center())
	%Replace.disabled = e.fixed

func _on_replace() -> void: _replace([_found[%List.get_selected().get_metadata(0)]])
func _on_replace_all() -> void: _replace(_found.filter(func(e): return not e.fixed))

func _replace(entries: Array) -> void:
	if entries.any(func(e): return not is_instance_valid(e.item)): return search()
	var wanted := _pattern()
	var names := {}
	_canvas.cancel()
	for e in entries:
		var text := SheetText.replaced(e.text, wanted, %With.text)
		if e.field == "name": names[e.text] = text
		else: SheetText.put(e.item, e.field, text)
	if not _canvas.rename_parts(names): _canvas.commit()
	search()

func _on_drawing_changed() -> void: if visible: search()

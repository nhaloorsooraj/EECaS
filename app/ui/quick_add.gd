extends PopupPanel
## A list of parts at the mouse: right click on the sheet, choose, and the part hangs on the mouse. Ctrl chooses several.

signal parts_chosen(paths: Array)
signal library_requested

const MOST := 80        ## found parts in the list
const READ_FOR := 12     ## ms per frame

var _reading := false

func open() -> void:
	_reading = true
	%Search.text = ""
	_list()
	popup(Rect2i(Vector2i(get_parent().get_screen_transform() * get_parent().get_global_mouse_position()), size))
	%Search.grab_focus()

## The libraries that were not read yet, some in each frame.
func _process(_dt: float) -> void:
	if not visible or not _reading: return
	var left := PartCatalog.read_some(READ_FOR)
	_reading = left > 0
	%Search.placeholder_text = "Reading the libraries, %d to go" % left if _reading else "Search in all libraries"
	if not _reading and %Search.text and %Parts.get_selected_items().size() < 2: _list()

func _list() -> void:
	%SearchTimer.stop()
	%Parts.clear()
	var text: String = %Search.text
	if text: _add("", PartCatalog.find(text, PartCatalog.all()).slice(0, MOST))
	else:
		_add("Placed last", PartCatalog.recent())
		_add("Favorites", PartCatalog.favourites())
		var groups := {}
		for e in PartCatalog.own(): groups.get_or_add(e.group, []).append(e)
		for g in groups: _add(g, groups[g])
	if text and %Parts.item_count: %Parts.select(0)
	_on_selected()

func _add(title: String, entries: Array) -> void:
	if entries.is_empty(): return
	if title:
		var at: int = %Parts.add_item(title, null, false)
		%Parts.set_item_disabled(at, true)
	for e in entries:
		var at: int = %Parts.add_item("%s   %s" % [e.name, e.about] if e.about and e.about != e.name else e.name)
		%Parts.set_item_metadata(at, e)
		%Parts.set_item_tooltip(at, "%s\n%s\n%s, %s" % [e.name, e.about, e.group, e.state])

func _on_selected() -> void:
	var count: int = %Parts.get_selected_items().size()
	%Place.disabled = count == 0
	%Place.text = "Place" if count < 2 else "Place %d parts" % count

func _on_place() -> void:
	var paths := []
	for i in %Parts.get_selected_items():
		var path := PartCatalog.take(%Parts.get_item_metadata(i), %Holder)
		if path: paths.append(path)
	if paths.is_empty(): return
	hide()
	parts_chosen.emit(paths)

func _on_library() -> void:
	hide()
	library_requested.emit()

func _on_search_changed(_text: String) -> void: %SearchTimer.start()

func _on_search_submitted(_text: String) -> void:
	if not %SearchTimer.is_stopped(): _list()
	_on_place()

## The arrow keys go to the list while one types.
func _on_search_key(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_DOWN and %Parts.item_count:
		%Parts.grab_focus()
		%Search.accept_event()

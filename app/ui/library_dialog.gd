extends AcceptDialog
## Finds, installs, removes and includes Arduino libraries.

signal include_chosen(header: String)

enum { ACTION, REMOVE }
var builder := FirmwareBuilder.new()
var _found := []

func open() -> void:
	_fill()
	popup_centered()

func _fill() -> void:
	%List.clear()
	var root: TreeItem = %List.create_item()
	for group in [["Installed", ArduinoLibraries.list(builder.library_folder())], ["Found on GitHub", _found]]:
		if group[1].is_empty(): continue
		var head: TreeItem = %List.create_item(root)
		head.set_text(0, group[0])
		head.set_selectable(0, false)
		for lib in group[1]:
			var item: TreeItem = %List.create_item(head)
			item.set_metadata(0, lib)
			item.set_text(0, lib.name)
			item.set_text(1, lib.get("header", lib.get("description", "")))

func _on_selected() -> void:
	var installed: bool = %List.get_selected().get_metadata(0).has("path")
	%Use.text = "Include" if installed else "Install"
	%Use.disabled = false
	%Remove.disabled = not installed

func _on_use_pressed() -> void:
	var lib: Dictionary = %List.get_selected().get_metadata(0)
	if lib.has("path"):
		include_chosen.emit(lib.header)
		return hide()
	_install(lib)

func _on_remove_pressed() -> void:
	var problem := ArduinoLibraries.remove(builder.library_folder(), %List.get_selected().get_metadata(0).name)
	_done(problem if problem else "Moved to the recycle bin.")

func _on_search_pressed() -> void:
	%Status.text = "Searching GitHub…"
	var query: String = %Search.text
	if "/" in query: return _install(query)
	var got: Dictionary = await Background.run(self, ArduinoLibraries.search.bind(query))
	_found = got.found
	_done(got.problem if got.problem else "%d libraries found." % _found.size())

func _install(library: Variant) -> void:
	%Status.text = "Installing…"
	var result: Dictionary = await Background.run(self, ArduinoLibraries.install.bind(library, builder.library_folder()))
	_done(result.msg)

func _done(message: String) -> void:
	%Status.text = message
	%Use.disabled = true
	%Remove.disabled = true
	_fill()

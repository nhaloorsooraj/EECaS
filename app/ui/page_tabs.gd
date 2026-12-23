extends HBoxContainer
## The sheets of the drawing that is shown, below it.

signal said(message: String)

var _canvas: SchematicCanvas

func follow(canvas: SchematicCanvas) -> void:
	_canvas = canvas
	var pages := canvas.sheet.pages
	if $Tabs.tab_count != pages.size(): $Tabs.tab_count = pages.size()
	for i in pages.size(): if $Tabs.get_tab_title(i) != pages[i]: $Tabs.set_tab_title(i, pages[i])
	if $Tabs.current_tab != canvas.page(): $Tabs.current_tab = canvas.page()

func _on_clicked(tab: int) -> void: if _canvas.sheet.pages.size() > 1: _canvas.show_page(tab)

func _on_close(tab: int) -> void:
	if _canvas.sheet.pages.size() < 2: said.emit("A drawing needs one sheet")
	elif not _canvas.remove_sheet(tab): said.emit("Move or delete what is on the sheet first")

func _on_tabs_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.double_click: return
	$Rename/Title.text = _canvas.sheet.pages[$Tabs.current_tab]
	$Rename.popup_centered()
	$Rename/Title.grab_focus()
	$Rename/Title.select_all()

func _on_renamed() -> void: _canvas.rename_sheet($Tabs.current_tab, $Rename/Title.text)

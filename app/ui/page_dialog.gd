extends ConfirmationDialog
## Paper and title block of the sheet that is shown.

signal frame_wanted      ## to change it in the editor

const FRAMES := ["Simple", "KiCad", "From a file"]

var _canvas: SchematicCanvas
var _board: PcbCanvas       # instead of it, when the page is the one of the board
var _frame := ""

## The board uses the frame of the sheets.
func open_board(canvas: PcbCanvas) -> void:
	_board = canvas
	var page: Dictionary = canvas.board.page if canvas.board.page else { "paper": "(paper \"A4\")" }
	_list_papers(TitleBlock.paper_of(page.paper))
	var values := TitleBlock.read_text(page.get("block", ""))
	for f in values: _field(f).text = values[f]
	for node in [%Frame, %EditFrame, %All]: node.disabled = true
	_show_frame(canvas.frame)
	title = "Page settings of the board"
	popup_centered()

func _list_papers(paper: Array) -> void:
	%Paper.clear()
	for p in ([] if _board else [TitleBlock.SMALL]) + KicadSchematic.PAPERS.keys() + (["User"] if paper[0] == "User" else []):
		%Paper.add_item(p if p != TitleBlock.SMALL else "Small, 152 x 107 mm")
		%Paper.set_item_metadata(-1, p)
		if p == paper[0]: %Paper.select(%Paper.item_count - 1)
	%Upright.button_pressed = paper[1]

func open(canvas: SchematicCanvas) -> void:
	_board = null
	for node in [%Frame, %EditFrame]: node.disabled = false
	_canvas = canvas
	var sheet := canvas.sheet
	var page := canvas.page()
	var paper := TitleBlock.paper(sheet, page)
	_list_papers(paper)
	var values := TitleBlock.read(sheet, page)
	for f in values: _field(f).text = values[f]
	_show_frame(sheet.frame)
	%All.disabled = sheet.pages.size() < 2
	%All.button_pressed = false
	title = "Page settings of " + sheet.pages[page]
	popup_centered()

func _show_frame(text: String) -> void:
	_frame = text
	%Frame.clear()
	for f in FRAMES: %Frame.add_item(f)
	if text not in [FrameDesign.SIMPLE, FrameDesign.KICAD]: %Frame.add_item("Of this project")
	%Frame.select({ FrameDesign.SIMPLE: 0, FrameDesign.KICAD: 1 }.get(text, 3))

func _on_frame(index: int) -> void:
	if index == 2: %FrameDialog.popup_centered()
	elif index < 2: _show_frame([FrameDesign.SIMPLE, FrameDesign.KICAD][index])
	if index == 2: _show_frame(_frame)      # until a file is chosen

func _on_frame_file(path: String) -> void:
	var text := FileAccess.get_file_as_string(path)
	if FrameDesign.open(text): _show_frame(text)
	else: %Frame.tooltip_text = "%s is not a drawing sheet" % path.get_file()

func _on_edit_frame() -> void:
	_on_confirmed()
	hide()
	frame_wanted.emit()

func _field(key: String) -> LineEdit: return get_node("%" + key.capitalize().replace(" ", ""))
func _on_today() -> void: %Date.text = Time.get_date_string_from_system()

func _on_confirmed() -> void:
	if _board:
		var typed := {}
		for f in TitleBlock.FIELDS: typed[f] = _field(f).text.strip_edges()
		var name: String = %Paper.get_selected_metadata()
		if name != "User": _board.board.page.paper = Sexpr.write([&"paper", name] + ([&"portrait"] if %Upright.button_pressed else []))
		_board.board.page.block = TitleBlock.to_text(typed)
		return _board.commit()
	var page := _canvas.page()
	var pages := range(_canvas.sheet.pages.size()) if %All.button_pressed else [page]
	var papers := {}
	for p in pages: papers[p] = [%Paper.get_selected_metadata(), %Upright.button_pressed]
	_canvas.cancel()
	for sheet: Sheet in [_canvas.sheet, _canvas.twin.sheet]:
		sheet.frame = _frame
		TitleBlock.set_papers(sheet, papers)
		for p in pages:
			var values := {}
			for f in TitleBlock.FIELDS: values[f] = _field(f).text.strip_edges()
			if p != page: values.title = TitleBlock.read(sheet, p).title
			TitleBlock.write(sheet, p, values)
	_canvas.commit()
	_canvas.show_page(page)

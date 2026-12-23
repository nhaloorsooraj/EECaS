class_name FrameEditor
extends Window
## Makes and changes drawing sheets: the frame and the title block around every sheet.

signal accepted(text: String)        ## for the project that is open

## [path, title, unit, start value, what it is for]: see FrameDesign.read. A Dictionary is a list of choices.
const FIELDS := [["1", "Text", "", "", "tbtext"], ["variable", "Add to it", "", "", "tbtext"], ["font/size/1", "Letters, wide", "mm", "", "tbtext"], ["font/size/2", "Letters, high", "mm", "", "tbtext"], ["bold", "Bold", "", "", "tbtext"], ["italic", "Italic", "", "", "tbtext"],
	["across", "Across", { "left": "To the right of its point", "center": "In the middle", "right": "To the left of its point" }, "left", "tbtext"], ["down", "Up and down", { "top": "Below its point", "middle": "In the middle", "bottom": "Above its point" }, "middle", "tbtext"],
	["maxlen/1", "Not wider than", "mm", "0", "tbtext"], ["maxheight/1", "Not higher than", "mm", "0", "tbtext"], ["rotate/1", "Turned", "°", "0", "tbtext polygon"], ["scale/1", "Size", "times", "1", "bitmap"], ["linewidth/1", "Line width", "mm", "0", "line rect polygon"],
	["start/1", "From X", "mm", "0", "line rect"], ["start/2", "From Y", "mm", "0", "line rect"], ["start/3", "From the corner", FrameDesign.CORNERS, "rbcorner", "line rect"], ["end/1", "To X", "mm", "0", "line rect"], ["end/2", "To Y", "mm", "0", "line rect"], ["end/3", "From the corner", FrameDesign.CORNERS, "rbcorner", "line rect"],
	["pos/1", "X", "mm", "0", "tbtext bitmap polygon"], ["pos/2", "Y", "mm", "0", "tbtext bitmap polygon"], ["pos/3", "From the corner", FrameDesign.CORNERS, "rbcorner", "tbtext bitmap polygon"],
	["option/1", "On", { "": "All sheets", "page1only": "The first sheet", "notonpage1": "The other sheets" }, "", ""], ["repeat/1", "How many", "", "1", ""], ["incrx/1", "Next one, X", "mm", "0", ""], ["incry/1", "Next one, Y", "mm", "0", ""], ["incrlabel/1", "Next letter or number", "", "1", "tbtext"], ["comment/1", "Note", "", "", ""]]
const PAGE := [["textsize/1", "Letters, wide", "mm", "1.5", ""], ["textsize/2", "Letters, high", "mm", "1.5", ""], ["linewidth/1", "Line width", "mm", "0.15", ""], ["left_margin/1", "Left margin", "mm", "10", ""], ["right_margin/1", "Right margin", "mm", "10", ""], ["top_margin/1", "Top margin", "mm", "10", ""], ["bottom_margin/1", "Bottom margin", "mm", "10", ""]]
const TOOLS := { "Select": "Select", "Line": "Line", "Box": "Box", "Text": "Text", "Picture": "Picture" }

var _path := ""
var _history := PackedStringArray()
var _at := 0
var _filling := false

@onready var canvas: FrameCanvas = %Canvas

func _ready() -> void:
	%Ribbon.current = func(b): return KicadSchematic.PAPERS.keys().find(_paper) if b == "Paper" else -1
	%Ribbon.get_node("%Paper").choices = PackedStringArray(KicadSchematic.PAPERS.keys())
	%PictureDialog.filters = ["*.png,*.jpg,*.jpeg;Pictures"]

var _paper := "A4"

## `sheet`: what the texts say comes from its first page.
func open(text: String, sheet: Sheet) -> void:
	canvas.facts = FrameDesign.facts(sheet, 0)
	_paper = TitleBlock.paper(sheet, 0)[0]
	canvas.paper = sheet.page_area(0).size / SymbolLibrary.MM
	_path = ""
	_load(text if text else FrameDesign.KICAD)
	popup_centered()
	for i in 2: await get_tree().process_frame      # the containers give it its size
	canvas.zoom_to_fit()
	canvas.grab_focus()

func _load(text: String) -> void:
	var design := FrameDesign.open(text)
	if not design: return _say("This is not a drawing sheet")
	canvas.show_design(design)
	_history = [design.to_text()]
	_at = 0
	_say("")

func to_text() -> String: return canvas.design.to_text()
func _say(text: String) -> void: %Say.text = text

# ---- Undo ----
func _remember() -> void:
	var now := to_text()
	if now == _history[_at]: return
	_history = _history.slice(0, _at + 1)
	_history.append(now)
	_at += 1

func _step(by: int) -> void:
	if _at + by < 0 or _at + by >= _history.size(): return
	_at += by
	canvas.show_design(FrameDesign.open(_history[_at]))

# ---- The list and the values ----
func _on_canvas_changed() -> void:
	_remember()
	_show_item()

func _on_canvas_chosen(_item: Array) -> void: _show_item()

func _show_item() -> void:
	_filling = true
	%Items.clear()
	%Items.add_item("The whole sheet")
	for i in canvas.design.items():
		var name: String = FrameDesign.KINDS[str(i[0])]
		%Items.add_item("%s: %s" % [name, str(i[1]).left(40)] if str(i[0]) == "tbtext" else "%s  %s" % [name, FrameDesign.read(i, "comment/1")])
		%Items.set_item_metadata(-1, i)
		if is_same(i, canvas.item): %Items.select(%Items.item_count - 1)
	if canvas.item.is_empty(): %Items.select(0)
	%Items.ensure_current_is_visible()
	for old in %Fields.get_children(): old.queue_free()
	var item := canvas.item if canvas.item else canvas.design.setup()
	for f in FIELDS if canvas.item else PAGE:
		if f[4] and str(item[0]) not in f[4].split(" "): continue
		var label := Label.new()
		label.text = f[1] + (", %s" % f[2] if f[2] is String and f[2] else "")
		label.theme_type_variation = "MutedLabel"
		%Fields.add_child(label)
		%Fields.add_child(_field(f, item))
	_filling = false

func _field(f: Array, item: Array) -> Control:
	var words := Sexpr.child(item, "justify").map(func(j): return str(j))
	if f[0] in ["bold", "italic"]:
		var box := CheckBox.new()
		box.button_pressed = Sexpr.has_flag(Sexpr.child(item, "font"), f[0])
		box.toggled.connect(func(on):
			FrameDesign.set_flag(item, "font", f[0], on)
			_after())
		return box
	if f[2] is Dictionary or f[0] == "variable":
		var from: Dictionary = f[2] if f[2] is Dictionary else FrameDesign.VARIABLES
		var list := OptionButton.new()
		if f[0] == "variable": list.add_item("Title, date, ...")
		for k in from: list.add_item(from[k])
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		list.clip_text = true
		var now: String = FrameDesign.read(item, f[0], f[3]) if f[0] not in ["across", "down", "variable"] else f[3]
		for w in words: if from.has(w) and f[0] in ["across", "down"]: now = w
		if f[0] != "variable": list.select(maxi(0, from.keys().find(now)))
		list.item_selected.connect(func(i): _on_picked(f[0], from.keys()[i - int(f[0] == "variable")] if i or f[0] != "variable" else "", item))
		return list
	var edit := LineEdit.new()
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.text = FrameDesign.read(item, f[0], f[3]).replace("\n", "\\n")
	edit.placeholder_text = "as the sheet" if f[0].begins_with("font/size") else ""
	edit.text_submitted.connect(func(_t): edit.release_focus())
	edit.focus_exited.connect(func(): _on_typed(f, edit.text, item))
	return edit

func _on_typed(f: Array, text: String, item: Array) -> void:
	if _filling or text == FrameDesign.read(item, f[0], f[3]).replace("\n", "\\n"): return
	var key: String = f[0].get_slice("/", 0)
	if f[0] == "1": item[1] = text
	elif f[0] == "comment/1": FrameDesign.change(item, f[0], text)
	elif not text.replace(",", ".").is_valid_float():
		if text or f[3]: return _show_item()
		FrameDesign.remove(Sexpr.child(item, "font"), "size")
	else:
		if key == "font" and Sexpr.child(Sexpr.child(item, "font"), "size").size() < 3: FrameDesign.change(item, "font/size/1", 1.5)
		if key == "font" and Sexpr.child(Sexpr.child(item, "font"), "size").size() < 3: FrameDesign.change(item, "font/size/2", 1.5)
		FrameDesign.change(item, f[0], text.replace(",", ".").to_float())
		if f[3] in ["0", "1"] and text.to_float() == f[3].to_float() and key not in ["start", "end", "pos"]: FrameDesign.remove(item, key)
	_after()

func _on_picked(key: String, value: String, item: Array) -> void:
	match key:
		"variable": if value: item[1] += "${%s}" % value
		"across":
			for w in ["left", "center", "right"]: FrameDesign.set_flag(item, "justify", w, w == value and w != "left")
		"down":
			for w in ["top", "bottom"]: FrameDesign.set_flag(item, "justify", w, w == value)
		"option/1":
			FrameDesign.remove(item, "option")
			if value: FrameDesign.change(item, key, StringName(value))
		_:      # another corner: it stays where it is
			var place := FrameDesign.place(item, key.get_slice("/", 0), canvas.design.inside(canvas.paper))
			FrameDesign.change(item, key, StringName(value))
			FrameDesign.put(item, key.get_slice("/", 0), canvas.design.inside(canvas.paper), place)
	_after()

func _after() -> void:
	canvas.refresh()
	_on_canvas_changed()

func _on_item_picked(index: int) -> void: canvas.choose(%Items.get_item_metadata(index) if index else [])

func _delete() -> void:
	if canvas.item.is_empty(): return
	var at := canvas.design.list.find_custom(func(i): return is_same(i, canvas.item))
	canvas.design.list.remove_at(at)
	canvas.choose([])
	_after()

func _duplicate() -> void:
	if canvas.item.is_empty(): return
	var copy := canvas.item.duplicate(true)
	canvas.design.list.append(copy)
	canvas.choose(copy)
	canvas.nudge(Vector2(2, 2))

# ---- Toolbar ----
func _on_used(button: String) -> void:
	if TOOLS.has(button):
		canvas.tool = button
		%Ribbon.tool = button
	match button:
		"Picture": %PictureDialog.popup_centered()
		"New": _load("(kicad_wks (version 20231118) (generator \"eecas\")\n(setup (textsize 1.5 1.5) (linewidth 0.15) (textlinewidth 0.15) (left_margin 10) (right_margin 10) (top_margin 10) (bottom_margin 10))\n(rect (name \"\") (start 0 0 ltcorner) (end 0 0 rbcorner)))")
		"Start": _load(FrameDesign.KICAD)
		"Open": %OpenDialog.popup_centered()
		"Save":
			%SaveDialog.current_file = _path.get_file() if _path else "sheet.kicad_wks"
			%SaveDialog.popup_centered()
		"Fit": canvas.zoom_to_fit()
		"Copy": _duplicate()
		"Delete": _delete()
		"Others":
			canvas.first_page = not canvas.first_page
			canvas.facts["#"] = 1 if canvas.first_page else 2
			canvas.refresh()
			_say("The first sheet" if canvas.first_page else "The second sheet, and those after it")

func _on_chosen(_button: String, index: int) -> void:
	_paper = KicadSchematic.PAPERS.keys()[index]
	canvas.paper = KicadSchematic.PAPERS[_paper]
	canvas.facts.PAPER = _paper
	canvas.refresh()
	canvas.zoom_to_fit()

func _on_open(path: String) -> void:
	_path = path
	_load(FileAccess.get_file_as_string(path))

func _on_save(path: String) -> void:
	if path.get_extension() != "kicad_wks": path += ".kicad_wks"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file or not file.store_string(to_text()): return _say("Could not save " + path.get_file())
	_path = path
	_say("Saved " + path.get_file())

func _on_picture(path: String) -> void:
	var image := Image.load_from_file(path)
	if not image: return _say("%s cannot be read" % path.get_file())
	canvas.picture = Marshalls.raw_to_base64(image.save_png_to_buffer())
	canvas.tool = "Picture"
	_say("Click where it goes")

func _on_accept() -> void:
	accepted.emit(to_text())
	hide()

func _on_window_input(event: InputEvent) -> void:
	if gui_get_focus_owner() is LineEdit: return
	if event.is_action_pressed("ui_undo"): _step(-1)
	elif event.is_action_pressed("ui_redo"): _step(1)
	elif event.is_action_pressed("ui_text_delete"): _delete()
	elif event.is_action_pressed("ui_cancel"):
		canvas.cancel()
		canvas.tool = "Select"
		%Ribbon.tool = "Select"
	elif event is InputEventKey and event.pressed and event.keycode == KEY_D and event.ctrl_pressed: _duplicate()
	else:
		for way in { "ui_left": Vector2.LEFT, "ui_right": Vector2.RIGHT, "ui_up": Vector2.UP, "ui_down": Vector2.DOWN }:
			if canvas.has_focus() and event.is_action_pressed(way, true): canvas.nudge({ "ui_left": Vector2.LEFT, "ui_right": Vector2.RIGHT, "ui_up": Vector2.UP, "ui_down": Vector2.DOWN }[way] * FrameCanvas.STEP)

extends Node2D
## The frames around the sheets. The one in the scene is the first, the others are copies to the right of it.

var designs := []            ## of each sheet: what FrameDesign draws. Empty: the frame of the scene
var _corners := []

func show_pages(sheet: Sheet) -> void:
	var pages := sheet.pages
	var design := FrameDesign.open(sheet.frame) if sheet.frame else null
	designs = range(pages.size()).map(func(i): return design.marks(sheet.page_area(i).size / SymbolLibrary.MM, FrameDesign.facts(sheet, i), i == 0)) if design else []
	_corners = range(pages.size()).map(func(i): return sheet.page_area(i))
	queue_redraw()
	for node in get_children(): if node is Control: node.visible = design == null
	if design:
		for copy in get_children().filter(func(c): return c.has_meta("copy")): copy.free()
		return
	for copy in get_children().filter(func(c): return c.has_meta("copy")): copy.free()
	for i in pages.size():
		var frame: Node = self
		if i:
			frame = load(scene_file_path).instantiate()
			frame.set_meta("copy", true)
			frame.position.x = i * sheet.pitch
			add_child(frame)
		var area := sheet.page_area(i)
		area.position.x -= frame.position.x
		_put(frame.get_node("Outer"), area)
		_put(frame.get_node("Inner"), area.grow(-12))
		var block := TitleBlock.read(sheet, i)
		var heading: Label = frame.get_node("Title")
		heading.text = block.title if block.title else pages[i]
		var wide := maxf(320, Palette.FONT.get_string_size(heading.text, HORIZONTAL_ALIGNMENT_LEFT, -1, heading.get_theme_font_size("font_size")).x + 20)
		_put(frame.get_node("TitleBlock"), Rect2(area.end - Vector2(wide + 12, 88), Vector2(wide, 76)))
		_put(frame.get_node("Title"), Rect2(area.end - Vector2(wide + 4, 70), Vector2(wide - 16, 18)))
		_put(frame.get_node("Note"), Rect2(area.end - Vector2(wide + 4, 32), Vector2(wide - 16, 12)))
		_put(frame.get_node("Head"), Rect2(area.end - Vector2(wide + 4, 86), Vector2(wide - 16, 14)))
		_put(frame.get_node("Line"), Rect2(area.end - Vector2(wide + 4, 50), Vector2(wide - 16, 14)))
		frame.get_node("Head").text = "   ".join([block.company, block.comment1, block.comment2, block.comment3, block.comment4].filter(func(t): return t))
		var paper: String = TitleBlock.paper(sheet, i)[0]
		frame.get_node("Line").text = "     ".join([["Size", paper if sheet.info(i).get("paper") else ""], ["Date", block.date], ["Rev", block.rev]].filter(func(t): return t[1]).map(func(t): return "%s: %s" % t))
		frame.get_node("Note").text = "Sheet %d of %d%s" % [i + 1, pages.size(), "     " + pages[i] if block.title and block.title != pages[i] else ""]

func _draw() -> void:
	for i in designs.size():
		draw_rect(_corners[i], Color(0.7, 0.7, 0.7), false, 1)
		FrameDesign.paint(self, designs[i], _corners[i].position, SymbolLibrary.MM)

static func _put(node: Control, area: Rect2) -> void:
	node.position = area.position
	node.size = area.size

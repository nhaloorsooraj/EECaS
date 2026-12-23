class_name TitleBlock
## What stands in the corner of a sheet, and its paper. Kept as the lists of the KiCad file, in Sheet.page_info.

const FIELDS := ["title", "date", "rev", "company", "comment1", "comment2", "comment3", "comment4", "comment5", "comment6", "comment7", "comment8", "comment9"]
## The paper of a new drawing.
const SMALL := "Small"

static func read(sheet: Sheet, page: int) -> Dictionary:
	for text in sheet.info(page).get("extra", []): if text.begins_with("(title_block"): return read_text(text)
	return read_text("")

static func read_text(text: String) -> Dictionary:
	var out := {}
	for f in FIELDS: out[f] = ""
	if text == "": return out
	var list := Sexpr.parse(text)
	for f in ["title", "date", "rev", "company"]: out[f] = Sexpr.value(list, f)
	for c in Sexpr.children(list, "comment"): if "comment" + str(c[1]) in FIELDS: out["comment" + str(c[1])] = str(c[2])
	return out

static func to_text(values: Dictionary) -> String:
	var list := [&"title_block"]
	for f in ["title", "date", "rev", "company"]: if values.get(f): list.append([StringName(f), values[f]])
	for n in range(1, 10): if values.get("comment%d" % n): list.append([&"comment", n, values["comment%d" % n]])
	return Sexpr.write(list)

static func write(sheet: Sheet, page: int, values: Dictionary) -> void:
	var rest := Array(sheet.info(page).get("extra", [])).filter(func(e): return not e.begins_with("(title_block"))
	Hierarchy.change_info(sheet, page, { "extra": PackedStringArray([to_text(values)] + rest) })

## [name, upright]
static func paper(sheet: Sheet, page: int) -> Array:
	return paper_of(sheet.info(page).get("paper", "()"))

static func paper_of(text: String) -> Array:
	var list := Sexpr.parse(text)
	if list.size() < 2: return [SMALL, false]
	return [str(list[1]), list.any(func(p): return p is StringName and p == &"portrait")]

## Everything keeps its distance to the top left corner of its sheet. Sheets lie next to each other, so a wide one moves the others.
static func set_papers(sheet: Sheet, papers: Dictionary) -> void:
	var items := range(sheet.pages.size()).map(func(i): return sheet.items_on(i))
	var before := range(sheet.pages.size()).map(func(i): return sheet.page_area(i).position)
	for page in papers:
		var list := [&"paper", papers[page][0]] + ([&"portrait"] if papers[page][1] else [])
		if papers[page][0] == SMALL: Hierarchy.change_info(sheet, page, { "paper": "", "size": Vector2(1200, 840) })
		elif papers[page][0] != "User": Hierarchy.change_info(sheet, page, { "paper": Sexpr.write(list), "size": KicadSchematic._paper([list]) * SymbolLibrary.MM })
	sheet.pitch = maxf(1300, ceilf((range(sheet.pages.size()).map(func(i): return sheet.page_area(i).size.x).max() + 100) / 100) * 100)
	for i in sheet.pages.size():
		var by: Vector2 = sheet.page_area(i).position - before[i]
		if by: for item in items[i]:
			if item is Wire: item.points = Transform2D(0, by) * item.points
			else: item.position += by
	sheet.dirty = true

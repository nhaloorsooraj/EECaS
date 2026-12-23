class_name Hierarchy
## Sheets inside sheets. A SheetBlock stands for a page of the drawing: page_info[page].block is the uuid of the block.
## The names of local nets start with the way to their sheet, such as /Power/, as in KiCad.

static func blocks(sheet: Sheet) -> Array: return sheet.parts().filter(func(p): return p is SheetBlock)

## The page that a block stands for, or -1.
static func page_of(sheet: Sheet, block: SheetBlock) -> int:
	for i in sheet.page_info.size(): if block.uuid and sheet.info(i).get("block", "") == block.uuid: return i
	return -1

static func block_of(sheet: Sheet, page: int) -> SheetBlock:
	for b: SheetBlock in blocks(sheet): if b.uuid and b.uuid == sheet.info(page).get("block", ""): return b
	return null

## Puts a block on the sheet, with a new page behind it.
static func add(sheet: Sheet, area: Rect2, title: String) -> SheetBlock:
	var block: SheetBlock = load(SheetBlock.SCENE).instantiate()
	var taken := Array(sheet.pages)
	block.title = title
	var n := 2
	while block.title in taken:
		block.title = "%s %d" % [title, n]
		n += 1
	block.file = block.title.validate_filename() + ".kicad_sch"
	block.block_size = area.size
	block.position = area.position
	block.uuid = "/" + Sexpr.new_id()
	sheet.take_part(block, "SHEET1")
	sheet.pages.append(block.title)
	change_info(sheet, sheet.pages.size() - 1, { "block": block.uuid, "file": block.file })
	return block

## An own copy, as the undo history and the other drawing hold the old one.
static func change_info(sheet: Sheet, page: int, values: Dictionary) -> void:
	sheet.page_info = sheet.page_info.duplicate()
	while sheet.page_info.size() < sheet.pages.size(): sheet.page_info.append({})
	sheet.page_info[page] = sheet.page_info[page].merged(values, true)

## Gives pages, blocks and labels the way to their sheet. Runs before the nets are traced.
static func update_scopes(sheet: Sheet) -> void:
	var labels := sheet.parts().filter(func(p): return p is SheetLabel)
	var all := blocks(sheet)
	if labels.is_empty() and all.is_empty(): return
	var on_page := {}
	for b: SheetBlock in all: on_page.get_or_add(sheet.page_of(b.bounds().get_center()), []).append(b)
	var page_with := {}
	for i in sheet.page_info.size(): if sheet.info(i).get("block"): page_with[sheet.info(i).block] = i
	var scopes := { 0: "/" }
	var todo := [0]
	for i in range(1, sheet.pages.size()):
		if page_with.values().has(i) and all.any(func(b): return b.uuid == sheet.info(i).block): continue
		# On its own. The playground has no block for the sheets that were drawn in the schematic.
		scopes[i] = sheet.info(i).scope if sheet.info(i).get("block") and sheet.info(i).has("scope") else "/%s/" % sheet.pages[i]
		todo.append(i)
	while todo:
		var page: int = todo.pop_back()
		for b: SheetBlock in on_page.get(page, []):
			b.scope = scopes[page] + b.title + "/"
			var inside: int = page_with.get(b.uuid, -1)
			if inside < 0 or scopes.has(inside): continue
			scopes[inside] = b.scope
			if sheet.pages[inside] != b.title: sheet.pages[inside] = b.title
			todo.append(inside)
	for page in scopes: if sheet.info(page).get("scope") != scopes[page]: change_info(sheet, page, { "scope": scopes[page] })
	for l: SheetLabel in labels: l.scope = scopes.get(sheet.page_of(l.position), "/")

## Gives a block a pin for each sheet label inside, and takes away pins without one. Returns what changed.
static func sync_pins(sheet: Sheet, block: SheetBlock) -> Array:
	var page := page_of(sheet, block)
	if page < 0: return [0, 0]
	var inside := {}
	for p in sheet.parts(): if p is SheetLabel and p.kind == "Hierarchical" and sheet.page_of(p.position) == page: inside[p.net] = p.shape
	var kept := block.ports.filter(func(p): return inside.has(p.name))
	var removed := block.ports.size() - kept.size()
	var names := kept.map(func(p): return p.name)
	var added := 0
	for n in inside:
		if n in names: continue
		var side := Pin.Side.RIGHT if inside[n] == "output" else Pin.Side.LEFT
		var at := Vector2(block.block_size.x if side == Pin.Side.RIGHT else 0.0, 20)
		while kept.any(func(p): return p.at.distance_to(at) < 5): at.y += 20
		block.block_size.y = maxf(block.block_size.y, at.y + 20)
		kept.append({ "name": n, "shape": inside[n], "at": at, "side": side })
		added += 1
	block.ports = kept
	block.rebuild()
	sheet.dirty = true
	return [added, removed]

class_name PartsPage
## The parts list as one web page, with a picture of the board that shows where the parts of a line go. It needs no internet:
## the board is in it as numbers, and parts_page.html draws them.

const PAGE := "res://pcb/parts_page.html"

static func text(board: PcbBoard, title: String) -> String:
	var rows := {}
	for ref in board.refs(): rows.get_or_add([board.circuit[ref].value, board.parts[ref].footprint], []).append(ref)
	var list := rows.keys().map(func(r): return { "value": r[0], "footprint": r[1], "refs": rows[r] })
	list.sort_custom(func(a, b): return a.refs.size() > b.refs.size() if a.refs.size() != b.refs.size() else str(a.refs[0]).naturalnocasecmp_to(b.refs[0]) < 0)
	var parts := {}
	var all := Rect2()
	if board.outline: all = PcbBoard.box({ "pts": board.outline, "r": 0.0 })
	for i in board.items:
		if i.kind != "pad" or not i.ref: continue
		parts[i.ref] = parts[i.ref].merge(i.box) if parts.has(i.ref) else i.box
		all = all.merge(i.box) if all.has_area() else i.box
	for ref in parts: if board.parts.has(ref): for line in board.footprint(ref).silk: for p in PcbBoard.points(line): parts[ref] = parts[ref].expand(board.place(ref) * p)
	var sides := []
	for side in [PcbBoard.FRONT, PcbBoard.BACK]:
		var here := board.items.filter(func(i): return i.layers & side)
		sides.append({ "tracks": here.filter(func(i): return i.kind != "pad").map(_shape), "pads": here.filter(func(i): return i.kind == "pad").map(func(i): return _shape(i) + [i.ref]),
			"art": board.art("F.SilkS" if side == PcbBoard.FRONT else "B.SilkS").map(func(a): return [_flat(a[0]), a[1], a[2]]) })
	var data := { "title": title, "id": str(board.refs()).hash(), "rows": list, "box": _rect(all), "edge": ([board.outline] + board.cutouts).filter(func(r): return r.size() > 2).map(_flat),
		"sides": sides, "holes": board.items.filter(func(i): return i.drill > 0).map(_hole.bind(board)), "parts": {} }
	for ref in parts: if board.parts.has(ref): data.parts[ref] = { "side": 1 if board.parts[ref].back else 0, "box": _rect(parts[ref].grow(0.3)) }
	# A value may be any text, also one that would end the script.
	return FileAccess.get_file_as_string(PAGE).replace("DATA</script>", JSON.stringify(data).replace("<", "\\u003c") + "</script>")

static func _rect(r: Rect2) -> Array: return [r.position.x, r.position.y, r.size.x, r.size.y].map(func(v): return snappedf(v, 0.001))
static func _flat(pts: PackedVector2Array) -> Array:
	var out := []
	for p in pts: out.append_array([snappedf(p.x, 0.001), snappedf(p.y, 0.001)])
	return out
static func _shape(i: Dictionary) -> Array: return [_flat(i.shape.pts), i.shape.r]
static func _hole(i: Dictionary, board: PcbBoard) -> Array: return [_flat(BoardPlot.hole(board, i)), i.drill / 2]

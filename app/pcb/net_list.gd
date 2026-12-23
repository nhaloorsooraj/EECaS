extends Tree
## All nets of the board, with their tracks. A click lights one up.

signal picked(net: String)

var _filling := false

func _ready() -> void:
	for c in columns:
		set_column_title(c, ["Net", "Pads", "mm", "Open"][c])
		set_column_title_alignment(c, HORIZONTAL_ALIGNMENT_LEFT)
		set_column_expand(c, c == 0)
		if c: set_column_custom_minimum_width(c, 44)
	item_selected.connect(func(): if not _filling: picked.emit(get_selected().get_text(0)))

func show_board(board: PcbBoard, lit: String) -> void:
	if not is_visible_in_tree(): return
	var nets := {}      # name -> [pads, length, open, vias]
	for i in board.items:
		var net := board.net_name(i)
		if net == "" or net.begins_with("unconnected-("): continue
		var row: Array = nets.get_or_add(net, [0, 0.0, 0, 0])
		match i.kind:
			"pad": row[0] += 1
			"via": row[3] += 1
			"track": row[1] += i.shape.pts[0].distance_to(i.shape.pts[-1])
	for r in board.ratsnest: if nets.has(r[2]): nets[r[2]][2] += 1
	var names := nets.keys()
	names.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	_filling = true
	clear()
	var top := create_item()
	for net in names:
		var row := create_item(top)
		row.set_text(0, net)
		row.set_tooltip_text(0, "%s, %d vias" % [net, nets[net][3]])
		for c in 3: row.set_text(c + 1, "-" if not nets[net][c] else "%.1f" % nets[net][c] if c == 1 else str(nets[net][c]))
		if net == lit: row.select(0)
	_filling = false

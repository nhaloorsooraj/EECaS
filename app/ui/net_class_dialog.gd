extends ConfirmationDialog
## The net classes, and which nets belong to them.

const COLUMNS := { "Name": "name", "Clearance": "clearance", "Track": "track_width", "Via": "via_diameter", "Hole": "via_drill", "Micro-via": "microvia_diameter", "Its hole": "microvia_drill", "Pair width": "diff_pair_width", "Pair gap": "diff_pair_gap" }

var _canvas: SchematicCanvas

func open(canvas: SchematicCanvas) -> void:
	_canvas = canvas
	for i in COLUMNS.size() + 1:
		%Classes.set_column_title(i, (COLUMNS.keys() + ["Wire color"])[i])
		%Classes.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
	for i in 2:
		%Patterns.set_column_title(i, ["Nets, such as GND or /Power/*", "Class"][i])
		%Patterns.set_column_title_alignment(i, HORIZONTAL_ALIGNMENT_LEFT)
	for t: Tree in [%Classes, %Patterns]:
		t.clear()
		t.create_item()
	for c in NetClasses.classes(canvas.sheet): _add_class(c)
	for p in NetClasses.patterns(canvas.sheet): _add_pattern(p.pattern, p.netclass)
	popup_centered()

func _add_class(c: Dictionary) -> void:
	var line: TreeItem = %Classes.create_item()
	line.set_metadata(0, c)
	for i in COLUMNS.size():
		line.set_text(i, str(c.get(COLUMNS.values()[i], NetClasses.NEW[COLUMNS.values()[i]])))
		line.set_editable(i, i > 0 or c.name != NetClasses.DEFAULT)
	var last := COLUMNS.size()
	var color := NetClasses.color(c)
	line.set_text(last, "" if color.a == 0 else color.to_html(false))
	line.set_tooltip_text(last, "Six digits, such as ff8000, or empty for green")
	line.set_editable(last, true)
	_show_color(line)

func _show_color(line: TreeItem) -> void:
	var last := COLUMNS.size()
	if line.get_text(last).is_valid_html_color(): line.set_custom_color(last, Color(line.get_text(last)))
	else: line.clear_custom_color(last)

func _add_pattern(pattern: String, name: String) -> void:
	var line: TreeItem = %Patterns.create_item()
	for i in 2:
		line.set_text(i, [pattern, name][i])
		line.set_editable(i, true)

func _on_class_edited() -> void: _show_color(%Classes.get_edited())
func _on_add_class() -> void:
	var names: Array = %Classes.get_root().get_children().map(func(l): return l.get_text(0))
	var n := 1
	while "Class %d" % n in names: n += 1
	_add_class(NetClasses.NEW.merged({ "name": "Class %d" % n, "priority": names.size() - 1 }, true))
func _on_add_pattern() -> void: _add_pattern("*", %Classes.get_root().get_children()[-1].get_text(0))
func _on_remove_class() -> void: if %Classes.get_selected() and %Classes.get_selected().is_editable(0): %Classes.get_selected().free()
func _on_remove_pattern() -> void: if %Patterns.get_selected(): %Patterns.get_selected().free()

func _on_confirmed() -> void:
	var classes := []
	for line: TreeItem in %Classes.get_root().get_children():
		var c: Dictionary = line.get_metadata(0).duplicate()
		for i in COLUMNS.size():
			var key: String = COLUMNS.values()[i]
			if i == 0: c.name = line.get_text(0).strip_edges()
			elif line.get_text(i).to_float() > 0: c[key] = line.get_text(i).to_float()
		var color := line.get_text(COLUMNS.size()).strip_edges()
		c.schematic_color = NetClasses.color_text(Color(color)) if color.is_valid_html_color() else NetClasses.NEW.schematic_color
		if c.name and not classes.any(func(other): return other.name == c.name): classes.append(c)
	var patterns := []
	for line: TreeItem in %Patterns.get_root().get_children():
		if line.get_text(0).strip_edges(): patterns.append({ "netclass": line.get_text(1).strip_edges(), "pattern": line.get_text(0).strip_edges() })
	_canvas.cancel()
	_canvas.sheet.net_settings = _canvas.sheet.net_settings.merged({ "classes": classes, "netclass_patterns": patterns }, true)
	_canvas.commit()

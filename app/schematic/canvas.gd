class_name SchematicCanvas
extends Control
## The schematic editor: pan, zoom, select, place, move, wire, undo.
## Public functions without arguments are commands that menus and buttons call by name.

signal selection_changed(items: Array)
signal edited
signal cursor_moved(text: String)
signal hint_changed(text: String)
signal tool_changed(tool: String)
signal probes_changed
signal parts_renamed(names: Dictionary)      ## old reference -> new one, also on undo

enum Mode { SELECT, PRESS, FLOAT, SLIDE, END, BOX, WIRE, DRAW, HANDLE }
const GRID := 10.0
## Parts that are tools: another one follows each that is placed.
const PART_TOOLS := { "res://components/gnd.tscn": "Ground", "res://components/power_3v3.tscn": "Power", "res://components/net_label.tscn": "NetLabel" }
const HINTS := {
	Mode.SELECT: "Click a pin to start a wire. Drag parts and wires to move them. Double-click a wire for a junction. Right-drag pans.",
	Mode.FLOAT: "Click to place.  R rotate   X / Y mirror   Esc cancel",
	Mode.DRAW: "Click each point. Lines and areas end with a double click.  Esc cancel",
	Mode.WIRE: "Click to add a corner, click a pin or wire to finish.  / flip corner   Backspace undo   Double-click end   Esc cancel",
}

var sheet: Sheet
## The other drawing of the same circuit. Every step here is made there too, and undone there too.
var twin: SchematicCanvas
var selection: Array = []
var mode := Mode.SELECT: set = _set_mode
var lasso := false           ## the box that selects is drawn by hand
var tool := "Select"              ## what the ribbon shows as pressed

var _zoom := 1.0
var _cursor := Vector2.ZERO       # mouse, in sheet coordinates
var _press_at := Vector2.ZERO     # mouse at button press, on screen
var _pressed_item: Node2D
var _pan_button := 0
var _panned := false
var _segment := -1
var _before := {}
var _end := 0                     # end of the wire being dragged: 0 first, 1 last
var _hovered: Wire
var _anchor := Vector2.ZERO       # last grid point the floating selection was moved to
var _float_new := false           # floating items are not on the sheet's history yet
var _float_held := false          # dropped on button release rather than on a click
var _stretch := true
var _wire_points := PackedVector2Array()
var _wire_horizontal := true
var _keep_wiring := false
var _wiring_bus := false
var _clipboard: Array = []
var _next := Callable()          # puts the next one under the mouse after one was placed
var _tool_name := ""             # the button of the tool that places or draws
var _shape := ""                 # what is drawn: one of Note.SHAPES, or sheet, sheet_pin, junction, highlight
var _shape_points := []
var _handle := -1                # of the sheet symbol that is dragged
var _lit_drawn := -1             # when the nets were traced that are highlighted
var _lit := {}                   # { on: the pin or wire whose net is highlighted }
var _history: Array[PackedScene] = []
var _renames := {}               # step -> the references that changed in it
var _repeat := false
var _looks := {}             # part -> its orientation after the last change
var _step := -1
var _searched := []          # where the mouse was when _found was looked up
var _found := [null, null, null]        # pin, item and junction under the mouse
var _framed := []            # the sheets that have a frame

@onready var view: Node2D = %View
@onready var draft: Line2D = %Draft
@onready var box: Panel = %Box
@onready var tip: Control = %PinTip
@onready var ring: Node2D = %PinRing

# ---- Sheet, undo and redo ----
func show_sheet(new_sheet: Sheet, remember := true) -> void:
	_select([])
	if sheet: sheet.queue_free()
	sheet = new_sheet
	view.add_child(sheet)
	view.move_child(sheet, 1)
	sheet.tidy_wires()
	mode = Mode.SELECT
	if remember: restart_history()

func restart_history() -> void:
	_history = [pack()]
	_step = 0
	_renames.clear()
	_looks = _orientations()

func pack() -> PackedScene:
	var scene := PackedScene.new()
	scene.pack(sheet)
	return scene

func commit() -> void:
	sheet.tidy_wires()
	sheet.prune_junctions()
	selection = selection.filter(func(i): return is_instance_valid(i) and not i.is_queued_for_deletion())
	sheet.dirty = true
	_remember()
	var turns := {}          # part -> how it was turned or mirrored
	for n in _looks: if sheet.has_node("Parts/" + n):
		var by: Transform2D = sheet.get_node("Parts/" + n).orientation() * _looks[n].affine_inverse()
		if not by.is_equal_approx(Transform2D.IDENTITY): turns[n] = by
	_looks = _orientations()
	if twin: twin._follow(sheet, turns)
	edited.emit()

func _remember() -> void:
	_history.resize(_step + 1)
	_history.append(pack())
	_step += 1
	_renames.erase(_step)

func _orientations() -> Dictionary:
	var out := {}
	for p: PartNode in sheet.parts(): out[String(p.name)] = p.orientation()
	return out

func _follow(source: Sheet, turns := {}) -> void:
	_select([])
	for n in turns:
		var part: PartNode = sheet.get_node_or_null("Parts/" + n)
		if not part or not CircuitSync.is_real(part): continue
		selection = [part]
		_stretch = true
		_move_items(Transform2D(0, part.position) * turns[n] * Transform2D(0, -part.position))
	selection = []
	CircuitSync.update(sheet, source)
	sheet.tidy_wires()
	_remember()
	_looks = _orientations()

func undo() -> void: _go_to(_step - 1)
func redo() -> void: _go_to(_step + 1)

func _go_to(step: int) -> void:
	if mode != Mode.SELECT: return cancel()
	if step < 0 or step >= _history.size(): return
	var names := {}
	if step == _step + 1: names = _renames.get(step, {})
	elif step == _step - 1: for old in _renames.get(_step, {}): names[_renames[_step][old]] = old
	for canvas: SchematicCanvas in [self, twin]:
		if not canvas: continue
		canvas._step = step
		canvas._restore()
	if names: parts_renamed.emit(names)
	edited.emit()

## Gives parts other references: old one -> new one. False if nothing was changed.
func rename_parts(names: Dictionary) -> bool:
	var refs := {}
	for p in CircuitSync.real_parts(sheet).values(): refs[p.package_ref()] = true
	var wanted := {}
	for old in names: if refs.has(old) and names[old] != old: wanted[old] = names[old]
	var used := {}
	for ref in refs: used[wanted.get(ref, ref)] = true
	if wanted.is_empty(): return false
	if used.size() < refs.size() or wanted.values().any(func(n): return n == "" or n != n.validate_node_name() or n[-1] not in "0123456789"):
		hint_changed.emit("Every part needs a reference of its own, such as R1")
		return false
	for canvas: SchematicCanvas in [self, twin]:
		if not canvas: continue
		canvas.sheet.rename_parts(wanted)
		canvas._looks = canvas._orientations()
	commit()
	for canvas: SchematicCanvas in [self, twin]: if canvas: canvas._renames[_step] = wanted
	parts_renamed.emit(wanted)
	selection_changed.emit(selection)
	return true

## Rebuilds the sheet from history; firmware and code are not part of undo (see Board).
func _restore() -> void:
	_select([])
	_lit = {}
	var fresh: Sheet = _history[_step].instantiate()
	sheet.free()
	sheet = fresh
	view.add_child(sheet)
	view.move_child(sheet, 1)

## Shows the parts again after one of their components was changed.
func reload_parts() -> void:
	cancel()
	_restore()

## Every sheet, ready to be written to a file.
func plots() -> Array:
	%DrawingSheet.show_pages(sheet)
	return SheetPlot.pages(sheet, %DrawingSheet)

# ---- View ----
func zoom_in() -> void: _zoom_at(size / 2, 1.25)
func zoom_out() -> void: _zoom_at(size / 2, 0.8)
func zoom_actual_size() -> void: _zoom_at(size / 2, 1.0 / _zoom)

## Brings a point of the sheet to the middle.
func show_point(at: Vector2) -> void:
	view.position = size / 2 - at * _zoom
	_update_view()

func zoom_to_fit() -> void:
	var items := sheet.items_on(page()) if sheet.pages.size() > 1 else sheet.items()
	if items.is_empty(): return
	var area: Rect2 = items[0].bounds()
	for i in items: area = area.merge(i.bounds())
	area = area.grow(50)
	_zoom = clampf(minf(size.x / area.size.x, size.y / area.size.y), 0.05, 2.0)
	view.position = size / 2 - area.get_center() * _zoom
	_update_view()

# ---- Sheets of the drawing ----
func page() -> int: return sheet.page_of((size / 2 - view.position) / _zoom)

func show_page(index: int) -> void:
	var area := sheet.page_area(index).grow(20)
	_zoom = clampf(minf(size.x / area.size.x, size.y / area.size.y), 0.05, 2.0)
	show_point(area.get_center())

func add_sheet() -> void:
	cancel()
	sheet.pages.append("Sheet %d" % (sheet.pages.size() + 1))
	commit()
	show_page(sheet.pages.size() - 1)

func rename_sheet(index: int, title: String) -> void:
	if title.strip_edges() == "": return
	sheet.pages[index] = title.strip_edges()
	var block := Hierarchy.block_of(sheet, index)
	if block:
		block.title = sheet.pages[index].replace("/", "_")
		block.refresh()
	commit()

## False if there is something on it.
func remove_sheet(index: int) -> bool:
	cancel()
	if not sheet.remove_page(index): return false
	commit()
	show_page(mini(index, sheet.pages.size() - 1))
	return true

func toggle_grid() -> void:
	%Grid.material.set_shader_parameter("show_grid", not %Grid.material.get_shader_parameter("show_grid"))

func toggle_drawing_sheet() -> void: %DrawingSheet.visible = not %DrawingSheet.visible

func _zoom_at(at: Vector2, factor: float) -> void:
	var before := _zoom
	_zoom = clampf(_zoom * factor, 0.05, 5.0)
	view.position = at + (view.position - at) * (_zoom / before)
	_update_view()

func _update_view() -> void:
	view.scale = Vector2.ONE * _zoom
	ring.scale = Vector2.ONE / _zoom
	%Grid.material.set_shader_parameter("origin", view.position)
	%Grid.material.set_shader_parameter("zoom", _zoom)
	%Grid.material.set_shader_parameter("canvas_size", size)
	_report_cursor()

func _report_cursor() -> void:
	var at := _snap(_cursor)
	if is_visible_in_tree(): cursor_moved.emit("X %d   Y %d      Grid %d      Zoom %d%%" % [at.x, at.y, GRID, roundi(_zoom * 100)])

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and is_node_ready(): _update_view()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and is_node_ready() and sheet:
		if not is_visible_in_tree(): return cancel()
		mode = mode
		_report_cursor()
		selection_changed.emit(selection)
	elif what == NOTIFICATION_PREDELETE:
		for n in _clipboard: n.free()

# ---- Selection commands ----
func select_all() -> void: _select(sheet.items())
func rotate_left() -> void: _transform_selection(Transform2D(-PI / 2, Vector2.ZERO))
func rotate_right() -> void: _transform_selection(Transform2D(PI / 2, Vector2.ZERO))
func mirror_horizontal() -> void: _transform_selection(Transform2D.FLIP_X)
func mirror_vertical() -> void: _transform_selection(Transform2D.FLIP_Y)

func delete_selected() -> void:
	if mode == Mode.FLOAT: return cancel()
	if selection.is_empty(): return
	var doomed := selection
	_select([])
	var kept := PackedStringArray()
	for i in doomed:
		if i is SheetBlock:       # its sheet goes with it, unless something is on it
			var inside := Hierarchy.page_of(sheet, i)
			if inside >= 0 and sheet.remove_page(inside): continue
			if inside >= 0: kept.append(sheet.pages[inside])
		sheet.remove(i)
	commit()
	if kept: hint_changed.emit("The sheet %s is still there, as it is not empty" % ", ".join(kept))

func copy() -> void:
	for n in _clipboard: n.free()
	_clipboard = selection.map(func(n): return n.duplicate())

func cut() -> void:
	copy()
	delete_selected()

func paste() -> void:
	if _clipboard: _float_new_items(_clipboard.map(func(n): return n.duplicate()))

func duplicate_selected() -> void:
	if selection and mode == Mode.SELECT: _float_new_items(selection.map(func(n): return n.duplicate()))

## Moves the selection and leaves its wires behind.
func move_selection() -> void: _float(false)
## Moves the selection and stretches its wires.
func drag_selection() -> void: _float(true)

## Puts a new part under the mouse. Buttons can call it with a component's path.
## `again`: another one follows after each, until Esc.
func place_part(path: String, again := false) -> void:
	var part: PartNode = load(path).instantiate()
	if sheet.schematic and part.symbol:
		path = part.symbol
		part.free()
		part = load(path).instantiate()
	_float_new_items([part])
	_repeat = again

## One after the other: the next one is under the mouse as soon as one was placed, until Esc.
func place_parts(paths: Array) -> void:
	if paths.is_empty(): return
	place_part(paths[0])
	if paths.size() > 1: _next = place_parts.bind(paths.slice(1))

func draw_wire() -> void:
	cancel()
	_keep_wiring = true
	_wire_points.clear()
	mode = Mode.WIRE
	grab_focus()

func draw_bus() -> void:
	draw_wire()
	_wiring_bus = true

func cancel() -> void:
	_repeat = false
	_next = Callable()
	_tool_name = ""
	_shape = ""
	_wiring_bus = false
	_keep_wiring = false
	if mode in [Mode.FLOAT, Mode.SLIDE, Mode.END, Mode.HANDLE]: _restore()
	mode = Mode.SELECT

func _select(items: Array) -> void:
	for i in selection: if is_instance_valid(i): i.selected = false
	selection = items
	for i in selection: i.selected = true
	if is_visible_in_tree(): selection_changed.emit(selection)

## Selects the parts with these references.
func selected_parts() -> Array: return selection.filter(func(i): return i is PartNode).map(func(i): return String(i.name))
func select_parts(names: Array) -> void: _select(sheet.parts().filter(func(p): return String(p.name) in names))

func _transform_selection(t: Transform2D) -> void:
	if selection.is_empty(): return
	var centre := _snap(_anchor if mode == Mode.FLOAT else _selection_bounds().get_center())
	if selection.size() == 1 and (selection[0] is PartNode or selection[0] is Note): centre = selection[0].position
	_move_items(Transform2D(0, centre) * t * Transform2D(0, -centre))
	if mode == Mode.SELECT: commit()

func _selection_bounds() -> Rect2:
	var r: Rect2 = selection[0].bounds()
	for i in selection: r = r.merge(i.bounds())
	return r

func _move_items(t: Transform2D) -> void:
	var moves := {}
	for i in selection:
		if i is Wire:
			i.points = t * i.points
			i.selected = true
			continue
		if i is Junction or i is Note:
			i.position = (t * i.position).round()
			if i is Note and not Transform2D(t.x, t.y, Vector2.ZERO).is_equal_approx(Transform2D.IDENTITY): i.turn(Transform2D(t.x, t.y, Vector2.ZERO))
			continue
		var before: Array = i.pins.values().map(func(p): return p.sheet_position())
		if i is SheetBlock: i.position = t * i.bounds().get_center() - i.block_size / 2       # KiCad does not turn them either
		else: i.transform = t * i.transform
		i.position = i.position.round()
		var after: Array = i.pins.values().map(func(p): return p.sheet_position())
		for k in before.size(): moves[Sheet._key(before[k])] = after[k]
	if _stretch: sheet.follow(moves, selection)
	sheet.dirty = true

# ---- Floating items: placing, pasting and moving are the same thing ----
func _float_new_items(items: Array) -> void:
	cancel()
	for i in items:
		if i is PartNode: sheet.add_part(i)
		else: sheet.adopt(i)
	_select(items)
	_float(false)
	_float_new = true
	var start := _selection_bounds().get_center()
	if items.size() == 1 and items[0] is PartNode: start = items[0].position
	_anchor = _snap(start)
	_float_to(_cursor)

func _float(stretch: bool) -> void:
	if selection.is_empty(): return
	_stretch = stretch
	_float_new = false
	_float_held = false
	_anchor = _snap(_cursor)
	mode = Mode.FLOAT
	grab_focus()

func _float_to(at: Vector2) -> void:
	var to := _snap(at)
	if to == _anchor: return
	_move_items(Transform2D(0, to - _anchor))
	_anchor = to

func _drop() -> void:
	var again := ""
	var stay := _repeat
	var next := _next
	if _float_new and selection.size() == 1 and (stay or Input.is_key_pressed(KEY_SHIFT)) and not selection[0] is KicadPart: again = selection[0].scene_file_path
	_stretch = true
	mode = Mode.SELECT
	commit()
	if next: next.call()
	elif again and selection[0] is PartNode: place_part(again, stay)

# ---- Labels, marks and drawings ----
## Floats an item under the mouse, and another one after it was placed, until Esc.
func _place_again(button: String, make: Callable) -> void:
	_float_new_items([make.call()])
	_tool_name = button
	_next = _place_again.bind(button, make)

func place_no_connect() -> void: _place_again("NoConnect", Note.make.bind("no_connect", [Vector2.ZERO]))

func place_bus_entry() -> void:
	_place_again("BusEntry", func() -> Wire:
		var entry: Wire = Sheet.WIRE.instantiate()
		entry.points = [Vector2.ZERO, Vector2(20, -20)]
		return entry)

func place_label() -> void: _ask_label("Local", "Name on this sheet")
func place_global_label() -> void: _ask_label("Global", "Name on all sheets")
func place_sheet_label() -> void: _ask_label("Hierarchical", "Name of the pin on the sheet symbol")

func _ask_label(kind: String, question: String) -> void:
	cancel()
	%Ask.ask(question, "", false, func(text): _place_label(kind, text))

func _place_label(kind: String, text: String) -> void:
	var label: SheetLabel = load("res://schematic/sheet_label.tscn").instantiate()
	label.kind = kind
	label.net = text
	_float_new_items([label])
	_tool_name = "Label"
	_next = _place_label.bind(kind, count_up(text))

## D0 becomes D1. A name without a number at its end stays.
static func count_up(text: String) -> String:
	var number := text.substr(text.rstrip("0123456789").length())
	return text.trim_suffix(number) + str(number.to_int() + 1).pad_zeros(number.length()) if number else text

func place_class_label() -> void:
	cancel()
	%Ask.ask("Net class of the wire", "", false, func(text): _place_again("Label", Note.make.bind("netclass_flag", [Vector2.ZERO], text)))

func add_text() -> void:
	cancel()
	%Ask.ask("Text", "", true, func(text): _place_again("Draw", Note.make.bind("text", [Vector2.ZERO], text)))

func add_picture() -> void:
	cancel()
	%PictureDialog.popup_centered()

func _on_picture_chosen(path: String) -> void:
	var image := Image.load_from_file(path)
	if not image:
		hint_changed.emit("%s is not a picture" % path.get_file())
		return
	_place_again("Draw", Note.make.bind("image", [Vector2.ZERO], Marshalls.raw_to_base64(image.save_png_to_buffer())))

func place_junction() -> void: _draw_shape("Junction", "junction")
func highlight_net() -> void: _draw_shape("Highlight", "highlight")
func voltage_probe() -> void: _probe("V", "Click a wire or a pin. A click on a probe's box removes it.  Esc ends")
func voltage_difference_probe() -> void: _probe("D", "Click the point to measure, then the one to compare with.  Esc ends")
func current_probe() -> void: _probe("I", "Click the pin of a part that the current goes into, or a part.  Esc ends")
func power_probe() -> void: _probe("P", "Click a part.  Esc ends")
func remove_probes() -> void:
	cancel()
	if sheet.probes.is_empty(): return
	sheet.probes = []
	commit()
	probes_changed.emit()

func _probe(kind: String, hint: String) -> void:
	_draw_shape("Probes", "probe " + kind)
	hint_changed.emit(hint)

func _place_probe(kind: String) -> void:
	var there: int = %Probes.index_at(_cursor)
	if there >= 0 and _shape_points.is_empty():
		sheet.probes = sheet.probes.filter(func(p): return p != sheet.probes[there])
	else:
		if sheet.dirty: sheet.trace_nets()
		var pin := _pin_at(_cursor)
		var on := sheet.wires().filter(func(w): return w.segment_at(_cursor, 7 / _zoom) >= 0)
		var part: PartNode = pin.part() if pin else null
		if not pin and kind in ["I", "P"]:
			for p: PartNode in sheet.parts(): if not p.is_drawn_only() and p.bounds().has_point(_cursor): part = p
			if part and kind == "I" and part.pins: pin = part.pins.values()[0]
		if kind in ["V", "D"] and not pin and on.is_empty() or kind in ["I", "P"] and (not part or part.is_drawn_only()):
			hint_changed.emit("There is no wire or pin here" if kind in ["V", "D"] else "There is no part here")
			return
		_shape_points.append({ "at": on[-1].closest(_cursor) if on and not pin else _cursor, "ref": String(part.name) if part else "", "pin": String(pin.name) if pin else "" })
		if _shape_points.size() < (2 if kind == "D" else 1): return
		sheet.probes = sheet.probes + [{ "kind": kind, "points": _shape_points.duplicate(true) }]
	_shape_points.clear()
	commit()
	probes_changed.emit()

func draw_sheet() -> void: _draw_shape("SheetSymbol", "sheet")
func place_sheet_pin() -> void: _draw_shape("SheetSymbol", "sheet_pin")
func add_lines() -> void: _draw_shape("Draw", "polyline")
func add_polygon() -> void: _draw_shape("Draw", "polygon")
func add_rectangle() -> void: _draw_shape("Draw", "rectangle")
func add_circle() -> void: _draw_shape("Draw", "circle")
func add_ellipse() -> void: _draw_shape("Draw", "ellipse")
func add_arc() -> void: _draw_shape("Draw", "arc")
func add_curve() -> void: _draw_shape("Draw", "bezier")
func add_text_box() -> void: _draw_shape("Draw", "text_box")
func add_table() -> void: _draw_shape("Draw", "table")
func add_rule_area() -> void: _draw_shape("Draw", "rule_area")

func _draw_shape(button: String, shape: String) -> void:
	cancel()
	_select([])
	_tool_name = button
	_shape = shape
	_shape_points.clear()
	mode = Mode.DRAW
	grab_focus()

func _click_shape(double: bool) -> void:
	if _shape.begins_with("probe "): return _place_probe(_shape.get_slice(" ", 1))
	var at := _snap(_cursor)
	match _shape:
		"junction":
			var pin := _pin_at(_cursor)
			if pin: at = pin.sheet_position()
			if sheet.junction_at(at) or not sheet.wires().any(func(w): return w.segment_at(at) >= 0):
				hint_changed.emit("A junction goes on a wire")
				return
			sheet.add_junction(at)
			return commit()
		"highlight": return _light_net(_cursor)
		"sheet_pin":
			var there := Hierarchy.blocks(sheet).filter(func(b): return b.bounds().grow(8).has_point(_cursor))
			if there.is_empty():
				hint_changed.emit("Click the edge of a sheet symbol")
				return
			%Ask.ask("Name of the pin", "", false, func(text): _add_sheet_pin(there[-1], at, text))
			return
	var needed: int = Note.SHAPES.get(_shape, 2)
	var closing: bool = needed == 0 and _shape_points.size() > 1 and (double or _shape != "polyline" and at == _shape_points[0])
	if not closing or at not in _shape_points: 
		if _shape_points and at == _shape_points[-1]: return
		_shape_points.append(at)
	if closing or needed and _shape_points.size() == needed: _finish_shape()
	_update_shape()

func _finish_shape() -> void:
	var points := _shape_points.duplicate()
	_shape_points.clear()
	var area := Rect2(points[0], Vector2.ZERO).expand(points[-1])
	if _shape in ["rectangle", "ellipse", "text_box", "table", "sheet"] and minf(area.size.x, area.size.y) < GRID: return
	match _shape:
		"sheet": %Ask.ask("Name of the sheet", "", false, _add_block.bind(area))
		"text_box": %Ask.ask("Text", "", true, func(text): _add_note(Note.make("text_box", points, text)))
		"polygon", "rule_area": if points.size() > 2: _add_note(Note.make(_shape, points))
		_: _add_note(Note.make(_shape, points))

func _add_note(note: Note) -> void:
	sheet.take(note)
	commit()

func _add_block(title: String, area: Rect2) -> void:
	Hierarchy.add(sheet, area, title.replace("/", "_"))
	commit()

func _add_sheet_pin(block: SheetBlock, at: Vector2, title: String) -> void:
	if not is_instance_valid(block) or block.ports.any(func(p): return p.name == title): return
	block.ports = block.ports + [{ "name": title, "shape": "bidirectional", "at": Vector2.ZERO, "side": 0 }]
	block.drag_handle(block.ports.size() - 1, at)
	commit()

## The pins of the selected sheet symbols, or else of all, become those of the sheet labels inside.
func update_sheet_pins() -> void:
	var chosen := selection.filter(func(i): return i is SheetBlock)
	cancel()
	var count := [0, 0]
	for b in chosen if chosen else Hierarchy.blocks(sheet):
		var changed := Hierarchy.sync_pins(sheet, b)
		for i in 2: count[i] += changed[i]
	if count != [0, 0]: commit()
	hint_changed.emit("Sheet pins: %d added, %d removed" % count)

## What is drawn so far, up to the mouse.
func _update_shape() -> void:
	for old in %ShapeDraft.get_children(): old.free()
	if mode != Mode.DRAW or _shape_points.is_empty() or _shape.begins_with("probe "): return
	var points := _shape_points.duplicate()
	if _snap(_cursor) != points[-1]: points.append(_snap(_cursor))
	if points.size() < 2: return
	var shape: String = { "sheet": "rectangle", "text_box": "rectangle", "table": "rectangle", "polygon": "polyline", "rule_area": "polyline" }.get(_shape, _shape)
	%ShapeDraft.add_child(Note.make(shape, points))

## Highlights the net under this point, or none.
func _light_net(at: Vector2) -> void:
	if sheet.dirty: sheet.trace_nets()
	var pin := _pin_at(at)
	var hit := sheet.wires().filter(func(w): return w.segment_at(at, 7 / _zoom) >= 0)
	var net: int = pin.net if pin else hit[-1].net if hit else -1
	# Net numbers change with every edit, a pin or wire on it does not.
	_lit = { "on": pin if pin else hit[-1] } if net >= 0 else {}
	_show_lit()
	var pins_on := sheet.pins().filter(func(p): return p.net == net and not p.part().is_drawn_only())
	hint_changed.emit("%s: %d pins, %s" % [sheet.net_title(net), pins_on.size(), ", ".join(pins_on.slice(0, 12).map(func(p): return "%s.%s" % [p.part().name, p.number if p.number else String(p.name)]))] if net >= 0 else HINTS[Mode.SELECT])

func _show_lit() -> void:
	_lit_drawn = sheet._traced
	var on = _lit.get("on")
	var net: int = on.net if on and is_instance_valid(on) else -1
	for w: Wire in sheet.wires(): w.lit = net >= 0 and w.net == net

# ---- Wires ----
func _start_wire(at: Vector2, horizontal := true) -> void:
	_select([])
	_wire_points = [at]
	_wire_horizontal = horizontal
	mode = Mode.WIRE
	_update_draft()

func _route(to: Vector2) -> PackedVector2Array:
	var last := _wire_points[-1]
	return _wire_points + PackedVector2Array([Vector2(to.x, last.y) if _wire_horizontal else Vector2(last.x, to.y), to])

func _update_draft() -> void:
	draft.points = Wire.straight(_route(_snap(_cursor))) if _wire_points else PackedVector2Array()

func _click_wire() -> void:
	var pin := _pin_at(_cursor)
	var at := pin.sheet_position() if pin else _snap(_cursor)
	if _wire_points.is_empty():
		return _start_wire(at, not pin or absf((pin.part().orientation() * Pin.DIRECTIONS[pin.side]).x) > 0.5)
	if at.distance_to(_wire_points[-1]) < 1.0: return
	_wire_points = _route(at)
	_wire_horizontal = not _wire_horizontal
	if _wiring_bus: return
	if pin or sheet.junction_at(at) or sheet.bus_at(at) or sheet.wires().any(func(w): return w.segment_at(at) >= 0): _finish_wire()

func _finish_wire() -> void:
	if _wire_points.size() > 1:
		if _wiring_bus: sheet.add_bus(_wire_points)
		else: _name_from_bus(sheet.add_wire(_wire_points))
	_wire_points.clear()
	mode = Mode.WIRE if _keep_wiring else Mode.SELECT
	commit()

## A wire that was drawn to a bus takes the next free name of it.
func _name_from_bus(wire: Wire) -> void:
	for i in 2:
		var end: Vector2 = wire.ends()[i]
		var bus := sheet.bus_at(end)
		if not bus: continue
		sheet.trace_nets()
		if sheet.parts().any(func(p): return p.net_name() in bus.names() and p.pins.values()[0].net == wire.net): return
		var free := sheet.free_name(bus)
		if free == "": return
		var label: PartNode = load("res://components/net_label.tscn").instantiate()
		label.net = free
		sheet.add_part(label)
		# On the other side of the bus, so that it does not cover the wire.
		if end.x < (wire.points[1] if i == 0 else wire.points[-2]).x: label.transform = Transform2D.FLIP_X
		label.position = end - label.transform.basis_xform(label.pins["1"].position)
		return

## Puts a junction on a wire, or takes it away again.
func _toggle_junction(wire: Wire) -> void:
	var i := wire.segment_at(_cursor, 8 / _zoom)
	var at := _snap(_cursor)
	at = Geometry2D.get_closest_point_to_segment(at, wire.points[i], wire.points[i + 1])
	var there := sheet.junction_at(at)
	if there: sheet.remove(there)
	else: sheet.add_junction(at)
	mode = Mode.SELECT
	commit()

# ---- Mouse and keys ----
func _set_mode(m: Mode) -> void:
	mode = m
	if m != Mode.WIRE: _wire_points.clear()
	draft.visible = m == Mode.WIRE
	_update_draft()
	if m != Mode.DRAW: _shape_points.clear()
	_update_shape()
	box.visible = m == Mode.BOX and not lasso
	%Lasso.visible = m == Mode.BOX and lasso
	mouse_default_cursor_shape = { Mode.FLOAT: CURSOR_MOVE, Mode.WIRE: CURSOR_CROSS, Mode.DRAW: CURSOR_CROSS }.get(m, CURSOR_ARROW)
	if is_visible_in_tree(): hint_changed.emit(HINTS.get(m, HINTS[Mode.SELECT]))

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion: _mouse_moved(event)
	elif event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom_at(event.position, Settings.zoom(true))
			MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom_at(event.position, Settings.zoom(false))
			MOUSE_BUTTON_LEFT:
				if event.pressed: _left_pressed(event)
				else: _left_released()
			MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
				if event.pressed:
					_panned = false
					_press_at = event.position
				elif event.button_index == MOUSE_BUTTON_RIGHT and not _panned: _open_menu()
				_pan_button = event.button_index if event.pressed else 0
	elif event is InputEventPanGesture:
		view.position -= event.delta * 20
		_update_view()
	elif event is InputEventMagnifyGesture: _zoom_at(event.position, event.factor)

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or not is_visible_in_tree(): return
	match event.keycode:
		KEY_ESCAPE:
			if mode == Mode.DRAW and _shape_points:       # the first Esc only drops the shape
				_shape_points.clear()
				return _update_shape()
			if mode == Mode.SELECT or _shape == "highlight":
				_select([])
				if mode == Mode.SELECT: lasso = false
				_lit = {}
				_show_lit()
			cancel()
		KEY_SLASH: if mode == Mode.WIRE: _wire_horizontal = not _wire_horizontal
		KEY_BACKSPACE: if mode == Mode.WIRE and _wire_points: _wire_points.resize(maxi(1, _wire_points.size() - 2))
	_update_draft()

func _mouse_moved(event: InputEventMouseMotion) -> void:
	if _pan_button:
		_panned = _panned or event.position.distance_to(_press_at) > 4
		if _panned: view.position += event.relative
		return _update_view()
	_cursor = view.transform.affine_inverse() * event.position
	_report_cursor()
	match mode:
		Mode.PRESS:
			if event.position.distance_to(_press_at) > 4: _start_drag()
		Mode.FLOAT: _float_to(_cursor)
		Mode.SLIDE:
			sheet.restore_wiring(_before)      # always from the start, so wires on the way are not picked up
			sheet.slide_wire(_pressed_item, _segment, _snap(_cursor))
		Mode.END:
			_pressed_item.move_end(_end == 0, _snap(_cursor))
			sheet.dirty = true
		Mode.BOX when lasso: %Lasso.points = Lasso.add(%Lasso.points, event.position, 1.0)
		Mode.BOX:
			box.position = _press_at.min(event.position)
			box.size = (event.position - _press_at).abs()
		Mode.WIRE: _update_draft()
		Mode.DRAW: _update_shape()
		Mode.HANDLE:
			sheet.follow(_pressed_item.drag_handle(_handle, _snap(_cursor)))
			sheet.dirty = true

func _left_pressed(event: InputEventMouseButton) -> void:
	grab_focus()
	_press_at = event.position
	_cursor = view.transform.affine_inverse() * event.position
	if mode == Mode.FLOAT: return _drop()
	if mode == Mode.DRAW: return _click_shape(event.double_click)
	if mode == Mode.WIRE:
		# A double click on a junction removes it: the first click only started a wire there.
		if event.double_click and _wire_points.size() == 1 and not _keep_wiring and not _pin_at(_cursor):
			var dot := sheet.junction_at(_wire_points[0])
			if dot:
				sheet.remove(dot)
				mode = Mode.SELECT
				return commit()
		_click_wire()
		if event.double_click and mode == Mode.WIRE and _wire_points.size() > 1: _finish_wire()
		return
	if _pin_at(_cursor) or _junction_under_mouse(): return _click_wire()
	_pressed_item = _item_at(_cursor)
	if not _pressed_item:
		box.size = Vector2.ZERO
		mode = Mode.BOX
		%Lasso.points = PackedVector2Array([event.position])
		return
	if event.double_click and _pressed_item is SheetBlock:
		for i in sheet.pages.size(): if sheet.info(i).get("block") == _pressed_item.uuid: return show_page(i)
	if event.double_click and _pressed_item is Wire and not _pressed_item is Bus: return _toggle_junction(_pressed_item)
	if event.shift_pressed or event.ctrl_pressed:
		return _select(selection.filter(func(i): return i != _pressed_item) if _pressed_item.selected else selection + [_pressed_item])
	if not _pressed_item.selected: _select([_pressed_item])
	if _can_operate(): _pressed_item.on_press()
	mode = Mode.PRESS

func _start_drag() -> void:
	if _can_operate(): _pressed_item.on_release()
	if _pressed_item is Wire and selection.size() == 1:
		var at := view.transform.affine_inverse() * _press_at
		var joined := [] if _pressed_item is Bus else sheet.joined_ends(_pressed_item)
		for i in 2:
			if i in joined or at.distance_to(_pressed_item.ends()[i]) > 8 / _zoom: continue
			_end = i
			mode = Mode.END
			return
		if not _pressed_item is Bus and not sheet.is_loose(_pressed_item):
			_segment = _pressed_item.segment_at(at, 8 / _zoom)
			_before = sheet.wiring()
			mode = Mode.SLIDE
			return
	if _pressed_item is SheetBlock:
		_handle = _pressed_item.handle_at(view.transform.affine_inverse() * _press_at)
		if _handle != -1:
			mode = Mode.HANDLE
			return
	_float(true)
	_float_held = true
	_anchor = _snap(view.transform.affine_inverse() * _press_at)

func _left_released() -> void:
	match mode:
		Mode.PRESS:
			mode = Mode.SELECT
			if _can_operate():
				var before: Array = _pressed_item.field_values()
				_pressed_item.on_release()
				_pressed_item.on_click()
				if before != _pressed_item.field_values(): commit()
		Mode.FLOAT: if _float_held: _drop()
		Mode.SLIDE, Mode.END, Mode.HANDLE: _drop()
		Mode.BOX:
			mode = Mode.SELECT
			# Left to right takes what is fully inside, right to left whatever it touches.
			var area := view.transform.affine_inverse() * box.get_rect()
			var inside := _cursor.x > (view.transform.affine_inverse() * _press_at).x
			if lasso:
				var line: PackedVector2Array = view.transform.affine_inverse() * %Lasso.points
				var caught := sheet.items().filter(func(i): return Lasso.takes(line, i.points if i is Wire else PcbBoard.closed(PcbBoard.corners(i.bounds()))))
				return _select(selection + caught.filter(func(i): return i not in selection) if Input.is_key_pressed(KEY_SHIFT) else caught)
			var hit := sheet.items().filter(func(i): return area.encloses(i.bounds()) if inside else area.intersects(i.bounds().grow(0.5)))
			_select(selection + hit.filter(func(i): return i not in selection) if Input.is_key_pressed(KEY_SHIFT) else hit)

## Buttons and switches work in the playground only.
func _can_operate() -> bool: return _pressed_item is PartNode and not sheet.schematic

func _open_menu() -> void:
	if mode != Mode.SELECT: return cancel()
	var item := _item_at(_cursor)
	if item and not item.selected: _select([item])
	var menu: PopupMenu = %ItemMenu if item else %SheetMenu
	menu.position = Vector2i(get_screen_transform() * get_local_mouse_position())
	menu.popup()

func _process(_dt: float) -> void:
	if not is_visible_in_tree(): return
	var now: String = _tool_name if _tool_name and mode in [Mode.FLOAT, Mode.DRAW] else "Bus" if _wiring_bus else "Wire" if _keep_wiring else PART_TOOLS.get(selection[0].scene_file_path, "Select") if _repeat and selection else "Lasso" if lasso else "Select"
	if now != tool:
		tool = now
		tool_changed.emit(now)
	if sheet and sheet.schematic: sheet.show_plain()
	if sheet and _lit and not sheet.dirty and _lit_drawn != sheet._traced: _show_lit()
	if sheet and _framed != [sheet.pages, sheet.page_info, sheet.frame, sheet]:
		_framed = [sheet.pages.duplicate(), sheet.page_info, sheet.frame, sheet]
		%DrawingSheet.show_pages(sheet)
	# A search through a large drawing takes longer than a frame should, so only when something moved.
	var inside := Rect2(Vector2.ZERO, size).has_point(get_local_mouse_position())
	var now_at := [_cursor, mode, _zoom, inside, sheet, sheet._traced if sheet else 0]
	if now_at != _searched or sheet and sheet.dirty or _found.any(func(i): return i != null and not is_instance_valid(i)):
		_searched = now_at
		var near := _pin_at(_cursor) if sheet and mode in [Mode.SELECT, Mode.WIRE] and inside else null
		_found = [near, _item_at(_cursor) if sheet and mode == Mode.SELECT and not near else null,
			_junction_under_mouse() if sheet and not near and mode in [Mode.SELECT, Mode.WIRE] else null]
	var pin: Pin = _found[0]
	_hover(_found[1] as Wire)
	tip.visible = pin != null
	var dot: Junction = _found[2]
	ring.visible = pin != null or dot != null
	if dot: ring.position = dot.position
	if not pin: return
	ring.position = pin.sheet_position()
	%PinTipLabel.text = "%s   %s" % [pin.label if pin.label else String(pin.name), sheet.net_title(pin.net)] if sheet.schematic else pin.describe()
	tip.reset_size()
	tip.position = (view.transform * ring.position + Vector2(14, -14 - tip.size.y)).clamp(Vector2.ZERO, size - tip.size)

func _hover(wire: Wire) -> void:
	if is_instance_valid(_hovered) and _hovered != wire: _hovered.hovered = false
	_hovered = wire
	if wire: wire.hovered = true
	if mode == Mode.SELECT: mouse_default_cursor_shape = CURSOR_POINTING_HAND if wire else CURSOR_ARROW

# ---- What is under the mouse ----
func _snap(p: Vector2) -> Vector2: return p.snappedf(GRID)

func _pin_at(at: Vector2) -> Pin:
	var best: Pin = null
	var reach := clampf(8 / _zoom, 4, 12)
	for pin in sheet.pins():
		var d := pin.sheet_position().distance_to(at)
		if d < reach:
			reach = d
			best = pin
	return best

func _junction_under_mouse() -> Junction:
	for j in sheet.junctions(): if j.position.distance_to(_cursor) < clampf(7 / _zoom, 4, 8): return j
	return null

func _item_at(at: Vector2) -> Node2D:
	var dot := _junction_under_mouse()
	if dot: return dot
	# The wire right under the mouse, or else one close to it. The one drawn last is on top.
	var wires := sheet.buses() + sheet.wires()
	wires.reverse()
	for reach in [1.5, 7 / _zoom]:
		for w in wires: if w.segment_at(at, reach) >= 0: return w
	var found := sheet.parts().filter(func(p): return p.bounds().grow(5 if p is SheetBlock else 0).has_point(at))
	if found: return found.back()
	var notes := sheet.notes().filter(func(n): return n.is_hit(at, 7 / _zoom))
	return notes.back() if notes else null

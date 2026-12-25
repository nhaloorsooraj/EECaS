class_name PcbEditor
extends HSplitContainer
## The PCB tab: the board, its tools, and a panel with the selected part, the rules and the rule check.

signal edited
signal said(message: String)
signal footprint_requested(footprint: Dictionary)

## The same window makes footprints: then it has pads in place of tracks, see FootprintEditor.
@export var for_footprint := false

const TOOLS := ["Select", "Track", "Via", "Area", "Outline", "Pair", "Length", "Draw", "Measure", "Light", "Delete", "Origin", "Pad"]
const OF_BOARD := ["Track", "Pair", "Length", "Via", "Outline", "AutoRoute", "Corners", "Light", "Layer", "Origin", "Separator1", "Check", "Gerber", "Separator3"]
## The buttons that draw, and the shapes in their lists.
const SHAPES := { "Draw": ["line", "rect", "circle", "arc", "poly", "curve", "point"], "Text": ["text", "text_box", "table", "barcode"], "Dimension": ["orthogonal", "aligned", "center", "radial", "leader"] }
const WAYS := ["shove", "walk", "mark"]             ## what a new track does with others
const TUNES := ["tune", "tunepair", "tuneskew"]
const NUMBERS := ["track", "power", "clearance", "via", "drill", "uvia", "uvia_drill", "pair", "pair_gap", "length", "wave", "wave_gap"]
const JOINS := ["thermal", "thru_hole_only", "yes", "no"]
const KEEPS := ["tracks", "vias", "fill", "pads", "parts"]
const LIMITS := ["min_track", "min_clearance", "min_drill", "min_uvia", "min_uvia_drill", "edge", "min_ring", "thickness"]
const LAYER_ICONS := [preload("res://icons/layer_front.svg"), preload("res://icons/layer_back.svg")]

@onready var canvas: PcbCanvas = %PcbCanvas
var selection := []          ## the other tabs have their parts here
const ARRANGE := ["left", "middle", "right", "top", "center", "bottom", "spread_across", "spread_down", "group", "ungroup", "lock", "unlock"]
var _last := {}               # button -> the shape it drew last
var _fields_of := ""          # what %DrawingFields shows
var _followed := []           ## the schematic that the board follows, as it was then
var _changes := []            # what the schematic changed since the list was closed
var _showing := false
var _copper := []             # the choices of %Sides
var folder := "":              ## of the project, where 3D models may be
	set(v):
		folder = v
		%FactoryDialog.models.folder = v
var project := "Untitled"       ## of the project, for the names of files
var _placer: AutoPlacer       # while it works
var _router: AutoRouter       # while it works
var _drawn := []              # by it, in all rounds: tracks, vias, and what was still open

func _ready() -> void:
	%Pad.visible = for_footprint
	if for_footprint:
		canvas.draws_keepout = true
		%Zone.reparent(%Head.get_parent(), false)
		%Area.choices = PackedStringArray()
		%Area.tooltip_text = "Keep-out area: click its corners, double-click the last one"
		for b in %Pad.get_parent().get_children(): if b.name in OF_BOARD: b.hide()
		for part in [%Head, %Rest]: part.hide()
		$Panel/Tabs.set_tab_title(0, "Selected")
		$Panel/Tabs.set_tab_hidden(2, true)
	%Ribbon.current = _current
	_copper = [PcbBoard.BACK, PcbBoard.FRONT] + range(2, PcbLayers.MOST + 1, 2).map(PcbLayers.with)
	for layers in _copper: %Sides.add_item({ PcbBoard.BACK: "1 layer, copper on the back", PcbBoard.FRONT: "1 layer, copper on the front" }.get(layers, "%d copper layers" % PcbLayers.count(layers)))
	_on_tool_changed()
	_show()

## Takes parts and nets from the circuit.
func follow(sheet: Sheet, if_changed := false) -> void:
	if if_changed and not sheet.dirty and _followed == _state_of(sheet): return      # nothing changed since
	canvas.board.follow(sheet)
	_followed = _state_of(sheet)
	if canvas.board.changes: _changes = canvas.board.changes
	canvas.remember()
	canvas.changed()

## `limits` and `own_rules` are from the other files of a KiCad project.
func show_board(project: ProjectFile, sheet: Sheet, slow := false) -> void:
	var board := project.board if project.board else PcbBoard.new()
	if project.board_problem: said.emit(project.board_problem)
	board.rules.merge(project.limits, true)
	if project.own_rules: board.own_rules = project.own_rules
	board.follow(sheet, not slow)
	if slow:
		await Background.run(self, func():
			board.update()
			for f in board.fills: PcbCanvas.triangles(f.pts))
	_changes = []
	canvas.show_board(board)
	_followed = _state_of(sheet)

func _state_of(sheet: Sheet) -> Array: return [canvas.board, sheet, sheet._traced, sheet.net_settings.hash()]

func rename_parts(names: Dictionary) -> void: canvas.rename_parts(names)

func to_text() -> String: return canvas.board.to_text()
func _on_edited() -> void: edited.emit()

# ---- Commands of the menus and the toolbar ----
func undo() -> void: canvas.undo()
func redo() -> void: canvas.redo()
func cancel() -> void:
	%Progress.stop()
	canvas.cancel()
func zoom_in() -> void: canvas.zoom_in()
func zoom_out() -> void: canvas.zoom_out()
func zoom_to_fit() -> void: canvas.zoom_to_fit()
func zoom_actual_size() -> void: canvas.zoom_actual_size()
func rotate_left() -> void: canvas.turn(90)
func rotate_right() -> void: canvas.turn(-90)
func mirror_horizontal() -> void: canvas.flip()
func mirror_vertical() -> void: canvas.flip()
func duplicate_selected() -> void: canvas.duplicate_selected()
func delete_selected() -> void: canvas.delete_selected()
func select_all() -> void: canvas.select_all()
func draw_wire() -> void: canvas.tool = PcbCanvas.Tool.TRACK
func toggle_grid() -> void: canvas.toggle_grid()
func select_parts(names: Array) -> void: canvas.select_parts(names)
func selected_parts() -> Array: return canvas.selected_parts()

# ---- Ribbon ----
## The tool buttons have the names of PcbCanvas.Tool.
func _on_ribbon(button: String) -> void:
	canvas.lasso = button == "Lasso"
	if button == "Lasso": canvas.tool = PcbCanvas.Tool.SELECT
	elif SHAPES.has(button): canvas.draw_shape(_last.get(button, SHAPES[button][0]))
	elif button in TOOLS: canvas.tool = TOOLS.find(button) as PcbCanvas.Tool
	elif button == "Check": run_check()
	elif button == "Gerber": export_files()

## The choice that is in use, or -1.
func _current(button: String) -> int:
	if button == "Layer": return PcbLayers.list(canvas.board.copper()).find(canvas.layer)
	if button == "Length": return TUNES.find(canvas.tune)
	if SHAPES.has(button): return SHAPES[button].find(canvas.pen.shape)
	if button == "Origin": return ["origin", "grid_at"].find(canvas.origin_of)
	var used := { "Track": canvas.board.rules.track, "Via": canvas.board.rules.via, "Grid": canvas.grid }
	return Array(get_node("%" + button).choices).find_custom(func(c): return is_equal_approx(c.to_float(), used[button])) if button in used else -1

func _on_chosen(button: String, index: int) -> void:
	var value: String = get_node("%" + button).choices[index]
	if SHAPES.has(button):
		_last[button] = SHAPES[button][index]
		return canvas.draw_shape(_last[button])
	match button:
		"Track": _on_rule(value.to_float(), "track")
		"Via":
			canvas.board.rules.drill = value.get_slice("hole", 1).to_float()
			_on_rule(value.to_float(), "via")
		"Area":
			canvas.draws_keepout = index in [2, 3]
			canvas.draws_sizes = index == 3
			if index == 0: _on_fill()
			elif index == 4: canvas.fill_areas()
		"Pad":
			if index == 1: canvas.pad_from_drawings()
			elif index == 2: canvas.drawings_from_pads()
		"Constrain": canvas.constrain(index)
		"Outline":
			if index == 1:
				canvas.board.fit_outline()
				canvas.commit()
		"Length": canvas.tune = TUNES[index]
		"Arrange":
			if index < ARRANGE.size(): canvas.arrange(ARRANGE[index])
			else: _ask_place(index - ARRANGE.size())
		"Corners":
			if index < 3: canvas.round_corners(value.to_float())
			else: canvas.set_teardrops(index == 3)
		"Origin":
			if index < 2: canvas.origin_of = ["origin", "grid_at"][index]
			else:
				canvas.board.rules.merge({ "origin": [0.0, 0.0], "grid_at": [0.0, 0.0] }, true)
				canvas.commit()
		"AutoPlace": auto_place(["outside", "selected", "all"][index])
		"AutoRoute":
			if index == 3: return %SessionDialog.popup_centered()
			if index > 0: clear_tracks()
			if index < 2: auto_route()
		"Layer": canvas.layer = PcbLayers.list(canvas.board.copper())[index]
		"Grid":
			canvas.grid = value.to_float()
			canvas.queue_redraw()

func _on_tool_changed() -> void:
	%Ribbon.tool = "Lasso" if canvas.lasso and canvas.tool == PcbCanvas.Tool.SELECT else TOOLS[canvas.tool] if canvas.tool != PcbCanvas.Tool.DRAW else SHAPES.keys().filter(func(b): return canvas.pen.shape in SHAPES[b])[0]
	_show_drawing()
	%PairRules.visible = canvas.tool == PcbCanvas.Tool.PAIR
	%LengthRules.visible = canvas.tool == PcbCanvas.Tool.LENGTH

func _on_layer_changed() -> void:
	%Layer.icon = LAYER_ICONS[int(canvas.layer != PcbBoard.FRONT)]
	%Layer.tooltip_text = "Layer to draw on: %s (PageUp, PageDown, + and -)" % PcbLayers.title(canvas.layer).to_lower()
	_show_layers()

func _show_layers() -> void:
	%Layer.choices = PackedStringArray(PcbLayers.list(canvas.board.copper()).map(PcbLayers.title))
	%Layers.show_board(canvas.board, canvas.layer, canvas.unseen)

func _on_layer_picked(layer: int) -> void: canvas._go_to_layer(layer)

func _on_rule(value: float, rule: String) -> void:
	if _showing or canvas.board.rules[rule] == value: return
	canvas.board.rules[rule] = value
	canvas.commit()
	canvas.use_rules()

func _on_way(index: int) -> void:
	canvas.board.rules.way = WAYS[index]
	canvas.commit()

## Fills this side with ground.
func _on_fill() -> void:
	var nets := canvas.board.net_of
	for key in nets: if "GND" in nets[key].to_upper() or "/GND" in key: return canvas.fill_board(key)
	said.emit("Wire a GND pin first, or use Copper area")

func _on_sides(index: int) -> void:
	canvas.board.rules.sides = _copper[index]
	canvas.layer = canvas.layer
	canvas.commit()

# ---- Auto place ----
## Puts parts where their connections are short: "outside" those that are not on the board yet, "selected", or "all".
## Locked parts stay, and so do parts with tracks.
func auto_place(which: String) -> void:
	if _placer or _router: return
	var board := canvas.board
	var chosen := canvas.selection.filter(func(s): return s[0] == "part").map(func(s): return s[1])
	canvas.cancel()
	board.update()
	if board.outline.size() < 3:
		said.emit("Draw the board outline first")
		return
	var refs := board.parts.keys().filter(func(r): return not board.parts[r].get("locked", false))
	if which == "outside": refs = refs.filter(func(r): return not Geometry2D.is_point_in_polygon(board.box_of(r).get_center(), board.outline))
	elif which == "selected":
		refs = refs.filter(func(r): return r in chosen)
		if refs.is_empty():
			said.emit("Select the parts to place first" if chosen.is_empty() else "They are locked. Unlock them with the Arrange button")
			return
	var clears := which == "all" and not (board.tracks.is_empty() and board.vias.is_empty())
	if clears: clear_tracks()
	var before := refs.size()
	refs = refs.filter(func(r): return not board._has_tracks(r))
	if refs.is_empty():
		said.emit("These parts have tracks. Clear the tracks first" if before else "All parts are on the board already")
		return
	_placer = AutoPlacer.new()
	_placer.finished.connect(_on_placed.bind(to_text(), before - refs.size(), clears))
	_placer.progress.connect(func(done, all): %Progress.step("Placing %d parts" % refs.size() if done < all / 2 else "Trying which layout is easy to route", done, all))
	_show_progress("Placing %d parts" % refs.size(), "The parts stay where they were", _placer.stop)
	%AutoPlace.disabled = true
	_placer.start(board, refs)

func _on_placed(result: Dictionary, before: String, kept: int, cleared: bool) -> void:
	_placer = null
	%AutoPlace.disabled = false
	%Progress.hide()
	if result.stopped or result.problem: if cleared and to_text() == before: undo()      # the tracks come back
	if result.stopped:
		said.emit("Stopped. The parts are where they were")
		return
	if result.problem:
		said.emit(result.problem)
		return
	if to_text() != before:
		said.emit("The board was changed meanwhile. Press Auto place again")
		return
	for ref in result.places:
		var at: Array = result.places[ref]
		canvas.board.parts[ref].merge({ "at": [at[0], at[1]], "angle": float(at[2]) }, true)
	for ref in result.left: canvas.board.parts[ref].new = true      # next to the board
	canvas.board._place_new()
	canvas.commit()
	said.emit("%d parts placed%s%s" % [result.places.size(), ". %d have tracks and stayed" % kept if kept else "", ". No room for %s: make the board larger" % ", ".join(result.left) if result.left else ""])

func _show_progress(title: String, keeps: String, stop: Callable) -> void:
	for c in %Progress.stopped.get_connections(): %Progress.stopped.disconnect(c.callable)
	%Progress.stopped.connect(stop)
	%Progress.start(title, keeps)

# ---- Auto router ----
## Draws what is not connected yet. Tracks that are there stay.
func auto_route() -> void:
	_drawn = [0, 0, INF]
	if _router or _placer: return
	canvas.cancel()
	canvas.board.update()
	if canvas.board.ratsnest.is_empty():
		said.emit("Everything is connected already")
		return
	if canvas.board.outline.size() < 3:
		said.emit("Draw the board outline first")
		return
	_start_router()

func _start_router() -> void:
	_router = AutoRouter.new()
	_router.finished.connect(_on_routed.bind(to_text()))
	_router.progress.connect(func(done, all): %Progress.step("Routing: %d of %d nets" % [done, all], done, all))
	_show_progress("Routing", "The tracks that are there stay", _router.stop)
	%AutoRoute.disabled = true
	_router.start(canvas.board)

func _on_routed(result: Dictionary, before: String) -> void:
	_router = null
	%AutoRoute.disabled = false
	%Progress.hide()
	if result.problem:
		said.emit(result.problem)
		return
	if to_text() != before:
		said.emit("The board was changed meanwhile. Press Auto route again")
		return
	canvas.board.tracks.append_array(result.tracks)
	var nets := AutoRouter.numbers_of(canvas.board).keys()
	for k in result.vias.size(): canvas.board.vias.append(canvas.board.new_via(result.vias[k], nets[result.nets_of_vias[k]], true))
	_drawn[0] += result.tracks.size()
	_drawn[1] += result.vias.size()
	canvas.board.refill()
	canvas.board.update()
	var left := canvas.board.ratsnest.size()
	# New tracks may cut an area in pieces, which have to be joined again.
	if left and left < _drawn[2] and not result.stopped and canvas.board.zones.any(func(z): return not z.has("keepout")):
		_drawn[2] = left
		return _start_router()
	canvas.commit()
	var outside := canvas.board.ratsnest.filter(func(n): return not (Geometry2D.is_point_in_polygon(n[0], canvas.board.outline) and Geometry2D.is_point_in_polygon(n[1], canvas.board.outline))).size()
	var advice := "Move parts apart, or use a wire bridge or a double-sided board" if PcbLayers.count(canvas.board.copper()) < 2 else "Move parts apart or make the tracks thinner"
	if outside: advice = "%d of them lead to parts that are not on the board. Auto place puts them there" % outside
	var text := "%d connections found no way. %s" % [left, advice + _blame()] if left else "Everything is connected"
	if canvas.board.own_rules:
		var wrong := canvas.board.check().filter(func(p): return "Not connected" not in p.text).size()
		if wrong: text += ". The rule check names %d places" % wrong
	said.emit("%d tracks, %d vias. %s" % [_drawn[0], _drawn[1], text])

## The rules that ask for more room than the board does, of nets that found no way.
func _blame() -> String:
	var nets := {}
	for n in canvas.board.ratsnest: nets[n[2]] = true
	var names := RuleTable.blame(canvas.board, nets.keys())
	return ". These rules ask for more room there: " + ", ".join(names) if names else ""

## Takes all tracks and vias off the board. Undo brings them back.
func clear_tracks() -> void:
	canvas.cancel()
	canvas.selection = []
	canvas.board.tracks = []
	canvas.board.vias = []
	canvas.commit()

# ---- Panel ----
func _show() -> void:
	if not is_node_ready(): return
	_showing = true
	for rule in NUMBERS: get_node("%Rule" + rule.to_pascal_case()).value = canvas.board.rules[rule]
	%Way.select(WAYS.find(canvas.board.rules.way))
	%Sides.select(_copper.find(canvas.board.copper()))
	%Layer.disabled = PcbLayers.count(canvas.board.copper()) < 2
	_show_layers()
	_show_live()
	%Nets.show_board(canvas.board, canvas.lit)
	%Changes.visible = not _changes.is_empty()
	%ChangeList.clear()
	for c in _changes: %ChangeList.add_item(c[1])
	if canvas.board.problems.is_empty() and %Problems.item_count:      # the board changed since
		%Problems.clear()
		%CheckResult.text = "Rule check: run it again after your changes"
	_show_zone()
	_show_drawing()
	%ViaKind.select(2 if canvas.board.rules.micro else int(canvas.board.rules.via_only))
	%MicroRules.visible = canvas.board.rules.micro and PcbLayers.count(canvas.board.copper()) > 1
	%ViaKind.visible = PcbLayers.count(canvas.board.copper()) > 1
	var refs := canvas.selected_parts()
	%Part.visible = refs.size() == 1
	%PartHint.visible = refs.size() != 1 and not %Drawing.visible and not %Zone.visible
	if refs.size() == 1:
		var about: Dictionary = canvas.board.circuit[refs[0]]
		var p: Dictionary = canvas.board.parts[refs[0]]
		%PartTitle.text = "%s   %s" % [refs[0], about.value]
		var list := Footprints.choices(about.component, about.count)
		if p.footprint not in list: list.append(p.footprint)
		%Footprint.clear()
		for f in list: %Footprint.add_item(f)
		%Footprint.select(list.find(p.footprint))
		%X.value = p.at[0]
		%Y.value = p.at[1]
		%Angle.value = p.angle
		%Back.button_pressed = p.back
	_showing = false

## The drawing that is selected, or how new ones will look.
func _show_drawing() -> void:
	if not is_node_ready(): return
	var chosen := canvas.selected_drawings() + canvas.selected_pads()
	var one: Dictionary = chosen[0] if chosen.size() == 1 else canvas.pen.current() if canvas.tool == PcbCanvas.Tool.DRAW else canvas.new_pad if canvas.tool == PcbCanvas.Tool.PAD else {}
	%Drawing.visible = not one.is_empty()
	if var_to_str(one) == _fields_of: return
	_fields_of = var_to_str(one)
	for old in %DrawingFields.get_children(): old.queue_free()
	if one.is_empty(): return
	var about: Object = PadFields.new(one) if one.has("drill") else DrawingFields.new(one)
	%DrawingTitle.text = about.title()
	for field in about.fields():
		var label := Label.new()
		label.text = field.label
		label.theme_type_variation = "MutedLabel"
		%DrawingFields.add_child(label)
		field.was = about.get(field.name)
		var editor := FieldEditor.make(about, field, _on_drawing_field.bind(field, about))
		editor.size_flags_horizontal = SIZE_EXPAND_FILL
		%DrawingFields.add_child(editor)

func _on_drawing_field(value: Variant, field: Dictionary, about: Object) -> void:
	if field.was == value: return
	field.was = value
	about.set(field.name, value)
	if field.name == "length": Constraints.keep_size(canvas.board, about.d)
	if about.d.has("shape"): canvas.commit()
	else: _show_drawing()

const PLACE_ROWS := [["Dx", "Dy", "Turn"], ["Columns", "Rows", "Dx", "Dy"], ["Count", "MiddleX", "MiddleY", "Sweep"]]
var _placing := 0
## Move by, grid or circle.
func _ask_place(mode: int) -> void:
	if canvas.selection.is_empty():
		canvas._say("Select something first")
		return
	_placing = mode
	%Place.title = ["Move", "Put in a grid", "Put in a circle"][mode]
	for box in %PlaceRows.get_children():
		var row: String = String(box.name).trim_suffix("Label")
		box.visible = row in PLACE_ROWS[mode]
	var middle := Arrange.box_of_all(canvas.board, canvas.selection).get_center().snappedf(0.01)
	%MiddleX.value = middle.x
	%MiddleY.value = middle.y + 20
	%Place.reset_size()
	%Place.popup_centered()

func _on_place_confirmed() -> void:
	match _placing:
		0: canvas.move_by(Vector2(%Dx.value, %Dy.value), %Turn.value)
		1: canvas.put_in_pattern(Arrange.grid(int(%Columns.value), int(%Rows.value), Vector2(%Dx.value, %Dy.value)))
		2: canvas.put_in_pattern(Arrange.circle(int(%Count.value), Vector2(%MiddleX.value, %MiddleY.value), %Sweep.value))

func _on_changes_seen() -> void:
	_changes = []
	_show()

func _on_change_picked(index: int) -> void:
	var ref: String = _changes[index][0]
	if not canvas.board.circuit.has(ref): return
	canvas.select_parts([ref])
	canvas.show_point(canvas.board.box_of(ref).get_center())

func _on_tab(_index: int) -> void: %Nets.show_board(canvas.board, canvas.lit)

func _on_edit_footprint() -> void:
	var ref: String = canvas.selected_parts()[0]
	var f := canvas.board.footprint(ref)
	if not f.has("source") and canvas.board.parts[ref].get("file_footprint") == canvas.board.parts[ref].footprint:
		var text := FootprintFile.from_board(canvas.board, ref)
		if text: f = KicadBoard.footprint(text)
	footprint_requested.emit(f)

## A footprint was saved: the selected part gets it, and all that have it already.
func use_footprint(title: String) -> void:
	var refs := canvas.board.refs().filter(func(r): return canvas.board.parts[r].footprint == title)
	for r in refs + canvas.selected_parts(): canvas.board.set_footprint(r, title)
	canvas.commit()

func _on_stitch() -> void: canvas.stitch(%StitchStep.value)

## The area that is selected.
func _show_zone() -> void:
	var one: bool = canvas.selection.size() == 1 and canvas.selection[0][0] == "zone"
	%Zone.visible = one
	if not one: return
	var zone: Dictionary = canvas.board.zones[canvas.selection[0][1]]
	var keep: bool = zone.has("keepout")
	%ZoneTitle.text = "Area with rules" if keep else "Copper area   " + canvas.board.zone_net(zone)
	%ZoneLayers.set_item_text(0, PcbLayers.title(canvas.layer if zone.layer & canvas.layer else PcbLayers.list(zone.layer)[0]))
	%ZoneLayers.select(int(PcbLayers.count(zone.layer & canvas.board.copper()) > 1))
	%Fill.visible = not keep
	%Keep.visible = keep
	%ZoneConnect.select(JOINS.find(zone.get("connect", "thermal")))
	%ZonePriority.value = zone.get("priority", 0)
	%ZoneClearance.value = zone.get("clearance", canvas.board.rules.clearance)
	%ZoneLeast.value = zone.get("least", 0.2)
	for k in KEEPS: get_node("%Keep" + k.capitalize()).button_pressed = keep and zone.keepout.get(k, false)
	%Sizes.visible = keep and not for_footprint
	if not %Sizes.visible: return
	%AreaName.text = zone.get("title", "")
	var sizes := BoardRules.area_sizes(canvas.board.own_rules, zone.get("title", "")) if zone.get("title") else {}
	for k in BoardRules.AREA: get_node("%Area" + k.capitalize()).value = sizes.get(k, 0.0)

## Sizes that count only in the selected area. They are rules of one's own, and are listed in Board Setup too.
func _on_area_sizes(_value: Variant = null) -> void:
	if _showing: return
	var board := canvas.board
	var zone: Dictionary = board.zones[canvas.selection[0][1]]
	var was: String = zone.get("title", "")
	var title: String = %AreaName.text.strip_edges().replace("'", "").replace("\"", "")
	var sizes := {}
	for k in BoardRules.AREA: sizes[k] = get_node("%Area" + k.capitalize()).value
	var n := 1
	while title == "" or board.zones.any(func(z): return not is_same(z, zone) and z.get("title", "") == title):
		title = "Area %d" % n
		n += 1
	if was: board.own_rules = BoardRules.with_area(board.own_rules, was, {})
	board.own_rules = BoardRules.with_area(board.own_rules, title, sizes)
	zone.title = title
	canvas.commit()

func _on_zone(_value: Variant) -> void:
	if _showing: return
	var zone: Dictionary = canvas.board.zones[canvas.selection[0][1]]
	zone.layer = canvas.board.copper() if %ZoneLayers.selected else canvas.layer if zone.layer & canvas.layer else PcbLayers.list(zone.layer)[0]
	if zone.has("keepout"): for k in KEEPS: zone.keepout[k] = get_node("%Keep" + k.capitalize()).button_pressed
	else: zone.merge({ "connect": JOINS[%ZoneConnect.selected], "priority": int(%ZonePriority.value), "clearance": %ZoneClearance.value, "least": %ZoneLeast.value }, true)
	zone.erase("filled")
	canvas.commit()

func _on_via_kind(index: int) -> void:
	canvas.board.rules.via_only = index == 1
	canvas.board.rules.micro = index == 2
	canvas.find_layers_of_via()
	canvas.commit()

# ---- Board setup ----
func board_setup() -> void:
	for rule in LIMITS: get_node("%Limit" + rule.to_pascal_case()).value = canvas.board.rules[rule]
	%Own.text = canvas.board.own_rules
	_on_own_rules()
	%Setup.popup_centered()

func _on_own_rules() -> void:
	var found := BoardRules.read(%Own.text)
	%OwnProblems.text = "\n".join(found.problems) if found.problems else "The last rule that fits wins."

func _on_setup() -> void:
	for rule in LIMITS: canvas.board.rules[rule] = get_node("%Limit" + rule.to_pascal_case()).value
	canvas.board.own_rules = %Own.text
	canvas.commit()

## Short circuits and what is left to connect, also while something is dragged.
func _show_live() -> void:
	var board := canvas.board
	%Left.text = "%d connections to draw" % board.ratsnest.size() if board.ratsnest else "Everything is connected"
	%Shorts.visible = not board.shorts.is_empty() or not board.tight.is_empty()
	%Shorts.text = "⚠ " + (board.shorts[0].text + (" and %d more" % (board.shorts.size() - 1) if board.shorts.size() > 1 else "") if board.shorts else "%d places are too close" % board.tight.size())

func _on_footprint(index: int) -> void:
	canvas.board.set_footprint(canvas.selected_parts()[0], %Footprint.get_item_text(index))
	canvas.commit()

func _on_place(_value: Variant) -> void:
	if _showing: return
	var hold := canvas.board.take_hold(canvas.selection)
	var p: Dictionary = canvas.board.parts[canvas.selected_parts()[0]]
	p.at = [%X.value, %Y.value]
	p.angle = %Angle.value
	p.back = %Back.button_pressed
	canvas.board.carry(hold)
	canvas.commit()

## Copies KiCad footprints into the workbench and gives the last one to the selected part.
func import_footprints(paths: PackedStringArray) -> void:
	DirAccess.make_dir_recursive_absolute(Footprints.folder())
	var last := ""
	for path in paths:
		if Footprints.read_kicad(FileAccess.get_file_as_string(path)).is_empty(): said.emit("%s is not a KiCad footprint" % path.get_file())
		elif DirAccess.copy_absolute(path, Footprints.folder().path_join(path.get_file())) == OK: last = path.get_file().get_basename()
	if last == "": return
	said.emit("Imported " + last)
	if canvas.selected_parts().size() == 1:
		canvas.board.set_footprint(canvas.selected_parts()[0], last)
		canvas.commit()

# ---- Rule check and files for the factory ----
func run_check() -> void:
	var problems := canvas.board.check()
	%Problems.clear()
	for p in problems: %Problems.add_item(p.text)
	%CheckResult.text = "Rule check: no problems" if problems.is_empty() else "Rule check: %d to look at. Click one to see it" % problems.size()
	canvas.changed()

func _on_problem(index: int) -> void:
	if index < canvas.board.problems.size(): canvas.show_point(canvas.board.problems[index].at)

func export_files(ending := "") -> void: %FactoryDialog.open(canvas.board, project, ending)

func _on_files_saved(path: String) -> void:
	run_check()
	var count := canvas.board.problems.size()
	said.emit("Saved %s%s" % [path.get_file(), ". The rule check found %d problems" % count if count else ""])

func _on_failed(why: String) -> void: said.emit(why)

## What a router program made of our .dsn.
func open_session(path: String) -> void:
	var bad := SpecctraFile.read(canvas.board, FileAccess.get_file_as_string(path))
	if bad:
		said.emit(bad)
		return
	canvas.commit()
	said.emit("Took the tracks of " + path.get_file())


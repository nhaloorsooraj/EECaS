class_name PcbCanvas
extends Control
## Draws the board and edits it with the mouse. Sizes are in mm, `_zoom` is pixels per mm.

signal selection_changed
signal edited
signal layer_changed
signal tool_changed
signal live_changed          ## while something is dragged
signal cursor_moved(text: String)
signal hint_changed(text: String)

enum Tool { SELECT, TRACK, VIA, ZONE, OUTLINE, PAIR, LENGTH, DRAW, MEASURE, LIGHT, DELETE, ORIGIN, PAD }
const BACKGROUND := Color("001023")
const GRID := Color("33414f")
const FRAME := Color("a05a86")
const DIM := Color(0.6, 0.6, 0.6)      ## of the layers that are not worked on
const HOLE := Color("e3b72e")
const VIA := Color("ececec")
const EDGE := Color("d0d2cd")
const AIR := Color(1, 1, 1, 0.45)
const BAD := Color("ff3030")
const HINTS := {
	Tool.SELECT: "Drag a part to move it.   R turn   F other side   W draw a track   Del delete   Right-drag pans",
	Tool.TRACK: "Click a pad, click for corners, click the same net to finish.   V via and other side   / flip corner   F finish   Backspace back   Double-click ends   Esc drops it",
	Tool.VIA: "Click to place a via",
	Tool.ZONE: "Click a pad of the net that fills the area, then its corners. Double-click ends",
	Tool.OUTLINE: "Drag a rectangle for the edge of the board",
	Tool.PAIR: "Click a pad of a pair: two nets that end in P and N or + and -.   V vias and other side   / flip corner   Esc drops it",
	Tool.DRAW: "",      # of its shape, see DrawTool
	Tool.MEASURE: "Click two points",
	Tool.LIGHT: "Click copper to light up its net, or nothing to end it",
	Tool.DELETE: "Click tracks, vias, areas and drawings to delete them",
	Tool.PAD: "Click to place a pad. They are counted",
	Tool.ORIGIN: "Click the new place of 0, 0",
	Tool.LENGTH: "Click a track and move along it: it gets waves until it has the length in the panel. Click to keep them",
}

const MARKS := Color("ffd060")

var board := PcbBoard.new()
var tool := Tool.SELECT: set = _set_tool
var layer := PcbBoard.FRONT: set = _set_layer
var grid := 0.5
var selection := []          ## [["part", "R1"], ["track", 3], ["via", 0], ["zone", 1], ["corner", 2], ["drawing", 0], ["handle", 0, 1]]
var tune := "tune"           ## what Tool.LENGTH does: tune, tunepair or tuneskew
var marked := Vector2.INF    ## a problem of the rule check that was clicked

var _zoom := 8.0
var _origin := Vector2(100, 100)
var _cursor := Vector2.ZERO
var _press_at := Vector2.ZERO
var _pan_button := 0
var _panned := false
var _dragging := false
var _box := false
var lasso := false           ## the box of Tool.SELECT is drawn by hand
var _ring := PackedVector2Array()
var frame := ""              ## of the drawing around the board, see FrameDesign
var _frame_of := []          # what _marks were made from
var _marks := []
var _show_grid := true
var _before := PackedByteArray()
var _hold := {}              # the tracks before the drag, see PcbBoard.take_hold
var _from := {}              # where the selected things were
var pen := DrawTool.new()    ## what Tool.DRAW draws
var new_pad := { "number": "1", "shape": "circle", "at": [0.0, 0.0], "size": [1.7, 1.7], "angle": 0.0, "drill": 1.0, "round": 0.0 }      ## what Tool.PAD places
var lit := ""                ## the net that is lit up
var origin_of := "origin"    ## what Tool.ORIGIN puts down: "origin" of the factory files, or "grid_at"
var _measured := []          # the points of Tool.MEASURE
var _router := TrackRouter.new()
var _drawn := {}             # what the router shows while a track is drawn or moved, see TrackRouter.read
var _route_net := ""
var _refused := false        # this drag does not work
var _area := PackedVector2Array()
var _area_pad := ""
var draws_keepout := false   ## what Tool.ZONE draws
var draws_sizes := false     ## that area forbids nothing, but has sizes of its own
var _copper_was := 0         # the copper at the last step, see _refill
var unseen := {}             ## layers that are not shown: name -> true
var _pair := PcbBoard.BACK   # where V goes to: the layer that was used before
var _views := {}             # layer -> PcbLayerView
var _lifted := {}            # what the router hides, as it was drawn last
var _history := []
var _step := -1

# ---- Board, undo and redo ----
func show_board(new_board: PcbBoard) -> void:
	board = new_board
	selection = []
	tool = Tool.SELECT
	marked = Vector2.INF
	light_up("")
	layer = layer
	unseen.clear()
	for name in PcbLayers.OTHERS: if not PcbLayers.OTHERS[name][2]: unseen[name] = true
	restart_history()
	changed()

func restart_history() -> void:
	_copper_was = _copper()
	_history = [board.state()]
	_step = 0

const QUICK := 1500          ## with more copper than this, areas from KiCad are filled again only by fill_areas
func commit() -> void:
	Constraints.tidy(board)
	if not Constraints.solve(board, selected_drawings()): _say("The constraints do not allow this. Remove one of them, or undo")
	if board.tidy(): selection = selection.filter(func(s): return s[0] != "track")
	if board.rules.teardrops:
		board.update(false)
		TrackShapes.teardrops(board, true)
		selection = selection.filter(func(s): return s[0] != "zone")      # they have other places now
	_refill()
	board.update()
	_history.resize(_step + 1)
	_history.append(board.state())
	_step += 1
	board.problems.clear()
	marked = Vector2.INF
	edited.emit()
	changed()

## Areas from KiCad fit the copper as it was there.
func _refill() -> void:
	var now := _copper()
	if now == _copper_was or not board.zones.any(func(z): return z.has("filled")): return
	_copper_was = now
	if board.items.size() < QUICK: board.refill()
	else: _say("The copper areas are still as before. B fills them again")

func _copper() -> int:
	return var_to_bytes([board.outline, board.cutouts, board.tracks, board.vias, board.parts.values().map(func(p): return [p.at, p.angle, p.back, p.footprint])]).hex_encode().hash()

func fill_areas() -> void:
	board.refill()
	commit()

## Undo must know what the circuit changed here.
func remember() -> void:
	var now := board.state()
	if _step < 0 or now == _history[_step]: return
	_history.resize(_step + 1)
	_history.append(now)
	_step += 1

## Also in the steps that can be undone, or the parts would be new ones there.
func rename_parts(names: Dictionary) -> void:
	board.rename_parts(names)
	for i in _history.size():
		var old := PcbBoard.new()
		old.set_state(_history[i])
		old.rename_parts(names)
		_history[i] = old.state()

func undo() -> void: _go_to(_step - 1)
func redo() -> void: _go_to(_step + 1)

func _go_to(step: int) -> void:
	if _drawn or _area_pad or _dragging: return cancel()
	if step < 0 or step >= _history.size(): return
	_step = step
	board.set_state(_history[step])
	board.update()
	layer = layer
	selection = []
	edited.emit()
	changed()

func changed() -> void:
	redraw_board()
	selection_changed.emit()

# ---- Commands: menus and buttons call them by name ----
func zoom_in() -> void: _zoom_at(size / 2, 1.25)
func zoom_out() -> void: _zoom_at(size / 2, 0.8)
func zoom_actual_size() -> void: _zoom_at(size / 2, DisplayServer.screen_get_dpi() / 25.4 / _zoom)

func zoom_to_fit() -> void:
	var boxes := board.refs().map(board.box_of)
	if board.outline: boxes.append(PcbBoard.box({ "pts": board.outline, "r": 0.0 }))
	if boxes.is_empty(): for s in Arrange.all(board): boxes.append(Arrange.box(board, s))      # a footprint, or only drawings
	var area: Rect2 = boxes.reduce(func(a, b): return a.merge(b)) if boxes else Rect2(0, 0, 50, 50)
	area = area.grow(4)
	_zoom = clampf(minf(size.x / area.size.x, size.y / area.size.y), 1, 60)
	_origin = size / 2 - area.get_center() * _zoom
	queue_redraw()

## Areas from a picture, in the middle of what is shown. They are one group. On the back they are drawn the other way round.
func add_picture(areas: Array, layer: String) -> void:
	cancel()
	var first := board.drawings.size()
	var group := Sexpr.new_id()
	var turned := areas.map(func(a): return Transform2D(Vector2(-1, 0), Vector2(0, 1), Vector2.ZERO) * a) if layer.begins_with("B.") else areas
	for d in PictureTrace.art(turned, layer, _snap((size / 2 - _origin) / _zoom)):
		d.group = group
		board.drawings.append(d)
	commit()
	_select(range(first, board.drawings.size()).map(func(i): return ["drawing", i]))

## A picture to draw after. It is not made by a factory. `wide` in mm.
func add_reference(image: Image, wide: float, on_layer: String) -> void:
	cancel()
	board.drawings.append({ "layer": on_layer, "shape": "image", "p": [PcbBoard.arr(_snap((size / 2 - _origin) / _zoom))], "scale": snappedf(wide / (image.get_width() * PcbArt.PIXEL), 1e-6), "data": Marshalls.raw_to_base64(image.save_png_to_buffer()) })
	commit()
	_select([["drawing", board.drawings.size() - 1]])

func show_point(at: Vector2) -> void:
	marked = at
	_origin = size / 2 - at * _zoom
	queue_redraw()

func _zoom_at(at: Vector2, factor: float) -> void:
	var was := _zoom
	_zoom = clampf(_zoom * factor, 1, 200)
	_origin = at + (_origin - at) * (_zoom / was)
	_report_cursor()
	queue_redraw()

func select_all() -> void:
	var all := board.refs().map(func(r): return ["part", r])
	for i in board.tracks.size(): all.append(["track", i])
	for i in board.vias.size(): all.append(["via", i])
	for i in board.drawings.size(): all.append(["drawing", i])
	for i in board.pads.size(): all.append(["pad", i])
	_select(all)

func select_parts(names: Array) -> void:
	_select(board.refs().filter(func(r): return r in names).map(func(r): return ["part", r]))

func selected_parts() -> Array:
	return selection.filter(func(s): return s[0] == "part" and board.circuit.has(s[1])).map(func(s): return s[1])

func _select(what: Array) -> void:
	selection = what
	queue_redraw()
	selection_changed.emit()

func selected_pads() -> Array: return selection.filter(func(s): return s[0] == "pad").map(func(s): return board.pads[s[1]])
func selected_drawings() -> Array:
	return selection.filter(func(s): return s[0] in ["drawing", "handle"]).map(func(s): return board.drawings[s[1]])

## Turns the selected parts, each around itself.
func turn(by: float) -> void:
	if not _unlock_first(): return
	if not _dragging and selection.any(func(s): return Arrange.thing(board, s).has("group")):
		Arrange.turn(board, selection, by)
		return commit()
	var hold := board.take_hold(selection)
	for r in selected_parts(): board.parts[r].angle = fposmod(board.parts[r].angle + by, 360)
	for p in selected_pads(): p.angle = fposmod(p.angle + by, 360)
	for d in selected_drawings(): PcbArt.turn(d, _snap(PcbArt.middle(d)), by > 0)
	_after_turn(hold)

## Puts the selected parts on the other side of the board.
func flip() -> void:
	if not _unlock_first(): return
	var hold := board.take_hold(selection)
	for r in selected_parts():
		board.parts[r].back = not board.parts[r].back
		board.parts[r].angle = fposmod(-board.parts[r].angle, 360)
	for p in selected_pads():
		if p.drill > 0: continue
		p.back = not p.get("back", false)
		if p.has("on"): p.on = p.on.map(PcbLayers.other_side)
	for d in selected_drawings(): PcbArt.flip(d, PcbArt.middle(d))
	_after_turn(hold)

func _after_turn(hold: Dictionary) -> void:
	if selected_parts().is_empty() and selected_drawings().is_empty() and selected_pads().is_empty(): return
	if _dragging: return _drag()
	board.carry(hold)
	commit()

func delete_selected() -> void:
	if not _unlock_first(): return
	var gone := { "track": [], "via": [], "zone": [], "corner": [], "drawing": [], "pad": [] }
	for s in selection: if gone.has(s[0]) or s[0] == "handle": gone["drawing" if s[0] == "handle" else s[0]].append(s[1])
	if gone.values().all(func(g): return g.is_empty()):
		return _say("Delete parts in the playground or the schematic")
	for kind in gone:
		gone[kind].sort()
		gone[kind].reverse()
		for i in gone[kind]:
			if kind != "corner": board.get(kind + "s").remove_at(i)
			elif board.outline.size() > 3: board.outline.remove_at(i)
	selection = []
	commit()

## Leaves what is locked out of the selection. False if nothing is left.
func _unlock_first() -> bool:
	var free := selection.filter(func(s): return not Arrange.thing(board, s).get("locked", false))
	if free.is_empty() and selection: _say("It is locked. Unlock it with the Arrange button")
	if free.size() < selection.size() and free: _select(free)
	return not free.is_empty()

## `index` in Constraints.TYPES. The one after them removes those of the selection.
func constrain(index: int) -> void:
	var which := selected_drawings()
	if index >= Constraints.TYPES.size():
		var gone := Constraints.of_drawings(board, which)
		if gone.is_empty(): return _say("The selection has no constraints")
		board.constraints = board.constraints.filter(func(c): return c not in gone)
		return commit()
	var new: Variant = Constraints.make(board, Constraints.TYPES[index][0], which)
	if new is String: return _say(new)
	var before := board.constraints
	board.constraints = before + new.filter(func(c): return c not in before)
	if Constraints.solve(board, which.slice(0, 1)): return commit()
	board.constraints = before
	_say("This does not go together with the other constraints")

func arrange(how: String) -> void:
	if selection.is_empty(): return _say("Select something first")
	match how:
		"spread_across", "spread_down": Arrange.spread(board, selection, how == "spread_down")
		"group", "ungroup": Arrange.group(board, selection, how == "group")
		"lock", "unlock": Arrange.lock(board, selection, how == "lock")
		_: Arrange.align(board, selection, how)
	commit()

## Puts the selection in a grid or circle, see Arrange.
func put_in_pattern(places: Array) -> void:
	board.update(false)
	var now := Arrange.pattern(board, selection, places)
	commit()
	_select(now)

func move_by(by: Vector2, angle: float) -> void:
	if not _unlock_first(): return
	if angle: Arrange.turn(board, selection, angle)
	for s in selection: Arrange.shift(board, s, by)
	commit()

func duplicate_selected() -> void:
	var now := Arrange.copy(board, selection, [Transform2D(0, Vector2.ONE * maxf(grid, 1))])
	if now.is_empty(): return _say("Parts are added in the schematic")
	commit()
	_select(now)

func round_corners(radius: float) -> void:
	var which := selection.filter(func(s): return s[0] == "track").map(func(s): return s[1])
	var made := TrackShapes.round_corners(board, which if which else range(board.tracks.size()), radius)
	commit()
	_say("%d round corners" % made)

func set_teardrops(on: bool) -> void:
	board.rules.teardrops = on
	if not on: TrackShapes.teardrops(board, false)
	commit()

func toggle_grid() -> void:
	_show_grid = not _show_grid
	queue_redraw()

func cancel() -> void:
	if _drawn:
		_router.ask("cancel")
		_drawn = {}
		_lift()
		_dragging = false
	elif _dragging:
		_dragging = false
		board.set_state(_before)
		board.update()
		redraw_board()
	_box = false
	pen.points.clear()
	_measured.clear()
	if tool == Tool.ZONE and _area_pad:
		_area_pad = ""
		_area.clear()
	queue_redraw()

func _set_tool(t: Tool) -> void:
	if _drawn: cancel()
	tool = t
	_area.clear()
	_area_pad = ""
	pen.points.clear()
	_measured.clear()
	tool_changed.emit()
	mouse_default_cursor_shape = CURSOR_ARROW if t == Tool.SELECT else CURSOR_CROSS
	if is_visible_in_tree(): hint_changed.emit(DrawTool.HINTS[pen.shape] if t == Tool.DRAW else HINTS[t])
	queue_redraw()

func _set_layer(l: int) -> void:
	var was := layer
	layer = l if l & board.copper() else PcbLayers.list(board.copper())[0]
	if was != layer: _pair = was
	find_layers_of_via()
	_arrange()
	layer_changed.emit()
	queue_redraw()

func find_layers_of_via() -> void: board.drawn_between = PcbLayers.between(layer, other_layer(), board.copper())

## The layer that a via leads to. A laser reaches the next one only: inwards from the outside, outwards from the inside.
func other_layer() -> int:
	var all := PcbLayers.list(board.copper())
	var here := all.find(layer)
	if board.rules.micro and all.size() > 1 and here >= 0:
		if absi(all.find(_pair) - here) == 1: return _pair
		return all[here + (1 if here == 0 or here > (all.size() - 1) / 2.0 and here < all.size() - 1 else -1)]
	if _pair != layer and _pair & board.copper(): return _pair
	return PcbBoard.BACK if layer != PcbBoard.BACK else PcbBoard.FRONT

func shown() -> int: return PcbLayers.list(board.copper()).reduce(func(all, l): return all if unseen.has(PcbLayers.name_of(l)) else all | l, 0)

func show_layer(name: String, on: bool) -> void:
	if on: unseen.erase(name)
	else: unseen[name] = true
	_arrange()
	redraw_board()

func _step_layer(by: int) -> void:
	var all := PcbLayers.list(board.copper())
	_go_to_layer(all[posmod(all.find(layer) + by, all.size())])

# ---- Mouse and keys ----
func _notification(what: int) -> void:
	if what != NOTIFICATION_VISIBILITY_CHANGED or not is_node_ready(): return
	if not is_visible_in_tree(): return cancel()
	tool = tool
	_report_cursor()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion: return _moved(event)
	if not event is InputEventMouseButton: return
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom_at(event.position, Settings.zoom(true))
		MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom_at(event.position, Settings.zoom(false))
		MOUSE_BUTTON_LEFT:
			_cursor = (event.position - _origin) / _zoom
			if event.pressed: _pressed(event)
			else: _released()
		MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_panned = false
				_press_at = event.position
			elif event.button_index == MOUSE_BUTTON_RIGHT and not _panned: cancel()
			_pan_button = event.button_index if event.pressed else 0

## The keys of the board come before those of the menus, which may be the same. They can be changed in Preferences.
func _shortcut_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or not is_visible_in_tree(): return
	var action := Settings.BOARD_KEYS.filter(func(a): return event.is_action(a, true))
	if not action: return
	match action[0]:
		"pcb_flip":
			if _drawn: _take(_router.ask("finish"))
			else: flip()
		"pcb_place_via":
			if _drawn: _add_route_via()
			else: tool = Tool.VIA
		"pcb_fill_areas": fill_areas()
		"pcb_highlight_net": light_up(_net_at(_cursor))
		"pcb_front_layer": _go_to_layer(PcbBoard.FRONT)
		"pcb_back_layer": _go_to_layer(PcbBoard.BACK)
		"pcb_next_layer": _step_layer(1)
		"pcb_previous_layer": _step_layer(-1)
	get_viewport().set_input_as_handled()
	queue_redraw()

func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or not is_visible_in_tree() or event.ctrl_pressed: return
	match event.keycode:
		KEY_ESCAPE:
			var busy: bool = _dragging or _drawn or _area_pad != "" or not pen.points.is_empty() or not _measured.is_empty()
			cancel()
			if not busy:      # a tool stays until it is ended
				if tool == Tool.SELECT:
					light_up("")
					_select([])
					if lasso:
						lasso = false
						tool_changed.emit()
				tool = Tool.SELECT
		KEY_SLASH: if _drawn: _take(_router.ask("flip"))
		KEY_BACKSPACE: if _drawn: _take(_router.ask("undo"))
	queue_redraw()

func _moved(event: InputEventMouseMotion) -> void:
	if _pan_button:
		_panned = _panned or event.position.distance_to(_press_at) > 4
		if _panned: _origin += event.relative
		return queue_redraw()
	_cursor = (event.position - _origin) / _zoom
	_report_cursor()
	if tool == Tool.SELECT and event.button_mask & MOUSE_BUTTON_MASK_LEFT and not _box and selection:
		if _dragging or event.position.distance_to(_press_at) > 4: _drag()
	elif _drawn: _take(_router.ask_at("move", _snap_to_copper(_cursor)))
	if _box and lasso and tool == Tool.SELECT: _ring = Lasso.add(_ring, _cursor, _zoom)
	if tool != Tool.SELECT or _dragging or _box: queue_redraw()

func _report_cursor() -> void:
	if not is_visible_in_tree(): return
	var at := _snap(_cursor)
	var i := item_at(_cursor)
	var what := "%s   %s      " % [board.title(i), i.net if i.net else "no net"] if i else ""
	cursor_moved.emit("%sX %.2f   Y %.2f mm" % [what, at.x, at.y])

func _say(text: String) -> void: hint_changed.emit(text)
func _snap(p: Vector2) -> Vector2: return (p - PcbBoard.vec(board.rules.grid_at)).snappedf(grid) + PcbBoard.vec(board.rules.grid_at)

func _pressed(event: InputEventMouseButton) -> void:
	grab_focus()
	_press_at = event.position
	_refused = false
	match tool:
		Tool.SELECT: _press_select(event)
		Tool.TRACK, Tool.PAIR, Tool.LENGTH:
			if event.double_click and _drawn: _take(_router.ask("stop"))
			else: _click_route()
		Tool.VIA: _click_via()
		Tool.ZONE: _click_area(event.double_click)
		Tool.OUTLINE: _box = true
		Tool.DRAW: _click_draw(event.double_click)
		Tool.MEASURE: _measured = [_snap_to_copper(_cursor)] if _measured.size() != 1 else [_measured[0], _snap_to_copper(_cursor)]
		Tool.LIGHT: light_up(_net_at(_cursor))
		Tool.DELETE:
			var hit := _hit(_cursor)
			if hit.is_empty() or hit[0] == "edge": return
			_select([hit])
			delete_selected()
		Tool.PAD:
			var pad := new_pad.duplicate(true)
			pad.at = PcbBoard.arr(_snap(_cursor))
			board.pads.append(pad)
			if new_pad.number.is_valid_int(): new_pad.number = str(_highest_pad() + 1)
			commit()
		Tool.ORIGIN:
			board.rules[origin_of] = PcbBoard.arr(_snap_to_copper(_cursor))
			commit()
	queue_redraw()

func _press_select(event: InputEventMouseButton) -> void:
	var hit := _hit(_cursor)
	if hit and hit[0] == "edge":          # a double-click on the edge makes a corner
		if event.double_click:
			board.outline.insert(hit[1] + 1, _snap(_cursor))
			return commit()
		hit = []
	if hit.is_empty():
		_select([])
		_box = true
		_ring = PackedVector2Array([_cursor])
		return
	var whole := [hit] if event.double_click or hit[0] in ["handle", "corner"] else Arrange.with_groups(board, [hit])      # a double-click takes one out of its group
	if whole.size() > 1:
		if event.shift_pressed or event.ctrl_pressed: _select(selection.filter(func(s): return s not in whole) + ([] if hit in selection else whole))
		elif hit not in selection: _select(whole)
	elif event.double_click and selection.size() > 1: _select([hit])
	elif event.shift_pressed or event.ctrl_pressed:
		_select(selection.filter(func(s): return s != hit) if hit in selection else selection + [hit])
	elif hit not in selection: _select([hit])

func _drag() -> void:
	if _refused: return
	if not _dragging and not _unlock_first():
		_refused = true
		return
	if selection.size() == 1 and selection[0][0] in ["track", "via"]: return _drag_copper()
	if not _dragging:
		_dragging = true
		_before = board.state()
		_hold = board.take_hold(selection)
		_from.clear()
		for s in selection:
			match s[0]:
				"part": _from[s] = PcbBoard.vec(board.parts[s[1]].at)
				"pad": _from[s] = PcbBoard.vec(board.pads[s[1]].at)
				"via": _from[s] = PcbBoard.vec(board.vias[s[1]].at)
				"corner": _from[s] = board.outline[s[1]]
				"zone": _from[s] = board.zones[s[1]].pts.duplicate(true)
				"drawing": _from[s] = board.drawings[s[1]].p.duplicate(true)
				"handle": _from[s] = _handles(board.drawings[s[1]])[s[2]]
	var by := (_cursor - (_press_at - _origin) / _zoom).snappedf(grid)
	if selection.size() == 1 and selection[0][0] == "part": by = _snap(_from[selection[0]] + by) - _from[selection[0]]
	for s in _from:
		match s[0]:
			"part": board.parts[s[1]].at = PcbBoard.arr(_from[s] + by)
			"via": board.vias[s[1]].at = PcbBoard.arr(_from[s] + by)
			"pad": board.pads[s[1]].at = PcbBoard.arr(_from[s] + by)
			"corner": board.outline[s[1]] = _snap(_from[s] + by)
			"drawing": board.drawings[s[1]].p = _from[s].map(func(p): return PcbBoard.arr(PcbBoard.vec(p) + by))
			"handle": _move_handle(board.drawings[s[1]], s[2], _snap(_from[s] + by))
			"zone": board.zones[s[1]].pts = _from[s].map(func(p): return PcbBoard.arr(PcbBoard.vec(p) + by))
	board.carry(_hold, by)
	board.update(false)
	live_changed.emit()
	redraw_board()

## One track or via: the tracks it is joined to follow, and others make room.
func _drag_copper() -> void:
	if _refused: return
	var from := (_press_at - _origin) / _zoom
	var i: Dictionary = board.items.filter(func(k): return k.kind == selection[0][0] and k.index == selection[0][1])[0]
	from = i.at if i.kind == "via" else Geometry2D.get_closest_point_to_segment(from, i.shape.pts[0], i.shape.pts[-1])
	if not _dragging:
		if not _take(_router.start(board, "drag", from, i.layers if i.kind == "track" else layer)):
			_refused = true
			return
		_dragging = true
	_take(_router.ask_at("move", from + (_cursor - (_press_at - _origin) / _zoom).snappedf(grid)))

func _released() -> void:
	if _dragging and _drawn:
		_dragging = false
		var by := (_cursor - (_press_at - _origin) / _zoom).snappedf(grid)
		if by == Vector2.ZERO or not _take(_router.ask("fix")): cancel()
		return
	if _dragging:
		_dragging = false
		return commit()
	if not _box: return
	_box = false
	var area := Rect2((_press_at - _origin) / _zoom, Vector2.ZERO).expand(_cursor)
	if tool == Tool.OUTLINE:
		area = Rect2(_snap(area.position), area.size.snappedf(grid))
		if minf(area.size.x, area.size.y) < 1: return
		board.outline = PcbBoard.corners(area)
		return commit()
	if lasso: return _select(_in_ring())
	if area.size.length() * _zoom < 4: return queue_redraw()
	var found := []
	for r in board.refs(): if area.intersects(board.box_of(r)): found.append(["part", r])
	for i in board.items: if (i.kind != "pad" or i.ref == "") and area.intersects(i.box): found.append([i.kind, i.index])
	for i in board.drawings.size(): if not unseen.has(board.drawings[i].layer) and area.intersects(PcbArt.bounds(board.drawings[i])): found.append(["drawing", i])
	_select(found)

func _in_ring() -> Array:
	var found := []
	for r in board.refs(): if Lasso.takes(_ring, PcbBoard.closed(PcbBoard.corners(board.box_of(r)))): found.append(["part", r])
	for i in board.items: if (i.kind != "pad" or i.ref == "") and Lasso.takes(_ring, i.shape.pts if i.kind == "track" else PcbBoard.closed(PcbBoard.corners(i.box))): found.append([i.kind, i.index])
	for i in board.drawings.size():
		var d: Dictionary = board.drawings[i]
		var is_line: bool = d.shape in ["line", "arc", "curve", "circle", "rect", "poly"]
		if not unseen.has(d.layer) and Lasso.takes(_ring, PcbArt.path(d) if is_line else PcbBoard.closed(PcbBoard.corners(PcbArt.bounds(d)))): found.append(["drawing", i])
	return found

# ---- Tracks and vias ----
## Pads and track ends attract the mouse.
func _snap_to_copper(p: Vector2) -> Vector2:
	var i := item_at(p, PcbLayers.EVERY if tool == Tool.VIA else layer)
	if i.is_empty() or _drawn and board.net_name(i) != _route_net: return _snap(p)
	if i.kind != "track": return i.at
	for e in i.shape.pts: if e.distance_to(p) < maxf(i.shape.r, 6 / _zoom): return e
	return Geometry2D.get_closest_point_to_segment(_snap(p), i.shape.pts[0], i.shape.pts[-1])

## Shows what the router answered, and puts it on the board if that was the end. False if it did not work.
func _take(answer: Dictionary) -> bool:
	if not answer.ok: _say(answer.problem)
	elif answer.done:
		_drawn = {}
		if answer.tracks or answer.vias or answer.gone:
			selection = []
			answer.net = _route_net
			TrackRouter.apply(answer, board)
			commit()
	else:
		_drawn = answer
		if answer.layer and answer.layer != layer: layer = answer.layer
		if answer.state: _say("%.2f of %.2f mm, %s" % [answer.length, board.rules.length, { "short": "too short", "long": "too long", "tuned": "this is right" }[answer.state]])
	_lift()
	queue_redraw()
	return answer.ok

func _click_route() -> void:
	var to := _snap_to_copper(_cursor)
	if _drawn:
		if _take(_router.ask_at("fix", to)) and _drawn and board.own_rules: _take(_router.use_rules(board, to))      # another area can begin at this corner
		return
	var i := item_at(_cursor, layer)
	var below := item_at(_cursor, shown() & ~layer)
	if i.is_empty() and below:      # it is only on another layer
		layer = PcbLayers.list(below.layers)[0]
		return _click_route()
	_route_net = board.net_name(i) if i else ""
	_router.net = _route_net
	_take(_router.start(board, { Tool.TRACK: "route", Tool.PAIR: "pair", Tool.LENGTH: tune }[tool], to, layer))

## The rules were changed while a track is drawn.
func use_rules() -> void: if _drawn: _take(_router.use_rules(board, _cursor))

## The other side needs a via, except at the start in a pad that has both.
func _go_to_layer(to: int) -> void:
	if not _drawn: layer = to
	elif not _dragging: _take(_router.ask("layer %d" % _router.number_of(to)))

func _add_route_via() -> void:
	if _dragging or tool == Tool.LENGTH: return
	if PcbLayers.count(board.copper()) < 2: return _say("This board has copper on one side only")
	_router.use_rules(board, _cursor)
	_router.ask("putvia")
	var at := _snap_to_copper(_cursor)
	var answer := _router.ask_at("fix", at)
	if answer.ok and answer.via:
		_take(_router.ask("putvia"))
		return _say("There is no room for a via here")
	if not _take(answer): return
	if _drawn: return _go_to_layer(other_layer())
	if not answer.vias.any(func(v): return PcbBoard.vec(v.at).is_equal_approx(at)): return
	layer = other_layer()          # on a corner the router ends the track with the via: go on from there
	_take(_router.start(board, "route", at, layer))

func _click_via() -> void:
	if PcbLayers.count(board.copper()) < 2: return _say("This board has copper on one side only")
	var to := _snap_to_copper(_cursor)
	var i := item_at(_cursor)
	var net: String = board.net_name(i) if i else "-"
	var via := board.new_via(to, net)
	if board.in_the_way({ "pts": PackedVector2Array([to]), "r": via.size / 2 }, board.via_layers(via), net, i.get("group", -1)):
		return _say("Too close to other copper")
	board.vias.append(via)
	commit()

func _click_area(last: bool) -> void:
	if _area_pad == "" and draws_keepout: _area_pad = "keep-out"
	if _area_pad == "":
		var i := item_at(_cursor)
		if i.get("kind") != "pad" or i.net == "": return _say("Click a connected pad first: its net fills the area")
		_area_pad = i.key
		return _say("%s: click the corners, double-click the last one" % i.net)
	if not last: _area.append(_snap(_cursor))
	elif _area.size() > 2:
		var zone := { "layer": layer, "pad": _area_pad, "pts": Array(_area).map(PcbBoard.arr) }
		if draws_keepout: zone.merge({ "layer": board.copper(), "pad": "", "keepout": { "tracks": true, "vias": true, "fill": true, "pads": false, "parts": false } }, true)
		if draws_sizes: zone.keepout = { "tracks": false, "vias": false, "fill": false, "pads": false, "parts": false }
		board.zones.append(zone)
		_area.clear()
		_area_pad = ""
		return commit()
	queue_redraw()

## One pad with the outline of all selected drawings. A pad that is selected too gives it its number and hole.
func pad_from_drawings() -> void:
	var areas := []
	for d in selected_drawings():
		var lines := []
		PcbArt.add(lines, d)
		for l in lines:
			var path: PackedVector2Array = l[0]
			if d.shape in ["poly", "rect", "circle", "curve"] and path.size() > 3 and path[0].is_equal_approx(path[-1]): areas.append(PcbBoard.polygon({ "pts": path.slice(0, -1), "r": l[1] / 2 }))
			elif l[1] > 0: for k in path.size() - 1: areas.append(PcbBoard.polygon(PcbBoard.line_shape(path[k], path[k + 1], l[1])))
	if areas.is_empty(): return _say("Select drawings first. The pad gets their outline")
	var from: Dictionary = selected_pads()[0] if selected_pads() else {}
	if from: areas.append(PcbBoard.polygon(PcbBoard.pad_shape(from, Transform2D.IDENTITY)))
	var apart := []
	var area := PcbBoard.merged(areas, apart)
	if apart: return _say("The drawings do not touch each other, so they cannot be one pad")
	# KiCad wants the middle of a pad on its copper.
	var at := PcbBoard.vec(from.at) if from else PcbBoard.box({ "pts": area, "r": 0.0 }).get_center().snappedf(0.01)
	if not Geometry2D.is_point_in_polygon(at, area):
		var three := Geometry2D.triangulate_polygon(area)
		var best := 0.0
		for k in range(0, three.size(), 3):
			var one := PackedVector2Array([area[three[k]], area[three[k + 1]], area[three[k + 2]]])
			if PcbBoard.area_of(one) <= best: continue
			best = PcbBoard.area_of(one)
			at = (one[0] + one[1] + one[2]) / 3
	var pad: Dictionary = from if from else { "number": str(_highest_pad() + 1), "drill": 0.0 }
	for key in ["offset", "round"]: pad.erase(key)
	var size := PcbBoard.box({ "pts": area, "r": 0.0 }).size
	pad.merge({ "shape": "custom", "at": PcbBoard.arr(at), "size": PcbBoard.arr(size), "angle": 0.0, "round": 0.0, "area": Array(Transform2D(0, -at) * area).map(PcbBoard.arr) }, true)
	if not from: board.pads.append(pad)
	for d in selected_drawings(): board.drawings.erase(d)
	selection = [["pad", board.pads.find(pad)]]
	commit()

func _highest_pad() -> int: return board.pads.reduce(func(n, p): return maxi(n, p.number.to_int()), 0)

func drawings_from_pads() -> void:
	if selected_pads().is_empty(): return _say("Select pads first")
	var first := board.drawings.size()
	for pad in selected_pads():
		board.drawings.append({ "layer": "B.Cu" if pad.get("back") else "F.Cu", "shape": "poly", "width": 0.0, "fill": true, "p": Array(PcbBoard.polygon(PcbBoard.pad_shape(pad, Transform2D.IDENTITY))).map(PcbBoard.arr) })
	var gone := selected_pads()
	board.pads = board.pads.filter(func(p): return not gone.any(func(g): return is_same(g, p)))
	selection = range(first, board.drawings.size()).map(func(i): return ["drawing", i])
	commit()

## Fills this side of the whole board with the net of a pad.
func fill_board(pad: String) -> void:
	board.zones.append({ "layer": layer, "pad": pad, "pts": Array(board.outline).map(PcbBoard.arr) })
	commit()

# ---- Nets ----
func _net_at(at: Vector2) -> String:
	var i := item_at(at, layer)
	if i.is_empty(): i = item_at(at)
	if i: return board.net_name(i)
	for f in board.fills: if f.layer == layer and Geometry2D.is_point_in_polygon(at, f.pts): return f.net
	return ""

## The rest of the board gets dark.
func light_up(net: String) -> void:
	lit = net
	%World.modulate = Color(0.4, 0.4, 0.4) if net else Color.WHITE
	if net: _say("%s: %.1f mm of tracks, %d vias, %d pads" % [net, _length_of(net), board.items.filter(func(i): return i.kind == "via" and i.net == net).size(), board.items.filter(func(i): return i.kind == "pad" and board.net_name(i) == net).size()])
	queue_redraw()

func _length_of(net: String) -> float:
	return board.items.reduce(func(sum, i): return sum + (i.shape.pts[0].distance_to(i.shape.pts[-1]) if i.kind == "track" and i.net == net else 0.0), 0.0)

## Vias that join the selected area to the same net on other layers.
func stitch(step: float) -> void:
	var new := Stitching.vias(board, board.zones[selection[0][1]], step)
	if new.is_empty(): return _say("No room for vias: the net needs filled copper on two layers here")
	board.vias.append_array(new)
	commit()
	_say("%d vias" % new.size())

# ---- Drawings ----
func draw_shape(shape: String) -> void:
	pen.shape = shape
	tool = Tool.DRAW

func _click_draw(double: bool) -> void:
	var points := pen.click(_snap(_cursor), double)
	if points.is_empty(): return queue_redraw()
	var add := func(words := "") -> void: add_drawing(DrawTool.make(pen.shape, points, pen.current(), words))
	if pen.shape in DrawTool.ASKS: %Ask.ask("Text", "", true, add)
	else: add.call()

## A closed line on the layer of the edge is the edge itself, or a hole in the board.
func add_drawing(d: Dictionary) -> void:
	unseen.erase(d.layer)
	var ring := PcbArt.path(d) if d.layer == "Edge.Cuts" and d.shape in ["rect", "circle", "poly"] else PackedVector2Array()
	if ring.is_empty(): board.drawings.append(d)
	elif board.outline.is_empty() or not Geometry2D.is_point_in_polygon(ring[0], board.outline): board.outline = ring.slice(0, -1)
	else: board.cutouts.append(ring.slice(0, -1))
	commit()

## A mark beside every drawing that has some.
func _draw_constraints(on: CanvasItem) -> void:
	if board.constraints.is_empty(): return
	var marks := {}
	for c in board.constraints: for m in c.of: marks[m[0]] = marks.get(m[0], "") + " " + Constraints.mark(c)
	on.draw_set_transform(Vector2.ZERO)
	for d in board.drawings: if marks.has(d.get("id", "")): on.draw_string(Palette.FONT, _origin + PcbArt.middle(d) * _zoom + Vector2(6, 16 if d.shape == "point" else -6), marks[d.id].strip_edges(), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, MARKS)
	on.draw_set_transform(_origin, 0, Vector2.ONE * _zoom)

## The points that can be dragged. The line of a dimension has one too.
func _handles(d: Dictionary) -> Array:
	if d.shape == "table": return []
	var out: Array = Array(PcbBoard.points(d.p))
	if d.get("kind") in ["aligned", "orthogonal"]: out.append((Dimension.bar(d)[0] + Dimension.bar(d)[1]) / 2)
	return out

func _move_handle(d: Dictionary, k: int, to: Vector2) -> void:
	if k < d.p.size(): d.p[k] = PcbBoard.arr(to)
	else: d.height = snappedf(Dimension.height_at(d, to), 1e-4)

func _drawing_at(at: Vector2, inside: bool) -> Array:
	for i in range(board.drawings.size() - 1, -1, -1):
		var d: Dictionary = board.drawings[i]
		if not unseen.has(d.layer) and (PcbArt.is_inside(d, at) if inside else PcbArt.is_hit(d, at, 4 / _zoom)): return ["drawing", i]
	return []

# ---- What is under the mouse ----
func item_at(at: Vector2, layers := PcbLayers.EVERY) -> Dictionary:
	var best := {}
	var point := { "pts": PackedVector2Array([at]), "r": 0.0 }
	for i in board.near(Rect2(at, Vector2.ZERO).grow(3 / _zoom)):
		if not i.layers & layers & shown() or not i.box.grow(3 / _zoom).has_point(at) or PcbBoard.gap(point, i.shape) > 3 / _zoom: continue
		if best.is_empty() or best.kind == "track" or i.kind == "pad": best = i
	return best

func _hit(at: Vector2) -> Array:
	for s in selection:      # its points lie above all else
		if s[0] not in ["drawing", "handle"] or selection.size() > 1: continue
		var points := _handles(board.drawings[s[1]])
		for k in points.size(): if points[k].distance_to(at) < 6 / _zoom: return ["handle", s[1], k]
	for k in board.outline.size(): if board.outline[k].distance_to(at) < 6 / _zoom: return ["corner", k]
	var i := item_at(at, layer)
	if i.is_empty(): i = item_at(at)
	if i and (i.kind != "pad" or i.ref == ""): return [i.kind, i.index]
	var drawn := _drawing_at(at, false)
	if drawn and i.is_empty(): return drawn
	var smallest := []
	var least := INF
	for r in board.refs():
		var area := board.box_of(r)
		if area.has_point(at) and area.get_area() < least:
			least = area.get_area()
			smallest = ["part", r]
	if smallest: return smallest
	drawn = _drawing_at(at, true)
	if drawn: return drawn
	for z in board.zones.size(): if not board.zones[z].has("teardrop") and _side_at(at, PcbBoard.points(board.zones[z].pts)) >= 0 and board.zones[z].layer & layer: return ["zone", z]
	var side := _side_at(at, board.outline)
	return ["edge", side] if side >= 0 else []

func _side_at(p: Vector2, pts: PackedVector2Array) -> int:
	for k in pts.size():
		if Geometry2D.get_closest_point_to_segment(p, pts[k], pts[(k + 1) % pts.size()]).distance_to(p) < 5 / _zoom: return k
	return -1

# ---- Drawing ----
const MANY := 20000           ## pieces of copper
var _turn := 0
## The layers are nodes of their own under %World, which moves with the view. This control draws the grid below them, %Over the rest above.
func redraw_board() -> void:
	_arrange()
	queue_redraw()
	_turn += 1
	if board.items.size() < MANY:
		for v in _views.values(): v.draw_anew()
		return
	# One layer at a time, so that the window does not stand still.
	var mine := _turn
	for l in _views.keys():
		while not is_visible_in_tree(): await get_tree().process_frame
		if mine != _turn: return
		if _views.has(l): _views[l].draw_anew()
		await get_tree().process_frame

## Makes the views of the layers and puts them in order, the one that is worked on above the others.
func _arrange() -> void:
	if not is_node_ready(): return
	var copper := PcbLayers.list(board.copper())
	copper.reverse()
	copper.erase(layer)
	var order: Array = copper + [layer] + PcbLayers.OTHERS.keys() + ["holes"]
	for l in _views.keys():
		if l in order: continue
		_views[l].queue_free()
		_views.erase(l)
	for i in order.size():
		var l = order[i]
		if not _views.has(l):
			_views[l] = PcbLayerView.new()
			_views[l].canvas = self
			_views[l].layer = l
			%World.add_child(_views[l])
		%World.move_child(_views[l], i)
		var name: String = PcbLayers.name_of(l) if l is int else l
		_views[l].visible = not unseen.has(name)
		var away: bool = l != layer if l is int else name.begins_with("B.") and layer != PcbBoard.BACK or name.begins_with("F.") and layer == PcbBoard.BACK
		_views[l].modulate = DIM if away else Color.WHITE

## Layers with something that the router hides, or shows again, are drawn anew.
func _lift() -> void:
	var now: Dictionary = _drawn.get("hide", {})
	for k in now.merged(_lifted):
		if now.has(k) == _lifted.has(k) or k >= board.items.size(): continue
		for l in PcbLayers.list(board.items[k].layers): if _views.has(l): _views[l].queue_redraw()
		if board.items[k].drill > 0: _views.holes.queue_redraw()
	_lifted = now.duplicate()

## Draws one layer, for PcbLayerView.
func paint(on: CanvasItem, what: Variant) -> void:
	if what is int: _paint_copper(on, what)
	elif what is String and what == "holes":
		var vias := PcbInk.new(on, VIA)
		var rings := PcbInk.new(on, HOLE)
		var holes := PcbInk.new(on, BACKGROUND)
		for i in board.items:
			if i.drill == 0 or _lifted.has(i.id) or i.kind == "via" and not i.layers & shown(): continue
			(vias if i.kind == "via" else rings).shape(i.shape)
			holes.circle(i.at, i.drill / 2)
		for ink in [vias, rings, holes]: ink.finish()
	else: _paint_art(on, what, PcbLayers.OTHERS[what][1])

## Copper is solid, so that joints and ends look joined.
func _paint_copper(on: CanvasItem, l: int) -> void:
	var color := PcbLayers.color(l)
	var areas := PcbInk.new(on, Color(color, 0.4))
	for f in board.fills: if f.layer == l: areas.outline(f.pts)
	areas.finish()
	var copper := PcbInk.new(on, color)
	for i in board.items: if i.layers & l and i.drill == 0 and not _lifted.has(i.id): copper.shape(i.shape)
	copper.finish()
	_paint_art(on, PcbLayers.name_of(l), color)

func _paint_art(on: CanvasItem, name: String, color: Color) -> void:
	var ink := PcbInk.new(on, color)
	for d in board.art(name):
		if d[2]: ink.outline(d[0])
		if d[1] > 0: ink.way(d[0], d[1])
	ink.finish()

const EASY := 300            ## corners that Godot can cut into triangles quickly
static var _triangles := {}      # outline -> [[points, corners of the triangles]]
## Godot cannot fill every outline that KiCad makes: its holes are joined to the edge by slits. Such a one is cut into tiles until it can.
static func triangles(pts: PackedVector2Array) -> Array:
	if _triangles.has(pts): return _triangles[pts]
	if _triangles.size() > 50000: _triangles.clear()
	var corners := Geometry2D.triangulate_polygon(pts) if pts.size() <= EASY else PackedInt32Array()
	var out := []
	if corners: out.append([pts, corners])
	elif pts.size() > 3:
		var tile := PcbBoard.box({ "pts": pts, "r": 0.01 })
		var rings := Geometry2D.intersect_polygons(pts, PcbBoard.corners(tile))
		var outer := rings.filter(func(r): return not Geometry2D.is_polygon_clockwise(r))
		var holes := rings.filter(Geometry2D.is_polygon_clockwise)
		for h: PackedVector2Array in holes: h.reverse()
		_cut_up(outer, holes, tile, 14, out)
	_triangles[pts] = out
	return out

static func _cut_up(outer: Array, holes: Array, tile: Rect2, left: int, out: Array) -> void:
	if outer.is_empty(): return
	if left == 0 or outer.reduce(func(n, r): return n + r.size(), 0) + holes.reduce(func(n, r): return n + r.size(), 0) <= EASY:
		var pieces := outer
		for h in holes:
			var next := []
			for p in pieces: next.append_array(Geometry2D.clip_polygons(p, h))
			pieces = next
			if pieces.any(Geometry2D.is_polygon_clockwise):      # this hole is in the middle: smaller tiles cut through it
				if left == 0: pieces = pieces.filter(func(p): return not Geometry2D.is_polygon_clockwise(p))
				else: break
		var corners := pieces.map(func(p): return Geometry2D.triangulate_polygon(p))
		var good := range(pieces.size()).filter(func(i): return corners[i] and not Geometry2D.is_polygon_clockwise(pieces[i]))
		if left == 0 or good.size() == pieces.size():
			for i in good: out.append([pieces[i], corners[i]])
			return
	for tile_half in _halves(tile):
		var within := PcbBoard.corners(tile_half)
		var clip := func(rings: Array) -> Array:
			var some := []
			for r in rings:
				var around := PcbBoard.box({ "pts": r, "r": 0.0 })
				if tile_half.encloses(around): some.append(r)
				elif tile_half.intersects(around): some.append_array(Geometry2D.intersect_polygons(r, within).filter(func(p): return not Geometry2D.is_polygon_clockwise(p)))
			return some
		_cut_up(clip.call(outer), clip.call(holes), tile_half, left - 1, out)

static func _halves(r: Rect2) -> Array:
	var one := Vector2(r.size.x / 2, r.size.y) if r.size.x > r.size.y else Vector2(r.size.x, r.size.y / 2)
	return [Rect2(r.position, one), Rect2(r.end - one, one)]

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BACKGROUND)
	_draw_frame()
	for d in board.drawings: if d.shape == "image" and not unseen.has(d.layer):
		var texture := PcbArt.texture(d)
		var where := PcbArt.bounds(d)
		if texture: draw_texture_rect(texture, Rect2(_origin + where.position * _zoom, where.size * _zoom), false, Color(1, 1, 1, 0.7))
	if _show_grid: _draw_grid()
	%World.transform = Transform2D(0, Vector2.ONE * _zoom, 0, _origin)
	%Over.queue_redraw()

## The paper with its title block, if the board has one.
func _draw_frame() -> void:
	if board.page.is_empty() or unseen.has("Frame"): return
	var now := [board.page.hash(), frame]
	if now != _frame_of:
		_frame_of = now
		var design := FrameDesign.open(frame if frame else FrameDesign.KICAD)
		_marks = design.marks(board.paper(), board.page_facts(), true) if design else []
		for m in _marks: m.color = FRAME
	FrameDesign.paint(self, _marks, _origin, _zoom)

## The lines that are equally thin at every size, for %Over.
func _draw_over() -> void:
	var on: CanvasItem = %Over
	on.draw_set_transform(_origin, 0, Vector2.ONE * _zoom)
	var thin := 1.5 / _zoom
	if lit:
		for f in board.fills: if f.net == lit and f.layer & shown():
			var ink := PcbInk.new(on, Color(PcbLayers.color(f.layer).lightened(0.3), 0.5))
			ink.outline(f.pts)
			ink.finish()
		for i in board.items: if board.net_name(i) == lit and i.layers & shown(): _draw_shape(on, i.shape, PcbLayers.color(PcbLayers.list(i.layers)[0]).lightened(0.4) if i.drill == 0 else Color.WHITE)
	_draw_selected(on, thin)
	for ring in [board.outline] + board.cutouts: if ring.size() > 1: on.draw_polyline(PcbBoard.closed(ring), EDGE, thin)
	for z in board.zones.size():
		if board.zones[z].has("teardrop"): continue
		if board.zones[z].layer & shown(): on.draw_polyline(PcbBoard.closed(PcbBoard.points(board.zones[z].pts)), Color.WHITE if ["zone", z] in selection else PcbLayers.color(PcbLayers.list(board.zones[z].layer)[0]), thin)
	for k in board.keepouts(): if k.has("ref") and k.layer & shown(): on.draw_polyline(PcbBoard.closed(PcbBoard.points(k.pts)), Color(PcbLayers.color(PcbLayers.list(k.layer)[0]), 0.6), thin)
	if board.ratsnest:
		var air := PackedVector2Array()
		for r in board.ratsnest: air.append_array([r[0], r[1]])
		on.draw_multiline(air, AIR, 1 / _zoom)
	for s in selection:
		match s[0]:
			"part": if board.circuit.has(s[1]): on.draw_rect(board.box_of(s[1]), Color.WHITE, false, thin)
			"via": if not _drawn: on.draw_arc(PcbBoard.vec(board.vias[s[1]].at), board.vias[s[1]].size / 2 + 2 * thin, 0, TAU, 24, Color.WHITE, thin)
			"pad": on.draw_polyline(PcbBoard.closed(PcbBoard.polygon(PcbBoard.pad_shape(board.pads[s[1]], Transform2D.IDENTITY), 2 * thin)), Color.WHITE, thin)
			"corner": on.draw_circle(board.outline[s[1]], 4 / _zoom, Color.WHITE)
	for d in board.drawings: if d.shape == "point" and not unseen.has(d.layer):
		for arm in [Vector2(d.size / 2, 0), Vector2(0, d.size / 2)]: on.draw_line(PcbBoard.vec(d.p[0]) - arm, PcbBoard.vec(d.p[0]) + arm, PcbLayers.color_of(d.layer), thin)
	_draw_constraints(on)
	for d in selected_drawings():
		on.draw_rect(PcbArt.bounds(d).grow(2 * thin), Color(1, 1, 1, 0.4), false, thin)
		if selection.size() == 1: for p in _handles(d): on.draw_circle(p, 4 / _zoom, Color.WHITE)
	if board.pads or tool == Tool.PAD:      # a footprint: its middle, and the numbers of the pads
		for arm in [Vector2(12, 0), Vector2(0, 12)]: on.draw_line(-arm / _zoom, arm / _zoom, AIR, thin)
		on.draw_set_transform(Vector2.ZERO)
		for p in board.pads:
			var high := clampi(int(minf(p.size[0], p.size[1]) * _zoom * 0.45), 0, 40)
			if high > 6: on.draw_string(Palette.FONT, _origin + PcbBoard.vec(p.at) * _zoom + Vector2(-100, high * 0.35), p.number, HORIZONTAL_ALIGNMENT_CENTER, 200, high, Color.WHITE)
		on.draw_set_transform(_origin, 0, Vector2.ONE * _zoom)
	_draw_drafts(on, thin)
	for p in board.problems: on.draw_arc(p.at, 7 / _zoom, 0, TAU, 20, Color("ffb000") if p.warning else BAD, thin)
	for p in board.tight: on.draw_arc(p.at, 6 / _zoom, 0, TAU, 20, Color("ffb000"), thin)
	for p in board.shorts:
		on.draw_circle(p.at, 5 / _zoom, BAD)
		on.draw_arc(p.at, 11 / _zoom, 0, TAU, 24, BAD, 2 * thin)
	if marked != Vector2.INF: on.draw_arc(marked, 16 / _zoom, 0, TAU, 30, Color.WHITE, 2 * thin)
	on.draw_set_transform(Vector2.ZERO)
	var named := []      # one word for shorts that are close together
	for p in board.shorts:
		var at: Vector2 = _origin + p.at * _zoom
		if named.any(func(n): return n.distance_to(at) < 60): continue
		named.append(at)
		on.draw_string(Palette.FONT, at + Vector2(14, -6), "SHORT", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, BAD)

func _draw_selected(on: CanvasItem, thin: float) -> void:
	var chosen := {}
	for s in selection: if s[0] == "track": chosen[s[1]] = true
	if chosen and not _drawn: for i in board.items: if i.kind == "track" and chosen.has(i.index): _draw_shape(on, i.shape, PcbLayers.color(i.layers).lightened(0.45))

func _draw_drafts(on: CanvasItem, thin: float) -> void:
	if _drawn:
		for t in _drawn.tracks:
			_draw_shape(on, PcbBoard.line_shape(PcbBoard.vec(t.a), PcbBoard.vec(t.b), t.width), BAD if t.bad else PcbLayers.color(t.layer).lightened(0.3 if t.head else 0.0))
		for v in _drawn.vias:
			on.draw_circle(PcbBoard.vec(v.at), v.size / 2, BAD if v.bad else VIA)
			on.draw_circle(PcbBoard.vec(v.at), v.drill / 2, BACKGROUND)
	if _area: on.draw_polyline(_area + PackedVector2Array([_snap(_cursor)]), Color.WHITE, thin)
	var zero := PcbBoard.vec(board.rules.origin)
	if zero:
		on.draw_arc(zero, 6 / _zoom, 0, TAU, 24, BAD, thin)
		for arm in [Vector2(10, 0), Vector2(0, 10)]: on.draw_line(zero - arm / _zoom, zero + arm / _zoom, BAD, thin)
	if _measured: _draw_measure(on, thin)
	if tool == Tool.DRAW and pen.points:
		var lines := []
		var d := pen.draft(_snap(_cursor))
		if d: PcbArt.add(lines, d)
		for l in lines: if l[0].size() > 1: on.draw_polyline(l[0], Color.WHITE, maxf(l[1], thin))
	if _box and lasso and tool == Tool.SELECT:
		if _ring.size() > 1: on.draw_polyline(_ring + PackedVector2Array([_ring[0]]), EDGE, thin)
	elif _box: on.draw_rect(Rect2((_press_at - _origin) / _zoom, Vector2.ZERO).expand(_cursor), EDGE, false, thin)

func _draw_measure(on: CanvasItem, thin: float) -> void:
	var a: Vector2 = _measured[0]
	var b: Vector2 = _measured[1] if _measured.size() > 1 else _snap_to_copper(_cursor)
	on.draw_line(a, b, Color.WHITE, thin)
	for p in [a, b]: on.draw_circle(p, 3 / _zoom, Color.WHITE)
	on.draw_set_transform(Vector2.ZERO)
	on.draw_string_outline(Palette.FONT, _origin + b * _zoom + Vector2(12, -8), _measure_text(a, b), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 6, BACKGROUND)
	on.draw_string(Palette.FONT, _origin + b * _zoom + Vector2(12, -8), _measure_text(a, b), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
	on.draw_set_transform(_origin, 0, Vector2.ONE * _zoom)

static func _measure_text(a: Vector2, b: Vector2) -> String:
	return "%.3f mm   x %.3f   y %.3f   %.1f°" % [a.distance_to(b), absf(b.x - a.x), absf(b.y - a.y), fposmod(-rad_to_deg((b - a).angle()), 360)]

func _draw_shape(on: CanvasItem, s: Dictionary, color: Color) -> void:
	var ink := PcbInk.new(on, color)
	ink.shape(s)
	ink.finish()

func _draw_grid() -> void:
	var step := grid * _zoom
	while step < 12: step *= 2
	var from := _origin + PcbBoard.vec(board.rules.grid_at) * _zoom
	var at := Vector2(fposmod(from.x, step), fposmod(from.y, step))
	var dots := PackedVector2Array()
	for x in int(size.x / step) + 1:
		for y in int(size.y / step) + 1:
			var p := at + Vector2(x, y) * step
			dots.append_array([p, p + Vector2(1, 0)])
	if dots: draw_multiline(dots, GRID, 1)

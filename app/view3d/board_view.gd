class_name BoardView
extends HSplitContainer
## The board in 3D with its parts. Drag to turn it, right-drag to move it, the wheel goes closer.

signal said(text: String)
signal files_wanted(ending: String)

# === CONTROL KNOBS ===
const TURN_STEP := 15.0            ## degrees for one click
const DRAG_SPEED := 0.4            ## degrees for a pixel
const ZOOM_STEP := 1.15
const OPENING := 35.0              ## degrees that the camera sees
const PICTURE_WIDTH := 3840

## What can be shown: [title, sheets of BoardMesh, shown at first]. Parts have their own names.
const ROWS := [["Board", ["Body", "Edge"], true], ["Front copper", ["F.Cu"], true], ["Inner copper", ["In"], true], ["Back copper", ["B.Cu"], true], ["Plated holes", ["Plated"], true],
	["Solder mask", ["F.Mask", "B.Mask"], true], ["Silkscreen", ["F.SilkS", "B.SilkS"], true], ["Solder paste", ["F.Paste", "B.Paste"], false], ["Glue", ["F.Adhes", "B.Adhes"], false],
	["Drawings", ["Dwgs.User"], false], ["Comments", ["Cmts.User"], false], ["Eco 1", ["Eco1.User"], false], ["Eco 2", ["Eco2.User"], false],
	["Parts with pins", ["Pins"], true], ["Surface parts", ["Surface"], true], ["Simple bodies", ["Simple"], true], ["Axes", ["Axes"], false]]
## yaw and pitch
const VIEWS := { "Top": [0, 90], "Bottom": [0, -90], "Front": [0, 0], "Back": [180, 0], "Left": [-90, 0], "Right": [90, 0], "From a corner": [25, 45] }
const GRIDS := [0.0, 1.0, 2.0, 5.0, 10.0]

var board: PcbBoard
var folder := "":
	set(v):
		folder = v
		models.folder = v
var models := PartModels.new()
var yaw := 25.0
var pitch := 45.0
var roll := 0.0
var distance := 100.0
var target := Vector3.ZERO
var _parts := {}             # ref -> Node3D. Its meshes have the metas "kind", and "simple" if it is not from a file
var _waiting := {}           # file -> [[ref, model]]
var _hidden := {}
var _chosen := []
var _built := 0              # hash of the board that is shown
var _grid := 0
var _drags := 0              # the mouse button that is held
var _moved := false

func _ready() -> void:
	models.ready_one.connect(_on_model)
	%Ribbon.current = _current
	for row in ROWS: if not row[2]: _hidden[row[0]] = true
	_list()

func _exit_tree() -> void: models.stop()

# ---- What is there ----
func show_board(now: PcbBoard, again := false) -> void:
	board = now
	var state := hash([board.state(), board.rules, board.copper(), folder, PartModels.library()])
	if state == _built and not again: return
	var first := _built == 0
	_built = state
	for n in %Things.get_children(): n.free()
	_parts.clear()
	_waiting.clear()
	var middle := BoardPlot.area(board).get_center()
	%Things.position = Vector3(-middle.x, -board.rules.thickness / 2, -middle.y)
	var sheets := BoardMesh.sheets(board)
	for name in sheets:
		if sheets[name][0].get_surface_count() == 0: continue
		var m := MeshInstance3D.new()
		m.name = name.replace(".", "_")
		m.mesh = sheets[name][0]
		m.mesh.surface_set_material(0, sheets[name][1])
		m.set_meta("kind", "In" if name.begins_with("In") else name)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if name == "Edge" else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		%Things.add_child(m)
	for ref in board.refs(): _add_part(ref)
	_draw_lines()
	_show_kinds()
	if first: zoom_to_fit()
	else: redraw()

func _add_part(ref: String) -> void:
	var part := Node3D.new()
	part.transform = PartModels.place(board, ref)
	%Things.add_child(part)
	_parts[ref] = part
	var asked := false
	for m in PartModels.of(board, ref):
		if m.hide: continue
		var file := models.find(m.path)
		if file == "": continue
		asked = true
		var mesh := models.mesh(file)
		if mesh: _add_mesh(ref, mesh, PartModels.in_footprint(m))
		else: _waiting.get_or_add(file, []).append([ref, m])
	if not asked: _add_simple(ref)

func _add_simple(ref: String) -> void:
	var mesh := PartBody.mesh(board.footprint(ref))
	if mesh.get_surface_count(): _add_mesh(ref, mesh, Transform3D.IDENTITY, true)

func _add_mesh(ref: String, mesh: ArrayMesh, at: Transform3D, simple := false) -> void:
	if mesh.get_surface_count() == 0: return _add_simple(ref)
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.transform = at
	m.set_meta("kind", "Pins" if board.footprint(ref).pads.any(func(p): return p.drill > 0 and not p.get("plain")) else "Surface")
	if simple: m.set_meta("simple", true)
	_parts[ref].add_child(m)
	_show_mesh(m)

func _on_model(file: String) -> void:
	for w in _waiting.get(file, []): _add_mesh(w[0], models.mesh(file), PartModels.in_footprint(w[1]))
	_waiting.erase(file)
	_mark()
	_say_missing()
	redraw()

func _say_missing() -> void:
	var simple := _parts.keys().filter(func(r): return _parts[r].get_children().any(func(m): return m.has_meta("simple")))
	%Missing.text = "Reading %d models" % models.busy() if not _waiting.is_empty() else "All parts have a 3D model" if simple.is_empty() else "%d of %d parts have a simple body, as their model file is not there" % [simple.size(), _parts.size()]
	%Missing.tooltip_text = ", ".join(simple)

# ---- Shown and hidden ----
func _list() -> void:
	%Kinds.clear()
	var top: TreeItem = %Kinds.create_item()
	for row in ROWS:
		var item: TreeItem = %Kinds.create_item(top)
		item.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
		item.set_editable(0, true)
		item.set_checked(0, not _hidden.has(row[0]))
		item.set_text(0, row[0])

func _on_kind_edited() -> void:
	var item: TreeItem = %Kinds.get_edited()
	if item.is_checked(0): _hidden.erase(item.get_text(0))
	else: _hidden[item.get_text(0)] = true
	_show_kinds()
	redraw()

func _is_hidden(kind: String) -> bool: return ROWS.any(func(row): return kind in row[1] and _hidden.has(row[0]))

func _show_mesh(m: Node) -> void: m.visible = not _is_hidden(m.get_meta("kind")) and not (m.has_meta("simple") and _is_hidden("Simple"))

func _show_kinds() -> void:
	for m in %Things.get_children(): if m.has_meta("kind"): _show_mesh(m)
	for part in _parts.values(): for m in part.get_children(): _show_mesh(m)
	# Without the board one sees both sides of the copper.
	for m in %Things.get_children(): if m is MeshInstance3D and m.get_meta("kind", "") in ["F.Cu", "B.Cu", "In"]:
		m.mesh.surface_get_material(0).cull_mode = BaseMaterial3D.CULL_DISABLED if _is_hidden("Body") else BaseMaterial3D.CULL_BACK
	_say_missing()

## The axes and the grid.
func _draw_lines() -> void:
	var area := BoardPlot.area(board).grow(10)
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.vertex_color_use_as_albedo = true
	for old in ["Axes", "Grid"]: if %Things.has_node(old): %Things.get_node(old).free()
	var draw := func(name: String, kind: String, ends: Array) -> void:
		if ends.is_empty(): return
		var mesh := ImmediateMesh.new()
		mesh.surface_begin(Mesh.PRIMITIVE_LINES, paint)
		for e in ends:
			mesh.surface_set_color(e[1])
			mesh.surface_add_vertex(e[0])
		mesh.surface_end()
		var m := MeshInstance3D.new()
		m.name = name
		m.mesh = mesh
		if kind: m.set_meta("kind", kind)
		%Things.add_child(m)
	var from := Vector3(area.position.x + 5, 0, area.end.y - 5)
	var axes := []
	for a in [[Vector3.RIGHT, Color.RED], [Vector3.FORWARD, Color("00a000")], [Vector3.UP, Color.BLUE]]: axes.append_array([[from, a[1]], [from + a[0] * 15, a[1]]])
	draw.call("Axes", "Axes", axes)
	var grid := []
	var step: float = GRIDS[_grid]
	if step > 0:
		var grey := Color(0.6, 0.63, 0.67)
		for k in range(ceili(area.position.x / step), floori(area.end.x / step) + 1): for y in [area.position.y, area.end.y]: grid.append([Vector3(k * step, -0.1, y), grey])
		for k in range(ceili(area.position.y / step), floori(area.end.y / step) + 1): for x in [area.position.x, area.end.x]: grid.append([Vector3(x, -0.1, k * step), grey])
	draw.call("Grid", "", grid)

# ---- The camera ----
## Draws one picture. Nothing moves by itself here, so the computer rests in between.
func redraw() -> void:
	var camera: Camera3D = %Camera
	camera.basis = _looks()
	camera.position = target + camera.basis.z * distance
	camera.near = maxf(distance / 200, 0.05)
	camera.far = distance * 4 + 1000
	camera.size = distance * 2 * tan(deg_to_rad(OPENING / 2))
	%Light.basis = camera.basis * Basis.from_euler(Vector3(deg_to_rad(-35), deg_to_rad(30), 0))      # it comes from behind the shoulder
	%Viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

func _looks() -> Basis: return Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(-pitch)) * Basis(Vector3.BACK, deg_to_rad(roll))

func look_from(view: String) -> void:
	yaw = VIEWS[view][0]
	pitch = VIEWS[view][1]
	roll = 0
	zoom_to_fit()

func zoom_to_fit() -> void:
	if not board: return
	var area := BoardPlot.area(board).grow(-BoardPlot.MARGIN)
	target = Vector3.ZERO
	var looks := _looks().inverse()
	var most := Vector2(5, 5)
	var deep := 0.0
	for p in PcbBoard.corners(Rect2(-area.size / 2, area.size)): for y in [0.0, 8.0]:
		var seen := looks * Vector3(p.x, y, p.y)
		most = most.max(Vector2(absf(seen.x), absf(seen.y)))
		deep = maxf(deep, seen.z)
	var shape: Vector2 = %Picture.size.max(Vector2.ONE)
	distance = maxf(most.y, most.x * shape.y / shape.x) / tan(deg_to_rad(OPENING / 2)) * 1.08 + deep
	redraw()
func zoom_actual_size() -> void: zoom_to_fit()
func zoom_in() -> void: _zoom(1 / ZOOM_STEP, %Picture.size / 2)
func zoom_out() -> void: _zoom(ZOOM_STEP, %Picture.size / 2)

## What is under the pointer stays there.
func _zoom(by: float, at: Vector2) -> void:
	var now := clampf(distance * by, 1, 5000)
	_move((at - %Picture.size / 2) * (now / distance - 1) * distance)
	distance = now
	redraw()
func _move(pixels_at_distance: Vector2) -> void:
	var size: float = 2 * tan(deg_to_rad(OPENING / 2)) / %Picture.size.y
	var looks := _looks()
	target += (looks.y * pixels_at_distance.y - looks.x * pixels_at_distance.x) * size

func toggle_grid() -> void: _on_chosen("Grid", 0 if _grid else 4)
func rotate_left() -> void: _on_chosen("Turn", 0)
func rotate_right() -> void: _on_chosen("Turn", 1)

func _on_picture_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.pressed: %Picture.grab_focus()
		match event.button_index:
			MOUSE_BUTTON_WHEEL_UP: if event.pressed: _zoom(1 / Settings.zoom(true), event.position)
			MOUSE_BUTTON_WHEEL_DOWN: if event.pressed: _zoom(1 / Settings.zoom(false), event.position)
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				if event.pressed:
					_drags = event.button_index
					_moved = false
				elif _drags == event.button_index:
					_drags = 0
					if not _moved and event.button_index == MOUSE_BUTTON_LEFT: _pick(event.position)
	elif event is InputEventMouseMotion and _drags:
		if not _moved and event.relative.length() < 2: return
		_moved = true
		if _drags == MOUSE_BUTTON_LEFT and not event.shift_pressed:
			yaw = wrapf(yaw - event.relative.x * DRAG_SPEED, -180, 180)
			pitch = clampf(pitch + event.relative.y * DRAG_SPEED, -90, 90)
		else: _move(event.relative * distance)
		redraw()
	elif event is InputEventKey and event.pressed:
		var far := 40.0 * distance
		match event.keycode:
			KEY_LEFT: _move(Vector2(far, 0))
			KEY_RIGHT: _move(Vector2(-far, 0))
			KEY_UP: _move(Vector2(0, far))
			KEY_DOWN: _move(Vector2(0, -far))
			KEY_Z: look_from("Bottom" if event.shift_pressed else "Top")
			KEY_X: look_from("Left" if event.shift_pressed else "Right")
			KEY_Y: look_from("Back" if event.shift_pressed else "Front")
			KEY_F: _on_ribbon("Flip")
			_: return
		if event.ctrl_pressed: return
		%Picture.accept_event()
		redraw()

# ---- Parts ----
func _pick(at: Vector2) -> void:
	var from: Vector3 = %Camera.project_ray_origin(at)
	var way: Vector3 = %Camera.project_ray_normal(at)
	var best := INF
	var found := ""
	for ref in _parts: for m in _parts[ref].get_children():
		if not m.visible: continue
		var back: Transform3D = m.global_transform.affine_inverse()
		var hit = m.mesh.get_aabb().intersects_ray(back * from, back.basis * way)
		if hit == null: continue
		var far := from.distance_to(m.global_transform * hit)
		if far < best:
			best = far
			found = ref
	select_parts([found] if found else [])
	if found: said.emit("%s   %s   %s" % [found, board.circuit[found].value, board.parts[found].footprint])

func select_parts(names: Array) -> void:
	_chosen = names.filter(func(n): return _parts.has(n))
	_mark()
	redraw()
func selected_parts() -> Array: return _chosen
func cancel() -> void:
	%Ribbon.close()
	if _chosen: select_parts([])

func _mark() -> void: for ref in _parts: for m in _parts[ref].get_children(): m.material_overlay = %Mark.material_overlay if ref in _chosen else null

# ---- The strip ----
func _current(button: String) -> int:
	match button:
		"Look": return int(%Camera.projection == Camera3D.PROJECTION_ORTHOGONAL)
		"Grid": return _grid
		"View": for k in VIEWS.size(): if VIEWS.values()[k][0] == yaw and VIEWS.values()[k][1] == pitch and roll == 0: return k
	return -1

func _on_ribbon(button: String) -> void:
	match button:
		"Flip":
			pitch = -pitch
			redraw()
		"Reload": show_board(board, true)
		"Photo": %PhotoDialog.popup_centered()
		"Step": files_wanted.emit("step")

func _on_chosen(button: String, index: int) -> void:
	match button:
		"View": return look_from(VIEWS.keys()[index])
		"Look": %Camera.projection = Camera3D.PROJECTION_ORTHOGONAL if index else Camera3D.PROJECTION_PERSPECTIVE
		"Grid":
			_grid = index
			_draw_lines()
			_show_kinds()
		"Turn":
			var by := TURN_STEP * (1 if index % 2 else -1)
			match index / 2:
				0: yaw = wrapf(yaw + by, -180, 180)
				1: pitch = clampf(pitch + by, -90, 90)
				2: roll = wrapf(roll + by, -180, 180)
	redraw()

func _on_library(path: String) -> void:
	PartModels.set_library(path)
	show_board(board, true)

## A picture of what is seen, finer than the screen.
func picture() -> Image:
	var view := SubViewport.new()
	var shape: Vector2 = %Picture.size
	view.size = Vector2i(PICTURE_WIDTH, roundi(PICTURE_WIDTH * shape.y / shape.x))
	view.world_3d = %Viewport.find_world_3d()
	view.msaa_3d = Viewport.MSAA_4X
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(view)
	var camera: Camera3D = %Camera.duplicate()
	view.add_child(camera)
	camera.global_transform = %Camera.global_transform
	camera.make_current()
	await RenderingServer.frame_post_draw
	var out := view.get_texture().get_image()
	view.queue_free()
	return out

func _on_photo(path: String) -> void:
	if path.get_extension().to_lower() not in ["png", "jpg"]: path += ".png"
	var image := await picture()
	var bad := image.save_jpg(path, 0.92) if path.get_extension().to_lower() == "jpg" else image.save_png(path)
	said.emit("Could not save " + path.get_file() if bad else "Saved " + path.get_file())

class_name PictureConverter
extends Window
## Makes a symbol, a footprint, a drawing on the board or a part of a drawing sheet from a picture.

signal symbol_made(path: String)
signal footprint_made(title: String)
signal reference_made(image: Image, wide: float, layer: String)      ## to draw after: nothing of it is made
signal art_made(areas: Array, layer: String)
signal frame_made(item: Array)
signal said(text: String)

const LAYERS := ["F.SilkS", "B.SilkS", "F.Cu", "B.Cu", "F.Mask", "B.Mask", "F.Fab", "Cmts.User"]
const LAYER_NAMES := ["Silkscreen, front", "Silkscreen, back", "Copper, front", "Copper, back", "Mask opening, front", "Mask opening, back", "Fabrication", "Comments"]
const AIMS := ["Footprint in the library", "Drawing on this board", "Symbol in the library", "Part of the drawing sheet", "Reference picture on this board"]

var image: Image
var areas := []

func _ready() -> void:
	for a in AIMS: %Aim.add_item(a)
	for l in LAYER_NAMES: %Layer.add_item(l)
	files_dropped.connect(func(files): _on_open(files[0]))
	_on_aim(0)

func open() -> void: popup_centered()

func _on_open(path: String) -> void:
	var found := Image.load_from_file(path)
	if not found: return _note("%s is not a picture" % path.get_file())
	image = found
	%PictureName.text = path.get_file().get_basename().validate_filename().replace(" ", "_")
	%Original.texture = ImageTexture.create_from_image(image)
	refresh()

func refresh() -> void:
	if not image: return
	areas = PictureTrace.areas(image, %Level.value, %Inverted.button_pressed, %Wide.value)
	var corners := 0
	for a in areas: corners += a.size()
	_note("%.1f x %.1f mm, %d areas with %d corners" % [%Wide.value, %Wide.value * image.get_height() / image.get_width(), areas.size(), corners])
	%Result.queue_redraw()

func _note(text: String) -> void: %Note.text = text

func _on_draw_result() -> void:
	var on: Control = %Result
	on.draw_rect(Rect2(Vector2.ZERO, on.size), Color(0.985, 0.98, 0.965))
	if not image: return
	var zoom := minf(on.size.x / %Wide.value, on.size.y / (%Wide.value * image.get_height() / image.get_width())) * 0.96
	on.draw_set_transform(on.size / 2, 0, Vector2(zoom, zoom))
	for a in areas: for piece in PcbCanvas.triangles(a): RenderingServer.canvas_item_add_triangle_array(on.get_canvas_item(), piece[1], piece[0], PackedColorArray([Color(0.1, 0.1, 0.1)]))

func _on_aim(index: int) -> void:
	for node in [%Layer, %LayerLabel]: node.visible = index in [0, 1, 4]
	%PictureName.editable = index in [0, 2]

func _on_make() -> void:
	if %Aim.selected == 4 and image:
		reference_made.emit(image, %Wide.value, LAYERS[%Layer.selected])
		return hide()
	if areas.is_empty(): return _note("Open a picture first" if not image else "Nothing is dark enough")
	var title: String = %PictureName.text.strip_edges()
	var layer: String = LAYERS[%Layer.selected]
	match %Aim.selected:
		0:
			if title == "" or not title.is_valid_filename(): return _note("Give it a name")
			var path := Footprints.folder().path_join(title + ".kicad_mod")
			if FileAccess.file_exists(path): return _note("There is already a footprint " + title)
			DirAccess.make_dir_recursive_absolute(Footprints.folder())
			if not _write(path, PictureTrace.footprint(title, areas, layer)): return
			footprint_made.emit(title)
			_note("Saved the footprint " + title)
		1:
			art_made.emit(areas, layer)
			hide()
		2:
			if title == "" or not title.is_valid_filename(): return _note("Give it a name")
			var path := SymbolLibrary.folder().path_join(title + ".kicad_sym")
			if FileAccess.file_exists(path): return _note("There is already a library " + title)
			DirAccess.make_dir_recursive_absolute(SymbolLibrary.folder())
			if not _write(path, PictureTrace.symbol(title, areas)): return
			hide()
			symbol_made.emit(path)
		3:
			frame_made.emit(PictureTrace.frame_item(areas))
			hide()

func _write(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file and file.store_string(text): return true
	_note("Could not save " + path.get_file())
	return false
func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

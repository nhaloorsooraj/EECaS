extends Tree
## The layers of the board. A click on the name of a copper layer makes it the one to draw on, the box in front shows or hides a layer.

signal picked(layer: int)
signal shown(name: String, on: bool)

var _said := ""      # what is listed: it is made anew only if that changes, so that the list does not jump

func _ready() -> void:
	set_column_expand(0, false)
	set_column_custom_minimum_width(0, 34)
	item_edited.connect(func(): shown.emit(get_edited().get_metadata(0), get_edited().is_checked(0)))
	item_selected.connect(_on_selected)

func show_board(board: PcbBoard, layer: int, hidden: Dictionary) -> void:
	var now := str([board.copper(), layer, hidden])
	if now == _said: return
	_said = now
	clear()
	var top := create_item()
	for l in PcbLayers.list(board.copper()): _add(top, PcbLayers.name_of(l), PcbLayers.title(l), PcbLayers.color(l), hidden, l, l == layer)
	for name in PcbLayers.OTHERS: _add(top, name, PcbLayers.OTHERS[name][0], PcbLayers.OTHERS[name][1], hidden, 0, false)
	_add(top, "Frame", "Drawing frame", PcbCanvas.FRAME, hidden, 0, false)

func _add(top: TreeItem, name: String, title: String, color: Color, hidden: Dictionary, layer: int, used: bool) -> void:
	var row := create_item(top)
	row.set_cell_mode(0, TreeItem.CELL_MODE_CHECK)
	row.set_editable(0, true)
	row.set_checked(0, not hidden.has(name))
	row.set_metadata(0, name)
	row.set_tooltip_text(0, "Show or hide")
	row.set_text(1, title)
	row.set_metadata(1, layer)
	row.set_tooltip_text(1, name)
	row.set_icon(1, _swatch(color))
	if used: row.set_custom_bg_color(1, get_theme_color("selection_color", "LineEdit"))
	row.set_selectable(0, false)
	row.set_selectable(1, layer != 0)

static func _swatch(color: Color) -> Texture2D:
	var image := Image.create_empty(14, 14, false, Image.FORMAT_RGBA8)
	image.fill(Color(color, 1))
	return ImageTexture.create_from_image(image)

func _on_selected() -> void:
	var layer: int = get_selected().get_metadata(1)
	if layer: picked.emit.call_deferred(layer)      # the list is made anew then

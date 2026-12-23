@tool
class_name SheetBlock
extends PartNode
## A sheet inside a sheet, drawn as a box. Its pins are joined to the hierarchical labels of the same name on that sheet.
## A double click opens the sheet.

const SCENE := "res://schematic/sheet_block.tscn"
const COLOR := Color("840084")

@export var title := "Sheet"
@export_storage var file := ""
@export_storage var block_size := Vector2(200, 100)
## [{ name, shape, at, side }], seen from the top left corner.
@export_storage var ports := []
## The names of the sheet inside start with this.
@export_storage var scope := "/Sheet/"
@export_storage var uuid := ""
@export_storage var extra := PackedStringArray()

func _ready() -> void:
	_make_pins()
	super()

func _make_pins() -> void:
	for p in $Pins.get_children():
		$Pins.remove_child(p)
		p.free()
	for port in ports:
		var pin := Pin.new()
		pin.name = PartFile._node_name(self, port.name)
		pin.label = KicadPart.readable(port.name)
		pin.net_label = port.name
		pin.position = port.at
		pin.side = port.side
		pin.length = 0
		$Pins.add_child(pin)

## After its ports or its size changed.
func rebuild() -> void:
	_make_pins()
	pins.clear()
	for p in $Pins.get_children(): pins[String(p.name)] = p
	refresh()

const CORNER := -2
## What can be dragged at this point of the sheet: the number of a port, CORNER for the size, or -1.
func handle_at(at: Vector2) -> int:
	var p := at - position
	if p.distance_to(block_size) < 10: return CORNER
	for i in ports.size():
		var inward: Vector2 = -Pin.DIRECTIONS[ports[i].side]
		if Rect2(-12, -7, 24, 14).has_point(p - ports[i].at - inward * 12): return i
	return -1

## Moves a port along the edges, or the corner. Returns where ports were and are, for Sheet.follow().
func drag_handle(handle: int, to: Vector2) -> Dictionary:
	var before := ports.map(func(p): return position + p.at)
	ports = ports.duplicate(true)
	var p := to - position
	if handle == CORNER:
		var least := Vector2(40, 40)
		for port in ports:
			if port.side in [Pin.Side.LEFT, Pin.Side.RIGHT]: least.y = maxf(least.y, port.at.y + 10)
			else: least.x = maxf(least.x, port.at.x + 10)
		block_size = p.max(least)
		for port in ports:
			if port.side == Pin.Side.RIGHT: port.at.x = block_size.x
			if port.side == Pin.Side.DOWN: port.at.y = block_size.y
	else:
		p = p.clamp(Vector2.ZERO, block_size)
		var ways := [p.x, block_size.x - p.x, p.y, block_size.y - p.y]       # in the order of Pin.Side
		var side: int = ways.find(ways.min())
		match side:
			Pin.Side.LEFT: p.x = 0
			Pin.Side.RIGHT: p.x = block_size.x
			Pin.Side.UP: p.y = 0
			Pin.Side.DOWN: p.y = block_size.y
		if range(ports.size()).any(func(i): return i != handle and ports[i].at.distance_to(p) < 5): return {}
		ports[handle].at = p
		ports[handle].side = side
	rebuild()
	var moves := {}
	for i in ports.size(): moves[Sheet._key(before[i])] = position + ports[i].at
	return moves

func is_drawn_only() -> bool: return true
func pin_net(pin: Pin) -> String: return "" if Bus.is_bus(pin.net_label) else scope + SheetLabel.plain(pin.net_label)
func component() -> String: return SCENE

func make_twin() -> PartNode:
	var copy: SheetBlock = load(SCENE).instantiate()
	for p in ["title", "file", "block_size", "ports", "scope", "uuid", "extra"]: copy.set(p, get(p))
	return copy

func local_area() -> Rect2: return Rect2(Vector2.ZERO, block_size)

func refresh() -> void:
	super()
	$Reference.hide()
	$Value.hide()
	queue_redraw()

func _draw() -> void: paint(self)

## Draws it on a CanvasItem, or for a file on a SheetPlot.
func paint(on: Object) -> void:
	on.draw_rect(Rect2(Vector2.ZERO, block_size), Color(COLOR, 0.03))
	on.draw_rect(Rect2(Vector2.ZERO, block_size), COLOR, false, 1.6, true)
	on.draw_string(Palette.FONT, Vector2(0, -4), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color("006464"))
	on.draw_string(Palette.FONT, Vector2(0, block_size.y + 11), file, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color("725600"))

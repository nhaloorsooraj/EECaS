@tool
class_name SheetLabel
extends PartNode
## A label as KiCad has them. Local and hierarchical ones count on their own sheet only, global ones everywhere. A
## hierarchical label is also joined to the pin of the same name on the sheet symbol above.

const KINDS := ["Local", "Global", "Hierarchical"]
const COLORS := { "Local": Color("0f0f0f"), "Global": Color("840000"), "Hierarchical": Color("725600") }

@export var net := "NET"
@export_enum("Local", "Global", "Hierarchical") var kind := "Local"
@export_enum("input", "output", "bidirectional", "tri_state", "passive") var shape := "passive"
## The sheet it is on, such as /Power/.
@export_storage var scope := "/"

func net_name() -> String: return plain(net) if kind == "Global" else scope + plain(net)
## KiCad writes a slash in two ways.
static func plain(text: String) -> String: return text.replace("{slash}", "/")
func is_drawn_only() -> bool: return true
## The name of a bus stands for many nets, see Sheet._name_joints().
func pin_net(_pin: Pin) -> String: return "" if Bus.is_bus(net) else net_name()
func value_text() -> String: return net

func make_twin() -> PartNode:
	var copy: SheetLabel = load(component()).instantiate()
	for p in ["net", "kind", "shape", "scope"]: copy.set(p, get(p))
	return copy

func refresh() -> void:
	super()
	$Reference.hide()
	$Value.hide()
	queue_redraw()

func _width() -> float: return Palette.FONT.get_string_size(KicadPart.readable(net), HORIZONTAL_ALIGNMENT_LEFT, -1, 10).x + (0.0 if kind == "Local" else 14.0)
func local_area() -> Rect2: return Rect2(0, -13, _width(), 13) if kind == "Local" else Rect2(0, -7, _width(), 14)

func _layout() -> void: 
	_last_orientation = orientation()
	queue_redraw()

## The text stays readable: it runs to the right or up.
func _draw() -> void: paint(self)

## Draws it on a CanvasItem, or for a file on a SheetPlot.
func paint(on: Object) -> void:
	var out := orientation().basis_xform(Vector2.RIGHT)
	var turn := -PI / 2 if absf(out.y) > 0.5 else 0.0
	var dir := signf(out.rotated(-turn).x)
	on.draw_set_transform_matrix(orientation().affine_inverse() * Transform2D(turn, Vector2.ZERO))
	var width := _width()
	var color: Color = COLORS[kind]
	var left := 0.0 if dir > 0 else -width
	if kind != "Local":
		var tip := shape in ["output", "bidirectional", "tri_state"]
		var tail := shape in ["input", "bidirectional", "tri_state"]
		var line := PackedVector2Array([Vector2(0, 0), Vector2(6, -7), Vector2(width - 6, -7), Vector2(width, 0), Vector2(width - 6, 7), Vector2(6, 7), Vector2(0, 0)])
		if not tail: line = PackedVector2Array([Vector2(0, -7)]) + line.slice(2, 5) + PackedVector2Array([Vector2(0, 7), Vector2(0, -7)])
		if not tip: line = PackedVector2Array(Array(line).map(func(p): return Vector2(width, signf(p.y) * 7) if p.x > width - 7 and p.y != 0 else p))
		on.draw_polyline(Transform2D(0, Vector2(dir, 1), 0, Vector2.ZERO) * line, color, 1.2, true)
		left += 7
	on.draw_string(Palette.FONT, Vector2(left, -3.0 if kind == "Local" else 3.6), KicadPart.readable(net), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, color)

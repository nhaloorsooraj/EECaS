extends Control
## The panel as it will come from the factory, small.

@export var board_color := Color("2e7d4f")
@export var edge_color := Color("ffffff")
@export var mark_color := Color("e0b040")

var panel: BoardPanel:
	set(v):
		panel = v
		queue_redraw()

func _draw() -> void:
	if not panel or panel.problem: return
	var by := minf(size.x / panel.size.x, size.y / panel.size.y) * 0.98
	var move := Transform2D(0, Vector2.ONE * by, 0, (size - panel.size * by) / 2)
	draw_colored_polygon(move * PcbBoard.corners(Rect2(Vector2.ZERO, panel.size)), board_color)
	for s in panel.slots:
		if Geometry2D.triangulate_polygon(s): draw_colored_polygon(move * s, edge_color)
		draw_polyline(move * PcbBoard.closed(s), edge_color, 1)
	for h in panel.holes: draw_circle(move * h, maxf(0.7, BoardPanel.HOLE / 2 * by), edge_color)
	for m in panel.marks: draw_circle(move * m, maxf(1.5, BoardPanel.MARK * by), mark_color)

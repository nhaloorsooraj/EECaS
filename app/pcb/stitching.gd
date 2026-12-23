class_name Stitching
## Vias in a grid that join the copper areas of one net on several layers.

const AWAY := 0.25           ## mm between such a via and other holes and pads

## The vias that fit into an area, `step` mm apart. Each lies in filled copper of the net on two layers or more.
static func vias(board: PcbBoard, zone: Dictionary, step: float) -> Array:
	var net := board.zone_net(zone)
	var outside := PcbBoard.points(zone.pts)
	var area := PcbBoard.box({ "pts": outside, "r": 0.0 })
	var copper := board.fills.filter(func(f): return f.net == net)
	var boxes := copper.map(func(f): return PcbBoard.box({ "pts": f.pts, "r": 0.0 }))
	var out := []
	var first := (area.position / step).ceil() * step
	for y in range(ceili((area.end.y - first.y) / step)):
		for x in range(ceili((area.end.x - first.x) / step)):
			var via := board.new_via(first + Vector2(x, y) * step, net)
			var at := PcbBoard.vec(via.at)
			if not Geometry2D.is_point_in_polygon(at, outside) or not _is_free(board, via, net): continue
			var on := {}
			for k in copper.size(): if boxes[k].has_point(at) and _is_within(copper[k].pts, at, via.size / 2): on[copper[k].layer & board.via_layers(via)] = true
			on.erase(0)
			if on.size() < 2: continue
			via.net = board.file_name(net)
			out.append(via)
	return out

static func _is_free(board: PcbBoard, via: Dictionary, net: String) -> bool:
	var shape := { "pts": PackedVector2Array([PcbBoard.vec(via.at)]), "r": via.size / 2 }
	if board.in_the_way(shape, board.via_layers(via), net): return false
	for z in board.zones: if z.get("keepout", {}).get("vias") and z.layer & board.via_layers(via) and Geometry2D.is_point_in_polygon(shape.pts[0], PcbBoard.points(z.pts)): return false
	return board.near(PcbBoard.box(shape).grow(AWAY)).all(func(i): return i.kind == "track" or PcbBoard.gap(shape, i.shape) > AWAY)

static func _is_within(pts: PackedVector2Array, at: Vector2, r: float) -> bool:
	if not Geometry2D.is_point_in_polygon(at, pts): return false
	for k in pts.size(): if Geometry2D.get_closest_point_to_segment(at, pts[k], pts[(k + 1) % pts.size()]).distance_to(at) < r: return false
	return true

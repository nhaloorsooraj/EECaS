class_name NetClasses
## Groups of nets with their own widths and colors. Sheet.net_settings is that part of KiCad's project file, unchanged,
## so what the workbench does not know is written back.

const DEFAULT := "Default"
const NEW := { "name": DEFAULT, "clearance": 0.2, "track_width": 0.25, "via_diameter": 0.6, "via_drill": 0.3, "microvia_diameter": 0.3, "microvia_drill": 0.1, "diff_pair_width": 0.2, "diff_pair_gap": 0.25,
	"diff_pair_via_gap": 0.25, "wire_width": 6, "bus_width": 12, "line_style": 0, "schematic_color": "rgba(0, 0, 0, 0.000)", "pcb_color": "rgba(0, 0, 0, 0.000)", "priority": 2147483647 }

static func classes(sheet: Sheet) -> Array: return sheet.net_settings.get("classes", [NEW])
static func patterns(sheet: Sheet) -> Array:
	var found = sheet.net_settings.get("netclass_patterns")
	return found if found is Array else []

static func find(sheet: Sheet, name: String) -> Dictionary:
	for c in classes(sheet): if c.name == name: return c
	return {}

## Number of a net -> name of its class, without those of the default class. A label on the net wins over a pattern.
static func of(sheet: Sheet) -> Dictionary:
	var out := {}
	if sheet.dirty: sheet.trace_nets()
	var known := {}
	for c in classes(sheet): known[c.name] = int(c.get("priority", 0))
	var put := func(net: int, name: String) -> void:
		if name != DEFAULT and known.has(name) and (not out.has(net) or known[name] < known[out[net]]): out[net] = name
	for note: Note in sheet.notes():
		var name := note.net_class()
		if name == "": continue
		for w: Wire in sheet.wires(): if w.segment_at(note.position) >= 0: put.call(w.net, name)
		for p in sheet.pins(): if p.sheet_position().distance_to(note.position) < Sheet.SNAP: put.call(p.net, name)
	var titles := {}
	for p in sheet.pins(): titles[p.net] = true
	for net in titles:
		if out.has(net): continue
		var title := sheet.net_title(net)
		var name := by_title(sheet, title) if title != "not connected" else DEFAULT
		if name != DEFAULT: out[net] = name
	return out

## The class that the settings give to a net with this name.
static func by_title(sheet: Sheet, title: String) -> String:
	var names := []
	var set_by = sheet.net_settings.get("netclass_assignments")
	if set_by is Dictionary and set_by.has(title): names.append_array(set_by[title])
	for p in patterns(sheet): if fits(title, p.pattern): names.append(p.netclass)
	var best := {}
	for c in classes(sheet): if c.name in names and c.name != DEFAULT and (best.is_empty() or c.get("priority", 0) < best.get("priority", 0)): best = c
	return best.get("name", DEFAULT)

## KiCad takes * and ? as wildcards, or else a regular expression.
static func fits(title: String, pattern: String) -> bool:
	if title.match(pattern): return true
	if not RegEx.create_from_string("[\\[\\](){}|+^$\\\\]").search(pattern): return false
	var expression := RegEx.new()
	var ok := expression.compile("^(?:%s)$" % pattern, false) == OK
	return ok and expression.search(title) != null

## Transparent if the class has none.
static func color(of_class: Dictionary, key := "schematic_color") -> Color:
	var n := RegEx.create_from_string("[\\d.]+").search_all(str(of_class.get(key, ""))).map(func(m): return m.get_string().to_float())
	return Color(n[0] / 255, n[1] / 255, n[2] / 255, n[3] if n.size() > 3 else 1.0) if n.size() > 2 else Color.TRANSPARENT

static func color_text(c: Color) -> String: return "rgba(%d, %d, %d, %.3f)" % [c.r8, c.g8, c.b8, c.a]

# ---- KiCad's project file ----
static func load_from(sheet: Sheet, path: String) -> void:
	var project = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	if not project is Dictionary: project = {}
	if project.get("net_settings") is Dictionary: sheet.net_settings = _whole(project.net_settings)
	if project.get("text_variables") is Dictionary: sheet.variables = project.text_variables
	sheet.frame = FrameDesign.of_project(project, path.get_base_dir(), sheet.info(0).get("extra", PackedStringArray()))

## The limits of the board in KiCad's words -> PcbBoard.rules.
const LIMITS := { "min_track_width": "min_track", "min_via_annular_width": "min_ring", "min_through_hole_diameter": "min_drill", "min_copper_edge_clearance": "edge", "min_clearance": "min_clearance", "min_microvia_diameter": "min_uvia", "min_microvia_drill": "min_uvia_drill" }
static func board_limits(path: String) -> Dictionary:
	var project = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	var found = project.get("board", {}).get("design_settings", {}).get("rules", {}) if project is Dictionary else {}
	var out := {}
	for key in LIMITS: if found.has(key): out[LIMITS[key]] = float(found[key])
	return out

## Changes only the net classes, the limits and the frame of a project that is there. Returns what went wrong, or "".
static func save_to(sheet: Sheet, path: String, rules := {}) -> String:
	if sheet.net_settings.is_empty() and rules.is_empty() and sheet.frame == FrameDesign.SIMPLE: return ""
	var project := {}
	if FileAccess.file_exists(path):
		var found = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not found is Dictionary: return "%s cannot be read, so the net classes were not saved" % path.get_file()
		project = _whole(found)
	else: project = { "meta": { "filename": path.get_file(), "version": 3 } }
	var before := JSON.stringify(project)
	if rules:
		var limits: Dictionary = project.get_or_add("board", {}).get_or_add("design_settings", {}).get_or_add("rules", {})
		for key in LIMITS: if not is_equal_approx(limits.get(key, PcbBoard.RULES[LIMITS[key]]), rules[LIMITS[key]]) or before.length() < 100: limits[key] = rules[LIMITS[key]]
	if sheet.net_settings: project.net_settings = { "meta": { "version": 4 }, "net_colors": null, "netclass_assignments": null, "netclass_patterns": [] }.merged(sheet.net_settings, true)
	var trouble := FrameDesign.to_project(sheet, project, path.get_basename())
	if trouble or JSON.stringify(project) == before: return trouble
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify(project, "  ", false) + "\n"): return "%s cannot be written" % path.get_file()
	file.close()
	var failed := DirAccess.rename_absolute(path + ".new", path)
	return "%s: %s" % [path.get_file(), error_string(failed)] if failed else ""

## JSON has only one kind of number, but KiCad wants whole ones without a point.
static func _whole(value: Variant) -> Variant:
	if value is float and value == floorf(value) and absf(value) < 1e15: return int(value)
	if value is Array: return value.map(_whole)
	if value is Dictionary:
		var out := {}
		for k in value: out[k] = _whole(value[k])
		return out
	return value

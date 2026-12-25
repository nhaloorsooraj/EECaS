extends EecasPlugin
## Both programs share a folder: EECaS puts board.step there, and the workbench in FreeCAD puts outline.json there.

const NAME := "EECaS"
const MOST_POINTS := 100000

var exchange := OS.get_user_data_dir().path_join("freecad")
var place := _place()        ## where FreeCAD keeps what belongs to the user

func commands() -> Dictionary: return { "Send Board To FreeCAD": send_board, "Take Outline From FreeCAD": take_outline, "Put Workbench Into FreeCAD": install }

func send_board() -> void:
	if board().outline.size() < 3: return say("Draw the board outline first")
	DirAccess.make_dir_recursive_absolute(exchange)
	var bytes := StepFile.bytes(board(), "board", app.pcb.get_node("%FactoryDialog").models)
	var to := exchange.path_join("board.step")
	var file := FileAccess.open(to + ".new", FileAccess.WRITE)
	if bytes.is_empty() or not file or not file.store_buffer(bytes): return say("The model of the board could not be written")
	file.close()
	DirAccess.rename_absolute(to + ".new", to)      # FreeCAD never sees half a file
	say("Sent. In FreeCAD choose the workbench EECaS, Get board")

func take_outline() -> void:
	var path := exchange.path_join("outline.json")
	if not FileAccess.file_exists(path): return say("There is nothing from FreeCAD. Select a sketch there, then Send outline")
	var rings := _read(FileAccess.get_file_as_string(path))
	if rings.is_empty(): return say("The outline from FreeCAD cannot be read")
	board().outline = rings[0]
	board().cutouts = rings.slice(1)
	board_changed()
	app.pcb_tab()
	say("The board has the outline from FreeCAD, with %d cutouts" % (rings.size() - 1))

## [outline, cutout, ...] in the coordinates of the board, or [] if something is wrong.
func _read(text: String) -> Array:
	var json := JSON.new()
	var data: Variant = json.data if json.parse(text) == OK else null
	if not data is Dictionary or not data.get("rings") is Array: return []
	var origin := PcbBoard.vec(board().rules.origin)
	var out := []
	var count := 0
	for ring in data.rings:
		if not ring is Array or ring.size() < 3: return []
		count += ring.size()
		if count > MOST_POINTS: return []
		var pts := PackedVector2Array()
		for p in ring:
			if not p is Array or p.size() != 2 or not p.all(func(v): return v is float and absf(v) < 1e5): return []
			pts.append(origin + Vector2(p[0], -p[1]))      # y goes up in FreeCAD
		if PcbBoard.area_of(pts) < 0.01: return []
		out.append(pts)
	return out

static func _place() -> String:
	match OS.get_name():
		"Windows": return OS.get_environment("APPDATA").path_join("FreeCAD")
		"macOS": return OS.get_environment("HOME").path_join("Library/Application Support/FreeCAD")
	return (OS.get_environment("XDG_DATA_HOME") if OS.get_environment("XDG_DATA_HOME") else OS.get_environment("HOME").path_join(".local/share")).path_join("FreeCAD")

## Newer versions have a folder each, such as v26-3. Older ones share Mod.
func install() -> void:
	if not DirAccess.dir_exists_absolute(place): return say("The folder of FreeCAD was not found. Start FreeCAD once, then try again")
	var all := [place] + Array(DirAccess.get_directories_at(place)).filter(func(d): return d.length() > 1 and d[0] == "v" and d[1].is_valid_int()).map(func(d): return place.path_join(d))
	for one: String in all:
		var to := one.path_join("Mod").path_join(NAME)
		if not copy_folder(folder.path_join("addon"), to): return say("Could not write to " + to)
		FileAccess.open(to.path_join("eecas.json"), FileAccess.WRITE).store_string(JSON.stringify({ "exchange": exchange }))
	say("FreeCAD has the workbench EECaS after its next start")

class_name Barcode
## Barcodes as drawings of a board: { layer, shape: "barcode", p: [middle], box: [width, height], text, code, level, angle, shown, letters, knockout }.
## The Zint library in bin/barcode makes the squares, as in KiCad.

const CODES := { "qr": "QR code", "microqr": "Micro QR code", "datamatrix": "Data Matrix", "code39": "Code 39", "code128": "Code 128" }
const LEVELS := { "L": "Low", "M": "Medium", "Q": "High", "H": "Highest" }
const BELOW := 1.0           ## mm between the code and its text, as in KiCad

static var _made := {}       # what was encoded -> [rows of "0101", problem]

static func make(layer: String, at: Vector2, text: String) -> Dictionary:
	return { "layer": layer, "shape": "barcode", "p": [PcbBoard.arr(at)], "box": [10.0, 10.0], "text": text, "code": "qr", "level": "L", "angle": 0.0, "shown": false, "letters": 1.5, "knockout": false }

static func program() -> String: return Install.program("barcode")

static func _encoded(d: Dictionary) -> Array:
	var key := "%s %s %s" % [d.code, d.level, d.text]
	if not _made.has(key):
		var path := OS.get_cache_dir().path_join("eecas_barcode_%d.txt" % OS.get_process_id())
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(d.text)
		file.close()
		var said := []
		if OS.execute(program(), [d.code, d.level, path], said) < 0: return [[], "bin/barcode is missing"]
		DirAccess.remove_absolute(path)
		var lines: PackedStringArray = said[0].replace("\r", "").strip_edges().split("\n")
		_made[key] = [Array(lines.slice(1)), ""] if lines[0].begins_with("ok") else [[], lines[0].trim_prefix("error ")]
	return _made[key]

## Why it cannot be drawn, or "".
static func problem(d: Dictionary) -> String: return _encoded(d)[1]

## From the drawing to the board.
static func place(d: Dictionary) -> Transform2D:
	return Transform2D(deg_to_rad(-d.angle), PcbBoard.vec(d.p[0])) * (Transform2D.FLIP_X if d.layer.begins_with("B.") else Transform2D.IDENTITY)

## The dark areas around (0, 0). With "knockout" the light ones, and a margin.
static func areas(d: Dictionary) -> Array:
	var rows: Array = _encoded(d)[0]
	if rows.is_empty(): return []
	var size := PcbBoard.vec(d.box)
	var one := size / Vector2(rows[0].length(), rows.size())
	var out := []
	if d.knockout:
		var edge := ceilf(minf(size.x, size.y)) / 10      # a tenth of the smaller side, in steps of 0.1 mm
		var all := Rect2(-size / 2, size).grow(edge)
		out = [Rect2(all.position, Vector2(all.size.x, edge)), Rect2(all.position.x, size.y / 2, all.size.x, edge), Rect2(all.position.x, -size.y / 2, edge, size.y), Rect2(size.x / 2, -size.y / 2, edge, size.y)]
	var dark := "0" if d.knockout else "1"
	var open := {}      # areas that may go on in the next row: [first, last column] -> area
	for y in rows.size():
		var next := {}
		var x := 0
		while x < rows[y].length():
			var from := x
			while x < rows[y].length() and rows[y][x] == dark: x += 1
			if x > from:
				var part := Rect2(-size / 2 + Vector2(from, y) * one, Vector2(x - from, 1) * one)
				var key := Vector2i(from, x)
				next[key] = open[key].merge(part) if open.has(key) else part
				open.erase(key)
			x += 1
		out.append_array(open.values())
		open = next
	return out + open.values()

static func words(d: Dictionary) -> Dictionary:
	return { "layer": d.layer, "shape": "text", "text": d.text, "p": [[0.0, d.box[1] / 2 + BELOW]], "size": [d.letters, d.letters], "pen": d.letters * 0.15, "angle": 0.0, "align": [0, -1], "mirror": false }

# ---- KiCad's files ----
static func read(item: Array, id: String) -> Dictionary:
	var d := make(Sexpr.value(item, "layer"), Sexpr.point(item, "at"), Sexpr.value(item, "text"))
	var at := Sexpr.child(item, "at")
	d.merge({ "id": id, "box": PcbBoard.arr(Sexpr.point(item, "size")), "angle": str(at[3]).to_float() if at.size() > 3 else 0.0, "code": Sexpr.value(item, "type", "qr"), "level": Sexpr.value(item, "ecc_level", "L"),
		"shown": Sexpr.value(item, "hide", "no") != "yes", "letters": Sexpr.value(item, "text_height", "1.5").to_float(), "knockout": Sexpr.value(item, "knockout", "no") == "yes" }, true)
	return d

static func put(item: Array, d: Dictionary) -> void:
	for pair in [["at", d.p[0] + [d.angle]], ["layer", [d.layer]], ["size", d.box], ["text", [d.text]], ["text_height", [d.letters]], ["type", [StringName(d.code)]],
		["ecc_level", [StringName(d.level)] if "qr" in d.code else []], ["hide", [&"no" if d.shown else &"yes"]], ["knockout", [&"yes" if d.knockout else &"no"]]]:
		if pair[1]: KicadBoardWriter.put(item, pair[0], pair[1])
		else: KicadBoardWriter.drop(item, pair[0])

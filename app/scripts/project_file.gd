class_name ProjectFile
## A project is one .prj file: a zip with the playground (.ply), the schematic (.sch), the board (.pcb), the firmware of each Pico
## and the parts you made yourself. The drawings are Godot scenes, the board is JSON.

const EMPTY := preload("res://schematic/empty_sheet.tscn")

# === CONTROL KNOBS ===
const MOST_UNPACKED := 512 << 20      ## bytes: a small file of a stranger can unpack to more than the memory holds

var playground: Sheet        ## null if the file does not have it
var schematic: Sheet
var pcb := ""                ## the board as text
var board: PcbBoard          ## and as it is
var limits := {}             ## and what the project file of KiCad says about it: some of PcbBoard.rules
var own_rules := ""
var board_problem := ""
var folder := ""             ## where the firmware files are
var problem := ""
var messages := PackedStringArray()      ## what is not as it was in the file

## Reads .prj, and also a single .ply, .sch or .tscn.
static func open(path: String) -> ProjectFile:
	var p := read(path)
	p.draw()
	return p

## Reads the files. This may be done in a thread, but not draw().
static func read(path: String) -> ProjectFile:
	var p := ProjectFile.new()
	p._open(path)
	if p._reader: p._reader.wait_to_finish()
	return p

## Makes the drawings. `breathe` is called now and then, see CircuitSync.
func draw(breathe := Callable()) -> void:
	if problem: return
	if _drawing:
		if breathe: await _drawing.draw(breathe)
		else: _drawing.draw()
		schematic = _drawing.sheet
		messages = _drawing.messages
	elif _board_only: schematic = empty_sheet(true)
	if schematic: NetClasses.load_from(schematic, _settings)
	if _play: playground = _sheet_of(_play)
	if _paper: schematic = _sheet_of(_paper)
	if not playground and not schematic: problem = "%s is not a circuit" % _title
	if schematic: schematic.schematic = true

var _drawing: KicadSchematic
var _board_only := false
var _settings := ""          # KiCad's project file
var _play: PackedScene
var _paper: PackedScene
var _title := ""

## A board alone.
static func of_board(text: String) -> ProjectFile:
	var p := ProjectFile.new()
	p.pcb = text
	p._read_board()
	return p

## About how much there is to read, in bytes.
static func weight(path: String) -> int:
	if not path.get_extension() in ["kicad_sch", "kicad_pro", "kicad_pcb"]: return _size(path) * (5 if path.get_extension() == "prj" else 1)      # a .prj is packed
	var sum := _size(path.get_basename() + ".kicad_pcb")
	for file in DirAccess.get_files_at(path.get_base_dir()): if file.get_extension() == "kicad_sch": sum += _size(path.get_base_dir().path_join(file))
	return sum

static func _size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_length() if file else 0

var _reader: Thread
## The board is read next to the schematic.
func _start_board() -> void:
	_reader = Thread.new()
	_reader.start(_read_board)

func _read_board() -> void:
	board = PcbBoard.new()
	if KicadBoard.is_board(pcb):
		var file := KicadBoard.read(pcb)
		if file.problem: board_problem = file.problem
		else: board = file.board
		if file.messages: board_problem = ", ".join(file.messages)
	elif pcb and not board.from_text(pcb): board_problem = "The PCB in this file cannot be read"

func _open(path: String) -> void:
	_title = path.get_file()
	folder = ProjectSettings.globalize_path(path).get_base_dir()
	match path.get_extension().to_lower():
		"prj": _open_zip(path)
		"kicad_sch", "kicad_pro", "kicad_pcb":
			_settings = path.get_basename() + ".kicad_pro"
			var board_file := path.get_basename() + ".kicad_pcb"
			if FileAccess.file_exists(board_file):
				pcb = FileAccess.get_file_as_string(board_file)
				_start_board()
				limits = NetClasses.board_limits(path.get_basename() + ".kicad_pro")
			if FileAccess.file_exists(path.get_basename() + ".kicad_dru"): own_rules = FileAccess.get_file_as_string(path.get_basename() + ".kicad_dru")
			if not FileAccess.file_exists(path.get_basename() + ".kicad_sch") and pcb:      # a board alone
				_board_only = true
				return
			_drawing = KicadSchematic.read(path.get_basename() + ".kicad_sch")
			problem = _drawing.problem
		"sch": _paper = _read_sheet(FileAccess.get_file_as_bytes(path))
		_: _play = _load(path) if path.begins_with("res://") else _read_sheet(FileAccess.get_file_as_bytes(path))

## What the files of a zip take when they are unpacked, in bytes, as its list of files says: ZIPReader makes room for that much.
static func unpacked_size(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file: return 0
	var from := maxi(0, file.get_length() - 65557)      # the end has a comment of up to 64 KB
	file.seek(from)
	var tail := file.get_buffer(file.get_length() - from)
	var end := tail.size() - 22
	while end >= 0 and tail.decode_u32(end) != 0x06054b50: end -= 1
	if end < 0: return 0
	if end >= 20 and tail.decode_u32(end - 20) == 0x07064b50: return 1 << 62      # a list for files over 4 GB
	file.seek(maxi(0, from + end - tail.decode_u32(end + 12)))
	var sum := 0
	while true:
		var head := file.get_buffer(46)
		if head.size() < 46 or head.decode_u32(0) != 0x02014b50: return sum
		sum += head.decode_u32(24)
		file.seek(file.get_position() + head.decode_u16(28) + head.decode_u16(30) + head.decode_u16(32))
	return sum

func _open_zip(path: String) -> void:
	if unpacked_size(path) > MOST_UNPACKED:
		problem = "%s unpacks to more than %d MB, and was not opened" % [path.get_file(), MOST_UNPACKED >> 20]
		return
	var zip := ZIPReader.new()
	if zip.open(path):
		problem = "%s is not a project, or cannot be read" % path.get_file()
		return
	folder = _make_folder("user://open/" + path.md5_text())
	var sheets := {}
	for file in zip.get_files():
		var where := file.get_base_dir()
		var bytes := zip.read_file(file)
		if where == "" and file.get_extension() in ["ply", "sch", "pcb"]: sheets[file.get_extension()] = bytes
		elif where == "firmware": _write(folder.path_join(file.get_file()), bytes)
		elif where == "parts" and file.get_extension() == "tscn" and DrawingGuard.problem(bytes) == "":
			# A part that this workbench does not have yet. One's own version of it is left alone.
			var to := PartFile.folder().path_join(file.get_file())
			if not FileAccess.file_exists(to): _write(to, bytes)
	zip.close()
	if sheets.has("pcb"):
		pcb = sheets.pcb.get_string_from_utf8()
		_start_board()
	if sheets.has("ply"): _play = _read_sheet(sheets.ply)
	if sheets.has("sch"): _paper = _read_sheet(sheets.sch)

## Writes the whole project. The old file stays until the new one is complete.
static func save(path: String, play: SchematicCanvas, drawing: SchematicCanvas, pcb_text: String) -> Error:
	var title := path.get_file().get_basename()
	var files := {}
	var parts := {}
	for pico in play.sheet.picos():
		var board: Board = pico.board
		pico.language = board.language
		pico.code = board.code
		pico.breakpoints = {}
		for of in board.breakpoints: if board.breakpoints[of]: pico.breakpoints[of] = board.breakpoints[of].duplicate()
		pico.firmware = board.firmware
		if board.firmware.begins_with(Install.root() + "/"): pico.firmware = board.firmware.trim_prefix(Install.root() + "/")
		elif board.firmware:
			pico.firmware = "%s.%s" % [pico.name, board.firmware.get_extension()]
			files["firmware/" + pico.firmware] = FileAccess.get_file_as_bytes(board.firmware)
	for part: PartNode in play.sheet.parts():
		if part is CustomPart and not part is KicadPart: parts[part.scene_file_path] = true
	files[title + ".ply"] = sheet_bytes(play)
	files[title + ".sch"] = sheet_bytes(drawing)
	files[title + ".pcb"] = pcb_text.to_utf8_buffer()
	for part in parts: files["parts/" + part.get_file()] = FileAccess.get_file_as_bytes(part)
	var zip := ZIPPacker.new()
	var failed := zip.open(path + ".new")
	if failed: return failed
	for file in files:
		if files[file].is_empty(): failed = ERR_FILE_CANT_READ
		for step: Callable in [zip.start_file.bind(file), zip.write_file.bind(files[file]), zip.close_file]:
			if failed == OK: failed = step.call()
	zip.close()
	if failed == OK: failed = DirAccess.rename_absolute(path + ".new", path)
	else: DirAccess.remove_absolute(path + ".new")
	return failed

static func sheet_bytes(canvas: SchematicCanvas) -> PackedByteArray:
	var file := _make_folder("user://open/save").path_join("sheet.tscn")
	return PackedByteArray() if ResourceSaver.save(canvas.pack(), file) else DrawingGuard.for_file(FileAccess.get_file_as_bytes(file))

static func empty_sheet(schematic_sheet: bool) -> Sheet:
	var sheet: Sheet = EMPTY.instantiate()
	sheet.schematic = schematic_sheet
	return sheet

static func load_sheet(path: String) -> Sheet:
	return _sheet_of(_load(path))

static func _load(path: String) -> PackedScene: return ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene

static func _sheet_of(scene: PackedScene) -> Sheet:
	var node := scene.instantiate() if scene else null
	if node and not node is Sheet: node.free()
	return node as Sheet if is_instance_valid(node) else null

func _read_sheet(bytes: PackedByteArray) -> PackedScene:
	if not bytes.slice(0, 200).get_string_from_utf8().strip_edges().begins_with("[gd_scene"): return null
	var strange := DrawingGuard.problem(bytes)
	if strange:
		problem = "This file has something in it that EECaS does not write, and was not opened: " + strange.left(80)
		return null
	# Each drawing has a file name of its own: in a thread, Godot may still read the one before when the next is written.
	var file := _make_folder("user://open/load").path_join("%d-%d.tscn" % [OS.get_process_id(), ResourceUID.create_id()])
	_write(file, DrawingGuard.from_file(bytes))
	var scene := _load(file)
	DirAccess.remove_absolute(file)
	return scene

static func _write(path: String, bytes: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file: file.store_buffer(bytes)

static func _make_folder(path: String) -> String:
	path = ProjectSettings.globalize_path(path)
	DirAccess.make_dir_recursive_absolute(path)
	return path

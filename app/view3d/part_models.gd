class_name PartModels
extends RefCounted
## Finds the 3D models that footprints name and makes meshes of them, with bin/part_model (../engines/models3d). A mesh is kept in the user's
## folder, so that each file is read only once.

signal ready_one(file: String)

const SETTINGS := "user://settings.cfg"
const ENDINGS := ["", ".step", ".stp", ".STEP", ".wrl", ".step.gz", ".stpz", ".wrz"]

var folder := ""             ## of the board, KiCad's ${KIPRJMOD}
var _meshes := {}            # file -> ArrayMesh, null while it is made
var _threads := {}

## The models of a part: those it has in the board's file, else those of its footprint.
static func of(board: PcbBoard, ref: String) -> Array:
	var part: Dictionary = board.parts[ref]
	if part.get("file_footprint", "") == part.footprint: return part.get("models", [])
	var source: String = board.footprint(ref).get("source", "")
	var from := source.find("(model ")
	return named(Sexpr.parse("(x " + source.substr(from))) if from >= 0 else []

## { path, offset, scale, turn, hide } for each model in the list of a footprint. Offsets in mm, turns in degrees, as KiCad has them.
static func named(list: Array) -> Array:
	var out := []
	for item in Sexpr.children(list, "model"):
		var triple := func(key: String, otherwise: float, unit := 1.0) -> Array:
			var xyz := Sexpr.child(Sexpr.child(item, key), "xyz")
			return range(1, 4).map(func(k): return str(xyz[k]).to_float() * unit) if xyz.size() > 3 else [otherwise, otherwise, otherwise]
		# Before KiCad 6 the place was in inches.
		out.append({ "path": str(item[1]), "offset": triple.call("offset", 0.0) if Sexpr.child(item, "offset") else triple.call("at", 0.0, 25.4),
			"scale": triple.call("scale", 1.0), "turn": triple.call("rotate", 0.0), "hide": Sexpr.has_flag(item, "hide") })
	return out

## Where the user keeps KiCad's models. "" if it is not known.
static func library() -> String:
	var file := ConfigFile.new()
	if file.load(SETTINGS) == OK and file.has_section_key("3d", "models"): return file.get_value("3d", "models")
	return ""
static func set_library(path: String) -> void:
	var file := ConfigFile.new()
	file.load(SETTINGS)
	file.set_value("3d", "models", path)
	file.save(SETTINGS)

static func _libraries() -> Array:
	var out := [library(), SymbolLibrary.folder().path_join("3dmodels")]
	for name in ["KICAD10_3DMODEL_DIR", "KICAD9_3DMODEL_DIR", "KICAD8_3DMODEL_DIR", "KICAD7_3DMODEL_DIR", "KICAD6_3DMODEL_DIR", "KISYS3DMOD"]: out.append(OS.get_environment(name))
	for base in ["C:/Program Files/KiCad"]: for version in DirAccess.get_directories_at(base) if DirAccess.dir_exists_absolute(base) else PackedStringArray(): out.append("%s/%s/share/kicad/3dmodels" % [base, version])
	out.append_array(["/usr/share/kicad/3dmodels", "/Applications/KiCad/KiCad.app/Contents/SharedSupport/3dmodels"])
	return out.filter(func(p): return p != "" and DirAccess.dir_exists_absolute(p))

## The file behind a path like ${KICAD9_3DMODEL_DIR}/R.3dshapes/R_0805.step, "" if it is not there. One of another kind with the same name will do.
func find(path: String) -> String:
	path = path.replace("\\", "/")
	var places := []
	var m := RegEx.create_from_string("^\\$[{(]([^})]*)[})]/?").search(path)
	if m:
		var rest := path.substr(m.get_end())
		var value := OS.get_environment(m.get_string(1))
		if value: places.append(value.path_join(rest))
		if m.get_string(1) == "KIPRJMOD": places.append(folder.path_join(rest))
		else: for l in _libraries(): places.append(l.path_join(rest))
		# Projects often bring the models along.
		places.append(folder.path_join(rest))
	elif path.is_absolute_path(): places = [path]
	else:
		places = [folder.path_join(path)]
		for l in _libraries(): places.append(l.path_join(path))
	for p: String in places: for ending in ENDINGS:
		var file: String = p if ending == "" else p.get_basename() + ending
		if FileAccess.file_exists(file): return file.simplify_path()
	return ""

## The mesh of a file, null until `ready_one`. An empty one if the file cannot be read.
func mesh(file: String) -> ArrayMesh:
	if _meshes.has(file): return _meshes[file]
	_meshes[file] = null
	var thread := Thread.new()
	_threads[file] = thread
	thread.start(_make.bind(file))
	return null

func _make(file: String) -> void:
	var out := read(convert_file(file))
	_done.call_deferred(file, out)

func _done(file: String, made: ArrayMesh) -> void:
	_threads[file].wait_to_finish()
	_threads.erase(file)
	_meshes[file] = made
	ready_one.emit(file)

func busy() -> int: return _threads.size()
func stop() -> void:
	for t in _threads.values(): t.wait_to_finish()
	_threads.clear()

static func program() -> String: return Install.program("part_model")

## A file as part_model takes it: packed ones are unpacked.
static func plain(file: String) -> String:
	if not file.get_extension().to_lower() in ["stpz", "gz", "wrz"]: return file
	var to := ProjectSettings.globalize_path("user://models/%s.%s" % [file.md5_text(), "wrl" if file.ends_with("wrz") else "step"])
	var bytes := FileAccess.get_file_as_bytes(file).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	FileAccess.open(to, FileAccess.WRITE).store_buffer(bytes)
	return to

## The .msh of a model, "" if it cannot be made.
static func convert_file(file: String) -> String:
	DirAccess.make_dir_recursive_absolute("user://models")
	var program_time := FileAccess.get_modified_time(program())
	var to := ProjectSettings.globalize_path("user://models/%s.msh" % ("%s %d %d" % [file, FileAccess.get_modified_time(file), program_time]).md5_text())
	if FileAccess.file_exists(to): return to
	return to if OS.execute(program(), ["mesh", plain(file), to]) == 0 else ""

## Colours are of the light that comes back, as KiCad shows them. The model has X to the right, Y to the back and Z up.
static func read(path: String) -> ArrayMesh:
	var out := ArrayMesh.new()
	var bytes := FileAccess.get_file_as_bytes(path) if path else PackedByteArray()
	if bytes.size() < 8 or bytes.slice(0, 4).get_string_from_ascii() != "MSH1": return out
	var at := 8
	for g in bytes.decode_s32(4):
		var color := Color(bytes.decode_float(at), bytes.decode_float(at + 4), bytes.decode_float(at + 8), bytes.decode_float(at + 12))
		var size := bytes.decode_s32(at + 16) * 12
		at += 20
		var points := bytes.slice(at, at + size).to_vector3_array()
		var normals := bytes.slice(at + size, at + size * 2).to_vector3_array()
		at += size * 2
		if points.is_empty(): continue
		# Godot sees a triangle from the side where its corners go clockwise.
		points.reverse()
		normals.reverse()
		var data := []
		data.resize(Mesh.ARRAY_MAX)
		data[Mesh.ARRAY_VERTEX] = points
		data[Mesh.ARRAY_NORMAL] = normals
		if out.get_surface_count() >= 250: break      # Godot has 256 at most
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data)
		var bright := absf(color.r - color.g) + absf(color.g - color.b) < 0.06 and color.r > 0.6
		out.surface_set_material(out.get_surface_count() - 1, BoardMesh.solid_material(color, 0.45 if bright else 0.6, 0.35 if bright else 0.0))
	return out

# ---- Where things are ----
## From a footprint (x to the right, y up out of the board, z down the board) to the board.
static func place(board: PcbBoard, ref: String) -> Transform3D:
	var t := board.place(ref)
	var up := 1.0 if t.determinant() > 0 else -1.0
	return Transform3D(Vector3(t.x.x, 0, t.x.y), Vector3(0, up, 0), Vector3(t.y.x, 0, t.y.y), Vector3(t.origin.x, board.rules.thickness if up > 0 else 0.0, t.origin.y))

## From a model, with Z up, to its footprint.
static func in_footprint(m: Dictionary) -> Transform3D:
	var turn := Basis(Vector3.BACK, deg_to_rad(-m.turn[2])) * Basis(Vector3.UP, deg_to_rad(-m.turn[1])) * Basis(Vector3.RIGHT, deg_to_rad(-m.turn[0]))
	var offset := Vector3(m.offset[0], m.offset[1], m.offset[2])
	return Transform3D(Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, Vector3.ZERO) * Transform3D(turn, offset) * Transform3D(Basis.from_scale(Vector3(m.scale[0], m.scale[1], m.scale[2])), Vector3.ZERO)

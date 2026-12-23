class_name KicadImport
extends RefCounted
## Copies libraries into the workbench, with all that is in a folder: also KiCad's own ones, with a file for each symbol
## (.kicad_symdir) and thousands of footprints. Runs in a thread.

const GROUP := "KiCad"            ## the folder that a large collection gets
const MODELS := "models.json"     ## in that folder: which models its parts get, see ModelMaker.states()

var done := 0
var all := 1
var symbols := 0                  ## libraries that came
var footprints := 0
var problems := PackedStringArray()
var stopped := false
var _lock := Mutex.new()          # the counts come from several threads

## What there is to read: [kind, path, where it goes].
static func work_in(folder: String) -> Array:
	var out := []
	var places := [folder]
	for sub in ["symbols", "footprints", "share/kicad/symbols", "share/kicad/footprints"]: if DirAccess.dir_exists_absolute(folder.path_join(sub)): places.append(folder.path_join(sub))
	for place: String in places:
		var pretty := Array(DirAccess.get_directories_at(place)).filter(func(d): return d.ends_with(".pretty"))
		var files := Array(DirAccess.get_files_at(place)).filter(func(f): return f.get_extension().to_lower() in SymbolLibrary.FILES)
		var folders := Array(DirAccess.get_directories_at(place)).filter(func(d): return d.ends_with(".kicad_symdir"))
		var many: bool = files.size() + folders.size() > 20 or pretty.size() > 20
		var symbols_to := SymbolLibrary.folder().path_join(GROUP) if many else SymbolLibrary.folder()
		var footprints_to := Footprints.folder().path_join(GROUP) if many else Footprints.folder()
		for f in files: out.append(["file", place.path_join(f), symbols_to.path_join(f)])
		for d: String in folders: out.append(["joined", place.path_join(d), symbols_to.path_join(d.get_basename() + ".kicad_sym")])
		for d: String in pretty:
			var to := footprints_to.path_join(d) if many else footprints_to
			out.append(["footprints", place.path_join(d), to])
		for f in DirAccess.get_files_at(place):
			if f.get_extension() == "kicad_mod": out.append(["file", place.path_join(f), Footprints.folder().path_join(f)])
			elif f.get_extension() == "sp" or many and f.begins_with("LICENSE"): out.append(["file", place.path_join(f), (SymbolLibrary.folder().path_join("spice") if f.ends_with("sp") else symbols_to).path_join(f)])
	return out

func run(work: Array) -> void:
	var large := work.filter(func(j): return j[0] != "footprints" and j[2].get_base_dir().get_file() == GROUP and j[2].get_extension().to_lower() in SymbolLibrary.FILES).map(func(j): return j[2])
	all = work.size() + large.size()
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(func(i): _one(work[i]), work.size()))
	if large and not stopped: _find_models(large)

## Looking at a part takes a few ms, so for thousands it is done once.
func _find_models(paths: Array) -> void:
	var lock := Mutex.new()
	var found := { "version": ModelMaker.VERSION }
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(func(i):
		if stopped or not FileAccess.file_exists(paths[i]): return
		var states := ModelMaker.states(SymbolLibrary.open(paths[i]))
		lock.lock()
		found[paths[i].get_file()] = states
		done += 1
		lock.unlock(), paths.size()))
	if stopped: return
	var file := FileAccess.open(SymbolLibrary.folder().path_join(GROUP).path_join(MODELS), FileAccess.WRITE)
	if file: file.store_string(JSON.stringify(found))
	else: problems.append("The list of models could not be written")

func _one(job: Array) -> void:
	if stopped: return
	var problem := ""
	DirAccess.make_dir_recursive_absolute(job[2] if job[0] == "footprints" else job[2].get_base_dir())
	match job[0]:
		"file":
			problem = copy(job[1], job[2])
			if problem == "" and job[1].get_extension().to_lower() in SymbolLibrary.FILES: _count(1, 0)
		"joined":
			var file := FileAccess.open(job[2], FileAccess.WRITE)
			if file and file.store_string(joined(job[1])): _count(1, 0)
			else: problem = "it could not be written"
		"footprints":
			var came := 0
			for f in DirAccess.get_files_at(job[1]): if f.get_extension() == "kicad_mod":
				if DirAccess.copy_absolute(job[1].path_join(f), job[2].path_join(f)) == OK: came += 1
				else: problem = f + " could not be copied"
			_count(0, came)
	if problem: problems.append.call_deferred("%s: %s" % [job[1].get_file(), problem])
	done += 1

func _count(more_symbols: int, more_footprints: int) -> void:
	_lock.lock()
	symbols += more_symbols
	footprints += more_footprints
	_lock.unlock()

## The files of a .kicad_symdir as one library. Without the indents it is half as large.
static func joined(folder: String) -> String:
	var bodies := {}
	var parents := {}
	for f in DirAccess.get_files_at(folder):
		if f.get_extension() != "kicad_sym": continue
		var text := FileAccess.get_file_as_string(folder.path_join(f)).replace("\r", "")
		var from := text.find("\n\t(symbol ")
		if from < 0: continue
		var title := text.substr(from + 11, text.find("\"", from + 11) - from - 11)
		bodies[title] = text.substr(from + 2, text.rfind(")") - from - 2).strip_edges().replace("\t", "").replace("\n", " ")
		var up := text.find("(extends \"")
		parents[title] = text.substr(up + 10, text.find("\"", up + 10) - up - 10) if up > 0 else ""
	# KiCad wants a symbol before those that are made from it.
	var out := PackedStringArray(["(kicad_symbol_lib (version 20251024) (generator \"kicad_symbol_editor\")"])
	for own in [true, false]: for title in bodies: if (parents[title] == "") == own: out.append("\t" + bodies[title])
	return "\n".join(out) + "\n)\n"

static func copy(path: String, to: String) -> String:
	if to == path.replace("\\", "/"): return ""
	if FileAccess.file_exists(to): OS.move_to_trash(ProjectSettings.globalize_path(to))      # an older version
	var failed := DirAccess.copy_absolute(path, to)
	return error_string(failed) if failed else ""

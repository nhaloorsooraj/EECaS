extends EecasPlugin
## Works on the files of a KiCad project, which EECaS and KiCad both read and write.

const NAME := "eecas"

var places: Array = _places()      ## where KiCad may have its folders, one for each version

func commands() -> Dictionary: return { "Open Project In KiCad": open_in_kicad, "Read Changes From KiCad": read_changes, "Put Button Into KiCad": install }

func _is_kicad() -> bool:
	if project_path().get_extension().begins_with("kicad"): return true
	say("This is no KiCad project yet. Choose File, Save Project As, and a name that ends with .kicad_pro")
	return false

func open_in_kicad() -> void:
	if not _is_kicad(): return
	app.save_project()
	if app.unsaved: return      # it said why
	if OS.shell_open(project_path().get_basename() + ".kicad_pro"): say("KiCad could not be started")

func read_changes() -> void: if _is_kicad(): app._open_file(project_path())

static func _places() -> Array:
	var documents := OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	if OS.get_name() == "Linux":
		var data := OS.get_environment("XDG_DATA_HOME") if OS.get_environment("XDG_DATA_HOME") else OS.get_environment("HOME").path_join(".local/share")
		return [data.path_join("kicad"), data.path_join("KiCad")]
	return [documents.path_join("KiCad")]

func install() -> void:
	var done := []
	for place: String in places:
		if not DirAccess.dir_exists_absolute(place): continue
		for version in DirAccess.get_directories_at(place):
			if version.to_float() < 9: continue
			var to := place.path_join(version).path_join("plugins").path_join(NAME)
			if not copy_folder(folder.path_join("addon"), to): return say("Could not write to " + to)
			FileAccess.open(to.path_join("eecas.json"), FileAccess.WRITE).store_string(JSON.stringify({ "program": program() }))
			done.append(version)
	if done: say("KiCad %s has the button after its next start, see 16.5 of the manual" % ", ".join(done))
	else: say("No folder of KiCad 9 or newer was found. Start KiCad once, then try again")

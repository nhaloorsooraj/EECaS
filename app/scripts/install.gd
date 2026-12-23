class_name Install
## Where the files of EECaS are. From its source everything is in the project. Installed, the folder of the program
## has bin, sdk, firmware, examples and libraries and cannot be written, so that what the user adds goes to the user's folder.

static func from_source() -> bool: return OS.has_feature("editor")

static func root() -> String:
	return ProjectSettings.globalize_path("res://").simplify_path() if from_source() else OS.get_executable_path().get_base_dir()

## One of the programs in bin, by its name without ".exe".
static func program(name: String) -> String:
	return root().path_join("bin").path_join(name + (".exe" if OS.get_name() == "Windows" else ""))

## A folder for what the user makes or imports.
static func own(name: String) -> String:
	if from_source(): return root().path_join(name)
	var folder := OS.get_user_data_dir().path_join(name)
	DirAccess.make_dir_recursive_absolute(folder)
	return folder

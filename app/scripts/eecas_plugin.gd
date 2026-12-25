class_name EecasPlugin
extends RefCounted
## What a plugin is made of: plugin.gd in its folder extends this. It runs inside EECaS and can use all of it, see `app`.

var app: Control             ## the window of EECaS, see scenes/main.gd
var folder := ""             ## of this plugin

## The lines in the menu Plugins: title -> what is called.
func commands() -> Dictionary: return {}
## It was switched off, or EECaS ends.
func stop() -> void: pass

func board() -> PcbBoard: return app.pcb.canvas.board
## After a change of the board: it shows, and can be undone.
func board_changed() -> void: app.pcb.canvas.commit()
func sheet() -> Sheet: return app.schematic.sheet
func project_path() -> String: return app.project_path
func say(message: String) -> void: app.say(message)

## The command that starts this EECaS, for other programs.
static func program() -> Array:
	return [OS.get_executable_path()] + (["--path", ProjectSettings.globalize_path("res://")] if Install.from_source() else [])

## Copies a folder with all that is in it. False if something could not be written.
static func copy_folder(from: String, to: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(to): return false
	for file in DirAccess.get_files_at(from):
		if file.get_extension() in ["uid", "import"]: continue
		if DirAccess.copy_absolute(from.path_join(file), to.path_join(file)): return false
	return Array(DirAccess.get_directories_at(from)).all(func(d): return copy_folder(from.path_join(d), to.path_join(d)))

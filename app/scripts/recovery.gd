class_name Recovery
extends Node
## Keeps a copy of a project that has changes that are not saved, never over the project itself. The copy goes when the project is
## saved or closed. One that is still there at the next start belongs to an EECaS that did not end properly, and is offered.

signal failed(why: String)

# === CONTROL KNOBS ===
const SHARE := 0.01          ## of the time is spent on copies at most: large projects are kept less often
const AGAIN := 5.0           ## s until the next try while something is being moved
const ANSWER := 500          ## ms in which another EECaS that runs has to answer

static var folder := "user://recovery"

## Returns { play, drawing, pcb: Callable that gives the text, path } or {} while something is being moved.
var project: Callable
var _name := ""              # of our copy, without ending
var _wait := 0.0
var _least := 0.0            # s between two copies because the last one took long
var _said := false
var _alive := TCPServer.new()      # others can see by it that this EECaS still runs

func _exit_tree() -> void: forget()

func _process(dt: float) -> void:
	var minutes: int = Settings.value("files/recovery_minutes")
	if minutes == 0 or not get_parent().unsaved:
		_wait = 0.0
		return
	_wait += dt
	if _wait < maxf(minutes * 60, _least): return
	if not keep(): _wait -= AGAIN

## Writes the copy now. False: not now, something is being moved.
func keep() -> bool:
	var now: Dictionary = project.call()
	if now.is_empty(): return false
	_wait = 0.0
	var begin := Time.get_ticks_msec()
	DirAccess.make_dir_recursive_absolute(folder)
	if not _alive.is_listening(): _alive.listen(0, "127.0.0.1")
	if not _name: _name = "%d-%d-%d" % [Time.get_unix_time_from_system(), OS.get_process_id(), Time.get_ticks_usec()]
	var about := ConfigFile.new()
	about.set_value("copy", "path", now.path)
	about.set_value("copy", "time", int(Time.get_unix_time_from_system()))
	about.set_value("copy", "port", _alive.get_local_port())
	var problem := about.save(folder.path_join(_name + ".cfg"))
	if not problem: problem = ProjectFile.save(ProjectSettings.globalize_path(folder.path_join(_name + ".prj")), now.play, now.drawing, now.pcb.call())
	if problem and not _said: failed.emit("The recovery copy could not be written: " + error_string(problem))
	_said = problem != OK
	_least = (Time.get_ticks_msec() - begin) / 1000.0 / SHARE
	return true

## The project is saved or closed.
func forget() -> void:
	if _name: remove(folder.path_join(_name + ".prj"))
	_name = ""
	_wait = 0.0

static func remove(copy: String) -> void:
	for file in [copy, copy.get_basename() + ".cfg", copy + ".new"]: if FileAccess.file_exists(file): DirAccess.remove_absolute(file)

## Copies of an EECaS that is gone, the newest first: { copy, path, time }
func left() -> Array:
	var out := []
	if not DirAccess.dir_exists_absolute(folder): return out
	for file in DirAccess.get_files_at(folder):
		var copy := folder.path_join(file)
		if file.get_extension() != "prj" or file.get_basename() == _name: continue
		var about := ConfigFile.new()
		about.load(copy.get_basename() + ".cfg")
		if _answers(int(about.get_value("copy", "port", 0))): continue
		out.append({ "copy": copy, "path": str(about.get_value("copy", "path", "")), "time": int(about.get_value("copy", "time", FileAccess.get_modified_time(copy))) })
	out.sort_custom(func(a, b): return a.time > b.time)
	return out

static func _answers(port: int) -> bool:
	if port <= 0 or port > 65535: return false
	var peer := StreamPeerTCP.new()
	if peer.connect_to_host("127.0.0.1", port): return false
	var begin := Time.get_ticks_msec()
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() - begin < ANSWER:
		OS.delay_msec(5)
		peer.poll()
	return peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

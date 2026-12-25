class_name ArduinoLibraries
## The Arduino libraries in a folder: lists them, searches GitHub for more, installs and removes them.
## Nothing that was typed or downloaded is ever given to a command line.

# === CONTROL KNOBS ===
const SEARCH := "https://api.github.com/search/repositories?q=%s+topic:arduino-library&per_page=8"
const PACKED := "https://github.com/%s/archive/refs/heads/%s.zip"
const AGENT := "User-Agent: library-search"
const MOST_BYTES := 200_000_000       ## of a file, and of what it unpacks to
const MOST_SECONDS := 60              ## without an answer
const MOST_REDIRECTS := 5

static func list(root: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for name in DirAccess.get_directories_at(root):
		var folder := root.path_join(name)
		var headers := _headers(folder) + _headers(folder.path_join("src"))
		out.append({ "name": name, "path": folder, "header": headers[0] if headers else name + ".h" })
	out.sort_custom(func(a, b): return a.name.naturalnocasecmp_to(b.name) < 0)
	return out

static func _headers(folder: String) -> Array:
	return Array(DirAccess.get_files_at(folder)).filter(func(f): return f.get_extension() == "h") if DirAccess.dir_exists_absolute(folder) else []

## { problem, found: [{ name, full_name, branch, description }] }
static func search(words: String) -> Dictionary:
	if words.strip_edges() == "": return { "problem": "Type what to search for.", "found": [] }
	var got := fetch(SEARCH % words.strip_edges().uri_encode())
	var data = JSON.parse_string(got.bytes.get_string_from_utf8()) if got.problem == "" else null
	if not data is Dictionary or not data.get("items") is Array: return { "problem": got.problem if got.problem else "GitHub gave no answer that can be read.", "found": [] }
	return { "problem": "", "found": data.items.map(func(i): return { "name": str(i.name), "full_name": str(i.full_name), "branch": str(i.default_branch), "description": str(i.description if i.description else "").left(300) }) }

## `what`: one of the found ones, "owner/name", or the address of a .zip file. Returns { ok, msg }.
static func install(what: Variant, root: String) -> Dictionary:
	var name := ""
	var places := PackedStringArray()
	if what is Dictionary:
		name = what.name
		places = [PACKED % [what.full_name, what.branch]]
	else:
		var text := str(what).strip_edges().trim_suffix("/")
		name = text.get_file().get_basename() if text.begins_with("https://") else text.get_file()
		if text.begins_with("https://"): places = [text]
		elif RegEx.create_from_string("^[\\w.-]+/[\\w.-]+$").search(text): places = [PACKED % [text, "main"], PACKED % [text, "master"]]
		else: return _failed("Type owner/name, or the address of a .zip file that starts with https://")
	name = name.replace(" ", "_")
	if not is_name(name): return _failed("\"%s\" cannot be the name of a folder." % name)
	var got := {}
	for place in places:
		got = fetch(place)
		if got.problem == "": break
	if got.problem: return _failed(got.problem)
	return unpack(got.bytes, root, name)

## A name that stays inside its folder.
static func is_name(name: String) -> bool: return RegEx.create_from_string("^[A-Za-z0-9_][\\w.+-]*$").search(name) != null and not name.ends_with(".")

## Puts the files of a .zip into root/name. An older one there goes to the recycle bin, but only when the new one is complete.
static func unpack(bytes: PackedByteArray, root: String, name: String) -> Dictionary:
	var packed := OS.get_user_data_dir().path_join("library-%d.zip" % Time.get_ticks_usec())
	var file := FileAccess.open(packed, FileAccess.WRITE)
	if not file or not file.store_buffer(bytes): return _failed("There is no room for the download.")
	file.close()
	var problem := _unpack(packed, root, name)
	DirAccess.remove_absolute(packed)
	return _failed(problem) if problem else { "ok": true, "msg": "Installed " + name }

static func _unpack(packed: String, root: String, name: String) -> String:
	var zip := ZIPReader.new()
	if zip.open(packed) != OK: return "The download is not a .zip file."
	if ProjectFile.unpacked_size(packed) > MOST_BYTES: return "The library is too large."
	var files := Array(zip.get_files()).filter(func(f): return not f.ends_with("/"))
	if files.is_empty(): return "The .zip file is empty."
	# GitHub puts everything into one folder.
	var top: String = files[0].get_slice("/", 0) + "/"
	if not files.all(func(f): return f.begins_with(top)): top = ""
	for f: String in files:
		if "\\" in f or ":" in f or f.begins_with("/") or ".." in f.split("/"): return "The .zip file has a file that wants to go outside its folder: " + f
	if not files.any(func(f): return f.get_extension() == "h"): return "This is no Arduino library: it has no .h file."
	var fresh := root.path_join("." + name + ".new")
	var size := 0
	var problem := ""
	for f: String in files:
		var data := zip.read_file(f)
		size += data.size()
		if size > MOST_BYTES: problem = "The library is too large."
		var to := fresh.path_join(f.trim_prefix(top))
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		var out := FileAccess.open(to, FileAccess.WRITE)
		if not problem and (not out or (data and not out.store_buffer(data))): problem = "Cannot write to %s. Is the folder protected?" % root
		if problem: break
	zip.close()
	var place := root.path_join(name)
	if not problem and DirAccess.dir_exists_absolute(place): problem = remove(root, name)
	if not problem and DirAccess.rename_absolute(fresh, place) != OK: problem = "Cannot write to %s." % place
	if problem and DirAccess.dir_exists_absolute(fresh): OS.move_to_trash(ProjectSettings.globalize_path(fresh))
	return problem

## Moves it to the recycle bin. Returns what went wrong.
static func remove(root: String, name: String) -> String:
	if not is_name(name) or not DirAccess.dir_exists_absolute(root.path_join(name)): return "There is no library \"%s\"." % name
	return "" if OS.move_to_trash(ProjectSettings.globalize_path(root.path_join(name))) == OK else "%s could not be removed." % name

static func _failed(message: String) -> Dictionary: return { "ok": false, "msg": message }

## Reads a file from the internet, and waits for it: only for threads. { problem, bytes }
static func fetch(url: String) -> Dictionary:
	for i in MOST_REDIRECTS:
		var parts := RegEx.create_from_string("^https://([\\w.-]+)(/[^\\s]*)$").search(url)
		if not parts: return { "problem": "This is no address that starts with https://", "bytes": PackedByteArray() }
		var got := _ask(parts.get_string(1), parts.get_string(2))
		if not got.has("moved"): return got
		url = got.moved if got.moved.begins_with("http") else "https://" + parts.get_string(1) + got.moved
	return { "problem": "The address leads nowhere.", "bytes": PackedByteArray() }

static func _ask(host: String, path: String) -> Dictionary:
	var bytes := PackedByteArray()
	var bad := func(text: String) -> Dictionary: return { "problem": text, "bytes": PackedByteArray() }
	var http := HTTPClient.new()
	if http.connect_to_host(host, 443, TLSOptions.client()) != OK: return bad.call("Cannot reach %s." % host)
	var heard := Time.get_ticks_msec()
	var asked := false
	while Time.get_ticks_msec() - heard < MOST_SECONDS * 1000:
		http.poll()
		match http.get_status():
			HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_REQUESTING: pass
			HTTPClient.STATUS_CONNECTED:
				if asked: return _answer(http, bytes, host)
				http.request(HTTPClient.METHOD_GET, path, [AGENT, "Accept: */*"])
				asked = true
			HTTPClient.STATUS_BODY:
				var more := http.read_response_body_chunk()
				if more: heard = Time.get_ticks_msec()
				bytes.append_array(more)
				if bytes.size() > MOST_BYTES: return bad.call("The file is too large.")
				if more: continue
			HTTPClient.STATUS_DISCONNECTED: return _answer(http, bytes, host) if asked and http.has_response() else bad.call("%s ended the connection." % host)
			_: return bad.call("Cannot reach %s. Is this computer online?" % host)
		OS.delay_msec(5)
	return bad.call("%s does not answer." % host)

static func _answer(http: HTTPClient, bytes: PackedByteArray, host: String) -> Dictionary:
	var code := http.get_response_code()
	if code in [301, 302, 303, 307, 308]:
		var headers := http.get_response_headers_as_dictionary()      # they can be read only once
		for key: String in headers: if key.to_lower() == "location": return { "moved": headers[key] }
	if code == 200: return { "problem": "", "bytes": bytes }
	return { "problem": "%s says: %s" % [host, "there is no such file" if code == 404 else "too many searches, try again in a minute" if code in [403, 429] else "error %d" % code], "bytes": PackedByteArray() }

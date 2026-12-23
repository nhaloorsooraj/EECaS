class_name PartCatalog
## All parts that can be placed, from every source: your own, the simulated ones and the imported libraries.
##
## An entry is { key, name, about, state, group, words } and one of
##   path (a component scene), model (of the IC engine), file (an imported library), made ([values, pins] of a symbol on a sheet).

# === CONTROL KNOBS ===
const MEMORY := "user://library.cfg"      ## favourites and what was placed last
const MOST_RECENT := 12

const OWN := "My parts"
## Which simulation knows a part: the one on the sheet with its pins and chips, or the SPICE simulator.
const DIGITAL := "Digital"
const SPICE := "SPICE"
const BOTH := "Digital + SPICE"
const WIRING := "Wiring only"
const SYMBOL := "Symbol only"
const BASIC := "Basic model"      ## it loads its supply and its pins: what it does is still to be written
const LETTERS := { "W": WIRING, "B": BASIC, "D": DIGITAL, "S": SPICE, "A": BOTH }
const FEW := 40                   ## a small library is looked at when it is read

static var _memory: ConfigFile
static var _libraries := {}       # file -> [modified time, SymbolLibrary, entries]
static var _components := {}      # path -> [modified time, entry]
static var _models := []
static var _states := {}          # file of a large library -> letters, see ModelMaker.states()

# ---- Sources ----
static func own() -> Array:
	var out := []
	for folder: String in ["res://components"] + ([PartFile.folder()] if PartFile.folder() != "res://components" else []):
		for file in ResourceLoader.list_directory(folder) if folder.begins_with("res://") else DirAccess.get_files_at(folder):
			if file.get_extension() == "tscn": out.append(_component(folder.path_join(file)))
	out.sort_custom(func(a, b): return (a.group + a.name).naturalnocasecmp_to(b.group + b.name) < 0)
	return out

static func _component(path: String) -> Dictionary:
	var time := FileAccess.get_modified_time(path)
	if _components.has(path) and _components[path][0] == time: return _components[path][1]
	var part: PartNode = load(path).instantiate()
	holder().add_child(part)
	var custom := part as CustomPart
	var state := state_of(part)
	var entry := _entry(path, part.part_name, part.description, state, part.category if part.category else "Other", custom.keywords if custom else "")
	entry.merge({ "path": path, "custom": custom != null })
	part.free()
	_components[path] = [time, entry]
	return entry

static func models() -> Array:
	if _models.is_empty(): for m in ModelLibrary.all().values():
		var named: bool = m.group in ModelLibrary.BY_NAME
		var entry := _entry("model:" + m.name, m.title if named else m.name, m.group if named else m.title, _state(true, SpiceNetlist.knows_model(m.name)), m.group, m.name)
		entry.merge({ "model": m.name, "file": "" })
		_models.append(entry)
	return _models

static func files() -> Array:
	if not DirAccess.dir_exists_absolute(SymbolLibrary.folder()): return []
	var out := []
	for place in ["", KicadImport.GROUP]: for f in DirAccess.get_files_at(SymbolLibrary.folder().path_join(place)) if DirAccess.dir_exists_absolute(SymbolLibrary.folder().path_join(place)) else PackedStringArray():
		if f.get_extension().to_lower() in SymbolLibrary.FILES: out.append(place.path_join(f))
	return out

## Libraries that were not read yet. A large one takes a moment, so all() leaves them out.
static func unread() -> Array:
	return files().filter(func(f): return not _libraries.has(f) or _libraries[f][0] != FileAccess.get_modified_time(SymbolLibrary.folder().path_join(f)))

## Reads some of the libraries, for so many milliseconds. How many are left.
static func read_some(time: int) -> int:
	var waiting := unread()
	var from := Time.get_ticks_msec()
	while waiting and Time.get_ticks_msec() - from < time: of_file(waiting.pop_front())
	return waiting.size()

static func library(file: String) -> SymbolLibrary:
	_read(file)
	return _libraries[file][1]

static func of_file(file: String) -> Array:
	_read(file)
	return _libraries[file][2]

static func _read(file: String) -> void:
	var path := SymbolLibrary.folder().path_join(file)
	var time := FileAccess.get_modified_time(path)
	if _libraries.has(file) and _libraries[file][0] == time: return
	var from := SymbolLibrary.open(path)
	var entries := []
	var letters := _letters(file, from)
	for n: String in from.entries:
		var model := ModelLibrary.find(n)
		var state: String = _state(true, SpiceNetlist.knows_model(model) or letters.substr(entries.size(), 1) in ["A", "S"]) if model else DIGITAL if OwnBoard.behavior_for(n) else LETTERS.get(letters[entries.size()], SYMBOL) if entries.size() < letters.length() else SYMBOL
		var entry := _entry("%s/%s" % [file, n], n, from.entries[n].description, state, file.get_file().get_basename(), from.entries[n].get("keywords", ""))
		entry.file = file
		entries.append(entry)
	_libraries[file] = [time, from, entries]

## The lists of models are read again.
static func forget() -> void:
	_states = {}
	_libraries = {}

static func _letters(file: String, from: SymbolLibrary) -> String:
	if _states.is_empty():
		var path := SymbolLibrary.folder().path_join(KicadImport.GROUP).path_join(KicadImport.MODELS)
		var known: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
		_states = known if known is Dictionary else { "version": 0 }
	var letters: String = _states.get(file.get_file(), "") if file.begins_with(KicadImport.GROUP + "/") else ""
	if letters.length() == from.entries.size(): return letters
	return ModelMaker.states(from) if from.entries.size() <= FEW else ""

static func _everything() -> Array:
	var waiting := unread()
	var out := own() + models()
	for f in files(): if f not in waiting: out += of_file(f)
	return out

static func all() -> Array:
	var out := _everything()
	var there := {}      # what was placed before is among one's own parts
	for e in out: if e.has("path"): there[e.path] = true
	return out.filter(func(e): return e.has("path") or not there.has(PartFile.file_for(e.name)))

## What is on a sheet, each kind once, with the references that use it.
static func on_sheet(sheet: Sheet) -> Array:
	var kinds := {}
	for part: PartNode in CircuitSync.real_parts(sheet).values():
		var path := part.component()
		var key: String = "sheet:" + part.lib if part is KicadPart else path
		if not kinds.has(key):
			if not part is KicadPart: kinds[key] = _component(path).duplicate()
			else:
				kinds[key] = _entry(key, part.part_name, part.description, state_of(part), "", "")
				kinds[key].made = PartFile.read(part)
			kinds[key].refs = []
		kinds[key].refs.append(String(part.name))
	for k in kinds.values(): k.group = "%d x  %s" % [k.refs.size(), ", ".join(k.refs)]
	return kinds.values()

static func _state(digital: bool, spice: bool, otherwise := SYMBOL) -> String:
	return BOTH if digital and spice else DIGITAL if digital else SPICE if spice else otherwise

static func state_of(part: PartNode) -> String:
	var custom := part as CustomPart
	var spice := SpiceNetlist.knows(part) and not (custom and ModelMaker.is_basic(custom.spice))
	return _state(not custom or custom.simulates(), spice, BASIC if custom and custom.spice else SYMBOL if custom and custom.behaviour in [CustomPart.OWN, CustomPart.MODEL] else WIRING)

## Parts are only complete in the tree.
static func holder() -> Node: return (Engine.get_main_loop() as SceneTree).root

static func _entry(key: String, title: String, about: String, state: String, group: String, more: String) -> Dictionary:
	return { "key": key, "name": title, "about": about, "state": state, "group": group, "words": " ".join([title, about, group, more]).to_lower() }

# ---- Searching ----
## The best matches first: the name itself, then names that begin with the text, then the rest.
static func find(text: String, entries: Array) -> Array:
	var wanted := text.strip_edges().to_lower()
	if wanted == "": return entries
	var words := wanted.split(" ", false)
	var found := [[], [], [], []]
	for e: Dictionary in entries:
		var fits := true
		for word in words: if word not in e.words: fits = false
		if not fits: continue
		var title: String = e.name.to_lower()
		found[0 if title == wanted else 1 if title.begins_with(wanted) else 2 if words[0] in title else 3].append(e)
	return found[0] + found[1] + found[2] + found[3]

# ---- Favourites and recent parts ----
static func _keys(list: String) -> Array:
	if not _memory:
		_memory = ConfigFile.new()
		_memory.load(MEMORY)      # there is none before the first use
	return _memory.get_value("library", list, [])

static func _keep(list: String, keys: Array) -> void:
	_memory.set_value("library", list, keys)
	_memory.save(MEMORY)

static func _with(list: String) -> Array:
	var keys := _keys(list)
	if keys.is_empty(): return []
	var by_key := {}
	for e in _everything(): by_key[e.key] = e
	return keys.filter(func(k): return by_key.has(k)).map(func(k): return by_key[k])

static func favourites() -> Array: return _with("favourites")
static func recent() -> Array: return _with("recent")
static func is_favourite(entry: Dictionary) -> bool: return entry.key in _keys("favourites")

static func set_favourite(entry: Dictionary, on: bool) -> void:
	var keys := _keys("favourites").filter(func(k): return k != entry.key)
	_keep("favourites", keys + [entry.key] if on else keys)

static func used(entry: Dictionary) -> void:
	_keep("recent", ([entry.key] + _keys("recent").filter(func(k): return k != entry.key)).slice(0, MOST_RECENT))

# ---- Making a part of it ----
## As SymbolLibrary gives it. `holder` is in the tree: a part is only complete there.
static func symbol(entry: Dictionary, holder: Node) -> Dictionary:
	if entry.has("model"): return ModelLibrary.symbol(entry.model)
	if entry.has("file"):
		var found := library(entry.file).symbol(entry.name)
		found.model = ModelLibrary.find(entry.name)
		return found
	if entry.has("made"):
		var v: Dictionary = entry.made[0]
		return { "name": v.part_name, "description": v.description, "prefix": v.prefix, "library": OWN, "pins": entry.made[1], "art": v.art, "model": v.model, "footprint": v.footprint }
	# One's own part can be the start of another one.
	var part: PartNode = load(entry.path).instantiate()
	holder.add_child(part)
	var custom := part as CustomPart
	var art := PartArt.from_drawing(part.get_node("Symbol"))
	if custom:
		custom.free_the_layout()
		art = custom.art.filter(func(s): return not s.has("title"))
	var out := { "name": entry.name, "description": entry.about, "prefix": part.prefix, "library": OWN, "pins": PartFile.read_pins(part), "art": art, "footprint": custom.footprint if custom else "" }
	holder.remove_child(part)
	part.free()
	return out

## Turns a library symbol into a part.
static func build(from: Dictionary, holder: Node) -> CustomPart:
	var model: String = from.get("model", "")
	var chip := OwnBoard.behavior_for(from.name)
	var part := PartFile.build({ "part_name": from.name, "model": model, "category": from.library.replace("_", " "), "description": from.description, "prefix": from.prefix, "behaviour": CustomPart.MODEL if model else chip if chip else CustomPart.OWN,
		"art": from.art, "free_layout": not from.art.is_empty(), "footprint": from.get("footprint", "").get_slice(":", from.get("footprint", "").count(":")), "datasheet": from.get("datasheet", ""), "keywords": from.get("keywords", "") }, from.pins, holder)
	if model and not part.is_model():      # the name fits, the pins do not
		part.behaviour = CustomPart.OWN
		part.model = ""
		model = ""
	if chip: part.spice = ModelMaker.make(from).spice
	elif model == "": give_model(part, ModelMaker.make(from))
	elif not SpiceNetlist.knows_model(model):      # the engine has its digital side
		var made := ModelMaker.make(from)
		if not made.basic: part.spice = made.spice
	return part

## Puts what was made into the part.
static func give_model(part: CustomPart, made: ModelMaker) -> void:
	part.spice = "" if made.plain else made.spice
	part.program = made.program
	part.behaviour = CustomPart.MODEL if made.model else CustomPart.OWN if made.program else "Wiring only"
	part.model = made.model
	part.model_map = made.map
	part.params = {}
	for key in made.params:
		match key:
			"behaviour": part.behaviour = made.params[key]
			"a": part.roles[made.params[key]] = "A"
			"b": part.roles[made.params[key]] = "B"
			"roles": for role in made.params[key]: part.roles[made.params[key][role]] = role
			"screen_size": part.screen_size = made.params[key]
			_: if made.model: part.params[key] = made.params[key]
	part.arrange()
	part.refresh_visual()

## The part itself, for looking at it.
static func show(entry: Dictionary, holder: Node) -> PartNode:
	if not entry.has("path"): return build(symbol(entry, holder), holder)
	var part: PartNode = load(entry.path).instantiate()
	holder.add_child(part)
	return part

## The component scene of an entry. A library symbol is saved as one of your own parts first: circuits need it there.
## "" if that failed.
static func take(entry: Dictionary, holder: Node, footprint := "") -> String:
	used(entry)
	if entry.has("path"): return entry.path
	var path := PartFile.file_for(entry.name)
	if ResourceLoader.exists(path) or FileAccess.file_exists(path): return path
	var part := build(symbol(entry, holder), holder)
	if footprint: part.footprint = footprint
	var failed := PartFile.write(part, path)
	part.free()
	return "" if failed else path

## Parts as a symbol library that KiCad opens.
static func to_kicad(entries: Array, holder: Node) -> String:
	var list := [&"kicad_symbol_lib", [&"version", 20231120], [&"generator", "eecas"]]
	for e in entries:
		var part := show(e, holder)
		list.append(KicadWriter._own_symbol(part, e.name.replace("/", "_").replace(":", "_"), false))
		part.free()
	return Sexpr.write(list) + "\n"

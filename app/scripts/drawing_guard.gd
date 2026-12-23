class_name DrawingGuard
## Drawings and parts are Godot scenes, and such a scene can bring a program that could do anything on this computer.
## So a file from outside may only hold what EECaS writes itself. Everything else is refused, known or not.

const TAGS := ["gd_scene", "ext_resource", "sub_resource", "node"]
const NODES := ["Node2D", "Marker2D", "Line2D", "Polygon2D", "Sprite2D", "Panel", "Label", "Control"]
const RESOURCES := ["StyleBoxFlat", "StyleBoxEmpty", "Gradient", "GradientTexture2D", "CanvasItemMaterial"]
const FILES := { "Script": "gd", "PackedScene": "tscn", "FontFile": "otf" }
const FOLDERS := ["res://schematic/", "res://components/", "res://fonts/"]
const VALUES := ["ExtResource", "SubResource", "Vector2", "Vector2i", "Vector3", "Vector4", "Rect2", "Rect2i", "Transform2D", "Color", "NodePath",
	"PackedStringArray", "PackedVector2Array", "PackedFloat32Array", "PackedFloat64Array", "PackedInt32Array", "PackedInt64Array", "PackedByteArray", "PackedColorArray"]
const SHARED := "res://components/"      ## stands in files for the folder of one's own parts, which is another one on each computer

const _TEXT := "\"[^\"\\\\]*+(?:\\\\[\\s\\S][^\"\\\\]*+)*+\""

## What is wrong with the file, "" if nothing.
static func problem(bytes: PackedByteArray) -> String:
	var text := bytes.get_string_from_utf8()
	# Godot reads such bytes in another way than is checked here.
	if text.to_utf8_buffer() != bytes or _find("[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f]", text): return "strange letters"
	var bare := RegEx.create_from_string(_TEXT).sub(text, "\"\"", true)
	if "\"" in bare.replace("\"\"", "") or ";" in bare: return "a text without an end"
	# Godot allows names in quotes, which hide what they are. The other one says what is loaded for a copy.
	if _find("\"\"\\s*=|\\bscene_file_path\\b", bare): return "a hidden name"
	var value := _find("(?<!\\w)(?!(?:%s)\\s*\\()[A-Za-z_]\\w*\\s*\\(" % "|".join(VALUES), bare)
	if value: return value.get_string()
	var tags := RegEx.create_from_string("%s(*SKIP)(*F)|\\[\\s*([a-z_]+)(?=[\\s\\]])(?:[^\"\\[\\]]++|%s|\\[(?:[^\"\\[\\]]++|%s)*+\\])*+\\]" % [_TEXT, _TEXT, _TEXT]).search_all(text).filter(func(t): return t.get_string(1) not in ["true", "false", "null", "inf", "nan"])
	if tags.size() != RegEx.create_from_string("\\[\\s*(?!(?:true|false|null|inf|nan)\\b)[a-z_]").search_all(bare).size(): return "a tag that cannot be read"
	for t: RegExMatch in tags:
		var wrong := _problem_of(t.get_string(1), t.get_string())
		if wrong: return wrong
	return ""

static func _problem_of(tag: String, text: String) -> String:
	if tag not in TAGS: return tag
	var bare := RegEx.create_from_string(_TEXT).sub(text, "\"\"", true)
	var said := {}
	for key in ["type", "path", "uid"]:
		var count := RegEx.create_from_string("\\b%s\\b" % key).search_all(bare).size()
		if count == 0: continue
		# Only once, and as a plain text: Godot also takes other ways to write it.
		var found := RegEx.create_from_string("%s(*SKIP)(*F)|\\b%s\\s*=\\s*\"([^\"\\\\]*)\"" % [_TEXT, key]).search_all(text)
		if count != 1 or found.size() != 1: return "%s of %s" % [key, tag]
		said[key] = found[0].get_string(1)
	if "instance_placeholder" in bare: return "instance_placeholder"
	match tag:
		"node": if said.get("type", "Node2D") not in NODES: return said.type
		"sub_resource": if said.get("type", "") not in RESOURCES: return "sub_resource " + said.get("type", "")
		"ext_resource":
			var type: String = said.get("type", "")
			if not FILES.has(type) or not is_own(said.get("path", ""), FILES[type]): return "%s %s" % [type, said.get("path", "")]
			var id := ResourceUID.text_to_id(said.uid) if said.has("uid") else ResourceUID.INVALID_ID
			if id != ResourceUID.INVALID_ID and ResourceUID.has_id(id) and not is_own(ResourceUID.get_id_path(id), FILES[type]): return said.uid
	return ""

## Belongs to EECaS, or is one of one's own parts.
static func is_own(path: String, ending: String) -> bool:
	if ".." in path or "\\" in path or path.get_extension() != ending: return false
	return FOLDERS.any(func(f): return path.begins_with(f)) or (ending == "tscn" and path.get_base_dir() == PartFile.folder())

static func _find(pattern: String, text: String) -> RegExMatch: return RegEx.create_from_string(pattern).search(text)

## One's own parts are in another folder on each computer: files say SHARED for it.
static func for_file(bytes: PackedByteArray) -> PackedByteArray:
	if PartFile.folder() + "/" == SHARED: return bytes
	return bytes.get_string_from_utf8().replace("path=\"%s/" % PartFile.folder(), "path=\"" + SHARED).to_utf8_buffer()

static func from_file(bytes: PackedByteArray) -> PackedByteArray:
	if PartFile.folder() + "/" == SHARED: return bytes
	var text := bytes.get_string_from_utf8()
	for m in RegEx.create_from_string("path=\"%s([^\"/]+\\.tscn)\"" % SHARED).search_all(text):
		if not ResourceLoader.exists(SHARED + m.get_string(1)): text = text.replace(m.get_string(), "path=\"%s\"" % PartFile.folder().path_join(m.get_string(1)))
	return text.to_utf8_buffer()

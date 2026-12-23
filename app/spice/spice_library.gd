class_name SpiceLibrary
## The models in a SPICE file, as the makers of parts give them.

static var _read := {}       # path -> [time of the file, models]

## name in small letters -> { name, kind: "subckt" or the type of the model, pins, params, values }
static func read(path: String) -> Dictionary:
	var time := FileAccess.get_modified_time(path)
	if _read.get(path, [-1])[0] != time: _read[path] = [time, parse(text_of(path))]
	return _read[path][1]

## Some makers write these files in Windows' or Apple's characters.
static func text_of(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	for b in bytes: if b >= 128: return bytes.get_string_from_multibyte_char() if not bytes.get_string_from_multibyte_char().is_empty() else bytes.get_string_from_ascii()
	return bytes.get_string_from_ascii()

static func parse(text: String) -> Dictionary:
	var out := {}
	var rows := PackedStringArray()
	for row in text.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
		var plain := row.strip_edges()
		if plain == "" or plain[0] == "*": continue
		if " ;" in plain: plain = plain.get_slice(" ;", 0).strip_edges()
		if plain[0] == "+" and rows: rows[-1] += " " + plain.substr(1)
		else: rows.append(plain)
	var deep := 0
	for row in rows:
		var low := row.to_lower()
		if low.begins_with(".ends"): deep = maxi(0, deep - 1)
		elif low.begins_with(".subckt"):
			if deep == 0:
				var words := row.replace("\t", " ").replace(" =", "=").replace("= ", "=").split(" ", false)
				var pins := []
				var params := {}
				for w in words.slice(2):
					if "=" in w: params[w.get_slice("=", 0)] = w.get_slice("=", 1)
					elif w.to_lower() not in ["params:", "param:", "optional:"] and params.is_empty(): pins.append(w)
				if words.size() > 1: out[words[1].to_lower()] = { "name": words[1], "kind": "subckt", "pins": pins, "params": params, "values": "" }
			deep += 1
		elif low.begins_with(".model") and deep == 0:
			var found := RegEx.create_from_string("^\\S+\\s+(\\S+)\\s+(?:ako:\\s*(\\S+)\\s+)?([A-Za-z]+)\\s*\\(?(.*?)\\)?\\s*$").search(row)
			if found: out[found.get_string(1).to_lower()] = { "name": found.get_string(1), "kind": found.get_string(3).to_lower(), "pins": [], "params": {}, "values": found.get_string(4) }
	return out

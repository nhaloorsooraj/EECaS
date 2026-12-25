class_name Sexpr
## The nested lists that KiCad's files are made of. A word is a StringName, a text in quotes is a String, so that a file
## can be written again as it was.

static var _token := RegEx.create_from_string("\"(?:[^\"\\\\]|\\\\.)*\"|[()]|[^\\s()\"]+")

const MOST_DEEP := 200      ## lists in lists. KiCad needs about 10, and thousands end the program

## The first list of the text, or [] if there is none.
static func parse(text: String) -> Array:
	var top := []
	var stack := [top]
	for m in _token.search_all(text):
		var token := m.get_string()
		if token == "(":
			if stack.size() > MOST_DEEP: return []
			var list := []
			stack[-1].append(list)
			stack.append(list)
		elif token == ")":
			if stack.size() > 1: stack.pop_back()
		elif token[0] == "\"": stack[-1].append(token.substr(1, token.length() - 2).c_unescape() if "\\" in token else token.substr(1, token.length() - 2))
		else: stack[-1].append(StringName(token))
	return top[0] if top and top[0] is Array and stack.size() == 1 else []

static func write(item: Variant, depth := 0) -> String:
	if item is Array:
		var out := PackedStringArray(["("])      # joined at the end: areas have thousands of points
		var broken := false
		for i in item.size():
			if item[i] is Array and item[i] and str(item[i][0]) != "xy":
				out.append("\n" + "\t".repeat(depth + 1))
				broken = true
			elif i: out.append(" ")
			out.append(write(item[i], depth + 1))
		return "".join(out) + ("\n" + "\t".repeat(depth) if broken else "") + ")"
	if item is String: return "\"%s\"" % item.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t")
	if item is float: return number(item)
	return str(item)

## As KiCad writes it: at most four decimals, no zeros at the end.
static func number(value: float) -> String:
	var text := "%.4f" % value
	text = text.rstrip("0").rstrip(".")
	return "0" if text == "-0" else text

static func is_list(item: Variant, key: String) -> bool: return item is Array and not item.is_empty() and not item[0] is Array and str(item[0]) == key
static func children(list: Array, key: String) -> Array: return list.filter(func(i): return is_list(i, key))

static func child(list: Array, key: String) -> Array:
	for i in list: if is_list(i, key): return i
	return []

## The word after a key: (paper "A4") gives A4.
static func value(list: Array, key: String, otherwise := "") -> String:
	var found := child(list, key)
	return str(found[1]) if found.size() > 1 else otherwise

## The point after a key, in mm.
static func point(list: Array, key: String) -> Vector2: return vec(child(list, key))
## (0, 0) if it is no list with two numbers.
static func vec(list: Variant) -> Vector2: return Vector2(str(list[1]).to_float(), str(list[2]).to_float()) if list is Array and list.size() > 2 else Vector2.ZERO

## True for (hide yes), (hide) and the bare word hide.
static func has_flag(list: Array, key: String) -> bool:
	for i in list:
		if is_list(i, key): return i.size() < 2 or str(i[1]) != "no"
		if i is StringName and i == key: return true
	return false

static var _dice := Crypto.new()      # to make one takes a millisecond
static func new_id() -> String:
	var b := _dice.generate_random_bytes(16)
	b[6] = b[6] & 0x0f | 0x40
	b[8] = b[8] & 0x3f | 0x80
	var h := b.hex_encode()
	return "-".join([h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20)])

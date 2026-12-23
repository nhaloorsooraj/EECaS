class_name ExcellonReader
## Reads a drill file into a GerberFile: a hole is a flash, a slot a line.

var _f: GerberFile
var _unit := GerberFile.INCH
var _whole := 2
var _digits := 4
var _leading := true         # zeros at the start are there, those at the end are not
var _at := Vector2.ZERO
var _tool := 0
var _about := {}
var _steps := false
var _routing := false
var _down := false
var _way := PackedVector2Array()

func read(f: GerberFile) -> void:
	_f = f
	var head := false
	for line in f.text.replace("\r", "").split("\n", false):
		line = line.strip_edges()
		if line.begins_with(";"): _comment(line.substr(1).strip_edges())
		elif line == "M48": head = true
		elif line in ["%", "M95"]: head = false
		elif line.begins_with("METRIC") or line.begins_with("INCH"): _units(line)
		elif line.begins_with("T") and line.contains("C"): _define(line)
		elif not head: _body(line)
	_lift()

## The number after the first letter. Godot would take all digits of the line.
static func _first(line: String) -> int:
	var end := 1
	while end < line.length() and line[end].is_valid_int(): end += 1
	return int(line.substr(1, end - 1))

func _units(line: String) -> void:
	_unit = 1.0 if line.begins_with("METRIC") else GerberFile.INCH
	_whole = 3 if _unit == 1.0 else 2
	_digits = 3 if _unit == 1.0 else 4
	for word in line.split(",").slice(1):
		if word == "LZ": _leading = true
		elif word == "TZ": _leading = false
		elif word.contains("."):      # 000.000
			_whole = word.get_slice(".", 0).length()
			_digits = word.get_slice(".", 1).length()

func _comment(c: String) -> void:
	if c.begins_with("#@!"):
		c = c.substr(3).strip_edges()
		var name := c.substr(3).get_slice(",", 0)
		var value := c.substr(c.find(",") + 1)
		if c.begins_with("TF"): _f.facts[name] = value
		elif c.begins_with("TA"): _about = { name: value }
		elif c.begins_with("TD"): _about = {}
	elif c.begins_with("TYPE=") and not _f.facts.has("FileFunction"): _f.facts.FileFunction = "NonPlated" if c.contains("NON") else "Plated"
	elif c.begins_with("FILE_FORMAT="):
		_whole = int(c.get_slice("=", 1).get_slice(":", 0))
		_digits = int(c.get_slice(":", 1))

func _define(line: String) -> void:
	var code := _first(line)
	var size := float(line.substr(line.find("C") + 1)) * _unit
	_f.apertures[code] = { "title": "Hole %s" % String.num(size, 4), "kind": "C", "r": size / 2, "about": _about, "used": 0, "shape": GerberShape.of(GerberShape.standard("C", [size])) }
	_tool = code

func _length(v: String) -> float:
	if "." in v: return float(v) * _unit
	if not _leading: return float(v) / pow(10, _digits) * _unit
	var digits := v.trim_prefix("-").trim_prefix("+")
	return float(digits.rpad(_whole + _digits, "0")) / pow(10, _digits) * _unit * (-1 if v.begins_with("-") else 1)

func _to(line: String) -> Vector2:
	var to := _at
	for m in GerberFile._pairs.search_all(line):
		match m.get_string(1):
			"X": to.x = _length(m.get_string(2)) + (_at.x if _steps else 0.0)
			"Y": to.y = _length(m.get_string(2)) + (_at.y if _steps else 0.0)
	return to

func _body(line: String) -> void:
	if line.begins_with("T"):
		_lift()
		if _first(line): _tool = _first(line)
		return
	if line.contains("G85"):
		_at = _to(line.get_slice("G85", 0))
		var to := _to(line.get_slice("G85", 1))
		_add({ "kind": "line", "pts": PackedVector2Array([_at, to]) })
		_at = to
		return
	if line.begins_with("R") and not line.begins_with("RT"):      # R05X0.1: the last hole again
		var by := _to(line.substr(1).lstrip("0123456789"))
		var step := by - (_at if _steps else Vector2.ZERO)
		if not line.contains("X"): step.x = 0
		if not line.contains("Y"): step.y = 0
		for k in _first(line):
			_at += step
			_hole()
		return
	var code := _first(line) if line.begins_with("G") or line.begins_with("M") else -1
	if line.begins_with("M"):
		match code:
			15: _down = true
			16, 17: _lift()
			71: _unit = 1.0
			72: _unit = GerberFile.INCH
			0, 30: _lift()
		if code == 15: _way = PackedVector2Array([_at])
		return
	var rest := line
	if line.begins_with("G"):
		rest = line.substr(1).lstrip("0123456789")
		match code:
			0: _routing = true
			5, 81: _routing = false
			90: _steps = false
			91: _steps = true
			93: return
	if not rest.contains("X") and not rest.contains("Y"): return
	var to := _to(rest)
	if _down and code in [2, 3]: _way.append_array(_bend(to, float(rest.get_slice("A", 1)) * _unit if rest.contains("A") else 0.0, code == 3))
	elif _down: _way.append(to)
	_at = to
	if not _routing: _hole()

func _bend(to: Vector2, r: float, left: bool) -> PackedVector2Array:
	var half := (to - _at) / 2
	if r < half.length(): return PackedVector2Array([to])
	var center := _at + half + half.normalized().orthogonal() * sqrt(maxf(r * r - half.length_squared(), 0)) * (-1 if left else 1)
	var from := _at - center
	var all := fposmod((to - center).angle() - from.angle(), TAU) if left else -fposmod(from.angle() - (to - center).angle(), TAU)
	return PackedVector2Array(range(1, 25).map(func(k): return center + from.rotated(all * k / 24)))

func _lift() -> void:
	if _way.size() > 1: _add({ "kind": "line", "pts": _way })
	_way = PackedVector2Array()
	_down = false

func _hole() -> void: _add({ "kind": "flash", "at": Transform2D(0, _at) })

func _add(o: Dictionary) -> void:
	if not _f.apertures.has(_tool):
		_f.warnings["the drill T%d" % _tool] = true
		return
	var a: Dictionary = _f.apertures[_tool]
	if o.kind == "line": o.r = a.r
	else: o.shape = a.shape
	a.used += 1
	o.merge({ "dark": true, "code": _tool, "about": a.about })
	_f.objects.append(o)

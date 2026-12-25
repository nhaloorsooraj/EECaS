class_name BoardRules
## One's own rules for a board, in KiCad's language (.kicad_dru):
##   (rule "wide" (layer outer) (condition "A.NetClass == 'Power'") (constraint clearance (min 0.5mm)))
## The last rule that fits wins.

const UNITS := { "mm": 1.0, "mil": 0.0254, "in": 25.4, "um": 0.001, "": 1.0 }
const KNOWN := ["clearance", "track_width", "via_diameter", "hole_size", "annular_width", "diff_pair_gap", "edge_clearance", "disallow"]

var rules := []              ## { name, layer, test, limits: { kind: { min, opt, max } }, ignore }
var problems := PackedStringArray()

const MOST_WORDS := 1000      ## of a condition
const MOST_DEEP := 60         ## brackets and "!" of a condition: each is a call in a call
const MOST := 1000.0      ## mm: a file can ask for any number, and the routers cannot use all

static var _token := RegEx.create_from_string("'[^']*'|&&|\\|\\||[=!<>]=|[<>!(),]|[\\w.+-]+")

static func read(text: String) -> BoardRules:
	var out := BoardRules.new()
	var lines := Array(text.split("\n")).filter(func(l): return not l.strip_edges().begins_with("#"))
	var list := Sexpr.parse("(" + "\n".join(lines) + ")")
	if text.strip_edges() and list.is_empty(): out.problems.append("The brackets of the rules do not match")
	for item in Sexpr.children(list, "rule"):
		if item.size() > 1: out._add(item)
	return out

func _add(item: Array) -> void:
	var rule := { "name": str(item[1]), "layer": Sexpr.value(item, "layer"), "test": null, "limits": {}, "ignore": Sexpr.value(item, "severity") == "ignore" }
	for c in Sexpr.children(item, "constraint"):
		if c.size() < 2: continue
		var kind := str(c[1])
		if kind not in KNOWN: problems.append("%s: %s is not checked" % [rule.name, kind])
		elif kind == "disallow": rule.limits[kind] = c.slice(2).map(str)
		else:
			var limit := {}
			for l in c.slice(2): if l is Array and l.size() > 1: limit[str(l[0])] = _number(str(l[1]))
			rule.limits[kind] = limit
	var condition := Sexpr.value(item, "condition")
	if condition:
		var words := Array(_token.search_all(condition)).map(func(m): return m.get_string())
		if words.size() <= MOST_WORDS and words.count("(") + words.count("!") <= MOST_DEEP: rule.test = _either(words)
		if words or rule.test == null:
			problems.append("%s: the condition is not understood" % rule.name)
			return
	if rule.limits: rules.append(rule)

static func _number(word: String) -> float:
	var unit := word.lstrip("0123456789.+-")
	var number: float = word.trim_suffix(unit).to_float() * UNITS.get(unit, 1.0)
	return clampf(number, -MOST, MOST) if is_finite(number) else 0.0

# ---- Conditions: ["or", a, b], ["and", a, b], ["not", a], ["==", a, b], ["A", "NetClass"], ["A", "inDiffPair", [...]], a text or a number ----
func _either(words: Array) -> Variant: return _chain(words, "||", "or", _both)
func _both(words: Array) -> Variant: return _chain(words, "&&", "and", _compare)

func _chain(words: Array, sign: String, title: String, part: Callable) -> Variant:
	var out = part.call(words)
	while words and words[0] == sign:
		words.pop_front()
		out = [title, out, part.call(words)]
	return out

func _compare(words: Array) -> Variant:
	var left = _single(words)
	if words and words[0] in ["==", "!=", "<", ">", "<=", ">="]: return [words.pop_front(), left, _single(words)]
	return left

func _single(words: Array) -> Variant:
	if words.is_empty(): return null
	var word: String = words.pop_front()
	if word == "!": return ["not", _single(words)]
	if word == "(":
		var inside = _either(words)
		if words: words.pop_front()
		return inside
	if word[0] == "'": return word.substr(1, word.length() - 2)
	if word[0] in "0123456789+-.": return _number(word)
	if not (word.begins_with("A.") or word.begins_with("B.")): return word
	var out := [word[0], word.substr(2)]
	if words and words[0] == "(":
		words.pop_front()
		var with := []
		while words and words[0] != ")":
			var next: String = words.pop_front()
			if next != ",": with.append(next.trim_prefix("'").trim_suffix("'"))
		words.pop_front()
		out.append(with)
	return out

## A condition can also be only a text or a number, which is never true.
func _fits(test: Variant, board: PcbBoard, a: Dictionary, b: Dictionary) -> bool: return is_same(_value(test, board, a, b), true)

func _value(test: Variant, board: PcbBoard, a: Dictionary, b: Dictionary) -> Variant:
	if not test is Array: return test
	match test[0]:
		"or": return _fits(test[1], board, a, b) or _fits(test[2], board, a, b)
		"and": return _fits(test[1], board, a, b) and _fits(test[2], board, a, b)
		"not": return not _fits(test[1], board, a, b)
		"A", "B": return board.fact(a if test[0] == "A" else b, test[1], test[2] if test.size() > 2 else [])
	var left = _value(test[1], board, a, b)
	var right = _value(test[2], board, a, b)
	if left == null or right == null: return false
	if left is String or right is String:
		var same: bool = str(left).matchn(str(right)) or str(right).matchn(str(left))
		return same == (test[0] == "==") if test[0] in ["==", "!="] else false
	if left is bool or right is bool: return (bool(left) == bool(right)) == (test[0] == "==")
	match test[0]:
		"==": return is_equal_approx(left, right)
		"!=": return not is_equal_approx(left, right)
		"<": return left < right
		">": return left > right
		"<=": return left <= right
	return left >= right

## { min, opt, max } of the last rule that fits these two, or { }. A track or pad alone has no second one.
func limit(kind: String, board: PcbBoard, a: Dictionary, b := {}) -> Variant:
	for k in range(rules.size() - 1, -1, -1):
		var rule: Dictionary = rules[k]
		if not rule.limits.has(kind) or not _on_layer(rule.layer, a, b): continue
		if rule.test == null or _fits(rule.test, board, a, b) or b and _fits(rule.test, board, b, a): return {} if rule.ignore else rule.limits[kind]
	return {}

# ---- For the routers, see RuleTable ----
const AREA_FACTS := ["intersectsarea", "enclosedbyarea", "insidearea"]
const LAYER_FACTS := ["layer", "existsonlayer"]

## What the conditions ask: { leaves: single questions, areas: names, layers: does the layer matter }
func asked() -> Dictionary:
	var out := { "leaves": [], "areas": [], "layers": false }
	for rule in rules:
		if rule.layer: out.layers = true
		_ask(rule.test, out)
	return out

static func _ask(test: Variant, out: Dictionary) -> void:
	if not test is Array: return
	if test[0] in ["or", "and", "not"]:
		for t in test.slice(1): _ask(t, out)
		return
	for fact in [test] if test[0] in ["A", "B"] else test.slice(1).filter(func(t): return t is Array):
		var name := str(fact[1]).to_lower() if fact[0] in ["A", "B"] else ""
		if name in LAYER_FACTS: out.layers = true
		if name in AREA_FACTS:
			if fact.size() > 2 and fact[2]: out.areas.append(fact[2][0])
			return
	if test not in out.leaves: out.leaves.append(test)

## What this copper answers. Between two pieces of copper that answer the same, no rule makes a difference.
func answers(leaf: Array, board: PcbBoard, i: Dictionary) -> Array:
	var facts: Array = [] if leaf[0] in ["A", "B"] else leaf.slice(1).filter(func(t): return t is Array)
	if facts.size() < 2: return [_value(leaf, board, i, i)]
	return facts.map(func(t): return _value(t, board, i, i))

# ---- Sizes of an area, set in its panel. Each rule is one line, so that it can be replaced ----
const AREA := ["clearance", "track", "via", "drill"]
static func _area_line(area: String, what: String) -> String: return "(rule \"Area %s: %s\" " % [area, what]

## { clearance, track, via, drill } as far as they are set, in mm.
static func area_sizes(text: String, area: String) -> Dictionary:
	var out := {}
	var found := read(text).rules.filter(func(r): return r.name.begins_with("Area %s: " % area))
	for r in found:
		for pair in [["clearance", "clearance"], ["track_width", "track"], ["via_diameter", "via"], ["hole_size", "drill"]]: if r.limits.has(pair[0]): out[pair[1]] = r.limits[pair[0]].get("min", 0.0)
	return out

## The text with other sizes for this area. 0 or nothing: as on the rest of the board.
static func with_area(text: String, area: String, sizes: Dictionary) -> String:
	var lines := Array(text.split("\n")).filter(func(l): return not l.begins_with("(rule \"Area %s: " % area))
	while lines and lines[-1] == "": lines.pop_back()
	var place := "A.intersectsArea('%s')" % area
	if sizes.get("clearance", 0.0) > 0: lines.append("%s(condition \"%s && B.intersectsArea('%s')\") (constraint clearance (min %smm)))" % [_area_line(area, "distance"), place, area, sizes.clearance])
	if sizes.get("track", 0.0) > 0: lines.append("%s(condition \"A.Type == 'Track' && %s\") (constraint track_width (min %smm) (opt %smm)))" % [_area_line(area, "tracks"), place, sizes.track, sizes.track])
	var via := ""
	if sizes.get("via", 0.0) > 0: via += " (constraint via_diameter (min %smm) (opt %smm))" % [sizes.via, sizes.via]
	if sizes.get("drill", 0.0) > 0: via += " (constraint hole_size (min %smm) (opt %smm))" % [sizes.drill, sizes.drill]
	if sizes.get("via", 0.0) > sizes.get("drill", 0.0) and sizes.get("drill", 0.0) > 0: via += " (constraint annular_width (min %smm))" % snappedf((sizes.via - sizes.drill) / 2, 0.001)
	if via: lines.append("%s(condition \"A.Type == 'Via' && A.Via_Type != 'Micro' && %s\")%s)" % [_area_line(area, "vias"), place, via])
	return "\n".join(lines) + ("\n" if lines else "")

func has(kind: String) -> bool: return rules.any(func(r): return r.limits.has(kind))

static func _on_layer(name: String, a: Dictionary, b: Dictionary) -> bool:
	var layers: int = a.get("layers", 0) & (b.layers if b else PcbLayers.EVERY)
	match name:
		"": return true
		"outer": return layers & PcbBoard.BOTH != 0
		"inner": return layers & ~PcbBoard.BOTH != 0
	return layers & PcbLayers.bit(name) != 0

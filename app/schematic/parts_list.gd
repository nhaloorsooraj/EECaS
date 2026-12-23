class_name PartsList
## What is needed to build the circuit: equal parts on one line, as KiCad's bill of materials.

## [{ count, refs, value, name, footprint }], sorted by reference. The board knows the footprints.
static func make(sheet: Sheet, board: PcbBoard) -> Array:
	var groups := {}
	var real := CircuitSync.real_parts(sheet)
	var refs := real.keys()
	refs.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	var seen := {}
	for own in refs:
		var part: PartNode = real[own]
		var ref := part.package_ref()
		if seen.has(ref): continue         # another unit of the same chip
		seen[ref] = true
		var footprint: String = board.parts.get(ref, {}).get("footprint", "")
		var line: Dictionary = groups.get_or_add([part.package(), _value(part), footprint], { "count": 0, "refs": [], "value": _value(part), "name": part.part_name, "footprint": footprint })
		line.count += 1
		line.refs.append(ref)
	return groups.values()

## What is shown while the circuit runs, such as ON or an angle, is not a value.
static func _value(part: PartNode) -> String:
	if part is KicadPart: return part.value
	if part is CustomPart and part.behaviour not in ["Resistor", CustomPart.MODEL]: return part.part_name
	if part is CustomPart and part.behaviour == CustomPart.MODEL and (part.state.get("text") or part.state.get("error")): return part.part_name
	return part.part_name if "closed" in part else part.value_text()

static func to_csv(lines: Array) -> String:
	var out := "Quantity,References,Value,Part,Footprint\r\n"
	for l in lines: out += ",".join([str(l.count), ", ".join(l.refs), l.value, l.name, l.footprint].map(_cell)) + "\r\n"
	return out

static func _cell(text: String) -> String: return "\"%s\"" % text.replace("\"", "\"\"") if RegEx.create_from_string("[\",\\r\\n]").search(text) else text

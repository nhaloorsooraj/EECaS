class_name PinTable
## Reads the pins of a part from text: a table copied from a datasheet, or a CSV file.
##
## One pin per line: number, name, then anything. Columns may be split by tabs, commas, | or spaces.
## Also understood: name before number, ranges ("7-14  DB0-DB7"), no numbers at all, all names on one line,
## and columns that say Left, Right, Top or Bottom, or a role such as "5 V out".

const SIDES := ["left", "right", "top", "bottom"]
const HEADERS := ["pin", "pin no", "pin no.", "pin number", "pin name", "no", "no.", "#", "number", "name", "symbol", "signal"]
const NAMES := {
	"Ground": ["GND", "VSS", "AGND", "DGND", "PGND", "GROUND", "0V"],
	"Supply": ["VCC", "VDD", "VIN", "V+", "VBAT", "VDDA", "3V3", "3.3V", "5V", "+5V", "+3.3V", "PWR"],
	"SDA": ["SDA", "SDI"], "SCL": ["SCL", "SCK", "SCLK"], "RS": ["RS"], "RW": ["RW", "R/W", "WR"], "E": ["E", "EN", "ENABLE"],
	"A": ["A", "ANODE", "+"], "B": ["B", "K", "CATHODE", "-"], "Output": ["OUT", "OUTPUT", "AO", "AOUT", "VOUT", "SIG"],
}

static func parse(text: String) -> Array[Dictionary]:
	var pins: Array[Dictionary] = []
	var lines := Array(text.split("\n")).filter(func(l): return l.strip_edges() != "")
	if lines.size() == 1 and _number(_cells(lines[0])) < 0: lines = Array(_cells(lines[0]))
	for line: String in lines:
		var cells := _cells(line)
		if cells.is_empty() or cells[0].to_lower() in HEADERS: continue
		var at := _number(cells)
		var number := cells[at] if at >= 0 else ""
		if at >= 0: cells.remove_at(at)
		if cells.is_empty(): continue
		var side := -1
		var role := ""
		for c in cells.slice(1):
			if c.to_lower() in SIDES: side = SIDES.find(c.to_lower())
			for r: String in CustomPart.ROLES: if c.to_lower() == r.to_lower() and c.length() > 2: role = r
		for one in _expand(number, cells[0]):
			var guess := guess_role(one[1], " ".join(cells.slice(1)))
			pins.append({ "number": one[0] if one[0] else str(pins.size() + 1), "name": one[1], "side": side,
				"role": guess if role == "" or guess.ends_with("V out") else role })
	return pins

static func guess_role(pin_name: String, description := "") -> String:
	var names := [pin_name.to_upper()] + Array(pin_name.to_upper().split("/"))
	for role: String in NAMES:
		for n: String in names:
			if n not in NAMES[role]: continue
			if role == "Supply" and description.containsn("output"): return "3.3 V out" if "3" in n else "5 V out"
			return role
	var data := _match("^DB?([0-7])$", pin_name.to_upper())
	return "D" + data.get_string(1) if data else "Signal"

## Gives every pin a side. With "Both sides" the right-hand pins count upwards, as on a chip.
static func arrange(pins: Array[Dictionary], layout: String) -> Array[Dictionary]:
	var half := ceili(pins.size() / 2.0)
	for i in pins.size(): pins[i].side = { "Left": 0, "Right": 1, "Top": 2, "Bottom": 3 }.get(layout, 0 if i < half else 1)
	if layout != "Both sides": return pins
	var right := pins.slice(half)
	right.reverse()
	return pins.slice(0, half) + right

static func _cells(line: String) -> PackedStringArray:
	var cells := PackedStringArray()
	for mark in ["\t", "|", ";", ",", "  ", " "]:
		if mark not in line.strip_edges(): continue
		for c in line.split(mark, false):
			var cell := c.strip_edges().trim_prefix('"').trim_suffix('"')
			if cell: cells.append(cell)
		return cells
	cells.append(line.strip_edges())
	return cells

## Index of the pin number: the first or second cell, or -1.
static func _number(cells: PackedStringArray) -> int:
	for i in mini(2, cells.size()):
		if _match("^(?i)(pin ?|#)?\\d{1,3}[.)]?( ?(-|–|~|to) ?\\d{1,3})?$", cells[i]): return i
	return -1

## Turns "7-14", "DB0-DB7" into eight pins.
static func _expand(number: String, pin_name: String) -> Array:
	var n := _match("(\\d+) ?(?:-|–|~|to) ?(\\d+)", number)
	if not n: return [[_match("\\d+", number).get_string() if number else "", pin_name]]
	var p := _match("^(.*?)(\\d+) ?(?:-|–|~|to) ?\\D*?(\\d+)$", pin_name)
	var first := int(n.get_string(1))
	var out := []
	for i in clampi(int(n.get_string(2)) - first + 1, 1, 100):
		var step := 1 if not p or int(p.get_string(3)) >= int(p.get_string(2)) else -1
		out.append([str(first + i), p.get_string(1) + str(int(p.get_string(2)) + i * step) if p else pin_name])
	return out

static func _match(pattern: String, text: String) -> RegExMatch: return RegEx.create_from_string(pattern).search(text)

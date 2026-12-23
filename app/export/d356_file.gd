class_name D356File
## Writes the pads, vias and nets of a board as IPC-D-356A, with which a factory tests bare boards. A line has fixed columns; lengths are in 1/10000 inch.

static func text(board: PcbBoard, title: String) -> String:
	var stack := PcbLayers.list(board.copper())
	var names := _names(board)
	var rows := []
	for i in board.items:
		if i.kind == "track": continue
		var pad: Dictionary = i.get("pad", {})
		var on := stack.filter(func(l): return i.layers & l)
		var whole: bool = on.size() == stack.size() or i.drill > 0 and i.kind == "pad"
		if on.is_empty() and not whole: continue
		var first := 0 if whole else stack.find(on[0]) + 1
		var last := 0 if whole else stack.find(on[-1]) + 1
		var access := 0 if whole else last if first > 1 and last == stack.size() else first
		var buried: bool = i.kind == "via" and not whole
		var net: String = names.get(board.net_name(i), "N/C")
		var number: String = i.number if i.kind == "pad" else ""
		var head := "%-14s   %-6s%s%-4s" % [net, (i.ref if i.kind == "pad" else "VIA").left(6), "-" if number else " ", number.left(4)]
		var at: Vector2 = i.at
		var place := "X%sY%s" % [_wide(at.x - board.rules.origin[0]), _wide(board.rules.origin[1] - at.y)]
		var size := Vector2(i.shape.r * 2, 0) if pad.is_empty() else Vector2(pad.size[0], 0 if pad.shape == "circle" else pad.size[1])
		var turned := 0 if pad.is_empty() or pad.shape == "circle" else roundi(fposmod(-pad.angle - board.parts[i.ref].angle, 360)) % 360
		var kind := "307" if buried else "367" if pad.get("plain") else "317" if i.drill > 0 else "327"
		var hole := "D%04d%s" % [_tenth(i.drill), "U" if pad.get("plain") else "P"] if i.drill > 0 else "      "
		var full := "X%04dY%04dR%03d" % [_tenth(size.x), _tenth(size.y), turned]
		# A pad has no solder mask over it where it has copper. 1: the front is covered, 2: the back.
		var mask := 3 if i.kind == "via" else 0 if i.drill > 0 else 2 if i.layers & PcbBoard.FRONT else 1
		rows.append([net, "%s%s%s%sA%02d%s%s S%d%s" % [kind, head, "M" if number == "" else " ", hole, access, place, " ".repeat(14) if buried else full, mask, "L%02dL%02d" % [first, last] if buried else "      "]])
		if buried and (first == 1 or last == stack.size()): rows.append([net, "027%s       A%02d%s%s S%d      " % [head, access, place, full, mask]])
	rows.sort_custom(func(a, b): return a[0] < b[0] if a[0] != b[0] else a[1] < b[1])
	var out := ["P  JOB   " + title, "P  CODE  00", "P  UNITS CUST 0", "P  arrayDim   N", "P  VER   IPC-D-356A", "P  IMAGE PRIMARY"]
	for net in names: if names[net] != net.to_upper(): out.append("P  NNAME%-5s %s" % [names[net], _plain(net).right(58)])
	out.append_array(rows.map(func(r): return r[1]))
	out.append("999")
	return "\n".join(out.map(func(l): return "%-80s" % l)) + "\n"

## A net name has 14 letters at most there, and no small ones. Others get a short name, which is explained at the top.
static func _names(board: PcbBoard) -> Dictionary:
	var all := {}
	for i in board.items: all[board.net_name(i)] = true
	for net in all.keys(): if net == "" or net.begins_with("unconnected-("): all.erase(net)
	var used := {}
	for net in all: used[_plain(net).to_upper()] = used.get(_plain(net).to_upper(), 0) + 1
	var out := {}
	var n := 0
	for net in all:
		var short := _plain(net).to_upper()
		if short.length() > 14 or used[short] > 1 or short == "N/C":
			while used.has("M%04d" % n): n += 1
			short = "M%04d" % n
			n += 1
		out[net] = short
	return out

static func _plain(text: String) -> String:
	var out := ""
	for c in text: out += c if c.unicode_at(0) > 32 and c.unicode_at(0) < 127 else "?"
	return out

static func _tenth(mm: float) -> int: return mini(roundi(mm / 0.00254), 9999)
static func _wide(mm: float) -> String: return "%+07d" % clampi(roundi(mm / 0.00254), -999999, 999999)

class_name Numbering
## Gives the parts new numbers in the order they stand on the sheets, as KiCad's Annotate does.

## Parts this close to each other are in one row or column.
const ROW := 40.0

## Old reference -> new one, without those that stay. `step`: 0 counts on over all sheets, 100 starts sheet 2 at 201.
## `only`: names of the parts to number, or empty for all.
static func plan(sheet: Sheet, by_column: bool, step := 0, only := []) -> Dictionary:
	var found := {}          # reference -> [page, place, prefix]
	var taken := {}
	for part: PartNode in CircuitSync.real_parts(sheet).values():
		var ref := part.package_ref()
		if only and String(part.name) not in only and ref not in only: taken[ref] = true
		var at := part.position
		var page := sheet.page_of(at)
		at.x -= page * sheet.pitch
		var rank := [roundf(at.x / ROW), roundf(at.y / ROW), at.y] if by_column else [roundf(at.y / ROW), roundf(at.x / ROW), at.x]
		var place := [page] + rank
		if not found.has(ref) or place < found[ref][0]: found[ref] = [place, prefix_of(ref)]
	var order := found.keys().filter(func(r): return not taken.has(r))
	order.sort_custom(func(a, b): return found[a][0] < found[b][0])
	var next := {}
	var out := {}
	for ref in order:
		var prefix: String = found[ref][1]
		var key := [prefix, found[ref][0][0] if step else 0]
		var n: int = next.get(key, (key[1] + 1) * step + 1 if step else 1)
		while taken.has(prefix + str(n)): n += 1
		next[key] = n + 1
		taken[prefix + str(n)] = true
		if ref != prefix + str(n): out[ref] = prefix + str(n)
	return out

static func prefix_of(ref: String) -> String: return ref.rstrip("0123456789?")

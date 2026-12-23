class_name FootprintFile
## Writes a footprint as KiCad's .kicad_mod file. One that came from such a file keeps all that is not known here: its 3D model, zones and more.

const KINDS := { "through_hole": "Through hole", "smd": "Surface", "": "Other" }
## What a pad of a file keeps when it is made anew.
const OF_PAD := ["pinfunction", "pintype", "property", "die_length", "solder_mask_margin", "solder_paste_margin", "solder_paste_margin_ratio", "thermal_bridge_width", "thermal_bridge_angle", "thermal_gap", "teardrops", "tenting", "remove_unused_layers", "keep_end_layers"]

## `f` is { name, about, tags, kind, pads, art, source }. Its texts are in `art`: "REF**" is the reference.
static func text(f: Dictionary) -> String:
	var item := Sexpr.parse(f.get("source", ""))
	if item.is_empty():
		item = [&"footprint", f.name, [&"version", &"20241229"], [&"generator", "eecas"], [&"layer", "F.Cu"]]
	if _is_old(item):      # KiCad reads arcs in another way there
		KicadBoardWriter.drop(item, "version")
		item.insert(2, [&"version", &"20241229"])
		for d in f.art: if d.shape == "arc": d.erase("sum")
	item[0] = &"footprint"
	item[1] = f.name
	for pair in [["descr", f.about], ["tags", f.tags]]:
		if pair[1]: KicadBoardWriter.put(item, pair[0], [pair[1]])
		else: KicadBoardWriter.drop(item, pair[0])
	var kind := Sexpr.child(item, "attr")
	if kind.size() > 1 and str(kind[1]) in KINDS: kind.remove_at(1)
	if kind.is_empty() and f.kind:
		kind = [&"attr"]
		item.append(kind)
	if f.kind: kind.insert(1, StringName(f.kind))
	var things := {}
	for d in f.pads + f.art + f.get("keeps", []): if d.has("id"): things[d.id] = d
	var out := []
	for i in item:
		if not _is_known(i):
			if not Sexpr.is_list(i, "attr") or i.size() > 1: out.append(i)
			continue
		var id := KicadBoard.id_of(i)
		if id not in f.known: out.append(i)
		elif things.has(id): out.append(_changed(i, things[id]))
		things.erase(id)
	for d in f.pads + f.art + f.get("keeps", []): if not d.has("id") or things.has(d.id): out.append(_new(d))
	return Sexpr.write(out) + "\n"

static func _is_old(item: Array) -> bool: return Sexpr.value(item, "version").to_int() <= 20210925

## Texts that are not shown stay as they are.
static func _is_known(i: Variant) -> bool:
	if not i is Array or i.is_empty(): return false
	if str(i[0]) == "property" or str(i[0]) == "fp_text": return Sexpr.child(i, "at") and not Sexpr.has_flag(i, "hide") and not Sexpr.has_flag(Sexpr.child(i, "effects"), "hide")
	return str(i[0]) == "pad" or str(i[0]) == "zone" and Sexpr.child(i, "keepout") or str(i[0]).begins_with("fp_")

static func _changed(old: Array, d: Dictionary) -> Array:
	if d.get("sum") == sum(d): return old
	if d.has("keepout"):
		KicadBoardWriter.put_area(old, d, PcbLayers.EVERY, 0.0)
		return old
	if not d.has("drill"):
		if str(old[0]) == "pad": return _new(d)      # it was a pad with paste only, which is a drawing here
		KicadBoardWriter._put_drawing(old, d)
		return old
	var new := _new(d)
	for key in OF_PAD: if Sexpr.child(old, key): new.append(Sexpr.child(old, key))
	return new

static func _new(d: Dictionary) -> Array:
	var item: Array
	if d.has("keepout"):
		item = [&"zone"]
		KicadBoardWriter.put_area(item, d, PcbLayers.EVERY, 0.0)
		KicadBoardWriter.put(item, "uuid", [Sexpr.new_id()])
		return item
	if d.has("drill"): item = KicadBoardWriter._pad(d)
	elif d.get("role"): item = [&"property", d.role, ""]
	else: item = [StringName("fp_" + d.shape)] + ([&"user"] if d.shape == "text" else [])
	if not d.has("drill"): KicadBoardWriter._put_drawing(item, d)
	KicadBoardWriter.put(item, "uuid", [Sexpr.new_id()])
	return item

static func sum(d: Dictionary) -> int:
	var plain := d.duplicate()
	plain.erase("sum")
	return KicadBoardWriter.sum(plain)

## The things of a footprint for the editor: { name, about, tags, kind, pads, art, source }.
static func open(f: Dictionary) -> Dictionary:
	var list := Sexpr.parse(f.get("source", ""))
	var kind := Sexpr.child(list, "attr")
	var out := { "name": f.name, "about": Sexpr.value(list, "descr"), "tags": Sexpr.value(list, "tags"), "source": f.get("source", ""), "pads": f.pads.duplicate(true), "art": f.get("art", []).duplicate(true), "keeps": f.get("keeps", []).duplicate(true),
		"kind": str(kind[1]) if kind.size() > 1 and str(kind[1]) in KINDS else "" if list else "through_hole" if f.pads.any(func(p): return p.drill > 0) else "smd" }
	for line in f.silk: for k in line.size() - 1: out.art.append({ "layer": "F.SilkS", "shape": "line", "p": [line[k], line[k + 1]], "width": 0.15 })
	for t in f.get("texts", []):
		var d: Dictionary = t.duplicate(true)
		if d.text == "${REFERENCE}": d.text = "REF**"
		out.art.append(d)
	if list.is_empty(): out.art.append_array(_names(f.name, PcbBoard.bounds_of(f)))
	for d in out.pads + out.art + out.keeps: if d.has("id"): d.sum = sum(d)
	out.known = (out.pads + out.art + out.keeps).filter(func(d): return d.has("id")).map(func(d): return d.id)      # anything else in the file stays as it is
	return out

static func empty() -> Dictionary:
	return { "name": "", "about": "", "tags": "", "kind": "through_hole", "source": "", "known": [], "keeps": [], "pads": [], "art": _names("", Rect2(-2, -2, 4, 4)) }

static func _names(title: String, area: Rect2) -> Array:
	var text := { "shape": "text", "size": [1.0, 1.0], "pen": 0.15, "angle": 0.0, "align": [0, 0], "mirror": false, "italic": false }
	return [text.merged({ "layer": "F.SilkS", "text": "REF**", "role": "Reference", "p": [[0.0, snappedf(area.position.y - 1.25, 0.01)]] }),
		text.merged({ "layer": "F.Fab", "text": title, "role": "Value", "p": [[0.0, snappedf(area.end.y + 1.25, 0.01)]] })]

## The file of a footprint as it is on a board that came from KiCad, "" if the board has none.
static func from_board(board: PcbBoard, ref: String) -> String:
	var id: String = board.parts[ref].get("id", "#")
	var at := board.source.find("(uuid \"%s\")" % id)
	if at < 0: return ""
	var start := board.source.rfind("\n\t(footprint", at)
	var end := board.source.find("\n\t)", at)
	if start < 0 or end < 0: return ""
	var item := Sexpr.parse(board.source.substr(start, end + 3 - start))
	var place := Sexpr.child(item, "at")
	KicadBoardWriter._place_part(item, { "at": PcbBoard.arr(Sexpr.vec(place)), "angle": str(place[3]).to_float() if place.size() > 3 else 0.0, "back": Sexpr.value(item, "layer") == "B.Cu" }, { "at": [0.0, 0.0], "angle": 0.0, "back": false })
	for key in ["at", "uuid", "path", "sheetname", "sheetfile", "locked"]: KicadBoardWriter.drop(item, key)
	for i in item:
		if Sexpr.is_list(i, "pad"): for key in ["net", "pinfunction", "pintype"]: KicadBoardWriter.drop(i, key)
		if Sexpr.is_list(i, "property") and str(i[1]) == "Reference": i[2] = "REF**"
	item[1] = str(item[1]).get_slice(":", str(item[1]).count(":"))
	return Sexpr.write(item)

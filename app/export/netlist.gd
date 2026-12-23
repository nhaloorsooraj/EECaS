class_name Netlist
## The netlist in KiCad's format, for KiCad's board editor and other programs.

static func text(sheet: Sheet, board: PcbBoard, source: String) -> String:
	sheet.trace_nets()
	var design := [&"design", [&"source", source], [&"date", Time.get_datetime_string_from_system()], [&"tool", "EECaS"]]
	for i in sheet.pages.size():
		var b := TitleBlock.read(sheet, i)
		var block := [&"title_block"]
		for f in ["title", "company", "rev", "date"]: block.append([StringName(f), b[f]])
		block.append([&"source", sheet.info(i).get("file", source)])
		for n in range(1, 10): block.append([&"comment", [&"number", str(n)], [&"value", b["comment%d" % n]]])
		design.append([&"sheet", [&"number", str(i + 1)], [&"name", _scope(sheet, i)], [&"tstamps", "/" + str(i)], block])
	var parts := [&"components"]
	var kinds := [&"libparts"]
	var nets := {}           # name -> nodes
	var codes := {}          # number of the net -> name
	var seen := {}
	var free := {}
	for n: Note in sheet.notes(): if n.is_no_connect(): free[Sheet._key(n.position)] = true
	var classes := NetClasses.of(sheet)
	var real := CircuitSync.real_parts(sheet)
	var refs := real.keys()
	refs.sort_custom(func(a, b): return a.naturalnocasecmp_to(b) < 0)
	for own in refs:
		var part: PartNode = real[own]
		var ref := part.package_ref()
		var id: Array = [part.lib_id.get_slice(":", 0) if ":" in part.lib_id else "", part.part_name] if part is KicadPart else ["Workbench", part.part_name]
		if not seen.has(ref):
			seen[ref] = true
			parts.append(_component(sheet, part, ref, id, board))
		if not seen.has(id):
			seen[id] = true
			kinds.append([&"libpart", [&"lib", id[0]], [&"part", id[1]], [&"description", part.description], [&"pins"] + part.pins.values().map(func(p):
				return [&"pin", [&"num", _number(p)], [&"name", _name(p)], [&"type", _type(p)]])])
		for pin: Pin in part.pins.values():
			var title := sheet.net_title(pin.net)
			var alone := title == "not connected"
			if alone: title = "unconnected-(%s-%s-Pad%s)" % [ref, _name(pin), _number(pin)]
			codes[title] = pin.net
			var kind := _type(pin) + ("+no_connect" if alone and free.has(Sheet._key(pin.sheet_position())) else "")
			for number in _number(pin).split(","):
				nets.get_or_add(title, []).append([&"node", [&"ref", ref], [&"pin", number.strip_edges()], [&"pinfunction", _name(pin)], [&"pintype", kind]])
	var list := [&"nets"]
	var names := nets.keys()
	names.sort()
	for i in names.size(): list.append([&"net", [&"code", str(i + 1)], [&"name", names[i]], [&"class", classes.get(codes[names[i]], NetClasses.DEFAULT)]] + nets[names[i]])
	return Sexpr.write([&"export", [&"version", "E"], design, parts, kinds, [&"libraries"], list]) + "\n"

static func _component(sheet: Sheet, part: PartNode, ref: String, id: Array, board: PcbBoard) -> Array:
	var footprint: String = part.footprint if part is KicadPart else board.parts.get(ref, {}).get("footprint", "")
	var value := PartsList._value(part)
	var out := [&"comp", [&"ref", ref], [&"value", value if value else "~"]]
	if footprint: out.append([&"footprint", footprint])
	var fields := [&"fields"]
	if part is KicadPart: for n in part.props: if n not in ["Reference", "Value", "Footprint"]: fields.append([&"field", [&"name", n], str(part.props[n].value)])
	out.append_array([fields, [&"libsource", [&"lib", id[0]], [&"part", id[1]], [&"description", part.description]],
		[&"sheetpath", [&"names", _scope(sheet, sheet.page_of(part.position))], [&"tstamps", "/"]], [&"tstamps", part.uuid if part is KicadPart else ""]])
	return out

static func _scope(sheet: Sheet, page: int) -> String: return sheet.info(page).get("scope", "/" if page == 0 else "/%s/" % sheet.pages[page])
static func _number(pin: Pin) -> String: return pin.number if pin.number else String(pin.name)
static func _name(pin: Pin) -> String: return pin.net_label if pin.net_label else pin.label if pin.label else String(pin.name)
static func _type(pin: Pin) -> String: return pin.type if pin.type else KicadWriter.KINDS.get(ElectricalCheck.kind(pin), "passive")

class_name SheetText
## All text on the sheets, for find and replace and for the table of fields.

## [{ item, field, label, text, fixed }]. `fixed` cannot be replaced.
static func entries(sheet: Sheet, with_pins := false) -> Array:
	var out := []
	for item in sheet.items():
		var real: bool = item is PartNode and CircuitSync.is_real(item)
		if real: out.append({ "item": item, "field": "name", "label": "Reference", "text": item.package_ref(), "fixed": false })
		if real: out.append({ "item": item, "field": "part_name", "label": "Part", "text": item.part_name, "fixed": true })
		if item.has_method("fields"): for f in item.fields():
			if f.type not in [TYPE_STRING, TYPE_INT, TYPE_FLOAT] or f.hint == PROPERTY_HINT_ENUM and f.type != TYPE_STRING: continue
			out.append({ "item": item, "field": f.name, "label": f.get("label", f.name.capitalize()), "text": str(item.get(f.name)), "fixed": f.hint == PROPERTY_HINT_ENUM })
		if item is SheetBlock: for p in item.ports: out.append({ "item": item, "field": "", "label": "Sheet pin", "text": p.name, "fixed": true })
		if with_pins and real: for pin: Pin in item.pins.values():
			out.append({ "item": item, "field": "", "label": "Pin", "text": "%s %s" % [pin.number, pin.label if pin.label else pin.net_label], "fixed": true })
	return out

static func pattern(what: String, match_case: bool, whole: bool) -> RegEx:
	var text := RegEx.create_from_string("([\\\\^$.|?*+()\\[\\]{}\\-/])").sub(what, "\\$1", true)
	if whole: text = "(?<!\\w)%s(?!\\w)" % text
	return RegEx.create_from_string(("" if match_case else "(?i)") + text)

static func replaced(text: String, by: RegEx, with: String) -> String: return by.sub(text, with.replace("\\", "\\\\").replace("$", "$$"), true)

## Sets a field of a part from text.
static func put(item: Node2D, field: String, text: String) -> void:
	item.set(field, type_convert(text, typeof(item.get(field))))
	item.refresh()

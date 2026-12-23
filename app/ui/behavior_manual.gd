class_name BehaviorManual
extends Window
## Shows a manual in a window of its own: chapters on the left, text on the right.
## A manual is a Markdown file, or a folder of them that are read in the order of their names.

signal example_chosen(example: Dictionary)

const FILE := "res://help/behavior_language.md"
const INK := { "head": "840000", "code": "00408a", "note": "005a78", "caution": "b00000", "line": "b8b8b8", "shade": "f1f1ec", "title": "e4e4e0" }

## Read at once. Empty: only when it is opened.
@export_file("*.md") var first := FILE

var examples: Array[Dictionary] = []
var _file := ""
var _sections: Array[Dictionary] = []        # { title, level, text }

func _ready() -> void:
	if first: show_file(first)

func show_file(file: String) -> void:
	if file == _file: return
	_file = file
	_sections.clear()
	examples.clear()
	var parts: Array = [file] if file.get_extension() else Array(DirAccess.get_files_at(file)).filter(func(f): return f.get_extension() == "md").map(func(f): return file.path_join(f))
	for part: String in parts: _read(FileAccess.get_file_as_string(part))
	%Search.clear()
	_list("")
	%Contents.get_root().get_first_child().select(0)

func open(file := FILE, name_of_it := "Behavior Language Handbook") -> void:
	title = name_of_it
	show_file(file)
	if not visible: popup_centered_clamped(Vector2i(980, 760), 0.95)
	else: grab_focus()

## Splits the manual into sections. A chapter is shown as a whole, with its sections below it.
func _read(text: String) -> void:
	var fenced := false
	var before := _sections.size()
	for line in text.replace("\r", "").split("\n"):
		if line.begins_with("```"): fenced = not fenced
		var level := 0 if fenced else 1 if line.begins_with("# ") else 2 if line.begins_with("## ") else 0
		if level: _sections.append({ "title": line.substr(level + 1), "level": level, "lines": PackedStringArray() })
		else: _sections[-1].lines.append(line)
	for s in _sections.slice(before): s.text = _to_bbcode(s.lines)

func _list(search: String) -> void:
	%Contents.clear()
	var root: TreeItem = %Contents.create_item()
	var chapter: TreeItem = root
	for i in _sections.size():
		var s := _sections[i]
		var fits: bool = search == "" or search.to_lower() in (s.title + "\n".join(s.lines)).to_lower()
		if s.level == 1:
			chapter = %Contents.create_item(root)
			chapter.set_metadata(0, i)
			chapter.set_text(0, s.title)
			chapter.set_custom_font(0, theme.get_font("font", "TitleLabel") if theme else %Contents.get_theme_font("font", "TitleLabel"))
		elif fits:
			var item: TreeItem = %Contents.create_item(chapter)
			item.set_metadata(0, i)
			item.set_text(0, s.title)
	if search: for c in root.get_children(): if not c.get_first_child() and not search.to_lower() in "\n".join(_sections[c.get_metadata(0)].lines).to_lower(): c.free()

func _on_search_changed(text: String) -> void:
	_list(text.strip_edges())
	var first: TreeItem = %Contents.get_root().get_first_child()
	if first: (first.get_first_child() if first.get_first_child() and text else first).select(0)
	else: %Text.text = "Nothing found."

## A chapter shows all its sections. A section scrolls there.
func _on_chosen() -> void:
	var index: int = %Contents.get_selected().get_metadata(0)
	var first := index
	while _sections[first].level == 2: first -= 1
	var text := ""
	var line := 0
	%Text.text = ""
	for i in range(first, _sections.size()):
		if i > first and _sections[i].level == 1: break
		if i == index: line = %Text.get_parsed_text().count("\n")
		text = "[font_size=%d][color=#%s][b]%s[/b][/color][/font_size]\n" % [22 if _sections[i].level == 1 else 17, INK.head, _sections[i].title]
		%Text.append_text(("\n" if i > first else "") + text + _sections[i].text)
	await get_tree().process_frame
	%Text.scroll_to_paragraph(line if index > first else 0)

func _on_link(meta: Variant) -> void:
	var target := str(meta)
	if target.begins_with("use:"): example_chosen.emit(examples[target.to_int()])

func _to_bbcode(lines: PackedStringArray) -> String:
	var out := ""
	var i := 0
	while i < lines.size():
		var line := lines[i]
		if line.begins_with("```"):
			var code := PackedStringArray()
			i += 1
			while not lines[i].begins_with("```"):
				code.append(lines[i])
				i += 1
			out += _block("\n".join(code), line.trim_prefix("```"))
		elif line.begins_with("|"):
			var rows := []
			while i < lines.size() and lines[i].begins_with("|"):
				if not lines[i].begins_with("|---"): rows.append(Array(lines[i].trim_prefix("|").trim_suffix("|").split("|")).map(func(c): return c.strip_edges()))
				i += 1
			out += _table(rows)
			continue
		elif line.begins_with("NOTE: "): out += _box("NOTE", line.trim_prefix("NOTE: "), INK.note)
		elif line.begins_with("CAUTION: "): out += _box("CAUTION", line.trim_prefix("CAUTION: "), INK.caution)
		elif line.begins_with("### "): out += "[font_size=15][b]%s[/b][/font_size]\n" % _inline(line.substr(4))
		elif line.begins_with("<") or line.begins_with("!["): pass      # pictures and layout for the web page
		elif line.strip_edges() == "": out += "[font_size=6]\n[/font_size]"
		else:
			# A line that is only broken for the editor goes on in the next one.
			while i + 1 < lines.size() and not _starts_new(lines[i + 1]):
				i += 1
				line += " " + lines[i].strip_edges()
			out += "   •  %s\n" % _inline(line.substr(2)) if line.begins_with("- ") else _inline(line) + "\n"
		i += 1
	return out

static func _starts_new(line: String) -> bool:
	return line.strip_edges() == "" or ["#", "|", "```", "- ", "NOTE: ", "CAUTION: ", "<"].any(func(s): return line.begins_with(s)) or line.get_slice(". ", 0).is_valid_int()

func _block(code: String, kind: String) -> String:
	var safe := code.replace("[", "[lb]")
	var below := ""
	if kind.begins_with("part ") and not example_chosen.get_connections().is_empty():
		below = "[right][font_size=12][url=use:%d]Use this example[/url][/font_size][/right]" % examples.size()
		examples.append({ "pins": kind.trim_prefix("part "), "code": code + "\n" })
	var wide := "[table=1][cell expand=1 border=#%s bg=#%s padding=10,7,10,7]" % [INK.line, "ffffff" if kind == "fig" else INK.shade]
	return "%s[code]%s[/code]%s[/cell][/table]\n" % [wide, safe, below]

func _table(rows: Array) -> String:
	var out := "[table=%d]" % rows[0].size()
	for r in rows.size():
		if r == 0 and rows[0].all(func(c): return c == ""): continue
		for cell in rows[r]:
			out += "[cell border=#%s bg=#%s padding=8,4,8,4]%s[/cell]" % [INK.line, INK.title if r == 0 else "ffffff", ("[b]%s[/b]" % cell) if r == 0 else _inline(cell)]
	return out + "[/table]\n"

func _box(word: String, text: String, color: String) -> String:
	return "[table=1][cell expand=1 border=#%s bg=#ffffff padding=10,5,10,5][color=#%s][b]%s[/b][/color]   %s[/cell][/table]\n" % [color, color, word, _inline(text)]

## `code`, **bold** and *stress*.
static func _inline(text: String) -> String:
	var out := ""
	text = RegEx.create_from_string("\\[([^\\]]+)\\]\\([^)]+\\)").sub(text, "$1", true)      # links to files
	var parts := text.replace("<code>&#124;=</code>", "`|=`").replace("<code>&#124;</code>", "`|`").split("`")
	for i in parts.size():
		var p := parts[i].replace("[", "[lb]")
		if i % 2: out += "[code][color=#%s]%s[/color][/code]" % [INK.code, p]
		else:
			p = RegEx.create_from_string("\\*\\*(.+?)\\*\\*").sub(p, "[b]$1[/b]", true)
			out += RegEx.create_from_string("(?<![\\w*])\\*(\\w[^*]*)\\*").sub(p, "[i]$1[/i]", true)
	return out

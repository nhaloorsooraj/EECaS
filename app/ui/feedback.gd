extends AcceptDialog
## Asks what is wrong or missing, and opens a report with it in the browser. Nothing is sent from here.

# === CONTROL KNOBS ===
## Where reports go. {title} and {text} become what was typed. A web form or mailto:somebody@example.com?subject={title}&body={text} works too.
const ADDRESS := "https://github.com/nhaloorsooraj/EECaS/issues/new?title={title}&body={text}"
const KINDS := ["Bug", "Idea", "Question"]
const MOST := 4000              ## letters: browsers cut longer addresses

func _ready() -> void:
	for k in KINDS: %Kind.add_item(k)
	%Send.pressed.connect(_on_send)
	%Facts.text = facts()

func open() -> void:
	popup_centered()
	%Title.grab_focus()

static func facts() -> String:
	return "EECaS %s, Godot %s, %s %s" % [ProjectSettings.get_setting("application/config/version"), Engine.get_version_info().string, OS.get_name(), OS.get_version()]

func address() -> String:
	var title := "%s: %s" % [%Kind.text, %Title.text.strip_edges()]
	var text := "%s\n\n%s" % [%Text.text.strip_edges().left(MOST), facts()]
	return ADDRESS.format({ "title": title.uri_encode(), "text": text.uri_encode() })

func _on_send() -> void:
	var failed := OS.shell_open(address())
	%Trouble.text = "It could not be opened: " + error_string(failed) if failed else ""
	if not failed: hide()

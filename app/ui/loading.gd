extends Control
## Covers the window while a large project is opened.

const BREATH := 200          ## ms of work between two pictures

var _last := 0

func start(title: String) -> void:
	%Title.text = "Opening %s" % title
	%Step.text = "Reading the files"
	show()

func step(text: String) -> void:
	%Step.text = text
	await get_tree().process_frame
	await get_tree().process_frame

## For long loops: lets the window draw now and then.
func breathe() -> void:
	if Time.get_ticks_msec() - _last < BREATH: return
	await get_tree().process_frame
	_last = Time.get_ticks_msec()

func _input(_event: InputEvent) -> void: if visible: get_viewport().set_input_as_handled()

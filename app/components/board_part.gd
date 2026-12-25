@tool
class_name BoardPart
extends PartNode
## A board with a chip that runs a program: passes pin levels between the sheet and its emulator.

## rp2040, or an AVR chip from AvrChips.
@export_storage var chip := "rp2040"
@export_storage var model := ""
@export_storage var languages := PackedStringArray(["python", "c", "arduino", "asm"])
## Volts of a pin that is high.
@export_storage var logic := 3.3
## Pin -> number in the emulator, see emu_link in engines/api/rp2040emu_api.h.
@export_storage var gpio := {}
## Pin -> channel of the analog converter.
@export_storage var analog := {}
## Pin -> volts that the board supplies.
@export_storage var power := {}
@export_storage var reset_pin := "RUN"
## Number of the pin that the LED on the board is on.
@export_storage var led := 25
## Pins that are the same on the board.
@export_storage var joined := []

# Saved with the circuit. While it is open, the board has the current values.
@export_storage var board_id := 0
## Absolute, or relative to the circuit's folder or the app folder.
@export_storage var firmware := ""
@export_storage var language := "c"
@export_storage var code := {}
@export_storage var breakpoints := {}      ## lines per language

var board: Board
var link := BoardLink.new(self)

func _ready() -> void:
	super()
	board = Board.all.get(board_id)

## A pasted board starts with a copy of the original's firmware and code.
func placed() -> void:
	if language not in languages: language = languages[0]
	board = Board.create(Board.all.get(board_id), self)
	board_id = board.id

func connects() -> Array: return joined

func sources() -> Dictionary:
	var out := power.duplicate()
	for p in pins:
		if "GND" in p: out[p] = 0.0
	out.merge(link.outputs(), true)
	return out

func weak() -> Dictionary: return link.pulls()
func pull_ohms() -> float: return 50000.0
func live_pins() -> Array: return gpio.keys()

func update_part(_dt: float) -> void:
	link.update()
	$Symbol/LEDGlow.visible = link.is_lit(led)

@tool
class_name OwnBoard
extends CustomPart
## A part from the part editor with a processor that runs a program: a bare chip, or a board around one.
## Which pin is which follows from the names: GP5, GPIO5 or IO5 on an RP2040, D5, PD5, A0 or PC0 on an AVR, see AvrChips.

const BASE := preload("res://schematic/own_board.tscn")
const AVR_LANGUAGES := ["c", "arduino", "asm"]
## Behavior -> what is known about its processor.
const CHIPS := {
	"Board with RP2040": { "chip": "rp2040", "languages": ["python", "c", "arduino", "asm"], "led": 25 },
	"Board with ATmega328P": { "chip": "atmega328p", "languages": AVR_LANGUAGES, "led": 13 },
	"Board with ATmega2560": { "chip": "atmega2560", "languages": AVR_LANGUAGES, "led": 13 },
	"Board with ATmega32U4": { "chip": "atmega32u4", "languages": AVR_LANGUAGES, "led": 13 },
	"Board with ATmega1284P": { "chip": "atmega1284p", "languages": AVR_LANGUAGES, "led": 0 },
	"Board with ATtiny85": { "chip": "attiny85", "languages": AVR_LANGUAGES, "led": 1 },
}
## Names in libraries -> behavior. The other boards there have processors that are not emulated.
const NAMES := { "^(RP2040$|RaspberryPi_Pico(?!_?2))": "Board with RP2040", "^(ATmega328P?-|ATmega328P?$|Arduino_UNO_R[23]$|Arduino_Nano_v)": "Board with ATmega328P",
	"^ATmega2560V?(-|$)": "Board with ATmega2560", "^ATmega32U4(-|$)": "Board with ATmega32U4", "^ATmega1284P(-|$)": "Board with ATmega1284P", "^ATtiny85V?(-|$)": "Board with ATtiny85" }
## Other names for a pin of the ATmega328P, as on its Arduino boards.
const ALSO := { "RX": 0, "RXD": 0, "TX": 1, "TXD": 1, "SS": 10, "MOSI": 11, "COPI": 11, "MISO": 12, "CIPO": 12, "SCK": 13, "SDA": 18, "SCL": 19 }

# Saved with the circuit, as in BoardPart.
@export_storage var board_id := 0
@export_storage var firmware := ""
@export_storage var language := "c"
@export_storage var code := {}
@export_storage var breakpoints := {}      ## lines per language

var board: Board
var link := BoardLink.new(self)
var gpio := {}         ## pin -> number in the emulator
var analog := {}       ## pin -> channel of the analog converter
var reset_pin := ""
var chip: String:
	get: return CHIPS[behaviour].chip
var languages: PackedStringArray:
	get: return PackedStringArray(CHIPS[behaviour].languages)
## Volts of a pin that is high: the supply of a bare chip, or what the board makes.
var logic: float:
	get:
		if chip == "rp2040": return 3.3
		var levels := with_role("Supply").map(volts).filter(func(v): return v > 1.6)
		return 3.3 if not with_role("3.3 V out").is_empty() and with_role("5 V out").is_empty() else 5.0 if _has_supply() or levels.is_empty() else levels.min()

static func behavior_for(title: String) -> String:
	for pattern in NAMES: if RegEx.create_from_string(pattern).search(title): return NAMES[pattern]
	return ""

func _ready() -> void:
	super()
	_find_pins()
	board = Board.all.get(board_id)
	var sheet := get_node_or_null("../..") as Sheet
	if not board and sheet and not sheet.schematic: placed()      # the part became a board after it was placed

func placed() -> void:
	if language not in languages: language = languages[0]
	board = Board.create(Board.all.get(board_id), self)
	board.model = "" if chip == "rp2040" else "nano" if chip == "atmega328p" and 6 in analog.values() else AvrChips.ALL[chip].boards.keys()[0]
	board_id = board.id

func arrange() -> void:
	_find_pins()
	super()

func _find_pins() -> void:
	gpio = {}
	analog = {}
	reset_pin = ""
	for p in pins:
		var title: String = pins[p].label if pins[p].label else p
		if roles.get(p, "") in ["Ground", "Supply", "3.3 V out", "5 V out"]: continue
		if reset_pin == "" and RegEx.create_from_string("(?i)(?<![A-Z])(RUN|N?RESET|N?RST)(?![A-Z])").search(title): reset_pin = p
		var n := number_of(title, chip)
		if n < 0: continue
		if chip != "atmega328p" or n < 40: gpio[p] = n
		if chip == "rp2040":
			if n >= 26: analog[p] = n - 26
		elif AvrChips.ALL[chip].analog.has(n): analog[p] = AvrChips.ALL[chip].analog[n]

## The number of a pin in the emulator. 46 and 47 are A6 and A7 of the ATmega328P, which only measure. -1: none.
static func number_of(title: String, on: String) -> int:
	var found := func(pattern: String) -> int:
		var m := RegEx.create_from_string("(?i)(?<![A-Z0-9])" + pattern + "(?![0-9])").search(title)
		return m.get_string(1).to_int() if m else -1
	if on == "rp2040":
		var n: int = found.call("(?:GPIO|GP|IO)_?(\\d+)")
		if n < 0 and title.is_valid_int(): n = title.to_int()
		if n < 0 and found.call("(?:ADC|A)([0-3])") >= 0: n = 26 + found.call("(?:ADC|A)([0-3])")
		return n if n < 30 else -1
	var n := AvrChips.number_of(title, on)
	if n >= 0 or on != "atmega328p": return n
	for word in title.to_upper().replace("~{", "").replace("}", "").split("/"): if ALSO.has(word): return ALSO[word]
	return -1

# ---- In the simulation ----
func simulates() -> bool: return true
## A board makes its own voltages, from USB.
func _has_supply() -> bool: return not (with_role("3.3 V out") + with_role("5 V out")).is_empty() or with_role("Supply").is_empty()
func _runs() -> bool: return _has_supply() or with_role("Supply").any(func(p): return volts(p) > 1.6)

func sources() -> Dictionary:
	var out := super()
	if _has_supply(): for p in with_role("Ground"): out[p] = 0.0
	if _runs(): out.merge(link.outputs(), true)
	return out

func weak() -> Dictionary: return link.pulls() if _runs() else {}
func pull_ohms() -> float: return 50000.0
func live_pins() -> Array: return gpio.keys()

## Pins with the same number are one on the board: A4 and SDA of an Arduino.
func connects() -> Array:
	var out := super()
	var first := {}
	for p in gpio:
		if first.has(gpio[p]): out.append([first[gpio[p]], p])
		else: first[gpio[p]] = p
	return out

func update_part(_dt: float) -> void:
	link.update()
	show_state({ "light": 1.0 if link.is_lit(CHIPS[behaviour].led) else 0.0, "text": "" if _runs() else "no supply" })

func value_text() -> String: return state.text if state.get("text") else super()

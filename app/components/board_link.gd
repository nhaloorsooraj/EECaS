class_name BoardLink
extends RefCounted
## Passes pin levels between a board on the sheet and its emulator. The part has `board`, `gpio`, `analog`, `logic` and `reset_pin`, see BoardPart.

var part: PartNode
var _driven := {}        # pin number -> level last sent to the emulator
var _analog := {}        # ADC channel -> voltage last sent
var _session := -1
var _reset_low := false
var _linked := {}        # pin number -> true: joined to another board

func _init(of: PartNode) -> void: part = of

func outputs() -> Dictionary:
	var out := {}
	if part.board and part.board.emu.is_open:
		var emu: EmuClient = part.board.emu
		for p in part.gpio: if emu.drives(part.gpio[p]): out[p] = part.logic if emu.is_high(part.gpio[p]) else 0.0
	return out

func pulls() -> Dictionary:
	var out := {}
	if part.board and part.board.emu.is_open:
		var emu: EmuClient = part.board.emu
		for p in part.gpio:
			var up := emu.pulls_up(part.gpio[p])
			if up != emu.pulls_down(part.gpio[p]): out[p] = part.logic if up else 0.0
	return out

func update() -> void:
	if not part.board: return
	# A button from the reset pin to GND resets the board, as on a real one.
	var low: bool = part.pins.has(part.reset_pin) and part.volts(part.reset_pin) < 0.5
	if low and not _reset_low: part.board.reset()
	_reset_low = low
	var emu: EmuClient = part.board.emu
	if _session != emu.session + emu.devices_set:
		_session = emu.session + emu.devices_set
		_driven.clear()
		_analog.clear()
	if not emu.is_open: return
	for p in part.gpio: if not _linked.has(part.gpio[p]): _drive(part.gpio[p], part.pins[p].volts if _from_outside(p) else NAN)
	for p in part.analog:
		var volts_in: float = part.pins[p].volts if _from_outside(p) and not is_nan(part.pins[p].volts) else -1.0
		if absf(_analog.get(part.analog[p], -9.0) - volts_in) > 0.002:
			emu.set_analog(part.analog[p], volts_in)
			_analog[part.analog[p]] = volts_in

## The LED on the board, which is at this pin.
func is_lit(led: int) -> bool: return part.board and part.board.emu.is_open and part.board.emu.drives(led) and part.board.emu.is_high(led)

## False if the pin is an output, or only has its own pull resistor.
func _from_outside(p: String) -> bool:
	if not part.gpio.has(p): return true
	var emu: EmuClient = part.board.emu
	var n: int = part.gpio[p]
	return not (emu.drives(n) or part.pins[p].weak and (emu.pulls_up(n) or emu.pulls_down(n)))

func _drive(n: int, volts_in: float) -> void:
	var level := -1 if is_nan(volts_in) else int(volts_in > part.logic / 2)
	if _driven.get(n, -2) != level: part.board.emu.drive_pin(n, level)
	_driven[n] = level

## The pins that are joined to other boards, which exchange levels in their emulator. `levels`: node -> volts from everything else.
func set_linked(linked: Dictionary, levels: Dictionary) -> void:
	_linked = linked
	if not part.board.emu.is_open: return
	for p in part.gpio: if linked.has(part.gpio[p]): _drive(part.gpio[p], levels.get(part.pins[p].node, NAN))

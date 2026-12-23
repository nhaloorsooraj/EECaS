class_name Board
extends RefCounted
## What one board on the sheet runs: its own emulator, firmware, source code and console.
## Undo rebuilds the sheet, so boards live here and the board symbol finds its own by id.

static var all := {}         ## id -> Board
static var _last_id := 0

var id := 0
var emu := EmuClient.new()
var firmware := ""           ## absolute path
var language := "c"
var chip := "rp2040"         ## see BoardPart
var model := ""
var languages := PackedStringArray()
var code := {}               ## source code per language
var breakpoints := {}        ## lines per language, counted from 1
var debugging := false       ## its program was built for that
var console := ""
var _typing: Array = []      # text for the console: [bytes, pause after it]
var _typing_pause := 0.0
var _script := ""            # what MicroPython runs

static func create(from: Board, part: PartNode) -> Board:
	var board := Board.new()
	for p in ["language", "chip", "model", "languages"]: board.set(p, part.get(p))
	if board.chip != "rp2040": board.emu.chip = board.chip
	_last_id += 1
	board.id = _last_id
	all[board.id] = board
	if from:
		board.language = from.language
		board.code = from.code.duplicate()
		board.breakpoints = from.breakpoints.duplicate(true)
		board.debugging = from.debugging
		board.load_firmware(from.firmware)
	return board

static func close_all() -> void:
	for board: Board in all.values(): board.emu.shutdown()
	all.clear()

## Loads firmware, or removes it when path is empty. False if it failed: see emu.last_error.
func load_firmware(path: String) -> bool:
	_typing.clear()
	_script = ""
	console = ""
	firmware = ""
	if path and emu.open_firmware(path): firmware = path
	else: emu.close_firmware()
	send_breakpoints()
	return firmware == path

func send_breakpoints() -> void: emu.set_breakpoints(PackedInt32Array(breakpoints.get(language, []) if debugging else []))

## Starts the emulator again for a board that was deleted and brought back by undo.
func wake() -> void:
	if firmware and not emu.is_open: load_firmware(firmware)

func reset() -> void:
	console = ""
	emu.reset()

## Its emulator started again, see EmuClient.link().
func moved() -> void:
	console = ""
	send_breakpoints()
	if _script: _type_script(1.0)

## Arduino sketches wait for the end of a line, all others for the Enter key.
func send(bytes: PackedByteArray) -> void:
	if language != "arduino":
		for i in bytes.size(): if bytes[i] == 10: bytes[i] = 13
	emu.send_console_bytes(bytes)

func run_python(source: String) -> bool:
	debugging = false
	var micropython := FirmwareBuilder.micropython_uf2_path()
	var boot := 0.04
	if firmware != micropython:
		if not load_firmware(micropython): return false
		boot = 1.0
	_script = source
	_type_script(boot)
	return true

func _type_script(boot: float) -> void:
	_typing_pause = boot
	_typing = [
		[PackedByteArray([3, 3]), 0.06],      # Ctrl-C twice: stop the running script
		[PackedByteArray([5]), 0.06],         # Ctrl-E: paste mode
		[_script.replace("\r\n", "\n").replace("\n", "\r").to_utf8_buffer(), 0.04],
		[PackedByteArray([13, 4]), 0.0],      # Ctrl-D: run it
	]

func is_live() -> bool: return emu.is_open and emu.stopped_reason == ""

## Types waiting text a little at a time, as the serial port would deliver it.
func type_waiting(dt: float) -> void:
	_typing_pause -= dt
	if _typing.is_empty() or _typing_pause > 0: return
	var bytes: PackedByteArray = _typing[0][0]
	send(bytes.slice(0, 32))
	_typing[0][0] = bytes.slice(32)
	_typing_pause = 0.02
	if bytes.size() <= 32: _typing_pause = _typing.pop_front()[1]

func status() -> String:
	if not emu.is_open: return "no firmware"
	if emu.stopped_reason: return "stopped: " + emu.stopped_reason
	return "held by the debugger" if emu.held else "running"

class_name EmuClient
extends RefCounted
## One emulated chip, in a process of bin/emu_bridge.exe that it talks to over pipes.
## Boards that are wired to each other share a process, and run in step there.

class Bridge:
	var pid := -1
	var stdio: FileAccess
	var stderr: FileAccess
	var chips := []            ## WeakRef of each EmuClient, null for a free number
	var chosen := 0            ## the chip that commands are for
	var joins = null           ## the wires between its chips as it knows them, null: tell it again
	var running := false

	func members() -> Array: return chips.filter(func(c): return c != null and c.get_ref()).map(func(c): return c.get_ref())

var _bridge := Bridge.new()
var _chip := 0
var _firmware := ""

var time_us: float = 0.0
var chip := "-"          ## which processor, a name from engines/avr/chips.c. "-": the file tells
var _pins := [[0], [0], [0], [0]]      # levels of the outputs, which are on, pull-ups, pull-downs: 32 pins in each number
var stopped_reason: String = ""
var held := false      ## by the debugger: no time passes
var console_buffer: String = ""
var last_error: String = ""
var is_open: bool = false
var session: int = 0   ## changes on every load or reset
var _reset_at := 0.0     # the emulator counts on over a reset
var devices_set := 0     ## counts the changes of the devices: outside levels must be sent again
var _devices := ""
var _nets := ""
var _inputs := {}
var _devices_session := -1
var _frames := {}

func _ensure_process() -> bool:
	if _is_running(): return true
	var path := Install.program("emu_bridge")
	if not FileAccess.file_exists(path):
		last_error = "Emulator bridge not found: " + path
		return false
	var res := OS.execute_with_pipe(path, [])
	if res.is_empty() or res.get("pid", -1) == -1:
		last_error = "Failed to launch emu_bridge"
		return false
	_bridge = Bridge.new()
	_bridge.pid = res["pid"]
	_bridge.stdio = res["stdio"]
	_bridge.stderr = res["stderr"]
	_bridge.chips = [weakref(self)]
	_chip = 0
	return true

func _is_running() -> bool: return _bridge.pid != -1 and _bridge.stdio != null and OS.is_process_running(_bridge.pid)

func _store(cmd: String) -> void:
	if _bridge.chosen != _chip: _bridge.stdio.store_line("CHIP %d" % _chip)
	_bridge.chosen = _chip
	_bridge.stdio.store_line(cmd)
	_bridge.stdio.flush()

func _send_cmd(cmd: String) -> String:
	if not _ensure_process():
		return "ERR " + last_error
	_store(cmd)
	return _bridge.stdio.get_line()

func open_firmware(fw_path: String) -> bool:
	close_firmware()
	if "\n" in fw_path or "\r" in fw_path:      # the rest would be a command of its own
		last_error = "The name of the program has a line break"
		return false
	var resp := _send_cmd("OPEN %s %s" % [chip, fw_path])
	_bridge.joins = null
	_firmware = fw_path
	if resp == "OK":
		is_open = true
		session += 1
		_reset_at = 0.0
		time_us = 0.0
		_pins = [[0], [0], [0], [0]]
		stopped_reason = ""
		held = false
		console_buffer = ""
		return true
	last_error = resp.substr(4) if resp.begins_with("ERR ") else resp
	is_open = false
	return false

func close_firmware() -> void:
	if _is_running(): _send_cmd("CLOSE")
	_bridge.joins = null
	is_open = false
	stopped_reason = ""
	held = false

func reset() -> void:
	if is_open:
		_send_cmd("RESET")
		session += 1
		_reset_at += time_us
		time_us = 0.0
		stopped_reason = ""
		held = false
		console_buffer = ""

## Runs without waiting, so several Picos run at the same time. Call finish_run() next.
func start_run(us: float) -> void:
	if not is_open or _bridge.running: return
	_store("RUN %.3f" % us)
	_bridge.running = true

func finish_run() -> void:
	if not _bridge.running: return
	_bridge.running = false
	if _bridge.chips.size() == 1: return _read_state()
	for c: EmuClient in _bridge.members(): if c.is_open: c._read_state()

## Puts the chips that are wired to each other in one process. `joins`: [[EmuClient, pin], ...] for each wire.
## Returns the chips that started again for that.
static func link(clients: Array, joins: Array) -> Array:
	var moved := []
	# First who belongs together, through any number of wires, then the moves: else a ring of boards moves for ever.
	var group := {}      # client -> the members of its group, one array for all of them
	for join in joins:
		for end in join:
			var all: Array = group.get_or_add(join[0][0], [join[0][0]])
			var other: Array = group.get_or_add(end[0], [end[0]])
			if is_same(all, other): continue
			all.append_array(other)
			for c in other: group[c] = all
	for c: EmuClient in group: if c._move(group[c][0]._bridge): moved.append(c)
	for c: EmuClient in clients:
		if c._bridge.chips.size() < 2: continue
		var text := PackedStringArray()
		for join in joins:
			if join[0][0]._bridge == c._bridge: text.append("=".join(join.map(func(end): return "%d:%d" % [end[0]._chip, end[1]])))
		if c._bridge.joins == " ".join(text): continue
		c._bridge.joins = " ".join(text)
		c._send_cmd("LINK %d %s" % [c._bridge.chips.size(), c._bridge.joins])
	return moved

func _move(to: Bridge) -> bool:
	if to == _bridge: return false
	shutdown()
	_chip = to.chips.find(null)
	if _chip < 0:
		_chip = to.chips.size()
		to.chips.append(null)
	to.chips[_chip] = weakref(self)
	_bridge = to
	open_firmware(_firmware)
	return true

func _read_state() -> void:
	var resp := _bridge.stdio.get_line()
	if not resp.begins_with("STATE "):
		return
	var parts := resp.split(" ", true, 7)
	if parts.size() < 7:
		return
	time_us = parts[1].to_float() - _reset_at
	for i in 4: _pins[i] = Array(parts[2 + i].split(",")).map(func(s): return s.hex_to_int())
	var st := parts[6].to_int()
	var hex_con := parts[7] if parts.size() > 7 else ""
	var space_idx := hex_con.find(" ")
	if st == 1 and space_idx != -1:
		stopped_reason = hex_con.substr(space_idx + 1)
		hex_con = hex_con.substr(0, space_idx)
	elif st != 1:
		stopped_reason = ""
	held = st == 2
	if hex_con.length() >= 2:
		console_buffer += _decode_hex(hex_con)

func _bit(what: int, pin: int) -> bool: return pin >> 5 < _pins[what].size() and bool(_pins[what][pin >> 5] >> (pin & 31) & 1)
func is_high(pin: int) -> bool: return _bit(0, pin)      ## what it drives, if it does
func drives(pin: int) -> bool: return _bit(1, pin)
func pulls_up(pin: int) -> bool: return _bit(2, pin)
func pulls_down(pin: int) -> bool: return _bit(3, pin)

func drive_pin(pin: int, level: int) -> void:
	if is_open:
		_send_cmd("DRIVE %d %d" % [pin, level])

## Voltage on an ADC input (0 is GP26), or -1 for nothing connected.
func set_analog(channel: int, volts: float) -> void:
	if is_open: _send_cmd("ADC %d %.4f" % [channel, volts])

## Displays wired to this Pico, one per ";". See emu_set_devices in engines/api/rp2040emu_api.h.
func set_devices(lines: String) -> void:
	if not is_open or (_devices == lines and _devices_session == session): return
	if _devices_session != session: _send_cmd("DEVICES ")      # started again: so do the devices
	_devices = lines
	_devices_session = session
	devices_set += 1
	_nets = ""
	_inputs.clear()
	_frames.clear()
	_send_cmd("DEVICES " + lines)

## What the circuit puts on the nets of custom parts, "net:volts net:- ...".
func set_nets(text: String) -> void:
	if not is_open or text == _nets: return
	_nets = text
	_send_cmd("NETS " + text)

## A value that the user sets on a custom part.
func set_input(device: int, input: String, value: float) -> void:
	if not is_open or _inputs.get([device, input]) == value: return
	_inputs[[device, input]] = value
	_send_cmd("INPUT %d %s %f" % [device, input, value])

func hear(part: String, bytes: PackedByteArray) -> void:
	for at in range(0, bytes.size(), 256): _send_cmd("HEAR %s %s" % [part, bytes.slice(at, at + 256).hex_encode()])

## What the custom parts do, by device and pin index. See emu_device_states in engines/api/parts.c.
func read_parts() -> Dictionary:
	var state = JSON.parse_string(_send_cmd("PARTS")) if is_open else null
	return state if state is Dictionary else {}

## Sets all breakpoints. Returns the line where each really is, 0 for none, or [] if the program says nothing about its lines.
func set_breakpoints(lines: PackedInt32Array) -> Array:
	if not is_open: return []
	var answer := _send_cmd("BREAK " + " ".join(Array(lines).map(str)))
	return Array(answer.split(" ", false).slice(1)).map(func(n): return n.to_int()) if answer.begins_with("OK") else []

## Lets a held program go on: GO, or to the next line. INTO also holds a running program at its next line.
enum { GO, INTO, OVER, OUT }
func debug_step(how: int) -> bool:
	if not is_open or _send_cmd("STEP %d" % how) != "OK": return false
	held = false
	return true

## Where it is: { held, core, line, stack: [{ f, line }], registers: [[name, value]], locals, globals }. Variables: [{ n, t, v, c }].
func debug_state(frame := 0) -> Dictionary:
	var state = JSON.parse_string(_send_cmd("WHERE %d" % frame)) if is_open else null
	return state if state is Dictionary else {}

## The models of the IC engine, see ModelLibrary.
func models() -> Array:
	var list = JSON.parse_string(_send_cmd("MODELS"))
	return list if list is Array else []

## "" if the behavior can be used, or "line 3: what is wrong".
func check_behaviour(pin_names: PackedStringArray, program: String) -> String:
	var answer := _send_cmd("CHECK %s %s" % ["\n".join(pin_names).uri_encode(), program.replace("\r", "").uri_encode()])
	return answer.substr(3) if answer.begins_with("OK") else answer

## The picture of a display: { width, height, on, light, rgb, pixels }, one byte per pixel or three for rgb.
func read_frame(device: int) -> Dictionary:
	if not is_open: return {}
	var last: Dictionary = _frames.get(device, {})
	var answer := _send_cmd("FRAME %d %d" % [device, last.get("version", 0)]).split(" ")
	if answer[0] != "FRAME": return last
	var frame := { "version": answer[1].to_int(), "width": answer[2].to_int(), "height": answer[3].to_int(),
		"on": answer[4].to_int() & 1 != 0, "light": answer[4].to_int() & 2 != 0, "rgb": answer[4].to_int() & 4 != 0, "pixels": PackedByteArray() }
	var bytes: int = frame.width * frame.height * (3 if frame.rgb else 1)
	while frame.pixels.size() < bytes:
		var more := _bridge.stdio.get_buffer(bytes - frame.pixels.size())
		if more.is_empty(): break
		frame.pixels.append_array(more)
	_frames[device] = frame
	return frame

## Starts the oscilloscope, see emu_scope in engines/api/rp2040emu_api.h. false if it cannot measure that.
func start_scope(interval_us: float, count: int, trigger: int, level: float, edge: int, wait_us: float, channels: Array) -> bool:
	return is_open and _send_cmd("SCOPE %.6f %d %d %.4f %d %.0f %s" % [interval_us, count, trigger, level, edge, wait_us, " ".join(channels)]).to_int() == channels.size()

## { hit, traces: [volts of each channel] }, once, when the oscilloscope has all samples. Else empty.
func read_scope() -> Dictionary:
	var answer := _send_cmd("TRACE").split(" ") if is_open else PackedStringArray([""])
	if answer[0] != "TRACE": return {}
	var count := answer[1].to_int()
	var wide := answer[2].to_int()
	var bytes := PackedByteArray()
	while bytes.size() < count * wide * 4:
		var more := _bridge.stdio.get_buffer(count * wide * 4 - bytes.size())
		if more.is_empty(): return {}
		bytes.append_array(more)
	var all := bytes.to_float32_array()
	var traces := []
	for k in wide:
		var one := PackedFloat64Array()
		one.resize(count)
		for i in count: one[i] = all[i * wide + k]
		traces.append(one)
	return { "hit": answer[3].to_int(), "traces": traces }

## Starts the logic analyser, see emu_logic in engines/api/rp2040emu_api.h.
func start_logic(length_us: float, trigger: int, edge: int, level: float, lines: Array) -> bool:
	return is_open and _send_cmd("LOGIC %.3f %d %d %.3f %s" % [length_us, trigger, edge, level, " ".join(lines)]).to_int() == lines.size()

## { hit, end, times, bits } in microseconds, once, when it has recorded everything or with `stop`. Else empty.
func read_logic(stop := false) -> Dictionary:
	var answer := _send_cmd("CHANGES %d" % int(stop)).split(" ") if is_open else PackedStringArray([""])
	if answer[0] != "CHANGES": return {}
	var count := answer[1].to_int()
	var bytes := PackedByteArray()
	while bytes.size() < count * 10:
		var more := _bridge.stdio.get_buffer(count * 10 - bytes.size())
		if more.is_empty(): return {}
		bytes.append_array(more)
	var bits := PackedInt32Array()
	bits.resize(count)
	for i in count: bits[i] = bytes.decode_u16(count * 8 + i * 2)
	return { "hit": answer[2].to_float(), "end": answer[3].to_float(), "times": bytes.slice(0, count * 8).to_float64_array(), "bits": bits }

func send_console_bytes(bytes: PackedByteArray) -> void:
	if not is_open or bytes.is_empty():
		return
	var hex := ""
	for b in bytes:
		hex += "%02x" % b
	_send_cmd("CONSOLE " + hex)

func send_console_text(txt: String) -> void:
	send_console_bytes(txt.to_utf8_buffer())

func read_console() -> String:
	var out := console_buffer
	console_buffer = ""
	return out

func shutdown() -> void:
	if _is_running():
		if _bridge.members().size() > 1:
			_send_cmd("CLOSE")
			_bridge.joins = null
			_bridge.chips[_chip] = null
		else:
			_store("QUIT")
			OS.kill(_bridge.pid)
	_bridge = Bridge.new()
	_chip = 0
	is_open = false

func _decode_hex(h: String) -> String:
	var bytes := PackedByteArray()
	var i := 0
	while i + 1 < h.length():
		bytes.append(("0x" + h.substr(i, 2)).hex_to_int())
		i += 2
	return bytes.get_string_from_utf8()

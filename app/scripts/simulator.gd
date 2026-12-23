class_name Simulator
extends Node
## Runs the circuit on the sheet, with the chips in it: in real time, faster, slower, or a step at a time.

signal console_output(text: String)      ## from the active board
signal held(board: Board)                ## at a breakpoint or after a step: everything is paused
signal board_changed                     ## another board became active, or its firmware or state changed

## Pin levels are exchanged with the circuit at most this many times per frame.
@export_range(1, 32) var slices := 8

# === CONTROL KNOBS ===
const CHUNK := 0.02         ## s: longer times are calculated in pieces of this length
const BUDGET := 40000       ## µs of each picture that a fast or stepped simulation may take

const LONGEST := 60000      ## µs that one run of the chips may take: a circuit that swings at MHz then runs slower, and the window goes on
const FIRST := 2e-4         ## s of a changed circuit that are tried first
const SHORT := 1e-3         ## s: such a run is not divided

var sheet: Sheet
var paused := false
var speed := 1.0            ## simulated seconds in each real one, as wished
var reached := 1.0          ## and as this computer manages
var time := 0.0             ## s since the start
## The board that the code editor, console and toolbar work on. Null if the sheet has none.
var active: Board
var host := PartHost.new()
var _session := -1
var _steps := 8
var _fits := FIRST         # s that a run may have, to stay below LONGEST
var _to_step := 0.0        # s that are still to do while it is paused
var _passed := 0.0         # time since the last calculation
var _rest := 0.0           # time until the next one
var _lines := {}           # emulator -> device lines of its displays
var _linked := {}          # board -> its pins that are joined to other boards
var _shown := []           # [display, emulator, device]

func _exit_tree() -> void:
	Board.close_all()
	host.bench.shutdown()

func _process(delta: float) -> void:
	if not sheet: return
	var dt := minf(delta, 0.05)
	var boards: Array = sheet.picos().map(func(p): return p.board)
	for board: Board in Board.all.values():
		if board in boards: board.wake()
		else: board.emu.shutdown()           # its board was deleted
	if active not in boards: activate(boards[0] if boards else null)
	if active and active.emu.session != _session:      # restarted, perhaps by the button on the board
		_session = active.emu.session
		board_changed.emit()
	if sheet.dirty: _fits = FIRST
	var live := boards.filter(func(b): return b.is_live())
	var begun := Time.get_ticks_usec()
	var stepping := _to_step > 0
	if paused and not stepping:      # the voltages of a changed drawing are shown, but no time passes
		if sheet.dirty: sheet.solve(0)
		return
	for b: Board in live: if b.emu.held: b.emu.debug_step(EmuClient.GO)      # started again with the usual buttons
	# A large drawing without a running board leaves time for moving around in it.
	_passed += dt
	_rest -= delta
	if live.is_empty() and _rest > 0 and not sheet.dirty and not stepping and speed <= 1: return
	var wish := _to_step if stepping else minf(_passed, 0.05) * speed
	_passed = 0
	var done := 0.0
	while wish - done > 1e-9 and (done == 0 or Time.get_ticks_usec() - begun < BUDGET):
		var part := minf(minf(wish - done, _fits), maxf(CHUNK, 0.05 if speed <= 1 and not stepping else 0.0))
		done += _advance(part, live)
		if live.any(func(b): return b.emu.held): break
	time += done
	var holding := live.filter(func(b): return b.emu.held)
	if holding: paused = true
	if stepping: _to_step = 0.0 if holding else wish - done if wish - done > 1e-9 else 0.0
	reached = lerpf(reached, done / maxf(delta, 1e-4), 0.1)
	_show_displays()
	_rest = (Time.get_ticks_usec() - begun) * 3e-6
	for b: Board in boards:
		var text := b.emu.read_console().replace("\r", "")
		if text == "": continue
		b.console = (b.console + text).right(8000)
		if b == active: console_output.emit(text)
	if holding: held.emit(holding[0])

## Returns how much time passed really: less than `dt` if this computer cannot follow.
func _advance(dt: float, boards: Array) -> float:
	for b: Board in boards: b.type_waiting(dt)
	var live := boards.map(func(b): return b.emu)
	var steps := _steps if dt > SHORT and (live or host.uses_bench()) else 1
	var spent := 0
	var ran := 0
	var real := dt
	for i in steps:
		if boards.any(func(b): return b.emu.held): break
		var start := Time.get_ticks_usec()
		sheet.solve(dt / steps)
		if i == 0: _find_links()
		_update_links()
		if i == 0:                       # before a new program starts: it sets its display up first thing
			_find_displays()
			host.update(sheet, _lines)
		host.refresh(sheet)
		spent += Time.get_ticks_usec() - start
		var run := live + ([host.bench] if host.uses_bench() else [])
		start = Time.get_ticks_usec()
		var before := run.map(func(e): return e.time_us)
		for e: EmuClient in run: e.start_run(dt * 1e6 / steps)      # all at once, each in its own process
		for e: EmuClient in run: e.finish_run()
		ran += Time.get_ticks_usec() - start
		for k in run.size():      # the bridge stops a run that takes too long
			if run[k].is_open and run[k].time_us > before[k]: real = minf(real, (run[k].time_us - before[k]) * 1e-6 * steps)
		host.show(i == steps - 1)
	_fits = clampf(real * LONGEST / maxf(ran, 1), 1e-6, minf(maxf(_fits, dt) * 8, 0.05))
	if dt <= SHORT: return real
	# A large circuit is solved less often, so that it still runs in real time.
	_steps = clampi(roundi(lerpf(_steps, dt * 0.35e6 * steps / maxf(spent, 1) / maxf(speed, 1), 0.2)), 1, slices)
	return real

func activate(board: Board) -> void:
	if board == active: return
	active = board
	board_changed.emit()

## Every program and every part starts from the beginning.
func restart() -> void:
	for p in sheet.picos(): p.board.reset()
	host.bench.reset()
	time = 0
	_to_step = 0

## Pauses, and lets this much time pass.
func step(seconds: float) -> void:
	paused = true
	_to_step += seconds

## Finds the wires between boards. These boards run in step, so that serial ports and buses work between them.
func _find_links() -> void:
	_linked.clear()
	var boards := sheet.picos().filter(func(p): return p.board.emu.is_open)
	var joins := []
	if boards.size() > 1:
		var fixed := sheet.fixed_nodes(boards)
		var nets := PartHost._join_resistors(sheet, fixed, {})
		var at := {}         # net -> { emulator: [[emulator, pin]] }
		for b in boards:
			for p in b.gpio:
				var node: int = b.pins[p].node
				if not fixed.has(node): at.get_or_add(Sheet._root(nets, node), {}).get_or_add(b, []).append([b.board.emu, b.gpio[p]])
		for net in at:
			if at[net].size() < 2: continue
			joins.append(at[net].values().reduce(func(all, ends): return all + ends, []))
			for b in at[net]: for end in at[net][b]: _linked.get_or_add(b, {})[end[1]] = true
	for b in boards: if not _linked.has(b): b.link.set_linked({}, {})
	var moved := EmuClient.link(boards.map(func(b): return b.board.emu), joins)
	for b in boards: if b.board.emu in moved: b.board.moved()

func _update_links() -> void:
	if _linked.is_empty(): return
	var levels := sheet.levels_without(_linked.keys())
	for b in _linked: b.link.set_linked(_linked[b], levels)

## Connects the displays on the sheet to the board they are wired to.
func _find_displays() -> void:
	_lines.clear()
	_shown.clear()
	var displays := sheet.parts().filter(func(p): return p.has_method("device_line") and not p.is_programmed())
	for pico in sheet.picos():
		var gpio := {}
		for p in pico.gpio: gpio[pico.pins[p].node] = pico.gpio[p]
		var lines := PackedStringArray()
		for d in displays.duplicate():
			var line: String = d.device_line(gpio)
			if line == "": continue
			_shown.append([d, pico.board.emu, lines.size()])
			lines.append(line)
			displays.erase(d)
		_lines[pico.board.emu] = lines
	for d in displays: d.show_frame({})      # not connected

func _show_displays() -> void:
	for s in _shown: if is_instance_valid(s[0]): s[0].show_frame(s[1].read_frame(s[2]))

extends PanelContainer
## Source editor of the active board. Builds C, Arduino and assembly, and sends MicroPython.

signal built(board: Board, elf_path: String)      ## board.debugging: it stops at breakpoints
signal python_ready(board: Board, code: String)
signal code_changed
signal went_on             ## a held program was told to go on

const LANGUAGES := ["python", "c", "arduino", "asm"]      # same order as the tabs in the scene

@export var highlighters: Array[CodeHighlighter]

var builder := FirmwareBuilder.new()
var board: Board           # its code is edited in place
var _busy := false
var _showing := false      # the text changes because another file is shown

func show_board(new_board: Board) -> void:
	board = new_board
	_mark_errors({})
	_report("", true, "")
	for c in [%Code, %Build, %Live, %Debug]: c.modulate.a = 1.0 if board else 0.4
	%Code.editable = board != null
	%Build.disabled = board == null
	if board: _show_language()
	%Debugger.show_board(board)

func _show_language() -> void:
	%Tabs.set_block_signals(true)
	for i in LANGUAGES.size(): %Tabs.set_tab_hidden(i, LANGUAGES[i] not in board.languages)
	%Tabs.current_tab = LANGUAGES.find(board.language)
	%Tabs.set_block_signals(false)
	_show_file()

func _show_file() -> void:
	# Its signals must not be blocked: CodeEdit itself needs them to follow its lines, and crashes without.
	_showing = true
	%Code.text = board.code.get(board.language, FirmwareBuilder.template(board.chip, board.language))
	for line: int in board.breakpoints.get(board.language, []): if line <= %Code.get_line_count(): %Code.set_line_as_breakpoint(line - 1, true)
	_showing = false
	%Code.gutters_draw_breakpoints_gutter = board.language != "python"
	%Debug.disabled = board.language == "python"
	%Code.syntax_highlighter = highlighters[LANGUAGES.find(board.language)]
	%Libraries.visible = board.language == "arduino"
	%Build.text = "Run" if board.language == "python" else "Build & Run"

func _on_tab_changed(tab: int) -> void:
	if not board: return
	board.language = LANGUAGES[tab]
	_show_file()

func _on_text_changed() -> void:
	if _showing or not board: return
	board.code[board.language] = %Code.text
	_keep_breakpoints()
	code_changed.emit()
	if %Live.button_pressed: %LiveDelay.start()

func build_and_run() -> void: await _build(false)
## Runs to the first breakpoint, or to the first line of the program if there is none.
func build_and_debug() -> void:
	if board and board.language != "python": await _build(true)

func _build(debug: bool) -> void:
	if _busy or not board: return
	_mark_errors({})
	if board.language == "python":
		_report("Sent to MicroPython", true, "")
		python_ready.emit(board, %Code.text)
		return
	_busy = true
	_report("Building…", true, "")
	var source: String = %Code.text
	var target := board
	var result: Dictionary = await Background.run(self, builder.build.bind(target.language, source, target.id, target.chip, target.model, debug))
	_busy = false
	if result.ok:
		target.debugging = debug
		built.emit(target, result.elf)
		if debug and target.breakpoints.get(target.language, []).is_empty(): target.emu.debug_step(EmuClient.INTO)
	if target != board: return      # another board was selected meanwhile
	_mark_errors(result.errors)
	%Debugger.show_board(board)
	_report("Build OK" if result.ok else "Build failed", result.ok, result.log)
	if %Live.button_pressed and source != %Code.text: %LiveDelay.start()

func _report(status: String, ok: bool, details: String) -> void:
	%Status.text = status
	%Status.add_theme_color_override("font_color", Color("007000") if ok else Color("c00000"))
	%Log.text = details
	%Log.visible = details != ""

func _mark_errors(errors: Dictionary) -> void:
	for i in %Code.get_line_count(): %Code.set_line_background_color(i, Color(Palette.HIGH, 0.2) if errors.has(i + 1) else Color.TRANSPARENT)

# ---- Debugging ----
func _on_breakpoint_toggled(_line: int) -> void:
	if _showing or not board: return
	_keep_breakpoints()
	code_changed.emit()

## The editor moves breakpoints with their lines.
func _keep_breakpoints() -> void:
	var lines := Array(%Code.get_breakpointed_lines()).map(func(i): return i + 1)
	if lines == board.breakpoints.get(board.language, []): return
	board.breakpoints[board.language] = lines
	board.send_breakpoints()

func toggle_breakpoint() -> void:
	if not board or board.language == "python": return
	var line: int = %Code.get_caret_line()
	%Code.set_line_as_breakpoint(line, not %Code.is_line_breakpointed(line))

## See EmuClient.debug_step.
func step(how: int) -> void:
	if not board or not board.debugging or (not board.emu.held and how != EmuClient.INTO): return
	if board.emu.debug_step(how): went_on.emit()
	%Debugger.refresh()

func end_debugging() -> void:
	board.debugging = false
	board.send_breakpoints()
	step_on()

func step_on() -> void:
	if board.emu.held and board.emu.debug_step(EmuClient.GO): went_on.emit()
	%Debugger.refresh()

## The usual button lets a held program go on too.
func show_running() -> void: if board and board.emu.held: step_on()

## The board was held, or runs again.
func show_state() -> void: %Debugger.refresh()

func _on_line_shown(line: int) -> void:
	%Code.clear_executing_lines()
	if line < 1 or line > %Code.get_line_count(): return
	%Code.set_line_as_executing(line - 1, true)
	%Code.set_line_as_center_visible(line - 1)

func _on_include_chosen(header: String) -> void:
	var line := "#include <%s>\n" % header
	if not line in %Code.text: %Code.text = line + %Code.text
	_on_text_changed()

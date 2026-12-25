extends SceneTree
## Drives the real window with mouse and keyboard events and checks the result:
##   tests/run_tests.bat            everything
##   tests/run_tests.bat tabs       only the function tabs() below

var main: Control
var canvas: SchematicCanvas
var failed := 0
var shots := OS.get_environment("GUI_TEST_SHOTS")      # folder for screenshots, optional

func _init() -> void:
	root.mouse_passthrough = true      # the real mouse does not disturb the test
	main = load("res://scenes/Main.tscn").instantiate()
	main.start_circuit = "res://circuits/demo.tscn"
	root.add_child(main)
	canvas = main.get_node("%Canvas")
	await wait(0.6)
	root.content_scale_factor = 1      # the same on every screen
	await wait(0.1)
	canvas.zoom_to_fit()
	var only := OS.get_environment("GUI_TEST_ONLY")
	for step in only.split(" ", false) if only else ["run"]: await call(step)
	print("%s" % ("ALL PASSED" if failed == 0 else "%d FAILED" % failed))
	quit(failed)

func check(what: String, ok: bool) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok: failed += 1

func wait(seconds: float) -> void: await create_timer(seconds).timeout
## Waits until the condition holds, at most two seconds.
## Waits for 2 s, and also until the circuit has run for 2 s: on a busy computer it is much slower than real time.
func until(condition: Callable) -> bool:
	var ran := 0.0
	var last: float = main.simulator.time
	for i in 800:
		if condition.call(): return true
		await wait(0.05)
		ran += maxf(main.simulator.time - last, 0)
		last = main.simulator.time
		if i >= 40 and (ran > 2 or main.simulator.paused): break
	return condition.call()

func part(part_name: String) -> PartNode: return canvas.sheet.get_node_or_null("Parts/" + part_name)
func shot(file: String) -> void:
	if shots: root.get_texture().get_image().save_png(shots.path_join(file + ".png"))

func mouse(at: Vector2, button := 0, pressed := false, mods := {}, double := false) -> void:
	var event: InputEventMouse = InputEventMouseButton.new() if button else InputEventMouseMotion.new()
	event.position = canvas.get_global_transform() * canvas.view.transform * at
	event.global_position = event.position
	if button:
		event.button_index = button
		event.pressed = pressed
		event.double_click = double
	for m in mods: event.set(m, mods[m])
	root.push_input(event)
	await process_frame

func click(at: Vector2, button := MOUSE_BUTTON_LEFT, mods := {}, double := false) -> void:
	await mouse(at)
	await mouse(at, button, true, mods, double)
	await mouse(at, button, false, mods)

func drag(from: Vector2, to: Vector2) -> void:
	await mouse(from)
	await mouse(from, MOUSE_BUTTON_LEFT, true)
	for i in 8: await mouse(from.lerp(to, (i + 1) / 8.0))
	await mouse(to, MOUSE_BUTTON_LEFT, false)

func key(code: Key, ctrl := false, shift := false) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.ctrl_pressed = ctrl
		event.shift_pressed = shift
		event.pressed = down
		root.push_input(event)
		await process_frame

## Types into whatever has the focus.
func type(text: String) -> void:
	for c in text:
		for down in [true, false]:
			var event := InputEventKey.new()
			event.keycode = KEY_ENTER if c == "\n" else KEY_BACKSPACE if c == "\b" else KEY_NONE
			if down and event.keycode == KEY_NONE: event.unicode = c.unicode_at(0)
			event.pressed = down
			root.push_input(event)
		await process_frame

func typing() -> void:
	var panel := main.get_node("%CodePanel")
	var code: CodeEdit = panel.get_node("%Code")
	for live in [false, true]:
		for language in ["python", "c", "arduino", "asm"]:
			panel.board.code.erase(language)
			write_code(language)
			panel.get_node("%Live").button_pressed = live
			code.grab_focus()
			code.set_caret_line(4)
			await type("x {\"y\"}\n\n# z\b\b\b")
			if live: await wait(1.5)
			await type("\nw")
			check("typing in %s%s" % [language, " with Live on" if live else ""], code.get_line(code.get_caret_line()).strip_edges().begins_with("w") and panel.board.code[language] == code.text)
			panel.board.code.erase(language)
	panel.get_node("%Live").button_pressed = false
	canvas.grab_focus()

## Puts code in the editor; empty keeps the language's template.
func write_code(language: String, text := "") -> void:
	var panel := main.get_node("%CodePanel")
	if text: panel.board.code[language] = text
	panel.board.language = language
	panel._show_language()

## The start window, the firmware and the code editor. run_tests.bat runs the other functions beside it.
func run() -> void:
	var sheet := func() -> Sheet: return canvas.sheet
	check("demo has 9 parts and 13 wires", sheet.call().parts().size() == 9 and sheet.call().wires().size() == 13)
	check("firmware runs", part("U1").board.emu.time_us > 0)
	shot("1_demo")

	var broken := []
	for menu: PopupMenu in get_nodes_in_group("command_menu"):
		for i in menu.item_count:
			var command: String = main._command(menu.get_item_text(i))
			if command and not (main.has_method(command) or canvas.has_method(command)): broken.append(command)
	check("every menu item has a function %s" % [broken], broken.is_empty())
	await key(KEY_SPACE)
	check("Space pauses", main.simulator.paused)
	await key(KEY_SPACE)
	await wires()

	# The circuit and the firmware talk to each other.
	var seen := {}
	for i in 40:
		await wait(0.05)
		seen[part("D1").light > 0.5] = true
	check("red LED blinks", seen.size() == 2)
	check("green LED is off", part("D2").light < 0.5)
	await mouse(Vector2(-200, 230))
	await mouse(Vector2(-200, 230), MOUSE_BUTTON_LEFT, true)
	check("holding the button lights the green LED", await until(func(): return part("D2").light > 0.5))
	shot("2_button")
	await mouse(Vector2(-200, 230), MOUSE_BUTTON_LEFT, false)
	check("releasing it turns the LED off", await until(func(): return part("D2").light < 0.5))
	await click(Vector2(-200, 90))
	check("clicking the switch lights the yellow LED", await until(func(): return part("SW2").closed and part("D3").light > 0.5))
	await key(KEY_Z, true)
	check("undo opens the switch again", not part("SW2").closed)

	# Moving parts.
	await drag(Vector2(160, 260), Vector2(160, 300))
	check("dragging moves the part", part("R2").position == Vector2(160, 300))
	canvas.sheet.trace_nets()
	check("its wires follow", part("R2").pins["1"].net == part("U1").pins["GP17"].net and part("R2").pins["2"].net == part("D2").pins["A"].net)
	shot("3_dragged")
	await key(KEY_R)
	check("R rotates the part", absf(part("R2").rotation_degrees + 90) < 0.1)
	await key(KEY_Z, true)
	await key(KEY_Z, true)
	check("undo puts it back", part("R2").position == Vector2(160, 260) and absf(part("R2").rotation) < 0.01)
	await key(KEY_Y, true)
	check("redo", part("R2").position == Vector2(160, 300))
	await key(KEY_Z, true)
	await click(Vector2(160, 260))
	await key(KEY_M)
	await mouse(Vector2(160, 330))
	await key(KEY_ESCAPE)
	check("Esc cancels a move", part("R2").position == Vector2(160, 260))

	# Placing and wiring.
	await key(KEY_ESCAPE)
	canvas.place_part("res://components/gnd.tscn")
	await click(Vector2(200, -100))
	canvas.place_part("res://components/led.tscn")
	await mouse(Vector2(200, -200))
	shot("4_placing")
	await click(Vector2(200, -200))
	check("placed parts get the next reference", part("PWR1") != null and part("D4") != null)
	await click(Vector2(200, -160))
	await click(Vector2(200, -110))
	await click(Vector2(80, -110))
	await click(Vector2(120, -110))
	await mouse(Vector2(150, -180))
	shot("5_wiring")
	await click(Vector2(120, -240))
	await click(Vector2(200, -240))
	await wait(0.2)
	check("a new LED between 3V3 and GND lights", part("D4").light > 0.5)
	check("the wire is at right angles", canvas.sheet.wires().all(func(w): return range(w.points.size() - 1).all(func(i): return is_equal_approx(w.points[i].x, w.points[i + 1].x) or is_equal_approx(w.points[i].y, w.points[i + 1].y))))
	await key(KEY_W)
	await click(Vector2(100, -50))
	await click(Vector2(150, -20))
	await click(Vector2(150, -20), MOUSE_BUTTON_LEFT, {}, true)
	check("W draws a free wire", canvas.sheet.wires().size() == 16)
	await key(KEY_ESCAPE)
	await key(KEY_ESCAPE)

	# Net labels join nets by name.
	canvas.place_part("res://components/net_label.tscn")
	await click(Vector2(-160, -190))
	canvas.place_part("res://components/net_label.tscn")
	await click(Vector2(-160, -100))
	canvas.sheet.trace_nets()
	check("labels with the same name are one net", part("NET1").pins["1"].net == part("NET2").pins["1"].net)

	# Short circuit.
	await click(Vector2(80, -110))
	await click(Vector2(80, -150))
	await wait(0.2)
	check("3V3 wired to GND is reported as a short", canvas.sheet.short_count == 1)
	shot("6_short")
	await key(KEY_Z, true)

	# Box selection, copy and paste.
	await drag(Vector2(110, 330), Vector2(330, 130))
	check("box selects", canvas.selection.size() > 3)
	shot("7_selected")
	var before: int = canvas.sheet.parts().size()
	await key(KEY_ESCAPE)
	await click(Vector2(160, 190))
	check("properties show the part", main.get_node("%Properties").part == part("R1"))
	await key(KEY_C, true)
	await key(KEY_V, true)
	await click(Vector2(400, 0))
	check("copy and paste", canvas.sheet.parts().size() == before + 1)
	await key(KEY_DELETE)
	check("Del deletes", canvas.sheet.parts().size() == before)
	await key(KEY_A, true)
	check("select all", canvas.selection.size() == canvas.sheet.items().size())
	await key(KEY_ESCAPE)

	# Typing in the code editor must not trigger canvas shortcuts.
	await click(Vector2(160, 190))
	main.get_node("%CodePanel").get_node("%Code").grab_focus()
	await key(KEY_DELETE)
	check("keys typed in the code editor stay there", part("R1") != null)

	# Save and open.
	part("D1").color = "blue"
	var path := ProjectSettings.globalize_path("user://gui_test.prj")
	main._save_to(path)
	check("saved", FileAccess.file_exists(path) and not main.unsaved)
	var saved := [canvas.sheet.parts().size(), canvas.sheet.wires().size()]
	main._show_project(path)
	await wait(0.4)
	check("opens again with the same contents", saved == [canvas.sheet.parts().size(), canvas.sheet.wires().size()] and part("D1").color == "blue")
	check("and the same firmware", part("U1").board.emu.time_us > 0 and part("U1").board.firmware.ends_with("gui_demo.uf2"))
	check("saved circuits do not copy symbol data", not "part_size" in ProjectFile.sheet_bytes(canvas).get_string_from_utf8())
	DirAccess.remove_absolute(path)

	# Code.
	var code := main.get_node("%CodePanel")
	write_code("python", "from machine import Pin\nPin(17, Pin.OUT).value(1)\nprint('sum', 40 + 2)\n")
	code.build_and_run()
	for i in 100:
		await wait(0.1)
		if "sum 42" in main.get_node("%Console").get_node("%Output").text: break
	check("MicroPython runs", "sum 42" in main.get_node("%Console").get_node("%Output").text)
	if code.builder.find_gcc() == "": return print("skip  no arm-none-eabi-gcc, C build not tested")
	for language in ["c", "arduino", "asm"]:
		code.board.code.erase(language)
		write_code(language)
		await code.build_and_run()
		await wait(0.8)
		check(language + " builds and runs", code.get_node("%Status").text == "Build OK" and part("U1").board.emu.time_us > 0)
		if code.get_node("%Status").text != "Build OK": print(code.get_node("%Log").text.left(800))
	write_code("c", "int main(void) {\n  return x;\n}\n")
	await code.build_and_run()
	check("compile errors are shown", code.get_node("%Status").text == "Build failed" and "'x'" in code.get_node("%Log").text)
	await wait(0.1)
	shot("8_error")
	await picos()
	await custom_parts()
	examples()
	await editor_choices()
	await manual()

## Breakpoints, single steps and variables, on the Pico and on the Uno.
func debugger() -> void:
	main.playground()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.2)
	canvas.place_part("res://components/arduino_uno.tscn")
	await click(Vector2(400, 0))
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc() == "" or code.builder.find_gcc("atmega328p") == "": return print("skip  a compiler is missing, debugger not tested")
	var source := "int total = 0;\n\nint twice(int n) {\n  int r = 2 * n;\n  return r;\n}\n\nvoid setup() {}\n\nvoid loop() {\n  int step = twice(4);\n  total += step;\n  delay(1);\n}\n"
	var edit: CodeEdit = code.get_node("%Code")
	var panel: Control = code.get_node("%Debugger")
	var tree: Tree = panel.get_node("%Tree")
	var value := func(group: String, title: String) -> String:
		for g in tree.get_root().get_children():
			if g.get_text(0) != group: continue
			for item in g.get_children(): if item.get_text(0) == title: return item.get_text(1)
		return "?"
	for ref in ["U1", "U2"]:
		var board: Board = part(ref).board
		main.simulator.activate(board)
		await wait(0.1)
		write_code("arduino", source)
		edit.set_line_as_breakpoint(4, true)
		check(ref + ": the breakpoint is kept with the program", board.breakpoints.get("arduino") == [5])
		main.build_and_debug()
		for i in 1200: if code._busy: await wait(0.05)
		check(ref + ": it stops at the breakpoint", await until(func(): return board.emu.held and main.simulator.paused))
		check(ref + ": the line is shown", edit.is_line_executing(4) and panel.visible)
		check(ref + ": the variables of the function", value.call("Variables here", "n") == "4" and value.call("Variables here", "r") == "8")
		check(ref + ": the functions that were called", value.call("Functions", "loop") == "line 11")
		if ref == "U1": shot("86_debugger")
		main.step_out()
		check(ref + ": to the end of the function", await until(func(): return board.emu.held and value.call("Functions", "twice") == "?"))
		main.step_over()
		await until(func(): return board.emu.held and edit.is_line_executing(11))
		main.step_over()
		check(ref + ": the next line changes the total", await until(func(): return board.emu.held and edit.is_line_executing(12)) and value.call("Variables of the program", "total") == "8")
		var before: float = main.simulator.time
		await wait(0.3)
		check(ref + ": time stands still", main.simulator.time == before)
		edit.set_line_as_breakpoint(4, false)
		main.debug_continue()
		check(ref + ": without a breakpoint it runs", await until(func(): return not board.emu.held and main.simulator.time > before + 0.05))
		code.end_debugging()
		check(ref + ": the window is closed", not panel.visible and not board.debugging)

## Every board with every language it can run, then the wires between two boards.
func boards() -> void:
	main.playground()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.2)
	for i in 5: canvas.zoom_out()
	canvas.place_part("res://components/arduino_uno.tscn")      # beside the Pico of the new project
	await click(Vector2(400, 0))
	canvas.place_part("res://components/arduino_nano.tscn")
	await click(Vector2(-400, 0))
	canvas.zoom_to_fit()
	await wait(0.2)
	check("three kinds of boards are on the sheet", canvas.sheet.picos().map(func(p): return p.name) == [&"U1", &"U2", &"U3"])
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc() == "" or code.builder.find_gcc("atmega328p") == "": return print("skip  a compiler is missing, boards not tested")
	var expected := { "python": "button 1", "c": "tick", "arduino": "blink", "asm": "toggle", "U2arduino": "button 1", "U2asm": "..", "U3arduino": "button 1", "U3asm": ".." }
	for language in ["python", "c", "arduino", "asm"]:
		for ref in ["U1", "U2", "U3"]:
			if language in part(ref).languages: await _program(ref, language)
		for ref in ["U1", "U2", "U3"]:
			if language not in part(ref).languages: continue
			var text: String = expected.get(ref + language, expected[language])
			check("%s runs %s" % [part(ref).part_name, language], await until(func(): return text in part(ref).board.console))
	main.simulator.activate(part("U2").board)
	await wait(0.1)
	check("the Uno has no MicroPython tab", code.get_node("%Tabs").is_tab_hidden(0) and not code.get_node("%Tabs").is_tab_hidden(1))
	shot("boards")

	const HELLO := "void setup() { Serial.begin(9600); PORT.begin(9600); delay(200); PORT.print(\"Hello\"); }\nvoid loop() { if (PORT.available()) Serial.write(PORT.read()); }"
	const NEXT := "void setup() { Serial.begin(9600); }\nvoid loop() { if (Serial.available()) Serial.write(Serial.read() + 1); }"
	const MASTER := "#include <Wire.h>\nint n;\nvoid setup() { Serial.begin(9600); Wire.begin(); delay(200); }\nvoid loop() { send(n++); Wire.requestFrom(8, 4); while (Wire.available()) Serial.print((char)Wire.read()); Serial.println(); delay(50); }\nvoid send(int v) { Wire.beginTransmission(8); Wire.write(v); Wire.endTransmission(); }"
	const SLAVE := "#include <Wire.h>\nvolatile int last;\nvoid got(int) { last = Wire.read(); }\nvoid ask() { char b[5]; sprintf(b, \"r%03d\", last); Wire.write((const uint8_t *)b, 4); }\nvoid setup() { Wire.begin(8); Wire.onReceive(got); Wire.onRequest(ask); }\nvoid loop() {}"
	const SPI_MASTER := "#include <SPI.h>\nbyte n = 65;\nvoid setup() { Serial.begin(115200); pinMode(SS, OUTPUT); digitalWrite(SS, HIGH); SPI.begin(); delay(200); }\nvoid loop() { SPI.beginTransaction(SPISettings(500000, MSBFIRST, SPI_MODE1)); digitalWrite(SS, LOW); for (int i = 0; i < 4; i++) { Serial.write(SPI.transfer(n++)); delayMicroseconds(100); } digitalWrite(SS, HIGH); SPI.endTransaction(); delay(100); if (n > 80) n = 65; }"
	const SPI_AVR := "#include <SPI.h>\nISR(SPI_STC_vect) { SPDR = SPDR + 32; }\nvoid setup() { pinMode(MISO, OUTPUT); SPCR = _BV(SPE) | _BV(SPIE) | _BV(CPHA); }\nvoid loop() {}"
	const SPI_PICO := "#include <SPISlave.h>\nvoid got(uint8_t *d, size_t n) { static uint8_t out[8]; for (size_t i = 0; i < n; i++) out[i] = d[i] + 32; SPISlave.setData(out, n); }\nvoid setup() { SPISlave.onDataRecv(got); SPISlave.begin(SPISettings(1000000, MSBFIRST, SPI_MODE1)); }\nvoid loop() {}"
	const INSIDE := "#include <EEPROM.h>\n#include <avr/wdt.h>\nbyte pins[] = {3, 5, 6, 9, 10, 11};\nvoid setup() { byte why = MCUSR; MCUSR = 0; wdt_disable(); Serial.begin(9600); for (byte i = 0; i < 6; i++) { pinMode(pins[i], OUTPUT); analogWrite(pins[i], 40 * (i + 1)); }\n  for (byte i = 0; i < 6; i++) { long on = 0; for (long k = 0; k < 60000; k++) if (*portInputRegister(digitalPinToPort(pins[i])) & digitalPinToBitMask(pins[i])) on++; Serial.print((on * 255 / 60000 + 20) / 40); }\n  if (EEPROM.read(9) != 7) EEPROM.write(9, 7); Serial.println(why & 8 ? \"woof\" : \"first\"); Serial.println(EEPROM.read(9)); if (!(why & 8)) { delay(20); wdt_enable(WDTO_15MS); while (1); } }\nvoid loop() {}"
	await _program("U2", "arduino", INSIDE)
	check("simavr: PWM on six pins, EEPROM, and the watchdog starts the Uno again", await until(func(): return "123456woof\n7" in part("U2").board.console))
	await _wires([["U1", "GP0", "U2", "D0"], ["U1", "GP1", "U2", "D1"]])
	check("the check warns about 5 V on a pin of the Pico", ElectricalCheck.run(canvas.sheet).any(func(p): return "only takes 3.3 V" in p.text))
	await _program("U2", "arduino", NEXT)
	await _program("U1", "arduino", HELLO.replace("PORT", "Serial1"))
	check("serial: Pico and Uno", await until(func(): return "Ifmmp" in part("U1").board.console))
	await _program("U1", "python", "from machine import UART, Pin\nimport time\nu = UART(0, 9600, tx=Pin(0), rx=Pin(1))\nwhile True:\n    u.write('Mu')\n    time.sleep(0.1)\n    print('got', u.read())\n")
	check("serial: MicroPython and Uno", await until(func(): return "got b'Nv'" in part("U1").board.console))
	await _program("U1", "c", "#include <stdio.h>\n#include \"pico/stdlib.h\"\n#include \"hardware/uart.h\"\nint main(void) {\n  uart_init(uart0, 9600); gpio_set_function(0, GPIO_FUNC_UART); gpio_set_function(1, GPIO_FUNC_UART);\n  gpio_init(16); gpio_set_dir(16, GPIO_OUT);\n  while (1) { uart_putc_raw(uart0, 'C'); if (uart_getc(uart0) == 'D') gpio_put(16, 1); }\n}\n")
	check("serial: C on the Pico and Uno", await until(func(): return part("U1").board.emu.is_high(16)))

	await _wires([["U1", "GP4", "U2", "A4"], ["U1", "GP5", "U2", "SCL"], ["U1", "GP4", "U3", "A4"], ["U1", "GP5", "U3", "A5"]])
	await _program("U3", "arduino", SLAVE)
	await _program("U1", "arduino", MASTER)
	await _program("U2", "arduino", MASTER.replace("delay(50)", "delay(70)"))
	check("I2C: the Pico reads the Nano", await until(func(): return "r002" in part("U1").board.console))
	check("I2C: on the same wires, the Uno reads the Nano too", await until(func(): return "r002" in part("U2").board.console))
	await _program("U1", "python", "from machine import I2C, Pin\nimport time\ni = I2C(0, sda=Pin(4), scl=Pin(5))\ntime.sleep(0.2)\nprint(i.scan())\ni.writeto(8, b'\\x07')\nprint(i.readfrom(8, 4))\n")
	part("U2").board.load_firmware("")
	check("I2C: MicroPython finds and reads the Nano", await until(func(): return "[8]" in part("U1").board.console and "b'r007'" in part("U1").board.console))
	await _program("U1", "arduino", SLAVE)
	await _program("U3", "arduino", MASTER)
	check("I2C: the Nano reads the Pico", await until(func(): return "r002" in part("U3").board.console))

	await _wires([["U1", "GP17", "U2", "D10"], ["U1", "GP18", "U2", "D13"], ["U1", "GP19", "U2", "D11"], ["U1", "GP16", "U2", "D12"]])
	await _program("U2", "arduino", SPI_AVR)
	await _program("U1", "arduino", SPI_MASTER)
	check("SPI: the Pico is the master of the Uno", await until(func(): return "abcdefg" in part("U1").board.console))
	await _wires([["U1", "GP17", "U2", "D10"], ["U1", "GP18", "U2", "D13"], ["U1", "GP16", "U2", "D11"], ["U1", "GP19", "U2", "D12"]])
	await _program("U1", "arduino", SPI_PICO)
	await _program("U2", "arduino", SPI_MASTER)
	check("SPI: the Uno is the master of the Pico", await until(func(): return "abcdefg" in part("U2").board.console))
	print("speed ", main.simulator.reached)

func _wires(list: Array) -> void:
	for w in canvas.sheet.wires(): canvas.sheet.remove(w)
	for w in list: canvas.sheet.add_wire([part(w[0]).pins[w[1]].sheet_position(), part(w[2]).pins[w[3]].sheet_position()])
	canvas.sheet.dirty = true
	await wait(0.1)

func _program(ref: String, language: String, text := "") -> void:
	var code := main.get_node("%CodePanel")
	main.simulator.activate(part(ref).board)
	await wait(0.05)
	if text == "": part(ref).board.code.erase(language)
	write_code(language, text)
	await code.build_and_run()
	if code.get_node("%Status").text not in ["Build OK", "Sent to MicroPython"]: print(ref, " ", language, " ", code.get_node("%Log").text.left(1200))

func custom_parts() -> void:
	var editor := main.get_node("%PartEditor")
	var field := func(n: String) -> Control: return editor.get_node("%" + n)
	var choose := func(n: String, text: String) -> void:
		var button: OptionButton = field.call(n)
		for i in button.item_count:
			if button.get_item_text(i) == text:
				button.select(i)
				button.item_selected.emit(i)
	var write := func(n: String, text: String) -> void:
		field.call(n).text = text
		editor._update()
	var read := func(table: String) -> void:
		field.call("Table").text = table
		editor._on_read_pins()
	var pin := func(p: String, n: String) -> Vector2: return part(p).pins[n].sheet_position()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 3: canvas.zoom_out()

	# An I2C OLED, from a table as it comes out of a PDF.
	main.run_command("New Part")
	await wait(0.2)
	check("the part editor opens, and needs a name first", editor.visible and editor.get_ok_button().disabled)
	write.call("PartName", "GUI test OLED")
	choose.call("Behaviour", "OLED display (I2C)")
	read.call("Pin No.\tSymbol\tFunction\n1\tGND\tGround\n2\tVCC\tPower supply\n3\tSCL\tClock\n4\tNC\tData\n")
	check("it says which pin is missing", "SDA" in field.call("Problem").text and editor.get_ok_button().disabled)
	read.call("Pin No.\tSymbol\tFunction\n1\tGND\tGround\n2\tVCC\tPower supply\n3\tSCL\tClock\n4\tSDA\tData\n")
	check("pins and their roles are read from the table", editor._pins().map(func(p): return p.role) == ["Ground", "Supply", "SCL", "SDA"] and not editor.get_ok_button().disabled)
	await wait(0.2)
	shot("12_part_editor")
	editor.get_ok_button().pressed.emit()
	editor.hide()
	await wait(0.2)
	await click(Vector2(330, -100))
	check("saving puts the new part under the mouse", part("U2") is CustomPart)
	var oled := func(n: String, y: float, gpio: String) -> void:
		var from: Vector2 = pin.call("U2", n)
		var to: Vector2 = pin.call("U1", gpio)
		var x := 120.0 if to.x > 0 else y / 2      # every wire its own column
		canvas.sheet.add_wire([from, Vector2(from.x, y), Vector2(x, y), Vector2(x, to.y), to])
	oled.call("GND", -300, "GND7")
	canvas.sheet.add_wire([pin.call("U2", "VCC"), Vector2(pin.call("U2", "VCC").x, -280), Vector2(100, -280), Vector2(100, pin.call("U1", "3V3").y), pin.call("U1", "3V3")])
	oled.call("SCL", -260, "GP5")
	oled.call("SDA", -240, "GP4")
	canvas.commit()
	write_code("c", OLED_PROGRAM)
	await main.get_node("%CodePanel").build_and_run()
	var lit := func(p: String) -> int:
		var image: Image = part(p).get_node("Symbol/Screen").texture.get_image()
		return image.get_data().count(255)
	check("the OLED shows what the Pico draws over I2C", await until(func(): return lit.call("U2") == 128 * 8 + 32))
	shot("13_oled")

	# A 16x4 character LCD with a pin range, then an edit of it.
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 3: canvas.zoom_out()
	main.run_command("New Part")
	write.call("PartName", "GUI test LCD")
	choose.call("Behaviour", "Character LCD (parallel)")
	field.call("ScreenHeight").value = 4
	read.call("1 VSS 0V\n2 VDD 5V\n3 V0 Contrast\n4 RS\n5 R/W\n6 E\n7~14 DB0~DB7 Data\n15 A\n16 K")
	check("a pin range becomes single pins", editor._pins().size() == 16 and editor._pins()[13].name == "DB7" and editor._pins()[13].role == "D7")
	await wait(0.2)
	shot("14_lcd_editor")
	editor.get_ok_button().pressed.emit()
	editor.hide()
	await wait(0.2)
	await click(Vector2(330, 0))
	for pair in [["VSS", "GND"], ["VDD", "+3V3"], ["RS", "A"], ["E", "B"], ["DB4", "C"], ["DB5", "D"], ["DB6", "F"], ["DB7", "G"]]: label(pin.call("U2", pair[0]), pair[1])
	for pair in [["GP16", "A"], ["GP17", "B"], ["GP18", "C"], ["GP19", "D"], ["GP20", "F"], ["GP21", "G"], ["GND7", "GND"], ["3V3", "+3V3"]]: label(pin.call("U1", pair[0]), pair[1])
	canvas.commit()
	write_code("c", LCD_PROGRAM)
	await main.get_node("%CodePanel").build_and_run()
	check("the LCD shows text on its four lines", await until(func(): return lit.call("U2") > 300))
	await wait(0.3)
	shot("15_lcd")
	await key(KEY_ESCAPE)
	main.run_command("Edit Part")
	check("Edit Part needs a selected part", not editor.visible)
	await click(Vector2(330, 20))
	main.run_command("Edit Part")
	await wait(0.1)
	check("it opens with the part's pins and values", editor.visible and editor._pins().size() == 16 and field.call("ScreenHeight").value == 4)
	field.call("ScreenHeight").value = 2
	editor.get_ok_button().pressed.emit()
	editor.hide()
	await wait(0.5)
	check("placed parts change with it", part("U2").screen_size == Vector2i(16, 2) and part("U2").get_node("Symbol/Screen").texture.get_height() == 18)

	# A board: 28 pins on two sides, with live supply pins.
	main.run_command("New Part")
	write.call("PartName", "GUI test board")
	read.call("1,IOREF\n2,RESET\n3,3V3,output\n4,5V,output\n5,GND\n6,GND\n7,VIN\n8,A0\n9,A1\n10,A2\n11,A3\n12,A4\n13,A5\n14-27,D0-D13\n28,AREF")
	check("a board's supply outputs are found", editor._pins().size() == 28 and "5 V out" in editor._pins().map(func(p): return p.role))
	await wait(0.2)
	shot("16_board_editor")
	editor.get_ok_button().pressed.emit()
	editor.hide()
	canvas.cancel()
	var board: CustomPart = load("res://components/gui_test_board.tscn").instantiate()
	canvas.sheet.add_part(board)
	board.position = Vector2(0, 600)
	await wait(0.1)
	check("its 5V pin is live", board.volts("5V") == 5.0)
	for n in ["oled", "lcd", "board"]: DirAccess.remove_absolute(ProjectSettings.globalize_path("res://components/gui_test_%s.tscn" % n))
	main.get_node("%Symbols").reload()

func label(at: Vector2, net: String) -> void:
	var tag: PartNode = load("res://components/net_label.tscn").instantiate()
	tag.net = net
	canvas.sheet.add_part(tag)
	tag.position += at - tag.pins["1"].sheet_position()

## Fills the top page of the OLED and draws a short bar on the last one.
const OLED_PROGRAM := """#include "pico/stdlib.h"
#include "hardware/i2c.h"
static void cmd(uint8_t c) { uint8_t b[2] = {0x00, c}; i2c_write_blocking(i2c0, 0x3c, b, 2, false); }
int main(void) {
  i2c_init(i2c0, 400000);
  gpio_set_function(4, GPIO_FUNC_I2C); gpio_set_function(5, GPIO_FUNC_I2C);
  const uint8_t init[] = {0xae, 0xa8, 63, 0xd3, 0, 0x40, 0xa1, 0xc8, 0xda, 0x12, 0x81, 0x7f, 0xa4, 0xa6, 0xd5, 0x80, 0x8d, 0x14, 0x20, 0x00, 0x21, 0, 127, 0x22, 0, 7, 0xaf};
  for (unsigned i = 0; i < sizeof init; i++) cmd(init[i]);
  static uint8_t frame[1025] = {0x40};
  for (int i = 0; i < 128; i++) frame[1 + i] = 0xff;
  for (int i = 0; i < 4; i++) frame[1 + 7 * 128 + i] = 0xff;
  i2c_write_blocking(i2c0, 0x3c, frame, 1025, false);
  while (1) tight_loop_contents();
}
"""

const LCD_PROGRAM := """#include "pico/stdlib.h"
static void nibble(int rs, int n) {
  gpio_put(16, rs); for (int i = 0; i < 4; i++) gpio_put(18 + i, n >> i & 1);
  gpio_put(17, 1); sleep_us(1); gpio_put(17, 0); sleep_us(50);
}
static void send(int rs, int b) { nibble(rs, b >> 4); nibble(rs, b & 15); }
static void text(int at, const char *s) { send(0, 0x80 | at); while (*s) send(1, *s++); }
int main(void) {
  for (int i = 16; i < 22; i++) { gpio_init(i); gpio_set_dir(i, GPIO_OUT); }
  sleep_ms(2); nibble(0, 3); nibble(0, 3); nibble(0, 3); nibble(0, 2);
  send(0, 0x28); send(0, 0x0c); send(0, 0x01); sleep_ms(2); send(0, 0x06);
  text(0x00, "Hello, Workbench"); text(0x40, "Line 2: 0123456"); text(0x10, "Line 3: abcxyz"); text(0x50, "Line 4: 100% ok!");
  while (1) tight_loop_contents();
}
"""

func picos() -> void:
	var code := main.get_node("%CodePanel")
	var output := func() -> String: return main.get_node("%Console").get_node("%Output").text
	main._show_project("res://circuits/demo.tscn")
	await wait(0.3)
	for i in 5: canvas.zoom_out()
	canvas.place_part("res://components/pico.tscn")
	await click(Vector2(600, 0))
	main.canvas.zoom_to_fit()
	check("a second Pico can be placed", canvas.sheet.picos().size() == 2 and part("U2") != null)
	await wait(0.1)
	check("the new Pico is the active one", main.simulator.active == part("U2").board and main.get_node("%Boards").text == "U2")
	check("it starts empty while the first runs", not part("U2").board.emu.is_open and part("U1").board.is_live())
	write_code("c", "#include <stdio.h>\n#include \"pico/stdlib.h\"\nint main(void) {\n  stdio_init_all(); gpio_init(2); gpio_set_dir(2, GPIO_OUT); gpio_init(3);\n  while (1) { gpio_put(2, 1); printf(\"second %d\\n\", gpio_get(3)); sleep_ms(50); }\n}\n")
	await code.build_and_run()
	await wait(0.8)
	check("it runs its own program", "second 0" in output.call())
	check("the first one keeps running", part("U1").board.is_live() and part("U1").board.firmware.ends_with("gui_demo.uf2"))
	shot("11_two_picos")
	await key(KEY_SPACE)
	var times := [part("U1").board.emu.time_us, part("U2").board.emu.time_us]
	await wait(0.3)
	check("Space pauses both", part("U1").board.emu.time_us == times[0] and part("U2").board.emu.time_us == times[1])
	main.get_node("%StepTime").value = 25
	var before: float = main.simulator.time
	main.run_command("Step Forward")
	await wait(0.3)
	check("a step of 25 ms is 25 ms for the clock and both chips", is_equal_approx(main.simulator.time - before, 0.025) and range(2).all(func(i): return absf(part("U%d" % (i + 1)).board.emu.time_us - times[i] - 25000) < 50))
	await key(KEY_SPACE)
	main._set_speed(1)
	await wait(0.1)
	before = main.simulator.time
	await wait(0.5)
	check("a tenth of the speed: %.3f s in 0.5 s" % (main.simulator.time - before), absf(main.simulator.time - before - 0.05) < 0.02)
	main._set_speed(4)
	before = main.simulator.time
	await wait(0.5)
	check("fast forward: %.2f s in 0.5 s" % (main.simulator.time - before), main.simulator.time - before > 0.6)
	shot("fast_forward")
	main._set_speed(3)
	var x := func(p: String, n: String) -> Vector2: return part(p).pins[n].sheet_position()
	canvas.sheet.add_wire([x.call("U1", "3V3"), Vector2(450, x.call("U1", "3V3").y), Vector2(450, x.call("U2", "GP3").y), x.call("U2", "GP3")])
	check("a wire carries a signal from one to the other", await until(func(): return output.call().strip_edges().ends_with("second 1")))
	await click(Vector2(0, 60))
	check("clicking a Pico shows its console and code", main.get_node("%Boards").text == "U1" and "gui_demo" in output.call() and "second" not in code.get_node("%Code").text)
	main.simulator.paused = true
	await key(KEY_F5)
	await wait(0.2)
	check("Reset run starts everything from the beginning", not main.simulator.paused and main.simulator.time < 0.5 and [part("U1"), part("U2")].all(func(p): return p.board.emu.time_us < 5e5))
	var path := ProjectSettings.globalize_path("user://gui_test.prj")
	main._save_to(path)
	main._show_project(path)
	await wait(0.8)
	main.simulator.activate(part("U2").board)
	check("both come back from a saved circuit", "second" in output.call() and "second" in code.get_node("%Code").text and part("U1").board.firmware.ends_with("gui_demo.uf2"))
	await click(Vector2(600, 60))
	await key(KEY_DELETE)
	await wait(0.1)
	check("deleting one stops it", Board.all.size() == 2 and canvas.sheet.picos().size() == 1 and not Board.all.values()[1].emu.is_open)
	await key(KEY_Z, true)
	await wait(0.5)
	check("undo brings it back running", part("U2").board.is_live() and "second" in part("U2").board.console)
	DirAccess.remove_absolute(path)

func wires() -> void:
	var w := func(n: int) -> Wire: return canvas.sheet.get_node("Wires/Wire%d" % n)
	var net := func(p: String, n: String) -> int:
		canvas.sheet.trace_nets()
		return part(p).pins[n].net
	await mouse(Vector2(200, 150))
	await wait(0.1)
	check("a wire under the mouse lights up", w.call(4).get_node("Halo").visible)
	await click(Vector2(200, 150))
	check("clicking selects a wire", canvas.selection == [w.call(4)])
	await drag(Vector2(340, 170), Vector2(380, 170))
	check("dragging moves a wire", w.call(4).points[1].x == 380)
	check("a wire joined to it comes along", w.call(3).points[-1].x == 380 and net.call("D1", "K") == net.call("U1", "GND7") and net.call("D2", "K") == net.call("D1", "K"))
	shot("9_wire_moved")
	await drag(Vector2(110, 190), Vector2(110, 120))
	check("a straight wire between two pins bends", w.call(1).points.size() == 4 and net.call("R1", "1") == net.call("U1", "GP16"))
	await key(KEY_Z, true)
	await key(KEY_Z, true)
	check("undo", w.call(4).points[1].x == 340 and w.call(1).points.size() == 2)
	# A free wire moves as a whole, and its ends can be pulled.
	await key(KEY_W)
	await click(Vector2(140, -100))
	await click(Vector2(300, -100))
	await click(Vector2(300, -100), MOUSE_BUTTON_LEFT, {}, true)
	await key(KEY_ESCAPE)
	await drag(Vector2(220, -100), Vector2(240, -60))
	var free: Wire = canvas.sheet.wires()[-1]
	check("a free wire moves as a whole %s" % free.points, free.points == PackedVector2Array([Vector2(160, -60), Vector2(320, -60)]))
	await drag(Vector2(320, -60), Vector2(380, -60))
	check("its end can be pulled", free.points[-1] == Vector2(380, -60))
	# A wire on top of another one: the top one is picked and moved, the other stays.
	for x in [[260, 320], [200, 360]]:
		await key(KEY_W)
		await click(Vector2(x[0], -60))
		await click(Vector2(x[1], -60))
		if canvas.mode != 0: await click(Vector2(x[1], -60), MOUSE_BUTTON_LEFT, {}, true)
		await key(KEY_ESCAPE)
		var under := free.points
		var top: Wire = canvas.sheet.wires()[-1]
		await click(Vector2(290, -60))
		check("a click picks the top wire", top != free and canvas.selection == [top])
		await drag(Vector2(290, -60), Vector2(290, -100))
		check("it moves and the wire below stays %s" % top.points, free.points == under and top.segment_at(Vector2(290, -100)) >= 0)
		shot("17_overlap")
		for i in 2: await key(KEY_Z, true)
		free = canvas.sheet.wires()[-1]
	# Dragging a wire past others leaves them alone.
	await key(KEY_W)
	await click(Vector2(360, 170))
	await click(Vector2(390, 170))
	await click(Vector2(390, 170), MOUSE_BUTTON_LEFT, {}, true)
	await key(KEY_ESCAPE)
	var passed: Wire = canvas.sheet.wires()[-1]
	await drag(Vector2(340, 190), Vector2(420, 190))
	check("a dragged wire does not pick up others on its way", w.call(4).points[1].x == 420 and passed.points == PackedVector2Array([Vector2(360, 170), Vector2(390, 170)]))
	for i in 2: await key(KEY_Z, true)
	free = canvas.sheet.wires()[-1]
	# Junctions
	await key(KEY_W)
	await click(Vector2(250, -120))
	await click(Vector2(250, 0))
	await click(Vector2(250, 0), MOUSE_BUTTON_LEFT, {}, true)
	await key(KEY_ESCAPE)
	var cross: Wire = canvas.sheet.wires()[-1]
	canvas.sheet.trace_nets()
	check("crossing wires are separate", cross.net != free.net)
	await click(Vector2(251, -61))
	await click(Vector2(251, -61), MOUSE_BUTTON_LEFT, {}, true)
	canvas.sheet.trace_nets()
	check("a double click makes a junction that joins them", canvas.sheet.junctions().size() == 1 and cross.net == free.net)
	await mouse(Vector2(100, -100))
	await wait(0.1)
	shot("10_junction")
	await drag(Vector2(200, -60), Vector2(200, -90))
	canvas.sheet.trace_nets()
	check("the junction moves with the wire", canvas.sheet.junctions()[0].position == Vector2(250, -90) and cross.net == free.net)
	await click(Vector2(250, -90))
	await click(Vector2(350, -150))
	await click(Vector2(350, -150), MOUSE_BUTTON_LEFT, {}, true)
	canvas.sheet.trace_nets()
	check("clicking a junction starts a wire", canvas.sheet.wires()[-1].net == free.net and canvas.sheet.wires().size() == 16)
	await key(KEY_Z, true)
	await wait(0.5)
	await click(Vector2(250, -90))
	await click(Vector2(250, -90), MOUSE_BUTTON_LEFT, {}, true)
	check("a double click on it removes it", canvas.sheet.junctions().is_empty() and canvas.mode == 0)
	for i in 7: await key(KEY_Z, true)
	check("undo takes it all back", canvas.sheet.wires().size() == 13)
	# A wire that goes past a corner and back leaves no stub there.
	await key(KEY_W)
	await click(Vector2(140, -200))
	await click(Vector2(200, -180))
	await mouse(Vector2(200, -260))
	check("no stub while drawing %s" % canvas.draft.points, canvas.draft.points == PackedVector2Array([Vector2(140, -200), Vector2(200, -200), Vector2(200, -260)]))
	await click(Vector2(200, -260))
	await click(Vector2(200, -260), MOUSE_BUTTON_LEFT, {}, true)
	await key(KEY_ESCAPE)
	var bent: Wire = canvas.sheet.wires()[-1]
	check("a wire ends cleanly at its corner %s" % bent.points, bent.points == PackedVector2Array([Vector2(140, -200), Vector2(200, -200), Vector2(200, -260)]))
	await key(KEY_Z, true)
	var stub := PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(50, 20), Vector2(50, -60)])
	check("a stub that joins something stays", Wire.straight(stub, [Vector2(50, 20)]) == stub and Wire.straight(stub, [Vector2(50, 0)]).size() == 3)

const DRIVER := "always(function()\n    OUT1:set(IN1:high() and EN:high())\n    OUT2:set(IN2:high() and EN:high())\nend)"
const MOTOR := """always(function()
    local speed = 300 * (P:average() - N:average()) / 3.3
    spin(speed)
    show(round(speed), "rpm")
end)"""
const SENSOR := """input("temperature", 25, -40, 125)
i2c(0x48, SDA, SCL)
i2c.sends(function(index)
    local raw = round(temperature * 256)
    return index == 0 and raw >> 8 or raw & 255
end)
"""
const PANEL := """screen(32, 16)
spi(0, SCK, SDI, nil, CS)
at = 0
falls(CS, function() at = 0 end)
spi.receives(function(byte)
    if DC:low() then return end
    pixel(at % 32, at // 32, rgb(byte, 0, 255 - byte))
    at = at + 1
end)
"""

## Puts a part on the sheet that does what `program` says. Pins: "name side role" per line.
func programmed(pins: String, program: String, at: Vector2, labels: String) -> CustomPart:
	var list := []
	for line in pins.split(" "):
		var f := line.split(":")
		list.append({ "number": str(list.size() + 1), "name": f[0], "side": list.size() % 2, "role": PinTable.guess_role(f[0]) })
	var art := CustomPart.shapes_of(program).map(func(k): return PartArt.make(k, Rect2(-30, -20, 60, 40)))
	var p := PartFile.build({ "part_name": "Test", "behaviour": CustomPart.OWN, "program": program, "art": art }, list, root)
	root.remove_child(p)
	canvas.sheet.add_part(p)
	p.position = at
	var nets := labels.split(" ")
	for i in nets.size(): if nets[i] != "-": label(p.pins.values()[i].sheet_position(), nets[i])
	return p

func resistor(a: String, b: String, ohms: String, at: Vector2) -> PartNode:
	var r: PartNode = load("res://components/resistor.tscn").instantiate()
	r.ohms = ohms
	canvas.sheet.add_part(r)
	r.position = at
	label(r.pins["1"].sheet_position(), a)
	label(r.pins["2"].sheet_position(), b)
	return r

func python(code: String, want: String) -> bool:
	write_code("python", code)
	main.get_node("%CodePanel").build_and_run()
	var out: RichTextLabel = null
	for i in 80:
		await wait(0.1)
		if want in main.simulator.active.console: return true
	print(main.simulator.active.console.right(600))
	return false

func programmed_parts() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 4: canvas.zoom_out()
	# Without a program in the Pico: parts run by themselves.
	for pair in [["GND7", "GND"], ["3V3", "+3V3"], ["GP2", "SDA"], ["GP3", "SCL"], ["GP10", "I1"], ["GP11", "I2"], ["GP12", "E0"], ["GP18", "CK"], ["GP19", "DI"], ["GP17", "CS"], ["GP20", "DC"], ["GP26", "MID"]]:
		label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	var nand := programmed("A Y B GND", "always(function() Y:set(not (A:high() and B:high())) end)", Vector2(400, -300), "+3V3 OUT IN GND")
	resistor("+3V3", "IN", "10k", Vector2(400, -450))
	resistor("OUT", "FAR", "1k", Vector2(500, -450))
	var follow := programmed("A Y", "always(function() Y:set(A:low()) end)", Vector2(600, -300), "FAR -")
	canvas.sheet.dirty = true
	await wait(0.3)
	check("a chip works without a Pico, with a pull-up on its input", nand.volts("Y") == 0.0 and absf(nand.volts("B") - 3.3) < 0.01)
	check("and drives the next one through a resistor", follow.volts("Y") == 3.3 and follow.volts("A") < 0.01)
	resistor("+3V3", "MID", "10k", Vector2(400, 400))
	resistor("MID", "GND", "20k", Vector2(500, 400))
	var sensor := programmed("SDA SCL VCC GND", SENSOR, Vector2(400, -150), "SDA SCL +3V3 GND")
	resistor("+3V3", "SDA", "4k7", Vector2(600, 400))
	resistor("+3V3", "SCL", "4k7", Vector2(700, 400))
	var driver := programmed("IN1 OUT1 IN2 OUT2 EN GND", DRIVER, Vector2(400, 0), "I1 M1 I2 M2 EN GND")
	resistor("E0", "EN", "330", Vector2(800, 400))
	var motor := programmed("P N", MOTOR, Vector2(600, 0), "M1 M2")
	var panel := programmed("SCK SDI CS DC VCC GND", PANEL, Vector2(400, 200), "CK DI CS DC +3V3 GND")
	canvas.commit()
	check("the Pico reads a sensor of one's own over I2C", await python("from machine import Pin,I2C\ni=I2C(1,sda=Pin(2),scl=Pin(3))\nt=i.readfrom(0x48,2)\nprint('is',i.scan(),t[0]+t[1]/256)\n", "is [72] 25.0"))
	sensor.set("in_temperature", 31.5)
	check("its input is a property", "in_temperature" in sensor.fields().map(func(f): return f.name) and await python("from machine import Pin,SoftI2C\ni=SoftI2C(sda=Pin(2),scl=Pin(3))\nt=i.readfrom(0x48,2)\nprint('is',i.scan(),t[0]+t[1]/256)\n", "is [72] 31.5"))
	check("a divider gives a share of the voltage", await python("from machine import ADC\nimport time\na=ADC(26);time.sleep(0.02)\nprint('v=%.1f' % (a.read_u16()*3.3/65535))\n", "v=2.2") and absf(part("U1").volts("GP26") - 2.2) < 0.01)
	await python("from machine import Pin,PWM\nPin(10,1,value=1);Pin(11,1,value=0);p=PWM(Pin(12),freq=2000,duty_u16=32768)\nprint('on')\n", "on\n")
	check("a motor turns behind a driver, at the speed of the PWM", await until(func(): return motor.state.get("text") in ["149 rpm", "150 rpm", "151 rpm"]))
	await python("from machine import Pin,SPI\ns=SPI(0,baudrate=4000000,sck=Pin(18),mosi=Pin(19),miso=None)\ncs=Pin(17,1,value=1);dc=Pin(20,1,value=1)\ncs(0);s.write(bytes([255]*256+[0]*256));cs(1)\nprint('sent')\n", "sent\n")
	check("an SPI screen shows its picture", await until(func(): return panel.picture != null and panel.picture.get_image().get_pixel(5, 2).is_equal_approx(Color.RED) and panel.picture.get_image().get_pixel(31, 15).is_equal_approx(Color.BLUE)))
	canvas.zoom_to_fit()
	await wait(0.3)
	shot("18_programmed")
	sensor.program = "always(function() x = nothing + 1 end)"
	await wait(0.2)
	check("a mistake in a behavior shows on the sheet", sensor.value_text() != "" or sensor.state.is_empty())

## A part of the IC engine from the library. `labels`: nets of its pins in the order of the model.
func chip(model: String, at: Vector2, labels: String) -> CustomPart:
	var library := main.get_node("%PartLibrary")
	var p: CustomPart = library._build(ModelLibrary.symbol(model))
	p.get_parent().remove_child(p)
	canvas.sheet.add_part(p)
	p.position = at
	var nets := labels.split(" ")
	var names := p.model_pins()
	for i in nets.size(): if nets[i] != "-": label(p.pins[names[i]].sheet_position(), nets[i])
	return p

func simulated_parts() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 4: canvas.zoom_out()
	check("every model has a symbol that fits it", ModelLibrary.all().size() > 60 and ModelLibrary.all().keys().all(func(m):
		var p: CustomPart = main.get_node("%PartLibrary")._build(ModelLibrary.symbol(m))
		var fits := p.is_model()
		p.free()
		return fits))
	var found := ["NE555P", "SN74HC595N", "LM358P", "L298N", "D_Zener", "Q_NPN_BEC", "C_Polarized", "R_US", "MCP3008-x-P", "RP2040"].map(ModelLibrary.find)
	check("symbols of other libraries find their model %s" % [found], found == ["NE555", "74HC595", "LM358", "L298", "ZENER", "NPN", "C", "R", "MCP3008", ""])
	for pair in [["GND7", "GND"], ["3V3", "+3V3"], ["VBUS", "+5V"], ["GP2", "SDA"], ["GP3", "SCL"], ["GP10", "SER"], ["GP11", "CLK"], ["GP12", "LATCH"], ["GP13", "Q3"], ["GP14", "PWM"], ["GP16", "SO"], ["GP17", "CS"], ["GP18", "SCK"], ["GP19", "SI"], ["GP22", "BLINK"], ["GP26", "SLOW"]]:
		label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	# A 555 that makes 10 Hz, without the Pico.
	chip("TLC555", Vector2(500, -500), "GND T BLINK +3V3 - T DIS +3V3")
	resistor("+3V3", "DIS", "4k7", Vector2(400, -650))
	resistor("DIS", "T", "47k", Vector2(500, -650))
	var c := chip("C", Vector2(600, -650), "T GND")
	c.set("param_capacitance", "1.5 µF")
	c.refresh()
	check("values are properties", c.value_text() == "1.5 µF" and c.fields().any(func(f): return f.name == "param_capacitance"))
	var led: PartNode = load("res://components/led.tscn").instantiate()
	canvas.sheet.add_part(led)
	led.position = Vector2(700, -650)
	label(led.pins["A"].sheet_position(), "LIT")
	label(led.pins["K"].sheet_position(), "GND")
	resistor("BLINK", "LIT", "330", Vector2(800, -650))
	canvas.commit()
	var seen := {}
	for i in 60:
		await wait(0.02)
		seen[led.light > 0.5] = true
	check("a 555 blinks an LED without a Pico", seen.size() == 2)
	chip("74HC595", Vector2(500, -250), "- - Q3 - - - - GND - +3V3 CLK LATCH GND SER - +3V3")
	chip("DS3231", Vector2(800, -250), "- +3V3 - - - - - - - - - - GND - SDA SCL")
	chip("24C32", Vector2(800, 0), "GND GND GND GND SDA SCL GND +3V3")
	resistor("+3V3", "SDA", "4k7", Vector2(600, 450))
	resistor("+3V3", "SCL", "4k7", Vector2(700, 450))
	chip("MCP3008", Vector2(800, 250), "MID GND GND GND GND GND GND GND GND CS SI SO SCK GND +3V3 +3V3")
	resistor("+3V3", "MID", "10k", Vector2(400, 450))
	resistor("MID", "GND", "30k", Vector2(500, 450))
	resistor("PWM", "SLOW", "10k", Vector2(800, 450))
	chip("C", Vector2(900, 450), "SLOW GND").set("param_capacitance", "1u")
	var driver := chip("ULN2003", Vector2(500, 50), "PWM - - - - - - GND +5V - - - - - - COIL")
	var motor := chip("MOTOR", Vector2(500, 300), "+5V COIL")
	motor.set("param_volts", "5")
	canvas.commit()
	check("the Pico reads a clock and a memory over I2C", await python("from machine import Pin,I2C\nimport time\ni=I2C(1,sda=Pin(2),scl=Pin(3))\ni.writeto(0x50,bytes([1,0,42,43]))\ni.writeto_mem(0x68,0,bytes([0x58,0x59,0x23]))\ntime.sleep(3)\nprint('is',i.scan(),list(i.readfrom_mem(0x50,256,2,addrsize=16)),list(i.readfrom_mem(0x68,0,3)))\n", "is [80, 104] [42, 43] [1, 0, 0]"))
	check("and bit by bit", await python("from machine import Pin,SoftI2C\ni=SoftI2C(sda=Pin(2),scl=Pin(3))\nprint('is',i.scan(),list(i.readfrom_mem(0x50,256,2,addrsize=16)))\n", "is [80, 104] [42, 43]"))
	check("an MCP3008 measures a divider over SPI", await python("from machine import Pin,SPI\ns=SPI(0,baudrate=1000000,sck=Pin(18),mosi=Pin(19),miso=Pin(16))\ncs=Pin(17,1,value=1)\nb=bytearray(3)\ncs(0);s.write_readinto(bytes([1,0x80,0]),b);cs(1)\nprint('adc',((b[1]&3)<<8|b[2])//2)\n", "adc 38"))
	check("a 74HC595 takes bits from the Pico", await python("from machine import Pin\nd,c,l,q=Pin(10,1,value=0),Pin(11,1,value=0),Pin(12,1,value=0),Pin(13,0)\nr=[]\nfor v in (8,0xf7):\n  for i in range(7,-1,-1):\n    d(v>>i&1);c(1);c(0)\n  l(1);l(0);r.append(q())\nprint('q',r)\n", "q [1, 0]"))
	check("PWM through a resistor and capacitor is a steady voltage", await python("from machine import Pin,PWM,ADC\nimport time\na=ADC(26)      # also switches the pull-down of the pin off\np=PWM(Pin(14),freq=20000,duty_u16=32768)\ntime.sleep(0.3)\nprint('v=%.1f' % (a.read_u16()*3.3/65535))\n", "v=1.6") or "v=1.7" in main.simulator.active.console)
	check("and turns a motor behind a ULN2003 (%s)" % motor.value_text(), await until(func(): return motor.state.get("text", "").to_int() > 60))
	var emu: EmuClient = part("U1").board.emu
	var from := [Time.get_ticks_usec(), emu.time_us]
	await wait(2)
	var speed: float = (emu.time_us - from[1]) / (Time.get_ticks_usec() - from[0])
	check("in real time (%.2f)" % speed, speed > 0.9)
	canvas.zoom_to_fit()
	await wait(0.3)
	shot("30_simulated")
	main.get_node("%PartLibrary").open()
	main.get_node("%PartLibrary")._list_libraries(ModelLibrary.NAME)
	await wait(0.3)
	shot("31_models")
	main.get_node("%PartLibrary").hide()
	main.get_node("%PartLibrary").get_node("%Libraries").get_root().get_first_child().select(0)

## A chip that KiCad draws as several symbols is one chip in both simulations.
func chip_units() -> void:
	var pin := func(type: String, number: int, title: String, x: float, turn: int) -> String: return "(pin %s line (at %s 0 %d) (length 2.54) (name \"%s\" (effects (font (size 1.27 1.27)))) (number \"%d\" (effects (font (size 1.27 1.27)))))" % [type, x, turn, title, number]
	var symbol := "(symbol \"74xx:74HC04\" (property \"Reference\" \"U\" (at 0 0 0)) (property \"Value\" \"74HC04\" (at 0 0 0))"
	for u in 6:
		var at: Array = [[1, 2], [3, 4], [5, 6], [9, 8], [11, 10], [13, 12]][u]
		symbol += "(symbol \"74HC04_%d_1\" %s %s)" % [u + 1, pin.call("input", at[0], "~", -7.62, 0), pin.call("output", at[1], "~", 7.62, 180)]
	symbol += "(symbol \"74HC04_7_1\" %s %s))" % [pin.call("power_in", 14, "VCC", -7.62, 0), pin.call("power_in", 7, "GND", 7.62, 180)]
	var parts := ""
	var labels := ""
	var i := 0
	for one in [[1, "A", "B"], [2, "B", "C"], [7, "+3V3", "GND"]]:
		var y := 50.8 + 25.4 * i
		parts += "(symbol (lib_id \"74xx:74HC04\") (at 101.6 %s 0) (unit %d) (uuid \"00000000-0000-0000-0000-00000000000%d\") (property \"Reference\" \"U1\" (at 101.6 %s 0)) (property \"Value\" \"74HC04\" (at 101.6 %s 0)))" % [y, one[0], i + 1, y, y]
		for k in 2: labels += "(global_label \"%s\" (shape input) (at %s %s 0) (uuid \"00000000-0000-0000-0000-0000000001%d%d\"))" % [one[1 + k], 93.98 + 15.24 * k, y, i, k]
		i += 1
	var path := OS.get_user_data_dir().path_join("units.kicad_sch")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("(kicad_sch (version 20250114) (generator \"eeschema\") (uuid \"00000000-0000-0000-0000-000000000999\") (paper \"A4\") (lib_symbols %s) %s %s (sheet_instances (path \"/\" (page \"1\"))))" % [symbol, parts, labels])
	file.close()
	main._show_project(path)
	await wait(0.3)
	var sheet: Sheet = main.schematic.sheet
	var first: KicadPart = sheet.get_node("Parts/U1A")
	check("the units know each other", first.pack().size() == 3 and first.is_model())
	check("one of them speaks for the chip", first.engine_model()[2].size() == 14 and sheet.get_node("Parts/U1B").engine_model() == [])
	for pair in [["+3V3", "+3V3", 3.3], ["GND", "GND", 0.0], ["A", "+3V3", 3.3]]:
		var source: PartNode = load("res://components/power_3v3.tscn" if pair[1] == "+3V3" else "res://components/gnd.tscn").instantiate()
		canvas.sheet.add_part(source)
		source.position = Vector2(2000, 300 * canvas.sheet.parts().size())
		label(source.pins.values()[0].sheet_position(), pair[0])
	canvas.commit()
	await until(func(): return is_equal_approx(snappedf(canvas.sheet.get_node("Parts/U1B").pins.values()[1].volts, 0.1), 3.3))
	var outs := ["U1A", "U1B"].map(func(n): return canvas.sheet.get_node("Parts/" + n).pins.values()[1].volts)
	check("both inverters work, with supply from the third unit: %s" % [outs], outs[0] < 0.2 and outs[1] > 3.1)
	DirAccess.remove_absolute(path)

## Moves the mouse in a window of its own, in the coordinates of the part that is drawn there.
func in_editor(at: Vector2, pressed: Variant = null) -> void:
	var area: PartCanvas = main.get_node("%PartEditor").get_node("%Canvas")
	var event: InputEventMouse = InputEventMouseMotion.new() if pressed == null else InputEventMouseButton.new()
	event.position = area.get_global_transform() * (area._origin + at * area._zoom)
	event.global_position = event.position
	if pressed != null:
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
	area.get_window().push_input(event)
	await process_frame

func drag_in_editor(from: Vector2, to: Vector2) -> void:
	await in_editor(from)
	await in_editor(from, true)
	for i in 4: await in_editor(from.lerp(to, (i + 1) / 4.0))
	await in_editor(to, false)

func step(index: int) -> void: main.get_node("%PartEditor").get_node("%Steps").current_tab = index

func part_library() -> void:
	var library := main.get_node("%PartLibrary")
	var editor := main.get_node("%PartEditor")
	var ui := func(n: String) -> Control: return library.get_node("%" + n)
	var find := func(text: String) -> Array:
		ui.call("Search").text = text
		library._list_parts()
		return ui.call("Parts").get_root().get_children().map(func(i): return i.get_text(0))
	var edit := func(n: String) -> Control: return editor.get_node("%" + n)
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 3: canvas.zoom_out()
	main.get_node("Layout/Toolbar/Row/Library").pressed.emit()
	await wait(0.2)
	check("the library opens with the parts that are there", library.visible and "Raspberry Pi Pico" in find.call(""))
	library.import(["kicad.kicad_sym", "eagle.lbr", "kicad5.lib"].map(func(f): return ProjectSettings.globalize_path("res://tests/libraries/test_" + f)))
	for i in 10: if await until(func(): return not library._reading): break
	check("KiCad and Eagle libraries are read", "test_kicad.kicad_sym: 3 symbols" in ui.call("Status").text and "test_eagle.lbr: 1 symbols" in ui.call("Status").text and "test_kicad5.lib: 1 symbols" in ui.call("Status").text)
	ui.call("Libraries").get_root().get_first_child().select(0)
	check("search finds names and descriptions", "SN74HC00" in find.call("nand gate") and "74HC00" in find.call("nand gate") and "LM35" in find.call("lm35") and find.call("xyzzy") == [])
	find.call("sn74")
	await wait(0.2)
	shot("19_library")
	var gate: CustomPart = ui.call("Preview").part
	check("the units of a chip become one part, with its power pins", gate.pins.size() == 8 and gate.roles.VCC == "Supply" and gate.roles.GND == "Ground")
	check("every pin is on the grid", gate.pins.values().all(func(p): return p.position == p.position.snappedf(10)))
	find.call("74AHC")
	check("a KiCad part that extends another one has its pins", ui.call("Preview").part.pins.size() == 8)
	library._list_libraries("test_kicad5.lib")
	find.call("ne555")
	await wait(0.1)
	check("a KiCad symbol of a known chip works at once", ui.call("Preview").part.model == "NE555" and ui.call("Preview").part.simulates())
	shot("19b_ne555")
	check("a KiCad 5 symbol has its pins", ui.call("Preview").part.pins.size() == 8)
	library._list_libraries("test_eagle.lbr")
	find.call("lm35")
	await wait(0.1)
	shot("19c_lm35")
	var eagle: CustomPart = ui.call("Preview").part
	check("an Eagle symbol has its pins and numbers", eagle.pins.values().map(func(p): return p.number + p.label) == ["1VDD", "3GND", "2OUT"] and eagle.roles.OUT == "Output")

	# Place a symbol that does nothing yet, then add what it does.
	ui.call("Libraries").get_root().get_first_child().select(0)
	find.call("tmp102")
	check("a symbol without a model gets one: %s" % ui.call("Facts").text, ui.call("Behavior").tooltip_text == "Edit its behavior")
	ui.call("Place").pressed.emit()
	await wait(0.2)
	await click(Vector2(330, 0))
	check("it can be placed and is one of your own parts", part("U2") is CustomPart and part("U2").simulates() and FileAccess.file_exists("res://components/tmp_102.tscn"))
	for pair in [["SDA", "SDA"], ["SCL", "SCL"], ["V+", "+3V3"], ["GND", "GND"]]: label(part("U2").pins[pair[0]].sheet_position(), pair[1])
	for pair in [["GP4", "SDA"], ["GP5", "SCL"], ["3V3", "+3V3"], ["GND7", "GND"]]: label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	canvas.commit()
	canvas.cancel()
	await click(Vector2(360, 30))
	main.get_node("Layout/Toolbar/Row/EditPart").pressed.emit()
	await wait(0.2)
	shot("20_symbol_step")
	check("the toolbar edits the selected part", editor.visible and edit.call("PartName").text == "TMP102" and editor._free)
	step(1)
	for i in edit.call("Examples").item_count: if "I2C sensor" in edit.call("Examples").get_item_text(i): editor._on_example_chosen(i)
	await wait(0.4)
	shot("21_behavior_step")
	check("an example fits the part", "No mistakes" in edit.call("CodeProblem").text and "SDA, SCL" in edit.call("Code").text)
	check("what it shows appears on the part", editor._art.any(func(s): return s.kind == "readout") and editor._part.state.get("text") == "25 C")
	edit.call("Code").text = "i2c(0x48, SDA SCL)"
	editor._on_code_changed()
	check("a mistake is shown with its line", edit.call("CodeProblem").text.begins_with("line 1:"))
	for i in edit.call("Examples").item_count: if "I2C sensor" in edit.call("Examples").get_item_text(i): editor._on_example_chosen(i)
	await wait(0.1)
	editor.get_ok_button().pressed.emit()
	editor.hide()
	await wait(0.4)
	check("the placed part works now", part("U2").simulates())
	resistor("+3V3", "SDA", "4k7", Vector2(330, 250))
	resistor("+3V3", "SCL", "4k7", Vector2(330, 300))
	check("the Pico reads the part from the library", await python("from machine import Pin,I2C\ni=I2C(0,sda=Pin(4),scl=Pin(5))\nt=i.readfrom_mem(0x48,0,2)\nprint('is',t[0]+t[1]/256)\n", "is 25.0"))
	shot("22_library_part")

	# A component from scratch, drawn by hand.
	canvas.cancel()
	main.get_node("Layout/Toolbar/Row/NewPart").pressed.emit()
	await wait(0.2)
	check("the toolbar makes a new part", editor.visible and edit.call("Rows").get_child_count() == 0)
	edit.call("PartName").text = "GUI test motor"
	step(1)
	for i in edit.call("Examples").item_count: if edit.call("Examples").get_item_text(i) == "DC motor": editor._on_example_chosen(i)
	await wait(0.1)
	check("an example brings its pins and shapes", editor._pins().map(func(p): return p.name) == ["P", "N"] and editor._art.map(func(s): return s.kind) == ["shaft", "readout"])
	var bench: TryBench = edit.call("TryBench")
	bench._levels = { "P": 2, "N": 1 }
	var runs: bool = await until(func(): return editor._part.state.get("text") == "3300 rpm")
	check("Try it runs the part", runs)
	step(0)
	await wait(0.2)
	edit.call("Tools").get_node("Circle").pressed.emit()
	await drag_in_editor(Vector2(-60, -60), Vector2(60, 60))
	check("a circle can be drawn", editor._art.size() == 3 and editor._art[2].rect == Rect2(-60, -60, 120, 120))
	editor._move_shape(false)
	edit.call("ShapeFill").color = Color("39435a")
	editor._on_shape_edited()
	check("and gets a color", editor._art[0].fill == Color("39435a"))
	var pin_at: Vector2 = editor._part.pins.P.position
	edit.call("Tools").get_node("Select").pressed.emit()      # a drawing tool stays until then
	await drag_in_editor(pin_at, Vector2(-100, 30))
	check("pin names are white only on dark shapes", not editor._part.is_dark_at(Vector2(-76, 30)) and editor._part.is_dark_at(Vector2(0, 40)))
	check("a pin can be dragged", editor._free and editor._part.pins.P.position == Vector2(-100, 30) and editor._pins()[0].at == Vector2(-100, 30))
	await wait(0.1)
	shot("23_look_step")
	editor.undo()
	check("undo puts it back", not editor._free and editor._part.pins.P.position == pin_at)
	editor.redo()
	check("and redo", editor._free and editor._part.pins.P.position == Vector2(-100, 30))
	editor.get_ok_button().pressed.emit()
	editor.hide()
	await wait(0.2)
	await click(Vector2(-330, 0))
	check("a part keeps its drawing", part("U3").free_layout and part("U3").pins.P.position == Vector2(-100, 30) and part("U3").art.size() == 4)
	editor.hide()
	for f in ["components/tmp_102.tscn", "components/gui_test_motor.tscn"]: DirAccess.remove_absolute(ProjectSettings.globalize_path("res://" + f))
	for f in ["test_kicad.kicad_sym", "test_eagle.lbr", "test_kicad5.lib"]: DirAccess.remove_absolute(SymbolLibrary.folder().path_join(f))
	main.get_node("%Symbols").reload()

## A real click on a control, also in a dialog.
func press(control: Control, at := Vector2(-1, -1)) -> void:
	var place := control.get_global_rect().position + (control.size / 2 if at.x < 0 else at)
	var window := control.get_window()
	if window != root: place += Vector2(window.position)
	for step in 3:
		var event: InputEventMouse = InputEventMouseMotion.new() if step == 0 else InputEventMouseButton.new()
		event.position = place
		event.global_position = place
		if step:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = step == 1
		root.push_input(event)
		await process_frame

func editor_choices() -> void:
	var editor := main.get_node("%PartEditor")
	var library := main.get_node("%PartLibrary")
	var edit := func(n: String) -> Node: return editor.get_node("%" + n)
	canvas.cancel()
	main.get_node("Layout/Toolbar/Row/NewPart").pressed.emit()
	await wait(0.2)

	# Every part of the list gives its symbol, also without an imported library.
	for part_name in ["Resistor", "Raspberry Pi Pico", "LED", "Button"]:
		await press(editor.get_node("Layout/Top/FromLibrary"))
		await wait(0.2)
		check("a click opens the library", library.visible)
		library.get_node("%Search").text = part_name
		library._list_parts()
		if library._part().is_empty(): print("      no part ", part_name)
		var pins: int = library.get_node("%Preview").part.pins.size()
		await wait(0.1)
		await press(library.get_node("%Use"))
		await wait(0.2)
		check("a click uses the symbol of %s: %d pins, %d shapes" % [part_name, edit.call("Rows").get_child_count(), editor._art.size()], not library.visible and edit.call("Rows").get_child_count() == pins and editor._art.size() > 0)
		shot("24_symbol_" + part_name.to_lower().replace(" ", "_"))
	editor.hide()

	# The box around a part is a choice.
	main.get_node("Layout/Toolbar/Row/NewPart").pressed.emit()
	await wait(0.2)
	edit.call("Table").text = "1 A Input\n2 B Input\n3 Y Output"
	editor._on_read_pins()
	var body := func() -> bool: return editor._part.get_node("Symbol/Body").visible
	check("a new part has no box", not body.call() and not edit.call("BodyColor").visible)
	await wait(0.1)
	shot("25_no_box")
	await press(edit.call("HasBox"), Vector2(10, edit.call("HasBox").size.y / 2))
	check("a click adds the box", body.call() and edit.call("BodyColor").visible)
	await wait(0.1)
	shot("26_box")
	editor.hide()

## The handbook: each section can be shown, each example is right and can be used.
func manual() -> void:
	var editor := main.get_node("%PartEditor")
	var book: BehaviorManual = editor.get_node("Manual")
	main.get_node("Layout/Toolbar/Row/NewPart").pressed.emit()
	await wait(0.2)
	step(1)
	await wait(0.1)
	check("the handbook is a window of its own", book.force_native)
	book.force_native = false      # the test stays in one window
	await press(editor.get_node("Layout/Columns/Pages/BehaviorPage/Helpers/Help"))
	await wait(0.2)
	check("a click opens the handbook", book.visible)
	var text: RichTextLabel = book.get_node("%Text")
	var item: TreeItem = book.get_node("%Contents").get_root().get_first_child()
	var chapter := 1
	var leftover := []
	while item:
		item.select(0)
		await wait(0.1)
		shot("30_manual_%d" % chapter)
		var plain := text.get_parsed_text()
		if not item.get_text(0) in plain or RegEx.create_from_string("\\[/?(b|code|cell)\\b|\\*\\*\\w+\\*\\*").search(plain): leftover.append(chapter)
		item = item.get_next()
		chapter += 1
	check("all %d chapters can be shown %s" % [chapter - 1, leftover], chapter == 9 and leftover.is_empty())
	var wrong := []
	for e in book.examples:
		var names: Array = Array(e.pins.split(" ")).map(func(p): return p.get_slice("=", 0))
		var p := PartFile.build({ "behaviour": CustomPart.OWN }, names.map(func(n): return { "number": "1", "name": n, "side": 0, "role": "Signal" }), root)
		p.program = BehaviourExamples.program_for(e, p.pin_names())
		var error: String = editor.get_node("%TryBench").check(p)
		if error: wrong.append(error)
		p.free()
	check("the %d handbook examples have no mistakes %s" % [book.examples.size(), wrong], book.examples.size() > 10 and wrong.is_empty())
	book.get_node("%Search").text = "pullup"
	book._on_search_changed("pullup")
	await wait(0.1)
	check("the handbook can be searched", "2-4" in book.get_node("%Contents").get_selected().get_text(0))
	shot("31_manual_search")
	book._on_link("use:0")
	await wait(0.1)
	check("an example goes into the editor", "A:high() and B:high()" in editor.get_node("%Code").text and editor.get_node("%Rows").get_child_count() == 3)
	book.hide()
	book.force_native = true
	editor.hide()

const MISTAKES := [
	["always(function()\n  if A then Y:set(1) end\nend)", "line 2: A is a pin: write A:high()"],
	["always(function() Y = 1 end)", "line 1: Y is a pin: write Y:set"],
	["always(function()\n\n  Y:set(B:high())\nend)", "line 3: 'B' is not a pin or a variable"],
	["Y:set(A:high())", "line 1: a pin can only be read inside a function"],
	["always(function() Y:set(1)", "line 1: 'end' expected"],
	["while true do end", "line 1: this never ends"],
	["t = {}\nfor i = 1, 1e9 do t[i] = i end", "e"],
	["x = 'a'\nwhile true do x = x .. x end", "not enough memory"],
	["os.execute('calc')", "'os' is not a pin"],
	["load('x = 1')", "'load' is not a pin"],
	["x = ('a'):find('a')", "line 1: attempt to call a nil value (method 'find')"],
	["rises(A, 5)", "line 1: bad argument #2 to 'rises'"],
	["i2c.sends(function() end)", "line 1: describe the bus first"],
	["map = 5", "line 1: 'map' has a meaning of its own"],
	["-- A = 1\nlocal t = { x = 1, 'A then' } --[[ if A then\n]]\nfunction f(a, ...) return a, t.y, select('#', ...) end\ngoto done\n::done::", ""],
]

## Every example has to be right, with its own pin names and with those of a datasheet.
func examples() -> void:
	var bench: TryBench = main.get_node("%PartEditor").get_node("%TryBench")
	var wrong := []
	for e in BehaviourExamples.LIST:
		for variant in 4:
			var names: Array = Array(e.pins.split(" ")).map(func(p):
				var all := [p.get_slice("=", 0)] + Array(p.substr(p.find("=") + 1).split(",")) if p.count("=") else [p]
				return all[mini(variant, all.size() - 1)])
			var pins := names.map(func(n): return { "number": "1", "name": n, "side": 0, "role": "Signal" })
			var p := PartFile.build({ "behaviour": CustomPart.OWN }, pins, root)
			p.program = BehaviourExamples.program_for(e, p.pin_names())
			var error := bench.check(p)
			if error: wrong.append("%s %s: %s" % [e.title, names, error])
			p.free()
	check("all examples are right %s" % [wrong], wrong.is_empty())
	# Mistakes are found, and a program cannot leave its box.
	var missed := []
	for pair in MISTAKES:
		var p := PartFile.build({ "behaviour": CustomPart.OWN }, ["A", "Y"].map(func(n): return { "number": "1", "name": n, "side": 0, "role": "Signal" }), root)
		p.program = pair[0]
		var error := bench.check(p)
		if error != "" if pair[1] == "" else not pair[1] in error: missed.append([pair[0], error])
		p.free()
	check("mistakes are explained %s" % [missed], missed.is_empty())

## Playground and schematic are one circuit: what changes in one changes in the other, and one file keeps both.
func tabs() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	var play := canvas
	var drawing: SchematicCanvas = main.get_node("%Schematic")
	var same := func() -> bool: return CircuitSync.same(play.sheet, drawing.sheet)
	var count := func(c: SchematicCanvas) -> Array: return [c.sheet.parts().size(), c.sheet.wires().size()]
	check("the schematic is made from the playground", same.call() and count.call(play) == count.call(drawing))
	play.select_parts(["R1"])
	var bar: TabBar = main.get_node("%Tabs")
	await press(bar, bar.get_tab_rect(1).get_center())
	await wait(0.2)
	shot("40_schematic")
	check("a click on the tab shows it, with the same part selected", drawing.visible and not play.visible and drawing.selection.map(func(i): return String(i.name)) == ["R1"])
	check("it has a symbol instead of the board", not "board" in drawing.sheet.get_node("Parts/U1") and drawing.sheet.get_node("Parts/U1").component() == "res://components/pico.tscn")
	check("the simulation goes on", await until(func(): return part("D1").light > 0.5))

	# Draw in the schematic. From here `canvas` is the schematic, so that the mouse goes there.
	canvas = drawing
	var pins := func(c: SchematicCanvas, ref: String) -> Dictionary: return c.sheet.get_node("Parts/" + ref).pins
	main.place_part("res://components/led.tscn")
	await click(Vector2(0, 340))
	check("a part added in the schematic is in the playground", play.sheet.has_node("Parts/D4") and same.call())
	for pair in [["A", "GP18"], ["K", "GND"]]:
		if pair[1] == "GND": label(pins.call(drawing, "D4").K.sheet_position(), "GND")
		else: drawing.sheet.add_wire([pins.call(drawing, "D4").A.sheet_position(), pins.call(drawing, "U1").GP18.sheet_position()])
	drawing.commit()
	check("so are its wires", same.call())
	var joined := func() -> bool:
		play.sheet.trace_nets()
		return pins.call(play, "D4").A.net == pins.call(play, "U1").GP18.net
	check("and they connect the same pins", joined.call())
	shot("41_schematic_part")
	await key(KEY_Z, true)
	check("undo takes it back in both", same.call() and not joined.call())
	await key(KEY_Y, true)
	check("and redo", same.call() and joined.call())
	drawing.select_parts(["R2"])
	await key(KEY_DELETE)
	check("a part deleted in the schematic leaves the playground", not play.sheet.has_node("Parts/R2") and same.call())
	drawing.sheet.get_node("Parts/R1").set(drawing.sheet.get_node("Parts/R1").fields()[0].name, "1k")
	drawing.commit()
	check("values go along", same.call())
	canvas = play
	main.playground()
	await wait(0.3)
	shot("42_playground_after")
	main.place_part("res://components/resistor.tscn")
	await click(Vector2(-200, -120))
	check("a part added in the playground is in the schematic", CircuitSync.real_parts(drawing.sheet).size() == 10 and same.call())

	# One file.
	var path := ProjectSettings.globalize_path("user://gui_test.prj")
	var before := [count.call(play), count.call(drawing)]
	main._save_to(path)
	var zip := ZIPReader.new()
	zip.open(path)
	check("the project file holds both drawings", zip.get_files().has("gui_test.ply") and zip.get_files().has("gui_test.sch"))
	zip.close()
	main._show_project(path)
	await wait(0.4)
	check("it opens as it was", [count.call(play), count.call(drawing)] == before and same.call() and main.project_path == path and not main.unsaved)
	var alone := path.get_basename() + ".sch"
	main._save_to(alone)
	main._show_project(alone)
	await wait(0.4)
	check("a schematic alone makes the playground", same.call() and play.sheet.picos().size() == 1 and CircuitSync.real_parts(play.sheet).size() == 10)
	check("and saving asks for a project", main.project_path == "")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(alone)

## The board is made from the circuit, can be drawn, checked, saved and exported.
func inspect() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	var found := func() -> Array: return ElectricalCheck.run(canvas.sheet).map(func(p): return p.text)
	check("the demo has no electrical problems %s" % [found.call()], found.call().is_empty())
	label(part("U1").pins.GND7.sheet_position(), "ONCE")
	var power: PartNode = load("res://components/power_3v3.tscn").instantiate()
	canvas.sheet.add_part(power)
	power.position = part("U1").pins.GND7.sheet_position() - power.pins["1"].position
	canvas.sheet.add_wire([Vector2(600, -300), Vector2(650, -300)])
	var made: CustomPart = main.get_node("%PartLibrary")._build(ModelLibrary.symbol("NE555"))
	PartFile.write(made, "res://components/gui_test_555.tscn")
	made.free()
	var chip_555: CustomPart = load("res://components/gui_test_555.tscn").instantiate()
	canvas.sheet.add_part(chip_555)
	chip_555.position = Vector2(600, -500)
	label(chip_555.pins[chip_555.model_pins()[0]].sheet_position(), "GND")
	canvas.commit()
	var texts: Array = found.call()
	shot("45_faulty")
	check("it finds a short, a lonely label, a loose wire and a chip without power %s" % [texts], texts.any(func(t): return "are joined" in t) and "The label ONCE is there only once" in texts
		and texts.count("A wire ends without a connection") == 2 and texts.any(func(t): return "VCC is not connected" in t))
	main.electrical_check()
	var report := main.get_node("%Report")
	var list: Tree = report.get_node("%List")
	check("the window lists them", report.visible and list.get_root().get_child_count() == texts.size())
	for item in list.get_root().get_children(): if "VCC" in item.get_text(0): item.select(0)
	check("a click shows the part", canvas.selection == [chip_555])
	await wait(0.1)
	shot("46_check")
	main.parts_list()
	var lines: Array = report._lines
	check("equal parts are one line", lines.reduce(func(n, l): return n + l.count, 0) == CircuitSync.real_parts(canvas.sheet).size() and lines.any(func(l): return l.refs == ["R1", "R2", "R3"] and l.footprint != ""))
	check("it can be saved as a table", PartsList.to_csv([{ "count": 2, "refs": ["R1", "R2"], "value": "4\"", "name": "Resistor", "footprint": "F" }]).ends_with("2,\"R1, R2\",\"4\"\"\",Resistor,F\r\n"))
	await wait(0.1)
	shot("47_parts")
	report.hide()

func sheets() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.4)
	var play := canvas
	main.schematic_tab()
	canvas = main.schematic
	await wait(0.3)
	canvas.show_point(Vector2(300, 0))
	# A bus, and wires that take their names from it.
	await key(KEY_B)
	check("B draws buses", main.get_node("%ToolStrip").tool == "Bus" or await until(func(): return main.get_node("%ToolStrip").tool == "Bus"))
	await click(Vector2(300, -100))
	await click(Vector2(300, 100))
	await click(Vector2(300, 100), MOUSE_BUTTON_LEFT, {}, true)
	await key(KEY_ESCAPE)
	check("the bus is there", canvas.sheet.buses().size() == 1 and canvas.sheet.wires().is_empty())
	await key(KEY_W)
	for y in [-60, -40]:
		await click(Vector2(220, y))
		await click(Vector2(300, y))
	for y in [0, 20]:
		await click(Vector2(380, y))
		await click(Vector2(300, y))
	await key(KEY_ESCAPE)
	var names := func() -> Array: return canvas.sheet.parts().filter(func(p): return p.net_name()).map(func(p): return p.net_name())
	check("wires on it get the next names %s" % [names.call()], names.call() == ["D0", "D1", "D2", "D3"] and canvas.sheet.wires().size() == 4)
	canvas.sheet.trace_nets()
	check("the bus joins nothing", canvas.sheet.wires().map(func(w): return w.net).all(func(n): return canvas.sheet.wires().filter(func(w): return w.net == n).size() == 1))
	await click(Vector2(300, 80))
	check("its names are a property", canvas.selection == canvas.sheet.buses() and main.get_node("%Properties").part == canvas.selection[0])
	canvas.selection[0].members = "A[3..1] SCK"
	check("names are ranges or words", canvas.selection[0].names() == PackedStringArray(["A3", "A2", "A1", "SCK"]))
	shot("48_bus")
	# A second sheet. Labels join across sheets.
	canvas.add_sheet()
	await wait(0.2)
	var pages := main.get_node("%Pages").get_node("Tabs")
	check("a new sheet is shown", canvas.page() == 1 and pages.tab_count == 2 and pages.current_tab == 1 and play.sheet.pages.size() == 2)
	var led: PartNode = load("res://components/led.tscn").instantiate()
	canvas.sheet.add_part(led)
	led.position = Vector2(canvas.sheet.pitch, 0)
	label(led.pins.A.sheet_position(), "FAR")
	label(canvas.sheet.get_node("Parts/U1").pins.GP2.sheet_position(), "FAR")
	canvas.commit()
	canvas.sheet.trace_nets()
	check("a label joins two sheets", led.pins.A.net == canvas.sheet.get_node("Parts/U1").pins.GP2.net and CircuitSync.same(play.sheet, canvas.sheet))
	shot("49_second_sheet")
	canvas.rename_sheet(1, "Lights")
	await wait(0.1)
	check("it can be renamed", pages.get_tab_title(1) == "Lights")
	check("a sheet with parts stays", not canvas.remove_sheet(1) and canvas.sheet.pages.size() == 2)
	var path := ProjectSettings.globalize_path("user://gui_test.prj")
	main._save_to(path)
	main._show_project(path)
	await wait(0.4)
	check("sheets and buses are saved", canvas.sheet.pages == PackedStringArray(["Sheet 1", "Lights"]) and canvas.sheet.buses().size() == 1 and canvas.sheet.buses()[0].members == "A[3..1] SCK")
	DirAccess.remove_absolute(path)
	canvas.add_sheet()
	check("an empty one can go", canvas.remove_sheet(2) and canvas.sheet.pages.size() == 2)
	main.playground()
	canvas = play
	await wait(0.2)

func pcb() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	main.pcb_tab()
	await wait(0.3)
	shot("50_pcb")
	var board := area.board
	check("every part has a footprint", board.refs().size() == 9 and board.items.size() == 58)
	check("lines show what to connect", board.ratsnest.size() > 8)
	check("new parts fit on the board", not board.check().any(func(p): return "Not connected" not in p.text))
	var mouse_on := func(at: Vector2, down: Variant = null) -> void:
		var event: InputEventMouse = InputEventMouseMotion.new() if down == null else InputEventMouseButton.new()
		event.position = area.get_global_transform() * (area._origin + at * area._zoom)
		event.global_position = event.position
		if down == null: event.button_mask = MOUSE_BUTTON_MASK_LEFT
		else:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = down
		root.push_input(event)
		await process_frame
	var tap := func(at: Vector2) -> void:
		await mouse_on.call(at, true)
		await mouse_on.call(at, false)
	var pad := func(key_name: String) -> Dictionary: return board.items.filter(func(i): return i.key == key_name)[0]

	# Move, turn and flip a part.
	board.outline = PcbBoard.corners(Rect2(0, 0, 90, 70))
	var spots := { "U1": [20, 35], "R1": [45, 60], "D1": [60, 60], "R2": [45, 50], "D2": [60, 50], "R3": [45, 20], "D3": [60, 20], "SW1": [45, 10], "SW2": [60, 10] }
	for r in spots: board.parts[r].at = spots[r]
	area.commit()
	area.zoom_to_fit()
	await mouse_on.call(Vector2(45, 60), true)
	for i in 4: await mouse_on.call(Vector2(45, 60 + i))
	await mouse_on.call(Vector2(45, 63), false)
	check("a part can be dragged", PcbBoard.vec(board.parts.R1.at) == Vector2(45, 63))
	await key(KEY_R)
	check("turned", board.parts.R1.angle != 0)
	await key(KEY_Z, true)
	check("undone", board.parts.R1.angle == 0)
	area.select_parts(["R1"])
	await key(KEY_F)
	check("put on the back", board.parts.R1.back)
	await key(KEY_Z, true)

	# Draw tracks with the mouse.
	var open := board.ratsnest.size()
	await key(KEY_W)
	await tap.call(pad.call("R1/2").at)
	await tap.call(pad.call("D1/A").at)
	check("a track joins two pads", board.tracks.size() > 0 and board.ratsnest.size() == open - 1)
	var count := board.tracks.size()
	await tap.call(pad.call("R2/2").at)
	await tap.call(pad.call("D2/K").at)
	check("a track to another net is refused", board.tracks.size() == count)
	area.cancel()
	area.cancel()
	area.layer = PcbBoard.BACK
	editor._on_fill()
	await wait(0.2)
	shot("51_pcb_filled")
	check("ground fills the back and joins its pads", board.fills.size() > 0 and board.ratsnest.size() < open - 1)
	check("the filled board has no short circuit", not board.check().any(func(p): return "Not connected" not in p.text))
	board.tracks.append({ "layer": 1, "width": 0.1, "a": [70, 40], "b": [75, 40] })
	editor.run_check()
	check("the rule check finds a thin track", board.problems.any(func(p): return "wide" in p.text))
	board.tracks.pop_back()
	area.commit()

	# Files.
	var path := ProjectSettings.globalize_path("user://gui_test.zip")
	editor.export_files()
	editor.get_node("%FactoryDialog").hide()
	editor.get_node("%FactoryDialog")._on_path(path)
	var zip := ZIPReader.new()
	zip.open(path)
	var copper := zip.read_file("gui_test-F_Cu.gtl").get_string_from_utf8()
	var drill := zip.read_file("gui_test-PTH.drl").get_string_from_utf8()
	check("the Gerber files are complete", zip.get_files().size() == 13 and copper.ends_with("M02*\n") and copper.count("D03*") >= 50 and drill.count("\nX") == 58)
	zip.close()
	DirAccess.copy_absolute(path, path.get_base_dir().path_join("gui_test_gerber.zip"))
	DirAccess.remove_absolute(path)
	var before := board.to_text()
	var left := board.ratsnest.size()
	path = path.get_basename() + ".prj"
	main._save_to(path)
	main._show_project(path)
	await wait(0.3)
	check("the project file keeps the board", JSON.parse_string(editor.to_text()) == JSON.parse_string(before) and area.board.ratsnest.size() == left)
	DirAccess.remove_absolute(path)
	main.playground()
	await wait(0.2)
	canvas.select_parts(["R2"])
	canvas.delete_selected()
	main.pcb_tab()
	await wait(0.2)
	check("a part deleted in the circuit leaves the board", "R2" not in area.board.refs())
	# Tracks follow a part, a track can be moved, and shorts show at once.
	board = area.board
	editor.clear_tracks()
	board.zones = []
	editor._on_sides(0)
	area.tool = PcbCanvas.Tool.SELECT
	editor.auto_route()
	while editor._router: await process_frame
	var joined := board.ratsnest.size()
	var home := PcbBoard.vec(board.parts.R1.at)
	area._select([])
	await mouse_on.call(home, true)
	for i in 4: await mouse_on.call(home + Vector2(3 - i, 1 + i))
	await mouse_on.call(home + Vector2(0, 4), false)
	check("tracks follow a part %s" % [[home, PcbBoard.vec(board.parts.R1.at), joined, board.ratsnest.size()]], PcbBoard.vec(board.parts.R1.at) == home + Vector2(0, 4) and board.ratsnest.size() == joined and joined == 0)
	await mouse_on.call(home + Vector2(0, 4), true)
	for i in 4: await mouse_on.call(home.lerp(Vector2(64, 60), (i + 1) / 4.0))
	shot("53_short")
	check("a short circuit shows while dragging", board.shorts.size() > 0 and editor.get_node("%Shorts").visible)
	area.cancel()
	await mouse_on.call(home, false)
	var longest: Array = range(board.tracks.size())
	longest.sort_custom(func(x, y): return PcbBoard.vec(board.tracks[x].a).distance_to(PcbBoard.vec(board.tracks[x].b)) > PcbBoard.vec(board.tracks[y].a).distance_to(PcbBoard.vec(board.tracks[y].b)))
	var old: Dictionary = board.tracks[longest[0]].duplicate()
	area.layer = old.layer
	var grab := PcbBoard.vec(old.a).lerp(PcbBoard.vec(old.b), 0.37)
	await mouse_on.call(grab, true)
	for i in 4: await mouse_on.call(grab + Vector2(0.25, 0.25) * (i + 1))
	await mouse_on.call(grab + Vector2(1, 1), false)
	check("an auto routed track can be moved and stays joined", old not in board.tracks and board.ratsnest.size() == 0)
	area.zoom_to_fit()
	area.tool = PcbCanvas.Tool.OUTLINE
	await mouse_on.call(Vector2(1, 1), true)
	await mouse_on.call(Vector2(80, 70))
	await mouse_on.call(Vector2(90, 72), false)
	check("a tool stays until another one is chosen", area.tool == PcbCanvas.Tool.OUTLINE and editor.get_node("%Outline").button_pressed)
	var ribbon: Ribbon = editor.get_node("%Ribbon")
	editor.get_node("%Track").pressed.emit()
	await wait(0.2)
	shot("54_ribbon")
	check("a ribbon button opens its choices", ribbon.choices.visible and ribbon.choices.get_node("%Choices").get_child_count() == 7)
	ribbon.choices.get_node("%Choices").get_child(2).pressed.emit()
	check("a choice is used", board.rules.track == 0.5 and area.tool == PcbCanvas.Tool.TRACK and not ribbon.choices.visible)
	editor._on_rule(0.3, "track")
	area.tool = PcbCanvas.Tool.SELECT
	board.outline = PcbBoard.corners(Rect2(0, 0, 90, 70))

	# Auto route, on both sides and on one.
	board = area.board
	for sides in [0, 1]:
		editor.clear_tracks()
		board.zones = []
		editor._on_sides([2, 0][sides])
		var begin := Time.get_ticks_msec()
		editor.auto_route()
		while editor._router and Time.get_ticks_msec() - begin < 60000: await process_frame
		shot("52_routed_%d" % sides)
		var faults := board.check().filter(func(p): return sides == 0 or "Not connected" not in p.text).map(func(p): return p.text)
		check("auto route %d: %d tracks, %d vias, %d left, %d ms %s" % [sides, board.tracks.size(), board.vias.size(), board.ratsnest.size(), Time.get_ticks_msec() - begin, faults.slice(0, 3)], faults.is_empty() and board.tracks.size() > 10 and board.ratsnest.size() <= 2 * sides)
	check("power tracks are wider", board.tracks.any(func(t): return t.width > 0.9) and board.tracks.any(func(t): return t.width < 0.35))
	check("one side has no vias", board.vias.is_empty() and board.tracks.all(func(t): return t.layer == PcbBoard.BACK))
	editor._on_sides(2)

	# Turning a part in one drawing turns it in the other.
	main.playground()
	await wait(0.2)
	canvas.select_parts(["R1"])
	canvas.rotate_right()
	var twin: PartNode = main.schematic.sheet.get_node("Parts/R1")
	check("turning is passed on to the schematic", is_equal_approx(absf(twin.rotation), PI / 2) and CircuitSync.same(canvas.sheet, main.schematic.sheet))
	canvas.undo()
	check("and undone there too", is_zero_approx(main.schematic.sheet.get_node("Parts/R1").rotation))
	var f := Footprints.read_kicad("(footprint \"X\" (layer \"F.Cu\") (fp_line (start -1 0) (end 1 0) (layer \"F.SilkS\")) (pad \"1\" thru_hole rect (at -1 0 90) (size 2 1) (drill 0.8) (layers \"*.Cu\" \"*.Mask\")) (pad \"2\" smd roundrect (at 1 0) (size 1 1) (layers \"F.Cu\" \"F.Paste\" \"F.Mask\") (roundrect_rratio 0.2)))")
	check("KiCad footprints can be read", f.pads.size() == 2 and f.pads[0].drill == 0.8 and f.pads[0].angle == 90 and f.pads[1].round == 0.2 and f.art.size() == 1)
	main.playground()

## KiCad's router: tracks make room, go around, run in pairs and get a length.
func track_router() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	main.pcb_tab()
	await wait(0.3)
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	var board := area.board
	var spots := { "U1": [20, 35], "R1": [45, 60], "D1": [70, 60], "R2": [45, 50], "D2": [70, 50], "R3": [45, 20], "D3": [60, 20], "SW1": [45, 10], "SW2": [60, 10] }
	for r in spots: board.parts[r].at = spots[r]
	board.outline = PcbBoard.corners(Rect2(0, 0, 100, 70))
	editor.clear_tracks()
	area.zoom_to_fit()
	await wait(0.1)
	var go := func(at: Vector2, press := false) -> void:
		for down in ([null, true, false] if press else [null]):
			var event: InputEventMouse = InputEventMouseMotion.new() if down == null else InputEventMouseButton.new()
			event.position = area.get_global_transform() * (area._origin + at * area._zoom)
			event.global_position = event.position
			if down != null:
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = down
			root.push_input(event)
			await process_frame
	var pad := func(key_name: String) -> Vector2: return board.items.filter(func(i): return i.key == key_name)[0].at
	var clean := func() -> bool: return board.shorts.is_empty() and board.tight.is_empty()
	var length := func(tracks: Array) -> float: return tracks.reduce(func(sum, t): return sum + PcbBoard.vec(t.a).distance_to(PcbBoard.vec(t.b)), 0.0)

	# A loose track across the way of R2 to D2.
	var wall := { "layer": 1, "width": 0.3, "a": [58, 44], "b": [58, 54] }
	board.tracks = [wall.duplicate()]
	area.commit()
	area.layer = PcbBoard.FRONT
	area.tool = PcbCanvas.Tool.TRACK
	var open := board.ratsnest.size()
	await go.call(pad.call("R2/2"), true)
	check("the router runs %s" % [area._drawn.get("problem", "no answer")], not area._drawn.is_empty())
	await go.call(Vector2(60, 50))
	shot("56_router")
	await go.call(pad.call("D2/A"), true)
	check("a track finds its way past another", board.ratsnest.size() == open - 1 and clean.call() and area._drawn.is_empty())
	editor._on_way(1)
	await go.call(pad.call("R1/2"), true)
	await go.call(Vector2(55, 64), true)
	await key(KEY_V)
	check("V puts a via and changes the side", area.layer == PcbBoard.BACK and board.vias.size() + area._drawn.vias.size() == 1)
	await go.call(pad.call("D1/A"), true)
	check("the track ends on the other side", board.vias.size() == 1 and board.ratsnest.size() == open - 2 and clean.call())
	editor._on_way(0)

	# Length.
	board.tracks = [{ "layer": 1, "width": 0.3, "a": [55, 30], "b": [90, 30] }]
	board.vias = []
	area.commit()
	area.layer = PcbBoard.FRONT
	area.tool = PcbCanvas.Tool.LENGTH
	check("the length has its own panel", editor.get_node("%LengthRules").visible and not editor.get_node("%PairRules").visible)
	await go.call(Vector2(60, 30), true)
	await go.call(Vector2(80, 30))
	shot("57_length")
	check("the track has the right length %s" % area._drawn.get("state"), area._drawn.get("state") == "tuned")
	await go.call(Vector2(80, 30), true)
	check("and keeps it %.2f" % length.call(board.tracks), absf(length.call(board.tracks) - 50) < 0.15)

	# A pair, between pads that get the right names.
	board.tracks = []
	for one in { "R1/2": "USB_P", "D1/A": "USB_P", "R2/2": "USB_N", "D2/A": "USB_N" }: board.net_of[one] = { "R1/2": "USB_P", "D1/A": "USB_P", "R2/2": "USB_N", "D2/A": "USB_N" }[one]
	area.commit()
	open = board.ratsnest.size()
	area.tool = PcbCanvas.Tool.PAIR
	await go.call(pad.call("R1/2"), true)
	await go.call(Vector2(60, 55))
	shot("58_pair")
	check("two tracks are drawn %s" % area._drawn.get("problem"), area._drawn.get("tracks", []).size() > 3)
	await go.call(pad.call("D1/A"), true)
	check("the pair is joined", board.ratsnest.size() == open - 2 and clean.call())
	area.undo()
	area.undo()
	area.tool = PcbCanvas.Tool.SELECT
	main.playground()

## Everything on the symbol can be moved, resized and typed in.
func symbol_editor() -> void:
	var editor := main.get_node("%PartEditor")
	var drawing: PartCanvas = editor.get_node("%Canvas")
	editor.new_part()
	await wait(0.3)
	editor.get_node("%PartName").text = "gui_test box"
	editor.get_node("%HasBox").button_pressed = true
	editor.get_node("%Table").text = "1 IN\n2 GND\n3 OUT\n4 VCC\n5 A\n6 B"
	editor._on_read_pins()
	await wait(0.2)
	var half: Vector2 = drawing.part.part_size / 2
	var pin: Pin = drawing.part.pins.OUT if "OUT" in drawing.part.pins else drawing.part.pins.values()[0]
	await drag_in_editor(Vector2(0, half.y - 6), Vector2(0, half.y - 6))
	check("a click on the box shows handles and keeps the symbol", drawing.selected >= 0 and not editor._free)
	var right: Array = drawing.part.pins.values().filter(func(p): return p.side == 1).map(func(p): return p.position.x)
	await drag_in_editor(Vector2(half.x, 0), Vector2(half.x + 40, 0))
	var wider: Array = drawing.part.pins.values().filter(func(p): return p.side == 1).map(func(p): return p.position.x)
	check("the box can be resized, its pins go along", editor._free and drawing.part.art[0].rect.end.x == half.x + 40 and wider[0] == right[0] + 40)
	var label: Vector2 = drawing._label_rect("Reference").get_center()
	await drag_in_editor(label, label + Vector2(30, -20))
	check("the reference can be moved", drawing.part.label_at.Reference.distance_to(label + Vector2(30, -20)) < 4)
	await drag_in_editor(label + Vector2(30, -20), label + Vector2(30, -20))
	var field: LineEdit = drawing.get_node("%Typing")
	check("a click on it starts typing", field.visible and field.text == "U")
	field.text = "IC"
	field.text_submitted.emit("IC")
	await wait(0.1)
	check("the new reference is used", editor.get_node("%Prefix").text == "IC" and drawing.part.get_node("Reference").text == "IC1" and not field.visible)
	var name_at: int = drawing.part.art.find_custom(func(s): return s.has("title"))
	var middle: Vector2 = drawing.part.art[name_at].rect.get_center()
	await drag_in_editor(middle, middle)
	field.text = "My chip"
	field.text_submitted.emit("My chip")
	await wait(0.1)
	check("a text is changed by clicking it", drawing.part.art[name_at].text == "My chip")
	editor.get_node("%Steps").current_tab = 0
	editor.get_node("%Tools/Screen").pressed.emit()
	var corner: Vector2 = Vector2(-half.x, half.y + 20)
	await drag_in_editor(corner, corner + Vector2(80, 40))
	await wait(0.2)
	shot("55_symbol_editor")
	var at := drawing.get_global_transform() * (drawing._origin + (corner + Vector2(40, 20)) * drawing._zoom)
	var seen := Color.WHITE
	await RenderingServer.frame_post_draw
	seen = editor.get_texture().get_image().get_pixelv(Vector2i(at))
	check("a new screen is a black box %s" % seen, seen.get_luminance() < 0.1 and drawing.part.art.back().kind == "screen")
	check("the drawing tool stays", drawing.tool == "screen")
	# The tools that are clicked point by point, pins and the anchor.
	editor.get_node("%Steps").current_tab = 0
	var use := func(button: String, points: Array) -> void:
		editor.get_node("%Tools/" + button).pressed.emit()
		for p in points: await drag_in_editor(p, p)
	var shapes: int = drawing.part.art.size()
	await use.call("Arc", [Vector2(-half.x, -half.y - 40), Vector2(half.x, -half.y - 40), Vector2(0, -half.y - 60)])
	await use.call("Curve", [Vector2(-half.x, -half.y - 20), Vector2(half.x, -half.y - 20), Vector2(-half.x, -half.y - 50), Vector2(half.x, -half.y - 50)])
	await use.call("Polygon", [Vector2(100, 100), Vector2(120, 100), Vector2(120, 120), Vector2(100, 100)])
	check("arc, curve and polygon are drawn", drawing.part.art.slice(shapes).map(func(s): return s.points.size()) == [13, 21, 4])
	var pins: int = drawing.part.pins.size()
	await use.call("Pin", [Vector2(-130, 30)])
	field.text = "NEW"
	field.text_submitted.emit("NEW")
	await wait(0.1)
	check("the pin tool adds a pin that points outwards", drawing.part.pins.size() == pins + 1 and drawing.part.pins.values()[-1].position == Vector2(-130, 30) and drawing.part.pins.values()[-1].side == Pin.Side.LEFT and drawing.part.pins.values()[-1].label == "NEW")
	await use.call("Anchor", [Vector2(-130, 30)])
	check("the anchor moves everything", drawing.part.pins.values()[-1].position == Vector2.ZERO)
	shot("56_part_tools")
	await use.call("Select", [Vector2.ZERO])
	editor.get_node("%Tools/Delete").pressed.emit()
	await wait(0.1)
	check("a pin can be deleted", drawing.part.pins.size() == pins)
	var written := PartFile.read(drawing.part)
	check("moved texts are saved", written[0].label_at.has("Reference"))
	editor.hide()

## The library manager over all sources, and what the part editor does with several things at once.
func library_and_editor() -> void:
	var states := func(model: String): return PartCatalog.models().filter(func(e): return e.model == model)[0].state
	check("digital and SPICE are told apart", [states.call("R"), states.call("SINE"), states.call("NPN")] == [PartCatalog.BOTH, PartCatalog.DIGITAL, PartCatalog.BOTH])
	var library: Window = main.get_node("%PartLibrary")
	library.open()
	await wait(0.4)
	library.get_node("%Search").text = ""
	library.get_node("%Filter").select(2)
	library._list_parts()
	check("the list can show SPICE parts only", library._parts().size() > 5 and library._parts().all(func(e): return "SPICE" in e.state))
	await wait(0.2)
	shot("70_library_spice")
	library.get_node("%Filter").select(0)
	var entry: Dictionary = PartCatalog.models()[0]
	PartCatalog.set_favourite(entry, true)
	PartCatalog.used(entry)
	check("favourites and recent parts are kept", PartCatalog.favourites().map(func(e): return e.key) == [entry.key] and PartCatalog.recent()[0].key == entry.key)
	PartCatalog.set_favourite(entry, false)
	check("the search ranks the name first", PartCatalog.find("npn", PartCatalog.all())[0].name.to_lower().begins_with("npn"))
	check("parts are written for KiCad", '(symbol "' in PartCatalog.to_kicad([entry], main))
	library.hide()
	var editor: Window = main.get_node("%PartEditor")
	editor.new_part()
	await wait(0.3)
	editor.get_node("%PartName").text = "Editor test"
	editor.get_node("%Table").text = "1 VCC\n2-5 D0-D3\n6 GND"
	editor.get_node("%PinWindow").confirmed.emit()
	await wait(0.2)
	var drawing: Control = editor.get_node("%Canvas")
	check("pins are pasted", drawing.part.pins.size() == 6)
	for n in ["PartSettings", "PinSettings", "ShapeSettings", "GroupSettings", "Change"]: check("%s fits: %s" % [n, editor.get_node("%" + n).get_combined_minimum_size()], editor.get_node("%" + n).get_combined_minimum_size().x <= 315)
	drawing.choose([], [0])
	editor.get_node("%PinNumber").text = "10"
	editor.get_node("%PinNumber").text_changed.emit("10")
	editor.get_node("%PinLength").value = 40
	await wait(0.1)
	var first: Pin = drawing.part.pins.values()[0]
	check("a pin is changed beside the drawing", first.number == "10" and editor.get_node("%PinSettings").visible and PartFile.read_pins(drawing.part)[0].length == 40)
	drawing.select(-1)
	await wait(0.2)
	shot("71_editor_part")
	drawing.choose_all()
	await wait(0.1)
	var before: Array = drawing.part.pins.values().map(func(p): return p.position)
	drawing.nudge(Vector2(10, 0))
	check("everything moves together", drawing.part.pins.values().map(func(p): return p.position - Vector2(10, 0)) == before)
	var side: int = drawing.part.pins.values()[0].side
	drawing.mirror_x()
	check("mirrored pins point the other way", drawing.part.pins.values()[0].side == 1 - side)
	drawing.turn_right()
	check("turned pins point up or down", drawing.part.pins.values()[0].side in [Pin.Side.UP, Pin.Side.DOWN])
	drawing.choose([], [0, 1])
	drawing.duplicate_chosen()
	await wait(0.1)
	check("pins are copied", drawing.part.pins.size() == 8 and drawing.group_pins == [6, 7])
	drawing.delete_selected()
	await wait(0.1)
	check("several are deleted", drawing.part.pins.size() == 6)
	editor.undo()
	await wait(0.1)
	check("one undo brings them back", drawing.part.pins.size() == 8)
	editor.redo()
	await wait(0.1)
	drawing.select(-1)
	editor.get_node("%Tools/TextBox").pressed.emit()
	await drag_in_editor(Vector2(-100, -90), Vector2(20, -40))
	var field: LineEdit = drawing.get_node("%Typing")
	field.text = "A box with text"
	field.text_submitted.emit(field.text)
	await wait(0.1)
	var box: Dictionary = drawing.part.art.back()
	check("a text box is drawn", box.kind == "box" and box.text == "A box with text" and box.rect == Rect2(-100, -90, 120, 50))
	check("KiCad gets it as a text box", "text_box \"A box with text\"" in Sexpr.write(KicadWriter._own_symbol(drawing.part, "X", false)))
	editor.use_footprint("DIP-8")
	await wait(0.2)
	shot("72_editor_text")
	check("the footprint is kept", editor.get_node("%Footprint").text == "DIP-8" and drawing.part.footprint == "DIP-8")
	editor.hide()

## Boards that are made in the part editor, and bare chips of KiCad's libraries, run programs too.
func own_boards() -> void:
	main.playground()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	check("pins are found by their names", ["GP5", "GPIO26_ADC0", "IO7", "A1", "12"].map(func(n): return OwnBoard.number_of(n, "rp2040")) == [5, 26, 7, 27, 12] and ["PD3", "PB5", "PC0", "D13", "D0/RX", "A4/SDA", "A6", "SCL", "~{RESET}/PC6", "XTAL1/PB6"].map(func(n): return OwnBoard.number_of(n, "atmega328p")) == [3, 13, 14, 13, 0, 18, 46, 19, -1, -1])
	var editor: Window = main.get_node("%PartEditor")
	editor.new_part()
	await wait(0.2)
	editor.get_node("%PartName").text = "Test board of mine"
	editor.get_node("%Table").text = "1 GP0\n2 GP1\n3 GP16\n4 GND\n5 5V\n6 RUN"
	editor.get_node("%PinWindow").confirmed.emit()
	for i in 6: if i == 4: editor.get_node("%Rows").get_child(i).get_node("%Role").select(CustomPart.ROLES.find("5 V out"))
	editor.get_node("%Behaviour").select(CustomPart.BEHAVIOURS.find("Board with RP2040"))
	editor._on_behaviour_chosen(0)
	editor.get_node("%Steps").current_tab = 1
	await wait(0.2)
	shot("84_own_board")
	check("the editor makes a board: %s" % editor.get_node("%Problem").text, editor._part is OwnBoard and editor._part.gpio.size() == 3 and editor.get_node("%Problem").text == "")
	var path: String = editor._file()
	var failed := PartFile.write(editor._part, path)
	editor.hide()
	check("it is saved", failed == OK)
	var mine: OwnBoard = load(path).instantiate()
	var chip: CustomPart = PartCatalog.build(PartCatalog.symbol(PartCatalog.of_file("KiCad/MCU_Microchip_ATmega.kicad_sym").filter(func(e): return e.name == "ATmega328P-P")[0], root), root)
	root.remove_child(chip)
	check("KiCad's ATmega328P is a chip that runs", chip is OwnBoard and chip.gpio.size() == 20)
	for p in [mine, chip]:
		canvas.sheet.add_part(p)
		p.placed()
		p.position = Vector2(-500 if p == mine else 600, 0)
	var at := func(title: String) -> Pin: return chip.pins.values().filter(func(p): return title in p.label.split("/") or title == String(p.name))[0]
	for pair in [[mine.pins.GP0, "A"], [at.call("PD0"), "A"], [mine.pins.GP1, "B"], [at.call("PD1"), "B"], [mine.pins.GND, "GND"], [at.call("GND"), "GND"]]: label(pair[0].sheet_position(), pair[1])
	canvas.sheet.dirty = true
	await wait(0.2)
	check("a chip without supply says so", chip.value_text() == "no supply")
	for pin in [mine.pins["5V"], at.call("VCC")]: label(pin.sheet_position(), "+5V")
	canvas.sheet.dirty = true
	await wait(0.3)
	check("with supply it runs: %s" % chip.volts(String(at.call("VCC").name)), chip.value_text() != "no supply" and chip.logic == 5)
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc() == "" or code.builder.find_gcc("atmega328p") == "": return print("skip  a compiler is missing, own boards not tested")
	await _program(String(chip.name), "arduino", "void setup() { Serial.begin(9600); pinMode(13, OUTPUT); digitalWrite(13, HIGH); }\nvoid loop() { if (Serial.available()) Serial.write(Serial.read() + 1); }")
	await _program(String(mine.name), "arduino", "void setup() { Serial.begin(9600); Serial1.begin(9600); delay(200); Serial1.print(\"Hello\"); }\nvoid loop() { if (Serial1.available()) Serial.write(Serial1.read()); }")
	check("the board and the chip talk to each other", await until(func(): return "Ifmmp" in mine.board.console))
	check("the pin of the LED is high", chip.link.is_lit(13) and at.call("PB5").volts > 4.5)
	canvas.zoom_to_fit()
	await wait(0.2)
	shot("85_own_boards")
	DirAccess.remove_absolute(path)

## The Mega, Leonardo and Micro, and the bare ATmega1284P and ATtiny85 of KiCad's library.
func avr_boards() -> void:
	main.playground()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for p in canvas.sheet.parts(): canvas.sheet.remove(p)
	check("pins of all chips are found", [["PE4", "atmega2560", 2], ["A15", "atmega2560", 69], ["PL0", "atmega2560", 49], ["PF7/ADC7/TDI", "atmega32u4", 18], ["ADC7", "atmega32u4", 18], ["PC7", "atmega32u4", 13], ["PD0/RXD0", "atmega1284p", 8], ["PB4", "attiny85", 4], ["AREF", "atmega2560", -1]].all(func(t): return OwnBoard.number_of(t[0], t[1]) == t[2]))
	var refs := {}
	for title in ["arduino_mega", "arduino_leonardo", "arduino_micro"]:
		var board: PartNode = load("res://components/%s.tscn" % title).instantiate()
		var numbers: Array = board.pins.values().map(func(p): return p.number) if board.pins else board.get_node("Pins").get_children().map(func(p): return p.number)
		var pads: Array = Footprints.make(Footprints.choices(board.scene_file_path, numbers.size())[0]).pads
		check("%s: each pin has a pad" % title, numbers.all(func(n): return pads.any(func(p): return str(p.number) == n)))
		var symbol: PartNode = load(board.symbol).instantiate()
		check("%s: its symbol has the same pins" % title, symbol.get_node("Pins").get_children().map(func(p): return [p.name, p.number, p.label]) == board.get_node("Pins").get_children().map(func(p): return [p.name, p.number, p.label]))
		symbol.free()
		canvas.sheet.add_part(board)
		board.placed()
		board.position = Vector2(-900 + 450 * refs.size(), 0)
		refs[title] = String(board.name)
	for file in ["ATmega1284P-P", "ATtiny85-20P"]:
		var folder: String = "KiCad/MCU_Microchip_%s.kicad_sym" % ("ATmega" if "mega" in file else "ATtiny")
		var chip: CustomPart = PartCatalog.build(PartCatalog.symbol(PartCatalog.of_file(folder).filter(func(e): return e.name == file)[0], root), root)
		root.remove_child(chip)
		check("KiCad's %s is a chip that runs" % file, chip is OwnBoard)
		canvas.sheet.add_part(chip)
		chip.placed()
		chip.position = Vector2(-900 + 450 * refs.size(), 0)
		refs[file] = String(chip.name)
	var at := func(who: String, title: String) -> Pin: return part(refs[who]).pins.values().filter(func(p): return title in p.label.split("/") or title == String(p.name))[0]
	for who in ["ATmega1284P-P", "ATtiny85-20P"]:
		label(at.call(who, "VCC").sheet_position(), "+5V")
		label(at.call(who, "GND").sheet_position(), "GND")
	for who in ["arduino_mega", "arduino_leonardo", "arduino_micro"]: label(at.call(who, "GND1").sheet_position(), "GND")
	label(at.call("arduino_mega", "5V").sheet_position(), "+5V")
	# A ring: Mega Serial1, 1284P, Leonardo Serial1, Micro Serial1, back to the Mega's Serial1. The tiny makes PWM for an analog input of the Mega.
	for w in [["arduino_mega", "D18", "a"], ["ATmega1284P-P", "PD0", "a"], ["ATmega1284P-P", "PD1", "b"], ["arduino_leonardo", "D0", "b"], ["arduino_leonardo", "D1", "c"], ["arduino_micro", "D0", "c"], ["arduino_micro", "D1", "d"], ["arduino_mega", "D19", "d"],
			["ATtiny85-20P", "PB1", "t"], ["arduino_mega", "D53", "t"], ["arduino_mega", "A15", "GND"]]: label(at.call(w[0], w[1]).sheet_position(), w[2])
	canvas.sheet.dirty = true
	canvas.zoom_to_fit()
	await wait(0.4)
	shot("avr_boards")
	check("the bare chips have their supply", part(refs["ATtiny85-20P"]).value_text() != "no supply" and part(refs["ATmega1284P-P"]).value_text() != "no supply")
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc("attiny85") == "": return print("skip  the AVR compiler is missing, AVR boards not tested")
	const NEXT := "void setup() { PORT.begin(9600); }\nvoid loop() { if (PORT.available()) PORT.write(PORT.read() + 1); }"
	for language in ["asm", "c", "arduino"]:
		for who in refs: await _program(refs[who], language)
		for who in refs:
			var text: String = { "asm": "..", "c": "tick", "arduino": "button 1" }[language]
			var usb: bool = who in ["arduino_leonardo", "arduino_micro"] and language != "arduino"
			if who == "ATtiny85-20P" or usb:
				var led: int = AvrChips.ALL[part(refs[who]).chip].led
				var before: bool = part(refs[who]).board.emu.is_high(led)
				check("%s blinks in %s" % [who, language], await until(func(): return part(refs[who]).board.emu.is_high(led) != before))
			else: check("%s runs %s" % [who, language], await until(func(): return text in part(refs[who]).board.console))
	await _program(refs["ATmega1284P-P"], "arduino", NEXT.replace("PORT", "Serial"))
	await _program(refs.arduino_leonardo, "arduino", NEXT.replace("PORT", "Serial1"))
	await _program(refs.arduino_micro, "arduino", NEXT.replace("PORT", "Serial1"))
	await _program(refs["ATtiny85-20P"], "arduino", "void setup() { pinMode(1, OUTPUT); analogWrite(1, 64); }\nvoid loop() {}")
	await _program(refs.arduino_mega, "arduino", "void setup() { Serial.begin(115200); Serial1.begin(9600); pinMode(53, INPUT); delay(300); Serial1.print(\"ADG\"); delay(50);\n  while (Serial1.available()) Serial.write(Serial1.read()); long on = 0; for (long i = 0; i < 40000; i++) on += digitalRead(53); Serial.print(\" \"); Serial.println((on * 100 + 20000) / 40000); }\nvoid loop() {}")
	check("a text goes round the four chips, and the PWM of the ATtiny85 arrives: %s" % part(refs.arduino_mega).board.console, await until(func(): return "DGJ 25" in part(refs.arduino_mega).board.console))

## Voltage, current and power on the sheet, from the digital simulation and from SPICE.
func probes() -> void:
	main.playground()
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for p in canvas.sheet.parts(): canvas.sheet.remove(p)
	var r := resistor("+3V3", "MID", "220", Vector2(0, 0))
	var r2 := resistor("MID", "GND", "110", Vector2(200, 0))
	for pair in [["power_3v3", "+3V3"], ["gnd", "GND"]]:
		var source: PartNode = load("res://components/%s.tscn" % pair[0]).instantiate()
		canvas.sheet.add_part(source)
		source.position = Vector2(0, 200 + 100 * canvas.sheet.parts().size())
		label(source.pins.values()[0].sheet_position(), pair[1])
	canvas.commit()
	canvas.zoom_to_fit()
	await wait(0.3)
	check("the ribbon has the probes", main.get_node("%ToolStrip").get_node("%Probes").choices.size() == 5)
	main.run_command("Voltage Probe")
	await click(r2.pins["1"].sheet_position())
	main.run_command("Voltage Difference Probe")
	await click(r.pins["1"].sheet_position())
	await click(r.pins["2"].sheet_position())
	main.run_command("Current Probe")
	await click(r.pins["1"].sheet_position())
	main.run_command("Power Probe")
	await click(r2.position)
	await key(KEY_ESCAPE)
	await wait(0.3)
	var marks: Probes = canvas.get_node("%Probes")
	var read := func() -> Array: return canvas.sheet.probes.map(func(p): return marks.reading(p).map(func(l): return l[0]))
	var now: Array = read.call()
	check("they read the digital simulation: %s" % [now], now.size() == 4 and now.map(func(l): return l[0]) == ["1.1 V", "2.2 V", "10 mA", "11 mW"])
	if SimulatorWindow.engine():
		var sim: SimulatorWindow = main.get_node("%Spice")
		main.run_command("Spice Simulation")
		await wait(0.1)
		sim.set_command(".tran 1u 1m")
		sim.run()
		for i in 5: if await until(func(): return not sim.plots.is_empty()): break
		await wait(0.3)
		now = read.call()
		check("and SPICE: %s" % [now], now.all(func(l): return l.size() == 2 and l[1].begins_with("SPICE")) and now[0][1] == "SPICE 1.1 V" and now[2][1] in ["SPICE 10 mA", "SPICE -10 mA"])
		check("the plot has their curves: %s" % [sim.shown], sim.shown.time.size() >= 4)
		sim.hide()
	await wait(0.2)
	shot("86_probes")
	main.run_command("Voltage Probe")
	await wait(0.2)
	await click(marks._boxes[0].get_center())
	check("a click on the box removes one", canvas.sheet.probes.size() == 3)
	await key(KEY_ESCAPE)
	canvas.undo()
	await wait(0.2)
	check("undo brings it back", canvas.sheet.probes.size() == 4)
	main.run_command("Remove Probes")
	check("all are removed", canvas.sheet.probes.is_empty())

## Settings and keys that the user changes, and the Help menu.
func start_page() -> void:
	main._show_project(load("res://scenes/Main.tscn").instantiate().start_circuit)
	await wait(0.2)
	check("the program starts with an empty drawing", canvas.sheet.parts().is_empty() and main.schematic.sheet.parts().is_empty())
	main.start_page()
	var page: Window = main.get_node("%StartPage")
	var tabs: TabBar = page.get_node("%Groups")
	var list: ItemList = page.get_node("%Projects")
	check("last projects and three folders of examples", tabs.tab_count == 4)
	for i in range(1, 4):
		tabs.current_tab = i
		await wait(0.2)
		check("%s: %d examples with a picture" % [tabs.get_tab_title(i), list.item_count], list.item_count >= 3 and range(list.item_count).all(func(k): return list.get_item_icon(k) != null))
		if shots: page.get_texture().get_image().save_png(shots.path_join("95_start_%d.png" % i))
	list.select(0)
	list.item_selected.emit(0)
	var path: String = list.get_item_metadata(0)
	list.item_activated.emit(0)
	await wait(1.5)
	check("a double click opens it", main.project_path == path and not page.visible and main.schematic.sheet.parts().size() > 3)
	main.get_node("%SaveDialog").use_native_dialog = false
	main.save_project()
	check("an example is not overwritten: Save asks where to", main.get_node("%SaveDialog").visible)
	main.get_node("%SaveDialog").hide()
	# A saved project gets the picture of its schematic without being opened.
	var own := OS.get_temp_dir().path_join("eecas_start_test.prj")
	main._save_to(own)
	await wait(0.5)
	StartPage.remember(own)
	main.start_page()
	tabs.current_tab = 0
	var drawn := func(): return list.item_count > 0 and list.get_item_metadata(0) == own.replace("\\", "/") and list.get_item_icon(0) != null
	for i in 5: if await until(drawn): break
	check("a project of one's own shows its schematic", drawn.call())
	await wait(0.2)
	if shots: page.get_texture().get_image().save_png(shots.path_join("95_start_0.png"))
	page.hide()
	DirAccess.remove_absolute(own)

## A copy is kept of what is not saved, and offered when EECaS ended without closing it. Breakpoints are in the project.
func recovery() -> void:
	Recovery.folder = OS.get_user_data_dir().path_join("recovery_test")
	var keeper: Recovery = main.get_node("%Recovery")
	var dialog: ConfirmationDialog = main.get_node("%RecoverDialog")
	for f in keeper.left(): Recovery.remove(f.copy)
	var files := func() -> Array: return Array(DirAccess.get_files_at(Recovery.folder)) if DirAccess.dir_exists_absolute(Recovery.folder) else []
	var path := OS.get_user_data_dir().path_join("recovery_test.prj")
	main._show_project("res://circuits/demo.tscn")
	await wait(0.3)
	var board: Board = main.simulator.active
	board.breakpoints = { "c": [3, 5], "arduino": [] }
	main._save_to(path)
	var saved := FileAccess.get_file_as_bytes(path)
	main._show_project(path)
	await wait(0.3)
	check("breakpoints come back with the project %s" % main.simulator.active.breakpoints, main.simulator.active.breakpoints == { "c": [3, 5] })
	main.simulator.active.language = "c"
	main.get_node("%CodePanel")._show_file()
	main.unsaved = false
	main.get_node("%CodePanel").get_node("%Code").set_line_as_breakpoint(6, true)
	check("a new breakpoint is a change", main.unsaved and main.simulator.active.breakpoints.c == [3, 5, 7])
	main.unsaved = false
	keeper._process(1e6)
	check("nothing is kept of a saved project", files.call().is_empty())
	canvas.select_parts([canvas.sheet.parts()[0].name])
	canvas.delete_selected()
	var count := canvas.sheet.parts().size()
	canvas.mode = SchematicCanvas.Mode.FLOAT
	keeper._process(1e6)
	check("not while something is being moved", files.call().is_empty())
	canvas.mode = SchematicCanvas.Mode.SELECT
	keeper._process(1e6)
	check("a copy is kept of changes, and the project stays as it was %s" % [files.call()], files.call().size() == 2 and FileAccess.get_file_as_bytes(path) == saved)
	var other := Recovery.new()
	check("an EECaS that runs keeps its copy for itself", other.left().is_empty())
	# As after a crash: the files are there, but nobody answers.
	keeper._alive.stop()
	keeper._name = ""
	check("one that is gone leaves it", other.left().size() == 1 and other.left()[0].path == path)
	other.free()
	main.unsaved = false
	main._show_project("res://circuits/blank.tscn")
	check("it is offered", main.offer_recovery() and dialog.visible and path in dialog.dialog_text)
	await wait(0.2)
	shot("recovery")
	dialog.hide()
	dialog.confirmed.emit()
	await wait(0.5)
	check("and comes back as the project that is not saved", main.project_path == path and main.unsaved and canvas.sheet.parts().size() == count and files.call().size() == 2 and path in StartPage.recent() and not StartPage.recent().any(func(p): return "recovery_test/" in p))
	main.save_project()
	check("saving removes the copy", files.call().is_empty() and not main.unsaved and FileAccess.get_file_as_bytes(path) != saved)
	# The copy of a KiCad project does not write over KiCad's files.
	main.unsaved = true
	keeper.keep()
	var copy: String = keeper.folder.path_join(keeper._name + ".prj")
	keeper._alive.stop()
	keeper._name = ""
	main._offered = { "copy": copy, "path": "/somewhere/board.kicad_pro", "time": 0 }
	await main._recover()
	check("a KiCad project comes back without a name", main.project_path == "" and main.unsaved and not FileAccess.file_exists(copy))
	keeper.keep()
	keeper._alive.stop()
	keeper._name = ""
	main.offer_recovery()
	dialog.custom_action.emit("delete")
	check("Delete removes it", files.call().is_empty() and not dialog.visible)
	main.unsaved = false
	DirAccess.remove_absolute(path)

## A plugin runs only when it is allowed, and with the files it was allowed with.
func plugins() -> void:
	var window: Plugins = main.get_node("%Plugins")
	var menu: PopupMenu = main.get_node("%MenuBar/Plugins")
	var titles := func() -> Array: return range(menu.item_count).map(func(i): return menu.get_item_text(i))
	var allowed_before: Dictionary = Settings.value("plugins/allowed").duplicate()
	Settings.set_value("plugins/allowed", {})
	window.look()
	check("the links to KiCad and FreeCAD are there, and off", window._found.map(func(p): return p.name) == ["FreeCAD link", "KiCad link"] and titles.call() == ["Manage Plugins"])
	var base := OS.get_user_data_dir().path_join("plugin_test")
	var write := func(path: String, text: String) -> void:
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		FileAccess.open(path, FileAccess.WRITE).store_string(text)
	write.call(base + "/plugins/count/plugin.json", '{ "name": "Count", "about": "Counts" }')
	var code := "extends EecasPlugin\nstatic var ran := mark()\nstatic func mark() -> bool:\n\tEngine.set_meta(\"plugin_ran\", true)\n\treturn true\nfunc commands() -> Dictionary: return { \"Count Parts\": count }\nfunc count() -> void: say(\"%d parts\" % board().refs().size())\n"
	write.call(base + "/plugins/count/plugin.gd", code)
	write.call(base + "/plugins/wrong/plugin.json", "[1")
	write.call(base + "/plugins/wrong/plugin.gd", "extends Node\n")
	var folders := window.folders
	window.folders = [base + "/plugins"]
	main.run_command("Manage Plugins")
	await wait(0.2)
	check("the window shows them", window.visible and window._found.size() == 2 and not Engine.has_meta("plugin_ran"))
	window.get_node("%List").select(0)
	window._on_allow(true)
	await wait(0.2)
	if shots: root.get_texture().get_image().save_png(shots.path_join("plugins.png"))
	check("it asks first, and nothing of it ran", window.get_node("%Sure").visible and not Engine.has_meta("plugin_ran") and not window.get_node("%Allow").button_pressed)
	window.get_node("%Sure").hide()
	window._on_sure()
	check("allowed, it has its command", Engine.has_meta("plugin_ran") and "Count Parts" in titles.call())
	menu.index_pressed.emit(menu.item_count - 1)
	check("which works: " + main.get_node("%Message").text, main.get_node("%Message").text == "%d parts" % main.get_node("%Pcb").canvas.board.refs().size())
	write.call(base + "/plugins/count/plugin.gd", code + "# other\n")
	window.look()
	check("changed files switch it off", titles.call() == ["Manage Plugins"] and "changed" in window.get_node("%About").text)
	if OS.get_name() == "Linux":      # Windows lets only some users make links
		DirAccess.open(base).create_link(base + "/kicad.txt", base + "/plugins/count/link")
		check("a plugin with a link in it cannot be allowed", Plugins.sum(base + "/plugins/count") == "")
		DirAccess.remove_absolute(base + "/plugins/count/link")
	window.get_node("%List").select(1)
	window._on_sure()
	check("one that is no plugin does not start", titles.call() == ["Manage Plugins"] and window._found[1].has("problem"))
	window.hide()
	# The two that come with EECaS.
	window.folders = folders
	window.look()
	for p in window._found: window.allow(p, true)
	check("both links run", titles.call().filter(func(t): return t).size() == 7)
	var kicad: EecasPlugin
	var freecad: EecasPlugin
	for folder in window._running:
		if folder.ends_with("/kicad"): kicad = window._running[folder]
		if folder.ends_with("/freecad"): freecad = window._running[folder]
	kicad.places = [base + "/kicad"]
	for version in ["8.0", "9.0", "10.0"]: DirAccess.make_dir_recursive_absolute(base + "/kicad/" + version)
	kicad.install()
	var there := func(path: String) -> bool: return FileAccess.file_exists(base + path)
	check("the button goes to KiCad 9 and 10", there.call("/kicad/9.0/plugins/eecas/plugin.json") and there.call("/kicad/10.0/plugins/eecas/eecas.py") and not DirAccess.dir_exists_absolute(base + "/kicad/8.0/plugins"))
	var named: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(base + "/kicad/9.0/plugins/eecas/eecas.json"))
	check("and knows how to start EECaS %s" % [named.program], FileAccess.file_exists(named.program[0]))
	main._show_project("res://circuits/demo.tscn")
	await wait(0.2)
	kicad.open_in_kicad()
	check("only a KiCad project can go there", "KiCad project" in main.get_node("%Message").text)
	freecad.place = base + "/FreeCAD"
	freecad.exchange = base + "/exchange"
	DirAccess.make_dir_recursive_absolute(base + "/FreeCAD/v26-3")
	freecad.install()
	check("the workbench goes to FreeCAD", there.call("/FreeCAD/Mod/EECaS/InitGui.py") and there.call("/FreeCAD/v26-3/Mod/EECaS/eecas.json"))
	var board := freecad.board()
	board.outline = PcbBoard.corners(Rect2(0, 0, 90, 70))
	freecad.send_board()
	check("the board is sent as a model", FileAccess.get_file_as_string(base + "/exchange/board.step").begins_with("ISO-10303-21"))
	write.call(base + "/exchange/outline.json", '{ "unit": "mm", "rings": [[[0, 0], [50, 0], [50, -40], [0, -40]], [[10, -10], [20, -10], [20, -20]]] }')
	freecad.take_outline()
	check("the outline comes back %s" % [board.outline], freecad.board().outline == PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(50, 40), Vector2(0, 40)]) and freecad.board().cutouts.size() == 1)
	for strange in ["", "[]", '{ "rings": [[1, 2, 3]] }', '{ "rings": [[[0, 0], [1, 0], ["a", 1]]] }', '{ "rings": [[[0, 0], [1e300, 0], [0, 1]]] }', '{ "rings": [[[0, 0], [1, 0], [2, 0]]] }']:
		write.call(base + "/exchange/outline.json", strange)
		freecad.take_outline()
		check("a wrong outline changes nothing: " + strange, freecad.board().outline.size() == 4 and "cannot be read" in main.get_node("%Message").text)
	Settings.set_value("plugins/allowed", allowed_before)
	window.look()
	_remove(base)

func _remove(folder: String) -> void:
	for f in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(f))
	for d in DirAccess.get_directories_at(folder): _remove(folder.path_join(d))
	DirAccess.remove_absolute(folder)

func preferences_and_help() -> void:
	var file := FileAccess.get_file_as_bytes(Settings.FILE)
	var window: Preferences = main.get_node("%Preferences")
	main.run_command("Preferences")
	await wait(0.2)
	shot("88_preferences")
	var scale := func(x: float, y: float, percent := 0, dpi := 96.0) -> float: return snappedf(main.scale_for(Vector2(x, y), percent, dpi, Vector2(1300, 600)), 0.01)
	check("the interface fits a small screen with many dots, and grows on a large one", scale.call(1920, 1043, 0, 158.0) == 1.24 and scale.call(3840, 2100, 0, 163.0) == 1.7 and scale.call(1920, 1043) == 1.0)
	check("it shrinks in a small window, and a size of one's own is not cut off", scale.call(1040, 700) == 0.8 and scale.call(1920, 1043, 200) == 1.48 and scale.call(1920, 1043, 75) == 0.75 and scale.call(300, 200) == 0.6)
	check("Preferences opens with the settings", window.visible and window.get_node("%WheelStep").value == Settings.value("mouse/step"))
	main.playground()
	window.get_node("%WheelStep").value = 50
	var before: float = canvas.view.scale.x
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = canvas.size / 2
	canvas._gui_input(wheel)
	check("the wheel zooms by the new step", absf(canvas.view.scale.x / before - 1.5) < 0.01)
	window.get_node("%Reversed").button_pressed = true
	canvas._gui_input(wheel)
	check("and the other way round", absf(canvas.view.scale.x / before - 1) < 0.01)
	window.get_node("%CodeSize").value = 20
	check("the code gets larger", main.get_node("%CodePanel").find_child("Code").get_theme_font_size("font_size") == 20)
	var saved := ConfigFile.new()
	saved.load(Settings.FILE)
	check("settings are kept", saved.get_value("mouse", "step") == 50 and saved.get_value("interface", "code_size") == 20)
	window._on_usual_values()
	check("usual values", Settings.DEFAULTS.keys().all(func(k): return Settings.value(k) == Settings.DEFAULTS[k]) and window.get_node("%WheelStep").value == 15)

	main.run_command("Keyboard Shortcuts")
	var menu: PopupMenu = main.get_node("%MenuBar/Place")
	var item := range(menu.item_count).filter(func(i): return menu.get_item_text(i) == "Draw Wire")[0] as int
	window.get_node("%Search").text = "draw wire"
	window._list()
	var list: Tree = window.get_node("%Keys")
	list.get_root().get_first_child().get_first_child().select(0)
	window.get_node("%Change").pressed.emit()
	await wait(0.1)
	shot("89_shortcuts")
	var press := InputEventKey.new()
	press.keycode = KEY_K
	press.ctrl_pressed = true
	press.pressed = true
	window._input(press)
	check("a command gets a new key: %s" % window.get_node("%Said").text, Settings.keys_text("draw_wire") == "Ctrl+K" and menu.get_item_shortcut(item).matches_event(press))
	check("the hint names it", "(Ctrl+K)" in main.get_node("%ToolStrip/Scroll/Tools/Wire").tooltip_text)
	window.give("draw_wire", KEY_L)
	check("a key has only one command", Settings.keys("place_label").is_empty() and "Place Label" in window.get_node("%Said").text)
	window.give("electrical_check", KEY_F2)
	check("a command without a key gets one", Settings.keys_text("electrical_check") == "F2")
	window.give("pcb_flip", KEY_U)
	Settings.load_keys()
	check("they are read again at the start", Settings.keys("draw_wire") == [KEY_L] and Settings.keys("place_label").is_empty())
	window._on_all_usual()
	check("all usual keys", Settings.keys_text("draw_wire") == "W" and Settings.keys_text("place_label") == "L" and Settings.keys("electrical_check").is_empty() and "(W)" in main.get_node("%ToolStrip/Scroll/Tools/Wire").tooltip_text)
	window.get_node("%Search").text = ""
	window._list()
	await wait(0.1)
	shot("89_shortcuts_all")
	window.hide()

	main._show_project("res://tests/kicad/amplifier.kicad_pcb")
	await wait(0.3)
	main.pcb_tab()
	await wait(0.2)
	var pcb: PcbEditor = main.pcb
	pcb.canvas.grab_focus()
	await key(KEY_V)
	check("V places vias on the board", pcb.canvas.tool == PcbCanvas.Tool.VIA)
	await key(KEY_ESCAPE)
	await key(KEY_PAGEDOWN)
	check("PageDown goes to the back", pcb.canvas.layer == PcbBoard.BACK)
	main.get_node("%Message").text = ""
	await key(KEY_B)
	check("B fills the areas and is not the bus of the schematic", "does not work" not in main.get_node("%Message").text)

	var book: BehaviorManual = main.get_node("%Manual")
	for title in ["User Guide", "Making Parts", "Behavior Language", "RP2040 Reference"]:
		main.run_command(title)
		await wait(0.2)
		check("%s can be read" % title, book.visible and book.get_node("%Text").get_parsed_text().length() > 200)
		if shots: book.get_texture().get_image().save_png(shots.path_join("90_help_%s.png" % title.to_snake_case()))
	check("the window has room for the menu bar", main.get_node("%MenuBar").global_position.y >= 0)
	book.hide()
	var pages := "".join(Array(DirAccess.get_files_at("res://help/guide")).map(func(f): return FileAccess.get_file_as_string("res://help/guide/" + f)))
	var unknown := []
	for one: PopupMenu in main.get_node("%MenuBar").get_children():
		for i in one.item_count: if one.get_item_text(i) and "| %s |" % one.get_item_text(i) not in pages: unknown.append(one.get_item_text(i))
	check("the manual explains every command: " + ", ".join(unknown), unknown.is_empty())
	main.run_command("Feedback")
	await wait(0.1)
	var feedback: Window = main.get_node("%Feedback")
	feedback.get_node("%Title").text = "a & b"
	check("a report has its text and the version", feedback.visible and "Bug%3A%20a%20%26%20b" in feedback.address() and "EECaS%200.9" in feedback.address())
	if shots: feedback.get_texture().get_image().save_png(shots.path_join("92_feedback.png"))
	feedback.hide()
	main.run_command("About EECaS")
	await wait(0.1)
	check("About names the version", "0.9" in main.get_node("%About/%Version").text)
	if shots: main.get_node("%About").get_texture().get_image().save_png(shots.path_join("91_about.png"))
	main.get_node("%About").hide()
	if file:
		var back := FileAccess.open(Settings.FILE, FileAccess.WRITE)
		back.store_buffer(file)

## The footprint of a part is made and changed in the part editor.
func part_footprint() -> void:
	main._show_project(ProjectSettings.globalize_path("res://examples/Simulation/Transistor amplifier/amplifier-ac.kicad_sch"))
	await wait(1.0)
	main.pcb_tab()
	await wait(0.5)
	var got := {}
	for ref in main.pcb.canvas.board.circuit: got[ref] = main.pcb.canvas.board.parts[ref].footprint
	shot("89_amplifier_board")
	check("parts of KiCad without a footprint get a usual one, not pins: %s" % got, got.get("R1") == "R_Axial_P10.16mm" and got.get("C1") == "C_Disc_P5.00mm" and got.get("L1") == "R_Axial_P10.16mm" and got.get("Q1") == "TO-92")
	check("so does a symbol without a library, and a source keeps its pins", Footprints.choices("kicad:R:1:1", 2)[0] == "R_Axial_P10.16mm" and Footprints.choices("kicad:Device:R", 2)[0] == "R_Axial_P10.16mm" and Footprints.choices("kicad:Simulation_SPICE:VDC", 2)[0] == "PinHeader_1x02")
	main._show_project("res://circuits/demo.tscn")
	main.playground()
	await wait(0.5)
	for kind in PackageMaker.KINDS:
		var v: Dictionary = PackageMaker.KINDS[kind][1]
		var made := PackageMaker.make(kind, v)
		var boxes: Array = made.pads.map(func(p): return Rect2(PcbBoard.vec(p.at) - PcbBoard.vec(p.size) / 2, PcbBoard.vec(p.size)).grow(-0.01))
		var apart := true
		for i in boxes.size(): for k in i: if boxes[i].intersects(boxes[k]): apart = false
		check("%s: %d pads that do not touch" % [kind, made.pads.size()], PackageMaker.problem(kind, v) == "" and apart and made.pads.size() == v.pins + int(v.middle > 0))
	var editor: Window = main.get_node("%PartEditor")
	editor.new_part()
	await wait(0.2)
	editor.get_node("%PartName").text = "Footprint test"
	editor.get_node("%Table").text = "1-8 A1-A8"
	editor.get_node("%PinWindow").confirmed.emit()
	editor.get_node("%Steps").current_tab = 2
	await wait(0.3)
	var page: FootprintPage = editor.get_node("%Footprints")
	check("the page opens with the number of pins", page.is_visible_in_tree() and page.get_node("%Pins").value == 8)
	page.get_node("%Package").select(1)
	page._on_package_chosen(1)
	page.get_node("%Pitch").value = 0.65
	page.get_node("%PadWidth").value = 0.4
	page.get_node("%FootprintName").text = "Test_SO8"
	page._on_make_pads()
	await wait(0.2)
	check("every pin has a pad: %s" % editor.get_node("%PadCheck").text, editor.get_node("%PadCheck").text.begins_with("✓"))
	shot("87_part_footprint")
	page.get_node("%Editor").canvas.board.pads.pop_back()
	page.get_node("%Editor").canvas.commit()
	check("a missing pad is named", "8" in editor.get_node("%PadCheck").text)
	page.undo()
	await wait(0.1)
	var path := Footprints.folder().path_join("Test_SO8.kicad_mod")
	check("saving gives it to the part", page.save() == "Test_SO8" and FileAccess.file_exists(path) and editor._part.footprint == "Test_SO8")
	var f := Footprints.make("Test_SO8")
	check("the file has pads, outline and courtyard", f.pads.size() == 8 and f.art.any(func(d): return d.layer == "F.CrtYd") and f.art.any(func(d): return d.layer == "F.SilkS"))
	check("nothing is left to save", not page.is_changed())
	editor.hide()
	DirAccess.remove_absolute(path)

## Several parts at once, from the library and from the list at the mouse, and what a part does.
func add_parts() -> void:
	var files := DirAccess.get_files_at("res://components")
	var library: Window = main.get_node("%PartLibrary")
	library.open()
	await until(func(): return PartCatalog.unread().is_empty())
	library.get_node("%Search").text = "resistor"
	library._list_parts()
	await wait(0.2)
	var list: Array = library._parts()
	for e in list.slice(0, 3): library._marked[e.key] = e
	library._list_parts()
	await wait(0.2)
	shot("80_library_marked")
	check("the button counts what is ticked: %s" % library.get_node("%Place").text, "3" in library.get_node("%Place").text)
	var before: int = canvas.sheet.parts().size()
	var free := func(x: float, y: float) -> Vector2: return canvas.view.transform.affine_inverse() * Vector2(x, y)
	library.get_node("%Place").pressed.emit()
	await wait(0.2)
	for i in 3:
		await click(free.call(60, 40 + 70 * i))
		await wait(0.1)
	check("three ticked parts are placed with three clicks", canvas.sheet.parts().size() == before + 3)
	var quick: Popup = main.get_node("QuickAdd")
	main.run_command("Add Part")
	await wait(0.2)
	quick.get_node("%Search").text = "74HC595"
	quick._list()
	await wait(0.1)
	shot("81_quick_add")
	check("the list at the mouse finds parts of KiCad's libraries", quick.get_node("%Parts").item_count > 1)
	quick.get_node("%Parts").select(1, false)
	check("it takes several too", quick.get_node("%Place").text != "")
	quick.hide()
	# A part of KiCad without a model gets one, and the model can be changed.
	var entry: Dictionary = PartCatalog.find("LM7805_TO220", PartCatalog.all())[0]
	var path := PartCatalog.take(entry, main)
	check("the part is there as a file", path != "")
	main.place_part(path)
	await click(free.call(200, 60))
	await wait(0.1)
	var regulator: CustomPart = canvas.sheet.parts().back()
	check("its pins have names and it has a SPICE model", regulator.pins.size() == 3 and ".subckt" in regulator.spice)
	canvas.select_parts([String(regulator.name)])
	main.run_command("Edit Behavior")
	await wait(0.3)
	var editor: SpiceEditor = main.get_node("%SpiceEditor")
	var code: CodeEdit = editor.get_node("%Code")
	check("the editor shows the ngspice text", editor.visible and code.text == regulator.spice)
	if SimulatorWindow.engine():
		check("ngspice runs it: " + SpiceEditor.check(code.text, [regulator]), SpiceEditor.check(code.text, [regulator]) == "")
		check("a mistake is found", SpiceEditor.check(code.text.replace(".ends", "R9 1 nonsense\n.ends"), [regulator]) != "")
	shot("82_spice_editor")
	code.text = code.text.replace(".ends", "Rmine 1 2 12k\n.ends")
	editor.get_node("%Side").current_tab = SpiceEditor.DIGITAL
	await wait(0.1)
	shot("83_digital_editor")
	check("the program has a page of its own", code.text == regulator.program)
	editor._on_ok()
	await wait(0.2)
	regulator = canvas.sheet.parts().back()
	check("the part on the sheet has the change", "Rmine" in regulator.spice and "Rmine" in "\n".join(SpiceNetlist.of(canvas.sheet, "").models.keys()))
	for f in DirAccess.get_files_at("res://components"): if f not in files: DirAccess.remove_absolute("res://components/" + f)      # only what this test took

## The ribbon next to the playground and the schematic, and in the library.
func ribbon() -> void:
	var strip: Ribbon = main.get_node("%ToolStrip")
	var pressed := func(): return strip.buttons().filter(func(b): return b.button_pressed).map(func(b): return String(b.name))
	for tab in 2:
		main.get_node("%Tabs").current_tab = tab
		canvas = [main.canvas, main.schematic][tab]
		await wait(0.3)
		check("select is the tool at first", pressed.call() == ["Select"])
		for b in ["Wire", "Ground", "NetLabel"]:
			strip.get_node("%" + b).pressed.emit()
			await wait(0.1)
			check("%s stays pressed in tab %d" % [b, tab], pressed.call() == [b])
		await key(KEY_ESCAPE)
		await wait(0.1)
		check("Esc goes back to select", pressed.call() == ["Select"])
		strip.get_node("%Symbol").pressed.emit()
		await wait(0.2)
		var list: Control = main.get_node("%Symbols")
		check("parts open next to the ribbon", list.visible and list.get_global_rect().end.x <= strip.global_position.x and list.size.y > 300 and list.get_node("%Search").has_focus())
		shot("60_parts_%d" % tab)
		await type("led")
		var parts := canvas.sheet.parts().size()
		await type("\n")
		await wait(0.1)
		check("Enter takes the first match and closes the list", not list.visible and canvas.sheet.parts().size() == parts + 1 and canvas.mode == SchematicCanvas.Mode.FLOAT)
		canvas.cancel()
		strip.get_node("%Symbol").pressed.emit()
		await wait(0.1)
		await click(canvas.view.transform.affine_inverse() * Vector2(60, 60))
		check("a click on the sheet closes the list", not list.visible)
		list.get_node("%Search").text = ""
		list._on_search_changed("")
		canvas.cancel()
		strip.get_node("%Look").pressed.emit()
		await wait(0.1)
		var grid: ShaderMaterial = canvas.get_node("%Grid").material
		var was: bool = grid.get_shader_parameter("show_grid")
		shot("61_look_%d" % tab)
		strip.choices.get_node("%Choices").get_child(0).pressed.emit()
		check("a choice runs its command", grid.get_shader_parameter("show_grid") != was and not strip.choices.visible)
		canvas.toggle_grid()
	main.toggle_properties()
	await wait(0.1)
	check("the properties can be hidden", not main.get_node("%Properties").visible)
	main.toggle_properties()
	main.pcb_tab()
	await wait(0.2)
	main.add_symbol()
	await wait(0.2)
	check("adding a part leaves the board", main.editor == main.canvas and main.get_node("%Symbols").visible)
	strip.close()
	canvas = main.canvas
	main.part_library()
	await wait(0.4)
	shot("62_library")
	main.get_node("%PartLibrary").hide()
	main.new_part()
	await wait(0.4)
	main.get_node("%PartEditor/%Steps").current_tab = 0
	await wait(0.2)
	shot("63_part_editor")
	main.get_node("%PartEditor").hide()

## Opens a project of KiCad with its board, changes it, and saves it for KiCad again.
func kicad_boards() -> void:
	var dir := OS.get_user_data_dir().path_join("kicad_boards")
	DirAccess.make_dir_recursive_absolute(dir)
	for file in DirAccess.get_files_at(dir): DirAccess.remove_absolute(dir.path_join(file))
	for ending in ["pcb", "sch", "pro"]: DirAccess.copy_absolute(ProjectSettings.globalize_path("res://tests/kicad/amplifier.kicad_" + ending), dir.path_join("amp.kicad_" + ending))
	var file := dir.path_join("amp.kicad_pcb")
	var original := FileAccess.get_file_as_string(file)
	main._show_project(dir.path_join("amp.kicad_pro"))
	var at_once := [CircuitSync.circuit(main.schematic.sheet), CircuitSync.circuit(canvas.sheet), main.pcb.canvas.board.to_text()]
	main.slow_from = 0
	await main._show_project(dir.path_join("amp.kicad_pro"))
	main.slow_from = 3_000_000
	check("a large project opens in the background, and is the same", at_once == [CircuitSync.circuit(main.schematic.sheet), CircuitSync.circuit(canvas.sheet), main.pcb.canvas.board.to_text()] and not main.get_node("%Loading").visible)
	main.pcb_tab()
	await wait(0.3)
	shot("55_kicad_board")
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	var board := area.board
	check("a KiCad board opens with its schematic", board.refs().size() == 15 and board.tracks.size() == 59 and board.fills.size() == 1)
	check("its copper fits the circuit", board.ratsnest.is_empty() and board.shorts.is_empty() and board.tight.is_empty())
	main.save_project()
	check("what was not changed is saved as it was", FileAccess.get_file_as_string(file) == original.replace("\r\n", "\n") and main.project_path.get_file() == "amp.kicad_pro")

	# Change it in every way.
	var ref: String = board.refs()[0]
	area.select_parts([ref])
	area.flip()
	area.turn(90)
	editor._on_sides(editor._copper.find(PcbLayers.with(4)))
	area.layer = 4
	board.tracks.append({ "layer": 4, "width": 0.3, "a": [100, 60], "b": [110, 60] })
	editor._on_via_kind(1)
	area.layer = 8
	area.layer = 4
	board.vias.append(board.new_via(Vector2(100, 60)))
	check("a via can join only two layers", board.vias[-1].get("layers") == 12)
	editor._on_chosen("Area", 2)
	area.tool = PcbCanvas.Tool.ZONE
	for at in [Vector2(120, 60), Vector2(130, 60), Vector2(130, 70)]:
		area._cursor = at
		area._click_area(false)
	area._click_area(true)
	check("a keep-out area is drawn", board.zones.size() == 2 and board.zones[1].keepout.tracks)
	area.tool = PcbCanvas.Tool.SELECT
	area._select([["zone", 0]])
	editor.get_node("Panel/Tabs").current_tab = 0
	await wait(0.2)
	shot("56_area_settings")
	editor.get_node("%ZonePriority").value = 3
	board.tracks.append({ "layer": 1, "width": 0.3, "a": [122, 61], "b": [128, 61] })
	area.commit()
	check("the rule check knows keep-out areas", board.check().any(func(p): return "keep-out" in p.text))
	board.tracks.pop_back()
	editor.board_setup()
	await wait(0.2)
	shot("57_board_setup")
	editor.get_node("%Own").text = "(version 1)\n(rule \"wide\" (layer inner) (condition \"A.Type == 'Track' && A.NetClass == 'Default'\") (constraint track_width (min 0.5mm)))"
	editor.get_node("%Setup").hide()
	editor._on_setup()
	check("one's own rules are checked", board.check().any(func(p): return "0.50 is the least" in p.text))
	var touching := board.shorts.map(func(p): return p.text)
	var zip := Gerber.files(board, "amp")
	check("the factory files have the inner layers", zip.has("amp-In1_Cu.g1") and zip.has("amp-In2_Cu.g2") and "Copper,L4,Bot" in zip["amp-B_Cu.gbl"])
	var before: Array = KicadBoardWriter._plain([board.parts[ref].at, board.parts[ref].angle, board.parts[ref].back, board.tracks.size(), board.vias[-1].layers, board.copper(), board.zones[1].pts, board.zones[0].priority])
	main.save_project()
	main._show_project(dir.path_join("amp.kicad_pcb"))
	await wait(0.2)
	board = area.board
	check("changes are in the KiCad files", KicadBoardWriter._plain([board.parts[ref].at, board.parts[ref].angle, board.parts[ref].back, board.tracks.size(), board.vias[-1].layers, board.copper(), board.zones[1].pts, board.zones[0].priority]) == before and "0.5mm" in board.own_rules)
	check("a part that was turned over is right", board.shorts.map(func(p): return p.text) == touching and board.fills.size() >= 1)
	var text := board.to_text()
	main._save_to(dir.path_join("amp.prj"))
	main._show_project(dir.path_join("amp.prj"))
	check("a project keeps a KiCad board", area.board.source == board.source and JSON.parse_string(area.board.to_text()) == JSON.parse_string(text))

	# Somebody else's board stays.
	main._show_project("res://circuits/demo.tscn")
	var theirs := FileAccess.get_file_as_string(file)
	main._save_to(dir.path_join("amp.kicad_sch"))
	check("saving a schematic does not write over another board", FileAccess.get_file_as_string(file) == theirs)

	# A board of the workbench.
	main.pcb_tab()
	await wait(0.2)
	board = area.board
	board.parts.R1.back = true
	board.outline = PcbBoard.corners(Rect2(0, 0, 90, 70))
	area.commit()
	editor.auto_route()
	while editor._router: await process_frame
	var open := board.ratsnest.size()
	var pads := board.items.filter(func(i): return i.kind == "pad").map(func(i): return [i.ref, i.number, PcbBoard.arr(i.at), i.net != ""])
	main._save_to(dir.path_join("demo.kicad_pcb"))
	var alone := KicadBoard.read(FileAccess.get_file_as_string(dir.path_join("demo.kicad_pcb"))).board
	alone.follow(ProjectFile.empty_sheet(true))
	check("a new board opens from its KiCad file", alone.ratsnest.size() == open and alone.shorts.is_empty() and alone.outline.size() == 4 and alone.tracks.size() == board.tracks.size())
	check("with every pad in its place", alone.items.filter(func(i): return i.kind == "pad").map(func(i): return [i.ref, i.number, PcbBoard.arr(i.at), i.net != ""]) == pads)
	main._show_project(dir.path_join("demo.kicad_pcb"))
	await wait(0.2)
	check("and with its schematic", area.board.ratsnest.size() == open and area.board.refs().size() == 9)
	if shots and FileAccess.file_exists(OS.get_environment("KICAD_BOARD")):
		main._show_project(OS.get_environment("KICAD_BOARD"))
		await wait(0.5)
		shot("58_kicad_demo")

## Opens tests/kicad/small.kicad_sch: a divider whose lower half is a sheet that is used twice.
func kicad_files() -> void:
	main._show_project("res://tests/one_pico.tscn")
	main._show_project("res://tests/kicad/small.kicad_sch")
	var drawing: SchematicCanvas = main.schematic
	check("a KiCad schematic opens with its sheets", Array(drawing.sheet.pages) == ["small", "A", "B"])
	check("each use of a sheet has its own references", CircuitSync.real_parts(drawing.sheet).keys() == ["R1", "R2", "R3"])
	check("the playground shows the same circuit", CircuitSync.same(canvas.sheet, drawing.sheet) and canvas.sheet.parts().size() > 3)
	var net := func(sheet: Sheet, ref: String, pin: String) -> int: return sheet.get_node("Parts/" + ref).pins[pin].net
	drawing.sheet.trace_nets()
	check("sheet pins join the sheets", net.call(drawing.sheet, "R1", "Pin2") == net.call(drawing.sheet, "R2", "Pin1") and net.call(drawing.sheet, "R2", "Pin1") == net.call(drawing.sheet, "R3", "Pin1"))
	check("a KiCad schematic runs", await until(func(): return absf(canvas.sheet.get_node("Parts/R1").volts("Pin2") - 1.1) < 0.02))
	check("the electrical check finds nothing", ElectricalCheck.run(drawing.sheet).is_empty())
	main.schematic_tab()
	await wait(0.3)
	shot("20_kicad")
	# Moving a part and changing a value, and undo, as with any other drawing.
	drawing.select_parts(["R1"])
	drawing.selection[0].set("value", "2k")
	drawing.selection[0].refresh()
	drawing.commit()
	check("a changed value reaches the playground", canvas.sheet.get_node("Parts/R1").value == "2k")
	drawing.undo()
	check("undo brings it back", drawing.sheet.get_node("Parts/R1").value == "1k" and canvas.sheet.get_node("Parts/R1").value == "1k")
	var dir := OS.get_user_data_dir().path_join("kicad_test")
	DirAccess.make_dir_recursive_absolute(dir)
	for file in DirAccess.get_files_at(dir): DirAccess.remove_absolute(dir.path_join(file))
	main._save_to(dir.path_join("copy.kicad_sch"))
	var files := Array(DirAccess.get_files_at(dir)).filter(func(f): return f.ends_with("sch"))
	check("each sheet is saved in a file", files == ["copy.kicad_sch", "part.kicad_sch", "part_2.kicad_sch"])
	var text := FileAccess.get_file_as_string(dir.path_join("copy.kicad_sch"))
	check("what the workbench does not use is kept", "\"Yageo\"" in text and "(rev \"2\")" in text and "Two loads" in text)
	var again := KicadSchematic.open(dir.path_join("copy.kicad_sch"))
	root.add_child(again.sheet)
	check("and opens as the same circuit", again.problem == "" and again.messages.is_empty() and CircuitSync.same(again.sheet, drawing.sheet))
	again.sheet.free()
	main._save_to(dir.path_join("copy.prj"))
	var before := CircuitSync.circuit(drawing.sheet)
	main._show_project(dir.path_join("copy.prj"))
	check("a project keeps the KiCad parts", CircuitSync.circuit(drawing.sheet) == before and drawing.sheet.info(1).get("file") == "part.kicad_sch")
	# A drawing of the workbench.
	main.playground()
	main._show_project("res://circuits/demo.tscn")
	before = CircuitSync.circuit(drawing.sheet)
	main._save_to(dir.path_join("demo.kicad_sch"))
	again = KicadSchematic.open(dir.path_join("demo.kicad_sch"))
	root.add_child(again.sheet)
	check("parts of the workbench survive a KiCad file", CircuitSync.circuit(again.sheet) == before)
	if CircuitSync.circuit(again.sheet) != before: print(before, "\n", CircuitSync.circuit(again.sheet))
	again.sheet.free()
	if shots and FileAccess.file_exists(OS.get_environment("KICAD_DEMO")):
		var start := Time.get_ticks_msec()
		main._show_project(OS.get_environment("KICAD_DEMO"))
		print("real drawing shown after %d ms" % (Time.get_ticks_msec() - start))
		main.schematic_tab()
		await wait(0.5)
		drawing.show_page(0)
		await wait(0.3)
		shot("21_real")
		drawing.show_page(1)
		await wait(0.3)
		shot("22_real")
		start = Time.get_ticks_msec()
		drawing.commit()
		print("one change takes %d ms, a frame %.1f ms" % [Time.get_ticks_msec() - start, 1000.0 / Engine.get_frames_per_second()])
	main.playground()

## The tools of the schematic that KiCad has too.
func drawing_tools() -> void:
	main._show_project(main.blank_circuit)
	main.schematic_tab()
	await wait(0.4)
	canvas = main.get_node("%Schematic")          # mouse() and click() work on this one
	var sheet := func() -> Sheet: return canvas.sheet
	var strip: Ribbon = main.get_node("%ToolStrip")
	canvas.show_page(0)
	var answer := func(text: String) -> void:
		var ask: AskDialog = canvas.get_node("%Ask")
		check("it asks for %s" % text, ask.visible)
		for n in ["%Line", "%Lines"]: ask.get_node(n).text = text
		ask.hide()
		ask._on_confirmed()
		await wait(0.05)
	var drag_out := func(command: String, from: Vector2, to: Vector2) -> void:
		main.run_command(command)
		await click(from)
		await click(to)
	# A sheet symbol makes a sheet, and its pins follow the labels on that sheet.
	await drag_out.call("Draw Sheet", Vector2(0, -200), Vector2(200, -80))
	await answer.call("Power")
	await wait(0.1)
	check("a sheet symbol has its own sheet", sheet.call().pages == PackedStringArray(["Sheet 1", "Power"]) and strip.tool == "SheetSymbol")
	main.run_command("Place Sheet Label")
	await answer.call("OUT0")
	var inside: Vector2 = Vector2(sheet.call().pitch, 0)
	canvas.show_page(1)
	await click(inside)
	await click(inside + Vector2(0, 100))
	await key(KEY_ESCAPE)
	var names: Array = sheet.call().parts().filter(func(p): return p is SheetLabel).map(func(p): return p.net_name())
	check("the next label counts up, and knows its sheet", names == ["/Power/OUT0", "/Power/OUT1"])
	main.run_command("Update Sheet Pins")
	canvas.show_page(0)
	var block: SheetBlock = Hierarchy.blocks(sheet.call())[0]
	check("the sheet symbol has a pin for each label", block.ports.map(func(p): return p.name) == ["OUT0", "OUT1"])
	canvas.place_part("res://components/resistor.tscn")
	await click(Vector2(-200, -100))
	# Esc and undo make the parts anew.
	var r := func() -> PartNode: return sheet.call().parts().filter(func(p): return CircuitSync.is_real(p))[0]
	var foot: Pin = r.call().pins.values()[1]
	var foot_at := foot.sheet_position()
	var head_at: Vector2 = r.call().pins.values()[0].sheet_position()
	sheet.call().add_wire(PackedVector2Array([foot.sheet_position(), Vector2(-40, foot.sheet_position().y), Vector2(-40, block.pins["OUT0"].sheet_position().y), block.pins["OUT0"].sheet_position()]))
	canvas.commit()
	check("a pin of the sheet symbol is the net of the label inside", sheet.call().net_title(foot.net) == "/Power/OUT0")
	# Dragging a pin of the symbol, and its corner.
	var pin_at: Vector2 = block.pins["OUT0"].sheet_position()
	await drag(pin_at + Vector2(12, 0), pin_at + Vector2(12, 60))
	block = Hierarchy.blocks(sheet.call())[0]
	check("a sheet pin can be dragged, with its wire", block.ports[0].at.y == 80 and block.pins["OUT0"].connected)
	await drag(block.position + block.block_size, block.position + Vector2(300, 160))
	check("the corner changes the size", block.block_size == Vector2(300, 160))
	canvas.rename_sheet(1, "Supply")
	check("a new name of the sheet reaches everything", block.title == "Supply" and sheet.call().net_title(r.call().pins.values()[1].net) == "/Supply/OUT0")
	# Marks.
	main.run_command("Place No Connect")
	await click(head_at)
	await wait(0.05)
	check("the tool stays active", strip.tool == "NoConnect")
	await key(KEY_ESCAPE)
	check("a mark is on the pin", sheet.call().notes().any(func(n): return n.is_no_connect() and n.position == head_at))
	main.run_command("Place Bus Entry")
	await click(Vector2(-300, 200))
	await key(KEY_ESCAPE)
	main.run_command("Place Junction")
	await click(foot_at)
	await key(KEY_ESCAPE)
	check("a junction is placed", sheet.call().junctions().size() == 1)
	main.run_command("Highlight Net")
	await click(foot_at)
	check("a net is highlighted", sheet.call().wires().filter(func(w): return w.lit).size() == 1)
	shot("23_highlight")
	await key(KEY_ESCAPE)
	check("Esc ends that", sheet.call().wires().all(func(w): return not w.lit) and canvas.mode == SchematicCanvas.Mode.SELECT)
	# Shapes.
	var before: int = sheet.call().notes().size()
	await drag_out.call("Add Rectangle", Vector2(-400, 100), Vector2(-300, 160))
	await drag_out.call("Add Circle", Vector2(-240, 130), Vector2(-200, 130))
	await drag_out.call("Add Ellipse", Vector2(-180, 100), Vector2(-80, 160))
	await drag_out.call("Add Arc", Vector2(-60, 160), Vector2(40, 160))
	await click(Vector2(-10, 110))
	await drag_out.call("Add Curve", Vector2(60, 160), Vector2(160, 160))
	await click(Vector2(60, 100))
	await click(Vector2(160, 100))
	await drag_out.call("Add Table", Vector2(200, 100), Vector2(440, 220))
	await drag_out.call("Add Polygon", Vector2(-400, 200), Vector2(-300, 200))
	await click(Vector2(-350, 280))
	await click(Vector2(-400, 200))
	await drag_out.call("Add Lines", Vector2(-240, 200), Vector2(-200, 280))
	await click(Vector2(-160, 200))
	await click(Vector2(-160, 200), MOUSE_BUTTON_LEFT, {}, true)
	await drag_out.call("Add Rule Area", Vector2(-120, 200), Vector2(0, 200))
	await click(Vector2(0, 280))
	await click(Vector2(-120, 200))
	await drag_out.call("Add Text Box", Vector2(20, 200), Vector2(160, 260))
	await answer.call("In a box")
	main.run_command("Add Text")
	await answer.call("Two\nlines")
	await click(Vector2(-400, -200))
	await key(KEY_ESCAPE)
	var kinds: Array = sheet.call().notes().slice(before).map(func(n): return n.kind())
	check("every shape is drawn %s" % [kinds], kinds == ["rectangle", "circle", "polyline", "arc", "bezier", "table", "polyline", "polyline", "rule_area", "text_box", "text"])
	var table: Note = sheet.call().notes().filter(func(n): return n.kind() == "table")[0]
	table.set("cells", "Pin | Use\n1 | Power")
	table.refresh()
	check("a table takes its text", table.get("cells").begins_with("Pin | Use") and table._texts.size() == 4)
	var text: Note = sheet.call().notes()[-1]
	canvas._select([text])
	canvas.rotate_right()
	canvas.rotate_right()
	check("a text stays readable when it is turned", not text._texts[0][3] and text._texts[0][4] == Vector2(-1, 1))
	var arc: Note = sheet.call().notes().filter(func(n): return n.kind() == "arc")[0]
	var was := arc.bounds()
	canvas._select([arc])
	for i in 4: canvas.rotate_left()
	check("four turns bring a shape back", arc.bounds().is_equal_approx(was))
	canvas._select([])
	await wait(0.1)
	shot("24_shapes")
	# All of it goes through a KiCad file.
	var path := OS.get_user_data_dir().path_join("tools.kicad_sch")
	for file in ["tools", "Power"]: DirAccess.remove_absolute(path.get_base_dir().path_join(file + ".kicad_sch"))
	main._save_to(path)
	var again := KicadSchematic.open(path)
	check("the KiCad file has it all", again.problem == "" and again.sheet.notes().size() == sheet.call().notes().size() and again.sheet.pages[1] == "Supply")
	if again.sheet:
		root.add_child(again.sheet)
		check("and is the same circuit", CircuitSync.same(again.sheet, sheet.call()))
		again.sheet.free()
	# The sheet goes with its symbol only if it is empty.
	canvas._select([Hierarchy.blocks(sheet.call())[0]])
	canvas.delete_selected()
	check("a sheet with something on it stays", sheet.call().pages.size() == 2)
	canvas.undo()
	check("undo brings the symbol back", Hierarchy.blocks(sheet.call()).size() == 1)
	main.playground()
	await wait(0.2)
	main.run_command("Draw Sheet")
	check("the playground has no sheet symbols", main.canvas.mode == SchematicCanvas.Mode.SELECT)
	canvas = main.get_node("%Canvas")

## What works on the whole drawing: numbers, find, fields, page settings, net classes and files for other programs.
func whole_drawing() -> void:
	main._show_project(main.blank_circuit)
	main.schematic_tab()
	await wait(0.4)
	var drawing: SchematicCanvas = main.get_node("%Schematic")
	var board: PcbBoard = main.pcb.canvas.board
	drawing.select_all()
	drawing.delete_selected()
	for at in [Vector2(200, 0), Vector2(0, 0), Vector2(0, 200)]:
		var r: PartNode = load("res://components/resistor.tscn").instantiate()
		drawing.sheet.add_part(r)
		r.position = at
	drawing.commit()
	var at := func(ref: String) -> Vector2: return drawing.sheet.get_node("Parts/" + ref).position
	main.pcb.follow(drawing.sheet)
	board.parts.R1.at = [55, 66]
	# Numbers
	main._on_numbering_chosen(false, 0, false)
	check("parts are numbered row by row", at.call("R1") == Vector2(0, 0) and at.call("R2") == Vector2(200, 0) and at.call("R3") == Vector2(0, 200))
	check("the playground has the same numbers", drawing.twin.sheet.has_node("Parts/R3") and CircuitSync.same(drawing.sheet, drawing.twin.sheet))
	check("the board keeps the place of each part", board.parts.R2.at[0] == 55)
	drawing.undo()
	check("undo gives the old numbers back, on the board too", at.call("R1") == Vector2(200, 0) and board.parts.R1.at[0] == 55)
	drawing.redo()
	check("redo too", at.call("R2") == Vector2(200, 0) and board.parts.R2.at[0] == 55)
	main._on_numbering_chosen(true, 100, false)
	check("numbers by column, from 101", at.call("R101") == Vector2(0, 0) and at.call("R102") == Vector2(0, 200) and at.call("R103") == Vector2(200, 0))
	drawing.select_parts(["R101"])
	await wait(0.05)
	var line: LineEdit = main.get_node("%Properties").get_node("%Fields").get_child(1)
	line.text_submitted.emit("R7")
	check("a reference can be typed", at.call("R7") == Vector2(0, 0))
	check("but not one that is taken", not drawing.rename_parts({ "R7": "R102" }))
	# Find and replace
	main.find_and_replace()
	var find := main.get_node("%Find")
	find.get_node("%What").text = "r10"
	find.search()
	check("find sees references", find._found.size() == 2)
	find.get_node("%Case").button_pressed = true
	check("and minds capitals if asked", find._found.is_empty())
	find.get_node("%What").text = "R10"
	find.get_node("%With").text = "R20"
	find.search()
	find._on_replace_all()
	check("replace all changes references", at.call("R202") == Vector2(0, 200) and drawing.twin.sheet.has_node("Parts/R203"))
	shot("25_find")
	find.hide()
	# Fields
	main.edit_fields()
	var fields := main.get_node("%FieldTable")
	var list: Tree = fields.get_node("%List")
	check("the table has a line for each part", list.get_root().get_child_count() == 3)
	fields.get_node("%Group").button_pressed = true
	await wait(0.05)
	check("equal parts share a line", list.get_root().get_child_count() == 1 and list.get_root().get_child(0).get_text(0) == "R7, R202, R203")
	shot("26_fields")
	fields.hide()
	# Page settings
	main.page_settings()
	var page := main.get_node("%Page")
	for i in page.get_node("%Paper").item_count: if page.get_node("%Paper").get_item_metadata(i) == "A3": page.get_node("%Paper").select(i)
	for f in { "Title": "Power supply", "Rev": "B", "Company": "Bench", "Date": "2026-12-22", "Comment1": "First Ω" }: page.get_node("%" + f).text = { "Title": "Power supply", "Rev": "B", "Company": "Bench", "Date": "2026-12-22", "Comment1": "First Ω" }[f]
	var corner: Vector2 = drawing.sheet.page_area(0).position - at.call("R7")
	shot("27_page")
	page.hide()
	page._on_confirmed()
	await wait(0.1)
	check("the sheet is A3, and parts keep their distance to its corner", drawing.sheet.page_area(0).size.is_equal_approx(Vector2(420, 297) * SymbolLibrary.MM) and drawing.sheet.page_area(0).position - at.call("R7") == corner)
	check("the frame shows the title", drawing.get_node("%DrawingSheet/Title").text == "Power supply" and "Rev: B" in drawing.get_node("%DrawingSheet/Line").text)
	check("both drawings stay one circuit", CircuitSync.same(drawing.sheet, drawing.twin.sheet))
	# Net classes
	var r7: PartNode = drawing.sheet.get_node("Parts/R7")
	var from: Vector2 = r7.pins.values()[1].sheet_position()
	var to: Vector2 = drawing.sheet.get_node("Parts/R203").pins.values()[0].sheet_position()
	drawing.sheet.add_wire([from, to])
	drawing.sheet.net_settings = { "classes": [NetClasses.NEW, NetClasses.NEW.merged({ "name": "power", "priority": 0, "schematic_color": "rgba(255, 128, 0, 1.000)" }, true)], "netclass_patterns": [{ "netclass": "power", "pattern": "Net-(R*-?)" }] }
	drawing.commit()
	drawing.sheet.show_plain()
	check("a pattern puts a net in a class, with its color", NetClasses.of(drawing.sheet).values() == ["power"] and drawing.sheet.wires()[0].default_color.is_equal_approx(Color8(255, 128, 0)))
	main.net_classes()
	await wait(0.1)
	shot("28_net_classes")
	main.get_node("%NetClasses").hide()
	main.get_node("%NetClasses")._on_confirmed()
	check("it keeps the color and the gap of a pair", NetClasses.color(drawing.sheet.net_settings.classes[1]).is_equal_approx(Color8(255, 128, 0)) and main.get_node("%NetClasses/Column/Classes").columns == 10)
	check("the table gives back what it got", drawing.sheet.net_settings.classes[1].name == "power" and drawing.sheet.net_settings.netclass_patterns[0].pattern == "Net-(R*-?)")
	# Files
	var folder := OS.get_user_data_dir()
	for ending in ["pdf", "svg", "net"]:
		main.get_node("%ExportDialog").filters = ["*.%s;x" % ending]
		main._export(folder.path_join("whole." + ending))
	var pdf := FileAccess.get_file_as_bytes(folder.path_join("whole.pdf"))
	check("a PDF is written", pdf.slice(0, 5).get_string_from_ascii() == "%PDF-" and pdf.size() > 5000)
	var svg := XMLParser.new()
	svg.open(folder.path_join("whole.svg"))
	var count := 0
	while svg.read() == OK: count += 1
	check("an SVG is written", count > 100)
	var net := Sexpr.parse(FileAccess.get_file_as_string(folder.path_join("whole.net")))
	var joined := Sexpr.children(Sexpr.child(net, "nets"), "net").filter(func(n): return Sexpr.children(n, "node").size() == 2)
	check("the netlist has the parts and the net", Sexpr.children(Sexpr.child(net, "components"), "comp").size() == 3 and joined.size() == 1 and Sexpr.value(joined[0], "class") == "power")
	var kicad := folder.path_join("whole.kicad_sch")
	for ending in [".kicad_sch", ".kicad_pro"]: DirAccess.remove_absolute(folder.path_join("whole" + ending))
	main._save_to(kicad)
	var again := ProjectFile.open(kicad)
	check("title, paper and net classes are in the KiCad files", again.problem == "" and TitleBlock.read(again.schematic, 0).company == "Bench" and TitleBlock.paper(again.schematic, 0)[0] == "A3" and again.schematic.net_settings.classes.size() == 2)
	check("whole numbers stay whole", "\"wire_width\": 6," in FileAccess.get_file_as_string(folder.path_join("whole.kicad_pro")))
	again.schematic.free()
	main.playground()

## Drawings, texts, tables and dimensions on the board, and the tools for nets, distances and places.
func board_tools() -> void:
	main._show_project("res://circuits/demo.tscn")
	main.pcb_tab()
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	var board := area.board
	board.outline = PcbBoard.corners(Rect2(0, 0, 100, 80))
	var click := func(points: Array, double := false) -> void:
		for k in points.size():
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = true
			event.double_click = double and k == points.size() - 1
			area._cursor = points[k]
			event.position = area._origin + points[k] * area._zoom
			area._pressed(event)
			area._released()
	var draw := func(button: String, index: int, points: Array, double := false) -> void:
		editor._on_ribbon(button)
		editor._on_chosen(button, index)
		click.call(points, double)
	draw.call("Draw", 0, [Vector2(4, 70), Vector2(14, 70), Vector2(14, 76)])
	check("lines go on until they are ended", board.drawings.size() == 2 and area.tool == PcbCanvas.Tool.DRAW and area.pen.points.size() == 1)
	area.cancel()
	draw.call("Draw", 1, [Vector2(18, 70), Vector2(28, 76)])
	draw.call("Draw", 2, [Vector2(35, 73), Vector2(38, 73)])
	draw.call("Draw", 3, [Vector2(42, 76), Vector2(50, 76), Vector2(46, 71)])
	draw.call("Draw", 4, [Vector2(54, 76), Vector2(60, 76), Vector2(57, 70), Vector2(57, 70)], true)
	draw.call("Draw", 5, [Vector2(64, 76), Vector2(74, 76), Vector2(64, 68), Vector2(74, 70)])
	check("every shape can be drawn", board.drawings.map(func(d): return d.shape) == ["line", "line", "rect", "circle", "arc", "poly", "curve"])
	for words in ["Hello", "A box with a longer text that needs some lines"]:
		draw.call("Text", int(words != "Hello"), [Vector2(84, 72)] if words == "Hello" else [Vector2(78, 50), Vector2(96, 60)])
		area.get_node("%Ask").hide()
		area.get_node("%Ask").get_node("%Lines").text = words
		area.get_node("%Ask")._on_confirmed()
	draw.call("Text", 2, [Vector2(60, 50), Vector2(76, 59)])
	area.cancel()
	area.tool = PcbCanvas.Tool.SELECT
	area._select([["drawing", board.drawings.size() - 1]])
	var about := DrawingFields.new(board.drawings[-1])
	about.set("cells", "R1 | 10k\nC1 | 1u")
	about.set("size", 1.2)
	check("a text box and a table", board.drawings[-2].text.begins_with("A box") and about.get("cells").begins_with("R1 | 10k\nC1 | 1u"))
	draw.call("Dimension", 0, [Vector2(0, 0), Vector2(100, 0), Vector2(50, -5)])
	draw.call("Dimension", 0, [Vector2(0, 0), Vector2(0, 80), Vector2(-5, 40)])
	draw.call("Dimension", 1, [Vector2(54, 76), Vector2(57, 70), Vector2(52, 71)])
	draw.call("Dimension", 2, [Vector2(35, 73), Vector2(36, 73)])
	draw.call("Dimension", 3, [Vector2(35, 73), Vector2(38, 73), Vector2(42, 68)])
	draw.call("Dimension", 4, [Vector2(20, 72), Vector2(24, 64)])
	area.get_node("%Ask").hide()
	area.get_node("%Ask").get_node("%Lines").text = "Look"
	area.get_node("%Ask")._on_confirmed()
	var measures := board.drawings.filter(func(d): return d.shape == "dimension")
	check("dimensions measure", measures.map(func(d): return Dimension.text(d)) == ["100.00 mm", "80.00 mm", "6.71 mm", "", "R 3.00 mm", "Look"] and measures[1].upright and not measures[0].upright)
	area.tool = PcbCanvas.Tool.SELECT
	click.call([Vector2(50, -5)])
	check("a dimension can be clicked", area.selection.size() == 1 and area.selection[0][0] == "drawing" and editor.get_node("%Drawing").visible)
	click.call([Vector2(100, 0)])
	check("and its points", area.selection == [["handle", board.drawings.find(measures[0]), 1]])
	area._move_handle(measures[0], 1, Vector2(90, 0))
	check("the number follows", Dimension.text(measures[0]) == "90.00 mm")
	area.zoom_to_fit()
	await wait(0.2)
	shot("60_board_drawings")

	# Turn and flip all of them four times: they are as before.
	var plain := func() -> String: return JSON.stringify(KicadBoardWriter._plain(board.drawings), "", true)
	var before: String = plain.call()
	area._select(range(board.drawings.size()).map(func(i): return ["drawing", i]))
	area.flip()
	check("the other side", board.drawings[0].layer == "B.SilkS" and board.drawings[7].mirror and plain.call() != before)
	area.flip()
	check("and back", plain.call() == before)
	area.undo()
	area.undo()

	# As a KiCad file and back.
	var text := KicadBoardWriter.text(board)
	var again := KicadBoard.read(text).board
	var lines := func(of: PcbBoard) -> Array: return of.drawings.map(func(d):
		var out := []
		PcbArt.add(out, d)
		return [d.layer, d.shape, out.map(func(l): return [Array(l[0]).map(func(p): return p.snappedf(0.01)), snappedf(l[1], 0.001), l[2]])])
	var a: Array = lines.call(board)
	var b: Array = lines.call(again)
	for i in a.size(): if i >= b.size() or a[i] != b[i]: print("DIFFERENT ", str(a[i]).left(300), " AND ", str(b[i]).left(300) if i < b.size() else "-")
	check("all drawings are in the KiCad file", a == b)
	again.follow(main.canvas.sheet)
	check("and saved again as they were", KicadBoardWriter.text(again) == text)

	# Tools for nets and places.
	var wired := board.items.filter(func(i): return i.kind == "pad" and i.net)
	var pad: Dictionary = wired[0]
	area.tool = PcbCanvas.Tool.LIGHT
	click.call([pad.at])
	check("a net lights up", area.lit == pad.net)
	shot("61_net_lit")
	area.light_up("")
	area.tool = PcbCanvas.Tool.MEASURE
	click.call([Vector2(3, 60), Vector2(6, 64)])
	check("a distance is measured", PcbCanvas._measure_text(area._measured[0], area._measured[1]).begins_with("5.000 mm"))
	area.tool = PcbCanvas.Tool.DELETE
	var count := board.drawings.size()
	click.call([Vector2(9, 70)])
	check("the delete tool", board.drawings.size() == count - 1 and area.tool == PcbCanvas.Tool.DELETE)
	editor._on_chosen("Origin", 0)
	area.tool = PcbCanvas.Tool.ORIGIN
	click.call([Vector2(0, 80)])
	check("the place of 0, 0", board.rules.origin == [0.0, 80.0] and "X100000000Y0D01*" in Gerber.files(board, "b")["b-Edge_Cuts.gm1"] and "(aux_axis_origin 0 80)" in KicadBoardWriter.text(board))
	area.tool = PcbCanvas.Tool.SELECT
	board.zones.assign([{ "layer": 3, "pad": pad.key, "pts": [[2, 2], [98, 2], [98, 78], [2, 78]] }])
	area.commit()
	area._select([["zone", 0]])
	var parts_open := board.ratsnest.size()
	editor._on_stitch()
	check("vias join an area on both sides", board.vias.size() > 20 and board.vias.all(func(v): return v.net == board.file_name(pad.net)) and board.shorts.is_empty() and board.tight.is_empty() and board.ratsnest.size() <= parts_open)
	await wait(0.2)
	shot("62_stitched")

	# Places.
	area._select([])
	board.vias.clear()
	board.zones.clear()
	area.commit()
	var parts := ["R1", "R2", "R3"].map(func(r): return ["part", r])
	board.parts.R2.at = [60, 20]
	board.parts.R3.at = [70, 47]
	area._select(parts)
	area.arrange("left")
	check("left edges in line", parts.all(func(p): return absf(board.box_of(p[1]).position.x - board.box_of("R1").position.x) < 0.01))
	board.parts.R2.at[1] = 20
	board.parts.R3.at[1] = 60
	board.parts.R1.at[1] = 10
	area.arrange("spread_down")
	check("spread evenly", absf(board.parts.R2.at[1] - 35) < 0.01)
	area.arrange("group")
	area.arrange("lock")
	area.turn(90)
	check("what is locked stays", board.parts.R2.angle == 0)
	area.arrange("unlock")
	area.tool = PcbCanvas.Tool.SELECT
	area._select([])
	click.call([PcbBoard.vec(board.parts.R2.at) + board.size_of("R2").get_center()])
	check("a click takes the whole group", area.selection.size() == 3)
	area.turn(90)
	check("a group turns as one", absf(board.parts.R2.at[1] - board.parts.R1.at[1]) < 0.01 and board.parts.R1.angle == 90)
	area.arrange("lock")
	again = KicadBoard.read(KicadBoardWriter.text(board)).board
	check("groups and locks are in the KiCad file", again.parts.R1.get("group") == board.parts.R1.group and again.parts.R3.get("locked") and not again.parts.U1.has("group"))
	area.arrange("unlock")
	area.put_in_pattern(Arrange.grid(1, 3, Vector2(0, 9)))
	check("parts in a grid", board.parts.R3.at == PcbBoard.arr(PcbBoard.vec(board.parts.R1.at) + Vector2(0, 18)))
	board.vias.append(board.new_via(Vector2(70, 30)))
	area.commit()
	area._select([["via", 0]])
	area.put_in_pattern(Arrange.circle(6, Vector2(70, 35), 360))
	check("a circle of vias", board.vias.size() == 6 and board.vias.all(func(v): return absf(PcbBoard.vec(v.at).distance_to(Vector2(70, 35)) - 5) < 0.01))
	var r1: Dictionary = board.items.filter(func(i): return i.kind == "pad" and i.ref == "R1")[0]
	var from: Vector2 = r1.at
	board.tracks.assign([[from, from + Vector2(-6, 0)], [from + Vector2(-6, 0), from + Vector2(-6, 9)]].map(func(l): return { "layer": 1, "width": 0.3, "a": PcbBoard.arr(l[0]), "b": PcbBoard.arr(l[1]) }))
	area.commit()
	area.round_corners(2)
	check("a round corner", board.tracks.size() == 3 and board.tracks[2].has("mid") and board.items.filter(func(i): return i.kind == "track").all(func(i): return i.group == board.items.filter(func(k): return k.kind == "pad" and k.ref == "R1")[0].group))
	area.set_teardrops(true)
	check("a teardrop", board.zones.size() == 2 and board.fills.size() == 2 and board.zones[0].has("teardrop"))
	again = KicadBoard.read(KicadBoardWriter.text(board)).board
	check("round corners and teardrops are in the KiCad file", again.tracks[2].has("mid") and again.zones[0].has("teardrop") and again.zones[0].filled.size() == 1)
	area.zoom_to_fit()
	editor.get_node("%Ribbon").open(editor.get_node("%Arrange"))
	await wait(0.2)
	shot("63_arranged")
	editor.get_node("%Ribbon").close()

func barcodes() -> void:
	var board := PcbBoard.new()
	board.outline = PcbBoard.corners(Rect2(0, 0, 60, 60))
	var code := Barcode.make("F.SilkS", Vector2(20, 20), "EECaS")
	board.drawings = [code]
	var dark: Array = Barcode.areas(code)
	check("a QR code fills its box", dark.reduce(func(a, b): return a.merge(b)) == Rect2(-5, -5, 10, 10) and not Barcode.problem(code))
	check("its corner is a square of 7 dark fields", dark.any(func(r): return r.is_equal_approx(Rect2(-5, -5, 70 / 21.0, 10 / 21.0))))
	var all: float = dark.reduce(func(n, r): return n + r.get_area(), 0.0)
	code.knockout = true
	check("light on dark is the rest and a margin", absf(Barcode.areas(code).reduce(func(n, r): return n + r.get_area(), 0.0) - (144 - all)) < 0.01)
	code.knockout = false
	DrawingFields.new(code).set("code", "Code 128")
	DrawingFields.new(code).set("shown", true)
	check("a bar code is wide and shows its text", code.box == [30.0, 6.0] and PcbArt.bounds(code).size.y > 7)
	PcbArt.turn(code, Vector2(20, 20), true)
	check("it turns", PcbArt.bounds(code).size.y > 29)
	code.layer = "B.SilkS"
	var again: Dictionary = KicadBoard.read(KicadBoardWriter.text(board)).board.drawings[0]
	check("KiCad's file keeps it", ["text", "code", "angle", "box", "shown", "layer", "p"].all(func(k): return again[k] == code[k]))
	var wrong := Barcode.make("F.SilkS", Vector2.ZERO, "Ä")
	wrong.code = "code39"
	check("it says what cannot be written", Barcode.problem(wrong) != "")

	# Drawings on copper.
	board.tracks = [{ "layer": PcbBoard.FRONT, "width": 0.3, "a": [10.0, 40.0], "b": [50.0, 40.0], "net": "" }]
	var line := { "layer": "F.Cu", "shape": "line", "width": 0.2, "p": [[30.0, 35.0], [30.0, 39.7]] }
	board.drawings = [line]
	var told := func() -> Array: return board.check().filter(func(p): return "on copper" in p.text)
	check("a drawing too close to a track is found", told.call().size() == 1 and "0.05 mm" in told.call()[0].text)
	line.p[1][1] = 41.0
	check("and one that touches it", "touches" in told.call()[0].text)
	line.layer = "B.Cu"
	check("not on the other side", told.call().is_empty())

## Micro-vias, and areas with sizes of their own: by hand, in both routers, in the rule check and in the files.
func dense_boards() -> void:
	# A wall with a gap of 0.38 mm: only the sizes of the area fit through it.
	var wall := ""
	for y in [[0.6, 4.81], [5.19, 9.4]]: wall += "item -1 9 3 0 1 10 5 0 4 9.9 %f 10.1 %f 10.1 %f 9.9 %f\n" % [y[0], y[0], y[1], y[1]]
	wall = wall.replace("item -1 9 3 0 1 10 5", "item -1 9 1 0 1 10 5")
	var text := "board 0 0 20.1 10.1 0.1 1 0.2 0.4 0.8 20\noutline 4 0 0 20 0 20 10 0 10\n%snet 1 2 0.3 0.2\nitem 1 1 1 0 1 3 5 0.4 1 3 5\nitem 1 2 1 0 1 17 5 0.4 1 17 5\n" + wall + "end\n"
	var results := []
	for extra in ["", "area 1 0.1 0.4 0.15 4 8 3 12 3 12 7 8 7\n"]: results.append(AutoRouter.work(text % extra, AutoRouter.program(), ProjectSettings.globalize_path("user://dense"), func(_a, _b): pass))
	check("auto route: without the area there is no way", results[0].left == 1)
	check("auto route: with it the track gets thin only there %s" % [results[1]], results[1].left == 0 and results[1].tracks.any(func(t): return is_equal_approx(t.width, 0.15)) and results[1].tracks.all(func(t): return t.width > 0.16 or minf(t.a[0], t.b[0]) > 7.8 and maxf(t.a[0], t.b[0]) < 12.2))

	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	main.pcb_tab()
	await wait(0.3)
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	var board := area.board
	board.outline = PcbBoard.corners(Rect2(0, 0, 120, 90))
	board.rules.sides = PcbLayers.with(4)
	editor.clear_tracks()
	var click := func(points: Array, double := false) -> void:
		for k in points.size():
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = true
			event.double_click = double and k == points.size() - 1
			area._cursor = points[k]
			event.position = area._origin + points[k] * area._zoom
			area._pressed(event)
			area._released()
	editor._on_ribbon("Area")
	editor._on_chosen("Area", 3)
	click.call([Vector2(90, 60), Vector2(110, 60), Vector2(110, 80), Vector2(90, 80), Vector2(90, 80)], true)
	check("an area is drawn that forbids nothing", board.zones.size() == 1 and not board.zones[0].keepout.values().has(true))
	area.tool = PcbCanvas.Tool.SELECT
	area.selection = [["zone", 0]]
	editor._show()
	editor.get_node("%AreaName").text = "Fine"
	for pair in [["Clearance", 0.1], ["Track", 0.12], ["Via", 0.4], ["Drill", 0.2]]: editor.get_node("%Area" + pair[0]).value = pair[1]
	await wait(0.1)
	shot("dense_area")
	check("its sizes are rules %s" % board.own_rules, BoardRules.area_sizes(board.own_rules, "Fine") == { "clearance": 0.1, "track": 0.12, "via": 0.4, "drill": 0.2 } and BoardRules.read(board.own_rules).problems.is_empty())
	check("they count only in it", is_equal_approx(board.sizes_of("", Vector2(100, 70)).track, 0.12) and is_equal_approx(board.sizes_of("", Vector2(80, 70)).track, board.rules.track))
	board.tracks = [{ "layer": 1, "width": 0.12, "a": [92, 70], "b": [108, 70], "net": "one" }, { "layer": 1, "width": 0.12, "a": [92, 70.24], "b": [108, 70.24], "net": "two" }]
	board.vias = [board.new_via(Vector2(100, 65))]
	area.commit()
	var told := func(word: String) -> bool: return board.check().any(func(p): return word in p.text and "Not connected" not in p.text)
	check("the rule check allows them there", board.vias[0].size == 0.4 and not told.call("Track is") and not told.call("Via") and board.tight.is_empty())
	for t in board.tracks: for e in ["a", "b"]: t[e][1] -= 25
	board.vias[0].at[1] = 50.0
	area.commit()
	check("and nowhere else %s %s" % [board.problems.map(func(p): return p.text).filter(func(t): return "Not conn" not in t), board.tight], told.call("Track is") and told.call("the hole is") and not board.tight.is_empty())
	# By hand between two walls 0.4 mm apart.
	board.vias = []
	board.tracks = [{ "layer": 1, "width": 0.3, "a": [92, 69.65], "b": [108, 69.65], "net": "one" }, { "layer": 1, "width": 0.3, "a": [92, 70.35], "b": [108, 70.35], "net": "two" }]
	area.commit()
	area.layer = PcbBoard.FRONT
	area.tool = PcbCanvas.Tool.TRACK
	click.call([Vector2(91, 70)])
	area._cursor = Vector2(109, 70)
	area._take(area._router.ask_at("fix", Vector2(109, 70)))
	area._take(area._router.ask("stop"))
	var middle := board.tracks.filter(func(t): return absf(t.a[1] - 70) < 0.05 and absf(t.b[1] - 70) < 0.05)
	check("a track is drawn between two others there %s" % [middle], middle.size() == 1 and is_equal_approx(middle[0].width, 0.12) and board.tracks.size() == 3 and board.tight.is_empty())
	area.cancel()

	# Micro-vias.
	board.tracks = []
	board.vias = []
	editor._on_via_kind(2)
	check("a laser goes to the next layer", area.layer == PcbBoard.FRONT and area.other_layer() == PcbLayers.list(board.copper())[1] and editor.get_node("%MicroRules").visible)
	area.tool = PcbCanvas.Tool.VIA
	click.call([Vector2(80, 50)])
	area.tool = PcbCanvas.Tool.SELECT
	await wait(0.1)
	shot("dense_micro")
	check("a micro-via is placed %s" % [board.vias], board.vias.size() == 1 and board.vias[0].get("micro") and is_equal_approx(board.vias[0].size, 0.3) and PcbLayers.count(board.vias[0].layers) == 2 and not told.call("Via"))
	area.tool = PcbCanvas.Tool.TRACK
	click.call([Vector2(60, 50)])
	area._cursor = Vector2(66, 50)
	area._take(area._router.ask_at("move", Vector2(66, 50)))
	area._add_route_via()
	area._take(area._router.ask_at("fix", Vector2(70, 54)))
	area._take(area._router.ask("stop"))
	check("a track changes its layer with one %s" % [board.vias], board.vias.size() == 2 and board.vias.all(func(v): return v.get("micro")) and board.tracks.any(func(t): return t.layer == PcbLayers.list(board.copper())[1]))
	area.cancel()
	var files := Gerber.files(board, "x")
	check("the laser has its own drill file", files.keys().any(func(f): return "L1-L2-laser" in f))
	var file := ProjectSettings.globalize_path("user://dense.kicad_pcb")
	DirAccess.remove_absolute(file)
	var trouble := KicadBoardWriter.save(file, board)
	var back := KicadBoard.read(FileAccess.get_file_as_string(file)).board
	check("KiCad's file keeps them %s" % trouble, trouble == "" and back.vias.size() == 2 and back.vias.all(func(v): return v.get("micro") and v.layers == board.vias[0].layers) and back.zones.size() == 1 and back.zones[0].get("title") == "Fine")
	board.vias[0].layers = PcbLayers.with(4) & ~PcbBoard.BACK
	area.commit()
	check("one through three layers is a mistake", told.call("goes through 3 layers"))
	editor._on_via_kind(0)

## Both routers keep to one's own rules, and say which one leaves no way.
func own_rules() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	main.pcb_tab()
	await wait(0.3)
	var editor: PcbEditor = main.get_node("%Pcb")
	var area: PcbCanvas = editor.canvas
	var board := area.board
	board.outline = PcbBoard.corners(Rect2(0, 0, 120, 90))
	board.rules.sides = PcbBoard.BOTH
	board.own_rules = ""
	editor.clear_tracks()
	var route := func() -> void:
		editor.auto_route()
		while editor._router: await process_frame
	var wrong := func() -> Array: return board.check().map(func(p): return p.text).filter(func(t): return "Not connected" not in t)
	await route.call()
	check("without rules there is no table", RuleTable.of(board, []) == null and board.ratsnest.is_empty() and wrong.call().is_empty())
	var length := {}
	for t in board.items.filter(func(i): return i.kind == "track"): length[t.net] = length.get(t.net, 0.0) + t.shape.pts[0].distance_to(t.shape.pts[-1])
	var names := length.keys()
	names.sort_custom(func(a, b): return length[a] > length[b])
	var one := board.file_name(names[0])
	var two := board.file_name(names[1])
	board.zones = [{ "title": "Quiet", "layer": PcbBoard.BOTH, "pts": [[0, 0], [120, 0], [120, 30], [0, 30]], "keepout": { "tracks": false, "vias": false, "pads": false, "copperpour": false, "footprints": false } }]
	board.own_rules = """(rule "far" (condition "A.NetName == '%s' && A.Type == 'Track' && B.Type == 'Track'") (constraint clearance (min 1.5mm)))
(rule "wide" (condition "A.NetName == '%s' && A.Type == 'Track'") (constraint track_width (min 0.7mm)))
(rule "front" (layer "B.Cu") (condition "A.NetName == '%s'") (constraint disallow track))
(rule "quiet" (condition "A.Type == 'Via' && A.intersectsArea('Quiet')") (constraint disallow via))
(rule "holes" (condition "A.Type == 'Via'") (constraint hole_size (min 0.5mm)) (constraint annular_width (min 0.25mm)))
(rule "rim" (condition "A.Type == 'Track'") (constraint edge_clearance (min 2mm)))
""" % [one, two, two]
	area.commit()
	check("the tracks from before break them", wrong.call().size() > 0)
	editor.clear_tracks()
	await route.call()
	shot("own_rules")
	check("auto route keeps to all of them %s %s" % [wrong.call().slice(0, 4), board.ratsnest.map(func(n): return n[2])], wrong.call().is_empty() and board.tight.is_empty() and board.ratsnest.is_empty())
	check("the wide net is wide, and in front", board.items.filter(func(i): return i.kind == "track" and board.file_name(i.net) == two).all(func(i): return i.shape.r >= 0.349 and i.layers == PcbBoard.FRONT))
	board.own_rules = "(rule \"fine\" (condition \"A.insideArea('Quiet') && B.insideArea('Quiet')\") (constraint clearance (min 0.12mm)))"
	area.commit()
	editor.clear_tracks()
	await route.call()
	check("an area can ask for less than the board %s" % [wrong.call().slice(0, 3)], board.items.any(func(i): return i.kind == "track") and wrong.call().is_empty() and board.ratsnest.is_empty())
	board.own_rules = """(rule "text" (condition "'x' || A.NetName && !'y'") (constraint clearance (min 1e999mm)))"""
	board.check()
	var strange: Dictionary = board._own.limit("clearance", board, board.items[0], board.items[1])
	check("a condition that is only a text fits nothing, and no number is endless %s" % [board._own.rules], strange.is_empty() and board._own.rules[0].limits.clearance.min <= 1000)
	board.own_rules = "(rule \"deep\" (condition \"%sA.Type == 'Track'\") (constraint clearance (min 1mm)))" % "(".repeat(9000)
	check("thousands of brackets are refused and end nothing", board._own.rules.is_empty() and board._own.problems.size() == 1 and Sexpr.parse("(".repeat(200000) + ")".repeat(200000)).is_empty())
	board.own_rules = "(rule \"never\" (condition \"A.NetName == '%s'\") (constraint disallow track))" % one
	area.commit()
	editor.clear_tracks()
	await route.call()
	check("a net without a way stays open, and the rule is named: " + editor._blame(), board.ratsnest.size() > 0 and board.ratsnest.all(func(n): return board.file_name(n[2]) == one) and "never" in editor._blame() and wrong.call().is_empty())
	# A net class with a larger distance, without any rule.
	board.own_rules = ""
	area.commit()
	board.net_rules[names[0]] = { "name": "Mains", "clearance": 0.6 }
	editor.clear_tracks()
	board.net_rules[names[0]] = { "name": "Mains", "clearance": 0.6 }
	var got_class := AutoRouter.work(AutoRouter.describe(board, 20), AutoRouter.program(), ProjectSettings.globalize_path("user://class"), func(_a, _b): pass)
	board.tracks = got_class.tracks
	board.update()
	board.net_rules[names[0]] = { "name": "Mains", "clearance": 0.6 }
	check("a net class keeps its distance %s" % [wrong.call().slice(0, 3)], board.clearance_of(names[0]) == 0.6 and got_class.tracks.size() > 0 and wrong.call().all(func(t): return "clearance" not in t.to_lower() and "apart" not in t and "close" not in t))
	# By hand past a track that wants room.
	board.own_rules = "(rule \"far\" (condition \"A.NetName == 'one' && A.Type == 'Track'\") (constraint clearance (min 1.5mm)))"
	board.zones = []
	board.vias = []
	board.tracks = [{ "layer": 1, "width": 0.3, "a": [95, 80], "b": [105, 80], "net": "one" }, { "layer": 1, "width": 0.3, "a": [85, 81], "b": [86, 81], "net": "two" }]
	board.rules.way = "walk"
	area.commit()
	var router := TrackRouter.new()
	router.net = "two"
	var begun := router.start(board, "route", Vector2(86, 81), PcbBoard.FRONT)
	var got := router.ask_at("move", Vector2(115, 81))
	var near := INF
	for t in got.tracks:
		var ends := Geometry2D.get_closest_points_between_segments(PcbBoard.vec(t.a), PcbBoard.vec(t.b), Vector2(95, 80), Vector2(105, 80))
		near = minf(near, ends[0].distance_to(ends[1]))
	check("a track drawn by hand goes around it: %.2f mm %s" % [near, begun.problem], got.tracks.size() > 1 and near >= 1.79 and near < 2.5)

func constraints() -> void:
	main.pcb_tab()
	var pcb: PcbEditor = main.get_node("%Pcb")
	var area := pcb.canvas
	var board := PcbBoard.new()
	board.outline = PcbBoard.corners(Rect2(0, 0, 100, 100))
	area.show_board(board)
	var line := func(a: Array, b: Array) -> Dictionary: return { "layer": "F.SilkS", "shape": "line", "width": 0.2, "p": [a, b] }
	board.drawings = [line.call([10.0, 10.0], [40.0, 13.0]), line.call([41.0, 12.0], [44.0, 40.0]), { "layer": "F.SilkS", "shape": "circle", "width": 0.2, "p": [[60.0, 60.0], [70.0, 60.0]], "fill": false }, line.call([20.0, 80.0], [80.0, 75.0])]
	area.commit()
	var put := func(which: Array, type: String) -> void:
		area.selection = which.map(func(i): return ["drawing", i])
		area.constrain(Constraints.TYPES.find_custom(func(t): return t[0] == type))
	var d := func(i: int) -> Dictionary: return board.drawings[i]
	put.call([0], "horizontal")
	check("a line gets level", d.call(0).p[0][1] == d.call(0).p[1][1])
	put.call([0, 1], "coincident")
	check("ends are joined", d.call(0).p[1] == d.call(1).p[0])
	put.call([0, 1], "perpendicular")
	put.call([3, 2], "tangent")
	check("a line touches a circle", absf(absf(Constraints._way(d.call(3)).normalized().cross(PcbBoard.vec(d.call(2).p[0]) - PcbBoard.vec(d.call(3).p[0]))) - Constraints._radius(d.call(2))) < 0.001)
	put.call([0, 1], "equal")
	check("both lines are as long", absf(Constraints._size(d.call(0)) - Constraints._size(d.call(1))) < 0.001 and absf(Constraints._way(d.call(1)).x) < 0.001)
	var end: Array = [55.0, 20.0]
	d.call(0).p[1] = end.duplicate()
	area.selection = [["drawing", 0]]
	area.commit()
	check("all of it holds when an end is moved", Constraints.solve(board) and d.call(1).p[0] == d.call(0).p[1] and absf(Constraints._way(d.call(0)).y) < 0.001 and PcbBoard.vec(d.call(0).p[1]).distance_to(PcbBoard.vec(end)) < 6)
	var many: int = board.constraints.size()
	put.call([0], "vertical")
	check("what cannot be is refused", board.constraints.size() == many and absf(Constraints._way(d.call(0)).y) < 0.001)
	board.drawings.append(DrawTool.make("point", [Vector2(5, 5)], { "layer": "F.SilkS", "width": 0.1, "fill": false, "size": 1.0 }))
	put.call([4, 0], "midpoint")
	check("a point sits halfway along a line", PcbBoard.vec(d.call(4).p[0]).distance_to((PcbBoard.vec(d.call(0).p[0]) + PcbBoard.vec(d.call(0).p[1])) / 2) < 0.001)
	board.drawings.append(Barcode.make("F.SilkS", Vector2(75, 25), "EECaS"))
	area.selection = [["drawing", 5]]
	area.commit()
	area.zoom_to_fit()
	await wait(0.2)
	shot("73_constraints")
	var again := KicadBoard.read(KicadBoardWriter.text(board)).board
	check("the file keeps them", again.constraints.size() == board.constraints.size() and Constraints.solve(again) and again.drawings.filter(func(o): return o.shape == "point").size() == 1)
	area.selection = [["drawing", 1]]
	area.delete_selected()
	check("they go with their drawing", board.constraints.size() == 3)
	area.undo()
	check("and come back with it", board.constraints.size() == many + 1)

func footprints() -> void:
	main._show_project("res://circuits/demo.tscn")
	main.pcb_tab()
	var pcb: PcbEditor = main.get_node("%Pcb")
	var board := pcb.canvas.board
	var dialog: FootprintEditor = main.get_node("%FootprintEditor")
	main.new_footprint()
	await wait(0.2)
	var editor: PcbEditor = dialog.page.get_node("%Editor")
	var area: PcbCanvas = editor.canvas
	check("a new footprint has its two texts and tools for pads", area.board.drawings.size() == 2 and editor.get_node("%Pad").visible and not editor.get_node("%Track").visible)
	var click := func(at: Vector2) -> void:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = true
		area._cursor = at
		event.position = area._origin + at * area._zoom
		area._pressed(event)
		area._released()
	editor._on_ribbon("Pad")
	for x in [-2.54, 0.0, 2.54]: click.call(Vector2(x, 0))
	var pads: Array = area.board.pads
	check("pads are placed and counted", pads.map(func(p): return p.number) == ["1", "2", "3"])
	area.cancel()
	area.tool = PcbCanvas.Tool.SELECT
	click.call(Vector2(0, 0))
	check("a pad can be clicked", area.selected_pads() == [pads[1]] and editor.get_node("%Drawing").visible)
	var about := PadFields.new(pads[0])
	about.set("shape", "Rectangle")
	about.set("height", 2.5)
	about.set("hole_length", 1.4)
	PadFields.new(pads[2]).set("kind", "Surface on the back")
	# A pad of an own shape, back into drawings, and an area without tracks.
	for box in [Rect2(5, 0, 2, 1), Rect2(6, 0, 1, 3)]: area.board.drawings.append({ "layer": "F.Cu", "shape": "rect", "width": 0.0, "fill": true, "p": [PcbBoard.arr(box.position), PcbBoard.arr(box.end)] })
	area.board.update()
	area.selection = [["drawing", 2], ["drawing", 3]]
	editor._on_chosen("Pad", 1)
	var own: Dictionary = pads[-1]
	check("two drawings become one pad", pads.size() == 4 and area.board.drawings.size() == 2 and own.shape == "custom" and own.number == "4" and absf(PcbBoard.area_of(PcbBoard.points(own.area)) - 4.0) < 0.01)
	check("its middle is on its copper", Geometry2D.is_point_in_polygon(Vector2.ZERO, PcbBoard.points(own.area)))
	editor._on_ribbon("Area")
	for at in [Vector2(-5, 4), Vector2(5, 4), Vector2(5, 8), Vector2(-5, 8)]: click.call(at)
	area._click_area(true)
	area.tool = PcbCanvas.Tool.SELECT
	click.call(Vector2(0, 4))
	check("a footprint can have a keep-out area", area.board.zones.size() == 1 and area.selection == [["zone", 0]] and editor.get_node("%Zone").is_visible_in_tree())
	area.commit()
	check("its fields change it", pads[0].size == [1.7, 2.5] and pads[0].slot == [1.0, 1.4] and pads[2].drill == 0.0 and pads[2].back)
	await wait(0.2)
	shot("70_footprint_editor")
	dialog._on_save()
	check("it needs a name", dialog.visible and dialog.page.get_node("%Problem").text != "")
	dialog.page.get_node("%FootprintName").text = "Mine_3"
	dialog._on_save()
	check("it is saved", not dialog.visible and FileAccess.file_exists(Footprints.folder().path_join("Mine_3.kicad_mod")))
	var made := Footprints.make("Mine_3")
	check("with the area and the shape", made.keeps.size() == 1 and made.keeps[0].keepout.tracks and made.keeps[0].layer == PcbLayers.EVERY and absf(PcbBoard.area_of(PcbBoard.points(made.pads[3].area)) - 4.0) < 0.05)
	check("and read again", made.get("pads", []).size() == 4 and made.pads[0].slot == [1.0, 1.4] and made.pads[2].get("back", false))
	check("parts with three pins can have it", "Mine_3" in Footprints.choices("x", 4))

	# One that a part has, changed for that part.
	var ref: String = board.refs().filter(func(r): return r.begins_with("R"))[0]
	var was: String = board.parts[ref].footprint
	board.set_footprint(ref, "Mine_3")
	board.parts[ref].back = true
	board.update()
	var keep: Array = board.keepouts()
	check("its area counts on the board, where the part is", keep.size() == 1 and PcbBoard.points(keep[0].pts)[0].distance_to(board.place(ref) * Vector2(-5, 4)) < 0.01)
	var text := KicadBoardWriter.text(board)
	var there: PcbBoard = KicadBoard.read(text).board
	there.circuit = board.circuit
	check("KiCad gets it, at the same place", there.keepouts().size() == 1 and PcbBoard.points(there.keepouts()[0].pts)[0].distance_to(PcbBoard.vec(keep[0].pts[0])) < 0.01)
	board.parts[ref].back = false
	board.set_footprint(ref, was)
	board.update()
	pcb.canvas.select_parts([ref])
	pcb._on_edit_footprint()
	await wait(0.2)
	check("the footprint of a part opens", area.board.pads.size() == 2)
	area.board.pads[0].size = [2.2, 2.2]
	dialog.page.get_node("%FootprintName").text = "R_Big"
	dialog._on_save()
	check("the part gets the new one", board.parts[ref].footprint == "R_Big" and board.footprint(ref).pads[0].size[0] == 2.2)

	# Nets, and what the schematic changes.
	main.pcb_tab()
	var tabs: TabContainer = pcb.get_node("Panel/Tabs")
	tabs.current_tab = 2
	await wait(0.1)
	var rows: Array = pcb.get_node("%Nets").get_root().get_children()
	var net := rows[0].get_text(0) as String
	check("all nets are listed", rows.size() > 2 and rows.all(func(r): return r.get_text(1).to_int() > 0))
	rows[0].select(0)
	check("a click lights one up", pcb.canvas.lit == net)
	shot("71_nets")
	tabs.current_tab = 0
	check("nothing was changed yet", board.changes.is_empty())
	var part: PartNode = CircuitSync.real_parts(main.schematic.sheet).values().filter(func(p): return p.package_ref() == ref)[0]
	part.ohms = "47k"
	pcb.follow(main.schematic.sheet)
	check("the changes of the schematic are listed", board.changes == [[ref, "%s: value is now %s" % [ref, part.value_text()]]] and pcb.get_node("%Changes").visible)
	await wait(0.1)
	shot("72_changes")
	pcb._on_changes_seen()
	for made_here in ["Mine_3", "R_Big"]: DirAccess.remove_absolute(Footprints.folder().path_join(made_here + ".kicad_mod"))
	check("until they were seen", not pcb.get_node("%Changes").visible)
	main._show_project("res://circuits/demo.tscn")

## Several boards on one panel: slots, tabs that break off, and the files of all copies.
func panels() -> void:
	var board := KicadBoard.read(FileAccess.get_file_as_string("res://tests/kicad/amplifier.kicad_pcb")).board as PcbBoard
	board.follow(ProjectFile.empty_sheet(true))
	main.pcb_tab()
	var editor: PcbEditor = main.get_node("%Pcb")
	editor.canvas.show_board(board)
	var one := PcbBoard.box({ "pts": board.outline, "r": 0.0 }).size
	var round_one := PcbBoard.new()
	round_one.outline = PackedVector2Array(range(48).map(func(k): return Vector2(50, 50) + Vector2.from_angle(TAU * k / 48) * 15))
	for b in [board, round_one]:
		var panel := BoardPanel.of(b, { "columns": 3, "rows": 2, "tabs": 2 })
		var own := PcbBoard.box({ "pts": b.outline, "r": 0.0 }).size
		check("a panel of six %s" % panel.size, panel.problem == "" and panel.shifts.size() == 6 and panel.marks.size() == 3 and panel.size.is_equal_approx(own * Vector2(3, 2) + Vector2(3 + 1, 2 + 1) * 2 + Vector2.ONE * 16))
		# What is left after milling is in one piece, and no copy lost anything of itself.
		var lost: float = panel.shifts.reduce(func(sum, s): return sum + panel.slots.reduce(func(m, slot): return m + Geometry2D.intersect_polygons(Transform2D(0, s) * b.outline, slot).reduce(func(a, p): return a + PcbBoard.area_of(p), 0.0), 0.0), 0.0)
		check("the slots leave the boards whole: %.4f mm²" % lost, lost < 0.05 and panel.slots.size() >= 6)
		check("tabs hold each copy on all sides, with holes", panel.holes.size() == 6 * 8 * 7 and panel.holes.all(func(h): return panel.shifts.any(func(s): return PackedVector2Array(b.outline).size() and range(b.outline.size()).any(func(k): return Geometry2D.get_closest_point_to_segment(h - s, b.outline[k], b.outline[(k + 1) % b.outline.size()]).distance_to(h - s) < 0.15))))
		var held := true
		for s in panel.shifts: for side in [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT]:
			var box := PcbBoard.box({ "pts": b.outline, "r": 0.0 })
			var at: Vector2 = s + box.get_center() + side * box.size / 2 + side * 1.0 + side.orthogonal() * box.size * 0.25
			held = held and not panel.slots.any(func(slot): return Geometry2D.is_point_in_polygon(at, slot))
		check("the tabs reach over the slots", held)
	var all := Gerber.files(board, "p", BoardPanel.of(board, { "columns": 3, "rows": 2, "tabs": 1 }))
	var alone := Gerber.files(board, "p")
	check("no net list, which knows one board only", not all.has("p.d356") and alone.has("p.d356"))
	check("each layer has all copies", all["p-F_Cu.gtl"].count("D03*") == 6 * alone["p-F_Cu.gtl"].count("D03*") + 3 and "TO.N" not in all["p-F_Cu.gtl"])
	var rows := func(text: String) -> Array: return Array(text.strip_edges().split("\n")).slice(1)
	var places: Array = rows.call(all["p-positions.csv"])
	check("each part has a place and a name of its own", places.size() == 6 * board.refs().size() and places.all(func(p): return p.get_slice(",", 0) in all["p-bom.csv"]) and not places.any(func(p): return places.count(p) > 1))
	check("the holes to break it are not plated", "NonPlated" in all["p-NPTH.drl"] and "C0.500" in all["p-NPTH.drl"])
	for file in ["p-F_Cu.gtl", "p-Edge_Cuts.gm1"]: check(file + " can be read again", GerberFile.may_be(all[file]))
	var dialog = editor.get_node("%FactoryDialog")
	editor.export_files()
	dialog.choose({ "format": dialog.PANEL, "panel": { "columns": 3, "rows": 2, "gap": 2, "frame": 8, "tabs": 2, "marks": true } })
	await wait(0.2)
	shot("80_panel")
	if shots: dialog.get_texture().get_image().save_png(shots.path_join("80_panel_dialog.png"))
	check("the window shows its size: " + dialog.get_node("%PanelSize").text, "6 boards" in dialog.get_node("%PanelSize").text and dialog.chosen().panel.columns == 3 and one.x > 0)
	check("and makes the files", dialog.make(dialog.PANEL, "p.zip")["p.zip"].size() > 1000)
	dialog.hide()

func factory_files() -> void:
	var board := KicadBoard.read(FileAccess.get_file_as_string("res://tests/kicad/amplifier.kicad_pcb")).board
	board.follow(ProjectFile.empty_sheet(true))
	main.pcb_tab()
	var editor: PcbEditor = main.get_node("%Pcb")
	editor.canvas.show_board(board)
	var dialog = editor.get_node("%FactoryDialog")
	editor.export_files("pdf")
	await wait(0.1)
	shot("80_factory_files")
	check("the window starts with the layers of the front", dialog._layers() == ["F.Cu", "F.SilkS", "Edge.Cuts"] and dialog.get_node("%ForLayers").visible)
	# Outputs with saved settings, and all of them in one go.
	var folder := ProjectSettings.globalize_path("user://")
	var kept_before: Array = dialog.kept()
	Settings.set_value("outputs/kept", [])
	dialog.choose({ "format": "SVG", "layers": ["B.Cu", "Edge.Cuts"], "black": true, "mirrored": true, "apart": false })
	dialog.get_node("%KeptName").text = "Back"
	dialog._on_keep()
	dialog.choose({ "format": "IGES" })
	dialog._on_keep()
	dialog.choose({ "format": "Parts list" })
	dialog._on_keep()
	shot("80_saved_outputs")
	check("settings are kept under a name %s" % [dialog.kept()], dialog.kept().map(func(o): return o.name) == ["Back", "IGES", "Parts list"])
	dialog._on_kept(0)
	check("a click brings them back", dialog._layers() == ["B.Cu", "Edge.Cuts"] and dialog.get_node("%Mirrored").button_pressed)
	dialog.make_all(folder)
	var all_files := ["Back.svg", "IGES.igs", "Parts list.csv"].map(func(n): return folder.path_join("%s-%s" % [dialog._title, n]))
	check("all of them are made at once", all_files.all(func(n): return FileAccess.file_exists(n)) and not dialog.visible)
	for n in all_files: DirAccess.remove_absolute(n)
	dialog.get_node("%Kept").select(1)
	dialog._on_remove()
	check("one can be taken out", dialog.kept().size() == 2)
	Settings.set_value("outputs/kept", kept_before)
	dialog._show_kept()
	var made := {}
	for f in dialog.FORMATS: made[f[0]] = dialog.make(f[0], folder.path_join("amp." + f[1])).values()[0]
	# The page with the parts list: a value cannot end its script.
	var some: String = board.refs()[0]
	var value_before: String = board.circuit[some].value
	board.circuit[some].value = "</script><b>\"10k\" Ω"
	var page := PartsPage.text(board, "amp")
	var inside: Variant = JSON.parse_string(page.get_slice("type=\"application/json\">", 1).get_slice("</script>", 0))
	if shots: FileAccess.open(shots.path_join("parts.html"), FileAccess.WRITE).store_string(page)
	check("the parts page has all parts and their places", inside is Dictionary and inside.rows.reduce(func(sum, r): return sum + r.refs.size(), 0) == board.refs().size() and inside.parts.size() == board.refs().size() and inside.rows.any(func(r): return r.value == board.circuit[some].value) and page.count("</script>") == 2)
	board.circuit[some].value = value_before
	check("every format is written", made.values().all(func(b): return b.size() > 60))

	var pads := board.items.filter(func(i): return i.kind == "pad")
	var holes := board.items.filter(func(i): return i.drill > 0)
	var tracks := board.items.filter(func(i): return i.kind == "track")
	var netlist: String = made["Netlist for the board test"].get_string_from_ascii()
	var rows := Array(netlist.split("\n", false))
	check("the test netlist has every pad in lines of 80 letters", rows.all(func(r): return r.length() == 80) and rows.filter(func(r): return r.left(3) in ["317", "327", "367"]).size() == board.items.size() - tracks.size())
	var xml: String = made["IPC-2581"].get_string_from_utf8()
	var parser := XMLParser.new()
	parser.open_buffer(made["IPC-2581"])
	while parser.read() == OK: pass
	check("IPC-2581 has every hole, part and net", xml.count("<Hole name") + xml.count("<SlotCavity name") == holes.size() and xml.count("<Component ") == board.refs().size() and xml.ends_with("</IPC-2581>\n"))
	var job := OdbFile.files(board, "amp")
	var copper: String = job["amp/steps/pcb/layers/f_cu/features"]
	check("ODB++ counts its features", "F %d\n" % (copper.count("\nP ") + copper.count("\nL ") + copper.count("\nS P")) in copper and "NAME=F_CU" in job["amp/matrix/matrix"] and job["amp/steps/pcb/eda/data"].count("PKG ") > 0)
	var dxf: String = made["DXF"].get_string_from_utf8()
	check("DXF has every hole", dxf.count("CIRCLE\n8\nHOLES") + dxf.count("POLYLINE\n8\nHOLES") == holes.size() and dxf.ends_with("EOF\n"))
	check("PDF and SVG", made["PDF"].slice(0, 5).get_string_from_ascii() == "%PDF-" and made["SVG"].get_string_from_utf8().count("<path") > pads.size())

	# Holes of vias between inner layers get a file of their own, long holes are milled.
	var two := PcbBoard.new()
	two.outline = PcbBoard.corners(Rect2(0, 0, 20, 20))
	two.rules.sides = PcbLayers.with(4)
	two.vias = [{ "at": [5, 5], "size": 0.6, "drill": 0.3 }, { "at": [9, 5], "size": 0.6, "drill": 0.3, "layers": PcbLayers.between(1, 4, PcbLayers.with(4)) }]
	two.tracks = [{ "layer": 1, "width": 0.25, "a": [5, 5], "b": [9, 5], "locked": true }, { "layer": 2, "width": 0.25, "a": [5, 5], "b": [5, 9] }]
	two.update()
	var drills := Gerber._drills(two)
	check("drill files for each pair of layers", drills.keys() == ["PTH", "L1-L2"] and "Blind" in drills["L1-L2"] and drills["PTH"].count("\nX") == 1)

	# A router's answer.
	var dsn := SpecctraFile.text(two, "two")
	check("the router gets the board", dsn.begins_with("(pcb \"two.dsn\"") and dsn.count("(wire") == 2 and "(type protect)" in dsn and "Via[0-1]_600:300_um" in dsn)
	var session := "(session two (routes (resolution um 10) (parser (string_quote \")) (network_out (net \"A\" (wire (path F.Cu 2500 50000 -50000 90000 -50000 90000 -90000)) (via \"Via[0-3]_600:300_um\" 90000 -90000)))))"
	check("its tracks are taken", SpecctraFile.read(two, session) == "" and two.tracks.size() == 2 and two.tracks[1].b == [9.0, 9.0] and two.vias == [{ "at": [9.0, 9.0], "size": 0.6, "drill": 0.3 }])
	check("other files are refused", SpecctraFile.read(two, "(pcb x)") != "")
	main._show_project("res://circuits/demo.tscn")

func board_3d() -> void:
	main.board_in_3d()
	await wait(0.3)
	var view: BoardView = main.view
	check("the 3D tab shows the board of the circuit", view.visible and not main.pcb.visible and view._parts.size() == main.pcb.canvas.board.refs().size())
	for i in 200: if view.models.busy(): await wait(0.05)
	await wait(0.1)
	shot("80_demo_3d")
	check("the parts of EECaS have models of their own", view._parts.values().all(func(p): return p.get_children().all(func(m): return not m.has_meta("simple"))))
	var without := Array(Footprints.standard()).filter(func(t): return PartModels.made_here(Footprints.make(t)).all(func(m): return view.models.find(m.path) == ""))
	check("only sizes that nobody makes have none %s" % [without], without == ["DIP-26", "DIP-30", "DIP-34", "DIP-36", "DIP-38", "SOIC-6", "SOIC-10", "SOIC-12", "SOIC-22", "SOIC-26"])
	var nano: Dictionary = PartModels.made_here(Footprints.make(Footprints.NANO))[0]
	check("a model stands on pad 1", Vector2(nano.offset[0], nano.offset[1]).is_equal_approx(Vector2(-7.62, 17.78)) and PartModels.read(PartModels.convert_file(view.models.find(nano.path))).get_aabb().size.y > 40)
	view.select_parts(["U1"])
	main.pcb_tab()
	await wait(0.1)
	check("a part chosen in 3D is chosen on the board", main.pcb.selected_parts() == ["U1"])
	main.board_in_3d()
	await wait(0.1)

	var board := KicadBoard.read(FileAccess.get_file_as_string("res://tests/kicad/amplifier.kicad_pcb")).board
	board.follow(ProjectFile.empty_sheet(true))
	view.show_board(board)
	view.zoom_to_fit()
	await wait(0.2)
	shot("81_board_3d")
	check("every part has a body, but the holes have none", board.refs().filter(func(r): return view._parts[r].get_child_count() == 0) == ["P5", "P6", "P7", "P8"])
	for name in BoardView.VIEWS: view.look_from(name)
	view.look_from("Top")
	await wait(0.1)
	var seen: Vector3 = view.get_node("%Camera").basis.z
	check("from the top", seen.is_equal_approx(Vector3.UP) and view.get_node("%Camera").basis.y.is_equal_approx(Vector3.FORWARD))
	var at: Vector2 = view.get_node("%Camera").unproject_position(view._parts["U1"].global_position)
	view._pick(at)
	check("a click takes the part", view.selected_parts() == ["U1"])
	view._on_ribbon("Flip")
	check("the other side", view.pitch == -90)
	view._hidden["Solder mask"] = true
	view._show_kinds()
	check("the mask can be hidden", not view.get_node("%Things/F_Mask").visible and view.get_node("%Things/F_Cu").visible)
	view._hidden.erase("Solder mask")
	view._on_chosen("Grid", 4)
	check("the grid", view.get_node("%Things").has_node("Grid"))
	view._on_chosen("Grid", 0)
	view.look_from("From a corner")
	var photo := await view.picture()
	check("a picture finer than the screen", photo.get_width() == BoardView.PICTURE_WIDTH and photo.get_pixelv(photo.get_size() / 2) != photo.get_pixel(2, 2))

	# The board as a STEP file is read as a model again, and is put into another board.
	var folder := ProjectSettings.globalize_path("user://")
	var file := folder.path_join("gui_test.step")
	var models := PartModels.new()
	models.folder = folder
	FileAccess.open(file, FileAccess.WRITE).store_buffer(StepFile.bytes(board, "amp", models))
	var box := PartModels.read(PartModels.convert_file(file)).get_aabb()
	var size := PcbBoard.box({ "pts": board.outline, "r": 0.0 }).size
	check("the STEP file has the size of the board", box.size.x >= size.x - 0.01 and box.size.x < size.x + 12 and box.size.y >= size.y - 0.01 and box.size.z > 5)
	var iges := StepFile.iges(board, "amp", models).get_string_from_ascii()
	check("the IGES file has a line for each entry that it names", iges.count("\n") > 1000 and Array(iges.split("\n", false)).all(func(l): return l.length() == 80) and iges.split("\n", false)[-1].begins_with("S      1G"))
	if OS.has_environment("KEEP_3D"): for pair in [["amp.step", StepFile.bytes(board, "amp", models).get_string_from_ascii()], ["amp.igs", iges]]: FileAccess.open(OS.get_environment("KEEP_3D").path_join(pair[0]), FileAccess.WRITE).store_string(pair[1])
	board.parts["U1"].models = [{ "path": "${KIPRJMOD}/gui_test.wrl", "offset": [0.0, 0.0, 10.0], "scale": [1.0, 1.0, 1.0], "turn": [0.0, 0.0, 90.0], "hide": false }]
	var joined := StepFile.bytes(board, "amp", models)
	check("a part with a model brings its STEP file", joined.size() > 1.7 * FileAccess.get_file_as_bytes(file).size() and "'U1'" in joined.get_string_from_ascii())
	FileAccess.open(folder.path_join("gui_test.wrl"), FileAccess.WRITE).store_string("#VRML V2.0 utf8\nTransform { children [ DEF A Shape { appearance Appearance { material Material { diffuseColor 1 0 0 } } geometry IndexedFaceSet { coord Coordinate { point [0 0 0, 1 0 0, 1 1 0, 0 1 0] } coordIndex [0,1,2,3,-1] } } Transform { translation 0 0 2 children USE A } ] }")
	var mesh := PartModels.read(PartModels.convert_file(folder.path_join("gui_test.wrl")))
	check("VRML in tenths of an inch", mesh.get_aabb().size.is_equal_approx(Vector3(2.54, 2.54, 5.08)) and mesh.surface_get_material(0).albedo_color == Color.RED)
	view.folder = folder
	view.show_board(board, true)
	while view.models.busy(): await wait(0.05)
	var part: MeshInstance3D = view._parts["U1"].get_child(0)
	check("the model stands where KiCad puts it", not part.has_meta("simple") and part.transform.origin.is_equal_approx(Vector3(0, 10, 0)) and (part.transform * Vector3(0, 1, 0)).is_equal_approx(Vector3(1, 10, 0)))
	for f in ["gui_test.step", "gui_test.wrl"]: DirAccess.remove_absolute(folder.path_join(f))
	main.playground()

## Calculator, drawing sheets, pictures, Gerber viewer and start page.
func other_tools() -> void:
	main._show_project(main.blank_circuit)
	main.run_command("Calculator")
	await wait(0.1)
	var calc: Calculator = main.get_node("%Calculator")
	check("the calculator opens from the menu", calc.visible)
	var result := func(page: String, values: Dictionary) -> Dictionary:
		calc._given.erase(page)
		calc.show_page(page)
		for key in values:
			if calc._inputs[key] is OptionButton: calc._inputs[key].select(values[key])
			else: calc._inputs[key].text = values[key]
		calc.calculate()
		var out := {}
		for i in calc.get_node("%Result").get_root().get_children(): out[i.get_text(0)] = i.get_text(1)
		for key in calc._inputs: if calc._inputs[key] is LineEdit: out[key] = calc._inputs[key].text.to_float()
		return out
	var near := func(a: float, b: float) -> bool: return absf(a - b) < absf(b) * 0.002
	check("1 A needs 0.3 mm", near.call(result.call("Track width", { "i": "1A" }).w, 0.3004))
	check("the current of 10 mil in 1 oz", near.call(result.call("Track width", { "solve": 1, "w": "10mil", "t": "1oz" }).i, 0.882))
	check("every page works at its start values", calc._pages.keys().all(func(p):
		calc._given.erase(p)
		calc.show_page(p)
		return calc.get_node("%Note").text.begins_with("+") or calc.get_node("%Note").text == "" and calc.get_node("%Result").get_root().get_child_count() > 0))
	check("KiCad's line: 3 mm on 1.6 mm FR4 has 49.7 Ohm", near.call(result.call("Track over a plane", { "w": "3", "h": "1.6" }).z, 49.732))
	var width: float = result.call("Track over a plane", { "solve": 1, "z": "50", "h": "1.6" }).w
	check("and back: 50 Ohm", near.call(result.call("Track over a plane", { "w": str(width), "h": "1.6" }).z, 50.0))
	check("a pair of 90 Ohm", near.call(result.call("Pair over a plane", { "w": str(result.call("Pair over a plane", { "solve": 1, "zd": "90" }).w) }).zd, 90.0))
	check("an attenuator of 6 dB", result.call("Attenuator", {})["R2, between"].begins_with("37.35"))
	check("230 V, basic insulation", result.call("Insulation for mains", {})["Clearance, through air"] == "1.5 mm")
	check("4k7 is 4700", is_equal_approx(Quantity.read("4k7", "Ohm"), 4700) and is_equal_approx(Quantity.read("0,3", "mm"), 0.0003) and is_nan(Quantity.read("abc", "V")))
	calc.show_page("Colour code")
	shot("90_calculator")
	calc._on_close()

	# Frames.
	for name in ["old", "logo"]:
		var design := FrameDesign.open(FileAccess.get_file_as_string("res://tests/kicad/%s.kicad_wks" % name))
		var again := FrameDesign.open(design.to_text())
		check("the drawing sheet %s stays the same" % name, again.to_text() == design.to_text() and design.marks(Vector2(297, 210), {}, true).size() > 20)
	check("letters and numbers go on", FrameDesign.next_label("9", 1) == "10" and FrameDesign.next_label("Z", 1) == "AA" and FrameDesign.next_label("A1:", 2) == "A3:")
	check("old names of values", "${TITLE}" in FrameDesign.open(FileAccess.get_file_as_string("res://tests/kicad/old.kicad_wks")).to_text())
	main.run_command("Drawing Sheet Editor")
	await wait(0.1)
	var editor: FrameEditor = main.get_node("%FrameEditor")
	var before := editor.canvas.design.items().size()
	editor.canvas.add([&"tbtext", "Made by ${COMPANY}", [&"name", ""], [&"pos", 0, 0]], Vector2(250, 30))
	check("a new text holds to the nearest corner", FrameDesign.corner(editor.canvas.item, "pos") == "rtcorner" and FrameDesign.place(editor.canvas.item, "pos", editor.canvas.design.inside(editor.canvas.paper)).is_equal_approx(Vector2(250, 30)))
	editor.canvas.nudge(Vector2(1, 0))
	editor._step(-2)
	check("undo", editor.canvas.design.items().size() == before)
	editor._step(2)
	check("redo", editor.canvas.design.items().size() == before + 1)
	shot("91_frame_editor")
	editor._on_accept()
	await wait(0.2)
	check("the sheets have the frame", main.schematic.get_node("%DrawingSheet").designs[0].any(func(m): return m.get("text", "").begins_with("Made by")))
	var folder := ProjectSettings.globalize_path("user://frame_test")
	DirAccess.make_dir_recursive_absolute(folder)
	main._save_to(folder + "/frame.kicad_sch")
	main._show_project(folder + "/frame.kicad_sch")
	check("KiCad's files keep it", "Made by" in main.schematic.sheet.frame and FileAccess.file_exists(folder + "/frame.kicad_wks"))
	check("the start page knows the project", StartPage.recent()[0] == folder + "/frame.kicad_sch")
	main.start_page()
	await wait(0.1)
	shot("92_start")
	check("the start page lists it", main.get_node("%StartPage/%Projects").item_count > 0)
	main.get_node("%StartPage").hide()

	# A ring with a dot in it, as a picture.
	var image := Image.create(200, 200, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	for y in 200: for x in 200:
		var r := Vector2(x - 99.5, y - 99.5).length()
		if r < 20 or r > 50 and r < 80: image.set_pixel(x, y, Color.BLACK)
	var areas := PictureTrace.areas(image, 0.5, false, 20)
	var size := 0.0
	for a in areas: size += absf(PictureTrace._area(a))
	check("a ring and a dot have the right size", areas.size() == 2 and near.call(size, PI * (64 - 25 + 4)) or absf(size - PI * 43) < 1.5)
	var foot := KicadBoard.footprint(PictureTrace.footprint("Ring", areas, "F.SilkS"))
	check("as a footprint", foot.art.size() == 2 and foot.pads.is_empty())
	var path := folder + "/ring.kicad_sym"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(PictureTrace.symbol("Ring", areas))
	file.close()
	check("as a symbol", SymbolLibrary.open(path).problem == "" and SymbolLibrary.open(path).entries.size() == 1)
	main._on_art_made(areas, "F.SilkS")
	await wait(0.2)
	check("on the board", main.pcb.canvas.selected_drawings().size() == 2)
	shot("93_picture")

	# The files of a board in the viewer.
	main._show_project(main.start_circuit)
	main.run_command("Gerber Viewer")
	var viewer: GerberViewer = main.get_node("%GerberViewer")
	await wait(0.1)
	viewer._show_own()
	await wait(0.2)
	check("the viewer shows this board", viewer.canvas.layers.size() >= 8)
	var copper: Array = viewer.canvas.layers.filter(func(l): return l.file.function().begins_with("Copper"))
	check("copper with nets", copper.size() == 2 and copper[0].file.objects.any(func(o): return o.about.get("N", "") != ""))
	shot("94_gerber")
	viewer.hide()

## Generators, a counter, and the logic analyser on the buses of a Pico: I2C to a memory, SPI to a CAN controller, serial data, and CAN to another one.
## An HC-05 that talks to the phone window, and a card on an RC522, both read by a sketch.
func wireless() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 5: canvas.zoom_out()
	for pair in [["GND7", "GND"], ["3V3", "+3V3"], ["VBUS", "+5V"], ["GP0", "TX"], ["GP1", "RX"], ["GP18", "SCK"], ["GP19", "MOSI"], ["GP16", "MISO"], ["GP17", "CS"]]: label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	var blue := chip("HC-05", Vector2(600, -400), "GND +5V GND RX TX -")
	var reader := chip("RC522", Vector2(600, 0), "CS SCK MOSI MISO - GND +3V3 +3V3")
	canvas.commit()
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc() == "": return print("skip  no compiler, wireless not tested")
	write_code("arduino", """#include <SPI.h>
uint8_t reg(uint8_t first, uint8_t second) {
  digitalWrite(17, LOW);
  SPI.transfer(first);
  uint8_t got = SPI.transfer(second);
  digitalWrite(17, HIGH);
  return got;
}
void put(uint8_t at, uint8_t v) { reg(at << 1, v); }
uint8_t get(uint8_t at) { return reg(0x80 | at << 1, 0); }
int ask(std::initializer_list<uint8_t> bytes, int bits) {
  put(1, 0); put(4, 0x7F); put(10, 0x80);
  for (uint8_t b : bytes) put(9, b);
  put(1, 12); put(13, 0x80 | bits);
  delay(3);
  return get(4) & 0x20 ? get(10) : 0;
}
bool there = false;
void setup() {
  Serial.begin(9600);
  Serial1.begin(9600);
  pinMode(17, OUTPUT);
  digitalWrite(17, HIGH);
  SPI.begin();
  put(0x14, 0x83);
}
void loop() {
  while (Serial1.available()) {
    char c = toupper(Serial1.read());
    Serial1.write(c);
    Serial.write(c);
  }
  bool now = ask({ 0x52 }, 7) == 2;
  if (now && !there && ask({ 0x93, 0x20 }, 0) == 5) {
    Serial1.print("card ");
    for (int i = 0; i < 4; i++) Serial1.print(get(9), HEX);
    Serial1.println();
  }
  if (!now && there) Serial1.println("gone");
  there = now;
  if (now) ask({ 0x26 }, 7);      // sends it to sleep again
  delay(20);
}
""")
	main.build_and_run()
	for i in 1200: if code._busy: await wait(0.05)
	main.run_command("Phone")
	await wait(0.5)
	var phone: PhoneWindow = main.get_node("%Phone")
	var chat: TextEdit = phone.get_node("%Chat")
	check("the phone opens from the menu and is connected: " + phone.get_node("%State").text, phone.visible and phone.get_node("%State").text == "Connected")
	phone.get_node("%Text").text = "hello"
	phone._on_send()
	check("the sketch gets the text and answers", await until(func(): return chat.text.contains("> hello\nHELLO\n")))
	reader.on_click()
	reader.refresh()
	canvas.commit()
	check("a card on the reader has its number", await until(func(): return chat.text.contains("card DEADBEEF")))
	shot("81_phone")
	if shots: phone.get_texture().get_image().save_png(shots.path_join("81_phone_window.png"))
	reader.on_click()
	canvas.commit()
	check("and it goes away again: " + chat.text, await until(func(): return chat.text.contains("gone")))
	blue.set("param_talks_to", "module_A")
	canvas.commit()
	await wait(0.3)
	check("a module that talks to others is not on the phone", phone.get_node("%Send").disabled and phone.get_node("%State").text.contains("module A"))
	# This one has no board, so another emulator runs it. It sends back what it gets, and the sketch repeats that in capitals.
	chip("HC-05", Vector2(600, 400), "GND +5V GND LOOP LOOP -").set("param_talks_to", "module_A")
	canvas.commit()
	await wait(0.5)
	check("two modules are connected", blue.volts("STATE") > 2.5)
	reader.on_click()
	canvas.commit()
	check("they talk to each other, also between two emulators", await until(func(): return part("U1").board.console.contains("CARD DEADBEEF")))
	phone.hide()

## Projects from strangers must not bring programs, and damaged files must not stop EECaS.
func strange_files() -> void:
	var good := "[gd_scene format=3]\n[ext_resource type=\"Script\" path=\"res://schematic/pin.gd\" id=\"1\"]\n[node name=\"A [x] type=\\\"GDScript\\\"; Object(\" type=\"Node2D\"]\na = [true, [null], &\"b\"]\nb = Vector2(1, 2)\n"
	check("a plain drawing is let in: " + DrawingGuard.problem(good.to_utf8_buffer()), DrawingGuard.problem(good.to_utf8_buffer()) == "")
	for bad in ["[sub_resource type=\"GDScript\" id=\"1\"]", "[sub_resource type=\"GDScr\\u0069pt\" id=\"1\"]", "[sub_resource type=&\"GDScript\" id=\"1\"]", "[ sub_resource\ntype = \"GDScript\" id=\"1\"]",
			"[sub_resource type=\"Gradient\" type=\"GDScript\" id=\"1\"]", "[ext_resource type=\"Script\" path=\"//host/x.gd\" id=\"2\"]", "[ext_resource type=\"Script\" path=\"user://x.gd\" id=\"2\"]",
			"[ext_resource type=\"PackedScene\" path=\"res://components/../x.tscn\" id=\"2\"]", "[ext_resource type=\"Resource\" path=\"res://components/x.res\" id=\"2\"]", "[node name=\"x\" type=\"HTTPRequest\" parent=\".\"]",
			"[node name=\"x\" parent=\".\" instance_placeholder=\"C:/x.tscn\"]", "[connection signal=\"ready\" from=\".\" to=\".\" method=\"queue_free\"]", "c = Object(GDScript, \"script/source\", \"\")", "c = Resource(\"C:/x.tres\")",
			"\"scr\\u0069pt\" = 1", "scene_file_path = \"//host/x.tscn\"", "c = 1 ; \"\n[sub_resource type=\"GDScript\" id=\"1\"]", "c = \"open", "c = [1]\n[resource]"]:
		check("%s is refused" % bad.c_escape().left(70), DrawingGuard.problem((good + bad + "\n").to_utf8_buffer()) != "")
	check("broken letters are refused", DrawingGuard.problem(good.to_utf8_buffer() + PackedByteArray([0xff, 0x22])) != "" and DrawingGuard.problem(good.to_utf8_buffer() + PackedByteArray([0, 0x22])) != "")
	var packed := OS.get_user_data_dir().path_join("strange.prj")
	var zip := ZIPPacker.new()
	zip.open(packed)
	zip.start_file("x.sch")
	zip.write_file(good.to_utf8_buffer())
	zip.close_file()
	zip.close()
	check("the size of what is in a project is known before", ProjectFile.unpacked_size(packed) == good.length())
	var bytes := FileAccess.get_file_as_bytes(packed)
	bytes.encode_u32(bytes.decode_u32(bytes.size() - 6) + 24, 0xf0000000)
	ProjectFile._write(packed, bytes)
	check("a project that would fill the memory is refused: " + ProjectFile.read(packed).problem, "unpacks" in ProjectFile.read(packed).problem)
	var emu := EmuClient.new()
	check("a line break in a name gives no command", not emu.open_firmware("x.uf2\nRESET") and "line break" in emu.last_error)
	for sheet: Sheet in [canvas.sheet]: for pico in sheet.picos().slice(0, 1):
		pico.firmware = "\\\\host\\x.uf2"
		main._start_pico(pico, "user://")
		check("no program is taken from the network", pico.board.firmware == "")
	var led: PartNode = load("res://components/led.tscn").instantiate()
	led.symbol = "//host/x.tscn"
	led.stands_for = "C:/x.tscn"
	check("a part cannot name a scene from elsewhere", led.symbol == "" and led.stands_for == "")
	led.symbol = "res://schematic/symbols/pico_symbol.tscn"
	check("but one of EECaS", led.symbol != "")
	led.free()
	var plot := { "x": "time", "vectors": { "time": { "real": PackedFloat64Array([0, 1]), "imag": PackedFloat64Array(), "unit": "s" }, "V(a)": { "real": PackedFloat64Array([4, 9]), "imag": PackedFloat64Array(), "unit": "V" } } }
	var got := SpiceResults.points(plot, "2*sqrt(V(a))+1e0*x")
	check("a formula is calculated: %s" % got[1], got[1] == "" and got[0].real == PackedFloat64Array([4, 7]))
	for bad in ["V(a)+str_to_var(\"1\")", "V(a)+len(char(82))", "V(a)*OS.get_ticks_msec()", "V(a)+$x"]: check("%s is no formula" % bad, SpiceResults.points(plot, bad)[0] == null)
	check("Gerber files can only do arithmetic", GerberShape._number("$1x2+1", { 1: 3.0 }) == 7.0 and GerberShape._number("abs(4)", {}) == 0.0)
	if SimulatorWindow.engine():
		var body := ".subckt t a b\nR1 a b 1k\n.ends\n"
		var said := []
		for text in [body, body + ".control\necho hello\n.endc\n"]:
			var file := OS.get_user_data_dir().path_join("strange.cir")
			FileAccess.open(file, FileAccess.WRITE).store_string("title\nV1 a 0 1\nX1 a 0 t\n%s.op\n.end\n" % text)
			OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", file, file + ".bin"], said)
		check("a circuit with commands is not started: " + said[1].strip_edges().left(80), not "not started" in said[0] and "not started" in said[1])
		Settings.set_value("spice/commands", true)
		OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", OS.get_user_data_dir().path_join("strange.cir"), OS.get_user_data_dir().path_join("strange.bin")], said)
		Settings.set_value("spice/commands", false)
		check("unless the user allows them", "hello" in said[2])
	for path in ["res://examples/Programs/Blink and button/blink_and_button.prj"]:
		var p := ProjectFile.open(path)
		check("a genuine project still opens: " + p.problem, p.problem == "" and p.playground != null)
		if p.playground: p.playground.free()
		if p.schematic: p.schematic.free()

## Libraries from .zip files. Works without the internet.
func arduino_libraries() -> void:
	var root := OS.get_user_data_dir().path_join("libraries_test")
	DirAccess.make_dir_recursive_absolute(root)
	var zip := func(files: Dictionary) -> PackedByteArray:
		var at := OS.get_user_data_dir().path_join("made.zip")
		var packer := ZIPPacker.new()
		packer.open(at)
		for f in files:
			packer.start_file(f)
			packer.write_file(files[f].to_utf8_buffer())
			packer.close_file()
		packer.close()
		return FileAccess.get_file_as_bytes(at)
	var got: Dictionary = ArduinoLibraries.unpack(zip.call({ "Blink-main/src/Blink.h": "// 1", "Blink-main/library.properties": "name=Blink" }), root, "Blink")
	check("a library is installed: " + got.msg, got.ok and FileAccess.get_file_as_string(root + "/Blink/src/Blink.h") == "// 1")
	check("it is listed with its header", ArduinoLibraries.list(root).any(func(l): return l.name == "Blink" and l.header == "Blink.h"))
	got = ArduinoLibraries.unpack(zip.call({ "Blink.h": "// 2" }), root, "Blink")
	check("a new version replaces it", got.ok and FileAccess.file_exists(root + "/Blink/Blink.h") and not DirAccess.dir_exists_absolute(root + "/Blink/src"))
	for bad in [{ "A/../../out.h": "" }, { "/out.h": "" }, { "C:/out.h": "" }, { "A/readme.txt": "" }]: check("%s is refused" % [bad.keys()], not ArduinoLibraries.unpack(zip.call(bad), root, "Bad").ok and not DirAccess.dir_exists_absolute(root + "/Bad"))
	check("a file that is no .zip is refused", not ArduinoLibraries.unpack("hello".to_utf8_buffer(), root, "Bad").ok)
	for bad in ["", "..", ".", "a/b", "x';calc;'", "$(calc)", "a b"]: check("the name \"%s\" is refused" % bad, not ArduinoLibraries.is_name(bad) and ArduinoLibraries.remove(root, bad) != "")
	for bad in ["Servo", "http://a.b/c.zip", "a/b;calc", "https://a.b/x y.zip"]: check("\"%s\" is not installed" % bad, not ArduinoLibraries.install(bad, root).ok)
	check("it can be removed", ArduinoLibraries.remove(root, "Blink") == "" and ArduinoLibraries.list(root).is_empty())

func logic_analyser() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 5: canvas.zoom_out()
	for pair in [["GND7", "GND"], ["3V3", "+3V3"], ["VBUS", "+5V"], ["GP4", "SDA"], ["GP5", "SCL"], ["GP0", "TX"], ["GP18", "SCK"], ["GP19", "MOSI"], ["GP16", "MISO"], ["GP17", "CS"]]: label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	chip("24C32", Vector2(500, -500), "GND GND GND GND SDA SCL GND +3V3")
	resistor("+3V3", "SDA", "4k7", Vector2(400, -650))
	resistor("+3V3", "SCL", "4k7", Vector2(500, -650))
	chip("MCP2515", Vector2(500, -200), "CTX CRX - - - - - - GND - - - SCK MOSI MISO CS +3V3 +3V3")
	chip("MCP2551", Vector2(800, -200), "CTX GND +5V CRX - CANL CANH GND")
	resistor("CANH", "CANL", "120", Vector2(900, -400))
	chip("COUNTER", Vector2(800, 100), "PULSE GND GND")
	var source := chip("GENERATOR", Vector2(800, 300), "PULSE GND")
	source.set("param_wave", "square")
	source.set("param_amplitude", "3 V")
	source.set("param_frequency", "12.5 kHz")
	source.refresh()
	canvas.commit()
	var code := main.get_node("%CodePanel")
	if code.builder.find_gcc() == "": return print("skip  no compiler, logic analyser not tested")
	write_code("arduino", """#include <SPI.h>
#include <Wire.h>
void can(std::initializer_list<uint8_t> bytes) {
  digitalWrite(17, LOW);
  for (uint8_t b : bytes) SPI.transfer(b);
  digitalWrite(17, HIGH);
}
void setup() {
  Serial1.begin(19200);
  Wire.begin();
  pinMode(17, OUTPUT);
  digitalWrite(17, HIGH);
  SPI.begin();
  can({ 0xC0 });
  can({ 0x02, 0x28, 0x86, 0xF0, 0x01 });
  can({ 0x02, 0x0F, 0x00 });
}
void loop() {
  Wire.beginTransmission(0x50);
  Wire.write(0x12); Wire.write(0x34); Wire.write(0xAB);
  Wire.endTransmission();
  Serial1.print("Hi!");
  can({ 0x40, 0x24, 0x60, 0, 0, 2, 0xBE, 0xEF });
  can({ 0x81 });
  delay(5);
}
""")
	main.build_and_run()
	for i in 1200: if code._busy: await wait(0.05)
	main.run_command("Logic Analyser")
	await wait(0.2)
	var logic: LogicAnalyser = main.get_node("%LogicAnalyser")
	check("the logic analyser opens from the menu", logic.visible)
	for net in ["SCL", "SDA", "TX", "SCK", "MOSI", "CS", "CTX"]:
		for p in canvas.sheet.pins(): if canvas.sheet.net_title(p.net) == net:
			logic.add(p)
			break
	for kind in LogicDecoder.KINDS: logic.add_decoder(kind)
	logic.get_node("%Trigger").select(2)
	logic.get_node("%Length").text = "30 ms"
	await wait(1.0)
	logic._on_run()
	var view: LogicView = logic.get_node("%View")
	check("it records", await until(func(): return view.lines.size() == 7))
	var text := func(i: int) -> String: return " | ".join(view.decoded[i].items.map(func(it): return it.text)) if view.decoded.size() > i else ""
	check("I2C is read: " + text.call(0).left(120), "Start | Write 0x50 ACK | 0x12 ACK | 0x34 ACK | 0xAB ACK | Stop" in text.call(0))
	check("SPI is read: " + text.call(1).left(120), "Select | 0x40 | 0x24 | 0x60 | 0x00 | 0x00 | 0x02 | 0xBE | 0xEF | Release | Select | 0x81 | Release" in text.call(1))
	check("serial data is read: " + text.call(2).left(120), "0x48 H | 0x69 i | 0x21 !" in text.call(2))
	check("CAN is read, and nobody answers: " + text.call(3).left(120), "ID 0x123 | 2 bytes | 0xBE | 0xEF | CRC | no ACK" in text.call(3) and text.call(3).count("Error") <= 1)
	check("the trigger is time 0", not is_nan(view.hit) and view.hit - view.ends.x < 3100)
	check("the counter counts the generator", await until(func(): return "12.5 kHz" in canvas.sheet.parts().filter(func(p): return p is CustomPart and p.model == "COUNTER")[0].get_node("Value").text))
	view.look_at(view.decoded[0].items[0].from, view.decoded[0].items[4].to)
	await wait(0.2)
	shot("87_logic")
	logic.get_node("%Search").text = "0xAB"
	logic._fill_list()
	check("the list can be searched", logic.get_node("%List").get_root().get_first_child().get_text(2) == "0xAB ACK")
	logic.hide()

## The live circuit on the oscilloscope: a 555 with a capacitor, and a pin of the Pico behind a filter.
func oscilloscope() -> void:
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	for i in 4: canvas.zoom_out()
	for pair in [["GND7", "GND"], ["3V3", "+3V3"]]: label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	chip("TLC555", Vector2(500, -500), "GND T BLINK +3V3 - T DIS +3V3")
	resistor("+3V3", "DIS", "4k7", Vector2(400, -650))
	resistor("DIS", "T", "47k", Vector2(500, -650))
	var c := chip("C", Vector2(600, -650), "T GND")
	c.set("param_capacitance", "15 nF")
	c.refresh()
	canvas.commit()
	main.run_command("Oscilloscope")
	await wait(0.2)
	var scope: Oscilloscope = main.get_node("%Oscilloscope")
	check("the oscilloscope opens from the menu", scope.visible)
	var pin := func(net: String) -> Pin:
		for p in canvas.sheet.pins(): if canvas.sheet.net_title(p.net) == net: return p
		return null
	scope.measure(pin.call("BLINK"))
	scope.measure(pin.call("T"))
	scope.measure(pin.call("+3V3"))
	var view: PlotView = scope.get_node("%Plot")
	check("three voltages are shown", await until(func(): return view.curves.size() == 3 and scope.get_node("%State").text == "Triggered"))
	var out := MeasureTable.measures(view.curves[0]) if view.curves else {}
	var cap := MeasureTable.measures(view.curves[1]) if view.curves.size() > 1 else {}
	check("the 555 makes 974 Hz: %s" % out.get("frequency"), absf(out.get("frequency", 0) - 974) < 30 and out.high > 3 and out.low < 0.3)
	check("its capacitor stays between a third and two thirds: %s" % cap, absf(cap.get("low", 0) - 1.1) < 0.06 and absf(cap.get("high", 0) - 2.2) < 0.06)
	check("a supply is a flat line", view.curves.size() == 3 and absf(view.curves[2].y[0] - 3.3) < 0.01)
	check("the picture stands at the trigger", absf(PlotView.value_at(view.curves[0], -1e-5)) < 0.5 and PlotView.value_at(view.curves[0], 2e-5) > 2.5)
	scope.get_node("%Mode").select(1)
	scope.get_node("%Level").text = "5 V"
	scope._changed()
	await wait(0.3)
	check("without a trigger it waits", scope.get_node("%State").text == "Waiting for the trigger")
	shot("oscilloscope")
	scope._on_clear()
	scope.get_node("%Mode").select(0)
	scope.get_node("%Level").text = "1.65 V"
	# Without a chip on the sheet the engine calculates only while the oscilloscope is open.
	main._show_project("res://tests/one_pico.tscn")
	await wait(0.3)
	part("U1").board.load_firmware(ProjectSettings.globalize_path("res://").path_join("../tests/prebuilt/pwm.elf").simplify_path())
	for pair in [["GND7", "GND"], ["GP2", "PULSES"]]: label(part("U1").pins[pair[0]].sheet_position(), pair[1])
	resistor("PULSES", "SMOOTH", "10k", Vector2(400, -650))
	var smooth := chip("C", Vector2(600, -650), "SMOOTH GND")
	smooth.set("param_capacitance", "100 nF")
	smooth.refresh()
	canvas.commit()
	scope.get_node("%Span").select(11)
	scope.measure(pin.call("PULSES"))
	scope.measure(pin.call("SMOOTH"))
	check("a pin of the Pico is measured", await until(func(): return view.curves.size() == 2 and scope.get_node("%State").text == "Triggered"))
	var pulses := MeasureTable.measures(view.curves[0]) if view.curves else {}
	check("its PWM has 50 Hz: %s" % pulses, absf(pulses.get("frequency", 0) - 50) < 0.5)
	# 5 ms up with a time constant of 1 ms, then 15 ms down
	check("the filter follows it slowly", view.curves.size() == 2 and absf(PlotView.value_at(view.curves[1], 1e-3) - 3.3 * (1 - exp(-1))) < 0.1 and absf(PlotView.value_at(view.curves[1], 6e-3) - 3.3 * exp(-1)) < 0.1)
	await wait(0.2)
	shot("oscilloscope_pico")
	var from: Vector2 = part("U1").pins["GP15"].sheet_position()
	var wire := canvas.sheet.add_wire([from, from + Vector2(-100, 0)])
	canvas.commit()
	await wait(0.1)
	scope._on_clear()
	scope.position = Vector2i(5000, 5000)
	main.playground()
	canvas.cancel()
	canvas.zoom_to_fit()
	await wait(0.1)
	await click(wire.points[0].lerp(wire.points[1], 0.5))
	check("a click on a wire measures it", scope.probes[0] != null and scope.probes[0].net == wire.net)
	scope.hide()
	check("a closed window measures nothing", not main.simulator.host.whole)

## The model of a part, the netlist, and the curves. The results are made here, so that the test needs no ngspice.
func spice() -> void:
	main._show_project("res://tests/kicad/small.kicad_sch")
	await wait(0.3)
	main.schematic_tab()
	var sheet: Sheet = main.schematic.sheet
	var chosen: String = CircuitSync.real_parts(sheet).values().filter(func(p): return p.package_ref().begins_with("R"))[0].name
	main.schematic.select_parts([chosen])
	main.run_command("Simulation Model")
	await wait(0.1)
	var model: ModelWindow = main.get_node("%SpiceModel")
	check("the model of a part opens from the menu", model.visible)
	var choose := func(kind: String) -> void:
		for i in model.get_node("%Kind").item_count: if model.get_node("%Kind").get_item_text(i) == kind:
			model.get_node("%Kind").select(i)
			model._on_kind_chosen(i)
	choose.call("Voltage, sine")
	var set_field := func(title: String, text: String) -> void:
		var fields: Array = model.get_node("%Fields").get_children()
		for i in fields.size(): if fields[i] is Label and fields[i].text == title:
			fields[i + 1].text = text
			fields[i + 1].text_changed.emit(text)
	set_field.call("Amplitude", "2")
	set_field.call("Frequency", "1k")
	var line: String = model.get_node("%Preview").text
	check("it shows what SPICE gets: %s" % line, line.begins_with("V" + chosen) and "SIN(0 2 1k)" in line)
	model._on_ok()
	var part_now: KicadPart = sheet.get_node("Parts/" + chosen)
	check("the fields are KiCad's", part_now.props["Sim.Device"].value == "V" and part_now.props["Sim.Type"].value == "SIN" and part_now.props["Sim.Params"].value == "ampl=2 f=1k" and part_now.props["Sim.Pins"].value == "1=+ 2=-")
	var net := SpiceNetlist.of(sheet, "")
	check("the netlist has them", net.lines.has(line))
	main.schematic.undo()
	check("undo takes them back", not main.schematic.sheet.get_node("Parts/" + chosen).props.has("Sim.Device"))
	sheet = main.schematic.sheet
	net = SpiceNetlist.of(sheet, "")
	var other := net.with_value(chosen, "47k")
	check("another value changes one line", other and range(net.lines.size()).filter(func(i): return net.lines[i] != other.lines[i]).size() == 1 and "\n".join(other.lines).contains(" 47k"))
	main.project_path = ProjectSettings.globalize_path("user://spice_test.kicad_sch")
	DirAccess.remove_absolute(main.project_path.get_basename() + ".wbk")
	main.run_command("Spice Simulation")
	await wait(0.1)
	var sim: SimulatorWindow = main.get_node("%Spice")
	check("the simulation opens from the menu", sim.visible)
	check("commands go into the fields and come out again", [".tran 1u 10m 0", ".ac dec 20 1 1Meg", ".dc V1 0 5 0.1", ".op", ".noise V(/out) V1 dec 10 1 1k", ".disto dec 10 1 1k", ".tran 1u 1m uic extra 5"].all(func(c):
		sim.set_command(c)
		return sim.command().strip_edges().ends_with(c)))
	sim.set_command(".tran 1u 10m")
	var title: String = net.nets.values().filter(func(n): return "Net-_" not in n and "NC-" not in n and n != "GND")[0]
	var time := PackedFloat64Array()
	var a := PackedFloat64Array()
	var b := PackedFloat64Array()
	for i in 8001:
		time.append(i * 1.25e-6)
		a.append(2 * sin(TAU * 1000 * time[i]))
		b.append(0.001 * a[i])
	var path := ProjectSettings.globalize_path("user://spice_test.bin")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("plot tran1\nreal 1 8001 time\nreal 3 8001 %s\nreal 4 8001 @%s[i]\n\n" % [title.to_lower(), chosen.to_lower()])
	for v in [time, a, b]: file.store_buffer(v.to_byte_array())
	file.close()
	sim.plots = SpiceResults.read(path).map(func(p): return { "run": "", "plot": sim._named(p) })
	sim.shown = {}
	sim._refresh_plots()
	var view: PlotView = sim.pane.view
	check("a net is shown at once, under the name it has on the sheet", view.curves.size() == 1 and view.curves[0].name == "V(%s)" % title)
	sim.get_node("%Probe").button_pressed = true
	main.schematic.selection_changed.emit([sheet.get_node("Parts/" + chosen)])
	await wait(0.05)
	check("a click on a part adds its current", view.curves.size() == 2 and view.curves[1].name == "I(%s)" % chosen and view.curves[1].unit == "A" and view.curves[1].side == 1)
	sim._on_formula("V(%s)*I(%s)" % [title, chosen])
	await wait(0.05)
	var power := MeasureTable.measures(view.curves[2]) if view.curves.size() == 3 else {}
	check("and a formula the power, 2 mW: %s" % power.get("mean"), absf(power.get("mean", 0) - 0.002) < 1e-5)
	var sine := MeasureTable.measures(view.curves[0])
	check("size and frequency are measured", absf(sine.rms - sqrt(2)) < 1e-3 and absf(sine.frequency - 1000) < 0.5)
	var bent: Dictionary = view.curves[0].duplicate()
	bent.y = PackedFloat64Array(Array(time).map(func(t): return 1 + 2 * sin(TAU * 1000 * t) + 0.06 * sin(TAU * 2000 * t) + 0.08 * cos(TAU * 3000 * t)))
	check("a curve that is not quite a sine has 5 %% distortion: %s" % MeasureTable.thd(bent, 1000), absf(MeasureTable.thd(bent, 1000) - 0.05) < 1e-4 and MeasureTable.thd(view.curves[0], 1000) < 1e-3)
	shot("spice")
	sim.get_node("%Spectrum").button_pressed = true
	var best := 0
	for i in view.curves[0].y.size(): if view.curves[0].y[i] > view.curves[0].y[best]: best = i
	check("the spectrum has its peak at 1 kHz, 6 dB", absf(view.curves[0].x[best] - 1000) < 60 and absf(view.curves[0].y[best] - 6.02) < 1.5)
	sim.get_node("%Spectrum").button_pressed = false
	view.toggle_rulers()
	check("rulers measure", sim.get_node("%Values").get_root().get_child_count() == 4)
	view.toggle_rulers()
	sim._on_save()
	sim._read_for = ""
	sim.shown = {}
	sim.open()
	check("the settings come back from KiCad's workbook", sim.command().strip_edges() == ".tran 1u 10m 0" and sim.shown.time.size() == 3)
	var filter := SimulatorWindow.bode({ "real": PackedFloat64Array([1, 0.5, 0]), "imag": PackedFloat64Array([0, -0.5, -0.1]) })
	check("a complex result becomes dB and degrees", absf(filter[0][1] + 3.01) < 0.01 and absf(filter[1][1] + 45) < 0.01 and absf(filter[0][2] + 20) < 0.01 and absf(filter[1][2] + 90) < 0.01)
	sim.hide()
	main.project_path = ""
	if SimulatorWindow.engine() == "": return print("skip  ngspice is not in bin/ngspice")
	main.schematic_tab()
	main.schematic.select_parts([chosen])
	main.run_command("Simulation Model")
	await wait(0.1)
	choose.call("Voltage, sine")
	set_field.call("Amplitude", "2")
	set_field.call("Frequency", "1k")
	model._on_ok()
	main.run_command("Spice Simulation")
	sim.get_node("%StepPart").text = ""
	sim.set_command(".tran 1u 10m")
	sim.run()
	var begun := Time.get_ticks_msec()
	while sim._running and Time.get_ticks_msec() - begun < 20000: await process_frame
	check("ngspice calculates the circuit", sim.plots.size() == 1)
	# The distortion of a diode behind a resistor can be worked out by hand.
	var clip := SpiceNetlist.new()
	clip.lines = ["V1 in 0 DC 0.8 AC 1", "V2 other 0 AC 5 90", "R0 other 0 1k", "R1 in out 1k", "D1 out 0 DX"]
	clip.models = { ".model DX D(is=1e-14)": true }
	for k in 2: clip.items["V%d" % (k + 1)] = { "line": k, "name": "V%d" % (k + 1), "on": [["in", "other"][k], "0"], "what": ["DC 0.8 AC 1", "AC 5 90"][k], "kind": "V" }
	check("only a source can give the tone", clip.with_distortion("R1", "1m") == null)
	var cir := ProjectSettings.globalize_path("user://disto.cir")
	FileAccess.open(cir, FileAccess.WRITE).store_string(clip.with_distortion("v1", "1m").text(".ac dec 1 100 1k\n.disto dec 1 100 1k").replace(".probe alli\n", ""))
	OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", cir, cir + ".bin"])
	var bends := SpiceResults.distortion(SpiceResults.read(cir + ".bin"))
	OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", cir, cir + ".bin", "op"])
	var rest: float = SpiceResults.read(cir + ".bin")[0].vectors["V(out)"].real[0]
	var heat := 0.0258649
	var pull := (0.8 - rest) / heat      # resistor against that of the diode
	var by_hand := 100 * pull * 0.001 / (4 * heat * (1 + pull) * (1 + pull))
	var got_second: float = bends[0].vectors["V(out)"].real[0] if bends.size() == 3 else 0.0
	check("its second harmonic is %.4f %%, by hand %.4f %%" % [got_second, by_hand], absf(got_second / by_hand - 1) < 0.02 and bends[2].vectors["V(out)"].real[0] >= got_second)
	sim.get_node("%Kind").select(SimulatorWindow.DISTORTION)
	sim._show_fields(SimulatorWindow.DISTORTION)
	sim._inputs.source.text = "V" + chosen
	sim.run()
	begun = Time.get_ticks_msec()
	while sim._running and Time.get_ticks_msec() - begun < 20000: await process_frame
	await wait(0.1)
	shot("distortion")
	check("distortion can be chosen: %s" % sim.get_node("%Log").get_parsed_text().right(200), sim.plots.size() == 3 and sim.axis() == "frequency" and sim.pane.view.curves.size() >= 3 and sim.pane.view.curves[0].unit == "%")
	sim.set_command(".tran 1u 10m")
	sim.run()
	while sim._running: await process_frame
	var left := sim.pane
	sim.add_plot()
	sim.set_command(".ac dec 20 1 1Meg")
	sim.run()
	var begun_too := Time.get_ticks_msec()
	while sim._running and Time.get_ticks_msec() - begun_too < 20000: await process_frame
	check("a second plot stands next to the first, with a command of its own", sim.panes().size() == 2 and sim.axis() == "frequency" and left.plots[0].plot.x == "time" and left.view.curves.size() > 0)
	await wait(0.1)
	shot("side_by_side")
	sim.use(left)
	check("a click on the first brings its command back", sim.command().begins_with(".tran") and sim.axis() == "time")
	sim.close_plot(sim.panes()[1])
	if sim.plots.is_empty(): return print(sim.get_node("%Log").get_parsed_text())
	var ends: Array = Array(SpiceNetlist.of(main.schematic.sheet, "").lines).filter(func(l): return l.begins_with("V" + chosen))[0].split(" ")
	var volts := func(n: String) -> float:
		var got: Array = SpiceResults.points(sim.plots[0].plot, "V(%s)" % n) if n != "0" else [null]
		return got[0].real[got[0].real.size() / 40] if got[0] else 0.0      # a quarter of the first turn
	check("the source has its 2 V at the top: %.2f" % absf(volts.call(ends[1]) - volts.call(ends[2])), absf(absf(volts.call(ends[1]) - volts.call(ends[2])) - 2) < 0.05)
	var other_part: Array = CircuitSync.real_parts(main.schematic.sheet).values().filter(func(p): return p.package_ref().begins_with("R") and p.name != chosen)
	if other_part.is_empty(): return
	sim.get_node("%StepPart").text = other_part[0].name
	sim.get_node("%Tune").value = 0.3
	sim.get_node("%Tune").value = 0.5
	begun = Time.get_ticks_msec()
	while sim._running and Time.get_ticks_msec() - begun < 20000: await process_frame
	check("the slider calculates again with %s" % sim.get_node("%TuneValue").text, sim.plots.size() == 1 and sim.get_node("%StepValues").text in sim.plots[0].run)
	shot("tune")
	sim.hide()

## A pin from an IBIS file, chosen in the model window, gives back the edge that was measured.
func ibis() -> void:
	var path := ProjectSettings.globalize_path("user://pin.ibs")
	var file := FileAccess.open(path, FileAccess.WRITE)
	var tables := "[Pulldown]\n-3.3 -60m NA NA\n0 0 0 0\n3.3 60m NA NA\n6.6 70m NA NA\n[Pullup]\n-3.3 60m NA NA\n0 0 0 0\n3.3 -60m NA NA\n6.6 -70m NA NA\n"
	file.store_string("[IBIS Ver] 3.2\n[Component] Chip\n[Package]\nR_pkg 1u NA NA\nL_pkg 1f NA NA\nC_pkg 1f NA NA\n[Pin] signal_name model_name R_pin L_pin C_pin\n1 GND GND\n2 OUT Out NA NA NA\n3 IN In\n[Model] In\nModel_type Input\nC_comp 2pF NA NA\n[Voltage Range] 3.3V 3.0V 3.6V\n[Model] Out\nModel_type Output | a comment\nC_comp 2pF NA NA\n[Voltage Range] 3.3V 3.0V 3.6V\n" + tables
		+ "[Ramp]\ndV/dt_r 1.0/1n NA NA\ndV/dt_f 1.0/1n NA NA\n[Rising Waveform]\nR_fixture = 55\nV_fixture = 0\n0 0 NA NA\n1n 0.2 NA NA\n2n 1.4 NA NA\n4n 1.65 NA NA\n[Falling Waveform]\nR_fixture = 55\nV_fixture = 0\n0 1.65 NA NA\n1n 1.4 NA NA\n2n 0.2 NA NA\n4n 0 NA NA\n[End]\n")
	file.close()
	main._show_project("res://tests/kicad/small.kicad_sch")
	await wait(0.3)
	main.schematic_tab()
	var chosen: String = CircuitSync.real_parts(main.schematic.sheet).values().filter(func(p): return p.package_ref().begins_with("R"))[0].name
	main.schematic.select_parts([chosen])
	main.run_command("Simulation Model")
	await wait(0.1)
	var model: ModelWindow = main.get_node("%SpiceModel")
	model.get_node("%Kind").select(1)
	model._on_kind_chosen(1)
	model._on_file(path)
	check("the window offers the signal pins of the chip", model._ibis["Sim.Ibis.Pin"] == "2" and model._ibis["Sim.Ibis.Model"] == "Out")
	model._ibis["Sim.Type"] = "RECTDRIVER"
	model._show_kind(1)
	for pair in [["Time high", "10n"], ["Time low", "10n"], ["Delay", "5n"]]:
		var fields: Array = model.get_node("%Fields").get_children()
		for i in fields.size(): if fields[i] is Label and fields[i].text == pair[0]:
			fields[i + 1].text = pair[1]
			fields[i + 1].text_changed.emit(pair[1])
	await wait(0.1)
	shot("ibis")
	var fields: Dictionary = model.result()
	check("the fields are KiCad's", fields["Sim.Device"] == "IBIS" and fields["Sim.Type"] == "RECTDRIVER" and fields["Sim.Params"] == "ton=10n toff=10n td=5n" and fields["Sim.Pins"] == "1=GND 2=IN/OUT")
	check("SPICE gets a subcircuit: %s" % model.get_node("%Preview").text, model.get_node("%Preview").text.begins_with("X" + chosen))
	model.hide()
	if SimulatorWindow.engine() == "": return print("skip  ngspice is not in bin/ngspice")
	var got := IbisFile.subcircuit(path, "PIN", fields, SpiceNetlist.params_of(fields["Sim.Params"]))
	var base := ProjectSettings.globalize_path("user://ibis")
	file = FileAccess.open(base + ".cir", FileAccess.WRITE)
	file.store_string(".title t\n%s\nX1 0 p PIN\nR1 p 0 55\n.save v(p)\n.tran 10p 14n 0 10p\n.end\n" % got.text)
	file.close()
	OS.execute(SimulatorWindow._program(), [SimulatorWindow.engine(), "-", base + ".cir", base + ".bin"])
	var plot: Dictionary = SpiceResults.read(base + ".bin")[0].vectors
	var curve := { "x": plot.time.real, "y": plot.values().filter(func(v): return v != plot.time)[0].real }
	var errors := [[5e-9, 0.0], [6e-9, 0.2], [7e-9, 1.4], [9e-9, 1.65]].map(func(a): return absf(PlotView.value_at(curve, a[0]) - a[1]))
	check("and the measured edge comes out: %s" % [errors], errors.max() < 0.03)
	for end in [".cir", ".bin"]: DirAccess.remove_absolute(base + end)
	DirAccess.remove_absolute(path)

## Parts find their places by themselves.
func auto_place() -> void:
	main._show_project("res://tests/kicad/amplifier.kicad_pcb")
	await wait(0.3)
	main.pcb_tab()
	var editor: PcbEditor = main.pcb
	var board := editor.canvas.board
	var stays: String = board.parts.keys()[0]
	board.parts[stays].locked = true
	editor.canvas.commit()
	var home: Array = board.parts[stays].at.duplicate()
	var progress: Control = editor.get_node("%Progress")
	var before := editor.to_text()
	editor._on_chosen("AutoPlace", 2)
	await wait(1)
	check("a bar in the corner shows how far it is", progress.visible and progress.get_node("Rows/Bar").value > 0)
	shot("progress")
	progress.get_node("Rows/Top/Stop").pressed.emit()
	while editor._placer: await process_frame
	check("its x stops, and the parts stay", not progress.visible and editor.to_text() == before)
	editor._on_chosen("AutoPlace", 2)
	while editor._placer: await process_frame
	var refs := board.parts.keys()
	check("all parts are on the board", refs.all(func(r): return Geometry2D.is_point_in_polygon(board.box_of(r).get_center(), board.outline)))
	check("none stands on another", refs.all(func(a): return refs.all(func(b): return a == b or board.parts[a].back != board.parts[b].back or not board.box_of(a).grow(-0.01).intersects(board.box_of(b)))))
	check("a locked part stays", board.parts[stays].at == home)
	check("and there is no short circuit", board.shorts.is_empty())
	editor.auto_route()
	check("the router has the bar too", progress.visible)
	while editor._router: await process_frame
	check("the board is easy to route: %d open" % board.ratsnest.size(), board.ratsnest.is_empty() and not progress.visible)

## Lasso, a picture to draw after, and the paper around the board.
func lasso_and_paper() -> void:
	main._show_project("res://tests/kicad/amplifier.kicad_pcb")
	await wait(0.3)
	main.pcb_tab()
	await wait(0.1)
	var editor: PcbEditor = main.pcb
	var board := editor.canvas.board
	editor._on_ribbon("Lasso")
	check("the lasso is a tool of the PCB", editor.get_node("%Ribbon").tool == "Lasso")
	var ref: String = board.refs()[0]
	var around := board.box_of(ref).grow(0.3)
	var ring := PcbBoard.corners(around)
	if not Lasso._is_clockwise(ring): ring.reverse()
	editor.canvas._ring = ring
	check("clockwise takes the part that is inside", ["part", ref] in editor.canvas._in_ring())
	ring = PcbBoard.corners(Rect2(around.position, around.size / 2))
	if not Lasso._is_clockwise(ring): ring.reverse()
	editor.canvas._ring = ring
	check("but not one that is half inside", ["part", ref] not in editor.canvas._in_ring())
	ring.reverse()
	editor.canvas._ring = ring
	check("and the other way round it does", ["part", ref] in editor.canvas._in_ring())
	editor._on_ribbon("Select")
	var image := Image.create(300, 150, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.2, 0.5, 0.9))
	editor.canvas.add_reference(image, 20, "Cmts.User")
	var box := PcbArt.bounds(editor.canvas.board.drawings[-1])
	check("a picture is as wide as asked", absf(box.size.x - 20) < 0.01 and absf(box.size.y - 10) < 0.01 and editor.canvas.selection.size() == 1)
	main.page_settings()
	await wait(0.1)
	var page: Window = main.get_node("%Page")
	page._field("title").text = "Amplifier (test)"
	page.get_ok_button().pressed.emit()
	await wait(0.2)
	editor.canvas.zoom_to_fit()
	editor.canvas._zoom = 3.4
	editor.canvas._origin = Vector2(40, 20)
	editor.canvas.redraw_board()
	await wait(0.2)
	shot("board_paper")
	var text := KicadBoardWriter.text(editor.canvas.board)
	var again: PcbBoard = KicadBoard.read(text).board
	check("paper, title and picture are in the KiCad file", TitleBlock.read_text(again.page.get("block", "")).title == "Amplifier (test)" and again.drawings.any(func(d): return d.shape == "image" and absf(PcbArt.bounds(d).size.x - 20) < 0.01))
	var rows: Tree = editor.find_children("*", "Tree", true, false).filter(func(t): return t.has_method("show_board"))[0]
	check("the frame can be hidden in the layers", rows.get_root().get_children().any(func(r): return r.get_metadata(0) == "Frame"))
	editor.canvas.undo()
	check("undo takes the title back", TitleBlock.read_text(editor.canvas.board.page.get("block", "")).title != "Amplifier (test)")
	main._show_project("res://circuits/demo.tscn")
	await wait(0.4)
	main.playground()
	main._on_strip("Lasso")
	await wait(0.1)
	check("the lasso is a tool of the drawing", main.get_node("%ToolStrip").tool == "Lasso")
	var r1 := part("R1").bounds().grow(12)
	await mouse(r1.position)
	await mouse(r1.position, MOUSE_BUTTON_LEFT, true)
	for p in [Vector2(r1.end.x, r1.position.y), r1.end, Vector2(r1.position.x, r1.end.y), r1.position + Vector2(0, 6)]: await mouse(p)
	await mouse(r1.position + Vector2(0, 6), MOUSE_BUTTON_LEFT, false)
	check("it selects the part inside: %s" % [canvas.selected_parts()], canvas.selected_parts() == ["R1"])
	await key(KEY_ESCAPE)
	await wait(0.1)
	check("Esc ends it", main.get_node("%ToolStrip").tool == "Select")
	check("numbers with prefixes", is_equal_approx(SimulatorWindow.in_units("4.7k"), 4700) and is_equal_approx(SimulatorWindow.in_units("2.2M"), 2.2e6) and SimulatorWindow.with_prefix(4700) == "4.7k" and SimulatorWindow.with_prefix(1e-7) == "100n")

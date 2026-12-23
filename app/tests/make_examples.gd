extends "res://tests/gui_test.gd"
## Makes the examples of the group "Programs", and the pictures of all examples. In the folder app:
##   set GUI_TEST_ONLY=make_examples        and set EXAMPLES=Programs for one group only
##   ..\..\tools\godot\Godot_v4.8-stable_win64_console.exe --path . --resolution 1600x1000 --script res://tests/make_examples.gd

const DIM_PICO := """// The Pico reads the knob and tells the Arduino how bright the lamp has to be.
void setup() {
  Serial.begin(115200);
  Serial1.begin(9600);          // GP0 sends, GP1 receives
}

void loop() {
  int knob = analogRead(26);    // 0 to 1023
  Serial1.write(knob / 4);
  Serial.println(knob / 4);
  delay(50);
}
"""
const DIM_UNO := """// The Arduino gets the brightness from the Pico on pin 0.
void setup() {
  Serial.begin(9600);
  pinMode(9, OUTPUT);
}

void loop() {
  if (Serial.available()) analogWrite(9, Serial.read());
}
"""
const TRAFFIC := """// Red, red and yellow, green, yellow, and again.
const int RED = 4, YELLOW = 3, GREEN = 2;

void show(bool red, bool yellow, bool green, int time) {
  digitalWrite(RED, red);
  digitalWrite(YELLOW, yellow);
  digitalWrite(GREEN, green);
  delay(time);
}

void setup() {
  for (int pin = GREEN; pin <= RED; pin++) pinMode(pin, OUTPUT);
}

void loop() {
  show(true, false, false, 2000);
  show(true, true, false, 700);
  show(false, false, true, 2000);
  show(false, true, false, 700);
}
"""

func make_examples() -> void:
	if not OS.has_environment("EXAMPLES") or "Programs" in OS.get_environment("EXAMPLES"): await _programs()
	for group in ["Circuit boards", "Simulation"]:
		if not OS.has_environment("EXAMPLES") or group in OS.get_environment("EXAMPLES"): await _demos(group)

func _programs() -> void:
	await _program_example("Blink and button", "A Raspberry Pi Pico blinks a lamp and reads a button and a switch. Click them while it runs. The program in C is on the right.", _blink)
	await _program_example("Lamp dimmed by two boards", "A Pico reads a knob and sends its place to an Arduino Uno, which dims the lamp. Turn the knob while it runs: two boards with two programs, joined by one wire.", _dimmer)
	await _program_example("Traffic light", "An Arduino Nano switches three lamps, one after the other. Change the times in the program and press Build & Run.", _traffic)

func _demos(group: String) -> void:
	for folder in DirAccess.get_directories_at(StartPage.examples().path_join(group)):
		if OS.has_environment("ONLY") and folder != OS.get_environment("ONLY"): continue
		print(folder)
		var path := StartPage._project_in(StartPage.examples().path_join(group).path_join(folder))
		await main._show_project(path)
		await wait(1)
		main.pcb_tab()
		await wait(0.5)
		if group != "Simulation": await _keep(path)
		else:      # its curves are the second picture
			main.schematic_tab()
			main.run_command("Spice Simulation")
			await wait(0.2)
			var sim: SimulatorWindow = main.get_node("%Spice")
			sim.run()
			for i in 3: if await until(func(): return not sim.plots.is_empty()): break
			if sim.plots.is_empty(): print("NO CURVES: ", sim.get_node("%Log").get_parsed_text(), "\n", sim.netlist.text(sim.command()))
			await wait(0.3)
			print(folder, " signals: ", sim.shown)
			var all := root.get_texture().get_image()
			var plot: Control = sim.pane
			var place := Rect2i(Vector2i(plot.get_global_rect().position) + (sim.position if sim.is_embedded() else Vector2i.ZERO), Vector2i(plot.size))
			if not sim.is_embedded(): all = sim.get_texture().get_image()
			StartPage.keep_picture(path, StartPage.fit(all.get_region(place)))
			sim.hide()
			var drawn: Image = await _schematic(path)
			StartPage.keep_picture(path, drawn, StartPage.SCHEMATIC)

## The parts as large as they fit, without the frame of the paper.
func _close_up() -> void:
	var sheet: SchematicCanvas = main.editor
	var all := Rect2()
	for p: PartNode in sheet.sheet.parts():
		var box := p.bounds()
		all = all.merge(box) if all.has_area() else box
	all = all.grow(50)
	var wide := sheet.size.x
	var by := minf(wide / all.size.x, sheet.size.y / all.size.y)
	sheet._zoom = by
	sheet.view.position = sheet.size / 2 - all.get_center() * by
	sheet._update_view()
	await wait(0.3)

## A hidden window draws nothing.
func _schematic(path: String) -> Image:
	var page: Window = main.get_node("%StartPage")
	page.show()
	var drawn: Image = await page.get_node("%Painter").of_file(path)
	page.hide()
	return drawn

func _keep(path: String) -> void:
	if main.editor is SchematicCanvas:
		main.editor.get_node("%DrawingSheet").hide()
		await _close_up()
	StartPage.keep_picture(path, main.picture())
	var drawn: Image = await _schematic(path)
	if drawn: StartPage.keep_picture(path, drawn, StartPage.SCHEMATIC)
	print(path.get_file(), " ", "drawn" if drawn else "NO SCHEMATIC")

func _program_example(title: String, about: String, make: Callable) -> void:
	main.playground()
	await make.call()
	canvas.zoom_to_fit()
	await wait(1.5)
	var folder := StartPage.examples().path_join("Programs").path_join(title)
	DirAccess.make_dir_recursive_absolute(folder)
	FileAccess.open(folder.path_join(StartPage.ABOUT), FileAccess.WRITE).store_string(about + "\n")
	var path := folder.path_join(title.to_snake_case().replace(" ", "_") + ".prj")
	canvas.commit()
	var failed := ProjectFile.save(path, canvas, main.schematic, main.pcb.to_text())
	print(path.get_file(), " saved: ", error_string(failed))
	await _keep(path)

func _blink() -> void:
	main._show_project("res://circuits/demo.tscn")
	await wait(0.5)

func _empty() -> void:
	main._show_project("res://circuits/blank.tscn")
	await wait(0.3)
	for p in canvas.sheet.parts(): canvas.sheet.remove(p)

func _add(file: String, at: Vector2, set_to := {}, turn := 0) -> PartNode:
	var p: PartNode = load("res://components/%s.tscn" % file).instantiate()
	for key in set_to: p.set(key, set_to[key])
	canvas.sheet.add_part(p)
	p.position = at
	p.rotation_degrees = turn
	return p

## A wire with at most two corners, halfway.
func _join(a: PartNode, pin_a: String, b: PartNode, pin_b: String, x := INF) -> void:
	var from: Vector2 = a.pins[pin_a].sheet_position()
	var to: Vector2 = b.pins[pin_b].sheet_position()
	if x == INF: x = snappedf((from.x + to.x) / 2, 10)
	var points := [from]
	if from.y != to.y: points.append_array([Vector2(x, from.y), Vector2(x, to.y)])
	points.append(to)
	canvas.sheet.add_wire(points.filter(func(p): return p == from or p == to or p not in [from, to]))

func _dimmer() -> void:
	await _empty()
	var pico := _add("pico", Vector2(0, 0))
	var uno := _add("arduino_uno", Vector2(380, 0))
	await wait(0.2)
	var knob := _add("potentiometer", Vector2(-220, 0))
	var lamp := _add("led", Vector2(740, 40), { "color": "yellow" })
	var r := _add("resistor", Vector2(660, 0))
	await wait(0.2)
	label(knob.pins["1"].sheet_position(), "+3V3")
	label(knob.pins["2"].sheet_position(), "GND")
	label(knob.pins["W"].sheet_position(), "KNOB")
	label(pico.pins["GP26"].sheet_position(), "KNOB")
	label(pico.pins["3V3"].sheet_position(), "+3V3")
	label(pico.pins["GND7"].sheet_position(), "GND")
	label(pico.pins["GP0"].sheet_position(), "BRIGHTNESS")
	label(uno.pins["D0"].sheet_position(), "BRIGHTNESS")
	label(uno.pins["GND3"].sheet_position(), "GND")
	label(uno.pins["D9"].sheet_position(), "LAMP")
	label(r.pins["1"].sheet_position(), "LAMP")
	_join(r, "2", lamp, "A")
	label(lamp.pins["K"].sheet_position(), "GND")
	canvas.commit()
	await wait(0.2)
	await _program(String(uno.name), "arduino", DIM_UNO)
	await _program(String(pico.name), "arduino", DIM_PICO)
	await wait(1)
	print("lamp ", lamp.light, " console ", pico.board.console.right(20))

func _traffic() -> void:
	await _empty()
	var nano := _add("arduino_nano", Vector2(0, 0))
	await wait(0.2)
	var y := -120
	for pair in [["red", "D4"], ["yellow", "D3"], ["green", "D2"]]:
		var r := _add("resistor", Vector2(260, y))
		var lamp := _add("led", Vector2(380, y + 40), { "color": pair[0] })
		await wait(0.1)
		label(nano.pins[pair[1]].sheet_position(), pair[0].to_upper())
		label(r.pins["1"].sheet_position(), pair[0].to_upper())
		_join(r, "2", lamp, "A")
		label(lamp.pins["K"].sheet_position(), "GND")
		y += 120
	label(nano.pins["GND1"].sheet_position(), "GND")
	canvas.commit()
	await wait(0.2)
	await _program(String(nano.name), "arduino", TRAFFIC)
	await wait(1.2)
	print("lamps ", canvas.sheet.parts().filter(func(p): return "light" in p).map(func(p): return p.light))

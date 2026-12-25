class_name Footprints
## The copper and outline of a part on the board, in mm. Standard ones are made from their name, as KiCad calls them;
## others are read from KiCad's .kicad_mod files.
##
## A footprint is { name, pads, silk }. A pad is { number, shape, at, size, angle, drill, round }: no drill is a surface pad.
## silk is a list of lines, each a list of points. Points are [x, y], so that a board can be saved as JSON.
## One from KiCad has { art, texts, source } too: drawings on any layer (PcbArt), the texts that each part gets of its own, and the file.

## Names of symbols in KiCad: how many pins, and what it is for choices(). An inductor or a diode with wires stands like a resistor.
const KICAD_SYMBOLS := {
	"^R(_Small)?(_US)?$": [2, "resistor"],
	"^(CP|C_Polarized)(_|\\d|$)": [2, "polarized"],
	"^C(_Small|_US)*$": [2, "capacitor"],
	"^LED(_|$)": [2, "led"],
	"^(L|D)(_|$)": [2, "axial"],
	"^SW_Push$": [2, "button"],
	"^Q_(NPN|PNP|NMOS|PMOS)": [3, "transistor"],
}

const PICO := "RaspberryPi_Pico"
const UNO := "Arduino_UNO_R3"
const NANO := "Arduino_Nano"
const MEGA := "Arduino_Mega2560_R3"
const LEONARDO := "Arduino_Leonardo"
const MICRO := "Arduino_Micro"
## What KiCad calls the footprints that are made here.
const KICAD_NAMES := { "^(DIP-\\d+)": "%s", "^(SOIC-\\d+)": "%s", "^(PinHeader_\\dx\\d+)_P2.54": "%s", "^R_Axial.*_P(7.62|10.16)mm": "R_Axial_P%smm", "^(LED_D[35]\\.0mm)": "%s",
	"^(SOT-23)$": "%s", "^(TO-92|TO-220-3)": "%s" }

static var _collected := {}      # title -> file, of the libraries that have a folder of their own
static var _groups := {}         # library -> its titles

static func folder() -> String: return SymbolLibrary.folder().path_join("footprints")

## Large collections, such as KiCad's own: library -> titles.
static func libraries() -> Dictionary:
	if _groups.is_empty():
		for group in DirAccess.get_directories_at(folder()) if DirAccess.dir_exists_absolute(folder()) else PackedStringArray():
			for library in DirAccess.get_directories_at(folder().path_join(group)):
				var place := folder().path_join(group).path_join(library)
				var titles := PackedStringArray()
				for f in DirAccess.get_files_at(place): if f.get_extension() == "kicad_mod":
					titles.append(f.get_basename())
					_collected[f.get_basename()] = place.path_join(f)
				_groups[library.get_basename()] = titles
		if _groups.is_empty(): _groups[""] = PackedStringArray()      # looked for once
	return _groups

static func forget() -> void:
	_groups = {}
	_collected = {}

## The file of a footprint, "" for one that is made here.
static func file_of(title: String) -> String:
	var own_file := folder().path_join(title + ".kicad_mod")
	if FileAccess.file_exists(own_file): return own_file
	libraries()
	return _collected.get(title, "")

## What a symbol of KiCad is, by its name: "kicad:Device:R_US:1:1" is a resistor. Symbols without a footprint would all get pin headers.
static func _kicad_kind(component: String, pins: int) -> String:
	var words := component.split(":")
	var symbol := words[2] if words.size() > 2 and not words[2].is_valid_int() else words[1]      # the library can be missing
	for pattern in KICAD_SYMBOLS:
		if KICAD_SYMBOLS[pattern][0] == pins and RegEx.create_from_string(pattern).search(symbol): return KICAD_SYMBOLS[pattern][1]
	return ""

## Standard footprints for a part with this many pins, the usual one first.
static func choices(component: String, pins: int) -> PackedStringArray:
	var out := PackedStringArray()
	match _kicad_kind(component, pins) if component.begins_with("kicad:") else component.get_file().get_basename():
		"pico": return [PICO]
		"arduino_uno": return [UNO]
		"arduino_nano": return [NANO]
		"arduino_mega": return [MEGA]
		"arduino_leonardo": return [LEONARDO]
		"arduino_micro": return [MICRO]
		"resistor": out = ["R_Axial_P10.16mm", "R_Axial_P7.62mm", "R_0603", "R_0805", "R_1206"]
		"led": out = ["LED_D5.0mm", "LED_D3.0mm", "LED_0603", "LED_0805", "LED_1206"]
		"button": out = ["SW_PUSH_6mm"]
		"capacitor": out = ["C_Disc_P5.00mm", "CP_Radial_P2.50mm", "C_0603", "C_0805", "C_1206"]
		"polarized": out = ["CP_Radial_P2.50mm", "C_Disc_P5.00mm", "C_1206"]
		"axial": out = ["R_Axial_P10.16mm", "R_Axial_P7.62mm"]
		"transistor": out = ["TO-92", "TO-220-3", "SOT-23"]
	var even := pins % 2 == 0
	if even and pins >= 6 and pins <= 40: out.append("DIP-%d" % pins)
	if even and pins >= 6 and pins <= 28: out.append("SOIC-%d" % pins)
	out.append("PinHeader_1x%02d" % pins)
	if even and pins >= 4: out.append("PinHeader_2x%02d" % (pins / 2))
	out.append("JST_XH_%d" % pins)
	if pins == 3 and not "TO-92" in out: out.append_array(["TO-92", "TO-220-3", "SOT-23"])
	if pins == 2 and out[0].begins_with("Pin"): out.append_array(["C_Disc_P5.00mm", "CP_Radial_P2.50mm", "C_0805"])
	out.append_array(own())
	return out

## All that can be made from their name.
static func standard() -> PackedStringArray:
	var out := PackedStringArray([PICO, UNO, NANO, MEGA, LEONARDO, MICRO, "R_Axial_P10.16mm", "R_Axial_P7.62mm", "LED_D5.0mm", "LED_D3.0mm", "SW_PUSH_6mm", "TO-92", "TO-220-3", "SOT-23", "C_Disc_P5.00mm", "CP_Radial_P2.50mm"])
	for kind in ["R", "C", "LED"]: for size in ["0603", "0805", "1206"]: out.append("%s_%s" % [kind, size])
	for n in range(6, 41, 2): out.append("DIP-%d" % n)
	for n in range(6, 29, 2): out.append("SOIC-%d" % n)
	for n in range(1, 41): out.append("PinHeader_1x%02d" % n)
	for n in range(2, 21): out.append("PinHeader_2x%02d" % n)
	for n in range(2, 13): out.append("JST_XH_%d" % n)
	return out

static func own() -> PackedStringArray:
	var files := Array(DirAccess.get_files_at(folder())) if DirAccess.dir_exists_absolute(folder()) else []
	return PackedStringArray(files.filter(func(f): return f.get_extension() == "kicad_mod").map(func(f): return f.get_basename()))

## The footprint that is closest to the name KiCad gives one, "" if there is none.
static func for_kicad(title: String, pins: int) -> String:
	title = title.get_slice(":", title.count(":"))
	if title == "": return ""
	if file_of(title): return title
	if title in standard(): return title
	for size in ["0603", "0805", "1206"]: for kind in ["R", "C", "LED"]: if title.begins_with("%s_%s" % [kind, size]): return "%s_%s" % [kind, size]
	for pattern in KICAD_NAMES:
		var m := RegEx.create_from_string(pattern).search(title)
		if not m: continue
		var found: String = KICAD_NAMES[pattern] % m.get_string(1)
		var made := make(found)
		if made and made.pads.size() == pins: return found
	return ""

static func make(title: String) -> Dictionary:
	var file := file_of(title)
	if file: return read_kicad(FileAccess.get_file_as_string(file))
	var f := { "name": title, "pads": [], "silk": [] }
	var n := title.get_slice("-" if "-" in title else "_", title.count("-" if "-" in title else "_")).to_int()
	if title == PICO:
		for i in 40: _hole(f, i + 1, Vector2(-8.89, -24.13 + 2.54 * i) if i < 20 else Vector2(8.89, 24.13 - 2.54 * (i - 20)), 1.7, 1.02)
		_box(f, Rect2(-10.5, -25.5, 21, 51))
		_box(f, Rect2(-4, -26.8, 8, 5.6))
	elif title in [UNO, LEONARDO]:            # its header on the digital side has a gap of 4.06 mm
		for i in 32:
			var at := Vector2(2.54 * i, 0) if i < 8 else Vector2(22.86 + 2.54 * (i - 8), 0) if i < 14 else Vector2(35.56 - 2.54 * (i - 14), -48.26) if i < 22 else Vector2(13.72 - 2.54 * (i - 22), -48.26)
			_hole(f, i + 1, at + Vector2(-6.35, 24.13), 1.6, 1.0, "circle" if i else "rect")
		if title == LEONARDO: for i in 6: _hole(f, 33 + i, Vector2(29.337 + 2.54 * (i % 2), -3.81 + 2.54 * (i / 2)), 1.7, 1.0)      # MISO 5V SCK MOSI RESET GND
		_box(f, Rect2(-34.29, -26.67, 68.58, 53.34))
		_box(f, Rect2(-40.64, -17, 16, 12))
		_box(f, Rect2(-36.1, 14.6, 13.6, 9))
	elif title == MEGA:           # corner of the board at (-50.8, 26.67). The double header has 5V first and GND last
		var at := func(x: float, y: float) -> Vector2: return Vector2(x - 50.8, 26.67 - y)
		for i in 24: _hole(f, i + 1, at.call(27.94 + 2.54 * i + (2.54 if i > 7 else 0.0) + (2.54 if i > 15 else 0.0), 2.54), 1.6, 1.0, "circle" if i else "rect")
		for i in 26: _hole(f, i + 25, at.call(86.36 - 2.54 * i - (2.54 if i > 7 else 0.0) - (1.524 if i > 15 else 0.0), 50.8), 1.6, 1.0)
		for i in 36: _hole(f, i + 51, at.call(93.98 + 2.54 * (i % 2), 50.8 - 2.54 * (i / 2)), 1.6, 1.0)
		_box(f, Rect2(-50.8, -26.67, 101.6, 53.34))
		_box(f, Rect2(-57.15, -17, 16, 12))
		_box(f, Rect2(-52.6, 14.6, 13.6, 9))
	elif title == MICRO:
		for i in 34: _hole(f, i + 1, Vector2(-7.62, -20.32 + 2.54 * i) if i < 17 else Vector2(7.62, 20.32 - 2.54 * (i - 17)), 1.6, 1.0, "circle" if i else "rect")
		_box(f, Rect2(-9.02, -24.24, 18.04, 48.48))
		_box(f, Rect2(-3.8, -26, 7.6, 6))
	elif title == NANO:
		for i in 30: _hole(f, i + 1, Vector2(-7.62, -17.78 + 2.54 * i) if i < 15 else Vector2(7.62, 17.78 - 2.54 * (i - 15)), 1.6, 1.0, "circle" if i else "rect")
		_box(f, Rect2(-8.89, -21.59, 17.78, 43.18))
		_box(f, Rect2(-3.8, 16.2, 7.6, 7))      # USB is at the side of D12 and D13
	elif title.begins_with("R_Axial"):
		var half := title.get_slice("_P", 1).to_float() / 2
		_hole(f, 1, Vector2(-half, 0), 1.6, 0.8)
		_hole(f, 2, Vector2(half, 0), 1.6, 0.8)
		_box(f, Rect2(-3.15, -1.25, 6.3, 2.5))
		if half > 4: for s in [-1, 1]: _line(f, [Vector2(3.15 * s, 0), Vector2((half - 1.1) * s, 0)])
	elif title.begins_with("LED_D"):
		var r := title.trim_prefix("LED_D").to_float() / 2
		_hole(f, 1, Vector2(-1.27, 0), 1.8, 0.9, "rect")
		_hole(f, 2, Vector2(1.27, 0), 1.8, 0.9)
		_circle(f, Vector2.ZERO, r + 0.3)
		_line(f, [Vector2(-r - 0.3, -1), Vector2(-r - 0.3, 1)])
	elif title.begins_with("SW_PUSH"):
		for i in 4: _hole(f, 1 + i / 2, Vector2(-3.25 + 6.5 * (i % 2), -2.25 + 4.5 * (i / 2)), 2, 1.1)
		_box(f, Rect2(-3, -3, 6, 6))
		_circle(f, Vector2.ZERO, 1.75)
	elif title.begins_with("DIP"):
		_two_rows(f, n, 2.54, 3.81 if n <= 28 else 7.62)
	elif title.begins_with("SOIC"):
		_two_rows(f, n, 1.27, 2.475 if n <= 16 else 4.65, Vector2(1.95, 0.6))
	elif title.begins_with("PinHeader_1x"):
		n = title.get_slice("x", 1).to_int()
		for i in n: _hole(f, i + 1, Vector2(0, (i - (n - 1) / 2.0) * 2.54), 1.7, 1.0, "circle" if i else "rect")
		_box(f, Rect2(-1.33, -n * 1.27 - 0.06, 2.66, n * 2.54 + 0.12))
	elif title.begins_with("PinHeader_2x"):
		n = title.get_slice("x", 1).to_int()
		for i in n * 2: _hole(f, i + 1, Vector2(-1.27 + 2.54 * (i % 2), (i / 2 - (n - 1) / 2.0) * 2.54), 1.7, 1.0, "circle" if i else "rect")
		_box(f, Rect2(-2.6, -n * 1.27 - 0.06, 5.2, n * 2.54 + 0.12))
	elif title.begins_with("JST_XH"):
		for i in n: _hole(f, i + 1, Vector2((i - (n - 1) / 2.0) * 2.5, 0), 1.7, 0.95, "circle" if i else "rect")
		_box(f, Rect2(-(n - 1) * 1.25 - 2.45, -2.35, (n - 1) * 2.5 + 4.9, 5.75))
	elif title in ["TO-92", "TO-220-3"]:
		var pitch := 1.27 if title == "TO-92" else 2.54
		for i in 3: _hole(f, i + 1, Vector2((i - 1) * pitch, 0), 1.0 if pitch < 2 else 1.9, 0.6 if pitch < 2 else 1.1, "circle" if i else "rect")
		if pitch < 2: _circle(f, Vector2(0, -0.6), 2.4)
		else: _box(f, Rect2(-5.1, -3.15, 10.2, 4.6))
	elif title == "SOT-23":
		for i in 3: _pad(f, i + 1, [Vector2(-0.94, -0.95), Vector2(-0.94, 0.95), Vector2(0.94, 0)][i], Vector2(1.475, 0.6))
		for y in [-1.56, 1.56]: _line(f, [Vector2(-0.65, y), Vector2(0.65, y)])
	elif title.begins_with("C"):
		if "_P" not in title: return _chip(f, title)
		var half := title.get_slice("_P", 1).to_float() / 2
		_hole(f, 1, Vector2(-half, 0), 1.6, 0.8, "rect" if title.begins_with("CP") else "circle")
		_hole(f, 2, Vector2(half, 0), 1.6, 0.8)
		if title.begins_with("CP"): _circle(f, Vector2.ZERO, 2.6)
		else: _box(f, Rect2(-2.5, -1.25 , 5, 2.5))
	else: _chip(f, title)
	return f

## Two-pad surface parts by their size code.
static func _chip(f: Dictionary, title: String) -> Dictionary:
	var sizes := { "0603": [0.825, 0.8, 0.95], "0805": [0.9125, 1.025, 1.4], "1206": [1.4625, 1.125, 1.75] }
	var s: Array = sizes.get(title.right(4), sizes["0805"])
	for i in 2: _pad(f, i + 1, Vector2(s[0] * (2 * i - 1), 0), Vector2(s[1], s[2]))
	for y in [-1, 1]: _line(f, [Vector2(-s[0], y * (s[2] / 2 + 0.2)), Vector2(s[0], y * (s[2] / 2 + 0.2))])
	return f

static func _two_rows(f: Dictionary, n: int, pitch: float, x: float, surface := Vector2.ZERO) -> void:
	var half := n / 2
	var top := -(half - 1) / 2.0 * pitch
	for i in n:
		var at := Vector2(-x, top + i * pitch) if i < half else Vector2(x, top + (n - 1 - i) * pitch)
		if surface: _pad(f, i + 1, at, surface)
		else: _hole(f, i + 1, at, 1.6, 0.8, "circle" if i else "rect")
	var side := x - (surface.x / 2 + 0.25 if surface else 1.2)
	var body := Rect2(-side, top - pitch / 2 - 0.1, side * 2, half * pitch + 0.2)
	_box(f, body)
	_line(f, [Vector2(-0.6, body.position.y), Vector2(0, body.position.y + 0.6), Vector2(0.6, body.position.y)])

static func _hole(f: Dictionary, number: int, at: Vector2, size: float, drill: float, shape := "circle") -> void:
	f.pads.append({ "number": str(number), "shape": shape, "at": [at.x, at.y], "size": [size, size], "angle": 0.0, "drill": drill, "round": 0.0 })
static func _pad(f: Dictionary, number: int, at: Vector2, size: Vector2) -> void:
	f.pads.append({ "number": str(number), "shape": "roundrect", "at": [at.x, at.y], "size": [size.x, size.y], "angle": 0.0, "drill": 0.0, "round": 0.25 * minf(size.x, size.y) })
static func _line(f: Dictionary, points: Array) -> void: f.silk.append(points.map(PcbBoard.arr))
static func _box(f: Dictionary, r: Rect2) -> void:
	_line(f, [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y), r.position])
static func _circle(f: Dictionary, centre: Vector2, radius: float) -> void:
	_line(f, range(25).map(func(i): return centre + Vector2.from_angle(TAU * i / 24) * radius))

# ---- KiCad ----
## { } if the text is not a footprint. `source` stays with it, so that a board for KiCad gets all of it.
static func read_kicad(text: String) -> Dictionary:
	var f := KicadBoard.footprint(text)
	return f if f and f.pads else {}

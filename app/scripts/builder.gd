class_name FirmwareBuilder
extends RefCounted
## Compiles C, Arduino and assembly for the boards, against sdk/: with arm-none-eabi-gcc for the Pico, with avr-gcc for the AVR chips.
## Manages Arduino libraries in sdk/arduino/libraries.

# === CONTROL KNOBS ===
const WORKERS := 6            ## compilers at the same time
## Where the compilers are looked for, * is any folder.
const COMPILERS := {
	"rp2040": { "name": "arm-none-eabi-", "missing": "ARM compiler (arm-none-eabi-gcc) not found.\nInstall the Arm GNU Toolchain or the Pico extension of VS Code.",
		"windows": ["~/.pico-sdk/toolchain/*/bin", "C:/Program Files (x86)/Arm GNU Toolchain arm-none-eabi/*/bin", "C:/Program Files/Arm GNU Toolchain arm-none-eabi/*/bin",
			"C:/Program Files (x86)/GNU Arm Embedded Toolchain/*/bin", "C:/Program Files/GNU Arm Embedded Toolchain/*/bin"],
		"linux": ["~/.pico-sdk/toolchain/*/bin", "/usr/bin"] },
	"avr": { "name": "avr-", "missing": "AVR compiler (avr-gcc) not found.\nInstall the Arduino IDE, with its package Arduino AVR Boards.",
		"windows": ["~/AppData/Local/Arduino15/packages/arduino/tools/avr-gcc/*/bin", "C:/Program Files (x86)/Arduino/hardware/tools/avr/bin", "C:/Program Files/Arduino/hardware/tools/avr/bin"],
		"linux": ["~/.arduino15/packages/arduino/tools/avr-gcc/*/bin", "/usr/bin"] },
}

var _found := {}              # family -> what find_gcc() found

const TEMPLATES := {
"rp2040": {
	"python": """# MicroPython: uses firmware/micropython.uf2
from machine import Pin
import time
led = Pin(16, Pin.OUT)
btn = Pin(15, Pin.IN, Pin.PULL_UP)
while True:
    led.toggle()
    print("button", btn.value())
    time.sleep(0.25)
""",
	"c": """#include <stdio.h>
#include "pico/stdlib.h"

int main(void) {
    stdio_init_all();
    gpio_init(16); gpio_set_dir(16, GPIO_OUT);
    gpio_init(15); gpio_set_dir(15, GPIO_IN); gpio_pull_up(15);
    gpio_init(17); gpio_set_dir(17, GPIO_OUT);
    while (true) {
        gpio_xor_mask(1u << 16);          // blink the red LED
        gpio_put(17, !gpio_get(15));      // button lights green
        printf("tick\\n");
        sleep_ms(250);
    }
}
""",
	"arduino": """void setup() {
  Serial.begin(115200);
  pinMode(16, OUTPUT);
  pinMode(17, OUTPUT);
  pinMode(15, INPUT_PULLUP);
}

void loop() {
  digitalWrite(16, HIGH);
  digitalWrite(17, digitalRead(15) == LOW);
  delay(250);
  digitalWrite(16, LOW);
  Serial.println("blink");
  delay(250);
}
""",
	"asm": """@ Blink GP16 in assembly, using the SDK for setup and delays
    .syntax unified
    .cpu cortex-m0plus
    .thumb
    .global main
    .thumb_func
main:
    bl   stdio_init_all
    movs r0, #16
    bl   gpio_init
    ldr  r4, =0xd0000000      @ SIO base
    ldr  r5, =(1 << 16)       @ GP16 mask
    str  r5, [r4, #0x24]      @ GPIO_OE_SET
loop:
    str  r5, [r4, #0x1c]      @ GPIO_OUT_XOR: toggle
    ldr  r0, =250
    bl   sleep_ms
    ldr  r0, =msg
    bl   puts
    b    loop
    .section .rodata
msg: .asciz "toggle"
""",
},
}

## Which compiler a chip needs.
static func family(chip: String) -> String: return "avr" if AvrChips.ALL.has(chip) else chip

## The program that the editor starts with.
static func template(chip: String, language: String) -> String:
	return AvrChips.template(chip, language) if AvrChips.ALL.has(chip) else TEMPLATES[chip][language]

static func sdk_dir() -> String:
	return Install.root().path_join("sdk")

static func micropython_uf2_path() -> String:
	return Install.root().path_join("firmware/micropython.uf2")

## The start of the names of the compiler's programs, or "".
func find_gcc(chip := "rp2040") -> String:
	chip = family(chip)
	if _found.has(chip): return _found[chip]
	var name: String = COMPILERS[chip].name
	var win := OS.get_name() == "Windows"
	var folders := [Install.root().path_join("toolchain/bin")]
	var home := OS.get_environment("USERPROFILE" if win else "HOME")
	for place: String in COMPILERS[chip].windows if win else COMPILERS[chip].linux: folders.append_array(_matching(place.replace("~", home)))
	var out := []
	if OS.execute("where" if win else "which", [name + "gcc"], out) == 0 and out: folders.append(String(out[0]).get_slice("\n", 0).strip_edges().get_base_dir())
	folders = folders.filter(func(d): return FileAccess.file_exists(d.path_join(name + ("gcc.exe" if win else "gcc"))))
	_found[chip] = folders[0].path_join(name) if folders else ""
	return _found[chip]

## Folders that fit a path in which * stands for any one folder, the newest name first.
func _matching(path: String) -> Array:
	if not "*" in path: return [path]
	var base := path.get_slice("*", 0)
	var names := _subdirs(base)
	names.sort()
	names.reverse()
	return names.reduce(func(all, n): return all + _matching(base + n + path.substr(base.length() + 1)), [])

func _subdirs(path: String) -> Array[String]:
	var res: Array[String] = []
	var da := DirAccess.open(path)
	if da == null:
		return res
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if da.current_is_dir() and not f.begins_with("."):
			res.append(f)
		f = da.get_next()
	da.list_dir_end()
	return res

func _files_ext(path: String, exts: Array[String]) -> Array[String]:
	var res: Array[String] = []
	var da := DirAccess.open(path)
	if da == null:
		return res
	da.list_dir_begin()
	var f := da.get_next()
	while f != "":
		if not da.current_is_dir():
			for e in exts:
				if f.ends_with(e):
					res.append(f)
					break
		f = da.get_next()
	da.list_dir_end()
	res.sort()
	return res

## Where installed libraries are, see ArduinoLibraries.
func library_folder() -> String: return sdk_dir().path_join("arduino/libraries")

## Runs a compiler. `name` keeps the argument files of compilers that run at the same time apart.
func _run_tool(tool: String, args: Array, build_dir: String, name := "args") -> Dictionary:
	var rsp := build_dir.path_join(name + ".rsp")
	var f := FileAccess.open(rsp, FileAccess.WRITE)
	for a: String in args: f.store_line('"' + a.replace("\\", "\\\\").replace('"', '\\"') + '"')
	f.close()
	var exe := tool + (".exe" if OS.get_name() == "Windows" else "")
	var out := []
	# ar does not know response files with quotes on all systems.
	var code := OS.execute(exe, args if tool.ends_with("ar") or tool.ends_with("size") else ["@" + rsp], out, true)
	return { "ok": code == 0, "log": String(out[0]) if out.size() > 0 else "" }

static func _failed(log: String, errors := {}) -> Dictionary: return { "ok": false, "elf": "", "log": log, "errors": errors }

## Flags for C and C++, and folders of the core that every Arduino sketch gets.
func _setup(chip: String, model: String) -> Dictionary:
	var sdk := sdk_dir()
	if family(chip) == "avr":
		var avr := sdk.path_join("avr")
		var flags := Array(AvrChips.flags(chip, model)) + ["-Os", "-ffunction-sections", "-fdata-sections"]
		return { "c": flags + ["-std=gnu11"], "cxx": flags + ["-std=gnu++11", "-fpermissive", "-fno-exceptions", "-fno-threadsafe-statics"],
			"include": [avr.path_join("core"), avr.path_join("variants/" + AvrChips.variant(chip, model))],
			"more": [], "core": [avr.path_join("core")], "libraries": [avr.path_join("libraries")],
			"link": ["-mmcu=" + chip, "-Os", "-Wl,--gc-sections"], "end": ["-lm"] }
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(sdk.path_join("flags.json")))
	var defines: Array = data.defines.filter(func(d): return not d.begins_with("-Wl"))
	var arduino := ["-DARDUINO=10819", "-DARDUINO_ARCH_RP2040", "-DARDUINO_RASPBERRY_PI_PICO"]
	return { "c": data.cflags + defines, "cxx": data.cxxflags + defines + arduino + ["-fno-threadsafe-statics"], "include": [sdk.path_join("include"), sdk.path_join("arduino")],
		"more": [sdk.path_join("arduino/tinyusb")], "core": [sdk.path_join("arduino"), sdk.path_join("arduino/tinyusb")], "libraries": [],
		"link": data.ldflags + ["-Wl,--script=" + sdk.path_join("lib/memmap_default.ld"), "-L", sdk.path_join("lib")], "end": [sdk.path_join("lib/sdk.o")] }

## `target` keeps the programs of several boards apart. `model`: which board with that chip, see AvrChips. `debug`: each line keeps its own instructions, and
## every variable its place, so that the program can be followed. It is a little slower then.
func build(lang: String, code: String, target := 0, chip := "rp2040", model := "", debug := false) -> Dictionary:
	var prefix := find_gcc(chip)
	if prefix == "": return _failed(COMPILERS[family(chip)].missing)
	var setup := _setup(chip, model)
	var build_dir := ProjectSettings.globalize_path("user://build").path_join(chip + model)
	DirAccess.make_dir_recursive_absolute(build_dir)
	var source := build_dir.path_join("main%d.%s" % [target, { "asm": "S", "arduino": "cpp" }.get(lang, "c")])
	var f := FileAccess.open(source, FileAccess.WRITE)
	f.store_string((_sketch(code) if lang == "arduino" else code) + "\n")
	f.close()
	var object := source + ".o"
	var elf := build_dir.path_join("board%d.elf" % target)
	if FileAccess.file_exists(elf): DirAccess.remove_absolute(elf)

	var include := func(folders: Array) -> Array: return folders.map(func(d): return "-I" + d)
	var used := _libraries_for(code, setup.libraries) if lang == "arduino" else []
	var folders: Array = setup.include + used.reduce(func(all, lib): return all + lib.include, [])
	var compiler := prefix + ("g++" if lang == "arduino" else "gcc")
	var own: Array = (setup.cxx if lang == "arduino" else setup.c) + ["-g", "-gdwarf-4"] + ([] if not debug else ["-Og"] if "delay.h" in code else ["-O0"])      # the last -O counts. delay.h of AVR needs an optimizer
	var made := _run_tool(compiler, own + include.call(folders) + ["-c", source, "-o", object], build_dir, "main%d" % target)
	var errors := _parse_errors(made.log)
	if not made.ok: return _failed(made.log, errors)

	var jobs := []            # [source, object]
	var objects := []
	for lib in used: _add_jobs(jobs, objects, lib.sources, build_dir)
	if chip == "rp2040":
		for name in Array(DirAccess.get_files_at(sdk_dir().path_join("extra"))).filter(func(n): return "pico/%s.h" % n.get_basename() in code):
			_add_jobs(jobs, objects, [sdk_dir().path_join("extra").path_join(name)], build_dir)
	var flags := { "c": setup.c + include.call(folders + setup.more), "cxx": setup.cxx + include.call(folders + setup.more) }
	var problem := _compile(prefix, jobs, flags, build_dir)
	if problem: return _failed(problem)
	if lang == "arduino":
		# An archive: a part of the core that the sketch does not use must not take its interrupts.
		var archive := build_dir.path_join("core.a")
		var core_jobs := []
		var core := []
		_add_jobs(core_jobs, core, setup.core.reduce(func(all, d): return all + _sources(d, d.ends_with("tinyusb")), []), build_dir)
		problem = _compile(prefix, core_jobs, { "c": setup.c + include.call(setup.include + setup.more), "cxx": setup.cxx + include.call(setup.include + setup.more) }, build_dir)
		if problem: return _failed(problem)
		if core_jobs or not FileAccess.file_exists(archive):
			if FileAccess.file_exists(archive): DirAccess.remove_absolute(archive)
			var packed := _run_tool(prefix + "ar", ["rcs", archive] + core, build_dir)
			if not packed.ok: return _failed(packed.log)
		objects.append(archive)
	var linked := _run_tool(prefix + "g++", setup.link + [object] + objects + setup.end + ["-o", elf], build_dir, "main%d" % target)
	if not linked.ok: return _failed(made.log + linked.log, errors)
	var log: String = made.log + linked.log
	if family(chip) == "avr":
		var room: Dictionary = AvrChips.ALL[chip]
		var size := _avr_size(_run_tool(prefix + "size", ["-A", elf], build_dir).log)
		log += "%d of %d bytes of flash, %d of %d bytes of RAM" % [size[0], room.flash, size[1], room.ram]
		if size[0] > room.flash or size[1] > room.ram: return _failed("The program is too big: " + log, errors)
	return { "ok": true, "elf": elf, "log": log, "errors": errors }

static func _avr_size(table: String) -> Array:
	var size := {}
	for line in table.split("\n"):
		var words := line.split(" ", false)
		if words.size() == 3 and words[0].begins_with("."): size[words[0]] = words[1].to_int()
	return [size.get(".text", 0) + size.get(".data", 0), size.get(".data", 0) + size.get(".bss", 0) + size.get(".noinit", 0)]

## What the Arduino IDE does to a sketch: functions may be used before they are written.
static func _sketch(code: String) -> String:
	var plain := code
	for m in RegEx.create_from_string("//[^\\n]*|/\\*[\\s\\S]*?\\*/|\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])+'").search_all(code):
		var blank := ""
		for c in m.get_string(): blank += "\n" if c == "\n" else " "
		plain = plain.substr(0, m.get_start()) + blank + plain.substr(m.get_end())
	var first := -1
	var declared := ""
	for m in RegEx.create_from_string("(?m)^((?:[A-Za-z_][\\w:<>,]*[\\s*&]+)+)([A-Za-z_]\\w*)\\s*\\(([^;{}()=]*)\\)\\s*\\{").search_all(plain):
		if m.get_string(1).get_slice(" ", 0).strip_edges() in ["else", "return", "template", "class", "struct", "new"]: continue
		if first < 0: first = m.get_start()
		if m.get_string(2) not in ["setup", "loop"]: declared += "%s%s(%s);\n" % [m.get_string(1).replace("\n", " "), m.get_string(2), m.get_string(3).replace("\n", " ")]
	var head := "#include \"Arduino.h\"\n#line 1 \"sketch.ino\"\n"
	if declared == "": return head + code
	return head + code.substr(0, first) + "\n" + declared + "#line %d \"sketch.ino\"\n" % (code.count("\n", 0, first) + 1) + code.substr(first)

## The libraries whose headers the code uses, and those that they use: [{ include: folders, sources }].
func _libraries_for(code: String, roots: Array) -> Array:
	var all := {}             # header -> library
	for root in roots + [sdk_dir().path_join("arduino/libraries")]:
		for name in _subdirs(root):
			var base: String = root.path_join(name)
			var whole := DirAccess.dir_exists_absolute(base.path_join("src"))
			if whole: base = base.path_join("src")
			var lib := { "include": [base] + ([base.path_join("utility")] if DirAccess.dir_exists_absolute(base.path_join("utility")) else []),
				"sources": _sources(base, true) if whole else _sources(base, false) + _sources(base.path_join("utility"), false) }
			for header in _files_ext(base, [".h", ".hpp"]): all[header] = lib
	var used := []
	var texts := [code]
	var rx := RegEx.create_from_string("(?m)^\\s*#\\s*include\\s*[<\"]([^>\"]+)[>\"]")
	while texts:
		for m in rx.search_all(texts.pop_back()):
			var lib = all.get(m.get_string(1))
			if lib == null or lib in used: continue
			used.append(lib)
			for folder in lib.include:
				for file in _files_ext(folder, [".h", ".hpp", ".cpp", ".c"]): texts.append(FileAccess.get_file_as_string(folder.path_join(file)))
	return used

func _sources(folder: String, deep: bool) -> Array:
	var out := _files_ext(folder, [".c", ".cpp", ".S"]).map(func(n): return folder.path_join(n))
	if deep: for d in _subdirs(folder): out.append_array(_sources(folder.path_join(d), true))
	return out

## Adds the sources that are newer than their object to `jobs`, and all objects to `objects`.
static func _add_jobs(jobs: Array, objects: Array, sources: Array, build_dir: String) -> void:
	for source: String in sources:
		var object := build_dir.path_join("%s_%s.o" % [source.get_file(), source.md5_text().left(8)])
		objects.append(object)
		var newest := FileAccess.get_modified_time(source)
		for file in DirAccess.get_files_at(source.get_base_dir()): if file.get_extension() in ["h", "hpp"]: newest = maxi(newest, FileAccess.get_modified_time(source.get_base_dir().path_join(file)))
		if not FileAccess.file_exists(object) or FileAccess.get_modified_time(object) < newest: jobs.append([source, object])

## Compiles several files at the same time. Returns what went wrong.
func _compile(prefix: String, jobs: Array, flags: Dictionary, build_dir: String) -> String:
	var waiting := jobs.duplicate()
	var problems := []
	var lock := Mutex.new()
	var work := func(worker: int) -> void:
		while true:
			lock.lock()
			var job = waiting.pop_back() if problems.is_empty() else null
			lock.unlock()
			if job == null: return
			var cxx: bool = job[0].ends_with(".cpp")
			var result := _run_tool(prefix + ("g++" if cxx else "gcc"), flags["cxx" if cxx else "c"] + ["-w", "-c", job[0], "-o", job[1]], build_dir, "worker%d" % worker)
			if result.ok: continue
			lock.lock()
			problems.append("%s:\n%s" % [job[0].get_file(), result.log])
			lock.unlock()
	var threads := []
	for i in mini(WORKERS, jobs.size()):
		threads.append(Thread.new())
		threads[i].start(work.bind(i))
	for t: Thread in threads: t.wait_to_finish()
	return problems[0] if problems else ""

func _parse_errors(log: String) -> Dictionary:
	var errs: Dictionary = {}
	var rx := RegEx.new()
	rx.compile("(?:main\\d*\\.\\w+|sketch\\.ino):(\\d+):\\d*:? ?([^\n]*)")
	for m in rx.search_all(log):
		var ln := m.get_string(1).to_int()
		if not errs.has(ln):
			errs[ln] = m.get_string(2)
	return errs

class_name LogicAnalyser
extends Window
## Records when wires of the running circuit change (engines/api/logic.c), and reads I2C, SPI, serial data and CAN from it.

const LINES := 16
const SHOWN := 5000          ## rows of the list

var host: PartHost
var sheet: Sheet
var pins: Array[Pin] = []    ## one on each wire that is recorded
var _names := []             # of the recorded wires, while they are recorded
var _armed: EmuClient = null
var _session := -1

func _ready() -> void:
	%List.set_column_title(0, "Time")
	%List.set_column_title(1, "Decoder")
	%List.set_column_title(2, "Content")
	for i in 2:
		%List.set_column_expand(i, false)
		%List.set_column_custom_minimum_width(i, 110)
	%View.message = "Click wires or pins on the schematic, then Record"
	visibility_changed.connect(_on_shown)
	_show_wires()

func open() -> void: popup()

func _on_shown() -> void:
	if host: host.watch_all(self, visible)
	set_process(visible)
	if not visible: _stop()

func probe(items: Array) -> void:
	if not visible or items.size() != 1: return
	if items[0] is Wire: for pin: Pin in sheet.pins(): if pin.net == items[0].net: return add(pin)
	if items[0] is PartNode and items[0].is_drawn_only() and items[0].pins: add(items[0].pins.values()[0])

func add(pin: Pin) -> void:
	_forget_lost()
	if pins.size() >= LINES or pins.any(func(p): return p.net == pin.net): return
	pins.append(pin)
	_show_wires()

func _forget_lost() -> void: pins.assign(pins.filter(func(p): return is_instance_valid(p) and p.is_inside_tree()))

func names() -> Array: return pins.map(func(p): return sheet.net_title(p.net))

func _show_wires() -> void:
	var all := names() if sheet else []
	%Wires.clear()
	for i in all.size():
		%Wires.add_item(all[i])
		%Wires.set_item_custom_fg_color(i, PlotView.COLORS[i % PlotView.COLORS.size()])
	var trigger: int = maxi(0, %Trigger.selected)
	%Trigger.clear()
	for t in ["None"] + all: %Trigger.add_item(t)
	%Trigger.select(trigger if trigger <= all.size() else 0)
	for row: DecoderRow in %Decoders.get_children(): row.show_wires(all)

func _on_wire_removed(index: int) -> void:
	pins.remove_at(index)
	_show_wires()

func _on_clear() -> void:
	pins.clear()
	%View.lines = []
	%View.decoded = []
	%View.queue_redraw()
	_show_wires()
	_fill_list()

func add_decoder(kind := "I2C") -> DecoderRow:
	var row: DecoderRow = preload("res://instruments/decoder_row.tscn").instantiate()
	%Decoders.add_child(row)
	row.choose(kind)
	row.show_wires(names() if sheet else [])
	row.changed.connect(_decode)
	row.removed.connect(func():
		row.free()
		_decode())
	_decode()
	return row

# ---- Recording ----
func _on_run() -> void:
	if _armed: return _stop()
	_forget_lost()
	_show_wires()
	var emu: EmuClient = null
	var nets := []
	var left_out := []
	var kept: Array[Pin] = []
	for p in pins:
		var at := host.probe(p.node)
		if at.is_empty() or (emu and at[0] != emu): left_out.append(sheet.net_title(p.net))
		else:
			emu = at[0]
			nets.append(at[1])
			kept.append(p)
	if not emu:
		%State.text = "Nothing to record"
		return
	var length := Quantity.read(%Length.text, "s")
	var trigger: Pin = pins[%Trigger.selected - 1] if %Trigger.selected > 0 else null
	if not emu.start_logic(length * 1e6, kept.find(trigger), [-1, 1, 0][%Edge.selected], Quantity.read(%Level.text, "V"), nets):
		%State.text = "Record: a time like 20 ms"
		return
	_armed = emu
	_session = emu.session
	_names = kept.map(func(p): return sheet.net_title(p.net))
	%Run.text = "Stop"
	%State.text = "Left out: " + ", ".join(left_out) if left_out else "Waiting for the trigger" if trigger else "Recording"

func _process(_dt: float) -> void:
	if not _armed: return
	if not _armed.is_open or _armed.session != _session: return _stop()
	var got := _armed.read_logic()
	if got: _show(got)

func _stop() -> void:
	if not _armed: return
	var got := _armed.read_logic(true) if _armed.is_open and _armed.session == _session else {}
	_show(got)

func _show(got: Dictionary) -> void:
	_armed = null
	%Run.text = "Record"
	%State.text = "%d changes" % (got.times.size() - 1) if got else "Stopped"
	if got.is_empty(): return
	var lines := []
	var times: PackedFloat64Array = got.times
	var bits: PackedInt32Array = got.bits
	for i in _names.size(): lines.append({ "name": _names[i], "first": bits[0] >> i & 1, "times": PackedFloat64Array(), "color": PlotView.COLORS[i % PlotView.COLORS.size()] })
	for k in range(1, times.size()):
		var changed := bits[k] ^ bits[k - 1]
		for i in lines.size(): if changed >> i & 1: lines[i].times.append(times[k])
	var view: LogicView = %View
	view.lines = lines
	view.ends = Vector2(times[0], maxf(got.end, times[0] + 0.01))
	view.hit = got.hit if got.hit >= 0 and %Trigger.selected > 0 else NAN
	view.rulers = [NAN, NAN]
	view.show_all()
	_on_ruled()
	_decode()

# ---- Decoding ----
func _decode() -> void:
	var view: LogicView = %View
	view.decoded = []
	for row: DecoderRow in %Decoders.get_children():
		if view.lines.is_empty(): break
		var wires := row.wires().map(func(i): return _recorded(i))
		view.decoded.append({ "name": row.kind(), "items": LogicDecoder.decode(row.kind(), wires, row.setting(), view.ends.y) })
	view.queue_redraw()
	_fill_list()

## The wires of the list may have changed since the recording.
func _recorded(index: int) -> Variant:
	if index < 0 or index >= pins.size(): return null
	var title := sheet.net_title(pins[index].net)
	for l in %View.lines: if l.name == title: return l
	return null

func _rows() -> Array:
	var out := []
	var word: String = %Search.text.to_lower()
	for d in %View.decoded: for it in d.items: if not word or word in it.text.to_lower(): out.append([it.from, d.name, it])
	out.sort_custom(func(a, b): return a[0] < b[0])
	return out

func _fill_list() -> void:
	%List.clear()
	var root: TreeItem = %List.create_item()
	var rows := _rows()
	for r in rows.slice(0, SHOWN):
		var item: TreeItem = %List.create_item(root)
		item.set_text(0, Quantity.text((r[0] - %View.zero()) * 1e-6, "s"))
		item.set_text(1, r[1])
		item.set_text(2, r[2].text)
		item.set_metadata(0, r[2])
		if r[2].bad: item.set_custom_color(2, Color("c00000"))
	if rows.size() > SHOWN: %List.create_item(root).set_text(2, "%d more: search, or Copy for all" % (rows.size() - SHOWN))

func _on_item() -> void:
	var it = %List.get_selected().get_metadata(0)
	if it: %View.look_at(it.from, it.to)

func _on_copy() -> void:
	DisplayServer.clipboard_set("\n".join(["Time (s)\tDecoder\tContent"] + _rows().map(func(r): return "%.9f\t%s\t%s" % [(r[0] - %View.zero()) * 1e-6, r[1], r[2].text])))

func _on_ruled() -> void:
	var a: float = %View.rulers[0]
	var b: float = %View.rulers[1]
	if is_nan(a) and is_nan(b): return
	var at := func(t: float) -> String: return "-" if is_nan(t) else Quantity.text((t - %View.zero()) * 1e-6, "s")
	%Rulers.text = "A %s   B %s" % [at.call(a), at.call(b)] + ("   B - A %s   %s" % [Quantity.text((b - a) * 1e-6, "s"), Quantity.text(1e6 / absf(b - a), "Hz")] if absf(b - a) > 0 else "")

func _on_window_input(event: InputEvent) -> void: if event.is_action_pressed("ui_cancel"): hide()

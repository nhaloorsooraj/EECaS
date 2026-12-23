class_name LogicDecoder
## Reads bytes and frames from the levels of wires. Input for each function: edges, one for each wire, as { first, times }: `first` is the
## level at the start, and every time in `times` changes it. Output: [{ from, to, text, bad, frame }], times in microseconds.

const KINDS := { "I2C": ["SCL", "SDA"], "SPI": ["SCK", "MOSI", "MISO", "CS"], "Serial": ["Data"], "CAN": ["Data"] }
## Names of wires that often carry the signal.
const NAMES := { "SCL": ["SCL"], "SDA": ["SDA"], "SCK": ["SCK", "SCLK", "CLK"], "MOSI": ["MOSI", "COPI", "SDI", "DIN", "SI"], "MISO": ["MISO", "CIPO", "SDO", "DOUT", "SO"], "CS": ["CS", "SS", "NSS", "CE"], "Data": ["TX", "RX", "DATA"], "CAN": ["CAN", "CTX", "CRX", "TX", "RX"] }
const BAUDS := [300, 600, 1200, 2400, 4800, 9600, 14400, 19200, 28800, 31250, 38400, 57600, 76800, 115200, 230400, 250000, 460800, 500000, 921600, 1000000, 2000000]
const CAN_SPEEDS := [10000, 20000, 33333, 50000, 62500, 83333, 100000, 125000, 250000, 500000, 800000, 1000000]

static func level_at(line: Dictionary, t: float) -> int: return (line.first + line.times.bsearch(t, false)) & 1

static func item(from: float, to: float, text: String, bad := false, frame := false) -> Dictionary: return { "from": from, "to": to, "text": text, "bad": bad, "frame": frame }

static func decode(kind: String, lines: Array, setting: String, end: float) -> Array:
	match kind:
		"I2C": return i2c(lines[0], lines[1]) if lines[0] and lines[1] else []
		"SPI": return spi(lines[0], lines[1], lines[2], lines[3], setting.to_int(), end) if lines[0] and (lines[1] or lines[2]) else []
		"Serial": return serial(lines[0], setting, end) if lines[0] else []
		"CAN": return can(lines[0], setting, end) if lines[0] else []
	return []

static func i2c(scl: Dictionary, sda: Dictionary) -> Array:
	var out := []
	var c: PackedFloat64Array = scl.times
	var d: PackedFloat64Array = sda.times
	var i := 0
	var k := 0
	var clock: int = scl.first
	var data: int = sda.first
	var bits := -1          # not in a transfer
	var value := 0
	var from := 0.0
	var address := false
	while i < c.size() or k < d.size():
		if k >= d.size() or (i < c.size() and c[i] <= d[k]):
			clock ^= 1
			if clock and bits >= 0:
				if bits == 0: from = c[i]
				if bits < 8: value = value << 1 | data
				else:
					var ack := " ACK" if data == 0 else " NACK"
					if address: out.append(item(from, c[i], "%s 0x%02X%s" % ["Read" if value & 1 else "Write", value >> 1, ack], data == 1))
					else: out.append(item(from, c[i], "0x%02X%s" % [value, ack]))
					address = false
					value = 0
					bits = -1
				bits += 1
			i += 1
		else:
			data ^= 1
			if clock:
				if data == 0:
					out.append(item(d[k], d[k], "Start" if bits < 0 else "Start again", false, true))
					bits = 0
					value = 0
					address = true
				else:
					if bits >= 0: out.append(item(d[k], d[k], "Stop", false, true))
					bits = -1
			k += 1
	return out

static func spi(sck: Dictionary, mosi, miso, cs, mode: int, end: float) -> Array:
	var out := []
	var rising := mode in [0, 3]          # where the bits are read
	var bits := 0
	var sent := 0
	var got := 0
	var from := 0.0
	var gaps := sck.times as PackedFloat64Array
	var level: int = sck.first
	var select := 0
	for t in gaps:
		level ^= 1
		if cs:
			while select < cs.times.size() and cs.times[select] <= t:
				var low: bool = (cs.first + select + 1) & 1 == 0
				if bits: out.append(item(from, cs.times[select], "%d bits" % bits, true))
				out.append(item(cs.times[select], cs.times[select], "Select" if low else "Release", false, true))
				bits = 0
				select += 1
			if level_at(cs, t): continue
		if (level == 1) != rising: continue
		if bits == 0: from = t
		if mosi: sent = sent << 1 | level_at(mosi, t - 1e-6)
		if miso: got = got << 1 | level_at(miso, t - 1e-6)
		bits += 1
		if bits < 8: continue
		out.append(item(from, t, ("0x%02X" % sent if mosi else "") + ("  <  0x%02X" % got if miso else "")))
		bits = 0
		sent = 0
		got = 0
	while cs and select < cs.times.size() and cs.times[select] <= end:
		out.append(item(cs.times[select], cs.times[select], "Select" if (cs.first + select + 1) & 1 == 0 else "Release", false, true))
		select += 1
	return out

## The length of a bit in microseconds, from a number in the settings, or else the usual speed that fits the shortest pulse.
static func bit_time(line: Dictionary, setting: String, usual: Array) -> float:
	var given := Quantity.read(setting.get_slice(" ", 0), "") if setting and setting[0].is_valid_int() else NAN
	if given > 0: return 1e6 / given
	var shortest := INF
	for i in range(1, line.times.size()): shortest = minf(shortest, line.times[i] - line.times[i - 1])
	var best: float = usual[0]
	for b in usual: if absf(log(b * shortest / 1e6)) < absf(log(best * shortest / 1e6)): best = b
	return 1e6 / best

## `setting`: "auto", "9600", "115200 7E1".
static func serial(line: Dictionary, setting: String, end: float) -> Array:
	var out := []
	if line.times.is_empty(): return out
	var bit := bit_time(line, setting, BAUDS)
	var form := setting.get_slice(" ", 1).to_upper() if " " in setting else "8N1"
	var count := clampi(form.left(1).to_int(), 5, 9)
	var parity := form.substr(1, 1)
	var free_at := -INF
	for i in line.times.size():
		var t: float = line.times[i]
		if t < free_at or (line.first + i + 1) & 1: continue          # a start bit falls
		var stop := t + bit * (count + 1.5 + int(parity != "N"))
		if stop > end: break
		var value := 0
		var ones := 0
		for k in count:
			var one := level_at(line, t + bit * (k + 1.5))
			value |= one << k
			ones += one
		var wrong := parity != "N" and (ones + level_at(line, t + bit * (count + 1.5))) & 1 != int(parity == "O")
		var broken := level_at(line, stop) == 0
		var sign = char(value) if value >= 33 and value < 127 else { 10: "LF", 13: "CR", 32: "space" }.get(value, "")
		out.append(item(t, stop, "0x%02X %s" % [value, sign] + (" parity" if wrong else "") + (" no stop bit" if broken else ""), wrong or broken))
		free_at = stop
	return out

## The dominant level is the one that the bus leaves for a short time only, so CANH, CANL, TX and RX can all be read.
static func can(line: Dictionary, setting: String, end: float) -> Array:
	var out := []
	var times: PackedFloat64Array = line.times
	if times.is_empty(): return out
	var bit := bit_time(line, setting, CAN_SPEEDS)
	var longest := times[0]
	var idle: int = line.first
	for i in times.size():
		var lasts: float = (times[i + 1] if i + 1 < times.size() else end) - times[i]
		if lasts > longest:
			longest = lasts
			idle = (line.first + i + 1) & 1
	var free_at := -INF
	var lost := true          # as at the begin, which may be inside a frame: the next one comes after a quiet bus
	for i in times.size():
		if times[i] < free_at or (line.first + i + 1) & 1 == idle: continue
		if i and lost and times[i] - times[i - 1] < bit * 6: continue
		var frame := _can_frame(line, times[i], bit, idle, end)
		if frame.is_empty(): break
		out.append_array(frame.items)
		free_at = frame.end
		lost = frame.has("lost")
	return out

static func _can_frame(line: Dictionary, start: float, bit: float, idle: int, end: float) -> Dictionary:
	var bits := PackedByteArray()
	var at := PackedFloat64Array()        # where each of them begins
	var origin := start                   # the last edge: the clocks of sender and reader may differ a little
	var steps := 0
	var same := 0
	var last := 1
	var need := 0
	var from := start
	while true:
		var t := origin + bit * steps
		if t + bit > end: return {}
		var next: int = line.times.bsearch(t + bit * 0.5, true)
		var level := int(level_at(line, t + bit * 0.7) == idle)
		if level != last and next < line.times.size() + 1:
			var edge: int = line.times.bsearch(t + bit * 0.5, true) - 1
			if edge >= 0 and absf(line.times[edge] - t) < bit * 0.45:
				origin = line.times[edge]
				steps = 0
		steps += 1
		if same == 5:                     # a stuff bit
			if level == last: return { "lost": true, "end": t + bit, "items": [item(from, t + bit, "Error frame", true, true)] }
			same = 1
			last = level
			continue
		if need and bits.size() == need: break
		bits.append(level)
		at.append(t)
		same = same + 1 if level == last else 1
		last = level
		if not need:
			var head := 39 if bits.size() > 13 and bits[13] else 19
			if bits.size() >= head and bits.size() >= 19:
				var remote: int = bits[32] if head == 39 else bits[12]
				need = head + 15 + (0 if remote else 8 * mini(8, _number(bits, head - 4, 4)))
	at.append(origin + bit * (steps - 1))
	var extended := bits[13] == 1
	var head := 39 if extended else 19
	var id := _number(bits, 1, 11)
	if extended: id = id << 18 | _number(bits, 14, 18)
	var length := _number(bits, head - 4, 4)
	var out := [item(from, at[head - 5], ("ID 0x%08X" if extended else "ID 0x%03X") % id + (" remote" if (bits[32] if extended else bits[12]) else ""), false, true), item(at[head - 4], at[head], "%d bytes" % length)]
	for k in range(head, need - 15, 8): out.append(item(at[k], at[k + 8], "0x%02X" % _number(bits, k, 8)))
	var crc := 0
	for k in need - 15:
		var flip := bits[k] != (crc >> 14 & 1)
		crc = crc << 1 & 0x7fff
		if flip: crc ^= 0x4599
	var good := crc == _number(bits, need - 15, 15)
	out.append(item(at[need - 15], at[need], "CRC" if good else "CRC wrong", not good))
	var answer: float = at[need] + bit        # behind the delimiter
	var answered := level_at(line, answer + bit * 0.6) != idle
	out.append(item(answer, answer + bit, "ACK" if answered else "no ACK", not answered))
	return { "end": answer + bit * (9 if answered else 8), "items": out }

static func _number(bits: PackedByteArray, from: int, count: int) -> int:
	var n := 0
	for i in count: n = n << 1 | bits[from + i]
	return n

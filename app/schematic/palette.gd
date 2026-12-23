class_name Palette
## Colours used by the few things that are drawn by code (pins, wires, junctions).

const FONT := preload("res://fonts/Symbol.otf")
const STROKE := Color("840000")
const PIN_NAME := Color("006464")
const PIN_NUMBER := Color("a00000")
const PIN_NAME_ON_DARK := Color("ffffff")
const PAD := Color("e3b34c")
const IDLE := Color("009600")
const HIGH := Color("e00000")
const LOW := Color("0040e0")
const SHORTED := Color("d000c8")

static func net(volts: float, shorted: bool) -> Color:
	if shorted: return SHORTED if Time.get_ticks_msec() % 400 < 200 else STROKE
	if is_nan(volts): return IDLE
	return HIGH if volts > 1.65 else LOW

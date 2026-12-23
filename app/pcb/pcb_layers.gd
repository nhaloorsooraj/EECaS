class_name PcbLayers
## The layers of a board. Copper layers are bits, so that a set of them is a number: 1 front, 2 back, 4 the first inner one, 8 the second...
## The others have KiCad's names.

const MOST := 32
const EVERY := (1 << MOST) - 1
const FRONT := 1
const BACK := 2

## As in KiCad's own color theme.
const FRONT_COLOR := Color("c83434")
const BACK_COLOR := Color("4d7fc4")
const INNER_COLORS := [Color("7fc87f"), Color("ce7d2c"), Color("4fcbcb"), Color("db628b"), Color("a7a5c6"), Color("28ccd9"), Color("e8b2a7"), Color("f2eda1"), Color("8dcb81"), Color("ed7c33"),
	Color("5bc3eb"), Color("f76f8e"), Color("a7a5c6"), Color("28ccd9"), Color("e8b2a7"), Color("f2eda1")]
## name -> [title, color, shown at the start]. The order is that of the panel.
const OTHERS := {
	"F.SilkS": ["Front silkscreen", Color("f2eda1"), true], "B.SilkS": ["Back silkscreen", Color("e8b2a7"), true],
	"F.Mask": ["Front mask", Color(0.85, 0.39, 1, 0.4), false], "B.Mask": ["Back mask", Color(0.01, 1, 0.93, 0.4), false],
	"F.Paste": ["Front paste", Color(0.71, 0.63, 0.6, 0.9), false], "B.Paste": ["Back paste", Color(0, 0.76, 0.76, 0.9), false],
	"F.Adhes": ["Front glue", Color("840084"), false], "B.Adhes": ["Back glue", Color("000084"), false],
	"F.CrtYd": ["Front courtyard", Color("ff26e2"), false], "B.CrtYd": ["Back courtyard", Color("26e9ff"), false],
	"F.Fab": ["Front assembly", Color("afafaf"), false], "B.Fab": ["Back assembly", Color("585d84"), false],
	"Edge.Cuts": ["Edge of the board", Color("d0d2cd"), true], "Margin": ["Margin", Color("ff26e2"), false],
	"Dwgs.User": ["Drawings", Color("c2c2c2"), true], "Cmts.User": ["Comments", Color("5994dc"), true],
	"Eco1.User": ["Eco 1", Color("b4dbd2"), false], "Eco2.User": ["Eco 2", Color("d8c852"), false] }

## A set with this many copper layers.
static func with(count: int) -> int: return FRONT | BACK | ((1 << count) - 4 if count > 2 else 0)

static func count(layers: int) -> int: return list(layers).size()

## The single layers of a set, from the front to the back.
static func list(layers: int) -> Array:
	var out := []
	if layers & FRONT: out.append(FRONT)
	for i in range(2, MOST): if layers & (1 << i): out.append(1 << i)
	if layers & BACK: out.append(BACK)
	return out

## The same copper of a part that is turned over.
static func turned(layers: int) -> int: return layers & ~(FRONT | BACK) | (BACK if layers & FRONT else 0) | (FRONT if layers & BACK else 0)

## The copper between two layers of a board, with both of them.
static func between(a: int, b: int, all: int) -> int:
	var stack := list(all)
	var ends := [stack.find(a), stack.find(b)]
	ends.sort()
	var out := 0
	for i in range(maxi(ends[0], 0), ends[1] + 1): out |= stack[i]
	return out

static func bit(name: String) -> int:
	match name:
		"F.Cu": return FRONT
		"B.Cu": return BACK
	return 1 << (name.trim_prefix("In").to_int() + 1) if name.begins_with("In") and name.ends_with(".Cu") else 0

static func name_of(layer: int) -> String:
	match layer:
		FRONT: return "F.Cu"
		BACK: return "B.Cu"
	return "In%d.Cu" % (_index(layer) - 1)

static func title(layer: int) -> String:
	match layer:
		FRONT: return "Front copper"
		BACK: return "Back copper"
	return "Inner copper %d" % (_index(layer) - 1)

## Of any layer, by its name.
static func color_of(name: String) -> Color: return OTHERS[name][1] if OTHERS.has(name) else color(bit(name)) if bit(name) else Color.GRAY

static func color(layer: int) -> Color:
	match layer:
		FRONT: return FRONT_COLOR
		BACK: return BACK_COLOR
	return INNER_COLORS[(_index(layer) - 2) % INNER_COLORS.size()]

static func _index(layer: int) -> int:
	var i := 0
	while layer >> (i + 1): i += 1
	return i

## The same layer seen from the other side of the board.
static func other_side(name: String) -> String:
	return "B" + name.substr(1) if name.begins_with("F.") else "F" + name.substr(1) if name.begins_with("B.") else name

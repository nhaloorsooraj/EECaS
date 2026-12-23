class_name StrokeFont
## Texts on the board, made of lines with KiCad's letters. Sizes and places are as in KiCad's common/font/stroke_font.cpp and font.cpp.

const UNIT := 1.0 / 21
const INTERLINE := 1.68 * 0.9583
const TILT := 0.125             ## of italic letters
const BOX := 1.17               ## height of the box of one line, for how the text lies around its place

static var _glyphs := {}      # letter -> [width, lines]

## The lines of a text around (0, 0), as PackedVector2Arrays. `align` is -1, 0 or 1 to the left or top, middle, right or bottom.
static func lines(text: String, size: Vector2, align := Vector2.ZERO, italic := false) -> Array:
	var out := []
	var rows := text.split("\n")
	var height := size.y * (BOX + (rows.size() - 1) * INTERLINE)
	for r in rows.size():
		var base := size.y * (1 + r * INTERLINE) - height * (align.y + 1) / 2
		var x := -(width(rows[r]) * size.x) * (align.x + 1) / 2
		for letter in rows[r]:
			var glyph := _glyph(letter)
			for line in glyph[1]: out.append(Transform2D(Vector2(size.x, 0), Vector2(-TILT * size.x if italic else 0.0, size.y), Vector2(x, base)) * line)
			x += glyph[0] * size.x
	return out

static func width(row: String) -> float:
	var sum := 0.0
	for letter in row: sum += _glyph(letter)[0]
	return sum - 0.2 if row else 0.0

static func _glyph(letter: String) -> Array:
	if not _glyphs.has(letter): _glyphs[letter] = _read(letter.unicode_at(0))
	return _glyphs[letter]

## Two letters are a point, counted from R. The first two are where the letter starts and ends, " R" lifts the pen.
static func _read(code: int) -> Array:
	var data := ""
	for part in Newstroke.TABLE: if code >= part[0] and code < part[0] + part[1].size(): data = part[1][code - part[0]]
	if data == "": return _read(63)      # "?"
	var start := data.unicode_at(0) - 82
	var strokes := [PackedVector2Array()]
	var right := (data.unicode_at(1) - 82 - start) * UNIT
	for i in range(2, data.length() - 1, 2):
		if data.substr(i, 2) == " R": strokes.append(PackedVector2Array())
		else: strokes[-1].append(Vector2(data.unicode_at(i) - 82 - start, data.unicode_at(i + 1) - 90) * UNIT)
	return [right, strokes.filter(func(s): return not s.is_empty())]

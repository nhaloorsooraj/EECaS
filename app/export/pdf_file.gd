class_name PdfFile
## Writes sheets as one PDF. Letters are outlines, with the text invisibly over them so that it can be searched and copied.

const POINTS := 72 / 25.4 / SymbolLibrary.MM        # for a unit of the drawing

var _objects: Array[PackedByteArray] = []
var _letters := {}         # key -> number of its object

static func bytes(plots: Array) -> PackedByteArray: return PdfFile.new()._write(plots)

func _write(plots: Array) -> PackedByteArray:
	for i in 3: _objects.append(PackedByteArray())
	_objects[2] = "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>".to_ascii_buffer()
	var pages := plots.map(_page)
	_objects[0] = "<</Type/Catalog/Pages 2 0 R>>".to_ascii_buffer()
	_objects[1] = ("<</Type/Pages/Count %d/Kids[%s]>>" % [pages.size(), " ".join(pages.map(func(p): return "%d 0 R" % p))]).to_ascii_buffer()
	var out := "%PDF-1.5\n".to_ascii_buffer()
	out.append_array([0x25, 0xe2, 0xe3, 0xcf, 0xd3, 0x0a])        # tells programs that it is not text
	var starts := []
	for i in _objects.size():
		starts.append(out.size())
		out.append_array(("%d 0 obj\n" % (i + 1)).to_ascii_buffer())
		out.append_array(_objects[i])
		out.append_array("\nendobj\n".to_ascii_buffer())
	var table := out.size()
	out.append_array(("xref\n0 %d\n0000000000 65535 f \n%strailer\n<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF\n" % [starts.size() + 1, "".join(starts.map(func(s): return "%010d 00000 n \n" % s)), starts.size() + 1, table]).to_ascii_buffer())
	return out

func _stream(head: String, data: PackedByteArray) -> int:
	var packed := data.compress(FileAccess.COMPRESSION_DEFLATE)
	var object := ("<<%s/Filter/FlateDecode/Length %d>>\nstream\n" % [head, packed.size()]).to_ascii_buffer()
	object.append_array(packed)
	object.append_array("\nendstream".to_ascii_buffer())
	_objects.append(object)
	return _objects.size()

func _letter(key: String) -> int:
	if not _letters.has(key):
		var way := " ".join(SheetPlot.glyphs[key].map(func(s): return " ".join(s.slice(1).map(func(p): return "%s %s" % [String.num(p.x, 4), String.num(p.y, 4)])) + " " + s[0].to_lower()))
		_letters[key] = _stream("/Type/XObject/Subtype/Form/BBox[-2 -3 4 3]", (way + " f").to_ascii_buffer())
	return _letters[key]

func _page(plot: SheetPlot) -> int:
	var things := {}         # name -> object
	var out := PackedStringArray(["%s 0 0 %s 0 %s cm 1 J 1 j" % [_n(POINTS), _n(-POINTS), _n(plot.size.y * POINTS)]])
	for m in plot.marks:
		match m.kind:
			"path":
				for l in m.pts: out.append(" ".join(range(l.size()).map(func(i): return "%s %s" % [_n(l[i].x), _n(l[i].y)] + (" l" if i else " m"))) + (" h" if l.size() > 2 and l[0] == l[-1] else ""))
				if m.stroke.a > 0: out.append("%s RG %s w" % [_color(m.stroke), _n(m.width)])
				if m.fill.a > 0: out.append("%s rg" % _color(m.fill))
				out.append("B" if m.fill.a > 0 and m.stroke.a > 0 else "f" if m.fill.a > 0 else "S" if m.stroke.a > 0 else "n")
			"text":
				out.append("%s rg" % _color(m.color))
				for g in m.glyphs:
					things[g[0]] = _letter(g[0])
					out.append("q %s cm /%s Do Q" % [_matrix(g[1]), g[0]])
				var plain := ""
				for c in m.text: plain += "\\%03o" % c.unicode_at(0) if c.unicode_at(0) < 256 else "?"
				out.append("BT 3 Tr /F1 %d Tf %s Tm (%s) Tj ET" % [m.size, _matrix(m.place * Transform2D.FLIP_Y), plain])
			"image":
				var image: Image = m.image.duplicate()
				if image.is_compressed(): image.decompress()
				image.convert(Image.FORMAT_RGBA8)
				var data := image.get_data()
				var rgb := PackedByteArray()
				rgb.resize(data.size() / 4 * 3)
				var alpha := PackedByteArray()
				alpha.resize(data.size() / 4)
				for i in alpha.size():
					for k in 3: rgb[i * 3 + k] = data[i * 4 + k]
					alpha[i] = data[i * 4 + 3]
				var head := "/Type/XObject/Subtype/Image/Width %d/Height %d/BitsPerComponent 8" % [image.get_width(), image.get_height()]
				var mask := _stream(head + "/ColorSpace/DeviceGray", alpha)
				var name := "I%d" % _objects.size()
				things[name] = _stream(head + "/ColorSpace/DeviceRGB/SMask %d 0 R" % mask, rgb)
				out.append("q %s cm /%s Do Q" % [_matrix(m.place * Transform2D(Vector2.RIGHT, Vector2.UP, Vector2.DOWN)), name])
	var content := _stream("", "\n".join(out).to_ascii_buffer())
	_objects.append(("<</Type/Page/Parent 2 0 R/MediaBox[0 0 %s %s]/Contents %d 0 R/Resources<</Font<</F1 3 0 R>>/XObject<<%s>>>>>>" % [_n(plot.size.x * POINTS), _n(plot.size.y * POINTS), content,
		"".join(things.keys().map(func(k): return "/%s %d 0 R" % [k, things[k]]))]).to_ascii_buffer())
	return _objects.size()

static func _n(v: float) -> String: return String.num(v, 4)
## Half transparent colors are mixed with the white of the paper.
static func _color(c: Color) -> String:
	var mixed := Color.WHITE.lerp(Color(c, 1), c.a)
	return "%s %s %s" % [_n(mixed.r), _n(mixed.g), _n(mixed.b)]
static func _matrix(t: Transform2D) -> String: return " ".join([t.x.x, t.x.y, t.y.x, t.y.y, t.origin.x, t.origin.y].map(_n))

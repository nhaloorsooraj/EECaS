class_name SvgFile
## Writes one sheet as SVG. Letters are outlines, so it looks the same everywhere.

static func text(plot: SheetPlot) -> String:
	var mm := plot.size / SheetPlot.MM
	var out := PackedStringArray(["<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" width=\"%smm\" height=\"%smm\" viewBox=\"0 0 %s %s\">" % [_n(mm.x), _n(mm.y), _n(plot.size.x), _n(plot.size.y)],
		"<title>%s</title>" % plot.title.xml_escape(true), "<rect width=\"100%\" height=\"100%\" fill=\"#fff\"/>", "<defs>"])
	var used := {}
	for m in plot.marks: if m.kind == "text": for g in m.glyphs: used[g[0]] = true
	for key in used: out.append("<path id=\"%s\" d=\"%s\"/>" % [key, _way(SheetPlot.glyphs[key])])
	out.append("</defs>\n<g stroke-linecap=\"round\" stroke-linejoin=\"round\">")
	for m in plot.marks:
		match m.kind:
			"path":
				var d := "".join(m.pts.map(func(l): return "M" + "L".join(Array(l).map(_p)) + ("Z" if l.size() > 2 and l[0] == l[-1] else "")))
				out.append("<path d=\"%s\" fill=\"%s\"%s stroke=\"%s\" stroke-width=\"%s\"/>" % [d, _color(m.fill), _alpha(m.fill), _color(m.stroke), _n(m.width)])
			"text":
				out.append("<g fill=\"%s\"><title>%s</title>" % [_color(m.color), m.text.xml_escape(true)])
				for g in m.glyphs: out.append("<use xlink:href=\"#%s\" transform=\"%s\"/>" % [g[0], _matrix(g[1])])
				out.append("</g>")
			"image": out.append("<image width=\"1\" height=\"1\" preserveAspectRatio=\"none\" transform=\"%s\" xlink:href=\"data:image/png;base64,%s\"/>" % [_matrix(m.place), Marshalls.raw_to_base64(m.image.save_png_to_buffer())])
	out.append("</g>\n</svg>\n")
	return "\n".join(out)

static func _n(v: float) -> String: return String.num(v, 3)
static func _p(p: Vector2) -> String: return "%s %s" % [_n(p.x), _n(p.y)]
static func _color(c: Color) -> String: return "#" + c.to_html(false) if c.a > 0 else "none"
static func _alpha(c: Color) -> String: return " fill-opacity=\"%s\"" % _n(c.a) if c.a > 0 and c.a < 1 else ""
static func _matrix(t: Transform2D) -> String: return "matrix(%s)" % " ".join([t.x.x, t.x.y, t.y.x, t.y.y, t.origin.x, t.origin.y].map(_n))
static func _way(outline: Array) -> String:
	return "".join(outline.map(func(s): return s[0] + " ".join(s.slice(1).map(func(p): return "%s %s" % [String.num(p.x, 4), String.num(p.y, 4)])))) + "Z"

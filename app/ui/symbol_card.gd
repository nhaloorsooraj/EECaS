class_name SymbolCard
extends Button
## One entry of the part list next to the drawing, with its symbol.

var entry := {}        ## see PartCatalog

func show_entry(of: Dictionary) -> void:
	entry = of
	var part := PartCatalog.show(of, %Preview)
	part.get_node("Reference").hide()
	part.get_node("Value").hide()
	for pin: Pin in part.pins.values():
		pin.connected = true
		pin.number = ""
	part.scale = Vector2.ONE * minf(1.0, minf(%Preview.size.x / part.part_size.x, %Preview.size.y / part.part_size.y))
	part.get_node("Pins").visible = part.scale.x > 0.6
	part.position = %Preview.size / 2
	%Title.text = of.name
	%Category.text = of.group
	tooltip_text = "%s\n%s\nRight-click for more" % [of.about if of.about else of.name, of.state]

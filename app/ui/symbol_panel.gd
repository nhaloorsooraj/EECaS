extends PanelContainer
## The quick way to a part: type, Enter. It searches every library, as the library manager does.

signal part_chosen(path: String)
signal new_requested
signal edit_requested(path: String)
signal library_requested

const CARD := preload("res://ui/symbol_card.tscn")
const MOST := 24        ## found parts that are shown
const EDIT := 1

var _asked: Dictionary       # the entry of the open menu

func _ready() -> void: _list.call_deferred()      # parts need a tree that is ready

## The parts changed.
func reload() -> void: _list()

func _list() -> void:
	%SearchTimer.stop()
	for c in %Cards.get_children(): c.free()
	var text: String = %Search.text
	var found := PartCatalog.find(text, PartCatalog.all() if text else PartCatalog.own())
	if text == "":
		var known := []
		for list in [["Placed last", PartCatalog.recent().slice(0, 5)], ["Favorites", PartCatalog.favourites()]]:
			if list[1].is_empty(): continue
			_add_title(list[0])
			for e in list[1]: _add_card(e)
			known += list[1]
		if known: _add_title("All your parts")
	for e in found.slice(0, MOST) if text else found: _add_card(e)
	%More.text = "%d more in the library" % (found.size() - MOST) if text and found.size() > MOST else "Open the library"
	%Nothing.visible = found.is_empty()

func _add_title(text: String) -> void:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"MutedLabel"
	%Cards.add_child(label)

func _add_card(entry: Dictionary) -> void:
	var card: SymbolCard = CARD.instantiate()
	%Cards.add_child(card)
	card.show_entry(entry)
	card.pressed.connect(_choose.bind(entry))
	card.gui_input.connect(_on_card_input.bind(entry))

func _choose(entry: Dictionary) -> void:
	var is_new := not entry.has("path")
	var path := PartCatalog.take(entry, self)
	if path == "": return OS.alert("Could not save %s" % PartFile.file_for(entry.name))
	part_chosen.emit(path)
	if is_new: _list.call_deferred()

func _on_card_input(event: InputEvent, entry: Dictionary) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT): return
	_asked = entry
	%Menu.set_item_text(0, "Not a favorite any more" if PartCatalog.is_favourite(entry) else "Add to the favorites")
	%Menu.set_item_disabled(EDIT, not entry.get("custom", false))
	%Menu.popup(Rect2i(Vector2i(get_screen_transform() * get_local_mouse_position()), Vector2i.ZERO))

func _on_menu(index: int) -> void:
	if index == EDIT: return edit_requested.emit(_asked.path)
	PartCatalog.set_favourite(_asked, not PartCatalog.is_favourite(_asked))
	_list()

func _on_shown() -> void:
	if not is_visible_in_tree(): return
	_list()
	%Search.grab_focus()
	%Search.select_all()

## Libraries that were not read yet, one in each frame.
func _process(_dt: float) -> void:
	if not is_visible_in_tree(): return
	var waiting := PartCatalog.unread()
	if waiting.is_empty(): return
	PartCatalog.of_file(waiting[0])
	if waiting.size() == 1 and %Search.text: _list()

func _on_search_changed(_text: String) -> void: %SearchTimer.start()

## Enter places the first match.
func _on_search_submitted(_text: String) -> void:
	if not %SearchTimer.is_stopped(): _list()
	for c in %Cards.get_children(): if c is SymbolCard: return _choose(c.entry)

class_name SchematicPicture
extends SubViewport
## Draws the schematic of a project that is not open, as a picture for the start page.

const BREATH := 30          ## ms of work in one frame, so that the window stays usable
const EDGE := 40.0          ## around the drawing, in its own units

var _last := 0

## null if the file cannot be read or has no drawing.
func of_file(path: String) -> Image:
	ModelLibrary.all()      # the first use has to be here and not in the thread
	var project: ProjectFile = await Background.run(self, ProjectFile.read.bind(path))
	await project.draw(_breathe)
	var paper: Sheet = null
	for sheet in [project.schematic, project.playground]: if sheet and not sheet.parts().is_empty() and not paper: paper = sheet
	var picture: Image = await of_sheet(paper) if paper else null
	for sheet in [project.schematic, project.playground]: if sheet: sheet.queue_free()
	return picture

## Its first page.
func of_sheet(sheet: Sheet) -> Image:
	size = StartPage.PICTURE * 2      # drawn larger, for fine lines
	add_child(sheet)
	var items := sheet.items_on(0) if sheet.pages.size() > 1 else sheet.items()
	if items.is_empty(): items = sheet.items()
	var area: Rect2 = items[0].bounds()
	for i in items: area = area.merge(i.bounds())
	area = area.grow(EDGE)
	var by := minf(minf(size.x / area.size.x, size.y / area.size.y), 3.0)
	canvas_transform = Transform2D(0, Vector2(by, by), 0, size / 2.0 - area.get_center() * by)
	render_target_update_mode = UPDATE_ALWAYS
	for i in 2: await RenderingServer.frame_post_draw      # texts have their size in the second
	var picture := get_texture().get_image()
	render_target_update_mode = UPDATE_DISABLED
	remove_child(sheet)
	return StartPage.fit(picture)

func _breathe() -> void:
	if Time.get_ticks_msec() - _last < BREATH: return
	await get_tree().process_frame
	_last = Time.get_ticks_msec()

extends "res://tests/test.gd"


var exporter: Node
var settings: Node
var controls: Node
var prefix := ""
var sheet_path := ""
var tag_path := ""
var cancel_path := ""
var escape_path := ""
var turntable_path := ""
var projection_path := ""
var cancel_done := false
var cancel_result: Error = OK
var escape_done := false
var escape_result: Error = OK
var first_projection := PackedByteArray()
var original_document: VoxelDocument


func _ready() -> void:
	timeout = 30.0
	test("a single view samples the same with the centring toggle", _center_run, "sprite_center")
	timeout = 30.0
	test("the three-dimensional preview view samples both projections", _projection_run, "sprite_projection")
	timeout = 20.0
	test("a content tile keeps hard pixels and its tile size", _sampling_run, "sprite_sampling")
	timeout = 40.0
	test("sprite sheet export preserves frames, gaps, ranges, and cancellation", _sheet_run, "sprite_sheet")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	State.clear_selection()
	State.symmetry_axes = 0
	exporter = plugin("ExportPlugin")
	exporter._restore_export_settings()
	settings = exporter._sheet_settings
	controls = exporter._controls
	cancel_done = false
	escape_done = false
	first_projection = PackedByteArray()
	prefix = "user://voxel_sprite_%s" % Time.get_ticks_usec()
	sheet_path = prefix + "_sheet.png"
	tag_path = prefix + "_tag.png"
	cancel_path = prefix + "_cancel.png"
	escape_path = prefix + "_escape.png"
	turntable_path = prefix + "_turntable.png"
	projection_path = prefix + "_projection.png"


func after_test() -> void:
	if is_instance_valid(exporter):
		exporter._restore_export_settings()
		exporter.show_editor_tab()
	for path in [sheet_path, tag_path, cancel_path, escape_path, turntable_path, projection_path, sheet_path.get_basename() + ".json", tag_path.get_basename() + ".json", turntable_path.get_basename() + ".json"]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _center_run() -> void:
	step("Given two animation frames away from the document origin", func():
		State.document.set_cell(0, Vector3i(30, 20, -10), VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(32, 20, -10), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
		original_document = State.document
		settings.get_node("SizeRow/Pixels").set_value_no_signal(4)
	)
	step("Then the Size row starts at two pixels per voxel", func():
		settings.get_node("SizeRow/Reset").pressed.emit()
		expect(int(settings.get_node("SizeRow/Pixels").value) == 2, "Reset restores two pixels per voxel")
		settings.get_node("SizeRow/Pixels").set_value_no_signal(4)
	)
	var origin_error: Error = await exporter.export_sprite_sheet(prefix + "_origin.png", 0, 1, 2, false, 1)
	step("Then the sampled sheet ignores the sprite centering toggle", func():
		expect(origin_error == OK, "the sheet exports with the document origin")
		settings.get_node("ViewRow/Center").button_pressed = true
	)
	var centered_error: Error = await exporter.export_sprite_sheet(prefix + "_center.png", 0, 1, 2, false, 1)
	step("Then both exports hold the same pixels", func():
		expect(centered_error == OK, "the sheet exports with the centering toggle on")
		var origin := Image.new()
		var centered := Image.new()
		expect(origin.load(prefix + "_origin.png") == OK and centered.load(prefix + "_center.png") == OK, "both sheets load")
		expect(origin.get_data() == centered.get_data(), "one view has one anchor either way")
		expect(origin.get_size() == centered.get_size(), "both sheets use the same tile")
		expect(State.document == original_document, "the export keeps the document")
		expect(State.get_voxel_frame(0).has(Vector3i(30, 20, -10)) and State.get_voxel_frame(1).has(Vector3i(32, 20, -10)), "the export keeps both voxels")
		expect(State.document.bounds().position.is_equal_approx(Vector3(29.5, 19.5, -10.5)), "the document keeps its bounds")
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(prefix + "_origin.png"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(prefix + "_center.png"))


func _projection_run() -> void:
	step("Given a cube and the three-dimensional preview view", func():
		for x in range(0, 2):
			for y in range(0, 2):
				for z in range(0, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.RED))
		State.frames_changed.emit()
		settings.get_node("SizeRow/Pixels").set_value_no_signal(4)
		settings.get_node("ViewRow/Turntable").set_pressed_no_signal(false)
		settings.get_node("ViewRow/View").select(0)
		settings.get_node("ViewRow/View").item_selected.emit(0)
		exporter._model_camera.set_view("default")
	)
	for orthographic in [true, false]:
		step("When the preview camera is orthographic=%s" % orthographic, func():
			exporter._model_camera.is_orthogonal = orthographic
			exporter._model_camera.center_active()
		)
		var error: Error = await exporter.export_sprite_sheet(projection_path, 0, 0, 0, false, 1)
		step("Then the tile holds only opaque and transparent pixels", func():
			expect(error == OK, "the preview sheet exports")
			var image := Image.new()
			expect(image.load(projection_path) == OK, "the preview sheet loads")
			var opaque := 0
			var hard := true
			for y in image.get_height():
				for x in image.get_width():
					var alpha := image.get_pixel(x, y).a
					hard = hard and (alpha == 0.0 or alpha == 1.0)
					if alpha > 0.5:
						opaque += 1
			expect(hard, "a sampled pixel is opaque or transparent")
			expect(opaque > 8, "the cube covers several pixels")
			expect(image.get_width() < 64 and image.get_height() < 64, "the tile follows the content and four pixels per voxel")
			var data := image.get_data()
			if first_projection.is_empty():
				first_projection = data
			else:
				expect(data != first_projection, "the camera projection changes the sampled pixels")
		)


func _sampling_run() -> void:
	step("Given one voxel and four pixels per voxel", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.frames_changed.emit()
		settings.get_node("SizeRow/Pixels").set_value_no_signal(4)
	)
	var error: Error = await exporter.export_sprite_sheet(sheet_path, 0, 0, 2, true)
	step("Then the voxel fills the tile with hard edges", func():
		expect(error == OK, "the small sheet exports")
		var image := Image.new()
		expect(image.load(sheet_path) == OK, "the small sheet loads")
		expect(image.get_size() == Vector2i(6, 6), "the content box and padding keep the six-pixel tile")
		var opaque := 0
		for y in image.get_height():
			for x in image.get_width():
				var alpha := image.get_pixel(x, y).a
				expect(alpha == 0.0 or alpha == 1.0, "the pixel at %d, %d is opaque or transparent" % [x, y])
				if alpha > 0.5:
					opaque += 1
		expect(opaque > 0, "the tile holds the voxel")
		expect(_color_pixel(image, Rect2i(0, 0, 6, 6)).r > 0.0, "the voxel keeps its red color")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(sheet_path.get_basename() + ".json"))
		expect(data.meta.size.w == 6 and data.meta.size.h == 6, "the JSON describes the tile")
		expect(data.frames[0].frame.w == 6 and data.frames[0].frame.x == 0, "the JSON describes one tile")
	)


func _sheet_run() -> void:
	step("Given a red frame, a blue frame, and an empty frame", func():
		settings.get_node("ViewRow/Turntable").button_pressed = false
		State.document.set_cell(0, Vector3i(-1, 0, 0), VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		State.get_voxel_frame(1).delay_ms = 250
		State.document.add_frame()
		State.frames_changed.emit()
		State.active_tag = State.document.add_tag("Blue", 1, 1, AnimationTag.LoopMode.REVERSE, 2)
		original_document = State.document
	)
	step("Then the controls use the sampled defaults", func():
		expect(int(settings.get_node("SizeRow/Pixels").value) == 2, "new documents start with two pixels per voxel")
		expect(not controls.get_node("ExportRow/Metadata").button_pressed, "new documents leave the JSON sidecar off by default")
		var frames: OptionButton = settings.get_node("FrameRow/Frames")
		frames.select(2)
		frames.item_selected.emit(2)
		expect(exporter._selected_frames() == Vector2i(1, 1), "the selected Blue tag contains only its frame")
		frames.select(0)
		frames.item_selected.emit(0)
		expect(exporter._selected_frames() == Vector2i(0, 2), "the all-frames range includes the empty frame")
	)
	var error: Error = await exporter.export_sprite_sheet(sheet_path, 0, 2, 2, true)
	step("Then the PNG contains all frames in row order with transparent unused space", func():
		expect(error == OK, "the sprite sheet export completes")
		var image := Image.new()
		expect(image.load(sheet_path) == OK, "the sprite sheet is a readable PNG")
		expect(image.get_size() == Vector2i(17, 9), "the sheet contains four tiles with one-pixel gaps")
		expect(_visible_pixels(image, Rect2i(0, 0, 8, 4)) > 0, "the first tile contains the red frame")
		expect(_visible_pixels(image, Rect2i(9, 0, 8, 4)) > 0, "the second tile contains the blue frame")
		var below := Rect2i(0, 5, 17, 4)
		expect(_visible_pixels(image, below) == 0, "the empty frame and unused tile remain transparent")
		expect(_visible_pixels(image, Rect2i(8, 0, 1, 9)) == 0 and _visible_pixels(image, Rect2i(0, 4, 17, 1)) == 0, "the row and column gaps stay transparent")
		var red := _color_pixel(image, Rect2i(0, 0, 8, 4))
		var blue := _color_pixel(image, Rect2i(9, 0, 8, 4))
		expect(red.r > red.b and blue.b > blue.r, "the frame tiles retain their distinct voxel colors")
		expect(_center_x(image, Rect2i(0, 0, 8, 4)) < _center_x(image, Rect2i(9, 0, 8, 4)), "shared framing preserves the left and right frame positions")
		expect(State.document == original_document and State.current_frame == 0, "export preserves the active document and frame")
		expect(not State.edit_busy(), "export releases editing")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(sheet_path.get_basename() + ".json"))
		expect(data.frames.size() == 3, "the JSON includes the empty frame without the unused tile")
		expect(data.frames[1].duration == 250, "the JSON preserves the blue frame delay")
		expect(data.frames[1].frame.x == 9 and data.frames[2].frame.y == 5, "the JSON rectangles include the sprite gaps")
		expect(data.meta.image == sheet_path.get_file() and data.meta.size.w == 17, "the JSON identifies the PNG and its dimensions")
		expect(not data.frames[0].trimmed and not data.frames[0].rotated, "the JSON describes untrimmed and unrotated frames")
		expect(data.frames[0].filename == "%s_0" % sheet_path.get_file().get_basename(), "the JSON joins the sheet label and frame index with an underscore")
	)
	error = await exporter.export_sprite_sheet(tag_path, 1, 1, 6, true, 1, "Blue")
	step("Then a single-frame range exports from another view", func():
		expect(error == OK, "the top-view frame export completes")
		var image := Image.new()
		image.load(tag_path)
		expect(image.get_size() == Vector2i(8, 4), "the frame range exports one tile")
		expect(_visible_pixels(image, Rect2i(Vector2i.ZERO, image.get_size())) > 0, "the top-view tile contains the selected frame")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(tag_path.get_basename() + ".json"))
		var blue_tag: Dictionary
		for tag in data.meta.frameTags:
			if tag.name == "Blue":
				blue_tag = tag
		expect(blue_tag.from == 0 and blue_tag.to == 0, "tag indices are relative to the exported frame range")
		expect(blue_tag.direction == "reverse" and blue_tag.repeat == "2", "the JSON uses Aseprite tag directions and string repeat counts")
		expect(data.frames[0].filename == "Blue_1", "a tagged export names the frame after the exported tag and frame index")
	)
	step("When the user cancels another export", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		_start_cancelled_export()
		expect(State.edit_busy(), "sprite sheet rendering reports foreground work")
		main.get_node("%StatusBar").get_node("Activity/Cancel").pressed.emit()
	)
	while not cancel_done:
		await get_tree().process_frame
	step("Then cancellation publishes no partial file and releases resources", func():
		expect(cancel_result == ERR_BUSY, "the cancelled export reports cancellation")
		expect(not FileAccess.file_exists(cancel_path), "the cancelled export writes no partial PNG")
		expect(not FileAccess.file_exists(cancel_path.get_basename() + ".json"), "the cancelled export writes no JSON sidecar")
		expect(not State.edit_busy(), "cancellation releases editing")
		exporter.show_editor_tab()
	)
	step("When the user cancels another export with Escape", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		_start_escaped_export()
		expect(State.edit_busy(), "the escaped sprite sheet rendering reports foreground work")
		_key(KEY_ESCAPE)
	)
	while not escape_done:
		await get_tree().process_frame
	step("Then Escape cancellation publishes no partial file and releases resources", func():
		expect(escape_result == ERR_BUSY, "the escaped export reports cancellation")
		expect(not FileAccess.file_exists(escape_path), "the escaped export writes no partial PNG")
		expect(not FileAccess.file_exists(escape_path.get_basename() + ".json"), "the escaped export writes no JSON sidecar")
		expect(not State.edit_busy(), "the escape cancellation releases editing")
		exporter.show_editor_tab()
	)
	error = await exporter.export_sprite_sheet(turntable_path, 0, 0, 2, true, 8)
	step("Then a turntable exports eight distinct view positions", func():
		var image := Image.new()
		image.load(turntable_path)
		expect(error == OK and image.get_size() == Vector2i(26, 14), "the turntable arranges its eight sprites with one-pixel gaps")
		var all_views_visible := true
		for index in 8:
			var rect := Rect2i(Vector2i((index % 3) * 9, floori(index / 3.0) * 5), Vector2i(8, 4))
			all_views_visible = all_views_visible and _visible_pixels(image, rect) > 0
		expect(all_views_visible, "each turntable view contains the model")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(turntable_path.get_basename() + ".json"))
		expect(data.frames.size() == 8 and data.frames[4].frame.y == 5, "turntable metadata identifies all view tiles and gaps")
		expect(data.frames[0].filename != data.frames[1].filename, "each turntable view has a distinct frame name")
	)
	error = await exporter.export_sprite_sheet(turntable_path, 0, 2, 2, true, 4)
	step("Then each turntable view retains the animation frame order", func():
		var image := Image.new()
		image.load(turntable_path)
		expect(error == OK and image.get_size() == Vector2i(35, 14), "the turntable contains four complete three-frame animations")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(turntable_path.get_basename() + ".json"))
		for view_index in 4:
			var colors: Array[Color] = []
			for frame_index in 3:
				var index := view_index * 3 + frame_index
				var tile: Dictionary = data.frames[index].frame
				var rect := Rect2i(tile.x, tile.y, tile.w, tile.h)
				colors.append(_color_pixel(image, rect))
				expect(data.frames[index].filename == "%s_%d_%d" % [turntable_path.get_file().get_basename(), frame_index, view_index], "the tile name identifies its animation frame and view")
			expect(colors[0].a > 0.9 and colors[0].r > colors[0].b, "the view starts with the red frame")
			expect(colors[1].a > 0.9 and colors[1].b > colors[1].r, "the view continues with the blue frame")
			expect(colors[2].a == 0.0, "the view ends with the empty frame")
	)
	step("When older export settings are restored", func():
		State.document.export_settings.automatic_size = true
		State.document.export_settings.frame_size = 37
		exporter._restore_export_settings()
	)
	step("Then the legacy frame size is ignored", func():
		expect(int(settings.get_node("SizeRow/Pixels").value) == 2, "older frame sizes do not change the pixels per voxel")
		settings.get_node("SizeRow/Pixels").value = 5
		exporter._restore_export_settings()
		expect(int(settings.get_node("SizeRow/Pixels").value) == 5, "restoring settings retains the pixels per voxel")
		exporter._save_export_settings()
		expect(not State.document.export_settings.has("frame_size"), "new export settings drop the frame size")
	)
	var import_error: Error = await plugin("ImageImportPlugin").import_image(sheet_path)
	step("Then the PNG and JSON import as the same animation", func():
		expect(import_error == OK, "the exported sheet imports with its sidecar")
		expect(State.get_frame_count() == 3, "import restores the empty frame and both colored frames")
		expect(State.get_voxel_frame(1).delay_ms == 250, "import restores the exported frame delay")
		var blue_tag: AnimationTag
		for tag in State.document.tags:
			if tag.name == "Blue":
				blue_tag = tag
		expect(blue_tag != null and blue_tag.from == 1 and blue_tag.to == 1, "import restores the exported tag range")
		expect(blue_tag != null and blue_tag.repeats == 2 and blue_tag.loop_mode == AnimationTag.LoopMode.REVERSE, "import restores the exported tag direction and repeats")
	)


func _start_cancelled_export() -> void:
	cancel_result = await exporter.export_sprite_sheet(cancel_path, 0, 2, 2, true, 8)
	cancel_done = true


func _start_escaped_export() -> void:
	escape_result = await exporter.export_sprite_sheet(escape_path, 0, 2, 2, true, 8)
	escape_done = true


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	get_tree().root.push_input(event)
	event = InputEventKey.new()
	event.keycode = code
	event.pressed = false
	get_tree().root.push_input(event)


func _visible_pixels(image: Image, rect: Rect2i) -> int:
	var count := 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if image.get_pixel(x, y).a > 0.1:
				count += 1
	return count


func _color_pixel(image: Image, rect: Rect2i) -> Color:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var color := image.get_pixel(x, y)
			if color.a > 0.9:
				return color
	return Color.TRANSPARENT


func _center_x(image: Image, rect: Rect2i) -> float:
	var total := 0.0
	var count := 0
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if image.get_pixel(x, y).a > 0.9:
				total += x - rect.position.x
				count += 1
	return total / maxf(1, count)

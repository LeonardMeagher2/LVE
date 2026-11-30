extends "res://tests/test.gd"


const GIF_ENCODER := preload("res://plugins/Export/GifEncoder.gd")
const GIF_READER := preload("res://tests/gif_reader.gd")

var exporter: Node
var gif_path := ""
var cancel_path := ""
var original_lighting: Dictionary = {}
var renderer_count := 0
var cancelled_result: Error = OK
var cancelled_done := false
var native_lzw := PackedByteArray()
var reference_lzw := PackedByteArray()
var native_indexed := PackedByteArray()
var reference_indexed := PackedByteArray()
var native_gif := PackedByteArray()
var reference_gif := PackedByteArray()


func _ready() -> void:
	timeout = 20.0
	test("the GIF encoder writes a decodable animation", _encoder_run, "gif_encoder")
	test("the GIF palette keeps document colors and resets LZW", _palette_run, "gif_palette")
	test("the native GIF codec matches the GDScript reference", _parity_run, "gif_native_parity")
	if DisplayServer.get_name() != "headless":
		timeout = 30.0
		test("the export workspace writes the sprite animation as a GIF", _export_run, "gif_export")
		test("the exported GIF composites moving frames without trails", _composite_run, "gif_composite")
		test("the GIF toggle animates the sheet preview", _preview_run, "gif_preview")
		test("a cancelled GIF export writes no file", _cancel_run, "gif_cancel")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	State.clear_selection()
	State.current_frame = 0
	exporter = plugin("ExportPlugin")
	exporter.show_editor_tab()
	exporter._model_playback.is_playing = false
	original_lighting = {}
	if is_instance_valid(exporter):
		original_lighting = exporter._model_scene.get_lighting_settings()
	gif_path = ""
	cancel_path = ""
	cancelled_result = OK
	cancelled_done = false


func after_test() -> void:
	if is_instance_valid(exporter):
		exporter._restore_export_settings()
		exporter.show_editor_tab()
		if not original_lighting.is_empty():
			exporter._model_scene.set_lighting_settings(original_lighting)
	for path in [gif_path, cancel_path]:
		if not path.is_empty() and FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _encoder_run() -> void:
	var custom := Color8(200, 100, 50)
	var image := Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	image.set_pixel(0, 0, custom)
	image.set_pixel(1, 0, Color8(255, 0, 0))
	image.set_pixel(0, 1, Color8(0, 0, 255))
	var base_colors := PackedColorArray([custom, Color8(255, 0, 0), Color8(0, 0, 255)])
	step("Given one image with a custom color, red, blue, and transparency", func():
		expect(GIF_ENCODER.lzw_encode(PackedByteArray([0]), 8) == PackedByteArray([0, 1, 4, 4]), "the LZW writer emits the known code stream")
	)
	var encoder = GIF_ENCODER.new(2, 2, 0, base_colors)
	expect(encoder.add_frame(image, 100) == OK, "the encoder accepts the frame")
	var bytes: PackedByteArray = encoder.finish()
	step("When the GIF is decoded", func():
		var reader = GIF_READER.new()
		expect(reader.read(bytes), "the GIF parses")
		expect(reader.width == 2 and reader.height == 2, "the GIF keeps the canvas size")
		expect(reader.frames.size() == 1, "the GIF contains one frame")
		expect(reader.loop_count == 0, "zero repeats means an endless loop")
		var frame: Dictionary = reader.frames[0]
		var decoded: Image = frame.image
		expect(frame.delay == 10, "the frame delay is written in hundredths of a second")
		expect(frame.disposal == 2, "the frame clears its area for the next frame")
		expect(frame.transparent == 0, "color index zero is transparent")
		expect(decoded.get_data() == image.get_data(), "the decoded pixels keep the source colors")
	)
	step("When the encoder writes a finite loop and a play-once file", func():
		var finite = GIF_ENCODER.new(2, 2, 3, base_colors)
		finite.add_frame(image, 250)
		var finite_reader = GIF_READER.new()
		expect(finite_reader.read(finite.finish()) and finite_reader.loop_count == 3, "a positive loop count is preserved")
		var once = GIF_ENCODER.new(2, 2, -1, base_colors)
		once.add_frame(image, 100)
		var once_reader = GIF_READER.new()
		expect(once_reader.read(once.finish()) and once_reader.loop_count == -1, "a play-once GIF omits the loop extension")
	)


func _palette_run() -> void:
	step("Given one document color", func():
		var color := Color8(200, 100, 50)
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(color)
		var encoder = GIF_ENCODER.new(1, 1, -1, PackedColorArray([color]))
		encoder.add_frame(image, 100)
		var reader = GIF_READER.new()
		expect(reader.read(encoder.finish()), "the custom-color GIF parses")
		var decoded: Image = reader.frames[0].image
		expect(decoded.get_pixel(0, 0) == color, "the document palette color stays exact")
	)
	step("Given opaque black and a transparent placeholder", func():
		var black := Color8(0, 0, 0)
		var image := Image.create(1, 1, false, Image.FORMAT_RGBA8)
		image.fill(black)
		var encoder = GIF_ENCODER.new(1, 1, -1, PackedColorArray([black]))
		encoder.add_frame(image, 100)
		var reader = GIF_READER.new()
		expect(reader.read(encoder.finish()), "the black GIF parses")
		var decoded: Image = reader.frames[0].image
		expect(decoded.get_pixel(0, 0) == black, "opaque black stays black")
	)
	step("When an image holds more colors than the LZW dictionary", func():
		var size := 128
		var colors := PackedColorArray()
		for index in range(1, 256):
			colors.append(Color8(index, 0, 0))
		var image := Image.create(size, size, false, Image.FORMAT_RGBA8)
		image.fill(Color.BLACK)
		for y in size:
			for x in size:
				var shade := 1 + ((x * 7 + y * 13 + x * y) % 255)
				image.set_pixel(x, y, Color8(shade, 0, 0))
		var encoder = GIF_ENCODER.new(size, size, 0, colors)
		expect(encoder.add_frame(image, 100) == OK, "the large frame is accepted")
		var bytes: PackedByteArray = encoder.finish()
		var reader = GIF_READER.new()
		expect(reader.read(bytes), "the large GIF parses")
		expect(reader.frames.size() == 1, "the large GIF contains one frame")
		var decoded: Image = reader.frames[0].image
		expect(decoded.get_data() == image.get_data(), "the LZW table reset preserves every pixel")
		expect(bytes.slice(0, 6).get_string_from_ascii() == "GIF89a", "the large file starts with the GIF header")
		expect(bytes[bytes.size() - 1] == 0x3B, "the large file ends with the trailer")
	)


func _parity_run() -> void:
	var custom := Color8(200, 100, 50)
	var base_colors := PackedColorArray([custom, Color8(255, 0, 0), Color8(0, 0, 255), Color8(12, 34, 56)])
	var image := Image.create(9, 7, false, Image.FORMAT_RGBA8)
	image.fill(Color(0, 0, 0, 0))
	for y in 7:
		for x in 9:
			if (x + y) % 5 == 0:
				continue
			if (x * 3 + y) % 4 == 0:
				image.set_pixel(x, y, base_colors[1 + (x + y) % (base_colors.size() - 1)])
			else:
				var value := (x * 37 + y * 53 + x * y * 11) % 256
				image.set_pixel(x, y, Color8(value, 255 - value, (value * 3) % 256))
	var indices := PackedByteArray()
	for index in 5000:
		indices.append((index * 17 + index / 7) % 256)
	step("Given a palette image and a long index stream", func():
		expect(LVENativeKernels.available(), "the native library is loaded")
		native_lzw = GIF_ENCODER.lzw_encode(indices, 8)
		reference_lzw = GIF_ENCODER.lzw_encode_reference(indices, 8)
		var encoder = GIF_ENCODER.new(9, 7, 0, base_colors)
		native_indexed = encoder._index_image(image)
		reference_indexed = encoder._index_image_reference(image)
		var native_encoder = GIF_ENCODER.new(9, 7, 3, base_colors)
		native_encoder.use_native = true
		native_encoder.add_frame(image, 120)
		native_gif = native_encoder.finish()
		var reference_encoder = GIF_ENCODER.new(9, 7, 3, base_colors)
		reference_encoder.use_native = false
		reference_encoder.add_frame(image, 120)
		reference_gif = reference_encoder.finish()
	)
	step("Then the LZW stream and the palette indices both match", func():
		expect(not native_lzw.is_empty(), "the native LZW stream is nonempty")
		expect(native_lzw == reference_lzw, "the native LZW stream matches the GDScript stream")
		expect(native_indexed.size() == 9 * 7, "the native palette pass covers every pixel")
		expect(native_indexed == reference_indexed, "the native palette indices match the GDScript indices")
	)
	step("Then the whole GIF file matches byte for byte", func():
		expect(not native_gif.is_empty(), "the native GIF is nonempty")
		expect(native_gif == reference_gif, "the native GIF bytes match the GDScript bytes")
	)


func _export_run() -> void:
	gif_path = "user://voxel_gif_%s.gif" % Time.get_ticks_usec()
	step("Given three colored frames, two turntable views, and GIF mode", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i.ZERO, VoxelFrame.material(Color.BLUE))
		State.document.frames[0].delay_ms = 100
		State.document.frames[1].delay_ms = 250
		State.document.add_frame()
		State.document.set_cell(2, Vector3i.ZERO, VoxelFrame.material(Color.GREEN))
		State.document.frames[2].delay_ms = 50
		State.frames_changed.emit()
		var lighting: Dictionary = exporter._model_scene.get_lighting_settings()
		lighting.shaded = false
		exporter._model_scene.set_lighting_settings(lighting)
		exporter._sheet_settings.get_node("ViewRow/View").select(2)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
		exporter._model_camera.is_orthogonal = true
		exporter._sheet_settings.get_node("ViewRow/Center").set_pressed_no_signal(true)
		exporter._sheet_settings.get_node("SizeRow/Size").set_value_no_signal(32)
		exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(true)
		exporter._sheet_settings.get_node("TurntableRow/Views").set_value_no_signal(2)
		State.current_frame = 1
		renderer_count = VoxelRenderer._active_renderer_count
		var gif_button: Button = exporter._gif_button
		expect(not gif_button.button_pressed, "GIF mode starts off")
		expect(exporter._export_button.text == "Export", "the sheet panel has one export action")
		expect(gif_button.toggle_mode and gif_button.icon != null, "the sheet panel provides a GIF icon toggle")
		var row: HBoxContainer = exporter._controls.get_node("ExportRow")
		expect(exporter._gif_button.get_parent() == row and exporter._export_button.get_parent() == row, "the GIF toggle and Export share one row")
		expect(exporter._gif_button.get_index() < exporter._export_button.get_index(), "the GIF toggle sits left of Export")
		expect(exporter._export_button.size_flags_horizontal & Control.SIZE_EXPAND != 0, "Export fills the rest of the row")
		expect(exporter._gif_dialog.filters.size() > 0 and exporter._gif_dialog.filters[0].begins_with("*.gif"), "the GIF dialog filters GIF files")
		gif_button.button_pressed = true
		expect(exporter._selected_frames() == Vector2i(0, 2), "the all-frames range covers every frame")
	)
	var error: Error = await exporter.export_gif(gif_path)
	step("Then the GIF follows the sheet tiles and frame delays", func():
		expect(error == OK, "the GIF export completes")
		var bytes := FileAccess.get_file_as_bytes(gif_path)
		var reader = GIF_READER.new()
		expect(reader.read(bytes), "the exported GIF parses")
		expect(reader.width == 32 and reader.height == 32, "the GIF uses the selected tile size")
		expect(reader.frames.size() == 6, "the GIF contains every sheet tile")
		expect(reader.loop_count == 0, "the GIF loops forever")
		var expected_delays: Array[int] = [10, 25, 5, 10, 25, 5]
		var expected_hues: Array[String] = ["r", "b", "g", "r", "b", "g"]
		var actual_delays: Array[int] = []
		var actual_hues: Array[String] = []
		for frame: Dictionary in reader.frames:
			actual_delays.append(int(frame.delay))
			var image: Image = frame.image
			actual_hues.append(_dominant_hue(image))
		expect(actual_delays == expected_delays, "each GIF frame keeps its document delay")
		expect(actual_hues == expected_hues, "the GIF follows the sheet tile order")
		expect(State.document.frames.size() == 3 and State.current_frame == 1, "the export leaves the document and frame in place")
		expect(not State.edit_busy(), "the export releases editing")
		expect(State.get_activity() == null, "the export releases its activity")
		expect(exporter._export_viewport == null, "the export releases its render viewport")
		expect(VoxelRenderer._active_renderer_count == renderer_count, "the export releases its temporary renderer")
	)


func _composite_run() -> void:
	gif_path = "user://voxel_gif_composite_%s.gif" % Time.get_ticks_usec()
	step("Given three frames that move a voxel across the canvas", func():
		State.document.set_cell(0, Vector3i(-6, 0, 0), VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.add_frame()
		State.document.set_cell(2, Vector3i(6, 0, 0), VoxelFrame.material(Color.GREEN))
		State.document.frames[0].delay_ms = 100
		State.document.frames[1].delay_ms = 100
		State.document.frames[2].delay_ms = 100
		State.frames_changed.emit()
		var lighting: Dictionary = exporter._model_scene.get_lighting_settings()
		lighting.shaded = false
		exporter._model_scene.set_lighting_settings(lighting)
		exporter._sheet_settings.get_node("ViewRow/View").select(2)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
		exporter._model_camera.is_orthogonal = true
		exporter._sheet_settings.get_node("ViewRow/Center").set_pressed_no_signal(true)
		exporter._sheet_settings.get_node("SizeRow/Size").set_value_no_signal(64)
		exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(false)
		exporter._gif_button.button_pressed = true
	)
	var error: Error = await exporter.export_gif(gif_path)
	step("Then each composed frame holds only its own voxels", func():
		expect(error == OK, "the GIF export completes")
		var bytes := FileAccess.get_file_as_bytes(gif_path)
		var reader = GIF_READER.new()
		expect(reader.read(bytes), "the exported GIF parses")
		expect(reader.frames.all(func(frame: Dictionary) -> bool: return int(frame.disposal) == 2), "every frame clears its area for the next frame, including the loop seam")
		var composed := reader.compose()
		expect(composed.size() == 3, "the GIF contains three composed frames")
		if composed.size() != 3:
			return
		expect(_hue_count(composed[0], "r") > 0, "the first frame holds the red voxel")
		expect(_hue_count(composed[0], "g") == 0, "the first frame holds no green voxel")
		expect(_opaque_count(composed[1]) == 0, "the empty middle frame clears the red voxel")
		expect(_hue_count(composed[2], "g") > 0, "the last frame holds the green voxel")
		expect(_hue_count(composed[2], "r") == 0, "the last frame holds no red voxel")
	)


func _preview_run() -> void:
	step("Given three colored frames and two turntable views", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i.ZERO, VoxelFrame.material(Color.BLUE))
		State.document.frames[0].delay_ms = 100
		State.document.frames[1].delay_ms = 250
		State.document.add_frame()
		State.document.set_cell(2, Vector3i.ZERO, VoxelFrame.material(Color.GREEN))
		State.document.frames[2].delay_ms = 50
		State.frames_changed.emit()
		exporter._sheet_settings.get_node("ViewRow/View").select(2)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
		exporter._model_camera.is_orthogonal = true
		exporter._sheet_settings.get_node("ViewRow/Center").set_pressed_no_signal(true)
		exporter._sheet_settings.get_node("SizeRow/Size").set_value_no_signal(32)
		exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(true)
		exporter._sheet_settings.get_node("TurntableRow/Views").set_value_no_signal(2)
		exporter._gif_button.set_pressed_no_signal(false)
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
	)
	await get_tree().process_frame
	await get_tree().process_frame
	await _wait_preview()
	step("Then the preview shows the sprite sheet while GIF mode is off", func():
		var preview = exporter._controls.get_node("Preview")
		expect(exporter._preview_image != null and not preview.is_animating(), "the preview shows the whole sheet")
	)
	step("When the user enables normal and specular maps", func():
		exporter._light_button.button_pressed = true
	)
	await get_tree().process_frame
	await _wait_preview()
	step("Then the sheet preview renders the map passes", func():
		expect(exporter._preview_normal_texture != null, "the lit sheet has a normal map")
		expect(exporter._preview_specular_texture != null, "the lit sheet has a specular map")
	)
	step("When the user enables GIF mode", func():
		exporter._gif_button.button_pressed = true
	)
	await get_tree().process_frame
	step("Then the preview plays the sheet tiles with the frame delays", func():
		var preview = exporter._controls.get_node("Preview")
		expect(preview.is_animating(), "the preview shows one tile at a time")
		expect(preview._animation_rects.size() == 6, "the preview contains every sheet tile")
		expect(preview._animation_delays == PackedInt32Array([100, 250, 50, 100, 250, 50]), "the preview uses the document frame delays")
		expect(main.get_node("%StatusBar").get_node("StatusLeft").text.contains("6 GIF frames"), "the status bar describes the GIF")
		preview.set_animation(preview._animation_rects, preview._animation_delays)
		preview.set_process(false)
		preview._process(0.101)
		expect(preview._animation_index == 1, "the preview advances after the first frame delay")
		preview.set_process(true)
	)
	await _wait_preview()
	step("Then GIF mode renders the basic color sheet", func():
		var preview = exporter._controls.get_node("Preview")
		expect(exporter._preview_normal_texture == null, "GIF mode renders no normal map")
		expect(exporter._preview_specular_texture == null, "GIF mode renders no specular map")
		expect(preview.texture == exporter._preview_texture, "the GIF preview shows the color sheet")
		expect(preview.material == null and not preview._light.enabled, "the GIF preview stays unshaded")
	)
	step("When the user disables GIF mode", func():
		exporter._gif_button.button_pressed = false
	)
	await _wait_preview()
	step("Then the preview shows the whole lit sheet again", func():
		var preview = exporter._controls.get_node("Preview")
		expect(not preview.is_animating(), "the preview returns to the sprite sheet")
		expect(exporter._preview_normal_texture != null, "the map passes return")
		expect(exporter._preview_specular_texture != null, "the specular pass returns")
		exporter._light_button.button_pressed = false
		exporter.show_editor_tab()
	)


func _wait_preview() -> void:
	while exporter._preview_running or exporter._preview_due_ms >= 0 or exporter._preview_image == null:
		await get_tree().process_frame


func _cancel_run() -> void:
	cancel_path = "user://voxel_gif_cancel_%s.gif" % Time.get_ticks_usec()
	renderer_count = VoxelRenderer._active_renderer_count
	step("Given a multi-frame export", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i.ZERO, VoxelFrame.material(Color.BLUE))
		State.document.add_frame()
		State.document.set_cell(2, Vector3i.ZERO, VoxelFrame.material(Color.GREEN))
		State.frames_changed.emit()
		exporter._sheet_settings.get_node("ViewRow/View").select(2)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
		exporter._sheet_settings.get_node("SizeRow/Size").set_value_no_signal(64)
	)
	step("When the user cancels the render", func():
		_start_cancelled_export()
		expect(State.edit_busy(), "the GIF render reports foreground work")
		main.get_node("%StatusBar").get_node("Activity/Cancel").pressed.emit()
	)
	while not cancelled_done:
		await get_tree().process_frame
	step("Then the cancel writes no file and releases resources", func():
		expect(cancelled_result == ERR_BUSY, "the cancelled GIF export reports cancellation")
		expect(not FileAccess.file_exists(cancel_path), "the cancelled export writes no partial GIF")
		expect(not State.edit_busy(), "cancellation releases editing")
		expect(exporter._export_viewport == null, "cancellation releases its render viewport")
		expect(VoxelRenderer._active_renderer_count == renderer_count, "cancellation releases its temporary renderer")
	)


func _start_cancelled_export() -> void:
	cancelled_result = await exporter.export_gif(cancel_path)
	cancelled_done = true


func _opaque_count(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a >= 0.5:
				count += 1
	return count


func _hue_count(image: Image, hue: String) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)
			if color.a < 0.5:
				continue
			if (hue == "r" and color.r > color.g and color.r > color.b) \
					or (hue == "g" and color.g > color.r and color.g > color.b) \
					or (hue == "b" and color.b > color.r and color.b > color.g):
				count += 1
	return count


func _dominant_hue(image: Image) -> String:
	var red := 0
	var green := 0
	var blue := 0
	for y in image.get_height():
		for x in image.get_width():
			var color := image.get_pixel(x, y)
			if color.a < 0.5:
				continue
			if color.r > color.g and color.r > color.b:
				red += 1
			elif color.g > color.r and color.g > color.b:
				green += 1
			elif color.b > color.r and color.b > color.g:
				blue += 1
	if red == 0 and green == 0 and blue == 0:
		return ""
	if red >= green and red >= blue:
		return "r"
	if green >= blue:
		return "g"
	return "b"

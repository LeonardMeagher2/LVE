extends "res://tests/test.gd"


const OUT_DIR := "res://.tests/sprite_samples"


func _ready() -> void:
	timeout = 120.0
	test("write the sprite samples", _run, "samples")


func _lighting(direction: Vector3, color := Color(1.0, 0.86, 0.7), energy := 1.0, ambient := Color(0.10, 0.12, 0.18), ambient_energy := 1.0) -> Dictionary:
	var z := direction.normalized()
	var x := z.cross(Vector3.UP)
	if x.length() < 0.001:
		x = z.cross(Vector3.RIGHT)
	x = x.normalized()
	var y := z.cross(x).normalized()
	return {
		"basis": Basis(x, y, z),
		"color": color,
		"energy": energy,
		"ambient_color": ambient,
		"ambient_energy": ambient_energy,
		"shadows": false,
		"shaded": true,
	}


func _run() -> void:
	step("Given a small model with a step, a corner, and three materials", func():
		State.stop()
		State.document = VoxelDocument.new()
		var stone := VoxelFrame.material(Color8(120, 124, 132))
		var brick := VoxelFrame.material(Color8(198, 86, 72))
		var steel := VoxelFrame.material(Color8(72, 150, 210))
		for x in 5:
			for z in 5:
				State.document.set_cell(0, Vector3i(x, 0, z), stone)
		for x in range(1, 4):
			for z in range(1, 3):
				State.document.set_cell(0, Vector3i(x, 1, z), brick)
		State.document.set_cell(0, Vector3i(4, 1, 4), steel)
		State.document.set_cell(0, Vector3i(4, 2, 4), steel)
		State.document.lighting_settings = {
			"basis": _lighting(Vector3(1.0, 2.0, 3.0)).basis,
			"color": Color(1.0, 0.86, 0.7, 1.0),
			"ambient_color": Color(0.10, 0.12, 0.18, 1.0),
			"shadows": false,
			"shaded": true,
			"view_locked": false,
			"view_basis": Basis.IDENTITY,
		}
		State.frames_changed.emit()
		expect(State.document.bounds().size == Vector3(5, 3, 5), "the sample model spans five by three by five cells")
	)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var exporter: Node = plugin("ExportPlugin")
	exporter._restore_export_settings()
	exporter._menu_item.get_node("ExportBtn").button_pressed = true
	exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(false)
	var base := {
		"first_frame": 0,
		"last_frame": 0,
		"views": 1,
		"pixels_per_voxel": 2,
		"pixel_art": true,
		"ramp_steps": 4,
		"dither": false,
		"outline": false,
		"metadata": false,
		"normal": false,
		"specular": false,
	}
	await _save(exporter, "front.png", base, {"view": "front"})
	await _save(exporter, "top.png", base, {"view": "top"})
	await _save(exporter, "isometric.png", base, {"view": "isometric"})
	step("When the +Y face of one step cell is painted", func():
		State.get_voxel_frame(0).set_face_material(Vector3i(2, 1, 2), 3, VoxelFrame.material(Color8(240, 210, 90)))
	)
	await _save(exporter, "face_material.png", base, {"view": "isometric", "pixels_per_voxel": 3})
	await _save(exporter, "outline_off.png", base, {"view": "isometric", "pixels_per_voxel": 3, "outline": false})
	await _save(exporter, "outline_on.png", base, {"view": "isometric", "pixels_per_voxel": 3, "outline": true})
	await _save(exporter, "dither_on.png", base, {"view": "isometric", "pixels_per_voxel": 3, "dither": true, "ramp_steps": 4})
	await _save_preview(exporter, "preview_window.png", base, {"view": "isometric", "pixels_per_voxel": 3, "outline": true})
	exporter.show_editor_tab()


func _save(exporter: Node, name: String, base: Dictionary, overrides: Dictionary) -> void:
	var settings := base.duplicate()
	for key in overrides:
		settings[key] = overrides[key]
	var path := OUT_DIR + "/" + name
	var error: Error = await exporter.export_sprite_sheet_settings(path, settings)
	print("SAMPLE ", path, " error=", error, " tile=", _tile(path))


func _save_preview(exporter: Node, name: String, base: Dictionary, overrides: Dictionary) -> void:
	var settings := base.duplicate()
	for key in overrides:
		settings[key] = overrides[key]
	exporter._sheet_settings.get_node("ViewRow/View").select(1)
	exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(1)
	exporter._sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(int(settings.pixels_per_voxel))
	exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(false)
	exporter._sheet_settings.get_node("StyleRow/Outline").set_pressed_no_signal(bool(settings.outline))
	exporter._sprite_options.outline = bool(settings.outline)
	exporter._sheet_settings_changed()
	if DisplayServer.get_name() == "headless":
		print("SAMPLE preview skipped: no window")
		return
	for _frame in 240:
		if exporter._preview_image != null and not exporter._preview_running and exporter._preview_due_ms < 0:
			break
		await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var preview: Control = exporter._controls.get_node("Preview")
	var rect := preview.get_global_rect()
	var image := get_tree().root.get_texture().get_image()
	var crop := Rect2i(Vector2i(rect.position), Vector2i(rect.size))
	crop = crop.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	var region: Image = image.get_region(crop)
	var path := OUT_DIR + "/" + name
	var error := region.save_png(path)
	print("SAMPLE ", path, " error=", error, " size=", region.get_size())
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _tile(path: String) -> String:
	var image := Image.new()
	if image.load(path) != OK:
		return "missing"
	return str(image.get_size())

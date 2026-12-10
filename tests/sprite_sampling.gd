extends "res://tests/test.gd"


const EXPORT_PALETTE := preload("res://plugins/Export/ExportPalette.gd")
const EXPORT_PLUGIN := preload("res://plugins/Export/ExportPlugin.gd")
const PIXEL_SPRITES := preload("res://plugins/Export/PixelSprites.gd")
const SPRITE_GAP := 1

var exporter: Node
var prefix := ""


func _ready() -> void:
	timeout = 30.0
	test("one voxel fills a k by k block inside the padding", _voxel_run, "single_voxel")
	test("a face override colors the sampled face", _face_override_run, "face_override")
	test("the isometric view steps exactly two to one", _isometric_run, "isometric_steps")
	test("a perspective cube keeps hard pixels and shows its faces", _perspective_run, "perspective_faces")
	test("the export zoom does not move a perspective sprite", _zoom_invariance_run, "perspective_zoom")
	test("a 135 degree lens keeps the model outside the camera", _wide_lens_run, "perspective_wide")
	test("the shade ramp follows the light direction", _ramp_run, "shade_ramp")
	test("a translucent cell passes the ray through", _transparency_run, "transparency")
	test("two frames with different bounds keep one pixel scale", _constant_scale_run, "constant_scale")
	test("palette mode limits the color count", _palette_run, "palette_limit")
	test("the palette snap dithers between two close entries", _snap_dither_run, "snap_dithers")
	test("two identical frames merge the snap statistics", _snap_merge_run, "snap_merge")
	test("the sheet layout and JSON use the uniform tile", _layout_run, "sheet_layout")
	test("two identical exports produce identical bytes", _determinism_run, "sprite_determinism")
	test("an old outline key loads and does not outline the sprite", _legacy_outline_run, "legacy_outline")
	test("smooth normals vary one face and the normal sheet", _smooth_run, "smooth_normals")
	test("a red light and a blue ambient reach the sample", _light_color_run, "light_color")
	test("light energy scales the lit face", _energy_run, "light_energy")
	test("emission adds to the shaded color", _emission_run, "emission")
	test("the sprite follows the export light", _view_lighting_run, "view_lighting")
	test("a block casts a hard shadow on the plate", _shadow_overhang_run, "shadow_overhang")
	test("a wall casts a shadow at its base", _shadow_wall_run, "shadow_wall")
	test("a transparent cell casts no shadow", _shadow_transparent_run, "shadow_transparent")
	test("a locked light stays on screen while the turntable turns", _lock_turntable_run, "sprite_lock_turntable")
	test("a shadow falls away from the light", _shadow_direction_run, "shadow_direction")
	test("a metal tints its head-on highlight", _specular_metal_tint_run, "specular_metal_tint")
	test("a rough metal loses its highlight", _specular_rough_metal_run, "specular_rough_metal")
	test("a dielectric keeps its diffuse and adds a white highlight", _specular_dielectric_run, "specular_dielectric")
	test("a shadowed face adds no highlight", _specular_shadow_run, "specular_shadow")
	test("the stepped ramp folds the highlight and keeps a metal", _specular_ramp_run, "specular_ramp")
	test("the centre option keeps a turntable in place", _sprite_center_run, "sprite_center")
	test("the dither strength blends the Bayer threshold", _dither_run, "dither_strength")
	test("the dither follows the surface, not the tile", _dither_anchor_run, "dither_anchor")
	test("a turned isometric view keeps the model inside the tile", _iso_turn_run, "iso_turn_padding")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	State.clear_selection()
	State.symmetry_axes = 0
	exporter = plugin("ExportPlugin")
	exporter._restore_export_settings()
	prefix = "user://sprite_sampling_%s" % Time.get_ticks_usec()


func after_test() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path(prefix))
	var folder := DirAccess.open("user://")
	if folder != null:
		for file in folder.get_files():
			if file.begins_with(prefix.get_file()):
				DirAccess.remove_absolute(ProjectSettings.globalize_path("user://" + file))


func _lighting(direction: Vector3, color := Color.WHITE, energy := 1.0, ambient := Color.BLACK, ambient_energy := 0.0, shadows := false) -> Dictionary:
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
		"shadows": shadows,
		"shaded": true,
		"view_locked": false,
	}


func _settings(overrides: Dictionary) -> Dictionary:
	var base := {
		"first_frame": 0,
		"last_frame": 0,
		"view": "front",
		"views": 1,
		"pixels_per_voxel": 4,
		"pixel_art": true,
		"ramp_steps": 4,
		"dither": false,
		"palette": false,
		"palette_size": 32,
		"metadata": false,
		"normal": false,
		"specular": false,
		"lighting": _lighting(Vector3.BACK),
	}
	for key in overrides:
		base[key] = overrides[key]
	return base


func _export(name: String, overrides: Dictionary, keep_export_light := false) -> Dictionary:
	var path := prefix + "_" + name + ".png"
	var settings := _settings(overrides)
	if not keep_export_light:
		var export_settings: Dictionary = State.document.export_settings.duplicate()
		export_settings["lighting"] = settings.lighting
		State.document.export_settings = export_settings
	var error: Error = await exporter.export_sprite_sheet_settings(path, settings)
	var image: Image = null
	if error == OK:
		image = Image.new()
		if image.load(path) != OK:
			image = null
	return {"error": error, "path": path, "image": image, "settings": settings}


func _voxel_run() -> void:
	step("Given one red voxel and a four-pixel front view", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("voxel", {})
	step("Then the voxel fills a four by four block after one pixel of padding", func():
		expect(int(result.error) == OK, "the one-voxel sheet exports")
		var image: Image = result.image
		expect(image != null, "the one-voxel sheet loads")
		if image == null:
			return
		expect(image.get_size() == Vector2i(6, 6), "the tile holds the four-pixel content and two padding pixels")
		var inside_opaque := true
		var outside_clear := true
		for y in 6:
			for x in 6:
				var opaque: bool = image.get_pixel(x, y).a > 0.5
				var inside: bool = x >= 1 and x <= 4 and y >= 1 and y <= 4
				if inside:
					inside_opaque = inside_opaque and opaque
				else:
					outside_clear = outside_clear and not opaque
		expect(inside_opaque, "the voxel covers the four by four content rect")
		expect(outside_clear, "the padding stays transparent")
		var pixel := image.get_pixel(2, 2)
		expect(pixel.r8 == 255 and pixel.g8 == 0 and pixel.b8 == 0 and pixel.a8 == 255, "the lit front face keeps the exact red material")
	)


func _face_override_run() -> void:
	step("Given a red cell with a blue top face", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.get_voxel_frame(0).set_face_material(Vector3i.ZERO, 3, VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
	)
	var top: Dictionary = await _export("face_top", {"view": "top", "lighting": _lighting(Vector3.UP)})
	var front: Dictionary = await _export("face_front", {"view": "front", "lighting": _lighting(Vector3.BACK)})
	step("Then the top view samples the override and the front view the cell material", func():
		var top_image: Image = top.image
		var front_image: Image = front.image
		expect(int(top.error) == OK and top_image != null, "the top view exports")
		expect(int(front.error) == OK and front_image != null, "the front view exports")
		if top_image == null or front_image == null:
			return
		var top_pixel := top_image.get_pixel(2, 2)
		var front_pixel := front_image.get_pixel(2, 2)
		expect(top_pixel.r8 == 0 and top_pixel.g8 == 0 and top_pixel.b8 == 255, "the top view holds the blue override")
		expect(front_pixel.r8 == 255 and front_pixel.g8 == 0 and front_pixel.b8 == 0, "the front view holds the red cell material")
	)


func _isometric_run() -> void:
	step("Given the isometric projection", func():
		var pose: Dictionary = PIXEL_SPRITES.poses("isometric", 1, {}, Vector3.ZERO)[0]
		var step_x: Vector2 = PIXEL_SPRITES._project(pose, Vector3(1.0, 0.0, 0.0), 1.0)
		var step_y: Vector2 = PIXEL_SPRITES._project(pose, Vector3(0.0, 1.0, 0.0), 1.0)
		var step_z: Vector2 = PIXEL_SPRITES._project(pose, Vector3(0.0, 0.0, 1.0), 1.0)
		expect(step_x.is_equal_approx(Vector2(1.0, -0.5)), "one voxel along X steps one across and a half up")
		expect(step_z.is_equal_approx(Vector2(1.0, 0.5)), "one voxel along Z steps one across and a half down")
		expect(step_y.is_equal_approx(Vector2(0.0, -1.0)), "one voxel up moves one pixel up")
	)
	step("When one and then two voxels are sampled", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var single: Dictionary = await _export("iso_one", {"view": "isometric", "pixels_per_voxel": 4})
	step("Given the second voxel one step along X", func():
		State.document.set_cell(0, Vector3i(1, 0, 0), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var pair: Dictionary = await _export("iso_two", {"view": "isometric", "pixels_per_voxel": 4})
	step("Then the silhouette grows by four pixels across and two down", func():
		for result in [single, pair]:
			expect(int(result.error) == OK and result.image != null, "the isometric sheet exports")
		var single_image: Image = single.image
		var pair_image: Image = pair.image
		if single_image == null or pair_image == null:
			return
		var single_rect := single_image.get_used_rect()
		var pair_rect := pair_image.get_used_rect()
		expect(pair_rect.size.x - single_rect.size.x == 4, "the second voxel adds exactly four pixels across")
		expect(pair_rect.size.y - single_rect.size.y == 2, "the second voxel adds exactly two pixels")
	)


func _perspective_run() -> void:
	step("Given a two-cube and a perspective preview camera", func():
		for x in range(0, 2):
			for y in range(0, 2):
				for z in range(0, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		exporter._model_camera.set_view("isometric")
		exporter._model_camera.is_orthogonal = false
		exporter._model_camera.center_active()
	)
	var result: Dictionary = await _export("perspective", {"view": "current", "normal": true, "lighting": _lighting(Vector3(1.0, 1.0, 1.0))})
	step("Then the normal sheet shows the three visible faces with hard pixels", func():
		expect(int(result.error) == OK, "the perspective sheet exports")
		var normal := Image.new()
		expect(normal.load(exporter.normal_path(result.path)) == OK, "the normal sheet loads")
		var colors := {}
		var hard := true
		var opaque := 0
		for y in normal.get_height():
			for x in normal.get_width():
				var pixel := normal.get_pixel(x, y)
				hard = hard and (pixel.a8 == 0 or pixel.a8 == 255)
				if pixel.a8 == 255:
					opaque += 1
					colors[pixel.to_rgba32()] = true
		expect(hard, "a perspective pixel is opaque or transparent")
		expect(opaque > 8, "the perspective cube covers several pixels")
		expect(colors.size() == 3, "the cube shows three distinct face normals")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(exporter.normal_path(result.path)))
	)


func _zoom_invariance_run() -> void:
	step("Given a two-cube and a framed perspective preview camera", func():
		for x in range(0, 2):
			for y in range(0, 2):
				for z in range(0, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		exporter._model_camera.set_view("isometric")
		exporter._model_camera.is_orthogonal = false
		exporter._model_camera.center_active()
	)
	var framed: Dictionary = await _export("zoom_framed", {"view": "current"})
	step("When the user zooms the preview camera out", func():
		exporter._model_camera.zoom(2.0)
	)
	var zoomed: Dictionary = await _export("zoom_far", {"view": "current"})
	step("Then the sprite keeps its size and every pixel", func():
		expect(framed.image != null and zoomed.image != null, "both sheets load")
		if framed.image == null or zoomed.image == null:
			return
		expect(framed.image.get_size() == zoomed.image.get_size(), "the tile keeps the framed size")
		expect(framed.image.get_data() == zoomed.image.get_data(), "the zoom leaves every pixel")
	)
	step("When the user widens the lens", func():
		exporter._model_camera.set_field_of_view(80.0)
	)
	var wide: Dictionary = await _export("zoom_wide", {"view": "current"})
	step("Then the field of view reaches the sprite", func():
		expect(wide.image != null, "the wide sheet loads")
		if wide.image == null:
			return
		expect(wide.image.get_data() != framed.image.get_data() or wide.image.get_size() != framed.image.get_size(), "the wider lens changes the sprite")
	)


func _wide_lens_run() -> void:
	step("Given a four-cube and a 45 degree perspective camera", func():
		for x in range(0, 4):
			for y in range(0, 4):
				for z in range(0, 4):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		exporter._model_camera.set_view("isometric")
		exporter._model_camera.is_orthogonal = false
		exporter._model_camera.center_active()
	)
	var narrow: Dictionary = await _export("lens_narrow", {"view": "current", "normal": true})
	step("When the user sets the lens to 135 degrees", func():
		exporter._model_camera.set_field_of_view(135.0)
	)
	var wide: Dictionary = await _export("lens_wide", {"view": "current", "normal": true})
	step("Then the wide lens keeps every corner in front of the camera", func():
		var bounds: AABB = State.document.bounds()
		var pose: Dictionary = PIXEL_SPRITES.poses("current", 1, exporter._export_camera(), bounds.get_center(), bounds)[0]
		var origin: Vector3 = pose.origin
		var forward: Vector3 = pose.forward
		var focus: float = (Vector3(pose.pivot) - origin).dot(forward)
		expect(focus > bounds.size.length() * 0.5, "the camera sits outside the model")
		for index in 8:
			var along: float = (bounds.get_endpoint(index) - origin).dot(forward)
			expect(along > 0.0, "corner %d stays in front of the camera" % index)
	)
	step("Then the wide lens still renders the cube", func():
		expect(narrow.image != null and wide.image != null, "both sheets load")
		if narrow.image == null or wide.image == null:
			return
		var image: Image = wide.image
		var opaque := 0
		var hard := true
		for y in image.get_height():
			for x in image.get_width():
				var alpha: float = image.get_pixel(x, y).a
				hard = hard and (alpha == 0.0 or alpha == 1.0)
				if alpha > 0.5:
					opaque += 1
		expect(hard, "a wide-lens pixel is opaque or transparent")
		expect(opaque > 8, "the wide lens still covers several pixels")
		expect(image.get_width() > 8 and image.get_height() > 8, "the wide lens still has a content box")
		expect(image.get_data() != narrow.image.get_data(), "the wide lens changes the sprite")
	)


func _ramp_run() -> void:
	step("Given one white voxel and a light from +X", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var right: Dictionary = await _export("ramp_right", {"view": "right", "lighting": _lighting(Vector3.RIGHT)})
	var left: Dictionary = await _export("ramp_left", {"view": "left", "lighting": _lighting(Vector3.RIGHT)})
	step("Then the lit face takes the brightest step and the far face the darkest", func():
		var right_image: Image = right.image
		var left_image: Image = left.image
		expect(int(right.error) == OK and right_image != null, "the right view exports")
		expect(int(left.error) == OK and left_image != null, "the left view exports")
		if right_image == null or left_image == null:
			return
		expect(right_image.get_pixel(2, 2).r8 == 255, "the plus X face uses the brightest step")
		expect(left_image.get_pixel(2, 2).r8 == 0, "the minus X face uses the darkest step")
		expect(right_image.get_pixel(2, 2).r8 > left_image.get_pixel(2, 2).r8, "the light direction orders the two faces")
	)


func _transparency_run() -> void:
	step("Given a half-transparent green cell in front of a red cell", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.set_cell(0, Vector3i(0, 0, 1), VoxelFrame.material(Color(0.0, 1.0, 0.0, 0.5)))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("transparent", {})
	step("Then the ray passes through the translucent cell and hits the red one", func():
		expect(int(result.error) == OK and result.image != null, "the sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var seen := 0
		var hidden := 0
		var wrong := 0
		for y in image.get_height():
			for x in image.get_width():
				var pixel := image.get_pixel(x, y)
				if pixel.a8 == 0:
					continue
				seen += 1
				if pixel.r8 == 255 and pixel.g8 == 0 and pixel.b8 == 0:
					continue
				if pixel.g8 > 0 and pixel.r8 == 0:
					hidden += 1
				else:
					wrong += 1
		expect(seen > 0, "the opaque red cell is sampled")
		expect(hidden == 0, "no pixel shows the translucent cell")
		expect(wrong == 0, "every opaque pixel is the red cell behind the translucent one")
	)


func _constant_scale_run() -> void:
	step("Given one voxel, then a three-cube", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		for x in range(0, 3):
			for y in range(0, 3):
				for z in range(0, 3):
					State.document.set_cell(1, Vector3i(x, y, z), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("scale", {"last_frame": 1})
	step("Then both tiles use the same pixels per voxel", func():
		expect(int(result.error) == OK and result.image != null, "the two-frame sheet exports")
		var image: Image = result.image
		if image == null:
			return
		expect(image.get_height() == 14, "the tile follows the larger frame")
		expect(image.get_width() == 14 + SPRITE_GAP + 14, "both tiles share the largest content width")
		var first := image.get_region(Rect2i(0, 0, 14, 14)).get_used_rect()
		var second := image.get_region(Rect2i(14 + SPRITE_GAP, 0, 14, 14)).get_used_rect()
		expect(first.size == Vector2i(4, 4), "the single voxel stays four pixels at four pixels per voxel")
		expect(second.size == Vector2i(12, 12), "the three-cube covers twelve pixels at four pixels per voxel")
	)


func _palette_run() -> void:
	step("Given a red voxel, a blue voxel, and a two-color document palette", func():
		var entries: Array[PackedFloat32Array] = [VoxelFrame.material(Color.RED), VoxelFrame.material(Color.BLUE)]
		State.document.palette = entries
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.set_cell(0, Vector3i(2, 0, 0), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
	)
	var plain: Dictionary = await _export("palette_off", {"view": "isometric", "lighting": _lighting(Vector3(1.0, 0.4, 0.2))})
	var limited: Dictionary = await _export("palette_on", {"view": "isometric", "lighting": _lighting(Vector3(1.0, 0.4, 0.2)), "palette": true, "palette_size": 2})
	step("Then the palette reduces the shades to its entries", func():
		var plain_colors := _colors(plain.image)
		var limited_colors := _colors(limited.image)
		expect(plain_colors.size() > 2, "the ramp shades each face before quantisation")
		expect(limited_colors.size() == 2, "the palette keeps both of its two colors")
		expect(limited_colors.has(Color.RED.to_rgba32()), "the red entry survives")
		expect(limited_colors.has(Color.BLUE.to_rgba32()), "the blue entry survives")
	)


func _snap_dither_run() -> void:
	step("Given a shaded three-cube and four grey palette entries", func():
		var entries: Array[PackedFloat32Array] = []
		for level in 4:
			entries.append(VoxelFrame.material(Color8(48 + level * 56, 48 + level * 56, 48 + level * 56)))
		State.document.palette = entries
		for x in range(0, 3):
			for y in range(0, 3):
				for z in range(0, 3):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color8(128, 128, 128)))
		State.frames_changed.emit()
	)
	var settings := {"view": "isometric", "palette": true, "palette_size": 4, "lighting": _lighting(Vector3(1.0, 0.6, 0.3))}
	var first: Dictionary = await _export("snap_a", settings)
	var second: Dictionary = await _export("snap_b", settings)
	step("Then the snap reports its distance and keeps the color count", func():
		expect(int(first.error) == OK and int(second.error) == OK, "both palette sheets export")
		expect(first.image != null and second.image != null, "both palette sheets load")
		if first.image == null:
			return
		var stats: Dictionary = exporter._snap_stats
		expect(not stats.is_empty(), "quantise returns its snap statistics")
		expect(float(stats.get("mean", 0.0)) > 0.0, "the mean snap distance is above zero")
		expect(float(stats.get("p95", 0.0)) >= float(stats.get("mean", 0.0)), "the ninety-fifth percentile is not below the mean")
		expect(float(stats.get("over", 1.0)) >= 0.0 and float(stats.get("over", 1.0)) <= 1.0, "the over share is a ratio")
		expect(int(stats.get("count", 0)) > 0, "the snap counts the sampled pixels")
		expect(_colors(first.image).size() <= 4, "the palette keeps at most its own color count")
		expect(first.image.get_data() == second.image.get_data(), "the dithered sheet is reproducible")
	)
	step("Then a mid grey spreads over the two nearest entries", func():
		var palette = EXPORT_PALETTE.new(PackedColorArray([Color8(96, 96, 96), Color8(128, 128, 128)]))
		var rgba := PackedByteArray()
		rgba.resize(16 * 4)
		for index in 16:
			rgba[index * 4] = 112
			rgba[index * 4 + 1] = 112
			rgba[index * 4 + 2] = 112
			rgba[index * 4 + 3] = 255
		var stats: Dictionary = PIXEL_SPRITES.quantise(rgba, palette, 4)
		var seen := {}
		for index in 16:
			seen[rgba[index * 4]] = true
		expect(not stats.is_empty(), "quantise returns statistics for an opaque tile")
		expect(float(stats.get("mean", 0.0)) > 0.0, "the mid grey never matches an entry exactly")
		expect(seen.size() == 2, "the dither uses both close entries")
	)


func _snap_merge_run() -> void:
	step("Given two identical grey cubes and four grey palette entries", func():
		var entries: Array[PackedFloat32Array] = []
		for level in 4:
			entries.append(VoxelFrame.material(Color8(48 + level * 56, 48 + level * 56, 48 + level * 56)))
		State.document.palette = entries
		for x in range(0, 3):
			for y in range(0, 3):
				for z in range(0, 3):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color8(128, 128, 128)))
		State.document.add_frame(0)
		State.frames_changed.emit()
	)
	var settings := {"view": "isometric", "views": 1, "palette": true, "palette_size": 4, "lighting": _lighting(Vector3(1.0, 0.6, 0.3))}
	var first: Dictionary = await _export("merge_single", settings)
	var single: Dictionary = exporter._snap_stats.duplicate()
	var pair_settings := settings.duplicate()
	pair_settings["last_frame"] = 1
	var second: Dictionary = await _export("merge_double", pair_settings)
	var merged: Dictionary = exporter._snap_stats.duplicate()
	step("Then the merged statistics cover both tiles", func():
		expect(int(first.error) == OK and int(second.error) == OK, "both palette sheets export")
		expect(first.image != null and second.image != null, "both palette sheets load")
		expect(not single.is_empty() and not merged.is_empty(), "both exports report snap statistics")
		expect(int(single.get("count", 0)) > 0, "the single export counts its sampled pixels")
		expect(int(merged.get("count", 0)) == 2 * int(single.get("count", 0)), "the merged count sums every colour tile")
		expect(is_equal_approx(float(merged.get("mean", 0.0)), float(single.get("mean", 0.0))), "two identical tiles keep the mean")
		expect(is_equal_approx(float(merged.get("over", 0.0)), float(single.get("over", 0.0))), "two identical tiles keep the over share")
		expect(is_equal_approx(float(merged.get("p95", 0.0)), float(single.get("p95", 0.0))), "two identical tiles keep the ninety-fifth percentile")
	)
	step("Then the two-frame sheet holds one counted tile twice", func():
		var single_image: Image = first.image
		var merged_image: Image = second.image
		if single_image == null or merged_image == null:
			return
		expect(merged_image.get_height() == single_image.get_height(), "the two-frame sheet keeps the tile height")
		expect(merged_image.get_width() == single_image.get_width() * 2 + SPRITE_GAP, "the two-frame sheet holds two tiles and their gap")
		var rects: Array = exporter.sheet_layout_tiles(2, single_image.get_size()).rects
		var first_tile: Image = merged_image.get_region(rects[0])
		var second_tile: Image = merged_image.get_region(rects[1])
		expect(first_tile.get_data() == second_tile.get_data(), "the copied frame writes the same tile twice")
		expect(_opaque_count(first_tile) == int(single.get("count", 0)), "the first tile holds every counted pixel")
		expect(_opaque_count(second_tile) == int(single.get("count", 0)), "the second tile holds every counted pixel")
	)


func _layout_run() -> void:
	step("Given three frames and two turntable views", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(0, 1, 0), VoxelFrame.material(Color.BLUE))
		State.document.add_frame()
		State.document.set_cell(2, Vector3i(1, 0, 0), VoxelFrame.material(Color.GREEN))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("layout", {"last_frame": 2, "views": 2, "metadata": true})
	step("Then the JSON rects match the uniform tile and the image size", func():
		expect(int(result.error) == OK and result.image != null, "the layout sheet exports")
		var image: Image = result.image
		if image == null:
			return
		expect(FileAccess.file_exists(result.path.get_basename() + ".json"), "the layout exports its JSON sidecar")
		var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(result.path.get_basename() + ".json"))
		expect(data.frames.size() == 6, "the JSON names every frame and view")
		expect(data.meta.size.w == image.get_width() and data.meta.size.h == image.get_height(), "the JSON size matches the PNG")
		var tile := Vector2i(int(data.frames[0].frame.w), int(data.frames[0].frame.h))
		var uniform := true
		var inside := true
		for frame in data.frames:
			uniform = uniform and int(frame.frame.w) == tile.x and int(frame.frame.h) == tile.y
			var rect := Rect2i(int(frame.frame.x), int(frame.frame.y), tile.x, tile.y)
			inside = inside and rect.size.x > 0 and rect.end.x <= image.get_width() and rect.end.y <= image.get_height()
		expect(uniform, "every tile uses the uniform tile size")
		expect(inside, "every tile stays inside the sheet")
		var layout: Dictionary = exporter.sheet_layout_tiles(6, tile)
		expect(layout.size == image.get_size(), "the sheet layout matches the sampled image")
		var overlap := false
		var gaps := true
		for first in data.frames.size():
			var a := Rect2i(int(data.frames[first].frame.x), int(data.frames[first].frame.y), tile.x, tile.y)
			if a.position.x > 0:
				gaps = gaps and (a.position.x == tile.x + SPRITE_GAP or (a.position.x % (tile.x + SPRITE_GAP)) == 0)
			for second in range(first + 1, data.frames.size()):
				var b := Rect2i(int(data.frames[second].frame.x), int(data.frames[second].frame.y), tile.x, tile.y)
				overlap = overlap or a.intersects(b)
		expect(not overlap, "no two tiles overlap")
		expect(gaps, "the tiles keep one pixel gap between them")
	)


func _determinism_run() -> void:
	step("Given a fixed model and settings", func():
		for x in range(0, 3):
			for y in range(0, 3):
				for z in range(0, 3):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color8(x * 40, y * 40, z * 40)))
		State.frames_changed.emit()
	)
	var first: Dictionary = await _export("determinism_a", {"view": "isometric", "normal": true, "specular": true, "lighting": _lighting(Vector3(1.0, 2.0, 3.0))})
	var second: Dictionary = await _export("determinism_b", {"view": "isometric", "normal": true, "specular": true, "lighting": _lighting(Vector3(1.0, 2.0, 3.0))})
	step("Then both exports hold identical bytes", func():
		expect(int(first.error) == OK and int(second.error) == OK, "both exports complete")
		var color_a := FileAccess.get_file_as_bytes(first.path)
		var color_b := FileAccess.get_file_as_bytes(second.path)
		expect(color_a == color_b, "the color sheets match byte for byte")
		var normal_a := FileAccess.get_file_as_bytes(exporter.normal_path(first.path))
		var normal_b := FileAccess.get_file_as_bytes(exporter.normal_path(second.path))
		expect(normal_a == normal_b, "the normal sheets match byte for byte")
		var specular_a := FileAccess.get_file_as_bytes(exporter.specular_path(first.path))
		var specular_b := FileAccess.get_file_as_bytes(exporter.specular_path(second.path))
		expect(specular_a == specular_b, "the specular sheets match byte for byte")
	)
	for path in [exporter.normal_path(first.path), exporter.specular_path(first.path), exporter.normal_path(second.path), exporter.specular_path(second.path)]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _legacy_outline_run() -> void:
	var path := prefix + "_legacy.lve"
	step("Given a document saved with the old outline keys", func():
		State.document.export_settings = {"outline": true, "outline_color": Color.BLACK, "seam": true}
		expect(State.document.save_file(path) == OK, "the legacy document saves")
		var loaded := VoxelDocument.load_file(path)
		expect(loaded != null, "the legacy document loads")
		expect(loaded != null and loaded.export_settings.has("outline") and loaded.export_settings.has("outline_color"), "the loaded document keeps the legacy outline keys")
		if loaded != null:
			State.document = loaded
		exporter._restore_export_settings()
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("legacy_outline", {})
	step("Then the sprite has no outline and the export ignores the legacy keys", func():
		expect(int(result.error) == OK and result.image != null, "the legacy document exports")
		var image: Image = result.image
		if image == null:
			return
		expect(image.get_pixel(0, 2).a8 == 0, "the sprite padding stays transparent")
	)


func _smooth_run() -> void:
	step("Given one white voxel in a smooth document", func():
		State.document.smooth_normals = true
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var smooth: Dictionary = await _export("smooth", {"view": "top", "pixels_per_voxel": 8, "normal": true, "lighting": _lighting(Vector3(1.0, 1.0, 0.0))})
	step("Then the face holds several shades and the normal is not axis aligned", func():
		expect(int(smooth.error) == OK, "the smooth sheet exports")
		expect(_colors(smooth.image).size() > 1, "the smooth face shades with more than one value")
		var normal := Image.new()
		expect(normal.load(exporter.normal_path(smooth.path)) == OK, "the smooth normal sheet loads")
		var off_axis := false
		for y in normal.get_height():
			for x in normal.get_width():
				var pixel := normal.get_pixel(x, y)
				if pixel.a8 == 255 and absi(pixel.r8 - 128) > 8 and absi(pixel.b8 - 128) > 8:
					off_axis = true
		expect(off_axis, "the normal sheet holds a normal that is not axis aligned")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(exporter.normal_path(smooth.path)))
	)
	step("When smooth normals are off", func():
		State.document.smooth_normals = false
	)
	var flat: Dictionary = await _export("flat", {"view": "top", "pixels_per_voxel": 8, "lighting": _lighting(Vector3(1.0, 1.0, 0.0))})
	step("Then the flat face uses one shade", func():
		expect(int(flat.error) == OK, "the flat sheet exports")
		expect(_colors(flat.image).size() == 1, "the flat face shades with one value")
	)


func _light_color_run() -> void:
	step("Given one white voxel, a red light, and a blue ambient", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var red: Dictionary = await _export("light_red", {"view": "right", "lighting": _lighting(Vector3.RIGHT, Color(1.0, 0.0, 0.0))})
	var blue: Dictionary = await _export("light_blue", {"view": "left", "lighting": _lighting(Vector3.RIGHT, Color.BLACK, 1.0, Color(0.0, 0.0, 1.0), 1.0)})
	step("Then the lit face takes the light color and the unlit face the ambient color", func():
		expect(int(red.error) == OK and red.image != null, "the red light sheet exports")
		expect(int(blue.error) == OK and blue.image != null, "the blue ambient sheet exports")
		if red.image == null or blue.image == null:
			return
		var lit: Color = red.image.get_pixel(2, 2)
		expect(lit.r8 == 255 and lit.g8 == 0 and lit.b8 == 0, "the lit face holds the red light")
		var unlit: Color = blue.image.get_pixel(2, 2)
		expect(unlit.r8 == 0 and unlit.g8 == 0 and unlit.b8 == 255, "the unlit face holds the blue ambient")
	)


func _energy_run() -> void:
	step("Given one white voxel and a white light", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var full: Dictionary = await _export("energy_full", {"view": "right", "lighting": _lighting(Vector3.RIGHT)})
	var half: Dictionary = await _export("energy_half", {"view": "right", "lighting": _lighting(Vector3.RIGHT, Color.WHITE, 0.5)})
	step("Then half the energy halves the lit face", func():
		expect(int(full.error) == OK and full.image != null, "the full energy sheet exports")
		expect(int(half.error) == OK and half.image != null, "the half energy sheet exports")
		if full.image == null or half.image == null:
			return
		expect(full.image.get_pixel(2, 2).r8 == 255, "full energy gives the brightest face")
		expect(half.image.get_pixel(2, 2).r8 == 188, "half energy halves the linear light")
	)


func _emission_run() -> void:
	step("Given a white voxel with a red emission in the dark", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE, Color(0.2, 0.0, 0.0)))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("emission", {"lighting": _lighting(Vector3.RIGHT, Color.BLACK, 0.0)})
	step("Then the emission adds to the black shade", func():
		expect(int(result.error) == OK and result.image != null, "the emission sheet exports")
		if result.image == null:
			return
		var pixel: Color = result.image.get_pixel(2, 2)
		expect(pixel.r8 == 51 and pixel.g8 == 0 and pixel.b8 == 0, "the emission color is the whole shade")
	)


func _view_lighting_run() -> void:
	step("Given a red export light", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		_set_export_light(_lighting(Vector3.RIGHT, Color(1.0, 0.0, 0.0)))
	)
	var red: Dictionary = await _export("export_light_red", {"view": "right"}, true)
	step("Then the sprite uses the red export light", func():
		expect(int(red.error) == OK and red.image != null, "the red light sheet exports")
		if red.image == null:
			return
		var lit: Color = red.image.get_pixel(2, 2)
		expect(lit.r8 == 255 and lit.g8 == 0 and lit.b8 == 0, "the sprite uses the red export light")
	)
	step("When the export light changes to green", func():
		_set_export_light(_lighting(Vector3.RIGHT, Color(0.0, 1.0, 0.0)))
	)
	var green: Dictionary = await _export("export_light_green", {"view": "right"}, true)
	step("Then the next sprite uses the green export light", func():
		expect(int(green.error) == OK and green.image != null, "the green light sheet exports")
		if green.image == null:
			return
		var pixel: Color = green.image.get_pixel(2, 2)
		expect(pixel.r8 == 0 and pixel.g8 == 255 and pixel.b8 == 0, "the sprite reads the export light at render time")
	)


func _set_export_light(lighting: Dictionary) -> void:
	var export_settings: Dictionary = State.document.export_settings.duplicate()
	export_settings["lighting"] = lighting
	State.document.export_settings = export_settings


func _shadow_overhang_run() -> void:
	step("Given a plate and a tall block beside it", func():
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), VoxelFrame.material(Color.WHITE))
		for z in 4:
			for y in range(1, 4):
				State.document.set_cell(0, Vector3i(2, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var light := _lighting(Vector3(1.0, 0.35, 0.0))
	var shadow_light := _lighting(Vector3(1.0, 0.35, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var plain: Dictionary = await _export("shadow_plain", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": light})
	var shadowed: Dictionary = await _export("shadow_overhang", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": shadow_light})
	step("Then the block shadow uses the ambient term and the plain sheet stays lit", func():
		expect(int(plain.error) == OK and int(shadowed.error) == OK, "both sheets export")
		expect(plain.image != null and shadowed.image != null, "both sheets load")
		if plain.image == null or shadowed.image == null:
			return
		var plain_black := _black_pixels(plain.image)
		var shadow_black := _black_pixels(shadowed.image)
		expect(plain_black.is_empty(), "the unshadowed top sheet has no black pixels")
		expect(not shadow_black.is_empty(), "the block casts a shadow on the plate")
		if shadow_black.is_empty():
			return
		var point: Vector2i = shadow_black[0]
		var pixel: Color = shadowed.image.get_pixel(point.x, point.y)
		expect(pixel.r8 == 0 and pixel.g8 == 0 and pixel.b8 == 0 and pixel.a8 == 255, "the shadowed plate pixel is the ambient term")
		var plain_pixel: Color = plain.image.get_pixel(point.x, point.y)
		expect(plain_pixel.r8 == 255 and plain_pixel.g8 == 255 and plain_pixel.b8 == 255, "the same plate pixel is lit without shadows")
	)


func _shadow_wall_run() -> void:
	step("Given a ground plate and a wall", func():
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), VoxelFrame.material(Color.WHITE))
		for x in 4:
			for y in range(1, 4):
				State.document.set_cell(0, Vector3i(x, y, 2), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var light := _lighting(Vector3(0.0, 0.35, 1.0))
	var shadow_light := _lighting(Vector3(0.0, 0.35, 1.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var plain: Dictionary = await _export("wall_plain", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": light})
	var shadowed: Dictionary = await _export("wall_shadow", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": shadow_light})
	step("Then the wall shadows the ground at its base", func():
		expect(int(plain.error) == OK and int(shadowed.error) == OK, "both sheets export")
		expect(plain.image != null and shadowed.image != null, "both sheets load")
		if plain.image == null or shadowed.image == null:
			return
		expect(_black_pixels(plain.image).is_empty(), "the unshadowed ground is lit")
		expect(not _black_pixels(shadowed.image).is_empty(), "the wall shadows the ground at its base")
	)


func _shadow_direction_run() -> void:
	step("Given a wall on the low edge of a plate", func():
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), VoxelFrame.material(Color.WHITE))
		for y in range(1, 4):
			for z in 4:
				State.document.set_cell(0, Vector3i(0, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var away := _lighting(Vector3(1.0, 0.35, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var toward := _lighting(Vector3(-1.0, 0.35, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var lit: Dictionary = await _export("shadow_away", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": away})
	var dark: Dictionary = await _export("shadow_toward", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": toward})
	step("Then only a light beyond the wall shadows the plate", func():
		expect(int(lit.error) == OK and int(dark.error) == OK, "both sheets export")
		expect(lit.image != null and dark.image != null, "both sheets load")
		if lit.image == null or dark.image == null:
			return
		expect(_black_pixels(lit.image).is_empty(), "a light away from the plate leaves the plate lit")
		expect(not _black_pixels(dark.image).is_empty(), "a light beyond the wall shadows the plate")
	)


func _shadow_transparent_run() -> void:
	step("Given a plate under a transparent block", func():
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), VoxelFrame.material(Color.WHITE))
		for z in 4:
			for y in range(1, 4):
				State.document.set_cell(0, Vector3i(2, y, z), VoxelFrame.material(Color(1.0, 1.0, 1.0, 0.5)))
		State.frames_changed.emit()
	)
	var shadow_light := _lighting(Vector3(1.0, 0.35, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var result: Dictionary = await _export("shadow_transparent", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": shadow_light})
	step("Then the transparent block casts no shadow", func():
		expect(int(result.error) == OK and result.image != null, "the sheet exports")
		if result.image == null:
			return
		expect(_black_pixels(result.image).is_empty(), "the plate stays lit through the transparent block")
	)


func _lock_turntable_run() -> void:
	step("Given an overhang and a view-locked light", func():
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), VoxelFrame.material(Color.WHITE))
		for z in 4:
			for y in range(1, 4):
				State.document.set_cell(0, Vector3i(2, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var light := _lighting(Vector3(1.0, 0.35, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var locked := light.duplicate()
	locked.view_locked = true
	var first_pose: Dictionary = PIXEL_SPRITES.poses("top", 2, {}, Vector3.ZERO)[0]
	locked.view_basis = Basis(first_pose.right, first_pose.up, -first_pose.forward).inverse() * locked.basis
	var free: Dictionary = await _export("lock_free", {"view": "top", "views": 2, "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": light})
	var set: Dictionary = await _export("lock_set", {"view": "top", "views": 2, "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": locked})
	step("Then the lock keeps the light on the starting frame and turns it with the view", func():
		expect(int(free.error) == OK and int(set.error) == OK, "both sheets export")
		expect(free.image != null and set.image != null, "both sheets load")
		if free.image == null or set.image == null:
			return
		var tile := Vector2i((free.image.get_width() - SPRITE_GAP) / 2, free.image.get_height())
		var rects: Array = exporter.sheet_layout_tiles(2, tile).rects
		var free_first: Image = free.image.get_region(rects[0])
		var free_second: Image = free.image.get_region(rects[1])
		var set_first: Image = set.image.get_region(rects[0])
		var set_second: Image = set.image.get_region(rects[1])
		expect(set_first.get_data() == free_first.get_data(), "the lock leaves the starting frame unchanged")
		expect(set_second.get_data() != free_second.get_data(), "the locked light turns with the turntable")
		expect(not _black_pixels(free.image).is_empty(), "the export light still casts a shadow")
	)


func _specular_metal_tint_run() -> void:
	step("Given one red metal voxel, a light at the camera, and black ambient", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 1.0, 0.0))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("specular_metal", {"ramp_steps": 1, "lighting": _lighting(Vector3(0.0, 0.0, 1.0), Color(0.25, 0.25, 0.25))})
	step("Then the visible face is the metal-tinted highlight", func():
		expect(int(result.error) == OK and result.image != null, "the metal sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var pixel := image.get_pixel(2, 2)
		expect(pixel.r8 == 255 and pixel.g8 == 0 and pixel.b8 == 0 and pixel.a8 == 255, "the head-on face is the metal-tinted highlight")
	)


func _specular_rough_metal_run() -> void:
	step("Given the same red metal voxel with roughness one", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 1.0, 1.0))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("specular_rough", {"ramp_steps": 1, "lighting": _lighting(Vector3(0.0, 0.0, 1.0), Color(0.25, 0.25, 0.25))})
	step("Then the face holds no diffuse and no highlight", func():
		expect(int(result.error) == OK and result.image != null, "the rough metal sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var pixel := image.get_pixel(2, 2)
		expect(pixel.r8 == 30 and pixel.g8 == 0 and pixel.b8 == 0 and pixel.a8 == 255, "the rough metal loses its highlight")
	)


func _specular_dielectric_run() -> void:
	step("Given one red dielectric voxel with a light at the camera", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 0.0, 0.0))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("specular_dielectric", {"ramp_steps": 1, "lighting": _lighting(Vector3(0.0, 0.0, 1.0), Color(0.25, 0.25, 0.25))})
	step("Then the red diffuse saturates and the highlight adds equal green and blue", func():
		expect(int(result.error) == OK and result.image != null, "the dielectric sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var pixel := image.get_pixel(2, 2)
		expect(pixel.r8 == 255, "the red diffuse and the white highlight set the red channel")
		expect(pixel.g8 == pixel.b8, "the white highlight adds the same green and blue")
		expect(pixel.g8 == 255, "the white highlight saturates green and blue")
	)


func _specular_ramp_run() -> void:
	step("Given a glossy red dielectric under four ramp steps", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 0.0, 0.0))
		State.frames_changed.emit()
	)
	var dielectric: Dictionary = await _export("ramp_dielectric", {"ramp_steps": 4, "lighting": _lighting(Vector3(0.0, 0.0, 1.0), Color(0.25, 0.25, 0.25))})
	step("When the same voxel is a rough metal", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 1.0, 1.0))
		State.frames_changed.emit()
	)
	var metal: Dictionary = await _export("ramp_metal", {"ramp_steps": 4, "lighting": _lighting(Vector3(0.0, 0.0, 1.0), Color(0.25, 0.25, 0.25))})
	step("Then the dielectric folds the highlight and the metal keeps its light", func():
		expect(int(dielectric.error) == OK and dielectric.image != null, "the dielectric sheet exports")
		expect(int(metal.error) == OK and metal.image != null, "the metal sheet exports")
		var dielectric_image: Image = dielectric.image
		var metal_image: Image = metal.image
		if dielectric_image == null or metal_image == null:
			return
		var face := dielectric_image.get_pixel(2, 2)
		expect(face.r8 > 0, "the dielectric keeps its lit step")
		expect(face.g8 == 0 and face.b8 == 0, "the dielectric holds no additive white highlight")
		var metal_face := metal_image.get_pixel(2, 2)
		expect(metal_face.r8 == 30, "the metal keeps its specular light")
	)


func _specular_shadow_run() -> void:
	step("Given a red metal plate with a block between the plate and the light", func():
		var material := VoxelFrame.material(Color.RED, VoxelFrame.DEFAULT_EMISSION, 1.0, 0.0)
		for x in 4:
			for z in 4:
				State.document.set_cell(0, Vector3i(x, 0, z), material)
		for z in 4:
			for y in range(1, 4):
				State.document.set_cell(0, Vector3i(2, y, z), material)
		State.frames_changed.emit()
	)
	var light := _lighting(Vector3(0.35, 1.0, 0.0), Color.WHITE, 1.0, Color.BLACK, 0.0, true)
	var result: Dictionary = await _export("specular_shadow", {"view": "top", "pixels_per_voxel": 4, "ramp_steps": 1, "lighting": light})
	step("Then the shadowed plate pixel is the ambient term only", func():
		expect(int(result.error) == OK and result.image != null, "the shadowed metal sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var shadow := _black_pixels(image)
		expect(not shadow.is_empty(), "the block casts a shadow on the plate")
		if shadow.is_empty():
			return
		var point: Vector2i = shadow[0]
		var pixel: Color = image.get_pixel(point.x, point.y)
		expect(pixel.r8 == 0 and pixel.g8 == 0 and pixel.b8 == 0 and pixel.a8 == 255, "the shadowed plate pixel adds no highlight")
		var lit := 0
		for y in image.get_height():
			for x in image.get_width():
				var other := image.get_pixel(x, y)
				if other.a8 == 255 and other.r8 > 0 and other.g8 == 0:
					lit += 1
		expect(lit > 0, "an unshadowed plate pixel keeps its highlight")
	)


func _dither_run() -> void:
	step("Given one white voxel under a light one step between ramp steps", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var lighting := _lighting(Vector3(0.52, 0.8541667, 0.0))
	var off: Dictionary = await _export("dither_off", {"view": "top", "pixels_per_voxel": 8, "ramp_steps": 4, "lighting": lighting})
	var full: Dictionary = await _export("dither_full", {"view": "top", "pixels_per_voxel": 8, "ramp_steps": 4, "dither_strength": 1.0, "lighting": lighting})
	var half: Dictionary = await _export("dither_half", {"view": "top", "pixels_per_voxel": 8, "ramp_steps": 4, "dither_strength": 0.5, "lighting": lighting})
	var legacy: Dictionary = await _export("dither_legacy", {"view": "top", "pixels_per_voxel": 8, "ramp_steps": 4, "dither": true, "lighting": lighting})
	step("Then zero rounds to one step and full strength dithers", func():
		expect(int(off.error) == OK and int(full.error) == OK and int(half.error) == OK and int(legacy.error) == OK, "every sheet exports")
		expect(_colors(off.image).size() == 1, "zero dither uses one shade")
		expect(_colors(full.image).size() == 2, "full dither uses two shades")
		expect(_colors(half.image).size() == 2, "half dither uses two shades")
		expect(full.image.get_data() != half.image.get_data(), "half strength changes the pattern")
		expect(full.image.get_data() == legacy.image.get_data(), "the old dither flag uses full strength")
	)


func _dither_anchor_run() -> void:
	step("Given a symmetric block and a view-locked light", func():
		for x in range(-3, 3):
			for y in range(-3, 3):
				for z in range(-3, 3):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var light := _lighting(Vector3(0.4, 0.5, 0.75))
	light.view_locked = true
	var first_pose: Dictionary = PIXEL_SPRITES.poses("front", 4, {}, Vector3.ZERO)[0]
	light.view_basis = Basis(first_pose.right, first_pose.up, -first_pose.forward).inverse() * light.basis
	var result: Dictionary = await _export("dither_anchor", {"view": "front", "views": 4, "pixels_per_voxel": 6, "ramp_steps": 4, "dither_strength": 1.0, "center": true, "lighting": light})
	step("Then the opposite views hold different dither cells", func():
		expect(int(result.error) == OK and result.image != null, "the turntable exports")
		var image: Image = result.image
		if image == null:
			return
		var tile := Vector2i((image.get_width() - SPRITE_GAP) / 2, (image.get_height() - SPRITE_GAP) / 2)
		var rects: Array = exporter.sheet_layout_tiles(4, tile).rects
		var first: Image = image.get_region(rects[0])
		var second: Image = image.get_region(rects[1])
		var before: PackedByteArray = first.get_data()
		var after: PackedByteArray = second.get_data()
		expect(before.size() == after.size(), "the two views keep one tile size")
		var opaque := 0
		var silhouette := 0
		var differing := 0
		for index in before.size() / 4:
			if before[index * 4 + 3] > 0:
				opaque += 1
			if before[index * 4 + 3] != after[index * 4 + 3]:
				silhouette += 1
			if before[index * 4] != after[index * 4] or before[index * 4 + 1] != after[index * 4 + 1] or before[index * 4 + 2] != after[index * 4 + 2]:
				differing += 1
		expect(opaque > 0, "the block draws opaque pixels")
		expect(silhouette == 0, "the opposite views share one silhouette")
		expect(differing > 0, "the dither follows the surface, so the two views differ")
		expect(float(differing) < float(opaque) * 0.9, "the two views keep the same shading")
	)


func _iso_turn_run() -> void:
	step("Given a long bar seen from eight isometric views", func():
		for x in 20:
			State.document.set_cell(0, Vector3i(x, 0, 0), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
	)
	var result: Dictionary = await _export("iso_turn", {"view": "isometric", "views": 8, "pixels_per_voxel": 2})
	step("Then every turned view stays inside its own tile", func():
		expect(int(result.error) == OK and result.image != null, "the eight-view sheet exports")
		var image: Image = result.image
		if image == null:
			return
		var tile := Vector2i((image.get_width() - SPRITE_GAP * 2) / 3, (image.get_height() - SPRITE_GAP * 2) / 3)
		var layout: Dictionary = exporter.sheet_layout_tiles(8, tile)
		expect(layout.size == image.get_size(), "the sheet holds three by three tiles")
		var clipped := 0
		for rect: Rect2i in layout.rects:
			for y in tile.y:
				for x in tile.x:
					if x > 0 and y > 0 and x < tile.x - 1 and y < tile.y - 1:
						continue
					if image.get_pixel(rect.position.x + x, rect.position.y + y).a8 > 0:
						clipped += 1
		expect(clipped == 0, "no tile draws an opaque pixel on its border")
	)
	step("Then the turned box keeps the bar inside the tile", func():
		var bounds: AABB = State.document.bounds()
		var poses: Array[Dictionary] = PIXEL_SPRITES.poses("isometric", 8, exporter._export_camera(), bounds.get_center(), bounds)
		var box: Dictionary = PIXEL_SPRITES.content_box(poses[1], bounds, 2)
		expect(box.size == Vector2i(58, 4), "the forty-five degree view needs fifty-eight by four pixels")
	)


func _opaque_count(image: Image) -> int:
	var count := 0
	if image == null:
		return count
	for y in image.get_height():
		for x in image.get_width():
			if image.get_pixel(x, y).a8 >= 128:
				count += 1
	return count


func _black_pixels(image: Image) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if image == null:
		return result
	for y in image.get_height():
		for x in image.get_width():
			var pixel := image.get_pixel(x, y)
			if pixel.a8 == 255 and pixel.r8 == 0 and pixel.g8 == 0 and pixel.b8 == 0:
				result.append(Vector2i(x, y))
	return result


func _colors(image: Image) -> Dictionary:
	var colors := {}
	if image == null:
		return colors
	for y in image.get_height():
		for x in image.get_width():
			var pixel := image.get_pixel(x, y)
			if pixel.a8 > 0:
				colors[pixel.to_rgba32()] = true
	return colors

func _sprite_center_run() -> void:
	step("Given an off-centre bar and a wide perspective camera", func():
		for x in range(0, 9):
			State.document.set_cell(0, Vector3i(x, 0, 0), VoxelFrame.material(Color.WHITE))
		for y in range(1, 9):
			State.document.set_cell(0, Vector3i(8, y, 0), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		exporter._model_camera.set_view("isometric")
		exporter._model_camera.is_orthogonal = false
		exporter._model_camera.set_field_of_view(110.0)
		exporter._model_camera.center_active()
	)
	var loose: Dictionary = await _export("center_off", {"view": "current", "views": 6, "pixels_per_voxel": 4, "center": false})
	var tight: Dictionary = await _export("center_on", {"view": "current", "views": 6, "pixels_per_voxel": 4, "center": true})
	var bounds: AABB = State.document.bounds()
	var poses: Array[Dictionary] = PIXEL_SPRITES.poses("current", 6, exporter._export_camera(), bounds.get_center(), bounds)
	var centred: Array = PIXEL_SPRITES.content_boxes(poses, bounds, 4, true)
	var loose_boxes: Array = PIXEL_SPRITES.content_boxes(poses, bounds, 4, false)
	step("Then the centred sheet shares one anchor for every view", func():
		expect(centred[0].anchor == centred[4].anchor and centred[0].size == centred[4].size, "the centred boxes share one anchor")
		expect(loose_boxes[0].anchor != loose_boxes[4].anchor, "the loose boxes follow each view")
	)
	step("Then every centred view draws on one grid", func():
		var centred_shifts := {}
		for box in centred:
			centred_shifts[PIXEL_SPRITES.content_shift(box, PIXEL_SPRITES.content_tile(centred))] = true
		expect(centred_shifts.size() == 1, "every centred view uses one shift")
		var loose_shifts := {}
		for box in loose_boxes:
			loose_shifts[PIXEL_SPRITES.content_shift(box, PIXEL_SPRITES.content_tile(loose_boxes))] = true
		expect(loose_shifts.size() > 1, "the loose views shift on their own")
	)
	step("Then both sheets still render the model", func():
		expect(loose.image != null and tight.image != null, "both sheets load")
		if loose.image == null or tight.image == null:
			return
		expect(int(loose.error) == OK and int(tight.error) == OK, "both sheets export")
	)

extends "res://tests/test.gd"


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
	test("the shade ramp follows the light direction", _ramp_run, "shade_ramp")
	test("a translucent cell passes the ray through", _transparency_run, "transparency")
	test("two frames with different bounds keep one pixel scale", _constant_scale_run, "constant_scale")
	test("palette mode limits the color count", _palette_run, "palette_limit")
	test("the sheet layout and JSON use the uniform tile", _layout_run, "sheet_layout")
	test("two identical exports produce identical bytes", _determinism_run, "sprite_determinism")
	test("a new document starts without an outline", _outline_default_run, "outline_default")
	test("smooth normals vary one face and the normal sheet", _smooth_run, "smooth_normals")
	test("a red light and a blue ambient reach the sample", _light_color_run, "light_color")
	test("light energy scales the lit face", _energy_run, "light_energy")
	test("emission adds to the shaded color", _emission_run, "emission")
	test("the sprite follows the view light until the flag is off", _view_lighting_run, "view_lighting")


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


func _lighting(direction: Vector3, color := Color.WHITE, energy := 1.0, ambient := Color.BLACK, ambient_energy := 0.0) -> Dictionary:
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
		"view_locked": false,
		"view_basis": Basis.IDENTITY,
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
		"outline": false,
		"outline_color": Color(0.0, 0.0, 0.0, 1.0),
		"palette": false,
		"palette_size": 32,
		"use_view_lighting": false,
		"metadata": false,
		"normal": false,
		"specular": false,
		"lighting": _lighting(Vector3.BACK),
	}
	for key in overrides:
		base[key] = overrides[key]
	return base


func _export(name: String, overrides: Dictionary) -> Dictionary:
	var path := prefix + "_" + name + ".png"
	var settings := _settings(overrides)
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
	var outlined: Dictionary = await _export("voxel_outline", {"outline": true})
	step("Then the outline fills the empty neighbors of the silhouette", func():
		var image: Image = outlined.image
		expect(int(outlined.error) == OK and image != null, "the outlined sheet exports")
		if image == null:
			return
		var expected := true
		for y in 6:
			for x in 6:
				var corner: bool = (x == 0 or x == 5) and (y == 0 or y == 5)
				expected = expected and (image.get_pixel(x, y).a8 == 0) == corner
		expect(expected, "the outline covers the padding except the four corners")
		expect(image.get_pixel(0, 2).a8 == 255, "the outline sits outside the silhouette")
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
		expect(step_x.is_equal_approx(Vector2(1.0, 0.5)), "one voxel along X steps one across and a half down")
		expect(step_z.is_equal_approx(Vector2(-1.0, 0.5)), "one voxel along Z steps one across and a half down")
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
		expect(pair_rect.size.y - single_rect.size.y == 2, "the second voxel adds exactly two pixels down")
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
		expect(limited_colors.size() <= 2, "the palette limits the sheet to two colors")
		expect(limited_colors.size() > 0, "the palette keeps the drawn colors")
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


func _outline_default_run() -> void:
	step("Given a new document", func():
		expect(exporter.SPRITE_OPTION_DEFAULTS.outline == false, "the outline default is off")
		var sprite: Dictionary = exporter.current_export_settings().sprite
		expect(bool(sprite.outline) == false, "a new document reports no outline")
		expect(not exporter._sheet_settings.get_node("StyleRow/Outline").button_pressed, "the outline box starts unchecked")
	)
	step("When an older document saved an outline", func():
		State.document.export_settings["outline"] = true
		exporter._restore_export_settings()
	)
	step("Then the saved outline returns", func():
		expect(bool(exporter.current_export_settings().sprite.outline), "the saved outline is kept")
		expect(exporter._sheet_settings.get_node("StyleRow/Outline").button_pressed, "the outline box shows the saved choice")
		State.document.export_settings.erase("outline")
		exporter._restore_export_settings()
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
		expect(half.image.get_pixel(2, 2).r8 == 127, "half energy gives the half lit face")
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
	step("Given a red view light and a blue export light", func():
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.document.lighting_settings = _document_lighting(_lighting(Vector3.RIGHT, Color(1.0, 0.0, 0.0)))
		State.frames_changed.emit()
	)
	var on: Dictionary = await _export("view_light_on", {"view": "right", "lighting": _lighting(Vector3.RIGHT, Color(0.0, 0.0, 1.0)), "use_view_lighting": true})
	var off: Dictionary = await _export("view_light_off", {"view": "right", "lighting": _lighting(Vector3.RIGHT, Color(0.0, 0.0, 1.0)), "use_view_lighting": false})
	step("Then the flag selects the view light or the export light", func():
		expect(int(on.error) == OK and on.image != null, "the view light sheet exports")
		expect(int(off.error) == OK and off.image != null, "the export light sheet exports")
		if on.image == null or off.image == null:
			return
		var lit: Color = on.image.get_pixel(2, 2)
		expect(lit.r8 == 255 and lit.g8 == 0 and lit.b8 == 0, "the sprite uses the red view light")
		var blue: Color = off.image.get_pixel(2, 2)
		expect(blue.r8 == 0 and blue.g8 == 0 and blue.b8 == 255, "the sprite uses the blue export light")
	)
	step("When the view light changes to green", func():
		State.document.lighting_settings = _document_lighting(_lighting(Vector3.RIGHT, Color(0.0, 1.0, 0.0)))
	)
	var changed: Dictionary = await _export("view_light_changed", {"view": "right", "use_view_lighting": true})
	step("Then the next sprite uses the new view light", func():
		expect(int(changed.error) == OK and changed.image != null, "the changed sheet exports")
		if changed.image == null:
			return
		var pixel: Color = changed.image.get_pixel(2, 2)
		expect(pixel.r8 == 0 and pixel.g8 == 255 and pixel.b8 == 0, "the sprite reads the view light at render time")
	)


func _document_lighting(lighting: Dictionary) -> Dictionary:
	var color: Color = lighting.color
	color.a = float(lighting.energy)
	var ambient: Color = lighting.ambient_color
	ambient.a = float(lighting.ambient_energy)
	return {
		"basis": lighting.basis,
		"color": color,
		"ambient_color": ambient,
		"shadows": lighting.shadows,
		"shaded": lighting.shaded,
		"view_locked": lighting.view_locked,
		"view_basis": lighting.view_basis,
	}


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

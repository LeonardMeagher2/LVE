extends "res://tests/test.gd"


const DitherMask := preload("res://Globals/State/Tools/DitherMask.gd")
const SurfaceMask := preload("res://Globals/State/Tools/SurfaceMask.gd")

var _settings := preload("res://plugins/paint/PaintSettings.tres")
var viewport: SubViewport
var center := Vector2.ZERO
var target := VoxelPicking.NONE
var face := -1
var _gray := Color.from_rgba8(150, 150, 150)
var _red := Color.from_rgba8(200, 60, 60)
var _source := {}
var _shown := {}
var _move_pos := Vector2.ZERO


func _ready() -> void:
	timeout = 30.0
	test("the 3D Bayer order and surface fraction are exact", _mask, "mask")
	test("the dither brush writes only masked pressed faces", _paint, "paint")
	test("the dither density changes the pressed-face share", _density, "density")
	test("the dither pattern starts at the stroke origin", _origin, "origin")
	test("the dither preview matches the pressed-face write", _preview, "preview")
	test("the dither preview follows a cursor move in the same frame", _preview_move, "preview_move")
	test("the dither mask follows the mirrored stamp", _symmetry, "symmetry")


func before_test() -> void:
	_settings.tool = PaintToolSettings.Tools.DITHER
	_settings.diameter = 8
	_settings.shape = StampToolSettings.BrushShape.CUBE
	_settings.pixel_perfect = false
	_settings.dither_density = 0.5
	State.current_color = _red
	State.symmetry_axes = 0
	State.slice_enabled = false
	viewport = editor_viewport()
	viewport.get_parent().stretch = false
	viewport.size = Vector2i(800, 500)
	center = Vector2(400.0, 250.0)
	activate_tool("paint")
	select_toolbar_item("paint", "Dither Brush")
	_fill_block(12)


func _fill_block(radius: int) -> void:
	var frame := State.get_current_voxel_frame()
	var cells := {}
	for z in range(-radius, radius + 1):
		for y in range(-radius, radius + 1):
			for x in range(-radius, radius + 1):
				cells[Vector3i(x, y, z)] = VoxelFrame.material(_gray)
	frame.set_cells(cells)
	sync_viewport()


func _aim_center() -> void:
	var pick := aim(center)
	expect(pick.hit != VoxelPicking.NONE, "the center aim hits the block")
	target = pick.target
	face = VoxelFrame.face_index(pick.entry)
	expect(face >= 0, "the center aim reports a face")


func _pattern() -> Dictionary:
	var pattern: Dictionary = _settings.pattern()
	expect(not pattern.is_empty(), "the brush pattern is ready")
	return pattern


func _surface_candidates() -> Array:
	var frame := State.get_current_voxel_frame()
	var candidates: Array = []
	for cell_offset: Vector3i in _pattern():
		var cell := target + cell_offset
		if frame.has(cell) and SurfaceMask.is_face_exposed(frame, cell, face):
			candidates.append(cell_offset)
	return candidates


func _expected(density: float) -> Dictionary:
	var frame := State.get_current_voxel_frame()
	var selected := DitherMask.select_offsets(_pattern().keys(), target, density, frame, target, face)
	var cells := {}
	for cell_offset: Vector3i in selected:
		cells[target + cell_offset] = true
	return cells


func _actual_face() -> Dictionary:
	var frame := State.get_current_voxel_frame()
	var material := State.current_material
	var cells := {}
	for cell: Vector3i in face_cells(frame):
		if frame.face_material(cell, face) == material:
			cells[cell] = true
	return cells


func _same_set(first: Dictionary, second: Dictionary) -> bool:
	if first.size() != second.size():
		return false
	for cell in first:
		if not second.has(cell):
			return false
	return true


func _press(pos: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	event.position = pos
	viewport.push_input(event)


func _release(pos: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = false
	event.position = pos
	viewport.push_input(event)


func _click(pos: Vector2) -> void:
	_press(pos)
	_release(pos)


func _hover(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	viewport.push_input(event)


func _set_option(control_name: String, value: float) -> void:
	var options: Node = plugin("PaintPlugin")._options
	options.get_node("Brush/" + control_name).value = value


func _wait_cursor() -> void:
	var tool := active_tool_node("PaintPlugin")
	var cursor: MeshInstance3D = tool.get_node("FacePreview")
	var deadline := Time.get_ticks_msec() + 5000
	while (tool._hover_job != null or not cursor.is_settled()) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(tool._hover_job == null, "the pattern job finished")
	expect(cursor.is_settled(), "the cursor finished its preview")


func _mask() -> void:
	step("Given the 4 by 4 by 4 Bayer table and a solid block", func():
		_aim_center()
		var thresholds := {}
		for z in 4:
			for y in 4:
				for x in 4:
					thresholds[DitherMask.threshold(Vector3i(x, y, z), Vector3i.ZERO)] = true
		expect(thresholds.size() == 64, "the tile holds every threshold once")
	)
	step("Then the pressed-face fraction keeps the requested count", func():
		var frame := State.get_current_voxel_frame()
		var candidates := _surface_candidates()
		var half := DitherMask.select_offsets(_pattern().keys(), target, 0.5, frame, target, face)
		var none := DitherMask.select_offsets(_pattern().keys(), target, 0.0, frame, target, face)
		var all := DitherMask.select_offsets(_pattern().keys(), target, 1.0, frame, target, face)
		expect(not candidates.is_empty(), "the pattern reaches the pressed face")
		expect(half.size() == roundi(candidates.size() * 0.5), "half keeps half of the pressed faces")
		expect(none.is_empty(), "density zero keeps no cell")
		expect(all.size() == candidates.size(), "density one keeps every pressed face")
		var picked := {}
		for cell_offset in half:
			picked[cell_offset] = true
		expect(picked.size() == half.size(), "the selected cells are unique")
	)


func _paint() -> void:
	step("Given a solid gray block and a 50% dither stamp", func():
		_aim_center()
	)
	step("When the user clicks the center", func():
		_click(center)
	)
	step("Then only masked pressed faces are red", func():
		var expected := _expected(0.5)
		var actual := _actual_face()
		var candidates := _surface_candidates()
		expect(not expected.is_empty(), "the density keeps some pressed faces")
		expect(expected.size() == roundi(candidates.size() * 0.5), "the stroke keeps half of the pressed faces")
		expect(_same_set(actual, expected), "the stroke writes the selected faces")
		var all := DitherMask.select_offsets(_pattern().keys(), target, 1.0, State.get_current_voxel_frame(), target, face)
		expect(actual.size() < all.size(), "the stroke leaves some pressed faces unchanged")
		expect(State.get_current_voxel_frame().count() == 25 ** 3, "the dither brush adds no cell")
	)
	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)
	step("Then the block holds no face override", func():
		expect(face_override_count() == 0, "the undo drops every face")
	)


func _density() -> void:
	step("Given a solid gray block", func():
		_aim_center()
	)
	for density in [0.0, 0.25, 0.75, 1.0, 0.5]:
		step("When the user paints with density %.2f" % density, func():
			_set_option("DitherDensity", density)
			expect(is_equal_approx(_settings.dither_density, density), "the density setting follows the control")
			_click(center)
		)
		step("Then the painted share matches density %.2f" % density, func():
			var expected := _expected(density)
			var actual := _actual_face()
			var candidates := _surface_candidates()
			expect(_same_set(actual, expected), "the stroke uses the density-%.2f selection" % density)
			expect(actual.size() == roundi(candidates.size() * density), "the stroke keeps the requested face share")
		)
		step("When the user undoes the density-%.2f stroke" % density, func():
			State.undo_redo.undo()
		)
		step("Then the block holds no face override", func():
			expect(face_override_count() == 0, "the undo restores the density-%.2f stroke" % density)
		)


func _origin() -> void:
	step("Given a 25% dither stamp", func():
		_aim_center()
		_set_option("DitherDensity", 0.25)
		_hover(center)
	)
	await _wait_cursor()
	step("Then the hovered cell starts the preview pattern", func():
		_shown = active_tool_node("PaintPlugin").get_node("FacePreview").installed_cells()
		expect(_shown.has(target), "the cursor cell has the first threshold")
	)
	step("When the user clicks the origin", func():
		_click(center)
	)
	step("Then the origin face is painted", func():
		expect(_actual_face().has(target), "the first stroke cell is painted")
	)
	step("When the user undoes and moves to another cell", func():
		State.undo_redo.undo()
		var pos := center
		var pick := aim(pos)
		while pick.target == target:
			pos += Vector2(0.0, 10.0)
			pick = aim(pos)
		target = pick.target
		face = VoxelFrame.face_index(pick.entry)
		_move_pos = pos
		_hover(pos)
	)
	await _wait_cursor()
	step("Then the new cursor cell starts a new preview pattern", func():
		_shown = active_tool_node("PaintPlugin").get_node("FacePreview").installed_cells()
		expect(_shown.has(target), "the new stroke starts a new pattern")
	)
	step("When the user clicks the new origin", func():
		_click(_move_pos)
	)
	step("Then the new origin cell is painted", func():
		expect(_actual_face().has(target), "the new stroke starts at its own first cell")
	)


func _preview() -> void:
	step("Given a solid gray block and a 50% dither stamp", func():
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("Then the cursor shows the selected pressed faces", func():
		_shown = active_tool_node("PaintPlugin").get_node("FacePreview").installed_cells()
		var expected := _expected(0.5)
		expect(_same_set(_shown, expected), "the preview keeps half of the pressed faces")
	)
	step("When the user clicks the previewed cells", func():
		_click(center)
	)
	step("Then the write matches the preview exactly", func():
		expect(_same_set(_actual_face(), _shown), "the stroke writes the previewed cells")
	)
	step("When the user undoes and lowers the density", func():
		State.undo_redo.undo()
		_set_option("DitherDensity", 0.25)
		_hover(center)
	)
	await _wait_cursor()
	step("Then the cursor shows the lower face share", func():
		_shown = active_tool_node("PaintPlugin").get_node("FacePreview").installed_cells()
		expect(_same_set(_shown, _expected(0.25)), "the preview follows the density")
	)
	step("When the user clicks again", func():
		_click(center)
	)
	step("Then the write still matches the preview", func():
		expect(_same_set(_actual_face(), _shown), "the lower-density stroke writes the previewed cells")
	)


func _preview_move() -> void:
	step("Given a visible dither cursor", func():
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("When the user moves the cursor to another cell", func():
		var pos := center
		var pick := aim(pos)
		while pick.target == target:
			pos += Vector2(0.0, 10.0)
			pick = aim(pos)
		target = pick.target
		face = VoxelFrame.face_index(pick.entry)
		_move_pos = pos
		_hover(pos)
		var cursor: MeshInstance3D = active_tool_node("PaintPlugin").get_node("FacePreview")
		var expected := _expected(0.5)
		expect(cursor.is_settled(), "the inline preview installs in the same input")
		expect(_same_set(cursor.installed_cells(), expected), "the moved cursor shows the new pressed faces")
	)


func _symmetry() -> void:
	step("Given a solid block and X symmetry", func():
		State.symmetry_axes = 1
		State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
		_aim_center()
		_source = _expected(0.5)
	)
	step("When the user paints one dither stamp", func():
		_click(center)
	)
	step("Then the write is the mirrored face selection", func():
		var expected := _source.duplicate()
		var context := State.drawing_context()
		for cell: Vector3i in _source:
			expected[context.reflect(cell, 1)] = true
		expect(_same_set(_actual_face(), expected), "the symmetry mirrors the selected pressed faces")
	)

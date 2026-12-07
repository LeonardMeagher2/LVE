extends "res://tests/test.gd"


const STROKE_TOOL := preload("res://plugins/brush/StrokeTool.gd")
const PAINT_TOOL := preload("res://plugins/paint/PaintBrushTool.gd")
const DitherMask := preload("res://Globals/State/Tools/DitherMask.gd")
const NEIGHBORS := [
	Vector3i.LEFT,
	Vector3i.RIGHT,
	Vector3i.UP,
	Vector3i.DOWN,
	Vector3i.FORWARD,
	Vector3i.BACK,
]


var _gray := Color.from_rgba8(150, 150, 150)
var _red := Color.from_rgba8(200, 60, 60)
var _blue := Color.from_rgba8(60, 60, 200)

var _settings := preload("res://plugins/paint/PaintSettings.tres")
var viewport: SubViewport
var center := Vector2.ZERO
var target := VoxelPicking.NONE
var face := -1
var mirror := Vector3i.ZERO
var mirror_face := -1
var aim_pos := Vector2.ZERO
var expected := PackedFloat32Array()
var _tool: Node3D


func _ready() -> void:
	timeout = 30.0
	test("the paintbrush shows and writes the face option", _face_option, "face_option")
	test("the face option paints one face and keeps the cell material", _paint_face, "face_paint")
	test("the face brush paints the same face on a wide footprint", _paint_diameter, "face_paint_diameter")
	test("symmetry across X mirrors the painted face", _symmetry_x, "face_paint_symmetry_x")
	test("symmetry across Y mirrors the painted face", _symmetry_y, "face_paint_symmetry_y")
	test("symmetry across Z mirrors the painted face", _symmetry_z, "face_paint_symmetry_z")
	test("a face erase job clears the override", _paint_erase, "face_paint_erase")
	test("a press on an empty cell writes no face", _paint_empty, "face_paint_empty")
	test("a bulk erase clears the face of an emptied cell", _bulk_erase, "face_paint_bulk_erase")
	test("the face preview shows the face and keeps the cell material", _face_preview, "face_preview")
	test("the clear face option clears the face and keeps the cell", _clear_face, "face_clear")
	test("the dither face writes only the mask-selected cells", _dither_face, "face_dither")
	test("the spray face writes the pressed face on the sampled cells", _spray_face, "face_spray")
	test("the spray face mirrors with symmetry", _spray_face_symmetry, "face_spray_symmetry")


func before_test() -> void:
	_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
	_settings.diameter = 1
	_settings.shape = StampToolSettings.BrushShape.CUBE
	_settings.pixel_perfect = false
	_settings.faces = true
	State.stop()
	State.document = VoxelDocument.new()
	State.current_color = _red
	State.symmetry_axes = 0
	State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	State.slice_layers = 0
	State.floor_axis = Vector3.Axis.AXIS_Y
	State.floor_index = 0
	State.clear_selection()
	State.selection_changed.emit()
	State.undo_redo.clear_history()
	viewport = editor_viewport()
	viewport.get_parent().stretch = false
	viewport.size = Vector2i(800, 500)
	center = Vector2(400.0, 250.0)
	activate_tool("paint")
	select_toolbar_item("paint", "Paintbrush")
	_tool = active_tool_node("PaintPlugin")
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


func _aim_at(pos: Vector2) -> bool:
	var pick := aim(pos)
	target = pick.target
	face = VoxelFrame.face_index(pick.entry)
	return pick.hit != VoxelPicking.NONE and face >= 0


func _mirror_of(cell: Vector3i, axes: int) -> Vector3i:
	var reflected := cell
	for axis in 3:
		if axes & (1 << axis):
			reflected[axis] = -cell[axis]
	return reflected


func _exposed(frame: VoxelFrame, cell: Vector3i) -> bool:
	for neighbor: Vector3i in NEIGHBORS:
		if not frame.has(cell + neighbor):
			return true
	return false


func _hover(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	viewport.push_input(event)


func _screen_pos_of(cell: Vector3i) -> Vector2:
	return camera_rig().unproject_position(Vector3(cell))


func _select_tool(tool: int, item: String) -> void:
	_settings.tool = tool
	select_toolbar_item("paint", item)
	_tool = active_tool_node("PaintPlugin")


func _flat_plate(radius: int) -> void:
	var frame := State.get_current_voxel_frame()
	frame.clear()
	var cells := {}
	for z in range(-radius, radius + 1):
		for x in range(-radius, radius + 1):
			cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
	frame.set_cells(cells)
	State.document._bounds_dirty = true
	sync_viewport()


func _top_view() -> void:
	camera_rig().is_orthogonal = true
	camera_rig().set_view("top")
	camera_rig().center_on(State.get_current_voxel_frame().get_bounds())


func _wait_cursor() -> void:
	var cursor: MeshInstance3D = _tool.get_node("Cursor")
	var deadline := Time.get_ticks_msec() + 10000
	while (_tool._hover_job != null or not _tool.is_surface_preview_settled() or not cursor.is_settled()) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(_tool._hover_job == null, "the pattern job finished")
	expect(_tool.is_surface_preview_settled(), "the preview job finished")
	expect(cursor.is_settled(), "the cursor mesh finished")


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


func _wait_stroke() -> void:
	var deadline := Time.get_ticks_msec() + 10000
	while (State.edit_busy() or _tool._edit != null or _tool._job != null) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(not State.edit_busy(), "the stroke finished")


func _face_count(frame: VoxelFrame) -> int:
	var faces := 0
	for chunk: VoxelFrame.Chunk in frame.chunks.values():
		faces += chunk.face_materials.size()
	return faces


func _face_option() -> void:
	step("Given the paintbrush options", func():
		var button: Button = plugin("PaintPlugin")._options.get_node("FaceOptions/Faces")
		expect(button.visible, "the face option shows for the paintbrush")
		expect(button.button_pressed, "the face option follows the setting")
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the clear option shows when faces is on")
	)
	step("Then the face option shows for the spray and the dither", func():
		_settings.tool = PaintToolSettings.Tools.SPRAY
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the spray shows the face option")
		_settings.tool = PaintToolSettings.Tools.DITHER
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the dither shows the face option")
		_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
	)
	step("Then the face option shows for the fill without the clear option", func():
		_settings.tool = PaintToolSettings.Tools.FILL
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the fill shows the face option")
		expect(not plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the fill shows no clear option")
	)
	step("Then the face option hides for the eyedropper", func():
		_settings.tool = PaintToolSettings.Tools.EYEDROPPER
		expect(not plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the tool hides the face option")
		_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
		expect(_settings.faces, "the face setting stays on")
	)
	step("When the user turns the face option off", func():
		press_option("Paint one face of a voxel")
		expect(not _settings.faces, "the option writes the setting")
		expect(not plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the clear option hides with faces")
	)
	step("When the user turns the face option back on", func():
		press_option("Paint one face of a voxel")
		expect(_settings.faces, "the option turns the setting on")
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the clear option shows again")
	)
	step("When the user turns the clear option on", func():
		press_option("Clear the pressed face and keep the voxel")
		expect(_settings.clear_faces, "the clear option writes the setting")
		press_option("Clear the pressed face and keep the voxel")
		expect(not _settings.clear_faces, "the clear option turns the setting off")
	)
	step("When the user turns the face option off", func():
		press_option("Paint one face of a voxel")
		expect(not _settings.faces, "the option writes the setting")
	)
	step("Given the face option is off", func():
		_aim_center()
		expected = State.current_material
	)
	step("When the user clicks the block", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then the cell material holds the brush material", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.get_material(target) == expected, "the cell holds the brush material")
		expect(_face_count(frame) == 0, "the brush writes no face override")
	)


func _paint_face() -> void:
	step("Given a face brush on a gray block", func():
		expect(_settings.faces, "the face option is on")
		_aim_center()
		expected = State.current_material
		expect(State.get_current_voxel_frame().get_material(target) == VoxelFrame.material(_gray), "the aim cell is gray")
	)
	step("When the user clicks the block", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then the aimed face holds the brush material", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == expected, "the aimed face holds the brush material")
		expect(frame.get_material(target) == VoxelFrame.material(_gray), "the cell keeps its gray material")
		expect(frame.count() == 25 ** 3, "the face brush adds no voxel")
	)
	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)
	step("Then the face falls back to the cell material", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == VoxelFrame.material(_gray), "the undo drops the face override")
		expect(_face_count(frame) == 0, "the undo leaves no face override")
	)


func _paint_diameter() -> void:
	step("Given a diameter-3 face brush", func():
		_settings.diameter = 3
		_aim_center()
		expected = State.current_material
		expect(_settings.pattern().size() == 27, "the pattern holds twenty-seven cells")
	)
	step("When the user clicks the block", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then every existing footprint cell holds the same face", func():
		var frame := State.get_current_voxel_frame()
		var painted := 0
		var buried := 0
		for offset: Vector3i in _settings.pattern():
			var cell := target + offset
			if not frame.has(cell):
				continue
			expect(frame.face_material(cell, face) == expected, "the footprint cell holds the same face")
			expect(frame.get_material(cell) == VoxelFrame.material(_gray), "the footprint cell keeps its material")
			if not _exposed(frame, cell):
				buried += 1
			painted += 1
		expect(painted > 1, "the footprint covers several cells")
		expect(buried > 0, "the footprint also paints a buried cell")
		expect(frame.count() == 25 ** 3, "the face brush adds no voxel")
	)


func _symmetry(axes: int) -> void:
	step("Given symmetry on the origin and a face brush", func():
		State.symmetry_axes = axes
		State.symmetry_origin = Vector3.ZERO
		var found := false
		for candidate: Vector2 in [center, center + Vector2(140.0, 0.0), center + Vector2(0.0, 140.0), center + Vector2(140.0, 140.0)]:
			if not _aim_at(candidate):
				continue
			mirror = _mirror_of(target, axes)
			if mirror == target or not State.get_current_voxel_frame().has(mirror):
				continue
			mirror_face = VoxelFrame.mirror_face(face, axes)
			aim_pos = candidate
			found = true
			break
		expect(found, "the aim finds a source that its mirror does not cover")
		expected = State.current_material
	)
	step("When the user clicks the source cell", func():
		_click(aim_pos)
	)
	await _wait_stroke()
	step("Then the source and the mirror hold their faces", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == expected, "the source face holds the brush material")
		expect(frame.face_material(mirror, mirror_face) == expected, "the mirror face holds the brush material")
		expect(frame.get_material(mirror) == VoxelFrame.material(_gray), "the mirror cell keeps its material")
	)


func _symmetry_x() -> void:
	await _symmetry(1)


func _symmetry_y() -> void:
	await _symmetry(2)


func _symmetry_z() -> void:
	await _symmetry(4)


func _paint_erase() -> void:
	step("Given a red face on the aimed cell", func():
		_aim_center()
		var frame := State.get_current_voxel_frame()
		frame.set_face_material(target, face, VoxelFrame.material(_red))
		expect(frame.face_material(target, face) == VoxelFrame.material(_red), "the cell holds the face override")
	)
	step("When an erase face job runs on the cell", func():
		var frame := State.get_current_voxel_frame()
		var job = STROKE_TOOL.BrushJob.new()
		job.centers.assign([target])
		job.pattern = {Vector3i.ZERO: Color.WHITE}
		job.offsets = [Vector3i.ZERO]
		job.material = State.current_material
		job.face = face
		job.paint_faces = true
		job.erase_existing = true
		job.edit_context = State.drawing_context()
		job.edited_frame = VoxelFrame.job_frame(frame)
		job.run()
		frame.apply_published(job.changed_chunks, job.edited_frame)
		expect(job.changed_chunks.size() == 1, "the job publishes its chunk")
	)
	step("Then the face falls back to the cell material", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == VoxelFrame.material(_gray), "the erase drops the face override")
		expect(frame.has(target), "the erase keeps the cell")
	)


func _paint_empty() -> void:
	step("Given an empty frame and a face brush", func():
		State.get_current_voxel_frame().clear()
		sync_viewport()
		expect(State.get_current_voxel_frame().count() == 0, "the frame is empty")
	)
	step("When the user clicks the empty grid", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then the brush writes no cell and no face", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.count() == 0, "the face brush writes no cell")
		expect(_face_count(frame) == 0, "the face brush writes no face")
	)


func _bulk_erase() -> void:
	step("Given two cells in one chunk with two face overrides", func():
		var frame := State.get_current_voxel_frame()
		frame.clear()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(_gray))
		frame.set_cell(Vector3i.RIGHT, VoxelFrame.material(_gray))
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(_red))
		frame.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.UP), VoxelFrame.material(_blue))
		expect(frame.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(_red), "the first cell holds its face")
	)
	step("When a change set erases the first cell", func():
		State.get_current_voxel_frame().set_cells({Vector3i.ZERO: VoxelFrame.material(Color.TRANSPARENT)})
	)
	step("Then the erased cell leaves no face and the other cell keeps its face", func():
		var frame := State.get_current_voxel_frame()
		var chunk: VoxelFrame.Chunk = frame.chunks.get(Vector3i.ZERO)
		expect(chunk != null, "the chunk stays occupied")
		var slot := VoxelFrame.Chunk.cell_slot(Vector3i.ZERO)
		var remainder := false
		for index in 6:
			if chunk.face_materials.has(slot * 6 + index):
				remainder = true
		expect(not remainder, "the erased cell leaves no face override")
		expect(frame.has(Vector3i.RIGHT), "the other cell stays")
		expect(frame.face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.UP)) == VoxelFrame.material(_blue), "the other cell keeps its face")
	)


func _face_preview() -> void:
	step("Given a face brush over the block center", func():
		_settings.diameter = 1
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("Then the preview shows the aimed cell and writes nothing", func():
		var cursor: MeshInstance3D = _tool.get_node("Cursor")
		expect(cursor.installed_cells().has(target), "the preview shows the aimed cell")
		expect(cursor.mesh is ArrayMesh, "the face preview uses per-cell geometry")
		expect(cursor.mesh.get_surface_count() > 0, "the face preview has a surface")
		var frame := State.get_current_voxel_frame()
		expect(frame.get_material(target) == VoxelFrame.material(_gray), "the preview writes no cell")
		expect(_face_count(frame) == 0, "the preview writes no face")
	)
	step("Then the preview payload keeps the cell material and the pressed face", func():
		var job := PAINT_TOOL.SurfacePreviewJob.new()
		job.frame = State.get_current_voxel_frame()
		job.context = State.drawing_context()
		job.center = target
		job.pattern = {Vector3i.ZERO: Color.TRANSPARENT}
		job.display_color = State.current_color
		job.face = face
		job.material = State.current_material
		job.run()
		expect(job.payload != null, "the preview builds a payload")
		expect(job.payload.faces.has(target), "the payload carries the pressed face")
		expect(job.payload.faces[target][face] == State.current_material, "the pressed face holds the brush material")
		expect(job.payload.spots[target] == VoxelFrame.material(_gray), "the preview base is the cell material")
	)


func _clear_face() -> void:
	step("Given a red face on the aimed cell and the clear option", func():
		_settings.diameter = 1
		_settings.clear_faces = true
		_aim_center()
		var frame := State.get_current_voxel_frame()
		frame.set_face_material(target, face, VoxelFrame.material(_red))
		expect(frame.face_material(target, face) == VoxelFrame.material(_red), "the cell holds the face override")
		expect(_face_count(frame) == 1, "the fixture holds one face override")
	)
	step("When the user clicks the block", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then the pressed face is clear and the cell stays", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == VoxelFrame.material(_gray), "the face falls back to the cell material")
		expect(_face_count(frame) == 0, "the stroke leaves no face override")
		expect(frame.has(target), "the cell stays")
		expect(frame.get_material(target) == VoxelFrame.material(_gray), "the cell keeps its material")
	)
	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)
	step("Then the red face returns", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(target, face) == VoxelFrame.material(_red), "the undo restores the face")
		expect(_face_count(frame) == 1, "the undo restores one face override")
		_settings.clear_faces = false
	)


func _dither_face() -> void:
	step("Given a flat plate and a dither face brush", func():
		_select_tool(PaintToolSettings.Tools.DITHER, "Dither Brush")
		_settings.faces = true
		_settings.diameter = 8
		_settings.dither_density = 0.5
		_flat_plate(12)
		_top_view()
		_aim_center()
		expect(face == VoxelFrame.face_index(Vector3i.UP), "the top view presses the up face")
	)
	step("Then the face mask selects the same cells as the cell dither", func():
		var frame := State.get_current_voxel_frame()
		var offsets: Array = _settings.pattern().keys()
		var cell_selected := DitherMask.select_offsets(offsets, target, 0.5, frame, target)
		var face_selected := DitherMask.select_offsets(offsets, target, 0.5, frame, target, face)
		expect(not face_selected.is_empty(), "the face mask keeps some cells")
		expect(face_selected.size() == cell_selected.size(), "the flat plate gives the same count for both rules")
		var same := true
		for offset: Vector3i in face_selected:
			if not cell_selected.has(offset):
				same = false
		expect(same, "the face mask selects the same cells as the cell dither")
	)
	step("When the user hovers the plate", func():
		_hover(center)
	)
	await _wait_cursor()
	step("Then the cursor shows the face-selected cells", func():
		var frame := State.get_current_voxel_frame()
		var selected := DitherMask.filter_pattern(_settings.pattern(), target, 0.5, frame, target, face)
		var shown: Dictionary = _tool.get_node("Cursor").installed_cells()
		expect(shown.size() == selected.size(), "the preview shows the face-selected cells")
		for offset: Vector3i in selected:
			expect(shown.has(target + offset), "the preview holds each selected cell")
		expect(_face_count(frame) == 0, "the preview writes no face")
	)
	step("When the user clicks the plate", func():
		_click(center)
	)
	await _wait_stroke()
	step("Then only the selected cells hold the pressed face", func():
		var frame := State.get_current_voxel_frame()
		var offsets: Array = _settings.pattern().keys()
		var selected := DitherMask.select_offsets(offsets, target, 0.5, frame, target, face)
		expect(not selected.is_empty(), "the stroke keeps some faces")
		for offset: Vector3i in selected:
			var cell := target + offset
			expect(frame.face_material(cell, face) == State.current_material, "the selected cell holds the pressed face")
			expect(frame.get_material(cell) == VoxelFrame.material(_gray), "the selected cell keeps its material")
		expect(_face_count(frame) == selected.size(), "the stroke writes only the selected faces")
	)


func _spray_face() -> void:
	step("Given a plate and a spray face brush", func():
		_select_tool(PaintToolSettings.Tools.SPRAY, "Spray Can")
		_settings.faces = true
		_settings.spot_diameter = 1
		_settings.spray_size = 5
		_settings.speed = 4
		_flat_plate(12)
		_top_view()
		_aim_center()
		expect(face == VoxelFrame.face_index(Vector3i.UP), "the top view presses the up face")
		_tool.seed_spray(20261207)
		_hover(center)
	)
	step("When the user presses the plate", func():
		_press(center)
	)
	step("Then every sampled cell holds the pressed face and its material", func():
		var frame := State.get_current_voxel_frame()
		var cells: Array[Vector3i] = _tool.preview_cells()
		expect(not cells.is_empty(), "the press sampled cells")
		for cell in cells:
			expect(frame.face_material(cell, face) == State.current_material, "the sampled cell holds the pressed face")
			expect(frame.get_material(cell) == VoxelFrame.material(_gray), "the sampled cell keeps its material")
		expect(_face_count(frame) == cells.size(), "the spray writes one face per sampled cell")
		_release(center)
	)
	step("Then one undo covers the spray", func():
		expect(State.undo_redo.get_history_count() == 1, "the spray records one action")
		State.undo_redo.undo()
		expect(_face_count(State.get_current_voxel_frame()) == 0, "the undo drops every face")
	)


func _spray_face_symmetry() -> void:
	step("Given two exposed cells and Y symmetry between them", func():
		_select_tool(PaintToolSettings.Tools.SPRAY, "Spray Can")
		_settings.faces = true
		_settings.spot_diameter = 1
		_settings.spray_size = 1
		_settings.speed = 1
		var frame := State.get_current_voxel_frame()
		frame.clear()
		frame.set_cell(Vector3i(0, 3, 0), VoxelFrame.material(_gray))
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(_gray))
		State.symmetry_axes = 2
		State.symmetry_origin = Vector3(0.5, 1.5, 0.5)
		State.document._bounds_dirty = true
		sync_viewport()
		_top_view()
		aim_pos = _screen_pos_of(Vector3i(0, 3, 0))
		expect(_aim_at(aim_pos), "the aim hits the top cell")
		expect(target == Vector3i(0, 3, 0), "the aim picks the top cell")
		expect(face == VoxelFrame.face_index(Vector3i.UP), "the aim presses the up face")
		_tool.seed_spray(20261207)
	)
	step("When the user presses the top cell", func():
		_press(aim_pos)
	)
	step("Then the source holds the up face and the mirror holds the down face", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(Vector3i(0, 3, 0), VoxelFrame.face_index(Vector3i.UP)) == State.current_material, "the source holds the pressed face")
		expect(frame.face_material(Vector3i(0, 0, 0), VoxelFrame.face_index(Vector3i.DOWN)) == State.current_material, "the mirror holds the mirrored face")
		expect(frame.get_material(Vector3i(0, 3, 0)) == VoxelFrame.material(_gray), "the source keeps its material")
		expect(frame.get_material(Vector3i(0, 0, 0)) == VoxelFrame.material(_gray), "the mirror keeps its material")
		expect(_face_count(frame) == 2, "the spray writes two faces")
		_release(aim_pos)
	)

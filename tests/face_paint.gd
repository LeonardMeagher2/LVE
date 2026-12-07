extends "res://tests/test.gd"


const STROKE_TOOL := preload("res://plugins/brush/StrokeTool.gd")
const FACE_PREVIEW := preload("res://plugins/paint/FacePreview.gd")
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
var _clear_preview_material: Material
var _press_pos := Vector2.ZERO
var _drag_pos := Vector2.INF
var _press_cell := VoxelPicking.NONE
var _drag_cell := VoxelPicking.NONE
var _press_face := -1
var _drag_face := -1
var _path: Array[Vector3i] = []


func _ready() -> void:
	timeout = 30.0
	test("the paint tool shows the clear face option for its brush tools", _face_option, "face_option")
	test("the face option paints one face and keeps the cell material", _paint_face, "face_paint")
	test("the face brush paints the same face on a wide footprint", _paint_diameter, "face_paint_diameter")
	test("symmetry across X mirrors the painted face", _symmetry_x, "face_paint_symmetry_x")
	test("symmetry across Y mirrors the painted face", _symmetry_y, "face_paint_symmetry_y")
	test("symmetry across Z mirrors the painted face", _symmetry_z, "face_paint_symmetry_z")
	test("a face erase job clears the override", _paint_erase, "face_paint_erase")
	test("a press on an empty cell writes no face", _paint_empty, "face_paint_empty")
	test("a bulk erase clears the face of an emptied cell", _bulk_erase, "face_paint_bulk_erase")
	test("the face preview shows only the pressed face and keeps the cell material", _face_preview, "face_preview")
	test("the face preview grows with the brush diameter", _preview_quads, "face_preview_quads")
	test("the face preview mirrors the pressed faces with symmetry", _preview_symmetry, "face_preview_symmetry")
	test("the face preview uses a distinct clear material", _preview_clear, "face_preview_clear")
	test("the clear face option clears the face and keeps the cell", _clear_face, "face_clear")
	test("the dither face writes only the mask-selected cells", _dither_face, "face_dither")
	test("the spray face writes the pressed face on the sampled cells", _spray_face, "face_spray")
	test("the spray face mirrors with symmetry", _spray_face_symmetry, "face_spray_symmetry")
	test("a face job paints each center with its own face", _job_faces, "face_paint_job_faces")
	test("a cell in two footprints keeps both faces", _job_overlap, "face_paint_job_overlap")
	test("symmetry mirrors each per-center face", _job_faces_symmetry, "face_paint_job_symmetry")
	test("the dither mask selects with the per-center face", _job_faces_dither, "face_paint_job_dither")
	test("a drag paints the top face on the press and the side face on the drag", _drag_paint, "face_paint_drag")
	test("the face preview follows the drag face", _drag_preview, "face_paint_drag_preview")
	test("a face change on one cell paints the new face", _same_cell_face, "face_paint_same_cell")


func before_test() -> void:
	_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
	_settings.diameter = 1
	_settings.shape = StampToolSettings.BrushShape.CUBE
	_settings.pixel_perfect = false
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
	var cursor: MeshInstance3D = _tool.get_node("FacePreview")
	var deadline := Time.get_ticks_msec() + 10000
	while (_tool._hover_job != null or not _tool.is_surface_preview_settled() or not cursor.is_settled()) and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(_tool._hover_job == null, "the pattern job finished")
	expect(_tool.is_surface_preview_settled(), "the preview job finished")
	expect(cursor.is_settled(), "the face preview finished")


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


func _motion(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(event)


func _face_plane_point(cell: Vector3i, face_index: int) -> Vector3:
	var axis := face_index >> 1
	var normal := Vector3.ZERO
	normal[axis] = 1.0 if (face_index & 1) == 1 else -1.0
	return Vector3(cell) + normal * 0.49


func _aim_face_point(cell: Vector3i, face_index: int) -> Vector2:
	var pos := camera_rig().unproject_position(_face_plane_point(cell, face_index))
	var pick := aim(pos)
	expect(pick.hit != VoxelPicking.NONE, "the face point hits a cell")
	expect(pick.target == cell, "the face point hits its cell")
	expect(VoxelFrame.face_index(pick.entry) == face_index, "the face point enters through its face")
	return pos


func _setup_drag_view() -> void:
	camera_rig().is_orthogonal = true
	camera_rig().set_view("isometric")
	camera_rig().center_on(State.get_current_voxel_frame().get_bounds())
	sync_viewport()


func _setup_drag() -> void:
	_press_cell = Vector3i(0, 12, 0)
	_press_face = VoxelFrame.face_index(Vector3i.UP)
	_drag_cell = Vector3i(-12, 0, 0)
	_drag_face = VoxelFrame.face_index(Vector3i.LEFT)
	_press_pos = _aim_face_point(_press_cell, _press_face)
	_drag_pos = _aim_face_point(_drag_cell, _drag_face)
	_path = StrokeLine.cells(_press_cell, _drag_cell)
	_path.pop_front()
	expect(not _path.is_empty(), "the drag spans several cells")


func _run_face_job(frame: VoxelFrame, centers: Array, faces: Array, offsets: Array, pattern: Dictionary, context: VoxelFrame.EditContext, dither_density := -1.0, dither_origin := Vector3i.ZERO) -> void:
	var job := STROKE_TOOL.BrushJob.new()
	job.centers.assign(centers)
	job.faces = faces
	job.pattern = pattern
	job.offsets = offsets
	job.material = State.current_material
	job.paint_faces = true
	job.dither_density = dither_density
	job.dither_origin = dither_origin
	job.edit_context = context
	job.edited_frame = VoxelFrame.job_frame(frame)
	job.run()
	frame.apply_published(job.changed_chunks, job.edited_frame)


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
		var clear: Button = plugin("PaintPlugin")._options.get_node("FaceOptions/Clear")
		expect(clear.visible, "the clear option shows for the paintbrush")
		expect(not clear.button_pressed, "the clear option starts off")
	)
	step("Then the clear option shows for the spray and the dither", func():
		_settings.tool = PaintToolSettings.Tools.SPRAY
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the spray shows the clear option")
		_settings.tool = PaintToolSettings.Tools.DITHER
		expect(plugin("PaintPlugin")._options.get_node("FaceOptions/Clear").visible, "the dither shows the clear option")
		_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
	)
	step("Then the fill hides the clear option", func():
		_settings.tool = PaintToolSettings.Tools.FILL
		expect(not plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the fill hides the clear option")
	)
	step("Then the eyedropper hides the clear option", func():
		_settings.tool = PaintToolSettings.Tools.EYEDROPPER
		expect(not plugin("PaintPlugin")._options.get_node("FaceOptions").visible, "the eyedropper hides the clear option")
		_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
	)
	step("When the user turns the clear option on and off", func():
		press_option("Clear the pressed face and keep the voxel")
		expect(_settings.clear_faces, "the clear option writes the setting")
		press_option("Clear the pressed face and keep the voxel")
		expect(not _settings.clear_faces, "the clear option turns the setting off")
	)


func _paint_face() -> void:
	step("Given a face brush on a gray block", func():
		expect(_tool._paints_faces(), "the paintbrush paints the pressed face")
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


func _face_quad_faces(preview: MeshInstance3D) -> Array:
	var arrays: Array = preview.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var faces: Array = []
	var index := 0
	while index < vertices.size():
		var normal := normals[index]
		var center := (vertices[index] + vertices[index + 1] + vertices[index + 2] + vertices[index + 3]) * 0.25
		var axis := normal.abs().max_axis_index()
		var facing := 1.0 if normal[axis] > 0.0 else -1.0
		var cell := Vector3i(center.round())
		cell[axis] = roundi(center[axis] - facing * (0.5 + FACE_PREVIEW.FACE_OFFSET))
		faces.append([cell, axis * 2 + (1 if facing > 0.0 else 0)])
		index += 4
	return faces


func _has_face(faces: Array, cell: Vector3i, face: int) -> bool:
	for entry: Array in faces:
		if entry[0] == cell and entry[1] == face:
			return true
	return false


func _face_preview() -> void:
	step("Given a face brush over the block center", func():
		_settings.diameter = 1
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("Then the preview shows only the aimed face and writes nothing", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		expect(preview.installed_cells().has(target), "the preview shows the aimed cell")
		expect(preview.mesh is ArrayMesh, "the face preview uses a face mesh")
		expect(preview.mesh.get_surface_count() == 1, "the face preview has one surface")
		var arrays: Array = preview.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		expect(vertices.size() == 4, "the preview holds four vertices for one face")
		expect(indices.size() == 6, "the preview holds two triangles for one face")
		var frame := State.get_current_voxel_frame()
		expect(frame.get_material(target) == VoxelFrame.material(_gray), "the preview writes no cell")
		expect(_face_count(frame) == 0, "the preview writes no face")
	)
	step("Then the quad sits on the offset face plane with no cell body", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		var arrays: Array = preview.mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var axis := face >> 1
		var facing := 1.0 if (face & 1) == 1 else -1.0
		var normal := Vector3.ZERO
		normal[axis] = facing
		var plane := float(target[axis]) + facing * (0.5 + FACE_PREVIEW.FACE_OFFSET)
		var aligned := true
		for index in vertices.size():
			if normals[index].dot(normal) < 0.999:
				aligned = false
			if not is_equal_approx(vertices[index][axis], plane):
				aligned = false
		expect(aligned, "every quad vertex sits on the offset plane and faces outward")
		var box: AABB = preview.mesh.get_aabb()
		expect(is_zero_approx(box.size[axis]), "the quad has no thickness across the face")
		expect(is_equal_approx(box.size[(axis + 1) % 3], 1.0), "the quad spans one cell across")
		expect(is_equal_approx(box.size[(axis + 2) % 3], 1.0), "the quad spans one cell along")
	)
	step("Then the preview uses the brush material", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		var material := preview.material_override as StandardMaterial3D
		expect(material != null, "the paint preview has a lit material")
		expect(not preview.clear_display, "the paint preview is not a clear display")
		expect(material.albedo_color.is_equal_approx(VoxelFrame.material_color(State.current_material)), "the face uses the brush colour")
		expect(is_equal_approx(material.roughness, State.current_material[VoxelFrame.MATERIAL_ROUGHNESS]), "the face uses the brush roughness")
	)
	step("When the pointer leaves the block", func():
		var miss := PickResult.new()
		miss.hit = VoxelPicking.NONE
		miss.target = VoxelPicking.NONE
		_tool.update_visual(miss)
	)
	step("Then the face overlay hides", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		expect(not preview.visible, "the face overlay hides on a miss")
		expect(preview.installed_cells().is_empty(), "the hidden overlay holds no cell")
	)


func _preview_quads() -> void:
	var narrow := 0
	step("Given a diameter-1 face hover", func():
		_settings.diameter = 1
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("Then the preview holds one quad", func():
		narrow = _face_quad_faces(_tool.get_node("FacePreview")).size()
		expect(narrow == 1, "the diameter-1 hover holds one quad")
	)
	step("When the user sets the diameter to 3", func():
		_settings.diameter = 3
		_hover(center)
	)
	await _wait_cursor()
	step("Then the preview holds one quad per existing footprint cell", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		var faces := _face_quad_faces(preview)
		var frame := State.get_current_voxel_frame()
		var existing := 0
		for offset: Vector3i in _settings.pattern():
			if frame.has(target + offset):
				existing += 1
		expect(faces.size() > narrow, "the wider brush shows more quads")
		expect(faces.size() == existing, "every existing footprint cell holds one quad")
		for offset: Vector3i in _settings.pattern():
			var cell := target + offset
			if frame.has(cell):
				expect(_has_face(faces, cell, face), "each footprint cell holds the pressed face")
	)


func _preview_symmetry() -> void:
	step("Given X symmetry at the origin and a face brush", func():
		_settings.diameter = 1
		State.symmetry_axes = 1
		State.symmetry_origin = Vector3.ZERO
		var found := false
		for candidate: Vector2 in [center, center + Vector2(140.0, 0.0), center + Vector2(0.0, 140.0), center + Vector2(140.0, 140.0)]:
			if not _aim_at(candidate):
				continue
			mirror = _mirror_of(target, 1)
			if mirror == target or not State.get_current_voxel_frame().has(mirror):
				continue
			mirror_face = VoxelFrame.mirror_face(face, 1)
			aim_pos = candidate
			found = true
			break
		expect(found, "the aim finds a source that its mirror does not cover")
		_hover(aim_pos)
	)
	await _wait_cursor()
	step("Then the preview holds the source quad and the mirrored quad", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		var faces := _face_quad_faces(preview)
		expect(faces.size() == 2, "the preview holds two quads")
		expect(preview.installed_cells().has(target), "the preview shows the source cell")
		expect(preview.installed_cells().has(mirror), "the preview shows the mirrored cell")
		expect(_has_face(faces, target, face), "the source quad sits on the pressed face")
		expect(_has_face(faces, mirror, mirror_face), "the mirror quad sits on the mirrored face")
		State.symmetry_axes = 0
		State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	)


func _preview_clear() -> void:
	step("Given the clear option and a face hover", func():
		_settings.diameter = 1
		_settings.clear_faces = true
		_aim_center()
		_hover(center)
	)
	await _wait_cursor()
	step("Then the preview shows the clear material", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		var material := preview.material_override as StandardMaterial3D
		expect(preview.clear_display, "the clear preview reports its clear state")
		expect(material != null, "the clear preview has a material")
		expect(material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED, "the clear face is unshaded")
		expect(material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA, "the clear face is translucent")
		expect(material.albedo_color.a < 1.0, "the clear face shows the voxel behind it")
		expect(_face_quad_faces(preview).size() == 1, "the clear preview holds the pressed face quad")
		_clear_preview_material = material
	)
	step("When the user turns the clear option off", func():
		_settings.clear_faces = false
		_hover(center)
	)
	await _wait_cursor()
	step("Then the paint preview uses a different material", func():
		var preview: MeshInstance3D = _tool.get_node("FacePreview")
		expect(not preview.clear_display, "the paint preview is not a clear display")
		expect(preview.material_override != _clear_preview_material, "the paint face does not use the clear material")
		expect((preview.material_override as StandardMaterial3D).shading_mode != BaseMaterial3D.SHADING_MODE_UNSHADED, "the paint face is lit")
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
		var shown: Dictionary = _tool.get_node("FacePreview").installed_cells()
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


func _job_faces() -> void:
	step("Given two cells and two per-center faces", func():
		var frame := VoxelFrame.new()
		var first := Vector3i.ZERO
		var second := Vector3i(3, 0, 0)
		var up := VoxelFrame.face_index(Vector3i.UP)
		var side := VoxelFrame.face_index(Vector3i.RIGHT)
		frame.set_cells({first: VoxelFrame.material(_gray), second: VoxelFrame.material(_gray)})
		_run_face_job(frame, [first, second], [up, side], [Vector3i.ZERO], {Vector3i.ZERO: Color.WHITE}, VoxelFrame.EditContext.new())
		var material := State.current_material
		expect(frame.face_material(first, up) == material, "the first center holds the up face")
		expect(frame.face_material(second, side) == material, "the second center holds the side face")
		expect(frame.face_material(first, side) == VoxelFrame.material(_gray), "the first center does not take the side face")
		expect(frame.face_material(second, up) == VoxelFrame.material(_gray), "the second center does not take the up face")
		expect(_face_count(frame) == 2, "the job writes two faces")
	)


func _job_overlap() -> void:
	step("Given two adjacent cells and two overlapping footprints", func():
		var frame := VoxelFrame.new()
		var first := Vector3i.ZERO
		var second := Vector3i.RIGHT
		var up := VoxelFrame.face_index(Vector3i.UP)
		var side := VoxelFrame.face_index(Vector3i.RIGHT)
		var offsets := [Vector3i.ZERO, Vector3i.RIGHT]
		frame.set_cells({first: VoxelFrame.material(_gray), second: VoxelFrame.material(_gray)})
		_run_face_job(frame, [first, second], [up, side], offsets, {Vector3i.ZERO: Color.WHITE, Vector3i.RIGHT: Color.WHITE}, VoxelFrame.EditContext.new())
		var material := State.current_material
		expect(frame.face_material(first, up) == material, "the first center holds the up face")
		expect(frame.face_material(second, up) == material, "the overlap cell keeps the first footprint face")
		expect(frame.face_material(second, side) == material, "the overlap cell keeps the second footprint face")
		expect(_face_count(frame) == 3, "the overlap cell keeps both faces")
	)


func _job_faces_symmetry() -> void:
	step("Given X symmetry and two per-center faces", func():
		var frame := VoxelFrame.new()
		var source_a := Vector3i(2, 4, 0)
		var source_b := Vector3i(3, 5, 0)
		var mirror_a := Vector3i(-2, 4, 0)
		var mirror_b := Vector3i(-3, 5, 0)
		var up := VoxelFrame.face_index(Vector3i.UP)
		var side := VoxelFrame.face_index(Vector3i.RIGHT)
		var mirrored_side := VoxelFrame.face_index(Vector3i.LEFT)
		frame.set_cells({source_a: VoxelFrame.material(_gray), source_b: VoxelFrame.material(_gray), mirror_a: VoxelFrame.material(_gray), mirror_b: VoxelFrame.material(_gray)})
		var context := VoxelFrame.EditContext.new()
		context.axes = 1
		context.origin_twice = Vector3i.ZERO
		_run_face_job(frame, [source_a, source_b], [up, side], [Vector3i.ZERO], {Vector3i.ZERO: Color.WHITE}, context)
		var material := State.current_material
		expect(frame.face_material(source_a, up) == material, "the first source holds the up face")
		expect(frame.face_material(mirror_a, up) == material, "the first mirror keeps the up face")
		expect(frame.face_material(source_b, side) == material, "the second source holds the side face")
		expect(frame.face_material(mirror_b, mirrored_side) == material, "the second mirror holds the mirrored side face")
		expect(frame.face_material(mirror_b, side) == VoxelFrame.material(_gray), "the second mirror does not keep the unmirrored face")
		expect(_face_count(frame) == 4, "the job writes one face per source and mirror")
	)


func _job_faces_dither() -> void:
	var first := Vector3i.ZERO
	var second := Vector3i(1, 0, 0)
	var up := VoxelFrame.face_index(Vector3i.UP)
	var side := VoxelFrame.face_index(Vector3i.RIGHT)
	step("Given a three-by-three plate and two dither centers", func():
		var frame := State.get_current_voxel_frame()
		frame.clear()
		var cells := {}
		for z in range(-1, 2):
			for x in range(-1, 2):
				cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
		frame.set_cells(cells)
		_settings.diameter = 3
		expect(_settings.pattern().size() == 27, "the dither pattern holds twenty-seven cells")
	)
	step("When a face job runs with two per-center faces", func():
		var frame := State.get_current_voxel_frame()
		var pattern: Dictionary = _settings.pattern()
		var offsets: Array = pattern.keys()
		var up_selected := DitherMask.select_offsets(offsets, first, 0.5, frame, first, up)
		var side_selected := DitherMask.select_offsets(offsets, second, 0.5, frame, first, side)
		expect(not up_selected.is_empty(), "the up face keeps some cells")
		expect(not side_selected.is_empty(), "the side face keeps some cells")
		expect(up_selected != side_selected, "the two faces select different cells")
		_run_face_job(frame, [first, second], [up, side], offsets, pattern, State.drawing_context(), 0.5, first)
		var material := State.current_material
		for offset: Vector3i in up_selected:
			expect(frame.face_material(first + offset, up) == material, "the up selection holds the up face")
		for offset: Vector3i in side_selected:
			expect(frame.face_material(second + offset, side) == material, "the side selection holds the side face")
		var pairs := {}
		for offset: Vector3i in up_selected:
			var cell := first + offset
			pairs[Vector4i(cell.x, cell.y, cell.z, up)] = true
		for offset: Vector3i in side_selected:
			var cell := second + offset
			pairs[Vector4i(cell.x, cell.y, cell.z, side)] = true
		expect(_face_count(frame) == pairs.size(), "the job writes only the selected face pairs")
	)


func _drag_paint() -> void:
	step("Given an isometric view of the block and a face brush", func():
		_settings.diameter = 1
		_setup_drag_view()
		_setup_drag()
		expect(_press_face == VoxelFrame.face_index(Vector3i.UP), "the press faces up")
		expect(_drag_face != _press_face, "the drag faces a different side")
	)
	step("When the user presses the top face", func():
		_press(_press_pos)
	)
	step("Then the press alone paints the top face", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(_press_cell, _press_face) == State.current_material, "the press paints the top face")
	)
	step("When the user drags to the side face", func():
		_motion(_drag_pos)
	)
	step("When the user releases the brush", func():
		_release(_drag_pos)
	)
	await _wait_stroke()
	step("Then the drag centers hold the side face and the press keeps the top face", func():
		var frame := State.get_current_voxel_frame()
		var gray := VoxelFrame.material(_gray)
		expect(frame.face_material(_press_cell, _press_face) == State.current_material, "the press keeps the top face")
		expect(frame.face_material(_press_cell, _drag_face) == gray, "the press does not take the drag face")
		var painted := 1
		for cell in _path:
			expect(frame.has(cell), "the drag cell exists in the block")
			expect(frame.face_material(cell, _drag_face) == State.current_material, "the drag cell holds the side face")
			expect(frame.face_material(cell, _press_face) == gray, "the drag cell does not hold the top face")
			painted += 1
		expect(_face_count(frame) == painted, "the stroke writes one face per center")
	)


func _drag_preview() -> void:
	step("Given an isometric view of the block and a face brush", func():
		_settings.diameter = 1
		_setup_drag_view()
		_setup_drag()
	)
	step("When the user presses the top face", func():
		_press(_press_pos)
	)
	await _wait_cursor()
	step("Then the preview shows the top face", func():
		var faces := _face_quad_faces(_tool.get_node("FacePreview"))
		expect(_has_face(faces, _press_cell, _press_face), "the preview shows the pressed top face")
		expect(not _has_face(faces, _press_cell, _drag_face), "the preview does not show the side face yet")
	)
	step("When the user drags to the side face", func():
		_motion(_drag_pos)
	)
	await _wait_cursor()
	step("Then the preview follows the side face", func():
		var faces := _face_quad_faces(_tool.get_node("FacePreview"))
		expect(_tool._stroke_face == _drag_face, "the stroke face follows the drag")
		expect(_has_face(faces, _drag_cell, _drag_face), "the preview shows the drag side face")
		expect(not _has_face(faces, _press_cell, _press_face), "the preview leaves the pressed top face")
		_release(_drag_pos)
	)
	await _wait_stroke()


func _same_cell_face() -> void:
	step("Given a single cube cell and an isometric face brush", func():
		_settings.diameter = 1
		var frame := State.get_current_voxel_frame()
		frame.clear()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(_gray))
		State.document._bounds_dirty = true
		sync_viewport()
		camera_rig().is_orthogonal = true
		camera_rig().set_view("isometric")
		camera_rig().center_on(frame.get_bounds())
		_press_cell = Vector3i.ZERO
		_drag_cell = Vector3i.ZERO
		_press_face = VoxelFrame.face_index(Vector3i.UP)
		_drag_face = VoxelFrame.face_index(Vector3i.LEFT)
		_press_pos = _aim_face_point(_press_cell, _press_face)
		_drag_pos = _aim_face_point(_drag_cell, _drag_face)
		expect(_press_cell == _drag_cell, "the press and the drag use the same cell")
		expect(_press_face != _drag_face, "the press and the drag use different faces")
	)
	step("When the user presses the top face", func():
		_press(_press_pos)
	)
	step("Then the press paints the top face", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(_press_cell, _press_face) == State.current_material, "the press paints the top face")
	)
	step("When the user drags to the side face of the same cell", func():
		_motion(_drag_pos)
	)
	await _wait_cursor()
	step("Then the side face holds the brush and the top face stays", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_material(_press_cell, _drag_face) == State.current_material, "the drag paints the side face")
		expect(frame.face_material(_press_cell, _press_face) == State.current_material, "the press keeps the top face")
		expect(frame.get_material(_press_cell) == VoxelFrame.material(_gray), "the cell keeps its material")
		expect(_face_count(frame) == 2, "the stroke writes two faces on one cell")
		expect(_tool._stroke_face == _drag_face, "the stroke face follows the drag")
	)
	step("When the user releases the brush", func():
		_release(_drag_pos)
	)
	await _wait_stroke()

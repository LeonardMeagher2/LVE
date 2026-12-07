extends "res://tests/test.gd"


const TransformToolScript := preload("res://plugins/Transform/tools/TransformTool.gd")

var BASE_COLOR := Color.from_rgba8(200, 60, 60)
var FACE_COLOR := Color.from_rgba8(60, 200, 60)
var FACE_EMISSION := Color(0.15, 0.35, 0.55)
const FACE_METALLIC := 0.4
const FACE_ROUGHNESS := 0.35

const FACE_LEFT := 0
const FACE_RIGHT := 1
const FACE_DOWN := 2
const FACE_UP := 3
const FACE_FORWARD := 4
const FACE_BACK := 5

var viewport: SubViewport

var _originals_captured := false
var _original_size := Vector2i.ZERO
var _original_stretch := true
var _mouse_held := false
var _last_mouse_pos := Vector2.ZERO
var _plane_job = null


func _ready() -> void:
	test("the move tool carries a face override to the destination and clears the source", _move_run, "transform_faces_move")
	test("a move across a chunk boundary keeps the face override", _boundary_run, "transform_faces_boundary")
	test("a retargeted move preview restores the source face when it cancels", _retarget_run, "transform_faces_retarget")
	test("a moved voxel restores a covered voxel's face when it passes over it", _covered_run, "transform_faces_covered")
	test("the scale tool copies the face override to every destination cell", _scale_run, "transform_faces_scale")
	test("a negative scale axis flips the face override", _negative_scale_run, "transform_faces_negative_scale")
	test("a view-plane scale carries the face override to every cell", _view_scale_run, "transform_faces_view_scale")
	test("a quarter turn rotates the face override with the cell", _rotate_run, "transform_faces_rotate")
	test("the X, Y, and Z mirrors reflect the face override with the cell", _symmetry_run, "transform_faces_symmetry")
	test("a face on the symmetry plane keeps both symmetric overrides", _symmetry_plane_run, "transform_faces_symmetry_plane")


func before_test() -> void:
	_capture_originals_once()
	State.stop()
	State.current_frame = 0
	State.active_tag = 0
	State.selection.clear()
	State.undo_redo.clear_history()
	_frame().clear()
	State.symmetry_axes = 0
	State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	_reset_transform_settings()
	camera_rig().set_view("default")
	camera_rig().is_orthogonal = false


func after_test() -> void:
	await get_tree().process_frame
	_release_held_press()
	_stop_pending_transform()
	_restore_view_state()


func _move_run() -> void:
	step("Given a selected voxel with one plus X face override in the front view", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Move")
	)

	step("When the user drags the voxel one cell right and commits", func():
		_drag_voxels(Vector3i(1, 0, 0))
		_press_option("Commit")
	)

	step("Then the face override reaches the destination and the source is empty", func():
		expect(not _frame().has(Vector3i.ZERO), "the vacated cell is empty")
		_expect_face(Vector3i(1, 0, 0), FACE_RIGHT, _face_material())
		_expect_base(Vector3i(1, 0, 0))
		expect(_frame().face_material(Vector3i(1, 0, 0), FACE_LEFT) == _base_material(), "the opposite face falls back to the base material")
	)

	step("When the user undoes the move", func():
		State.undo_redo.undo()
	)

	step("Then the face override returns to the source cell", func():
		_expect_face(Vector3i.ZERO, FACE_RIGHT, _face_material())
		expect(not _frame().has(Vector3i(1, 0, 0)), "the destination cell is empty after the undo")
	)


func _boundary_run() -> void:
	step("Given a selected voxel on the minus side of a chunk boundary with a plus X face", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i(15, 0, 0), FACE_RIGHT)
		_select_cells([Vector3i(15, 0, 0)])
		camera_rig().center_active()
		activate_tool("transform")
		select_toolbar_item("transform", "Move")
		expect(VoxelFrame.chunk_position(Vector3i(15, 0, 0)) != VoxelFrame.chunk_position(Vector3i(16, 0, 0)), "the source and destination sit in different chunks")
	)

	step("When the user drags the voxel across the boundary and commits", func():
		_drag_voxels(Vector3i(1, 0, 0))
		_press_option("Commit")
	)

	step("Then the face override reaches the other chunk", func():
		expect(not _frame().has(Vector3i(15, 0, 0)), "the source chunk cell is empty")
		_expect_face(Vector3i(16, 0, 0), FACE_RIGHT, _face_material())
		_expect_base(Vector3i(16, 0, 0))
	)


func _retarget_run() -> void:
	step("Given a selected voxel with a plus X face override and the move tool", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Move")
	)

	step("When the user drags one cell right and then two cells right", func():
		_press_at(_screen(Vector3i.ZERO))
		_move_to(_screen(Vector3i(1, 0, 0)))
		expect(_frame().face_material(Vector3i(1, 0, 0), FACE_RIGHT) == _face_material(), "the first preview shows the face at the first destination")
		_move_to(_screen(Vector3i(2, 0, 0)))
		expect(_frame().face_material(Vector3i(2, 0, 0), FACE_RIGHT) == _face_material(), "the retargeted preview shows the face at the second destination")
		expect(_frame().face_overrides(Vector3i(1, 0, 0)).is_empty(), "the abandoned destination holds no face override")
	)

	step("When the user cancels the move", func():
		_press_option("Cancel")
	)

	step("Then the source face returns and no destination keeps a face", func():
		_expect_face(Vector3i.ZERO, FACE_RIGHT, _face_material())
		_expect_base(Vector3i.ZERO)
		expect(not _frame().has(Vector3i(1, 0, 0)), "the first destination is empty")
		expect(not _frame().has(Vector3i(2, 0, 0)), "the second destination is empty")
		expect(not State.undo_redo.has_undo(), "a cancelled move leaves no undo step")
	)


func _covered_run() -> void:
	var covered_color := Color.from_rgba8(40, 120, 40)
	step("Given a selected voxel and a stationary voxel with its own face in its path", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_frame().set_cell(Vector3i(1, 0, 0), VoxelFrame.material(covered_color))
		_frame().set_face_material(Vector3i(1, 0, 0), FACE_UP, _face_material())
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Move")
	)

	step("When the user drags the voxel onto the stationary voxel", func():
		_press_at(_screen(Vector3i.ZERO))
		_move_to(_screen(Vector3i(1, 0, 0)))
		expect(_frame().face_material(Vector3i(1, 0, 0), FACE_RIGHT) == _face_material(), "the moved face shows at the covered cell")
		expect(_frame().face_overrides(Vector3i(1, 0, 0)).size() == 1, "the covered cell keeps only the moved face")
	)

	step("When the user keeps dragging past the stationary voxel and commits", func():
		_move_to(_screen(Vector3i(2, 0, 0)))
		_release_at(_screen(Vector3i(2, 0, 0)))
		_press_option("Commit")
	)

	step("Then the stationary voxel returns with its own material and face", func():
		expect(_frame().get_material(Vector3i(1, 0, 0)) == VoxelFrame.material(covered_color), "the covered cell keeps its own base material")
		_expect_face(Vector3i(1, 0, 0), FACE_UP, _face_material())
		expect(_frame().face_overrides(Vector3i(1, 0, 0)).size() == 1, "the covered cell restores its one face override")
		_expect_face(Vector3i(2, 0, 0), FACE_RIGHT, _face_material())
		_expect_base(Vector3i(2, 0, 0))
		expect(not _frame().has(Vector3i.ZERO), "the source cell is empty")
	)


func _scale_run() -> void:
	step("Given a selected voxel with a plus X face and the scale tool in the front view", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Scale")
	)

	step("When the user doubles the shape from the pivot and commits", func():
		_drag_from_pivot(_current_center(), Vector3(4, 4, 0), Vector3(8, 8, 0))
		_press_option("Commit")
	)

	step("Then every destination cell carries the face override", func():
		expect(_frame().count() == 8, "the doubled voxel fills eight cells (has %d)" % _frame().count())
		for cell in _frame().positions():
			_expect_face(cell, FACE_RIGHT, _face_material())
			_expect_base(cell)
	)


func _negative_scale_run() -> void:
	step("Given a selected voxel with plus X and plus Y faces and uniform scale off", func():
		_view_setup()
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_frame().set_face_material(Vector3i.ZERO, FACE_UP, _face_material())
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Scale")
		press_option("Scale uniformly")
	)

	step("When the user drags past the pivot along the X axis only and commits", func():
		_drag_from_pivot(_current_center(), Vector3(4, 4, 0), Vector3(-4, 4, 0))
		_press_option("Commit")
	)

	step("Then the face on the negative axis flips and the other face stays", func():
		expect(_frame().count() == 1, "the mirrored voxel stays one cell (has %d)" % _frame().count())
		_expect_face(Vector3i.ZERO, FACE_LEFT, _face_material())
		_expect_face(Vector3i.ZERO, FACE_UP, _face_material())
		expect(_frame().face_material(Vector3i.ZERO, FACE_RIGHT) == _base_material(), "the positive X face falls back to the base material")
		_expect_base(Vector3i.ZERO)
	)


func _view_scale_run() -> void:
	step("Given a selected voxel with a plus X face and a view-plane scale in the default view", func():
		_view_setup()
		camera_rig().set_view("default")
		State.undo_redo.clear_history()
		_frame().clear()
		State.selection.clear()
		_paint_face(Vector3i.ZERO, FACE_RIGHT)
		_select_cells([Vector3i.ZERO])
		activate_tool("transform")
		select_toolbar_item("transform", "Scale")
		press_option("Scale uniformly")
	)

	step("When the user scales outward in the view plane and commits", func():
		_drag_from_pivot(_current_center(), Vector3(2, 2, 0), Vector3(4, 4, 0))
		_press_option("Commit")
	)

	step("Then every destination cell keeps the plus X face", func():
		expect(_frame().count() > 1, "the view scale fills more than one cell (has %d)" % _frame().count())
		for cell in _frame().positions():
			expect(_frame().face_overrides(cell).size() == 1, "cell %s holds exactly one face override" % cell)
			_expect_face(cell, FACE_RIGHT, _face_material())
			_expect_base(cell)
	)


func _rotate_run() -> void:
	var views := ["front", "right", "top"]
	var expected_faces := [FACE_UP, FACE_RIGHT, FACE_FORWARD]
	for index in views.size():
		var view_name: String = views[index]
		var expected_face: int = expected_faces[index]
		step("Given a voxel with a plus X face rotated a quarter turn in the %s view" % view_name, func():
			_view_setup()
			State.undo_redo.clear_history()
			_frame().clear()
			State.selection.clear()
			_paint_face(Vector3i.ZERO, FACE_RIGHT)
			_select_cells([Vector3i.ZERO])
			activate_tool("transform")
			select_toolbar_item("transform", "Rotate")
			camera_rig().set_view(view_name)
			_drag_screen(Vector2(0, -100))
			_press_option("Commit")
		)

		step("Then the plus X face turns into face %d in the %s view" % [expected_face, view_name], func():
			expect(_frame().count() == 1, "the rotation keeps the one voxel in the %s view (has %d)" % [view_name, _frame().count()])
			_expect_face(Vector3i.ZERO, expected_face, _face_material())
			_expect_base(Vector3i.ZERO)
		)


func _symmetry_run() -> void:
	var specs := [
		{"axis": 0, "drag": Vector3i(0, 1, 0), "canonical": Vector3i(0, 1, 0), "canonical_face": FACE_RIGHT, "mirror": Vector3i(-1, 1, 0), "mirror_face": FACE_LEFT, "face": FACE_RIGHT},
		{"axis": 1, "drag": Vector3i(1, 0, 0), "canonical": Vector3i(1, 0, 0), "canonical_face": FACE_UP, "mirror": Vector3i(1, -1, 0), "mirror_face": FACE_DOWN, "face": FACE_UP},
		{"axis": 2, "drag": Vector3i(0, 1, 0), "canonical": Vector3i(0, 1, 0), "canonical_face": FACE_BACK, "mirror": Vector3i(0, 1, -1), "mirror_face": FACE_FORWARD, "face": FACE_BACK},
	]
	for spec in specs:
		var axis: int = spec["axis"]
		step("Given one selected voxel with its face on the %d mirror axis" % axis, func():
			_view_setup()
			State.undo_redo.clear_history()
			_frame().clear()
			State.selection.clear()
			State.symmetry_axes = 1 << axis
			State.symmetry_origin = Vector3(-0.5, -0.5, -0.5)
			_paint_face(Vector3i.ZERO, spec["face"])
			_select_cells([Vector3i.ZERO])
			activate_tool("transform")
			select_toolbar_item("transform", "Move")
		)

		step("When the user drags the voxel and commits", func():
			_drag_voxels(spec["drag"])
			_press_option("Commit")
		)

		step("Then the mirrored cell holds the mirrored face on axis %d" % axis, func():
			var canonical: Vector3i = spec["canonical"]
			var mirror: Vector3i = spec["mirror"]
			expect(_frame().has(canonical), "the canonical cell %s is present" % canonical)
			expect(_frame().has(mirror), "the mirrored cell %s is present" % mirror)
			_expect_face(canonical, spec["canonical_face"], _face_material())
			_expect_face(mirror, spec["mirror_face"], _face_material())
			_expect_base(canonical)
			_expect_base(mirror)
			State.symmetry_axes = 0
		)


func _symmetry_plane_run() -> void:
	var cell := Vector3i.ZERO
	step("Given a transform job for a cell on the X symmetry plane with a plus X face", func():
		_plane_job = TransformToolScript.TransformJob.new()
		_plane_job.symmetry_axes = 1
		_plane_job.symmetry_origin_twice = Vector3i.ZERO
		_plane_job.source_positions.assign([cell])
		_plane_job.source_colors = {cell: FACE_COLOR}
		_plane_job.source_materials = {cell: _base_material()}
		_plane_job.source_faces = {cell: {FACE_RIGHT: _face_material()}}
		_plane_job.edited_frame = VoxelFrame.new()
		_plane_job.compute_destination()
	)

	step("When the job mirrors the destination", func():
		_plane_job._mirror_destination()
	)

	step("Then the cell holds both symmetric face overrides", func():
		var faces: Dictionary = _plane_job.destination_faces[cell]
		expect(faces.has(FACE_RIGHT) and faces.has(FACE_LEFT), "the cell holds the plus X and minus X face")
		expect(faces[FACE_RIGHT] == _face_material(), "the plus X face keeps its material")
		expect(faces[FACE_LEFT] == _face_material(), "the mirrored minus X face keeps its material")
	)


func _view_setup() -> void:
	viewport = editor_viewport()
	var container := viewport.get_parent()
	container.stretch = false
	viewport.size = Vector2i(800, 500)
	camera_rig().set_view("front")


func _frame() -> VoxelFrame:
	return State.document.frames[0]


func _base_material() -> PackedFloat32Array:
	return VoxelFrame.material(BASE_COLOR)


func _face_material() -> PackedFloat32Array:
	return VoxelFrame.material(FACE_COLOR, FACE_EMISSION, FACE_METALLIC, FACE_ROUGHNESS)


func _paint_face(cell: Vector3i, face: int) -> void:
	_frame().set_cell(cell, _base_material())
	_frame().set_face_material(cell, face, _face_material())


func _select_cells(cells: Array) -> void:
	State.selection.clear()
	for cell: Vector3i in cells:
		State.selection.add(cell)
	State.selection_changed.emit()


func _expect_face(cell: Vector3i, face: int, material: PackedFloat32Array) -> void:
	expect(_frame().face_material(cell, face) == material, "cell %s face %d holds the full nine-float material" % [cell, face])


func _expect_base(cell: Vector3i) -> void:
	expect(_frame().get_material(cell) == _base_material(), "cell %s keeps its base material" % cell)


func _screen(world: Vector3) -> Vector2:
	return camera_rig().unproject_position(world)


func _current_center() -> Vector3:
	var b := AABB()
	var first := true
	for c in _frame().positions():
		var cb := AABB(Vector3(c) - Vector3(0.5, 0.5, 0.5), Vector3.ONE)
		b = cb if first else b.merge(cb)
		first = false
	return b.get_center()


func _drag_voxels(offset: Vector3i) -> void:
	var c := _current_center()
	_mouse_button(_screen(c), true)
	_mouse_motion(_screen(c + Vector3(offset)))
	_mouse_button(_screen(c + Vector3(offset)), false)


func _drag_screen(rel: Vector2) -> void:
	var from := _screen(_current_center())
	var to := from + rel
	_mouse_button(from, true)
	_mouse_motion(to)
	_mouse_button(to, false)


func _drag_from_pivot(pivot: Vector3, press_offset: Vector3, drag_offset: Vector3) -> void:
	var from := _screen(pivot + press_offset)
	var to := _screen(pivot + drag_offset)
	_mouse_button(from, true)
	_mouse_motion(to)
	_mouse_button(to, false)


func _press_at(pos: Vector2) -> void:
	_mouse_button(pos, true)


func _move_to(pos: Vector2) -> void:
	_mouse_motion(pos)


func _release_at(pos: Vector2) -> void:
	_mouse_button(pos, false)


func _mouse_button(pos: Vector2, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.position = pos
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	viewport.push_input(ev)
	_mouse_held = pressed
	_last_mouse_pos = pos


func _mouse_motion(pos: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = pos
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(ev)
	_last_mouse_pos = pos


func _press_option(tooltip: String) -> void:
	var b := _find_option_button(tooltip)
	if b != null:
		b.pressed.emit()


func _capture_originals_once() -> void:
	if _originals_captured:
		return
	var vp := editor_viewport()
	_original_size = vp.size
	_original_stretch = vp.get_parent().stretch
	_originals_captured = true


func _reset_transform_settings() -> void:
	var p := plugin("TransformPlugin")
	if p == null:
		return
	p._settings.tool = p._settings.Tools.MOVE
	p._settings.view_axis = true
	p._settings.snap = true
	p._settings.uniform = true
	p._settings.transforming = false


func _release_held_press() -> void:
	if not _mouse_held:
		return
	_mouse_button(_last_mouse_pos, false)


func _stop_pending_transform() -> void:
	var p := plugin("TransformPlugin")
	if p == null:
		return
	var tool = p._current_tool
	if tool != null and (tool._dragging or tool._pending):
		tool._cancel()


func _restore_view_state() -> void:
	var vp := editor_viewport()
	if _originals_captured:
		var container := vp.get_parent()
		container.stretch = false
		vp.size = _original_size
		container.stretch = _original_stretch
	camera_rig().set_view("default")
	camera_rig().is_orthogonal = false

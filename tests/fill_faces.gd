extends "res://tests/test.gd"


var _gray := Color.from_rgba8(150, 150, 150)
var _blue := Color.from_rgba8(60, 60, 200)
var _red := Color.from_rgba8(200, 60, 60)

var _settings := preload("res://plugins/paint/PaintSettings.tres")
var viewport: SubViewport
var tool: Node
var frame: VoxelFrame
var center := Vector2(400.0, 250.0)
var _up := VoxelFrame.face_index(Vector3i.UP)
var _down := VoxelFrame.face_index(Vector3i.DOWN)
var _left := VoxelFrame.face_index(Vector3i.LEFT)
var _right := VoxelFrame.face_index(Vector3i.RIGHT)
var _forward := VoxelFrame.face_index(Vector3i.FORWARD)
var _back := VoxelFrame.face_index(Vector3i.BACK)
var _plate_cells: Array[Vector3i] = []
var _near: Array[Vector3i] = []
var _far: Array[Vector3i] = []
var _chosen: Array[Vector3i] = []
var _outside: Array[Vector3i] = []
var _target := VoxelPicking.NONE
var _elapsed_ms := 0
var _started_ms := 0
var _drag_pos := Vector2.ZERO
var _top_cell := Vector3i.ZERO
var _side_cell := Vector3i.ZERO
var _press_pos := Vector2.ZERO
var _side_pos := Vector2.INF


func _ready() -> void:
	timeout = 60.0
	test("a face fill paints the exposed shell of a flat plate", _plate_faces, "fill_face_plate")
	test("a different cell material stops the surface fill", _stops_at_other_material, "fill_face_stops")
	test("a buried face cannot start or receive a fill", _buried_face, "fill_face_buried")
	test("connected off fills every matching face", _connected_off, "fill_face_connected")
	test("the selection limits a face fill", _selection_limit, "fill_face_selection")
	test("symmetry mirrors a filled face", _symmetry_mirror, "fill_face_symmetry")
	test("a face fill turns a convex corner", _convex_cube, "fill_face_convex")
	test("a face fill turns a concave corner", _concave_step, "fill_face_concave")
	test("a cell keeps two faces after a fill", _keeps_two_faces, "fill_face_two")
	test("slice mode fills the cut faces", _slice_faces, "fill_face_slice")
	test("a 32 by 32 plate fills within the test timeout", _large_plate, "fill_face_large")
	test("a mixed 16 by 16 by 16 surface fills within the test timeout", _mixed_surface, "fill_face_mixed")
	test("a click on a face starts a face fill", _click_face, "fill_face_click")
	test("a drag after a face press stays a face fill", _drag_face, "fill_face_drag")
	test("a drag onto another face seeds the new face", _drag_side_face, "fill_face_drag_side")
	test("a click on a side face fills the side", _press_side_face, "fill_face_side_press")
	test("a drag to another face of one cell queues the new face", _same_cell_face, "fill_face_same_cell")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.set_color(_blue)
	State.symmetry_axes = 0
	State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	State.slice_layers = 0
	State.floor_axis = Vector3.Axis.AXIS_Y
	State.floor_index = 0
	State.clear_selection()
	State.selection_changed.emit()
	State.undo_redo.clear_history()
	_settings.tool = PaintToolSettings.Tools.FILL
	_settings.connected = true
	_settings.clear_faces = false
	_settings.diameter = 1
	viewport = editor_viewport()
	viewport.get_parent().stretch = false
	viewport.size = Vector2i(800, 500)
	select_toolbar_item("paint", "Bucket Fill")
	tool = plugin("PaintPlugin")._fill_tool
	frame = State.get_current_voxel_frame()
	_plate_cells = []
	_near = []
	_far = []
	_chosen = []
	_outside = []
	_target = VoxelPicking.NONE
	_elapsed_ms = 0
	_started_ms = 0
	_drag_pos = Vector2.ZERO
	await get_tree().process_frame


func _plate(x0: int, x1: int, z0: int, z1: int) -> void:
	var cells := {}
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
	frame.set_cells(cells)
	sync_viewport()


func _cells(x0: int, x1: int, z0: int, z1: int) -> Array[Vector3i]:
	var cells: Array[Vector3i] = []
	for x in range(x0, x1 + 1):
		for z in range(z0, z1 + 1):
			cells.append(Vector3i(x, 0, z))
	return cells


func _box_cells(x0: int, x1: int, y0: int, y1: int, z0: int, z1: int) -> Array[Vector3i]:
	var cells: Array[Vector3i] = []
	for y in range(y0, y1 + 1):
		for z in range(z0, z1 + 1):
			for x in range(x0, x1 + 1):
				cells.append(Vector3i(x, y, z))
	return cells


func _face_count() -> int:
	var faces := 0
	for chunk: VoxelFrame.Chunk in State.get_current_voxel_frame().chunks.values():
		faces += chunk.face_materials.size()
	return faces


func _cells_keep_material(cells: Array) -> bool:
	var expected := VoxelFrame.material(_gray)
	for cell: Vector3i in cells:
		if frame.get_material(cell) != expected:
			return false
	return true


func _face_holds(cells: Array, face: int, value: PackedFloat32Array) -> bool:
	for cell: Vector3i in cells:
		if frame.face_material(cell, face) != value:
			return false
	return true


func _fill(seed_cell: Vector3i) -> Error:
	return tool.driver_fill(seed_cell, _up)


func _settle() -> void:
	var deadline := Time.get_ticks_msec() + 30000
	while not tool.is_settled() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(tool.is_settled(), "the fill finished")


func _plate_faces() -> void:
	step("Given a four by four gray plate and a face fill", func():
		_plate(0, 3, 0, 3)
		_plate_cells = _cells(0, 3, 0, 3)
		expect(_face_count() == 0, "the plate starts with no face override")
	)
	step("When the user fills the top face of a plate cell", func():
		expect(_fill(Vector3i(1, 0, 1)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the whole shell holds the brush material and the cells keep theirs", func():
		expect(_face_holds(_plate_cells, _up, VoxelFrame.material(_blue)), "every top face holds the brush material")
		expect(_face_holds(_plate_cells, _down, VoxelFrame.material(_blue)), "every bottom face holds the brush material")
		expect(_cells_keep_material(_plate_cells), "every cell keeps its full material")
		expect(_face_count() == 48, "the fill writes the whole four by four shell")
	)
	step("When the user undoes the fill", func():
		State.undo_redo.undo()
	)
	step("Then the whole fill leaves in one step", func():
		expect(_face_count() == 0, "the undo removes every face override")
		expect(_face_holds(_plate_cells, _up, VoxelFrame.material(_gray)), "the top faces fall back to the cell material")
	)


func _stops_at_other_material() -> void:
	step("Given a line of gray cells with a red middle cell", func():
		_plate(0, 4, 0, 0)
		frame.set_cell(Vector3i(2, 0, 0), VoxelFrame.material(_red))
		expect(frame.face_material(Vector3i(2, 0, 0), _up) == VoxelFrame.material(_red), "the middle cell holds the red material")
	)
	step("When the user fills from the left cell", func():
		expect(_fill(Vector3i(0, 0, 0)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the fill stops at the red cell", func():
		expect(_face_holds([Vector3i(0, 0, 0), Vector3i(1, 0, 0)], _up, VoxelFrame.material(_blue)), "the faces before the red cell take the brush material")
		expect(frame.face_material(Vector3i(2, 0, 0), _up) == VoxelFrame.material(_red), "the red face keeps its material")
		expect(_face_holds([Vector3i(3, 0, 0), Vector3i(4, 0, 0)], _up, VoxelFrame.material(_gray)), "the faces beyond the red cell keep the cell material")
		expect(_cells_keep_material([Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(3, 0, 0), Vector3i(4, 0, 0)]), "the gray cells keep their full material")
		expect(frame.get_material(Vector3i(2, 0, 0)) == VoxelFrame.material(_red), "the red cell keeps its material")
	)


func _buried_face() -> void:
	step("Given two stacked gray cells", func():
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(_gray))
		frame.set_cell(Vector3i(0, 1, 0), VoxelFrame.material(_gray))
		sync_viewport()
		expect(frame.has(Vector3i(0, 1, 0)), "the stack holds the upper cell")
	)
	step("When the user fills the buried top face", func():
		_fill(Vector3i(0, 0, 0))
	)
	await _settle()
	step("Then the buried face takes nothing", func():
		expect(_face_count() == 0, "the buried face starts no fill")
	)
	step("When the user fills the exposed top face", func():
		expect(_fill(Vector3i(0, 1, 0)) == OK, "the fill accepts the exposed seed")
	)
	await _settle()
	step("Then the exposed stack shell holds the brush material", func():
		expect(frame.face_material(Vector3i(0, 1, 0), _up) == VoxelFrame.material(_blue), "the exposed face holds the brush material")
		expect(_face_count() == 10, "the fill writes the two cell shell")
		expect(_cells_keep_material([Vector3i(0, 0, 0), Vector3i(0, 1, 0)]), "both cells keep their full material")
	)


func _connected_off() -> void:
	step("Given two separate gray plates on one layer", func():
		_plate(0, 1, 0, 0)
		var far_cells := {}
		for x in range(4, 6):
			far_cells[Vector3i(x, 0, 0)] = VoxelFrame.material(_gray)
		frame.set_cells(far_cells)
		sync_viewport()
		_near.assign([Vector3i(0, 0, 0), Vector3i(1, 0, 0)])
		_far.assign([Vector3i(4, 0, 0), Vector3i(5, 0, 0)])
	)
	step("When the user fills with connected on", func():
		expect(_settings.connected, "connected starts on")
		_fill(Vector3i(0, 0, 0))
	)
	await _settle()
	step("Then only the connected plate takes the brush material", func():
		expect(_face_holds(_near, _up, VoxelFrame.material(_blue)), "the connected faces take the brush material")
		expect(_face_holds(_far, _up, VoxelFrame.material(_gray)), "the separate faces keep the cell material")
	)
	step("When the user turns connected off and fills again", func():
		State.undo_redo.undo()
		_settings.connected = false
		expect(_face_count() == 0, "the undo clears the first fill")
		_fill(Vector3i(0, 0, 0))
	)
	await _settle()
	step("Then every matching face on the layer takes the brush material", func():
		expect(_face_holds(_near, _up, VoxelFrame.material(_blue)), "the near faces take the brush material")
		expect(_face_holds(_far, _up, VoxelFrame.material(_blue)), "the far faces take the brush material")
		expect(_cells_keep_material(_near + _far), "every cell keeps its full material")
		_settings.connected = true
	)


func _selection_limit() -> void:
	step("Given a gray line with its first two cells selected", func():
		_plate(0, 3, 0, 0)
		_chosen.assign([Vector3i(0, 0, 0), Vector3i(1, 0, 0)])
		_outside.assign([Vector3i(2, 0, 0), Vector3i(3, 0, 0)])
		for cell in _chosen:
			State.selection.add(cell)
		State.selection_changed.emit()
		expect(State.selection.count() == 2, "the selection holds two cells")
	)
	step("When the user fills every matching face with connected off", func():
		_settings.connected = false
		_fill(Vector3i(0, 0, 0))
	)
	await _settle()
	step("Then the selection bounds the fill", func():
		expect(_face_holds(_chosen, _up, VoxelFrame.material(_blue)), "the selected faces take the brush material")
		expect(_face_holds(_outside, _up, VoxelFrame.material(_gray)), "the unselected faces keep the cell material")
		State.clear_selection()
		State.selection_changed.emit()
		_settings.connected = true
	)


func _symmetry_mirror() -> void:
	step("Given two gray cells across the origin and X symmetry", func():
		frame.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(_gray))
		frame.set_cell(Vector3i(-1, 0, 0), VoxelFrame.material(_gray))
		sync_viewport()
		State.symmetry_axes = 1
		State.symmetry_origin = Vector3.ZERO
		expect(State.symmetry_axes == 1, "the symmetry mirrors across X")
	)
	step("When the user fills the top face of one cell", func():
		_fill(Vector3i(1, 0, 0))
	)
	await _settle()
	step("Then the mirror cell holds the mirrored shell", func():
		expect(frame.face_material(Vector3i(1, 0, 0), _up) == VoxelFrame.material(_blue), "the source top face holds the brush material")
		expect(frame.face_material(Vector3i(-1, 0, 0), _up) == VoxelFrame.material(_blue), "the mirror top face holds the brush material")
		expect(frame.face_material(Vector3i(1, 0, 0), _right) == VoxelFrame.material(_blue), "the source right face holds the brush material")
		expect(frame.face_material(Vector3i(-1, 0, 0), _left) == VoxelFrame.material(_blue), "the mirror left face holds the brush material")
		expect(_face_count() == 12, "the fill writes the source and the mirror shells")
		expect(_cells_keep_material([Vector3i(1, 0, 0), Vector3i(-1, 0, 0)]), "both cells keep their full material")
		State.symmetry_axes = 0
		State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	)


func _convex_cube() -> void:
	step("Given a three by three by three gray cube", func():
		var cells := {}
		for y in range(0, 3):
			for z in range(0, 3):
				for x in range(0, 3):
					cells[Vector3i(x, y, z)] = VoxelFrame.material(_gray)
		frame.set_cells(cells)
		sync_viewport()
		expect(frame.count() == 27, "the cube holds twenty-seven cells")
	)
	step("When the user fills the top face", func():
		expect(_fill(Vector3i(1, 2, 1)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the fill turns the four top edges", func():
		expect(frame.face_material(Vector3i(0, 2, 1), _up) == VoxelFrame.material(_blue), "the top face at the left edge holds the brush material")
		expect(frame.face_material(Vector3i(0, 1, 1), _left) == VoxelFrame.material(_blue), "the left side face holds the brush material")
		expect(frame.face_material(Vector3i(2, 1, 1), _right) == VoxelFrame.material(_blue), "the right side face holds the brush material")
		expect(frame.face_material(Vector3i(1, 1, 0), _forward) == VoxelFrame.material(_blue), "the front side face holds the brush material")
		expect(frame.face_material(Vector3i(1, 1, 2), _back) == VoxelFrame.material(_blue), "the back side face holds the brush material")
		expect(frame.face_material(Vector3i(0, 0, 0), _left) == VoxelFrame.material(_blue), "the bottom corner holds three turned faces")
		expect(frame.face_material(Vector3i(0, 0, 0), _down) == VoxelFrame.material(_blue), "the bottom face holds the brush material")
		expect(_face_count() == 54, "the fill writes the whole cube shell")
		expect(_cells_keep_material(_box_cells(0, 2, 0, 2, 0, 2)), "every cell keeps its full material")
	)


func _concave_step() -> void:
	step("Given a lower gray plate and a raised gray block", func():
		var cells := {}
		for z in range(0, 1):
			for x in range(0, 3):
				cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
			for x in range(3, 5):
				cells[Vector3i(x, 1, z)] = VoxelFrame.material(_gray)
		frame.set_cells(cells)
		sync_viewport()
		expect(frame.count() == 5, "the step holds five cells")
	)
	step("When the user fills the lower top face", func():
		expect(_fill(Vector3i(0, 0, 0)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the fill turns the concave edge", func():
		expect(frame.face_material(Vector3i(2, 0, 0), _up) == VoxelFrame.material(_blue), "the lower top face at the step holds the brush material")
		expect(frame.face_material(Vector3i(3, 1, 0), _left) == VoxelFrame.material(_blue), "the raised side face holds the brush material")
		expect(frame.face_material(Vector3i(2, 0, 0), _right) == VoxelFrame.material(_blue), "the step riser holds the brush material")
		expect(_face_count() == 24, "the fill writes both shells")
		expect(_cells_keep_material(_cells(0, 2, 0, 0)), "the lower cells keep their full material")
	)


func _keeps_two_faces() -> void:
	step("Given one gray cell with a red front face", func():
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(_gray))
		frame.set_face_material(Vector3i(0, 0, 0), _forward, VoxelFrame.material(_red))
		sync_viewport()
		expect(frame.face_material(Vector3i(0, 0, 0), _forward) == VoxelFrame.material(_red), "the front face is red")
	)
	step("When the user fills the top face", func():
		expect(_fill(Vector3i(0, 0, 0)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the cell keeps the red face and the new faces", func():
		expect(frame.face_material(Vector3i(0, 0, 0), _forward) == VoxelFrame.material(_red), "the red face stays")
		expect(frame.face_material(Vector3i(0, 0, 0), _up) == VoxelFrame.material(_blue), "the top face takes the brush material")
		expect(frame.face_material(Vector3i(0, 0, 0), _back) == VoxelFrame.material(_blue), "the back face takes the brush material")
		expect(_face_count() == 6, "the cell holds six faces")
		expect(frame.get_material(Vector3i(0, 0, 0)) == VoxelFrame.material(_gray), "the cell keeps its full material")
	)


func _slice_faces() -> void:
	step("Given a gray cube and a two layer slice", func():
		var cells := {}
		for y in range(0, 3):
			for z in range(0, 3):
				for x in range(0, 3):
					cells[Vector3i(x, y, z)] = VoxelFrame.material(_gray)
		frame.set_cells(cells)
		State.floor_axis = Vector3.Axis.AXIS_Y
		State.floor_index = 1
		State.slice_layers = 1
		sync_viewport()
		expect(State.slice_enabled, "the slice turns on")
		expect(tool._paints_faces(), "the slice keeps the face fill")
	)
	step("Then a pick with no entry uses the slice normal", func():
		var pick := PickResult.new()
		pick.hit = Vector3i(1, 1, 1)
		expect(tool._pick_face(pick) == _up, "the slice plane picks the up face")
	)
	step("When the user fills the cut top face", func():
		expect(tool.driver_fill(Vector3i(1, 1, 1), _up) == OK, "the fill accepts the cut seed")
	)
	await _settle()
	step("Then the cut faces take the brush material inside the slice", func():
		expect(frame.face_material(Vector3i(1, 1, 1), _up) == VoxelFrame.material(_blue), "the cut face holds the brush material")
		expect(frame.face_material(Vector3i(0, 1, 0), _up) == VoxelFrame.material(_blue), "every cut face holds the brush material")
		expect(frame.face_material(Vector3i(1, 0, 1), _up) == VoxelFrame.material(_gray), "an inner face in the slice keeps the cell material")
		expect(frame.face_material(Vector3i(1, 2, 1), _up) == VoxelFrame.material(_gray), "a face above the slice keeps the cell material")
		expect(_face_count() == 42, "the fill writes the slice shell")
		expect(_cells_keep_material(_box_cells(0, 2, 0, 2, 0, 2)), "every cell keeps its full material")
		State.slice_layers = 0
	)


func _large_plate() -> void:
	step("Given a thirty-two by thirty-two gray plate", func():
		_plate(0, 31, 0, 31)
		_plate_cells = _cells(0, 31, 0, 31)
		expect(_plate_cells.size() == 1024, "the plate holds one thousand and twenty-four cells")
	)
	step("When the user fills the whole plate", func():
		_started_ms = Time.get_ticks_msec()
		expect(_fill(Vector3i(16, 0, 16)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the whole shell fills within the test timeout", func():
		_elapsed_ms = Time.get_ticks_msec() - _started_ms
		expect(_face_holds(_plate_cells, _up, VoxelFrame.material(_blue)), "every top face holds the brush material")
		expect(_face_count() == 2176, "the fill writes the whole plate shell")
		expect(_cells_keep_material(_plate_cells), "every cell keeps its full material")
		print("fill_face_large: %d ms" % _elapsed_ms)
		expect(_elapsed_ms < 10000, "the plate fill finishes inside the test timeout")
	)
	step("Then one undo removes the plate fill", func():
		State.undo_redo.undo()
		expect(_face_count() == 0, "the undo removes every face override")
	)


func _mixed_surface() -> void:
	step("Given a gray sixteen cube with a red bottom layer", func():
		var cells := {}
		for y in range(0, 16):
			for z in range(0, 16):
				for x in range(0, 16):
					cells[Vector3i(x, y, z)] = VoxelFrame.material(_red if y == 0 else _gray)
		frame.set_cells(cells)
		sync_viewport()
		expect(frame.count() == 4096, "the cube holds four thousand and ninety-six cells")
	)
	step("When the user fills the gray top face", func():
		_started_ms = Time.get_ticks_msec()
		expect(_fill(Vector3i(8, 15, 8)) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the gray shell fills and stops at the red layer", func():
		_elapsed_ms = Time.get_ticks_msec() - _started_ms
		expect(frame.face_material(Vector3i(8, 15, 8), _up) == VoxelFrame.material(_blue), "the top face holds the brush material")
		expect(frame.face_material(Vector3i(0, 8, 8), _left) == VoxelFrame.material(_blue), "the side face holds the brush material")
		expect(frame.face_material(Vector3i(0, 0, 0), _left) == VoxelFrame.material(_red), "the red layer side keeps its material")
		expect(_face_count() == 1216, "the fill writes the gray shell")
		print("fill_face_mixed: %d ms" % _elapsed_ms)
		expect(_elapsed_ms < 10000, "the mixed surface finishes inside the test timeout")
	)


func _top_view() -> void:
	camera_rig().is_orthogonal = true
	camera_rig().set_view("top")
	camera_rig().center_on(frame.get_bounds())


func _isometric_view() -> void:
	camera_rig().is_orthogonal = true
	camera_rig().set_view("isometric")
	camera_rig().center_on(frame.get_bounds())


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


func _motion(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(event)


func _plate_with_side_block() -> void:
	var cells := {}
	for z in range(0, 2):
		for x in range(0, 2):
			cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
	for y in range(1, 3):
		for z in range(0, 2):
			for x in range(5, 7):
				cells[Vector3i(x, y, z)] = VoxelFrame.material(_gray)
	frame.set_cells(cells)
	var red := VoxelFrame.material(_red)
	for y in range(1, 3):
		for z in range(0, 2):
			for x in range(5, 7):
				for index in VoxelFrame.FACE_SLOTS:
					if index == _left and x == 5:
						continue
					frame.set_face_material(Vector3i(x, y, z), index, red)
	State.document._bounds_dirty = true
	sync_viewport()


func _click(pos: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pos
	viewport.push_input(press)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = pos
	viewport.push_input(release)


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


func _drag_face() -> void:
	step("Given two gray plates with a gap in a top view", func():
		_plate(0, 2, 0, 0)
		var far_cells := {}
		for x in range(6, 9):
			far_cells[Vector3i(x, 0, 0)] = VoxelFrame.material(_gray)
		frame.set_cells(far_cells)
		sync_viewport()
		_top_view()
		center = camera_rig().unproject_position(Vector3(1, 0, 0))
		var pick := aim(center)
		expect(pick.target != VoxelPicking.NONE, "the aim hits the first plate")
		expect(VoxelFrame.face_index(pick.entry) == _up, "the aim presses the top face")
		_drag_pos = camera_rig().unproject_position(Vector3(8, 0, 0))
	)
	step("When the user presses one cell and drags to the other plate", func():
		_press(center)
		var motion := InputEventMouseMotion.new()
		motion.position = _drag_pos
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		viewport.push_input(motion)
		_release(_drag_pos)
	)
	await _settle()
	step("Then the drag fills the far faces and the cells keep their material", func():
		expect(_face_holds(_cells(0, 2, 0, 0), _up, VoxelFrame.material(_blue)), "the pressed plate holds the brush material")
		expect(_face_holds(_cells(6, 8, 0, 0), _up, VoxelFrame.material(_blue)), "the dragged faces hold the brush material")
		expect(_cells_keep_material(_cells(0, 2, 0, 0) + _cells(6, 8, 0, 0)), "the drag changes no cell material")
		expect(_face_count() == 28, "the fill writes both plate shells")
	)


func _click_face() -> void:
	step("Given a gray plate in a top view", func():
		_plate(0, 5, 0, 5)
		_top_view()
		center = camera_rig().unproject_position(Vector3(3, 0, 3))
		var pick := aim(center)
		_target = pick.target
		expect(VoxelFrame.face_index(pick.entry) == _up, "the aim presses the top face")
		expect(pick.target == Vector3i(3, 0, 3), "the aim picks the plate cell")
	)
	step("When the user clicks the plate", func():
		_click(center)
	)
	await _settle()
	step("Then the connected top faces take the brush material", func():
		expect(frame.face_material(_target, _up) == VoxelFrame.material(_blue), "the pressed face holds the brush material")
		expect(_face_holds(_cells(0, 5, 0, 5), _up, VoxelFrame.material(_blue)), "every connected top face holds the brush material")
		expect(_cells_keep_material(_cells(0, 5, 0, 5)), "every cell keeps its full material")
		expect(_face_count() == 96, "the click fills the whole plate shell")
	)


func _drag_side_face() -> void:
	step("Given a gray plate and a raised block with a gray side", func():
		_plate_with_side_block()
		_isometric_view()
		_top_cell = Vector3i(0, 0, 0)
		_side_cell = Vector3i(5, 1, 0)
		_press_pos = _aim_face_point(_top_cell, _up)
		_side_pos = _aim_face_point(_side_cell, _left)
		expect(frame.face_material(_side_cell, _left) == VoxelFrame.material(_gray), "the block side shares the plate material")
		expect(frame.face_material(Vector3i(5, 2, 0), _up) == VoxelFrame.material(_red), "the block top holds another material")
	)
	step("When the user presses the plate top", func():
		_press(_press_pos)
	)
	await _settle()
	step("Then the press fills the plate top and leaves the block side", func():
		expect(frame.face_material(_top_cell, _up) == VoxelFrame.material(_blue), "the press fills the plate top face")
		expect(frame.face_material(_side_cell, _left) == VoxelFrame.material(_gray), "the press leaves the block side")
	)
	step("When the user drags to the block side", func():
		_motion(_side_pos)
		_release(_side_pos)
	)
	await _settle()
	step("Then the drag fills the block side and leaves the block top", func():
		expect(frame.face_material(_side_cell, _left) == VoxelFrame.material(_blue), "the drag fills the block side face")
		expect(frame.face_material(Vector3i(5, 2, 1), _left) == VoxelFrame.material(_blue), "the drag fills the whole block side")
		expect(frame.face_material(Vector3i(5, 2, 0), _up) == VoxelFrame.material(_red), "the drag leaves the block top material")
		expect(_cells_keep_material(_box_cells(0, 1, 0, 0, 0, 1)), "the plate keeps its material")
	)


func _press_side_face() -> void:
	step("Given a gray plate and a raised block with a gray side", func():
		_plate_with_side_block()
		_isometric_view()
		_side_cell = Vector3i(5, 1, 0)
		_side_pos = _aim_face_point(_side_cell, _left)
	)
	step("When the user clicks the block side", func():
		_click(_side_pos)
	)
	await _settle()
	step("Then the click fills the side face and leaves the plate top", func():
		expect(frame.face_material(_side_cell, _left) == VoxelFrame.material(_blue), "the press fills the block side face")
		expect(frame.face_material(Vector3i(5, 2, 1), _left) == VoxelFrame.material(_blue), "the press fills the whole block side")
		expect(frame.face_material(Vector3i(5, 2, 0), _up) == VoxelFrame.material(_red), "the press leaves the block top material")
		expect(frame.face_material(Vector3i(0, 0, 0), _up) == VoxelFrame.material(_gray), "the press leaves the plate top")
	)


func _same_cell_face() -> void:
	step("Given a single gray cell and an isometric face fill", func():
		frame.clear()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(_gray))
		State.document._bounds_dirty = true
		sync_viewport()
		_isometric_view()
		_top_cell = Vector3i.ZERO
		_side_cell = Vector3i.ZERO
		_press_pos = _aim_face_point(_top_cell, _up)
		_side_pos = _aim_face_point(_side_cell, _left)
		expect(_top_cell == _side_cell, "the press and the drag use the same cell")
		expect(State.undo_redo.get_history_count() == 0, "the history is empty")
	)
	step("When the user presses the top face", func():
		_press(_press_pos)
	)
	await _settle()
	step("Then the press fills the top face", func():
		expect(frame.face_material(Vector3i.ZERO, _up) == VoxelFrame.material(_blue), "the press fills the top face")
	)
	step("When the user drags to the side face of the same cell", func():
		_motion(_side_pos)
	)
	await _settle()
	step("Then the drag queues the side face of the same cell", func():
		expect(tool._queued_seeds.has(Vector4i(0, 0, 0, _left)), "the drag queues the side face of the same cell")
		expect(frame.face_material(Vector3i.ZERO, _left) == VoxelFrame.material(_blue), "the side face holds the brush material")
		expect(frame.face_material(Vector3i.ZERO, _up) == VoxelFrame.material(_blue), "the top face holds the brush material")
		expect(frame.get_material(Vector3i.ZERO) == VoxelFrame.material(_gray), "the cell keeps its material")
	)
	step("When the user releases the brush", func():
		_release(_side_pos)
	)
	await _settle()
	step("Then the stroke keeps one undo step", func():
		expect(State.undo_redo.get_history_count() == 1, "the drag adds no undo step")
		State.undo_redo.undo()
		expect(frame.get_material(Vector3i.ZERO) == VoxelFrame.material(_gray), "the undo keeps the cell")
		expect(frame.face_material(Vector3i.ZERO, _up) == VoxelFrame.material(_gray), "the undo drops the top face")
		expect(frame.face_material(Vector3i.ZERO, _left) == VoxelFrame.material(_gray), "the undo drops the side face")
	)

extends "res://tests/test.gd"


var viewport: SubViewport
var center := Vector2.ZERO
var c0 := VoxelPicking.NONE
var c1 := VoxelPicking.NONE
var c_mid := VoxelPicking.NONE


func _ready() -> void:
	test("can erase a stroke of voxels with a drag", _erase_drag, "erase_drag")
	test("an erased lower-layer voxel stays", _erase_lower_layer, "erase_lower_layer")
	test("the eraser removes only the active layer cell", _erase_active_only, "erase_active_only")
	test("the eraser highlight is always visible", _erase_hover, "erase_hover")
	test("the eraser highlight follows the voxel being erased", _erase_drag_visual, "erase_drag_visual")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()


func _view_setup() -> void:
	viewport = editor_viewport()
	viewport.get_parent().stretch = false
	viewport.size = Vector2i(800, 500)
	center = Vector2(400.0, 250.0)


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


func _motion(pos: Vector2, relative: Vector2, pressed := true) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	viewport.push_input(event)


func _erase_drag() -> void:
	step("Given a row of voxels under the drag path", func():
		_view_setup()
		select_toolbar_item("Toolbar", "Eraser")
		var start := aim(center)
		c0 = start.target
		c1 = drag(center + Vector2(0.0, -20.0), start.plane).target
		State.document.set_cell(0, c0, VoxelFrame.material(State.current_color))
		State.document.set_cell(0, c1, VoxelFrame.material(State.current_color))
		sync_viewport()
	)

	step("When the user presses on the wall face and drags up", func():
		_press(center)
		var drag_pos := center + Vector2(0.0, -20.0)
		_motion(drag_pos, Vector2(0.0, -20.0))
		_release(drag_pos)
	)

	step("Then the voxels under the drag are erased", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(not frame.has(c0), "pressed voxel is erased")
		expect(not frame.has(c1), "dragged voxel is erased")
	)

	step("Then the whole stroke can be undone", func():
		State.undo_redo.undo()
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(frame.has(c0), "pressed voxel returns after undo")
		expect(frame.has(c1), "dragged voxel returns after undo")
	)


func _erase_lower_layer() -> void:
	step("Given a voxel in the lower layer and a blank active layer", func():
		_view_setup()
		select_toolbar_item("Toolbar", "Eraser")
		c0 = aim(center).target
		State.document.set_cell(0, c0, VoxelFrame.material(State.current_color))
		State.add_layer()
		State.document.invalidate_bounds()
		sync_viewport()
	)
	step("Then the eraser picks the visible voxel", func():
		var tool := active_tool_node("BrushPlugin") as VoxelTool
		expect(tool != null, "the eraser tool exists")
		if tool == null:
			return
		var req := pick_request(center)
		var visible := VoxelPicking.start_pick(req.origin, req.direction, State.get_composite_voxel_frame(0), req.forward)
		var pick := tool._pick_start(req.origin, req.direction)
		expect(visible.hit != VoxelPicking.NONE, "the composite holds a hit")
		expect(pick.hit == visible.hit, "the eraser picks the visible voxel")
	)
	step("When the user erases the visible voxel", func():
		_press(center)
		_release(center)
	)
	step("Then the active layer stays empty and the lower layer keeps its voxel", func():
		expect(State.document.cel(0, 0).has(c0), "the lower layer keeps its voxel")
		expect(State.document.cel(1, 0).count() == 0, "the active layer stays empty")
	)


func _erase_active_only() -> void:
	step("Given the same voxel in the lower and active layers", func():
		_view_setup()
		select_toolbar_item("Toolbar", "Eraser")
		c0 = aim(center).target
		State.document.set_cell(0, c0, VoxelFrame.material(Color.WHITE))
		State.add_layer()
		State.document.set_cell(0, c0, VoxelFrame.material(Color.BLUE))
		State.document.invalidate_bounds()
		sync_viewport()
	)
	step("When the user erases the visible voxel", func():
		_press(center)
		_release(center)
	)
	step("Then the active cell leaves and the lower cell stays", func():
		expect(not State.document.cel(1, 0).has(c0), "the active cell is erased")
		expect(State.document.cel(0, 0).has(c0), "the lower cell stays")
		expect(State.document.cel(0, 0).get_color(c0) == Color.WHITE, "the lower cell keeps its color")
	)
	step("Then undo restores the active cell only", func():
		State.undo_redo.undo()
		expect(State.document.cel(1, 0).has(c0), "the active cell returns")
		expect(State.document.cel(0, 0).has(c0), "the lower cell stays")
	)


func _erase_hover() -> void:
	step("Given an eraser on an empty grid", func():
		_view_setup()
		select_toolbar_item("Toolbar", "Eraser")
	)

	step("When the user hovers the empty grid", func():
		_motion(center, Vector2.ZERO, false)
	)

	step("Then the highlight is visible at the cursor cell", func():
		var v: Node3D = active_tool_node("BrushPlugin")
		var req := pick_request(center)
		var target := VoxelPicking.start_pick(req.origin, req.direction, req.frame, req.forward).target
		expect(v.visible, "the highlight is visible")
		expect(v.get_node("Cursor").mesh.surface_get_primitive_type(0) == Mesh.PRIMITIVE_LINES, "the eraser preview uses an outline mesh")
		expect(v.position == Vector3(target), "the highlight is at the cursor cell")
	)


func _erase_drag_visual() -> void:
	step("Given an eraser and a row of voxels under the drag path", func():
		_view_setup()
		select_toolbar_item("Toolbar", "Eraser")
		var start := aim(center)
		c0 = start.target
		c_mid = drag(center + Vector2(0.0, 20.0), start.plane).target
		State.document.set_cell(0, c0, VoxelFrame.material(State.current_color))
		State.document.set_cell(0, c_mid, VoxelFrame.material(State.current_color))
		sync_viewport()
	)

	step("When the user presses the wall and drags onto the lower voxel", func():
		_press(center)
		var mid := center + Vector2(0.0, 20.0)
		_motion(mid, Vector2(0.0, 20.0))
	)

	step("Then the highlight is on the voxel being erased", func():
		var v: Node3D = active_tool_node("BrushPlugin")
		expect(v.visible, "the highlight is visible")
		expect(v.position == Vector3(c_mid), "the highlight is on the voxel being erased")
	)

	step("When the user drags below the wall", func():
		var low := center + Vector2(0.0, 50.0)
		_motion(low, Vector2(0.0, 30.0))
	)

	step("Then the highlight stays visible", func():
		var v: Node3D = active_tool_node("BrushPlugin")
		expect(v.visible, "the highlight is still visible")
	)

	step("When the user releases the drag", func():
		_release(center + Vector2(0.0, 50.0))
	)

extends "res://tests/test.gd"


var _brush_settings := preload("res://plugins/brush/BrushSettings.tres")
var _paint_settings := preload("res://plugins/paint/PaintSettings.tres")

var viewport: SubViewport
var center := Vector2.ZERO
var pressed := VoxelPicking.NONE
var painted := VoxelPicking.NONE
var mouse_end := VoxelPicking.NONE
var anchor := VoxelPicking.NONE
var front := VoxelPicking.NONE
var _p := PixelPerfectStroke.new()
var _drawn: Array[Vector3i] = []
var before_count := 0
var _default_color := Color.BLACK
var _default_mode := BrushToolSettings.BrushMode.PENCIL
var _default_pixel_perfect := false
var _default_diameter := 1
var _default_pick_layers := true
var _default_tool_button := ""
var _defaults_ready := false


func _ready() -> void:
	test("can paint a stroke of voxels with a drag", _paint, "paint")
	test("can undo and redo a stroke", _undo_redo, "undo_redo")
	test("paints a connected stroke when the mouse jumps", _stroke_connect, "stroke_connect")
	test("draws a clean diagonal and skips transient cells", _pixel_perfect, "pixel_perfect")
	test("pixel perfect mode paints the cursor cell and stays connected", _pixel_perfect_tool, "pixel_perfect_tool")
	test("the brush adds voxels in front of the clicked face or recolors them in paint mode", _brush_modes, "brush_modes")
	test("the brush picks through a blank layer", _pick_visible_layers, "pick_visible_layers")
	test("the paintbrush creates the picked visible voxel", _paint_visible_voxel, "paint_visible_voxel")
	test("a locked layer refuses a brush stroke", _locked_stroke, "locked_stroke")
	test("the slice option keeps a stroke on the floor layer", _slice_stroke, "slice_stroke")


func before_test() -> void:
	if not _defaults_ready:
		_default_color = State.current_color
		_default_mode = _brush_settings.mode
		_default_pixel_perfect = _brush_settings.pixel_perfect
		_default_diameter = _brush_settings.diameter
		_default_pick_layers = _brush_settings.pick_visible_layers
		_default_tool_button = _pressed_tool_button()
		_defaults_ready = true
	State.stop()
	State.document = VoxelDocument.new()
	State.current_color = _default_color
	_brush_settings.mode = _default_mode
	_brush_settings.pixel_perfect = _default_pixel_perfect
	_brush_settings.diameter = _default_diameter
	_brush_settings.pick_visible_layers = _default_pick_layers
	State.slice_enabled = false
	State.floor_axis = Vector3.Axis.AXIS_Y
	State.floor_index = 0
	State.symmetry_axes = 0
	var pixel_perfect := plugin("BrushPlugin")._options.get_node("PixelPerfect") as Button
	if pixel_perfect != null and pixel_perfect.button_pressed != _default_pixel_perfect:
		pixel_perfect.button_pressed = _default_pixel_perfect
	if not _default_tool_button.is_empty() and not _is_tool_button_pressed(_default_tool_button):
		activate_tool(_default_tool_button)


func _pressed_tool_button() -> String:
	for b in main.get_node("%ToolBar").get_children():
		if b is Button and b.button_pressed:
			return str(b.name)
	return ""


func _is_tool_button_pressed(button_name: String) -> bool:
	for b in main.get_node("%ToolBar").get_children():
		if str(b.name) == button_name:
			return b.button_pressed
	return false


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


func _motion(pos: Vector2, relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	event.relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	viewport.push_input(event)


func _click(pos: Vector2) -> void:
	_press(pos)
	_release(pos)


func _paint() -> void:
	step("Given a red brush on an empty grid", func():
		State.current_color = Color.from_rgba8(200, 60, 60)
		_view_setup()
	)

	step("When the user presses and drags the viewport", func():
		var req := pick_request(center)
		pressed = VoxelPicking.start_pick(req.origin, req.direction, req.frame, req.forward).target
		_press(center)
		var drag_pos := center + Vector2(0.0, 150.0)
		_motion(drag_pos, Vector2(0.0, 150.0))
		_release(drag_pos)
	)

	step("Then a stroke of voxels is painted", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(frame.count() > 1, "the drag painted a stroke")
		expect(frame.has(pressed), "the pressed cell is painted")
	)

	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)

	step("Then the stroke is removed", func():
		expect(State.document.active_layer().frames[0].count() == 0, "the stroke is removed")
	)


func _undo_redo() -> void:
	step("Given an editor with a fresh document", func():
		_view_setup()
	)

	step("When the user paints a voxel at the cursor", func():
		var req := pick_request(center)
		painted = VoxelPicking.start_pick(req.origin, req.direction, req.frame, req.forward).target
		_click(center)
	)

	step("Then the stroke voxel is in the frame", func():
		expect(State.document.active_layer().frames[0].has(painted), "stroke voxel present")
	)

	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)

	step("Then the stroke voxel is removed", func():
		expect(not State.document.active_layer().frames[0].has(painted), "stroke voxel removed after undo")
	)

	step("When the user redoes the stroke", func():
		State.undo_redo.redo()
	)

	step("Then the stroke voxel returns", func():
		expect(State.document.active_layer().frames[0].has(painted), "stroke voxel present after redo")
	)


func _stroke_connect() -> void:
	step("Given a brush on an empty grid", func():
		State.current_color = Color.from_rgba8(200, 60, 60)
		_view_setup()
		activate_tool("Toolbar")
	)

	step("When the user clicks and jumps the mouse far in one motion", func():
		var start := aim(center)
		pressed = start.target
		_press(center)
		var drag_pos := center + Vector2(0.0, 60.0)
		_motion(drag_pos, Vector2(0.0, 60.0))
		_release(drag_pos)
		mouse_end = drag(drag_pos, start.plane).target
	)

	step("Then the cells between press and release are all painted", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		var path := StrokeLine.cells(pressed, mouse_end)
		expect(frame.has(pressed), "the pressed cell is painted")
		expect(frame.has(mouse_end), "the cell under the mouse is painted")
		expect(path.size() >= 3, "the stroke spans several cells")
		for c in path:
			expect(frame.has(c), "every cell along the stroke is painted")
	)


func _pixel_perfect() -> void:
	step("Given a stroke that starts at the origin", func():
		_p.reset()
		_p.feed(Vector3i(0, 0, 0))
	)

	step("When the user draws a wobbly diagonal", func():
		_drawn = _p.feed(Vector3i(1, 1, 0))
		_drawn += _p.feed(Vector3i(2, 2, 0))
		_drawn += _p.feed(Vector3i(2, 3, 0))
		_drawn += _p.feed(Vector3i(3, 3, 0))
		_drawn += _p.feed(Vector3i(4, 4, 0))
		_drawn += _p.feed(Vector3i(4, 5, 0))
		_drawn += _p.feed(Vector3i(5, 5, 0))
	)

	step("Then the drawn cells form a clean diagonal", func():
		expect(_drawn.has(Vector3i(1, 1, 0)), "the first diagonal cell is drawn")
		expect(_drawn.has(Vector3i(2, 2, 0)), "the second diagonal cell is drawn")
		expect(_drawn.has(Vector3i(3, 3, 0)), "the third diagonal cell is drawn")
		expect(_drawn.has(Vector3i(4, 4, 0)), "the fourth diagonal cell is drawn")
		expect(_drawn.size() == 4, "the transient wobble cells are skipped")
	)

	step("When the user releases", func():
		_drawn += _p.flush()
	)

	step("Then the final cursor cell is painted", func():
		expect(_drawn.has(Vector3i(5, 5, 0)), "the cursor cell is painted on release")
	)

	step("When the user backtracks and moves on", func():
		_drawn += _p.feed(Vector3i(6, 5, 0))
		_drawn += _p.feed(Vector3i(7, 5, 0))
		_drawn += _p.feed(Vector3i(6, 5, 0))
		_drawn += _p.feed(Vector3i(6, 6, 0))
		_drawn += _p.feed(Vector3i(7, 6, 0))
		_drawn += _p.flush()
	)

	step("Then the transient cell is skipped and the cursor is painted", func():
		expect(_drawn.has(Vector3i(6, 5, 0)), "the frontier cell is drawn")
		expect(_drawn.has(Vector3i(7, 6, 0)), "the cursor cell is painted")
		expect(not _drawn.has(Vector3i(6, 6, 0)), "the transient cell is skipped")
	)

	step("When the user jumps far while the stroke is buffering", func():
		_drawn += _p.feed(Vector3i(8, 6, 0))
		_drawn += _p.feed(Vector3i(12, 10, 0))
		_drawn += _p.flush()
	)

	step("Then every drawn cell connects to its neighbor", func():
		expect(_drawn.has(Vector3i(12, 10, 0)), "the stroke reaches the cursor")
		var connected := true
		for i in range(1, _drawn.size()):
			if not _adjacent(_drawn[i - 1], _drawn[i]):
				connected = false
		expect(connected, "no gaps in the stroke")
	)


func _adjacent(a: Vector3i, b: Vector3i) -> bool:
	return maxi(absi(a.x - b.x), maxi(absi(a.y - b.y), absi(a.z - b.z))) <= 1


func _pixel_perfect_tool() -> void:
	step("Given a brush with pixel perfect enabled", func():
		State.current_color = Color.from_rgba8(200, 60, 60)
		_view_setup()
		activate_tool("Toolbar")
		press_option("Pixel perfect strokes")
	)

	step("When the user draws a slow stroke", func():
		_press(center)
		var pos := center
		for i in 4:
			pos += Vector2(0.0, 14.0)
			_motion(pos, Vector2(0.0, 14.0))
		_release(pos)
		var req_end := pick_request(pos)
		mouse_end = VoxelPicking.start_pick(req_end.origin, req_end.direction, req_end.frame, req_end.forward).target
	)

	step("Then the stroke is connected and the cursor cell is painted", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(frame.count() >= 2, "the stroke painted a line")
		expect(frame.has(mouse_end), "the cursor cell is painted")
	)


func _slice_stroke() -> void:
	step("Given a solid block, a diameter-5 brush, and one slice layer each side of layer 2", func():
		_view_setup()
		var cells := {}
		for y in 6:
			for z in range(-2, 3):
				for x in range(-2, 3):
					cells[Vector3i(x, y, z)] = VoxelFrame.material(Color.from_rgba8(90, 90, 90))
		State.get_current_voxel_frame().set_cells(cells)
		sync_viewport()
		_brush_settings.diameter = 5
		State.floor_axis = Vector3.Axis.AXIS_Y
		State.floor_index = 2
		State.slice_layers = 1
		before_count = State.get_current_voxel_frame().count()
	)
	step("Then the center aim targets the top slab layer", func():
		var req := pick_request(center)
		var target := VoxelPicking.start_pick(req.origin, req.direction, req.frame, req.forward, true).target
		expect(target.y == 2, "the press aim lands on the top slab layer")
	)
	step("When the user presses and releases on the model", func():
		_click(center)
	)
	step("Then every written cell is inside the slab", func():
		var frame: VoxelFrame = State.get_current_voxel_frame()
		var written := 0
		var off_layer := 0
		for c in frame.positions():
			if frame.get_color(c) != Color.from_rgba8(90, 90, 90):
				written += 1
				if c.y < 1 or c.y > 2:
					off_layer += 1
		expect(written > 0, "the stroke writes cells inside the slab")
		expect(off_layer == 0, "the diameter-5 stamp writes no cell outside the slab")
	)
	step("When the user undoes the stroke", func():
		State.undo_redo.undo()
	)
	step("Then every cell keeps its original color", func():
		var frame: VoxelFrame = State.get_current_voxel_frame()
		var restored := true
		for c in frame.positions():
			if frame.get_color(c) != Color.from_rgba8(90, 90, 90):
				restored = false
		expect(frame.count() == before_count, "undo restores the cell count")
		expect(restored, "undo restores the block")
	)


func _pick_visible_layers() -> void:
	step("Given a body under a blank active layer", func():
		_view_setup()
		activate_tool("Toolbar")
		State.document.edit_layer = 0
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.add_layer()
		State.document.invalidate_bounds()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	var tool := active_tool_node("BrushPlugin") as VoxelTool
	var req := pick_request(center)
	step("Then the brush picks the visible body", func():
		expect(tool != null, "the brush tool exists")
		if tool == null:
			return
		_brush_settings.pick_visible_layers = true
		tool.picks_visible_layers = true
		var expected := VoxelPicking.start_pick(req.origin, req.direction, State.get_composite_voxel_frame(0), req.forward)
		var picked := tool._pick_start(req.origin, req.direction)
		expect(expected.hit != VoxelPicking.NONE, "the ray hits the body")
		expect(picked.hit == expected.hit, "the brush hits the visible body")
		tool.picks_visible_layers = false
		var active := tool._pick_start(req.origin, req.direction)
		expect(active.hit == VoxelPicking.NONE, "the blank active layer has no hit")
	)
	step("Then the line mode picks the visible body", func():
		select_toolbar_item("Toolbar", "Line")
		var line_tool := active_tool_node("BrushPlugin") as VoxelTool
		expect(line_tool != null, "the line tool mounts")
		if line_tool == null:
			return
		var visible := VoxelPicking.start_pick(req.origin, req.direction, State.get_composite_voxel_frame(0), req.forward)
		var line_pick := line_tool._pick_start(req.origin, req.direction)
		expect(visible.hit != VoxelPicking.NONE, "the ray hits the body")
		expect(line_pick.hit == visible.hit, "the line picks the visible body")
	)


func _paint_visible_voxel() -> void:
	step("Given a body under a blank active layer and the paintbrush", func():
		_view_setup()
		_paint_settings.tool = PaintToolSettings.Tools.PAINTBRUSH
		_paint_settings.pick_visible_layers = true
		_paint_settings.diameter = 1
		_paint_settings.shape = StampToolSettings.BrushShape.CUBE
		_paint_settings.pixel_perfect = false
		activate_tool("paint")
		select_toolbar_item("paint", "Paintbrush")
		State.current_color = Color.from_rgba8(20, 180, 80)
		State.document.edit_layer = 0
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.add_layer()
		State.document.invalidate_bounds()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	var tool := active_tool_node("PaintPlugin") as VoxelTool
	var req := pick_request(center)
	var visible := VoxelPicking.start_pick(req.origin, req.direction, State.get_composite_voxel_frame(0), req.forward)
	step("Then the paintbrush picks the consolidated voxel", func():
		expect(tool != null, "the paintbrush tool exists")
		if tool == null:
			return
		expect(tool.get_script().resource_path.ends_with("PaintBrushTool.gd"), "the paintbrush tool is mounted")
		var picked := tool._pick_start(req.origin, req.direction)
		expect(picked.hit == visible.hit, "the paintbrush picks the visible voxel")
	)
	step("When the user paints the visible face", func():
		expect(visible.hit != VoxelPicking.NONE, "the ray hits the body")
		_click(center)
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the active layer creates the picked voxel", func():
		var active := State.document.cel(1, 0)
		var lower := State.document.cel(0, 0)
		expect(State.document.layers.size() == 2, "the document holds the active layer")
		expect(State.active_layer_index == 1, "the blank layer is active")
		expect(active != null and active.count() == 1, "the active layer holds one voxel")
		expect(active != null and active.has(visible.hit), "the active layer gains the picked voxel")
		expect(active != null and active.get_color(visible.hit) == State.current_color, "the new voxel takes the paint color")
		expect(lower != null and lower.has(visible.hit), "the lower layer keeps its voxel")
		expect(lower != null and lower.get_color(visible.hit) == Color.WHITE, "the lower voxel keeps its color")
	)


func _locked_stroke() -> void:
	step("Given a locked layer with a painted block", func():
		_view_setup()
		activate_tool("Toolbar")
		select_toolbar_item("Toolbar", "Pencil")
		State.document.edit_layer = 0
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					State.document.set_cell(0, Vector3i(x, y, z), VoxelFrame.material(Color.WHITE))
		State.set_layer_locked(0, true)
		State.document.invalidate_bounds()
		sync_viewport()
		before_count = State.document.cel(0, 0).count()
		expect(before_count == 27, "the layer holds the block")
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("When the user clicks the block", func():
		expect(aim(center).hit != VoxelPicking.NONE, "the ray hits the block")
		_click(center)
	)
	step("Then the stroke writes no cell", func():
		expect(State.document.cel(0, 0).count() == before_count, "the layer keeps its cells")
	)


func _brush_modes() -> void:
	step("Given a gray voxel where the center ray lands and the brush in add mode", func():
		_view_setup()
		activate_tool("Toolbar")
		select_toolbar_item("Toolbar", "Pencil")
		State.current_color = Color.from_rgba8(200, 60, 60)
		anchor = aim(center).target
		State.document.set_cell(0, anchor, VoxelFrame.material(Color.from_rgba8(150, 150, 150)))
		sync_viewport()
		front = aim(center).add_target
	)

	step("When the user clicks the center of the viewport", func():
		_click(center)
	)

	step("Then a voxel appears in front of the clicked face", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(frame.has(front), "a voxel is added beside the clicked voxel")
	)

	step("When the user switches to the paintbrush and clicks the front voxel", func():
		select_toolbar_item("paint", "Paintbrush")
		_click(center)
	)

	step("Then the front voxel is recolored and no voxel is added", func():
		var frame: VoxelFrame = State.document.active_layer().frames[0]
		expect(frame.count() == 2, "the paintbrush adds no new voxels")
		expect(frame.get_color(front) == Color.from_rgba8(200, 60, 60), "the front voxel has the brush color")
	)

	step("When the user clears the grid and clicks the empty grid with the paintbrush", func():
		State.document.active_layer().frames[0].clear()
		sync_viewport()
		_click(center)
	)

	step("Then the paintbrush leaves the empty grid unchanged", func():
		expect(State.document.active_layer().frames[0].count() == 0, "no voxel is painted on empty cells")
	)

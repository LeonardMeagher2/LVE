extends "res://tests/test.gd"

const EYEDROPPER := preload("res://plugins/paint/EyedropperTool.tscn")
const CELL := Vector3i(2, 0, 0)
const WRITER_CELL := Vector3i(5, 0, 0)
const REENTER_CELL := Vector3i(6, 0, 0)

var sampled := VoxelFrame.material(Color.RED, Color(0.5, 0.25, 0.125), 1.0, 0.25)
var before := VoxelFrame.material(Color.BLUE, Color(0.125, 0.5, 0.25), 0.25, 0.75)
var frame: VoxelFrame
var tool: VoxelTool
var writer: VoxelTool
var reenter_writer: VoxelTool
var plugin_tool: VoxelTool
var changed_cells: Array[Vector3i] = []
var cells_emits := 0
var chunks_emits := 0


class WriterTool extends VoxelTool:
	func apply(target: Vector3i, _hit: Vector3i) -> bool:
		var edited_frame := State.get_current_voxel_frame()
		if edited_frame == null or target == VoxelPicking.NONE:
			return false
		edited_frame.set_cell(target, VoxelFrame.material(Color.GREEN))
		return true


func _ready() -> void:
	timeout = 30.0
	test("the eyedropper changes state but publishes no cell change", _eyedropper_is_state_only, "eyedropper_state_only")
	test("the eyedropper copies the material of the aimed face", _face_override_sample, "eyedropper_face_sample")
	test("the paint menu holds the pick color item", _paint_menu_holds_pick_color, "eyedropper_menu_item")
	test("the base pick publishes the cells of a writer that returns true", _writer_publishes_cells, "writer_publishes_cells")
	test("a reentrant material callback keeps an unrelated writer notification", _reentrant_callback_keeps_writer, "reentrant_callback_keeps_writer")
	test("deactivating the eyedropper releases an open press edit", _switch_releases_press, "switch_releases_press")
	test("a motion with no button ends an open base stroke", _lost_release_ends_stroke, "lost_release_ends_stroke")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.symmetry_axes = 0
	frame = State.get_current_voxel_frame()
	State.undo_redo.clear_history()
	changed_cells.clear()
	cells_emits = 0
	chunks_emits = 0
	State.cells_changed.connect(_on_cells_changed)
	State.chunks_changed.connect(_on_chunks_changed)


func after_test() -> void:
	if State.cells_changed.is_connected(_on_cells_changed):
		State.cells_changed.disconnect(_on_cells_changed)
	if State.chunks_changed.is_connected(_on_chunks_changed):
		State.chunks_changed.disconnect(_on_chunks_changed)
	if State.material_changed.is_connected(_on_sample_material_changed):
		State.material_changed.disconnect(_on_sample_material_changed)
	if is_instance_valid(plugin_tool):
		plugin_tool.cancel_stroke()
		if plugin_tool.get_parent() != null:
			plugin_tool.get_parent().remove_child(plugin_tool)
	plugin_tool = null
	for node in [tool, writer, reenter_writer]:
		if is_instance_valid(node):
			node.free()
	tool = null
	writer = null
	reenter_writer = null


func _eyedropper_is_state_only() -> void:
	step("Given a metal voxel and a different current material", func():
		frame.set_cell(CELL, sampled)
		State.set_palette([before, sampled])
		State.select_palette_entry(0)
		State.undo_redo.clear_history()
		tool = EYEDROPPER.instantiate() as VoxelTool
		add_child(tool)
		State.is_playing = true
	)
	step("When the eyedropper samples the voxel", func():
		_clear_notifications()
		expect(tool.open_stroke() != null, "the eyedropper opens its own edit")
		tool._apply_pick(CELL, CELL)
		tool.close_stroke()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then it copies the material and publishes no cell change", func():
		expect(State.current_material == sampled, "the eyedropper copies the full material")
		expect(State.current_palette_index == 1, "the sampled material selects its palette entry")
		expect(frame.count() == 1 and _same_material(CELL, sampled), "the sampled voxel keeps its material")
		expect(cells_emits == 0, "the eyedropper emits no cells_changed")
		expect(chunks_emits == 0, "the eyedropper emits no chunks_changed")
		expect(State.is_playing, "sampling does not stop playback")
		expect(State.undo_redo.get_history_count() == 1, "the eyedropper records only the Set Material action")
		expect(State.active_edit() == null, "the empty eyedropper edit closes")
	)
	step("Then one undo restores the previous material", func():
		State.undo_redo.undo()
		expect(State.current_material == before, "undo restores the material before the sample")
		expect(State.current_palette_index == 0, "undo restores the palette selection")
		expect(frame.count() == 1 and _same_material(CELL, sampled), "undo keeps the sampled voxel")
	)


func _face_override_sample() -> void:
	var base := VoxelFrame.material(Color.BLUE, Color(0.125, 0.5, 0.25), 0.25, 0.75)
	var override := VoxelFrame.material(Color.RED, Color(0.5, 0.25, 0.125), 1.0, 0.25)
	var origin := Vector3(CELL) + Vector3.UP * 8.0
	step("Given a cell with a different material on its top face", func():
		frame.set_cell(CELL, base)
		frame.set_face_material(CELL, VoxelFrame.face_index(Vector3i.UP), override)
		expect(frame.get_material(CELL) == base, "the cell keeps its base material")
		expect(frame.face_material(CELL, VoxelFrame.face_index(Vector3i.UP)) == override, "the top face holds the override")
		tool = EYEDROPPER.instantiate() as VoxelTool
		add_child(tool)
	)
	step("When the eyedropper samples the top face", func():
		var pick := tool._pick_start(origin, Vector3.DOWN)
		expect(pick.hit == CELL, "the ray enters the cell from above")
		expect(VoxelFrame.face_index(pick.entry) == VoxelFrame.face_index(Vector3i.UP), "the pick reports the top face")
		expect(tool.open_stroke() != null, "the eyedropper opens its own edit")
		tool._apply_pick(pick.target, pick.hit)
		tool.close_stroke()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the eyedropper copies the face material", func():
		expect(State.current_material == override, "the eyedropper copies the face material")
		expect(frame.get_material(CELL) == base, "the sampled cell keeps its base material")
		expect(State.undo_redo.get_history_count() == 1, "the face sample records one Set Material action")
	)
	step("When the top face holds no override", func():
		frame.set_face_material(CELL, VoxelFrame.face_index(Vector3i.UP), VoxelFrame.material(Color.TRANSPARENT))
		State.set_material(base)
		State.undo_redo.clear_history()
		var pick := tool._pick_start(origin, Vector3.DOWN)
		tool._apply_pick(pick.target, pick.hit)
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the eyedropper falls back to the cell material", func():
		expect(State.current_material == base, "the eyedropper copies the base material")
	)


func _paint_menu_holds_pick_color() -> void:
	step("Then the paint menu lists the pick color item", func():
		var paint := plugin("PaintPlugin")
		expect(paint != null, "the paint plugin is registered")
		if paint == null:
			return
		var popup: PopupMenu = paint._toolbar.get_popup()
		var found := false
		for index in popup.item_count:
			if popup.get_item_text(index) == "Pick Color" and popup.get_item_id(index) == PaintToolSettings.Tools.EYEDROPPER:
				found = true
		expect(found, "the paint menu lists Pick Color with the eyedropper id")
	)
	step("Then the separate eyedropper button is gone", func():
		expect(plugin("EyedropperPlugin") == null, "the separate eyedropper plugin is gone")
		var separate := 0
		for child in main.get_node("%ToolBar").get_children():
			if str(child.get_meta("tool_id", child.name)) == "eyedropper":
				separate += 1
		expect(separate == 0, "the toolbar holds no separate eyedropper button")
	)
	step("Then the paint options stay attached without brush, fill, or spray rows", func():
		activate_tool("paint")
		select_toolbar_item("paint", "Pick Color")
		var options: Node = plugin("PaintPlugin")._options
		expect(options.is_inside_tree(), "the paint options stay attached")
		expect(not options.get_node("Brush").visible, "the brush rows hide")
		expect(not options.get_node("Fill").visible, "the fill row hides")
		expect(not options.get_node("Spray").visible, "the spray rows hide")
	)


func _writer_publishes_cells() -> void:
	step("Given a tool that writes one cell and reports true", func():
		writer = WriterTool.new()
		add_child(writer)
	)
	step("When the base pick applies it", func():
		_clear_notifications()
		writer._apply_pick(WRITER_CELL, WRITER_CELL)
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the base pick publishes the changed cell", func():
		expect(_same_material(WRITER_CELL, VoxelFrame.material(Color.GREEN)), "the writer changes its cell")
		expect(cells_emits == 1, "the base pick emits cells_changed once")
		expect(changed_cells.size() == 1 and changed_cells[0] == WRITER_CELL, "the notification holds the writer cell")
		expect(chunks_emits == 0, "the base pick emits no chunks_changed")
	)


func _reentrant_callback_keeps_writer() -> void:
	step("Given a writer that applies during the eyedropper material signal", func():
		frame.set_cell(CELL, sampled)
		State.set_material(before)
		State.undo_redo.clear_history()
		tool = EYEDROPPER.instantiate() as VoxelTool
		add_child(tool)
		reenter_writer = WriterTool.new()
		add_child(reenter_writer)
		State.material_changed.connect(_on_sample_material_changed, CONNECT_ONE_SHOT)
	)
	step("When the eyedropper samples while the callback writes", func():
		_clear_notifications()
		tool._apply_pick(CELL, CELL)
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then only the writer cell is published", func():
		expect(State.current_material == sampled, "the eyedropper copies the sampled material")
		expect(frame.count() == 2 and _same_material(CELL, sampled), "the sampled voxel keeps its material")
		expect(_same_material(REENTER_CELL, VoxelFrame.material(Color.GREEN)), "the reentrant writer changes its own cell")
		expect(cells_emits == 1, "one writer notification is published")
		expect(changed_cells.size() == 1 and changed_cells[0] == REENTER_CELL, "the notification holds only the writer cell")
		expect(chunks_emits == 0, "the eyedropper adds no chunks_changed")
	)


func _switch_releases_press() -> void:
	var paint := plugin("PaintPlugin")
	step("Given an eyedropper press that holds an edit in the viewport", func():
		expect(paint != null, "the paint plugin is registered")
		if paint == null:
			return
		activate_tool("paint")
		select_toolbar_item("paint", "Pick Color")
		plugin_tool = active_tool_node("PaintPlugin") as VoxelTool
		expect(plugin_tool != null, "the paint plugin selects the eyedropper")
		if plugin_tool == null:
			return
		if plugin_tool.get_parent() == null:
			viewport_scene().add_child(plugin_tool)
		plugin_tool.open_stroke()
		plugin_tool._stroke_active = true
	)
	step("When another tool deactivates the plugin", func():
		if paint != null:
			paint.deactivate_tool()
	)
	step("Then the press edit is closed and the next edit can start", func():
		if plugin_tool == null:
			return
		expect(State.active_edit() == null, "the press edit is closed")
		expect(not plugin_tool._stroke_active, "the press state is cleared")
		var tx := State.begin_edit()
		expect(tx != null, "a later edit can start")
		if tx != null:
			State.cancel_edit(tx)
	)


func _lost_release_ends_stroke() -> void:
	step("Given a base tool with an open stroke", func():
		writer = WriterTool.new()
		add_child(writer)
		expect(writer.open_stroke() != null, "the stroke opens")
		writer._stroke_active = true
	)
	step("When a motion arrives with no button", func():
		var motion := InputEventMouseMotion.new()
		motion.button_mask = 0
		writer.handle_input(motion, Vector2.ZERO)
	)
	step("Then the stroke is closed", func():
		expect(not writer._stroke_active, "the stroke state is cleared")
		expect(State.active_edit() == null, "the edit is closed")
	)


func _clear_notifications() -> void:
	cells_emits = 0
	chunks_emits = 0
	changed_cells.clear()


func _on_sample_material_changed() -> void:
	if is_instance_valid(reenter_writer):
		reenter_writer._apply_pick(REENTER_CELL, REENTER_CELL)


func _on_cells_changed(_frame: int, affected: Array[Vector3i]) -> void:
	cells_emits += 1
	changed_cells.append_array(affected)


func _on_chunks_changed(_frame: int, _affected: Array[Vector3i]) -> void:
	chunks_emits += 1


func _same_material(cell: Vector3i, expected: PackedFloat32Array) -> bool:
	if not frame.has(cell):
		return false
	var actual := VoxelFrame.material(frame.get_color(cell), frame.get_emission(cell), frame.get_metallic(cell), frame.get_roughness(cell))
	return actual == expected

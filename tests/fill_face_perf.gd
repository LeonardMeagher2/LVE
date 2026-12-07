extends "res://tests/test.gd"


const FILL_TOOL := preload("res://plugins/paint/FillTool.gd")

var _gray := Color.from_rgba8(150, 150, 150)
var _blue := Color.from_rgba8(60, 60, 200)

var _settings := preload("res://plugins/paint/PaintSettings.tres")
var tool: Node
var frame: VoxelFrame
var _up := VoxelFrame.face_index(Vector3i.UP)
var _build_us := 0
var _search_us := 0
var _apply_us := 0
var _found := 0
var _start_frame := 0
var _started_ms := 0


func _ready() -> void:
	timeout = 120.0
	test("a 32 by 32 face fill measures the field build, the search, and the apply", _phases, "fill_face_phase_cost")
	test("a 96 by 96 plate with side faces measures the phases", _large_phases, "fill_face_phase_large")
	test("a large face fill streams across frames", _streamed, "fill_face_stream")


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
	_settings.faces = true
	_settings.connected = true
	select_toolbar_item("paint", "Bucket Fill")
	tool = plugin("PaintPlugin")._fill_tool
	frame = State.get_current_voxel_frame()
	_build_us = 0
	_search_us = 0
	_apply_us = 0
	_found = 0
	_start_frame = 0
	_started_ms = 0
	await get_tree().process_frame


func _plate(edge: int) -> void:
	var cells := {}
	for x in edge:
		for z in edge:
			cells[Vector3i(x, 0, z)] = VoxelFrame.material(_gray)
	frame.set_cells(cells)
	sync_viewport()


func _settle() -> void:
	var deadline := Time.get_ticks_msec() + 90000
	while not tool.is_settled() and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	expect(tool.is_settled(), "the fill finished")


func _phase_job(seed_cell: Vector3i) -> Array:
	var job = FILL_TOOL.FillJob.new()
	job.source_frame = frame.copy_frame()
	job.edit_context = State.drawing_context()
	job.selection_mask = State.selection.capture()
	job.seed_cell = seed_cell
	job.face = _up
	job.connected = true
	job.replacement_material = State.current_material
	var face_material: PackedFloat32Array = frame.face_material(seed_cell, _up)
	var build_started := Time.get_ticks_usec()
	var field: Dictionary = job.build_face_field(face_material)
	var build_done := Time.get_ticks_usec()
	var changes := {}
	job.search_faces(field, changes, Callable())
	var search_done := Time.get_ticks_usec()
	var chunks: Array[Vector3i] = job.write_faces(changes.keys(), job.source_frame)
	var apply_done := Time.get_ticks_usec()
	job.source_frame.apply_published(chunks, job.source_frame)
	return [build_done - build_started, search_done - build_done, apply_done - search_done, changes.size()]


func _phases() -> void:
	step("Given a thirty-two by thirty-two gray plate", func():
		_plate(32)
		expect(frame.count() == 1024, "the plate holds one thousand and twenty-four cells")
	)
	step("When the face fill runs three times on a copy", func():
		for attempt in 3:
			var measured := _phase_job(Vector3i(16, 0, 16))
			print("fill_face_phase %d: build=%d us search=%d us apply=%d us faces=%d" % [attempt, measured[0], measured[1], measured[2], measured[3]])
			if attempt == 2:
				_build_us = measured[0]
				_search_us = measured[1]
				_apply_us = measured[2]
				_found = measured[3]
	)
	step("Then the phases cover the plate and stay small", func():
		expect(_found == 2176, "the search finds the whole plate shell")
		expect(_apply_us > 0, "the face apply measures a positive time")
		expect(_build_us + _search_us + _apply_us < 500000, "the three phases stay under half a second")
		expect(frame.face_material(Vector3i(16, 0, 16), _up) == VoxelFrame.material(_gray), "the phase run leaves the live frame untouched")
	)
	step("When the tool fills the same plate through its own path", func():
		var started := Time.get_ticks_usec()
		expect(tool.driver_fill(Vector3i(16, 0, 16), _up) == OK, "the fill accepts the seed")
		_apply_us = Time.get_ticks_usec() - started
	)
	await _settle()
	step("Then the tool path writes the whole plate", func():
		print("fill_face_tool: %d us total" % _apply_us)
		expect(_face_count() == 2176, "the tool path writes the plate shell")
		expect(_apply_us < 500000, "the tool path finishes under half a second")
	)
	step("When the tool fills the same plate with cells", func():
		State.undo_redo.undo()
		var started := Time.get_ticks_usec()
		expect(tool.driver_fill(Vector3i(16, 0, 16), -1) == OK, "the cell fill accepts the seed")
		_build_us = Time.get_ticks_usec() - started
	)
	await _settle()
	step("Then the cell fill reports its own cost", func():
		print("fill_cell_tool: %d us total" % _build_us)
		expect(frame.get_material(Vector3i(16, 0, 16)) == State.current_material, "the cell fill writes the cells")
		State.undo_redo.undo()
	)


func _face_count() -> int:
	var faces := 0
	for chunk: VoxelFrame.Chunk in State.get_current_voxel_frame().chunks.values():
		faces += chunk.face_materials.size()
	return faces


func _large_phases() -> void:
	step("Given a ninety-six by ninety-six gray plate", func():
		_plate(96)
		expect(frame.count() == 9216, "the plate holds nine thousand two hundred and sixteen cells")
	)
	step("When the face fill runs twice on a copy", func():
		for attempt in 2:
			var measured := _phase_job(Vector3i(48, 0, 48))
			print("fill_face_phase_large %d: build=%d us search=%d us apply=%d us faces=%d" % [attempt, measured[0], measured[1], measured[2], measured[3]])
			if attempt == 1:
				_build_us = measured[0]
				_search_us = measured[1]
				_apply_us = measured[2]
				_found = measured[3]
	)
	step("Then the search covers the plate shell", func():
		expect(_found == 18816, "the search finds the whole plate shell")
		expect(_apply_us > 0, "the face apply measures a positive time")
		expect(_build_us + _search_us + _apply_us < 2000000, "the three phases stay under two seconds")
		expect(frame.face_material(Vector3i(48, 0, 48), _up) == VoxelFrame.material(_gray), "the phase run leaves the live frame untouched")
	)


func _streamed() -> void:
	step("Given a ninety-six by ninety-six gray plate", func():
		_plate(96)
		expect(frame.count() == 9216, "the plate holds nine thousand two hundred and sixteen cells")
		_start_frame = Engine.get_process_frames()
		_started_ms = Time.get_ticks_msec()
	)
	step("When the tool fills the plate", func():
		expect(tool.driver_fill(Vector3i(48, 0, 48), _up) == OK, "the fill accepts the seed")
	)
	await _settle()
	step("Then the fill streams and completes", func():
		var frames := Engine.get_process_frames() - _start_frame
		var elapsed_ms := Time.get_ticks_msec() - _started_ms
		print("fill_face_stream: %d ms over %d frames" % [elapsed_ms, frames])
		expect(_face_count() == 18816, "the streamed fill writes the plate shell")
		expect(frames > 1, "the streamed fill yields between slices")
		expect(frame.get_material(Vector3i(48, 0, 48)) == VoxelFrame.material(_gray), "the streamed fill keeps the cell material")
	)

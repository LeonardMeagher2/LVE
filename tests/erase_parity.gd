extends "res://tests/test.gd"


const STATE_SCRIPT := preload("res://Globals/State/State.gd")
const CANCEL_JOB := preload("res://tests/erase_cancel_job.gd")

const CHUNK := VoxelFrame.CHUNK_SIZE
const NEIGHBOUR_CHUNK := Vector3i(1, 0, 0)
const CROSSTALK := [Vector3i(-1, -1, -1), Vector3i(-1, -1, 0), Vector3i(-1, -1, 1), Vector3i(-1, 0, -1), Vector3i(-1, 0, 0), Vector3i(-1, 0, 1), Vector3i(-1, 1, -1), Vector3i(-1, 1, 0), Vector3i(-1, 1, 1), Vector3i(0, -1, -1), Vector3i(0, -1, 0), Vector3i(0, -1, 1), Vector3i(0, 0, -1), Vector3i(0, 0, 1), Vector3i(0, 1, -1), Vector3i(0, 1, 0), Vector3i(0, 1, 1), Vector3i(1, -1, -1), Vector3i(1, -1, 0), Vector3i(1, -1, 1), Vector3i(1, 0, -1), Vector3i(1, 0, 0), Vector3i(1, 0, 1), Vector3i(1, 1, -1), Vector3i(1, 1, 0), Vector3i(1, 1, 1)]


var frame: VoxelFrame
var _fixtures := {}
var _fixture_results: Array = []
var _mixed_results: Array = []
var _erase_samples: Array[int] = []


func _ready() -> void:
	timeout = 120.0
	test("selection deletion removes exactly the selected voxels", _run, "erase_parity")


func _run() -> void:
	step("Given the erase fixtures", func():
		_build_fixtures()
		expect(_fixtures.size() == 11, "the fixture set holds every erase shape")
	)
	step("When every fixture is erased by its selection mask", func():
		_erase_fixtures()
	)
	step("Then every fixture keeps exactly the cells the mask spares", func():
		_expect_fixture_results()
	)
	step("Then a removed chunk invalidates all its crosstalk neighbors", func():
		_expect_full_chunk_invalidation()
	)
	step("When a captured frame loses a whole chunk", func():
		_expect_captured_removal()
	)
	step("When a batch mixes erases and writes around the compaction threshold", func():
		_run_mixed_batches()
	)
	step("Then every mixed batch keeps exactly the cells it changed", func():
		_expect_mixed_results()
	)
	step("When a cancelled erase job stops the work", func():
		_expect_cancellation()
	)
	step("When the editor erases a large selection", func():
		_expect_full_workflow()
	)
	await _settle_erase()
	step("Then the erase publishes one undoable action and keeps the selection", func():
		_expect_workflow_result()
	)
	step("Then undo and redo restore the voxels exactly", func():
		_expect_undo_redo()
	)
	step("Then a no-op erase records no history", func():
		_expect_no_op_history()
	)
	step("Then the erase is independent of the active tool", func():
		_expect_tool_independence()
	)
	step("When the document changes during a large erase", func():
		_expect_stale_document()
	)
	await _settle_erase()
	step("Then the stale erase publishes nothing", func():
		expect(not State.edit_busy(), "the stale erase releases the edit state")
		expect(State.get_current_voxel_frame().count() == 0, "the replacement document keeps no erased voxels")
	)
	step("When a large erase is cancelled and a new one starts at once", func():
		_expect_cancel_then_new()
	)
	await _settle_erase()
	step("Then the cancelled erase published nothing", func():
		expect(State.get_current_voxel_frame().count() == 2 * CHUNK * CHUNK * CHUNK, "the cancelled erase left both chunks intact")
		expect(State.selection.count() == 1, "the second erase kept its one-cell selection")
		expect(not State.edit_busy(), "the replacement erase released the edit state")
	)


func _erase_fixtures() -> void:
	_fixture_results = []
	for label: String in _fixtures:
		var fixture: Dictionary = _fixtures[label]
		var cells: Dictionary = fixture["cells"]
		var mask: Dictionary = fixture["mask"]
		var frame := _frame_of(cells)
		_run_erase_job(frame, mask)
		_fixture_results.append({"label": label, "frame": frame, "mask": mask, "expected": _survivors(cells, mask)})


func _expect_fixture_results() -> void:
	expect(_fixture_results.size() == _fixtures.size(), "every fixture ran once")
	for result: Dictionary in _fixture_results:
		var label: String = result["label"]
		var frame: VoxelFrame = result["frame"]
		var mask: Dictionary = result["mask"]
		var expected: Dictionary = result["expected"]
		expect(frame.count() == expected.size(), "%s keeps exactly the cells the mask spares" % label)
		var survived := 0
		for cell_position: Vector3i in expected:
			if frame.has(cell_position):
				survived += 1
		expect(survived == expected.size(), "%s holds every spared cell" % label)
		var left := 0
		for cell_position: Vector3i in mask:
			if frame.has(cell_position):
				left += 1
		expect(left == 0, "%s holds no masked cell" % label)
		expect(_chunks_match(frame, expected), "%s keeps a chunk only where its cells remain" % label)
		expect(_round_trip_holds(frame), "%s survives a storage round trip" % label)


func _survivors(cells: Dictionary, mask: Dictionary) -> Dictionary:
	var expected := {}
	for cell_position: Vector3i in cells:
		if not mask.has(cell_position):
			expected[cell_position] = true
	return expected


func _expected_after(before: Dictionary, changes: Dictionary) -> Dictionary:
	var expected := {}
	for cell_position: Vector3i in before:
		expected[cell_position] = true
	for cell_position: Vector3i in changes:
		if VoxelFrame.is_empty(changes[cell_position]):
			expected.erase(cell_position)
		else:
			expected[cell_position] = true
	return expected


func _chunks_match(active_frame: VoxelFrame, expected: Dictionary) -> bool:
	var counts := {}
	for cell_position: Vector3i in expected:
		var location := VoxelFrame.chunk_position(cell_position)
		counts[location] = counts.get(location, 0) + 1
	if active_frame.chunks.size() != counts.size():
		return false
	for location: Vector3i in counts:
		var chunk: VoxelFrame.Chunk = active_frame.chunks.get(location)
		if chunk == null or chunk.occupied_count != counts[location]:
			return false
	return true


func _round_trip_holds(active_frame: VoxelFrame) -> bool:
	var restored := VoxelFrame.new()
	restored.restore_storage(active_frame.copy_frame().storage_data())
	if restored.count() != active_frame.count():
		return false
	for cell_position: Vector3i in active_frame.positions():
		if not restored.has(cell_position):
			return false
	return true


func _expect_full_chunk_invalidation() -> void:
	var cells := _full_chunk_cells(Vector3i.ZERO)
	cells[Vector3i(CHUNK, 0, 0)] = VoxelFrame.material(Color.RED)
	var frame := _frame_of(cells)
	var mask := _slots_of(Vector3i.ZERO)
	var changed := _run_erase_job(frame, mask)
	var listed := _set_of(changed)
	expect(listed.has(Vector3i.ZERO), "the removed chunk is listed")
	var missing := 0
	for offset: Vector3i in CROSSTALK:
		if not listed.has(Vector3i.ZERO + offset):
			missing += 1
	expect(missing == 0, "all twenty-six crosstalk neighbors of the removed chunk are listed")


func _run_erase_job(target: VoxelFrame, mask: Dictionary) -> Array[Vector3i]:
	var job: Variant = STATE_SCRIPT.EraseJob.new()
	job.edited_frame = target
	job.selection_mask = mask
	job.run()
	return job.changed_chunks


func _expect_cancellation() -> void:
	var cells := _three_partial_chunks()
	var mask := cells.duplicate()
	var source := _frame_of(cells)
	expect(mask.size() > 4096, "the cancellation fixture reaches a prep checkpoint")

	var entry_job: Variant = CANCEL_JOB.new()
	entry_job.cancel_after = 0
	entry_job.edited_frame = source.copy_frame()
	entry_job.selection_mask = mask
	entry_job.run()
	expect(entry_job.checks == 1, "the entry job stopped at its first checkpoint")
	expect(entry_job.changed_chunks.is_empty(), "the entry job reports no changed chunks")
	expect(entry_job.edited_frame.count() == source.count(), "the entry job leaves its frame untouched")

	var prep_job: Variant = CANCEL_JOB.new()
	prep_job.cancel_after = 1
	prep_job.edited_frame = source.copy_frame()
	prep_job.selection_mask = mask
	prep_job.run()
	expect(prep_job.checks == 2, "the prep job stopped inside the prep loop")
	expect(prep_job.changed_chunks.is_empty(), "the prep job reports no changed chunks")
	expect(prep_job.edited_frame.count() == source.count(), "the prep job leaves its frame untouched")

	var write_job: Variant = CANCEL_JOB.new()
	write_job.cancel_after = 3
	write_job.edited_frame = source.copy_frame()
	write_job.selection_mask = mask
	write_job.run()
	expect(write_job.checks == 4, "the write job stopped at the second chunk checkpoint")
	expect(write_job.changed_chunks.is_empty(), "the write job publishes no changed chunks")
	expect(write_job.edited_frame.count() < source.count(), "the write job stopped partway through its copy")
	expect(source.count() == cells.size(), "the cancelled jobs leave the source frame untouched")

	var done_job: Variant = CANCEL_JOB.new()
	done_job.cancel_after = 1000
	done_job.edited_frame = source.copy_frame()
	done_job.selection_mask = mask
	done_job.run()
	expect(done_job.changed_chunks.size() >= 3, "the uncancelled job reports every changed chunk")
	expect(done_job.edited_frame.count() == 0, "the uncancelled job erases every selected cell")
	expect(source.count() == cells.size(), "the uncancelled job also leaves the source frame untouched")


func _expect_captured_removal() -> void:
	var cells := _full_chunk_cells(Vector3i.ZERO)
	cells[Vector3i(CHUNK, 0, 0)] = VoxelFrame.material(Color.BLUE)
	var frame := _frame_of(cells)
	var snapshot: Dictionary = frame.capture()
	var kept: VoxelFrame.Chunk = snapshot[Vector3i.ZERO]
	expect(frame._shared_chunks.has(Vector3i.ZERO), "the capture marks the chunk shared")
	expect(kept.occupied_count == CHUNK * CHUNK * CHUNK, "the snapshot holds the full chunk")

	var changed := _run_erase_job(frame, _slots_of(Vector3i.ZERO))
	expect(not frame.chunks.has(Vector3i.ZERO), "the frame drops the erased chunk")
	expect(not frame._shared_chunks.has(Vector3i.ZERO), "the shared marker goes with the dropped chunk")
	expect(changed.has(Vector3i.ZERO), "the removed chunk is reported")
	var stale := 0
	for location in frame._shared_chunks:
		if not frame.chunks.has(location):
			stale += 1
	expect(stale == 0, "no shared marker outlives its chunk")

	expect(snapshot[Vector3i.ZERO] == kept, "the snapshot keeps the same chunk object")
	expect(kept.occupied_count == CHUNK * CHUNK * CHUNK, "the snapshot chunk keeps its voxels")
	expect(kept.get_color(Vector3i.ZERO) == Color.RED, "the snapshot chunk keeps its color")
	expect(snapshot.has(NEIGHBOUR_CHUNK), "the snapshot holds the neighbour chunk")
	expect(frame.chunks[NEIGHBOUR_CHUNK] == snapshot[NEIGHBOUR_CHUNK], "the untouched neighbour stays shared")
	expect(frame._shared_chunks.has(NEIGHBOUR_CHUNK), "the untouched neighbour keeps its shared marker")

	frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.GREEN))
	expect(frame._shared_chunks.has(Vector3i.ZERO) == false, "the new chunk at the freed location is not shared")
	expect(frame.get_color(Vector3i.ZERO) == Color.GREEN, "the frame holds the new voxel")
	expect(kept.get_color(Vector3i.ZERO) == Color.RED, "the snapshot chunk keeps its original voxel")

	frame.restore(snapshot)
	expect(frame.chunks.has(Vector3i.ZERO), "restore brings the chunk back")
	expect(frame.get_color(Vector3i.ZERO) == Color.RED, "restore returns the original voxel")


func _three_partial_chunks() -> Dictionary:
	var cells := {}
	for index in 3:
		for cell_position: Vector3i in _slab_cells(Vector3i(index * CHUNK, 0, 0), 0, 0, 11):
			cells[cell_position] = VoxelFrame.material(Color.RED)
	return cells


func _run_mixed_batches() -> void:
	_mixed_results = []
	_record_mixed_batch("mixed_below", _percell_frame, _mixed_batch(1000, 5))
	_record_mixed_batch("mixed_at_threshold", _percell_frame, _mixed_batch(2048, 5))
	_record_mixed_batch("mixed_above_threshold", _percell_frame, _mixed_batch(3000, 5))
	_record_mixed_batch("mixed_write_only", _percell_frame, _write_only_batch(20))
	_record_mixed_batch("mixed_on_shared", _shared_frame, _mixed_batch(2000, 5))
	_record_mixed_batch("mixed_uniform_fill", _partial_frame, _uniform_batch())


func _record_mixed_batch(label: String, builder: Callable, changes: Dictionary) -> void:
	var mixed: VoxelFrame = builder.call()
	var before := {}
	for cell_position: Vector3i in mixed.positions():
		before[cell_position] = mixed.get_material(cell_position)
	var expected := _expected_after(before, changes)
	mixed.set_cells(changes)
	_mixed_results.append({"label": label, "frame": mixed, "before": before, "changes": changes, "expected": expected})


func _expect_mixed_results() -> void:
	expect(_mixed_results.size() == 6, "every mixed batch ran once")
	for result: Dictionary in _mixed_results:
		var label: String = result["label"]
		var mixed: VoxelFrame = result["frame"]
		var before: Dictionary = result["before"]
		var changes: Dictionary = result["changes"]
		var expected: Dictionary = result["expected"]
		expect(mixed.count() == expected.size(), "%s keeps exactly the cells its batch leaves" % label)
		var survived := 0
		for cell_position: Vector3i in expected:
			if mixed.has(cell_position):
				survived += 1
		expect(survived == expected.size(), "%s holds every cell its batch leaves" % label)
		var erased := 0
		for cell_position: Vector3i in changes:
			if VoxelFrame.is_empty(changes[cell_position]) and mixed.has(cell_position):
				erased += 1
		expect(erased == 0, "%s drops every erased cell" % label)
		var written := 0
		for cell_position: Vector3i in changes:
			if VoxelFrame.is_empty(changes[cell_position]):
				continue
			if mixed.get_material(cell_position) != changes[cell_position]:
				written += 1
		expect(written == 0, "%s gives every written cell its material" % label)
		var untouched := 0
		for cell_position: Vector3i in before:
			if changes.has(cell_position) or not expected.has(cell_position):
				continue
			if mixed.get_material(cell_position) != before[cell_position]:
				untouched += 1
		expect(untouched == 0, "%s leaves every untouched cell alone" % label)
		expect(_chunks_match(mixed, expected), "%s keeps a chunk only where its cells remain" % label)
		expect(_round_trip_holds(mixed), "%s survives a storage round trip" % label)


func _percell_frame() -> VoxelFrame:
	var frame := VoxelFrame.new()
	var material := VoxelFrame.material(Color.RED)
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				frame.set_cell(Vector3i(x, y, z), material)
	return frame


func _shared_frame() -> VoxelFrame:
	return _frame_of(_full_chunk_cells(Vector3i.ZERO))


func _partial_frame() -> VoxelFrame:
	return _frame_of(_slab_cells(Vector3i.ZERO, 0, 0, 7))


func _mixed_batch(erase_count: int, write_count: int) -> Dictionary:
	var changes := {}
	var erased := VoxelFrame.material(Color.TRANSPARENT)
	var written := VoxelFrame.material(Color.GREEN, Color.BLUE, 0.5, 0.25)
	var index := 0
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				if index < erase_count:
					changes[Vector3i(x, y, z)] = erased
				index += 1
	for offset in write_count:
		changes[Vector3i(CHUNK + offset, 0, 0)] = written
	return changes


func _write_only_batch(write_count: int) -> Dictionary:
	var changes := {}
	var written := VoxelFrame.material(Color.GREEN, Color.BLUE, 0.5, 0.25)
	for offset in write_count:
		changes[Vector3i(offset, 3, 3)] = written
		changes[Vector3i(CHUNK + offset, 0, 0)] = written
	return changes


func _uniform_batch() -> Dictionary:
	var changes := {}
	var written := VoxelFrame.material(Color.GREEN, Color.BLUE, 0.5, 0.25)
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				changes[Vector3i(x, y, z)] = written
	return changes


func _expect_full_workflow() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	var cells := _full_chunk_cells(Vector3i.ZERO)
	for cell_position: Vector3i in _full_chunk_cells(Vector3i(CHUNK, 0, 0)):
		cells[cell_position] = VoxelFrame.material(Color.GREEN)
	cells[Vector3i(CHUNK * 2, 0, 0)] = VoxelFrame.material(Color.BLUE)
	frame.set_cells(cells)
	State.document._bounds_dirty = true
	State.selection.clear()
	for cell_position: Vector3i in _slots_of(Vector3i.ZERO):
		State.selection.add(cell_position)
	for cell_position: Vector3i in _slots_of(Vector3i(CHUNK, 0, 0)):
		State.selection.add(cell_position)
	State.undo_redo.clear_history()
	_erase_samples.clear()
	_erase_started_us = Time.get_ticks_usec()
	State.erase_selection()


var _erase_started_us := 0


func _settle_erase() -> void:
	while State.edit_busy() or not State._erase_jobs.is_empty():
		await get_tree().process_frame
	if _erase_started_us > 0:
		_erase_samples.append(Time.get_ticks_usec() - _erase_started_us)
		_erase_started_us = 0


func _expect_workflow_result() -> void:
	expect(frame.count() == 1, "the erase leaves only the marker voxel")
	expect(frame.get_color(Vector3i(CHUNK * 2, 0, 0)) == Color.BLUE, "the third chunk keeps its voxel")
	expect(State.selection.count() == 2 * CHUNK * CHUNK * CHUNK, "the erase preserves the selection")
	expect(State.undo_redo.has_undo(), "the erase records one undo action")
	expect(_erase_samples.size() == 1, "the erase workflow time was recorded")
	print("MEASURE erase workflow: cells=%d full workflow %d us" % [2 * CHUNK * CHUNK * CHUNK, _erase_samples[0]])


func _expect_undo_redo() -> void:
	State.undo_redo.undo()
	expect(frame.count() == 2 * CHUNK * CHUNK * CHUNK + 1, "undo restores every erased voxel")
	State.undo_redo.redo()
	expect(frame.count() == 1, "redo removes them again")


func _expect_no_op_history() -> void:
	State.undo_redo.clear_history()
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	State.selection.clear()
	State.selection.add(Vector3i(4, 4, 4))
	State.erase_selection()
	expect(not State.undo_redo.has_undo(), "erasing an empty cell records no history")
	expect(frame.count() == 1, "erasing an empty cell keeps the frame")


func _expect_tool_independence() -> void:
	var results: Array[int] = []
	for tool_button in ["Toolbar", "selection", "fill"]:
		State.document = VoxelDocument.new()
		frame = State.get_current_voxel_frame()
		frame.set_cells(_full_chunk_cells(Vector3i.ZERO))
		State.selection.clear()
		for cell_position: Vector3i in _slots_of(Vector3i.ZERO):
			State.selection.add(cell_position)
		State.undo_redo.clear_history()
		activate_tool(tool_button)
		State.erase_selection()
		results.append(frame.count())
	expect(results == [0, 0, 0], "every tool leaves the same erase result")


func _expect_stale_document() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	frame.set_cells(_two_chunk_cells())
	State.selection.clear()
	for cell_position: Vector3i in _slots_of(Vector3i.ZERO):
		State.selection.add(cell_position)
	for cell_position: Vector3i in _slots_of(Vector3i(CHUNK, 0, 0)):
		State.selection.add(cell_position)
	State.undo_redo.clear_history()
	_erase_started_us = 0
	State.erase_selection()
	State.document = VoxelDocument.new()


func _expect_cancel_then_new() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	var cells := _two_chunk_cells()
	cells[Vector3i(CHUNK * 2, 0, 0)] = VoxelFrame.material(Color.BLUE)
	frame.set_cells(cells)
	State.selection.clear()
	for cell_position: Vector3i in _slots_of(Vector3i.ZERO):
		State.selection.add(cell_position)
	for cell_position: Vector3i in _slots_of(Vector3i(CHUNK, 0, 0)):
		State.selection.add(cell_position)
	State.undo_redo.clear_history()
	_erase_started_us = 0
	State.erase_selection()
	State._interrupt_erase()
	State.selection.clear()
	State.selection.add(Vector3i(CHUNK * 2, 0, 0))
	State.erase_selection()


func _two_chunk_cells() -> Dictionary:
	var cells := _full_chunk_cells(Vector3i.ZERO)
	for cell_position: Vector3i in _full_chunk_cells(Vector3i(CHUNK, 0, 0)):
		cells[cell_position] = VoxelFrame.material(Color.GREEN)
	return cells


func _build_fixtures() -> void:
	_fixtures = {}
	var full_full := _full_chunk_cells(Vector3i.ZERO)
	full_full[Vector3i(CHUNK, 0, 0)] = VoxelFrame.material(Color.RED)
	_fixtures["full_slots_full_chunk"] = {"cells": full_full, "mask": _slots_of(Vector3i.ZERO)}
	var full_partial := _slab_cells(Vector3i.ZERO, 0, 0, 7)
	full_partial[Vector3i(CHUNK, 0, 0)] = VoxelFrame.material(Color.RED)
	_fixtures["full_slots_partial_chunk"] = {"cells": full_partial, "mask": _slots_of(Vector3i.ZERO)}
	_fixtures["all_occupied_partial_chunk"] = {"cells": _slab_cells(Vector3i.ZERO, 0, 0, 7), "mask": _slab_cells(Vector3i.ZERO, 0, 0, 7)}
	_fixtures["half_slab"] = {"cells": _full_chunk_cells(Vector3i.ZERO), "mask": _slab_cells(Vector3i.ZERO, 0, 0, 7)}
	_fixtures["quarter_slab"] = {"cells": _full_chunk_cells(Vector3i.ZERO), "mask": _slab_cells(Vector3i.ZERO, 0, 0, 3)}
	_fixtures["mixed_materials"] = {"cells": _mixed_chunk_cells(Vector3i.ZERO, 64), "mask": _slab_cells(Vector3i.ZERO, 0, 0, 11)}
	var single := {}
	var single_mask := {}
	for index in 64:
		var location := Vector3i(index % 4, (index / 4) % 4, index / 16)
		var cell := location * CHUNK
		single[cell] = VoxelFrame.material(Color.RED)
		single_mask[cell] = true
	_fixtures["one_cell_chunks"] = {"cells": single, "mask": single_mask}
	var small := {}
	for x in 8:
		small[Vector3i(x, 0, 0)] = VoxelFrame.material(Color.RED)
	_fixtures["ordinary_small"] = {"cells": small, "mask": small}
	var sparse := {}
	var sparse_mask := {}
	for index in 20:
		sparse[Vector3i(index, index % 4, 0)] = VoxelFrame.material(Color.RED)
	for z in 8:
		for y in 8:
			for x in 8:
				sparse_mask[Vector3i(x, y, z)] = true
	_fixtures["sparse_empty_partial"] = {"cells": sparse, "mask": sparse_mask}
	var negative := _slab_cells(Vector3i(-CHUNK, -CHUNK, -CHUNK), 0, 0, 7)
	_fixtures["negative_cells"] = {"cells": negative, "mask": negative}
	var multi := _slab_cells(Vector3i.ZERO, 0, 0, 15)
	for cell_position: Vector3i in _slab_cells(Vector3i(CHUNK, 0, 0), 0, 0, 7):
		multi[cell_position] = VoxelFrame.material(Color.GREEN)
	for cell_position: Vector3i in _slab_cells(Vector3i(CHUNK, CHUNK, 0), 0, 0, 3):
		multi[cell_position] = VoxelFrame.material(Color.BLUE)
	var multi_mask := {}
	for cell_position: Vector3i in multi:
		multi_mask[cell_position] = true
	_fixtures["multi_chunk"] = {"cells": multi, "mask": multi_mask}


func _full_chunk_cells(location: Vector3i) -> Dictionary:
	return _slab_cells(location, 0, 0, CHUNK - 1)


func _slab_cells(location: Vector3i, axis: int, from: int, to: int) -> Dictionary:
	var cells := {}
	var origin := location * CHUNK
	for z in CHUNK:
		for y in CHUNK:
			for x in range(from, to + 1):
				var local := Vector3i(x, y, z)
				cells[origin + local] = VoxelFrame.material(Color.RED)
	return cells


func _mixed_chunk_cells(location: Vector3i, materials: int) -> Dictionary:
	var cells := {}
	var origin := location * CHUNK
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				var index := x + CHUNK * (y + CHUNK * z)
				cells[origin + Vector3i(x, y, z)] = VoxelFrame.material(Color.from_rgba8(index % 256, (index * 3) % 256, (index * 7) % 256), Color.BLACK, float(index % 5) / 4.0, float(index % 3) / 2.0)
	return cells


func _slots_of(location: Vector3i) -> Dictionary:
	return _slab_cells(location, 0, 0, CHUNK - 1)


func _frame_of(cells: Dictionary) -> VoxelFrame:
	var built := VoxelFrame.new()
	built.set_cells(cells)
	return built


func _set_of(locations: Array[Vector3i]) -> Dictionary:
	var seen := {}
	for location in locations:
		seen[location] = true
	return seen

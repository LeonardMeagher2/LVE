extends "res://tests/test.gd"


const CANCEL_JOB := preload("res://tests/region_search_cancel_job.gd")
const WAND_TOOL := preload("res://plugins/selection/tools/WandSelectTool.gd")

const CHUNK := VoxelFrame.CHUNK_SIZE

var frame: VoxelFrame
var fill_tool: Node
var wand_tool: Node
var _sink := 0
var _fill_samples: Array[int] = []
var _wand_samples: Array[int] = []
var _workflow_started_us := 0


func _ready() -> void:
	timeout = 120.0
	test("the shared region search returns the expected cells and costs less", _run, "region_search_parity")


func _run() -> void:
	step("Given the native region search", func():
		_expect_native_loaded()
	)
	step("When a block is searched inside and outside a slice band", func():
		_expect_slice_band()
	)
	step("Then the search returns the expected cells", func():
		_expect_search_results()
	)
	step("Then the seed contract is stated", func():
		_expect_seed_contract()
	)
	step("Then the batch cursor hands out bounded slices and loses no tail", func():
		_expect_batch_cursor()
	)
	step("Then the direct value contract saves a conversion pass", func():
		_expect_conversion_cost()
	)
	step("Then the per-chunk checkpoint cost is reported", func():
		_expect_checkpoint_cost()
	)
	step("When a search job is cancelled at entry and mid-work", func():
		_expect_cancellation()
	)
	step("Then the search leaves its snapshot untouched", func():
		_expect_snapshot_immutable()
	)
	step("When the fill tool runs its complete workflow", func():
		_start_fill_workflow()
	)
	await _settle_fill_workflow()
	step("Then the fill settled result is correct", func():
		expect(frame.count() == 8192, "the fill keeps the voxel count")
		expect(frame.get_color(Vector3i(16, 8, 8)) == Color.GREEN, "the fill painted the connected block")
		expect(State.undo_redo.has_undo(), "the fill recorded one undo action")
		expect(_fill_samples.size() == 1, "the fill workflow was timed")
		print("MEASURE search workflow: fill %d us over 8192 cells" % _fill_samples[0])
	)
	step("When the wand tool runs its complete workflow", func():
		_start_wand_workflow()
	)
	await _settle_wand_workflow()
	step("Then the wand settled result is correct", func():
		expect(frame.count() == 8192, "the wand leaves the source voxels")
		expect(State.selection.count() == 8192, "the wand selected the whole block")
		expect(State.undo_redo.has_undo(), "the wand recorded one undo action")
		expect(_wand_samples.size() == 1, "the wand workflow was timed")
		print("MEASURE search workflow: wand %d us over 8192 cells" % _wand_samples[0])
	)
	step("Then the wand modes, symmetry, and undo stay correct", func():
		_expect_modes_and_symmetry()
	)


func _expect_native_loaded() -> void:
	expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native region search is loaded")


func _expect_slice_band() -> void:
	var cells := _block_cells(Vector3i.ZERO, Vector3i(7, 7, 7))
	var built := _frame_of(cells)
	var target := built.get_material(Vector3i.ZERO)
	var seed_outside := {}
	VoxelRegionSearch.find(seed_outside, built, Vector3i(0, 0, 0), target, true, true, {}, null, Callable(), 0, 3, 2)
	expect(seed_outside.is_empty(), "a connected search whose seed lies outside the slice band finds nothing")
	var banded := {}
	VoxelRegionSearch.find(banded, built, Vector3i(3, 4, 4), target, true, true, {}, null, Callable(), 0, 3, 2)
	expect(banded.size() == 128, "the slice band holds exactly its two layers of the block")
	expect(banded.has(Vector3i(3, 0, 0)) and banded.has(Vector3i(4, 7, 7)), "the slice band includes its first and last layer")
	expect(not banded.has(Vector3i(2, 7, 7)) and not banded.has(Vector3i(5, 0, 0)), "the slice band excludes the layers on either side")


func _expect_search_results() -> void:
	var built := VoxelFrame.new()
	var material := VoxelFrame.material(Color.RED)
	built.set_cell(Vector3i.ZERO, material)
	built.set_cell(Vector3i(1, 0, 0), material)
	built.set_cell(Vector3i(1, 1, 1), material)
	var target := built.get_material(Vector3i.ZERO)
	var connected := {}
	VoxelRegionSearch.find(connected, built, Vector3i.ZERO, target, true, true)
	expect(connected.size() == 2, "the connected search returns the seed and its face neighbour")
	expect(connected.has(Vector3i.ZERO) and connected.has(Vector3i(1, 0, 0)), "the connected search returns both face-connected cells")
	expect(not connected.has(Vector3i(1, 1, 1)), "the connected search leaves the diagonal cell out")
	var disconnected := {}
	VoxelRegionSearch.find(disconnected, built, Vector3i.ZERO, target, false, true)
	expect(disconnected.size() == 3, "the disconnected search returns every red cell")
	expect(disconnected.has(Vector3i(1, 1, 1)), "the disconnected search includes the diagonal cell")
	var block := _block_cells(Vector3i.ZERO, Vector3i(7, 7, 7))
	var block_frame := _frame_of(block)
	var block_target := block_frame.get_material(Vector3i.ZERO)
	var occupied := {}
	VoxelRegionSearch.find(occupied, block_frame, Vector3i.ZERO, block_target, false, true)
	expect(occupied.size() == block.size(), "the disconnected search covers every occupied cell")
	var barrier := {}
	for cell_position: Vector3i in block:
		if cell_position.x != 3:
			barrier[cell_position] = true
	var left := {}
	VoxelRegionSearch.find(left, block_frame, Vector3i.ZERO, block_target, true, true, barrier)
	expect(left.size() == 192, "the barrier keeps the three layers on the seed side")
	expect(not left.has(Vector3i(3, 0, 0)), "the barrier wall stays out of the seed region")
	var right := {}
	VoxelRegionSearch.find(right, block_frame, Vector3i(7, 0, 0), block_target, true, true, barrier)
	expect(right.size() == 256, "the barrier keeps the four layers on the far side")
	expect(left.size() + right.size() + 64 == block.size(), "the two barrier regions and the wall account for the block")


func _expect_seed_contract() -> void:
	var built := VoxelFrame.new()
	built.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	built.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.RED))
	var target := VoxelFrame.material(Color.RED)
	var empty_seed := Vector3i(2, 0, 0)
	var production := {}
	VoxelRegionSearch.find(production, built, empty_seed, target, true, true)
	expect(production.is_empty(), "the shared search adds nothing for an empty seed")
	expect(not production.has(empty_seed), "the empty seed stays out of the connected result")
	var mismatched := {}
	VoxelRegionSearch.find(mismatched, built, Vector3i.ZERO, VoxelFrame.material(Color.BLUE), true, true)
	expect(mismatched.is_empty(), "the shared search adds nothing for a seed of another material")
	var mask := {Vector3i(4, 0, 0): true}
	var masked := {}
	VoxelRegionSearch.find(masked, built, Vector3i.ZERO, target, true, true, mask)
	expect(masked.has(Vector3i.ZERO), "the seed joins the result even when the mask excludes it")
	expect(not masked.has(Vector3i(4, 0, 0)), "the mask keeps the other region out")
	var disconnected := {}
	VoxelRegionSearch.find(disconnected, built, empty_seed, target, false, true)
	expect(disconnected.size() == 2, "the disconnected search ignores the seed and finds both red voxels")
	expect(disconnected.has(Vector3i.ZERO) and disconnected.has(Vector3i(4, 0, 0)), "the disconnected search returns both red voxels")
	expect(not disconnected.has(empty_seed), "the empty seed stays out of the disconnected result")


func _expect_batch_cursor() -> void:
	var queue := VoxelRegionSearch.BatchQueue.new()
	var cursor := VoxelRegionSearch.BatchCursor.new(queue)
	expect(cursor.next_end(2) == -1, "an empty queue yields no slice")
	var first := {Vector3i(0, 0, 0): true, Vector3i(1, 0, 0): true, Vector3i(2, 0, 0): true}
	var second := {Vector3i(3, 0, 0): true, Vector3i(4, 0, 0): true}
	expect(queue.push(first), "the first batch is accepted")
	expect(queue.push(second), "the second batch is accepted")
	expect(not cursor.is_done(), "a queued batch reports not done")
	var end := cursor.next_end(2)
	expect(end == 2, "the first slice ends at the limit inside the batch")
	expect(cursor.keys[0] == Vector3i(0, 0, 0) and cursor.keys[1] == Vector3i(1, 0, 0), "the first slice holds the first two keys")
	cursor.cursor = end
	expect(cursor.cursor < cursor.keys.size(), "the batch keeps one key after the first slice")
	expect(not cursor.is_done(), "a partly applied batch is not done")
	end = cursor.next_end(2)
	expect(end == 3, "the second slice takes the last key of the batch")
	cursor.cursor = end
	end = cursor.next_end(2)
	expect(end == 2, "the next slice loads the second batch")
	expect(cursor.keys[0] == Vector3i(3, 0, 0), "the second batch starts at its first key")
	cursor.cursor = end
	expect(cursor.is_done(), "the drained queue with every key applied reports done")
	expect(cursor.next_end(2) == -1, "no slice waits on a drained queue")
	expect(cursor.is_done(), "an empty queue reports done without a producer state")
	var weak: WeakRef = weakref(queue)
	cursor = null
	queue = null
	expect(weak.get_ref() == null, "dropping the cursor releases its queue")


func _expect_conversion_cost() -> void:
	var cells := _block_cells(Vector3i.ZERO, Vector3i(31, 15, 15))
	var built := _frame_of(cells)
	var target := built.get_material(Vector3i.ZERO)
	var replacement := VoxelFrame.material(Color.GREEN)
	var convert_us := _time_min(func():
		var matches := {}
		VoxelRegionSearch.find(matches, built, Vector3i.ZERO, target, true, true)
		var changes := {}
		for cell_position in matches:
			changes[cell_position] = replacement
		_sink = changes.size()
	, 5)
	var direct_us := _time_min(func():
		var changes := {}
		VoxelRegionSearch.find(changes, built, Vector3i.ZERO, target, true, replacement)
		_sink = changes.size()
	, 5)
	expect(_sink == cells.size(), "the search found the whole block")
	print("MEASURE search conversion: cells=%d set_then_convert %d us, direct_value %d us" % [cells.size(), convert_us, direct_us])
	expect(direct_us < convert_us, "writing the value during the search beats a separate conversion pass")


func _expect_checkpoint_cost() -> void:
	var sparse := _frame_of(_scattered_cells(80, CHUNK))
	var sparse_target := sparse.get_material(Vector3i.ZERO)
	var dense := _frame_of(_block_cells(Vector3i.ZERO, Vector3i(31, 15, 15)))
	var dense_target := dense.get_material(Vector3i.ZERO)
	var job := VoxelFrame.EditJob.new()
	var sparse_plain := _time_min(func():
		var matches := {}
		VoxelRegionSearch.find(matches, sparse, Vector3i.ZERO, sparse_target, false, true)
		_sink = matches.size()
	, 5)
	var sparse_job := _time_min(func():
		var matches := {}
		VoxelRegionSearch.find(matches, sparse, Vector3i.ZERO, sparse_target, false, true, {}, job)
		_sink = matches.size()
	, 5)
	var dense_plain := _time_min(func():
		var matches := {}
		VoxelRegionSearch.find(matches, dense, Vector3i.ZERO, dense_target, false, true)
		_sink = matches.size()
	, 5)
	var dense_job := _time_min(func():
		var matches := {}
		VoxelRegionSearch.find(matches, dense, Vector3i.ZERO, dense_target, false, true, {}, job)
		_sink = matches.size()
	, 5)
	expect(_sink == 8192, "the dense scan found the whole block")
	print("MEASURE search checkpoint: sparse chunks=%d plain %d us, with_job %d us, delta %d us; dense chunks=%d plain %d us, with_job %d us, delta %d us" % [
		sparse.chunks.size(), sparse_plain, sparse_job, sparse_job - sparse_plain,
		dense.chunks.size(), dense_plain, dense_job, dense_job - dense_plain,
	])


func _expect_cancellation() -> void:
	var cells := _three_chunks()
	var source := _frame_of(cells)
	var target := source.get_material(Vector3i.ZERO)
	expect(cells.size() > 8192, "the cancellation fixture reaches two checkpoints")
	var entry_job: Variant = CANCEL_JOB.new()
	entry_job.cancel_after = 0
	entry_job.source_frame = source
	entry_job.seed_cell = Vector3i.ZERO
	entry_job.target_material = target
	entry_job.connected = true
	entry_job.replacement_material = VoxelFrame.material(Color.GREEN)
	entry_job.apply_changes = false
	entry_job.run()
	expect(entry_job.checks == 1, "the entry job stopped at its first checkpoint")
	expect(entry_job.matching_cells.is_empty(), "the entry job reports no matches")
	var mid_job: Variant = CANCEL_JOB.new()
	mid_job.cancel_after = 1
	mid_job.source_frame = source
	mid_job.seed_cell = Vector3i.ZERO
	mid_job.target_material = target
	mid_job.connected = true
	mid_job.replacement_material = VoxelFrame.material(Color.GREEN)
	mid_job.apply_changes = false
	mid_job.run()
	expect(mid_job.checks == 2, "the mid-work job stopped at the second checkpoint")
	expect(mid_job.matching_cells.is_empty(), "the mid-work job reports no matches")
	var done_job: Variant = CANCEL_JOB.new()
	done_job.cancel_after = 1000
	done_job.source_frame = source
	done_job.seed_cell = Vector3i.ZERO
	done_job.target_material = target
	done_job.connected = true
	done_job.replacement_material = VoxelFrame.material(Color.GREEN)
	done_job.apply_changes = false
	done_job.run()
	expect(done_job.matching_cells.size() == cells.size(), "the uncancelled job matches every connected cell")
	var sparse_cells := _scattered_cells(80, CHUNK)
	expect(sparse_cells.size() == 125, "the sparse fixture holds one cell per chunk")
	var sparse := _frame_of(sparse_cells)
	var sparse_before := sparse.storage_data()
	var sparse_target := sparse.get_material(Vector3i.ZERO)
	var sparse_entry: Variant = CANCEL_JOB.new()
	sparse_entry.cancel_after = 0
	sparse_entry.source_frame = sparse
	sparse_entry.seed_cell = Vector3i.ZERO
	sparse_entry.target_material = sparse_target
	sparse_entry.connected = false
	sparse_entry.replacement_material = VoxelFrame.material(Color.GREEN)
	sparse_entry.apply_changes = false
	sparse_entry.run()
	expect(sparse_entry.checks == 1, "the disconnected entry job stopped at its first checkpoint")
	expect(sparse_entry.matching_cells.is_empty(), "the disconnected entry job reports no matches")
	var sparse_mid: Variant = CANCEL_JOB.new()
	sparse_mid.cancel_after = 10
	sparse_mid.source_frame = sparse
	sparse_mid.seed_cell = Vector3i.ZERO
	sparse_mid.target_material = sparse_target
	sparse_mid.connected = false
	sparse_mid.replacement_material = VoxelFrame.material(Color.GREEN)
	sparse_mid.apply_changes = false
	sparse_mid.run()
	expect(sparse_mid.checks == 11, "the disconnected scan stopped at a chunk boundary")
	expect(sparse_mid.matching_cells.is_empty(), "the disconnected mid-scan job discards its partial result")
	expect(sparse.storage_data() == sparse_before, "the cancelled scan leaves the snapshot bytes unchanged")
	var publish_job: Variant = CANCEL_JOB.new()
	publish_job.cancel_after = 10
	publish_job.source_frame = sparse.copy_frame()
	publish_job.seed_cell = Vector3i.ZERO
	publish_job.target_material = sparse_target
	publish_job.connected = false
	publish_job.replacement_material = VoxelFrame.material(Color.GREEN)
	publish_job.apply_changes = true
	publish_job.run()
	expect(publish_job.changed_chunks.is_empty(), "a cancelled disconnected fill publishes no chunk")
	expect(publish_job.matching_cells.is_empty(), "a cancelled disconnected fill reports no matches")
	expect(publish_job.source_frame.count() == sparse_cells.size(), "a cancelled disconnected fill leaves its copy unchanged")
	var sparse_done: Variant = CANCEL_JOB.new()
	sparse_done.cancel_after = 100000
	sparse_done.source_frame = sparse
	sparse_done.seed_cell = Vector3i.ZERO
	sparse_done.target_material = sparse_target
	sparse_done.connected = false
	sparse_done.replacement_material = VoxelFrame.material(Color.GREEN)
	sparse_done.apply_changes = false
	sparse_done.run()
	expect(sparse_done.matching_cells.size() == sparse_cells.size(), "the uncancelled disconnected scan matches every cell")


func _expect_snapshot_immutable() -> void:
	var cells := _block_cells(Vector3i.ZERO, Vector3i(31, 15, 15))
	var source := _frame_of(cells)
	var snapshot: Dictionary = source.capture()
	var before := source.storage_data()
	var target := source.get_material(Vector3i.ZERO)
	var matches := {}
	VoxelRegionSearch.find(matches, source, Vector3i.ZERO, target, true, VoxelFrame.material(Color.GREEN))
	expect(source.storage_data() == before, "the search leaves the snapshot bytes unchanged")
	expect(source.count() == cells.size(), "the search adds no voxel")
	for location in source.chunks:
		expect(source.chunks[location] == snapshot[location], "the search keeps the shared chunk objects")


func _start_fill_workflow() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	frame.set_cells(_block_cells(Vector3i.ZERO, Vector3i(31, 15, 15)))
	State.document._bounds_dirty = true
	State.selection.clear()
	State.undo_redo.clear_history()
	select_toolbar_item("paint", "Bucket Fill")
	fill_tool = plugin("PaintPlugin")._fill_tool
	State.current_material = VoxelFrame.material(Color.GREEN)
	fill_tool._settings.connected = true
	fill_tool._release_pending = true
	_fill_samples.clear()
	_workflow_started_us = Time.get_ticks_usec()
	fill_tool._queue_seed(Vector3i.ZERO)


func _settle_fill_workflow() -> void:
	while not fill_tool.is_settled() or not fill_tool._search_jobs.is_empty() or State.edit_busy():
		await get_tree().process_frame
	await _settle_renderers()
	_fill_samples.append(Time.get_ticks_usec() - _workflow_started_us)


func _start_wand_workflow() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	frame.set_cells(_block_cells(Vector3i.ZERO, Vector3i(31, 15, 15)))
	State.document._bounds_dirty = true
	State.selection.clear()
	State.undo_redo.clear_history()
	activate_tool("selection")
	select_toolbar_item("selection", "Wand")
	wand_tool = plugin("SelectionPlugin")._wand
	wand_tool._settings.connected = true
	wand_tool._settings.mode = wand_tool._settings.SelectMode.REPLACE
	_wand_samples.clear()
	_workflow_started_us = Time.get_ticks_usec()
	wand_tool._commit(Vector3i.ZERO)


func _settle_wand_workflow() -> void:
	while wand_tool._job != null or State.edit_busy():
		await get_tree().process_frame
	await _settle_renderers()
	_wand_samples.append(Time.get_ticks_usec() - _workflow_started_us)


func _expect_modes_and_symmetry() -> void:
	var built := VoxelFrame.new()
	built.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	built.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.RED))
	built.set_cell(Vector3i(0, 4, 0), VoxelFrame.material(Color.BLUE))
	var job: Variant = WAND_TOOL.WandJob.new()
	job.source_frame = built
	job.seed_cell = Vector3i.ZERO
	job.target_material = VoxelFrame.material(Color.RED)
	job.connected = false
	job.previous_selection = {Vector3i(0, 4, 0): true}
	job.mode = 0
	job.run()
	expect(job.result.size() == 2, "replace mode selects only the matching red voxels")
	job.mode = 1
	job.run()
	expect(job.result.size() == 3 and job.result.has(Vector3i(0, 4, 0)), "add mode keeps the prior selection")
	job.mode = 2
	job.run()
	expect(job.result.size() == 1 and job.result.has(Vector3i(0, 4, 0)), "subtract mode removes only the matching voxels")
	var context := VoxelFrame.EditContext.new()
	context.axes = 1
	context.origin_twice = Vector3i(-1, 0, 0)
	var symmetric: Variant = WAND_TOOL.WandJob.new()
	symmetric.source_frame = built
	symmetric.seed_cell = Vector3i.ZERO
	symmetric.target_material = VoxelFrame.material(Color.RED)
	symmetric.connected = false
	symmetric.previous_selection = {}
	symmetric.mode = 0
	symmetric.edit_context = context
	symmetric.run()
	expect(symmetric.result.size() == 4, "the mirror plane adds the reflected matching voxels")
	expect(symmetric.result.has(Vector3i(-1, 0, 0)) and symmetric.result.has(Vector3i(-5, 0, 0)), "the reflected voxels are selected")


func _block_cells(min_corner: Vector3i, max_corner: Vector3i) -> Dictionary:
	var cells := {}
	var material := VoxelFrame.material(Color.RED)
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				cells[Vector3i(x, y, z)] = material
	return cells


func _scattered_cells(side: int, step: int) -> Dictionary:
	var cells := {}
	var material := VoxelFrame.material(Color.RED)
	for z in range(0, side, step):
		for y in range(0, side, step):
			for x in range(0, side, step):
				cells[Vector3i(x, y, z)] = material
	return cells


func _three_chunks() -> Dictionary:
	var cells := {}
	for index in 3:
		for cell_position: Vector3i in _block_cells(Vector3i(index * CHUNK, 0, 0), Vector3i(index * CHUNK + CHUNK - 1, 15, 15)):
			cells[cell_position] = VoxelFrame.material(Color.RED)
	return cells


func _frame_of(cells: Dictionary) -> VoxelFrame:
	var built := VoxelFrame.new()
	built.set_cells(cells)
	return built


func _renderers() -> Array[VoxelRenderer]:
	var found: Array[VoxelRenderer] = []
	for connection in State.chunks_changed.get_connections():
		var callable: Callable = connection["callable"]
		var object: Object = callable.get_object()
		if object is VoxelRenderer and not found.has(object):
			found.append(object)
	return found


func _settle_renderers() -> void:
	var renderers := _renderers()
	var settled := false
	while not settled:
		settled = true
		for renderer in renderers:
			if not renderer.is_settled():
				settled = false
				break
		if not settled:
			await get_tree().process_frame


func _time_min(work: Callable, count: int) -> int:
	var best := -1
	for index in count:
		var started := Time.get_ticks_usec()
		work.call()
		var elapsed := Time.get_ticks_usec() - started
		best = elapsed if best < 0 else mini(best, elapsed)
	return best

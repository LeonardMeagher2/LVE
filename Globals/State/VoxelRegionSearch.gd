class_name VoxelRegionSearch
extends RefCounted


const CHUNK_SIZE := VoxelFrame.CHUNK_SIZE
const CHUNK_CELLS := CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE
const MATERIAL_STRIDE := VoxelFrame.MATERIAL_STRIDE
const DIRECTIONS := VoxelFrame.DIRECTIONS
const STREAM_BATCH := 512


class BatchQueue extends RefCounted:
	const LIMIT := 4

	var _batches: Array = []
	var _mutex := Mutex.new()
	var _free := Semaphore.new()
	var _cancelled := false

	func push(batch: Dictionary) -> bool:
		while true:
			_mutex.lock()
			if _cancelled:
				_mutex.unlock()
				return false
			if _batches.size() < LIMIT:
				_batches.append(batch)
				_mutex.unlock()
				return true
			_mutex.unlock()
			_free.wait()
		return false

	func take() -> Dictionary:
		_mutex.lock()
		var batch := {}
		if not _batches.is_empty():
			batch = _batches.pop_front()
		_mutex.unlock()
		if not batch.is_empty():
			_free.post()
		return batch

	func cancel() -> void:
		_mutex.lock()
		_cancelled = true
		_mutex.unlock()
		_free.post()

	func is_cancelled() -> bool:
		_mutex.lock()
		var value := _cancelled
		_mutex.unlock()
		return value

	func is_empty() -> bool:
		_mutex.lock()
		var value := _batches.is_empty()
		_mutex.unlock()
		return value

	func depth() -> int:
		_mutex.lock()
		var value := _batches.size()
		_mutex.unlock()
		return value


class BatchCursor extends RefCounted:
	var queue: BatchQueue
	var keys: Array = []
	var cursor := 0
	var _applying := false

	func _init(batch_queue: BatchQueue = null) -> void:
		queue = batch_queue

	func is_done() -> bool:
		return cursor >= keys.size() and queue.is_empty()

	func next_end(limit: int) -> int:
		if cursor >= keys.size():
			var batch := queue.take()
			if batch.is_empty():
				return -1
			keys = batch.keys()
			cursor = 0
		return mini(cursor + limit, keys.size())

	func apply_slice(limit: int, apply: Callable) -> bool:
		if queue == null or _applying:
			return false
		var end := next_end(limit)
		if end <= cursor:
			return false
		var start := cursor
		_applying = true
		var accepted: bool = apply.call(keys, start, end)
		_applying = false
		if not accepted:
			return false
		cursor = end
		return true


static func _in_slice(cell: Vector3i, slice_axis: int, slice_index: int, slice_count: int) -> bool:
	if slice_axis < 0:
		return true
	var layer := cell[slice_axis]
	return layer >= slice_index and layer < slice_index + slice_count


static func find(result: Dictionary, frame: VoxelFrame, seed_cell: Vector3i, target_material: PackedFloat32Array, connected: bool, value: Variant = true, selection_mask: Dictionary = {}, job: VoxelFrame.EditJob = null, stream: Callable = Callable(), slice_axis := -1, slice_index := 0, slice_count := 1) -> bool:
	if frame == null:
		return true
	if job and not job.checkpoint(0):
		return false
	if connected and slice_axis >= 0 and not _in_slice(seed_cell, slice_axis, slice_index, slice_count):
		return true
	var native_result: Variant = _native_find(result, frame, seed_cell, target_material, connected, value, selection_mask, job, stream, slice_axis, slice_index, slice_count)
	if native_result == null:
		push_error("The native region search returned no result")
		return false
	return bool(native_result)


static func _native_find(result: Dictionary, frame: VoxelFrame, seed_cell: Vector3i, target_material: PackedFloat32Array, connected: bool, value: Variant, selection_mask: Dictionary, job: VoxelFrame.EditJob, stream: Callable, slice_axis: int, slice_index: int, slice_count: int) -> Variant:
	if not LVENativeKernels.available():
		return null
	var locations := PackedInt32Array()
	var grids: Array = []
	var sparse_slots: Array = []
	var sparse_values: Array = []
	var materials: Array = []
	for chunk: VoxelFrame.Chunk in frame.chunks.values():
		locations.append(chunk.location.x)
		locations.append(chunk.location.y)
		locations.append(chunk.location.z)
		grids.append(chunk.grid)
		sparse_slots.append(chunk._sparse_slots)
		sparse_values.append(chunk._sparse_values)
		materials.append(chunk.materials)
	var mask_cells := PackedInt32Array()
	if not selection_mask.is_empty():
		for cell_position: Vector3i in selection_mask:
			mask_cells.append(cell_position.x)
			mask_cells.append(cell_position.y)
			mask_cells.append(cell_position.z)
	var cancel := Callable(job, "checkpoint") if job != null else Callable()
	var native_result: Array = LVENativeKernels.search_region(locations, grids, sparse_slots, sparse_values, materials, seed_cell, target_material, connected, slice_axis, slice_index, slice_count, mask_cells, cancel)
	if native_result.size() != 2:
		return null
	var packed: Variant = native_result[1]
	if not packed is PackedInt32Array:
		return null
	var cells: PackedInt32Array = packed
	var streaming := stream.is_valid()
	var batch: Array[Vector3i] = []
	var index := 0
	while index + 2 < cells.size():
		var cell_position := Vector3i(cells[index], cells[index + 1], cells[index + 2])
		index += 3
		result[cell_position] = value
		if streaming:
			batch.append(cell_position)
			if batch.size() >= STREAM_BATCH:
				stream.call(batch)
				batch = []
				if job != null and not job.checkpoint(index / 3):
					return false
	if streaming and not batch.is_empty():
		stream.call(batch)
	return int(native_result[0]) != 0



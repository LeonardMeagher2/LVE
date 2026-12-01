class_name VoxelChangeSet
extends RefCounted


const CHUNK_SIZE := VoxelFrame.CHUNK_SIZE
const CHUNK_SHIFT := VoxelFrame.CHUNK_SHIFT
const CHUNK_CELLS := CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE
const MATERIAL_STRIDE := VoxelFrame.MATERIAL_STRIDE

var materials := PackedFloat32Array()
var locations := PackedInt32Array()
var slots: Array[PackedInt32Array] = []
var ids: Array[PackedInt32Array] = []
var cell_count := 0

var _chunk_index := {}
var _material_index := {}


func _init() -> void:
	materials.append_array(VoxelFrame.material(Color.TRANSPARENT))
	_material_index[materials.slice(0, MATERIAL_STRIDE)] = 0


func is_empty() -> bool:
	return cell_count == 0


func chunk_count() -> int:
	return slots.size()


func material(id: int) -> PackedFloat32Array:
	return materials.slice(id * MATERIAL_STRIDE, (id + 1) * MATERIAL_STRIDE)


func material_id(cell_material: PackedFloat32Array) -> int:
	return _material_id(cell_material)


static func pack_cells(cells: Array) -> PackedInt32Array:
	var packed := PackedInt32Array()
	packed.resize(cells.size() * 3)
	for index in cells.size():
		var cell: Vector3i = cells[index]
		packed[index * 3] = cell.x
		packed[index * 3 + 1] = cell.y
		packed[index * 3 + 2] = cell.z
	return packed


func add(cell_position: Vector3i, cell_material: PackedFloat32Array) -> void:
	_append(cell_position, _material_id(cell_material))


func add_cells(cells: Dictionary) -> void:
	for cell: Vector3i in cells:
		add(cell, cells[cell])


func add_offsets(offsets: PackedInt32Array, centers: PackedInt32Array, material: PackedFloat32Array, existing_frame: VoxelFrame = null, checkpoint := Callable()) -> bool:
	if offsets.size() % 3 != 0 or centers.size() % 3 != 0:
		return false
	return _add_offsets(offsets, centers, PackedInt32Array(), _material_id(material), existing_frame, checkpoint)


func add_offset_ids(offsets: PackedInt32Array, centers: PackedInt32Array, offset_ids: PackedInt32Array, existing_frame: VoxelFrame = null, checkpoint := Callable()) -> bool:
	if offsets.size() % 3 != 0 or centers.size() % 3 != 0:
		return false
	if offset_ids.size() != offsets.size() / 3:
		return false
	return _add_offsets(offsets, centers, offset_ids, -1, existing_frame, checkpoint)


static func from_dictionary(cells: Dictionary) -> VoxelChangeSet:
	var change_set := VoxelChangeSet.new()
	change_set.add_cells(cells)
	return change_set


func to_dictionary() -> Dictionary:
	var cells := {}
	for index in slots.size():
		var location := Vector3i(locations[index * 3], locations[index * 3 + 1], locations[index * 3 + 2])
		var origin := location * CHUNK_SIZE
		var chunk_slots: PackedInt32Array = slots[index]
		var chunk_ids: PackedInt32Array = ids[index]
		for entry in chunk_slots.size():
			var slot := chunk_slots[entry]
			var local := Vector3i(slot % CHUNK_SIZE, (slot / CHUNK_SIZE) % CHUNK_SIZE, slot / (CHUNK_SIZE * CHUNK_SIZE))
			cells[origin + local] = material(chunk_ids[entry])
	return cells


func filtered(context: VoxelFrame.EditContext) -> VoxelChangeSet:
	if context.slice_axis < 0 and context.selection.is_empty() and context.bounded_axes == 0:
		return self
	var kept := VoxelChangeSet.new()
	for index in slots.size():
		var location := Vector3i(locations[index * 3], locations[index * 3 + 1], locations[index * 3 + 2])
		var origin := location * CHUNK_SIZE
		var chunk_slots: PackedInt32Array = slots[index]
		var chunk_ids: PackedInt32Array = ids[index]
		for entry in chunk_slots.size():
			var slot := chunk_slots[entry]
			var local := Vector3i(slot % CHUNK_SIZE, (slot / CHUNK_SIZE) % CHUNK_SIZE, slot / (CHUNK_SIZE * CHUNK_SIZE))
			var cell_position := origin + local
			if context.allows(cell_position):
				kept.add(cell_position, material(chunk_ids[entry]))
	return kept


func _add_offsets(offsets: PackedInt32Array, centers: PackedInt32Array, offset_ids: PackedInt32Array, uniform_id: int, existing_frame: VoxelFrame, checkpoint: Callable) -> bool:
	var offset_count := offsets.size() / 3
	if offset_count == 0 or centers.size() == 0:
		return true
	var occupancy: Array = [PackedInt32Array(), [], [], []]
	if existing_frame != null:
		occupancy = _occupancy_arrays(existing_frame)
	var result := LVENativeKernels.expand_offsets(
		offsets, centers, offset_ids, uniform_id, materials, existing_frame != null,
		occupancy[0], occupancy[1], occupancy[2], occupancy[3], checkpoint)
	if result.is_empty():
		return _add_offsets_fallback(offsets, centers, offset_ids, uniform_id, existing_frame, checkpoint)
	if not bool(result[0]):
		return false
	_merge_offsets(result[1], result[2], result[3], int(result[4]))
	return true


func _merge_offsets(result_locations: PackedInt32Array, result_slots: Array, result_ids: Array, count: int) -> void:
	for index in result_slots.size():
		var location := Vector3i(result_locations[index * 3], result_locations[index * 3 + 1], result_locations[index * 3 + 2])
		var existing: int = _chunk_index.get(location, -1)
		var chunk_slots: PackedInt32Array = result_slots[index]
		var chunk_ids: PackedInt32Array = result_ids[index]
		if existing < 0:
			existing = slots.size()
			_chunk_index[location] = existing
			locations.append(location.x)
			locations.append(location.y)
			locations.append(location.z)
			slots.append(chunk_slots)
			ids.append(chunk_ids)
		else:
			slots[existing].append_array(chunk_slots)
			ids[existing].append_array(chunk_ids)
	cell_count += count


func _add_offsets_fallback(offsets: PackedInt32Array, centers: PackedInt32Array, offset_ids: PackedInt32Array, uniform_id: int, existing_frame: VoxelFrame, checkpoint: Callable) -> bool:
	var offset_count := offsets.size() / 3
	var center_count := centers.size() / 3
	var completed := 0
	var until_checkpoint := 4096
	for center_index in center_count:
		var center := Vector3i(centers[center_index * 3], centers[center_index * 3 + 1], centers[center_index * 3 + 2])
		for offset_index in offset_count:
			var cell_position := center + Vector3i(offsets[offset_index * 3], offsets[offset_index * 3 + 1], offsets[offset_index * 3 + 2])
			if existing_frame == null or existing_frame.has(cell_position):
				var material_id_value := uniform_id if offset_ids.is_empty() else offset_ids[offset_index]
				_append(cell_position, material_id_value)
			completed += 1
			until_checkpoint -= 1
			if until_checkpoint == 0:
				until_checkpoint = 4096
				if checkpoint.is_valid() and not checkpoint.call(completed):
					return false
	return true


func _occupancy_arrays(frame: VoxelFrame) -> Array:
	var chunk_locations := PackedInt32Array()
	var grids: Array = []
	var sparse_slots: Array = []
	var sparse_values: Array = []
	for location: Vector3i in frame.chunks:
		var chunk: VoxelFrame.Chunk = frame.chunks[location]
		chunk_locations.append(location.x)
		chunk_locations.append(location.y)
		chunk_locations.append(location.z)
		grids.append(chunk.grid)
		sparse_slots.append(chunk._sparse_slots)
		sparse_values.append(chunk._sparse_values)
	return [chunk_locations, grids, sparse_slots, sparse_values]


func _append(cell_position: Vector3i, material_id_value: int) -> void:
	var chunk := Vector3i(cell_position.x >> CHUNK_SHIFT, cell_position.y >> CHUNK_SHIFT, cell_position.z >> CHUNK_SHIFT)
	var index: int = _chunk_index.get(chunk, -1)
	if index < 0:
		index = slots.size()
		_chunk_index[chunk] = index
		locations.append(chunk.x)
		locations.append(chunk.y)
		locations.append(chunk.z)
		var chunk_slots := PackedInt32Array()
		var chunk_ids := PackedInt32Array()
		slots.append(chunk_slots)
		ids.append(chunk_ids)
	var local_x := cell_position.x - (chunk.x << CHUNK_SHIFT)
	var local_y := cell_position.y - (chunk.y << CHUNK_SHIFT)
	var local_z := cell_position.z - (chunk.z << CHUNK_SHIFT)
	slots[index].append(local_x + (local_y << CHUNK_SHIFT) + (local_z << (CHUNK_SHIFT * 2)))
	ids[index].append(material_id_value)
	cell_count += 1


func _material_id(cell_material: PackedFloat32Array) -> int:
	var existing: int = _material_index.get(cell_material, -1)
	if existing >= 0:
		return existing
	var material_id_value: int = materials.size() / MATERIAL_STRIDE
	var key := cell_material.duplicate()
	_material_index[key] = material_id_value
	materials.append_array(key)
	return material_id_value

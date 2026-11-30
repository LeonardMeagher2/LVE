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


func add(cell_position: Vector3i, cell_material: PackedFloat32Array) -> void:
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
	ids[index].append(_material_id(cell_material))
	cell_count += 1


func add_cells(cells: Dictionary) -> void:
	for cell: Vector3i in cells:
		add(cell, cells[cell])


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


func _material_id(cell_material: PackedFloat32Array) -> int:
	var existing: int = _material_index.get(cell_material, -1)
	if existing >= 0:
		return existing
	var material_id: int = materials.size() / MATERIAL_STRIDE
	var key := cell_material.duplicate()
	_material_index[key] = material_id
	materials.append_array(key)
	return material_id

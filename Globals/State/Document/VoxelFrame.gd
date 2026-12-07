class_name VoxelFrame
extends Resource


@export_range(1, 1000, 1) var delay_ms := 100


@export_storage var voxel_data: PackedByteArray:
	get:
		return _encode()
	set(value):
		if not value.is_empty():
			_decode(value)


const CHUNK_SIZE := 16


const CHUNK_SHIFT := 4

const STORAGE_VERSION := 4

const STORAGE_RECORD_SIZE := 4

const VERSION_3_RECORD_SIZE := 3

const VERSION_2_RECORD_SIZE := 5

const VERSION_1_RECORD_SIZE := 3

const FACE_SLOTS := 6


const MATERIAL_STRIDE := 9

const MATERIAL_COLOR := 0

const MATERIAL_EMISSION := 4

const MATERIAL_METALLIC := 7

const MATERIAL_ROUGHNESS := 8

const DEFAULT_EMISSION := Color.BLACK

const DEFAULT_METALLIC := 0.0

const DEFAULT_ROUGHNESS := 1.0

const DIRECTIONS := [Vector3i.RIGHT, Vector3i.LEFT, Vector3i.UP, Vector3i.DOWN, Vector3i.BACK, Vector3i.FORWARD]


static func face_index(direction: Vector3i) -> int:
	var axis := direction.abs().max_axis_index()
	if direction[axis] == 0:
		return -1
	return axis * 2 + (1 if direction[axis] > 0 else 0)


static func mirror_face(face: int, axes: int) -> int:
	if face < 0 or (axes & (1 << (face >> 1))) == 0:
		return face
	return face ^ 1


static var _occupancy_lock := Mutex.new()


static var _profile_capture_calls := 0
static var _profile_capture_us := 0
static var _profile_restore_calls := 0
static var _profile_restore_us := 0
static var _profile_copy_frame_calls := 0
static var _profile_job_frame_calls := 0
static var _profile_publish_calls := 0
static var _profile_publish_us := 0
static var _profile_set_cells_calls := 0
static var _profile_set_cells_us := 0
static var _profile_cell_writes := 0
static var _profile_bounds_rescan_calls := 0
static var _profile_bounds_rescan_us := 0


static func material(color: Color, emission: Color = DEFAULT_EMISSION, metallic: float = DEFAULT_METALLIC, roughness: float = DEFAULT_ROUGHNESS) -> PackedFloat32Array:
	return PackedFloat32Array([color.r, color.g, color.b, color.a, emission.r, emission.g, emission.b, metallic, roughness])


static func is_empty(cell_material: PackedFloat32Array) -> bool:
	return material_color(cell_material) == Color.TRANSPARENT


static func material_color(cell_material: PackedFloat32Array) -> Color:
	return Color(cell_material[MATERIAL_COLOR], cell_material[MATERIAL_COLOR + 1], cell_material[MATERIAL_COLOR + 2], cell_material[MATERIAL_COLOR + 3])


class EditContext extends RefCounted:


	const SurfaceMaskRule := preload("res://Globals/State/Tools/SurfaceMask.gd")


	var axes := 0

	var origin_twice := Vector3i.ZERO


	var selection := {}

	var slice_axis := -1

	var slice_index := 0


	var slice_count := 1


	var bounded_axes := 0

	var bounds_min := Vector3i.ZERO

	var bounds_max := Vector3i.ZERO


	func allows(cell: Vector3i) -> bool:
		if slice_axis >= 0 and (cell[slice_axis] < slice_index or cell[slice_axis] >= slice_index + slice_count):
			return false
		if bounded_axes != 0:
			for axis in 3:
				if bounded_axes & (1 << axis) and (cell[axis] < bounds_min[axis] or cell[axis] >= bounds_max[axis]):
					return false
		return selection.is_empty() or selection.has(cell)


	func duplicate() -> EditContext:
		var copy := EditContext.new()
		copy.axes = axes
		copy.origin_twice = origin_twice
		copy.selection = selection
		copy.slice_axis = slice_axis
		copy.slice_index = slice_index
		copy.slice_count = slice_count
		copy.bounded_axes = bounded_axes
		copy.bounds_min = bounds_min
		copy.bounds_max = bounds_max
		return copy


	func is_identity() -> bool:
		return slice_axis < 0 and selection.is_empty() and bounded_axes == 0


	func filter(cells: Dictionary) -> Dictionary:
		if is_identity():
			return cells
		var kept := {}
		for cell: Vector3i in cells:
			if allows(cell):
				kept[cell] = cells[cell]
		return kept


	func expand(changes: Dictionary, frame: VoxelFrame, existing_only: bool, matching_material: Variant, job: EditJob = null, surface_only := false) -> Dictionary:
		if axes == 0 and selection.is_empty() and slice_axis < 0 and bounded_axes == 0 and not existing_only and matching_material == null and not surface_only:
			return changes
		var expanded := {}
		var masks: Array[int] = []
		for mask in 8:
			if (mask & ~axes) == 0:
				masks.append(mask)
		var completed := 0
		for cell: Vector3i in changes:

			if surface_only and not SurfaceMaskRule.is_exposed(frame, cell):
				continue
			for mask in masks:
				var destination := reflect(cell, mask)
				if _allows(destination, frame, existing_only, matching_material, surface_only):
					expanded[destination] = changes[cell]
				completed += 1
				if job and completed % 4096 == 0 and not job.checkpoint(completed):
					return {}
		if axes == 0:
			return expanded

		for cell: Vector3i in changes:
			if _allows(cell, frame, existing_only, matching_material, surface_only):
				expanded[cell] = changes[cell]
			completed += 1
			if job and completed % 4096 == 0 and not job.checkpoint(completed):
				return {}
		return expanded


	func expand_faces(cells: Dictionary, face: int, frame: VoxelFrame, job: EditJob = null) -> Array:
		var targets: Array = []
		var masks: Array[int] = []
		for mask in 8:
			if (mask & ~axes) == 0:
				masks.append(mask)
		var completed := 0
		for cell: Vector3i in cells:
			for mask in masks:
				var destination := reflect(cell, mask)
				if allows(destination) and frame.has(destination):
					targets.append([destination, VoxelFrame.mirror_face(face, mask)])
				completed += 1
				if job != null and completed % 4096 == 0 and not job.checkpoint(completed):
					return []
		return targets


	func reflect(cell: Vector3i, mask: int) -> Vector3i:
		var destination := cell
		for axis in 3:
			if mask & (1 << axis):
				destination[axis] = origin_twice[axis] - cell[axis]
		return destination


	func _allows(cell: Vector3i, frame: VoxelFrame, existing_only: bool, matching_material: Variant, surface_only := false) -> bool:
		return allows(cell) and (not existing_only or frame.has(cell)) and (matching_material == null or frame.matches(cell, matching_material)) and (not surface_only or SurfaceMaskRule.is_exposed(frame, cell))


class EditJob extends RefCounted:

	var worker_task_id := -1

	var edit_context: EditContext

	var applied_changes: VoxelChangeSet = null

	var _applied_cells := {}

	var applied_cells: Dictionary:
		get:
			if _applied_cells.is_empty() and applied_changes != null:
				_applied_cells = applied_changes.to_dictionary()
			return _applied_cells
		set(value):
			_applied_cells = value
			applied_changes = null


	var applied_uniform: Variant = null
	var _label := "Preparing edit"
	var _completed := 0
	var _total := -1
	var _cancel_requested := false
	var _progress_lock := Mutex.new()


	func clear_applied_cells() -> void:
		_applied_cells = {}


	func stage(label: String, total: int) -> void:
		_progress_lock.lock()
		_label = label
		_completed = 0
		_total = total
		_progress_lock.unlock()


	func checkpoint(completed: int) -> bool:
		_progress_lock.lock()
		_completed = completed
		var keep_running := not _cancel_requested
		_progress_lock.unlock()
		return keep_running


	func progress() -> Array:
		_progress_lock.lock()
		var result := [_label, _completed, _total]
		_progress_lock.unlock()
		return result


	func cancel() -> void:
		_progress_lock.lock()
		_cancel_requested = true
		_progress_lock.unlock()


	func wait_for_worker() -> void:
		if worker_task_id < 0:
			return
		WorkerThreadPool.wait_for_task_completion(worker_task_id)
		worker_task_id = -1


	func apply_cells(frame: VoxelFrame, changes: Dictionary, existing_only := false, matching_material: Variant = null, surface_only := false) -> Array[Vector3i]:
		applied_cells = edit_context.expand(changes, frame, existing_only, matching_material, self, surface_only) if edit_context else changes
		if not checkpoint(0):
			return []
		return frame.set_cells(applied_cells, self, applied_uniform)


	func apply_change_set(frame: VoxelFrame, changes: VoxelChangeSet, existing_only := false, matching_material: Variant = null, surface_only := false) -> Array[Vector3i]:
		if (edit_context == null or (edit_context.axes == 0 and edit_context.is_identity())) and not existing_only and matching_material == null and not surface_only:
			applied_changes = changes
			clear_applied_cells()
			if not checkpoint(0):
				return []
			return frame.set_change_set(changes, self, applied_uniform)
		applied_cells = edit_context.expand(changes.to_dictionary(), frame, existing_only, matching_material, self, surface_only) if edit_context else changes.to_dictionary()
		if not checkpoint(0):
			return []
		return frame.set_change_set(VoxelChangeSet.from_dictionary(applied_cells), self, applied_uniform)


	func estimate_work(original_work: int) -> int:
		var work := original_work
		if edit_context:
			for axis in 3:
				if edit_context.axes & (1 << axis):
					work *= 2
		return work


class OccupancyRows extends RefCounted:

	var masks := PackedInt32Array()

	var counts := PackedByteArray()

	var revision := 0

	var grid_reads := 0

	var build_slots := 0


class Chunk extends RefCounted:


	var location := Vector3i.ZERO

	var grid := PackedInt32Array()

	var materials := PackedFloat32Array()

	var occupied_count := 0

	var voxel_revision := 0

	var _content_key := PackedInt64Array()

	var _content_key_revision := -1

	var occupied_bounds := AABB()

	var bounds_dirty := false


	var shared_materials := false

	var face_materials: Dictionary = {}

	var serialized_record: Array = []

	var positions_by_color: Dictionary = {}


	var occupancy_revision := 0


	var _occupancy_rows: OccupancyRows = null


	const SPARSE_CELL_LIMIT := 512

	var _sparse_slots := PackedInt32Array()

	var _sparse_values := PackedInt32Array()

	const LOWEST_COLUMN := [0, 0, 1, 0, 2, 0, 1, 0, 3, 0, 1, 0, 2, 0, 1, 0]

	func _init() -> void:
		grid.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)


	func is_sparse() -> bool:
		return grid.is_empty()


	static func first_column(mask: int) -> int:
		if mask & 15:
			return LOWEST_COLUMN[mask & 15]
		if mask & 240:
			return 4 + LOWEST_COLUMN[(mask >> 4) & 15]
		if mask & 3840:
			return 8 + LOWEST_COLUMN[(mask >> 8) & 15]
		return 12 + LOWEST_COLUMN[(mask >> 12) & 15]


	func _sparse_index(slot: int) -> int:
		var low := 0
		var high := _sparse_slots.size() - 1
		while low <= high:
			var middle := (low + high) >> 1
			var value := _sparse_slots[middle]
			if value == slot:
				return middle
			if value < slot:
				low = middle + 1
			else:
				high = middle - 1
		return -1


	func cell_id_at_slot(slot: int) -> int:
		if not grid.is_empty():
			return grid[slot]
		var index := _sparse_index(slot)
		return _sparse_values[index] if index >= 0 else 0


	func ensure_dense() -> void:
		if not grid.is_empty():
			return
		grid.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)
		for index in _sparse_slots.size():
			grid[_sparse_slots[index]] = _sparse_values[index]
		_sparse_slots = PackedInt32Array()
		_sparse_values = PackedInt32Array()


	func compress_if_sparse() -> void:
		if grid.is_empty() or occupied_count > SPARSE_CELL_LIMIT:
			return
		_sparse_slots = PackedInt32Array()
		_sparse_values = PackedInt32Array()
		for slot in grid.size():
			var id := grid[slot]
			if id > 0:
				_sparse_slots.append(slot)
				_sparse_values.append(id)
		grid = PackedInt32Array()


	func occupancy_rows() -> OccupancyRows:
		for _attempt in 2:
			VoxelFrame._occupancy_lock.lock()
			var cached := _occupancy_rows
			if cached != null and cached.revision == occupancy_revision:
				VoxelFrame._occupancy_lock.unlock()
				return cached
			var revision := occupancy_revision
			VoxelFrame._occupancy_lock.unlock()
			var built := _build_occupancy_rows(revision)
			VoxelFrame._occupancy_lock.lock()
			if built.revision == occupancy_revision:
				_occupancy_rows = built
				VoxelFrame._occupancy_lock.unlock()
				return built
			VoxelFrame._occupancy_lock.unlock()
		return _build_occupancy_rows(occupancy_revision)


	func occupancy_index_current() -> bool:
		VoxelFrame._occupancy_lock.lock()
		var current := _occupancy_rows != null and _occupancy_rows.revision == occupancy_revision
		VoxelFrame._occupancy_lock.unlock()
		return current


	func _build_occupancy_rows(revision: int) -> OccupancyRows:
		var built := OccupancyRows.new()
		built.masks.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)
		built.counts.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)
		if grid.is_empty():
			for index in _sparse_slots.size():
				var slot := _sparse_slots[index]
				var row := slot >> VoxelFrame.CHUNK_SHIFT
				built.masks[row] |= 1 << (slot & (VoxelFrame.CHUNK_SIZE - 1))
				built.counts[row] += 1
				built.build_slots += 1
			built.revision = revision
			return built
		for row in VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE:
			var base := row * VoxelFrame.CHUNK_SIZE
			var mask := 0
			var count := 0
			for x in VoxelFrame.CHUNK_SIZE:
				built.grid_reads += 1
				if grid[base + x] > 0:
					mask |= 1 << x
					count += 1
			built.masks[row] = mask
			built.counts[row] = count
			built.build_slots += 1
		built.revision = revision
		return built


	static func cell_slot(local_cell: Vector3i) -> int:
		return local_cell.x + VoxelFrame.CHUNK_SIZE * (local_cell.y + VoxelFrame.CHUNK_SIZE * local_cell.z)


	func origin() -> Vector3i:
		return location * VoxelFrame.CHUNK_SIZE


	func copy() -> Chunk:
		var chunk_copy := Chunk.new()
		chunk_copy.location = location
		if grid.is_empty():
			chunk_copy.grid = PackedInt32Array()
			chunk_copy._sparse_slots = _sparse_slots.duplicate()
			chunk_copy._sparse_values = _sparse_values.duplicate()
		else:
			chunk_copy.grid = grid.duplicate()
		chunk_copy.materials = materials.duplicate()
		chunk_copy.occupied_count = occupied_count
		chunk_copy.voxel_revision = voxel_revision
		chunk_copy.occupied_bounds = occupied_bounds
		chunk_copy.bounds_dirty = bounds_dirty
		chunk_copy.shared_materials = shared_materials
		chunk_copy.face_materials = face_materials.duplicate()


		VoxelFrame._occupancy_lock.lock()
		chunk_copy.occupancy_revision = occupancy_revision
		chunk_copy._occupancy_rows = _occupancy_rows
		VoxelFrame._occupancy_lock.unlock()
		return chunk_copy


	func material_id(cell_position: Vector3i) -> int:
		var local_cell := cell_position - origin()
		if local_cell.x < 0 or local_cell.y < 0 or local_cell.z < 0 or local_cell.x >= VoxelFrame.CHUNK_SIZE or local_cell.y >= VoxelFrame.CHUNK_SIZE or local_cell.z >= VoxelFrame.CHUNK_SIZE:
			return 0
		return cell_id_at_slot(cell_slot(local_cell))


	func face_key(cell_position: Vector3i, face: int) -> int:
		return cell_slot(cell_position - origin()) * VoxelFrame.FACE_SLOTS + face


	func face_material_id(cell_position: Vector3i, face: int) -> int:
		var id: int = face_materials.get(face_key(cell_position, face), 0)
		return id if id > 0 else material_id(cell_position)


	func face_material(cell_position: Vector3i, face: int) -> PackedFloat32Array:
		var id: int = face_materials.get(face_key(cell_position, face), 0)
		if id > 0:
			return materials.slice((id - 1) * MATERIAL_STRIDE, id * MATERIAL_STRIDE)
		return get_material(cell_position)


	func face_snapshot() -> PackedInt32Array:
		if face_materials.is_empty():
			return PackedInt32Array()
		var snapshot := PackedInt32Array()
		snapshot.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.FACE_SLOTS)
		for key: int in face_materials:
			snapshot[key] = face_materials[key]
		return snapshot


	func set_face_material(cell_position: Vector3i, face: int, cell_material: PackedFloat32Array) -> void:
		var base_id := material_id(cell_position)
		if base_id == 0:
			return
		var key := face_key(cell_position, face)
		if VoxelFrame.is_empty(cell_material):
			if face_materials.erase(key):
				_refresh_shared_materials_if_no_faces()
			return
		var override_id := _material_row(cell_material)
		if override_id == base_id:
			if face_materials.erase(key):
				_refresh_shared_materials_if_no_faces()
			return
		face_materials[key] = override_id
		shared_materials = true


	func clear_face_material(cell_position: Vector3i, face: int) -> void:
		if face_materials.erase(face_key(cell_position, face)):
			_refresh_shared_materials_if_no_faces()


	func clear_face_materials(cell_position: Vector3i) -> void:
		var slot := cell_slot(cell_position - origin())
		var removed := false
		for face in VoxelFrame.FACE_SLOTS:
			if face_materials.erase(slot * VoxelFrame.FACE_SLOTS + face):
				removed = true
		if removed:
			_refresh_shared_materials_if_no_faces()


	func _refresh_shared_materials_if_no_faces() -> void:
		if face_materials.is_empty():
			_refresh_shared_materials()


	func compact_materials() -> void:
		if materials.size() > MATERIAL_STRIDE:
			_compact()


	func _material_row(cell_material: PackedFloat32Array) -> int:
		for id in range(1, materials.size() / MATERIAL_STRIDE + 1):
			if _id_matches_material(id, cell_material):
				return id
		materials.append_array(cell_material)
		return materials.size() / MATERIAL_STRIDE


	func _refresh_shared_materials() -> void:
		var usage := {}
		if grid.is_empty():
			for id in _sparse_values:
				if id > 0:
					usage[id] = int(usage.get(id, 0)) + 1
		else:
			for id in grid:
				if id > 0:
					usage[id] = int(usage.get(id, 0)) + 1
		for id: int in face_materials.values():
			if id > 0:
				usage[id] = int(usage.get(id, 0)) + 1
		shared_materials = false
		for id in usage:
			if usage[id] > 1:
				shared_materials = true
				return


	func has(cell_position: Vector3i) -> bool:
		return material_id(cell_position) > 0


	func _id_matches_material(id: int, cell_material: PackedFloat32Array) -> bool:
		if id == 0:
			return false
		var base := (id - 1) * MATERIAL_STRIDE
		for offset in MATERIAL_STRIDE:
			if materials[base + offset] != cell_material[offset]:
				return false
		return true


	func matches(cell_position: Vector3i, cell_material: PackedFloat32Array) -> bool:
		return _id_matches_material(material_id(cell_position), cell_material)


	func id_matches_material(id: int, cell_material: PackedFloat32Array) -> bool:
		return _id_matches_material(id, cell_material)


	func equals(other: Chunk) -> bool:
		if occupied_count != other.occupied_count:
			return false
		if not _faces_equal(other):
			return false
		if grid.is_empty() and other.grid.is_empty():
			if _sparse_slots == other._sparse_slots and _sparse_values == other._sparse_values and materials == other.materials:
				return true
		elif grid == other.grid and materials == other.materials:
			return true
		var cells := VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE
		for slot in cells:
			var id := cell_id_at_slot(slot)
			var other_id := other.cell_id_at_slot(slot)
			if id == 0:
				if other_id != 0:
					return false
				continue
			if other_id == 0:
				return false
			var base := (id - 1) * MATERIAL_STRIDE
			var other_base := (other_id - 1) * MATERIAL_STRIDE
			for offset in MATERIAL_STRIDE:
				if materials[base + offset] != other.materials[other_base + offset]:
					return false
		return true


	func _faces_equal(other: Chunk) -> bool:
		if face_materials.is_empty() and other.face_materials.is_empty():
			return true
		if face_materials.size() != other.face_materials.size():
			return false
		for key: int in face_materials:
			if not other.face_materials.has(key):
				return false
			var slot := key / VoxelFrame.FACE_SLOTS
			var local_cell := Vector3i(slot % VoxelFrame.CHUNK_SIZE, (slot / VoxelFrame.CHUNK_SIZE) % VoxelFrame.CHUNK_SIZE, slot / (VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE))
			var cell_position := local_cell + origin()
			var face := key % VoxelFrame.FACE_SLOTS
			if face_material(cell_position, face) != other.face_material(cell_position, face):
				return false
		return true


	func content_key() -> PackedInt64Array:
		if _content_key_revision == voxel_revision and not _content_key.is_empty():
			return _content_key
		var cells := grid
		if cells.is_empty():
			cells = PackedInt32Array()
			cells.resize(VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)
			for index in _sparse_slots.size():
				cells[_sparse_slots[index]] = _sparse_values[index]
		var face_hash := 0
		if not face_materials.is_empty():
			var faces := PackedInt64Array()
			faces.resize(face_materials.size())
			var index := 0
			for key: int in face_materials:
				faces[index] = key | (int(face_materials[key]) << 32)
				index += 1
			faces.sort()
			face_hash = hash(faces)
		_content_key = PackedInt64Array([hash(cells), hash(materials), face_hash, occupied_count])
		_content_key_revision = voxel_revision
		return _content_key


	func store(cell_position: Vector3i, cell_material: PackedFloat32Array) -> void:
		ensure_dense()
		var local_cell := cell_position - origin()
		var slot := cell_slot(local_cell)
		var id := grid[slot]
		if id > 0:
			var base := (id - 1) * MATERIAL_STRIDE
			var same := true
			for offset in MATERIAL_STRIDE:
				if materials[base + offset] != cell_material[offset]:
					same = false
					break
			if same:
				return


			if shared_materials:
				materials.append_array(cell_material)
				grid[slot] = materials.size() / MATERIAL_STRIDE
				if materials.size() > occupied_count * MATERIAL_STRIDE * 2:
					_compact()
				return
			for offset in MATERIAL_STRIDE:
				materials[base + offset] = cell_material[offset]
			return
		materials.append_array(cell_material)
		grid[slot] = materials.size() / MATERIAL_STRIDE
		occupied_count += 1
		occupancy_revision += 1


	func erase(cell_position: Vector3i) -> void:
		ensure_dense()
		var local_cell := cell_position - origin()
		if local_cell.x < 0 or local_cell.y < 0 or local_cell.z < 0 or local_cell.x >= VoxelFrame.CHUNK_SIZE or local_cell.y >= VoxelFrame.CHUNK_SIZE or local_cell.z >= VoxelFrame.CHUNK_SIZE:
			return
		var slot := cell_slot(local_cell)
		if grid[slot] == 0:
			return
		grid[slot] = 0
		occupied_count -= 1
		occupancy_revision += 1
		for face in VoxelFrame.FACE_SLOTS:
			face_materials.erase(slot * VoxelFrame.FACE_SLOTS + face)
		if materials.size() > occupied_count * MATERIAL_STRIDE * 2:
			_compact()
		else:
			_refresh_shared_materials_if_no_faces()



	static func _extent_face_bits(min_cell: Vector3i, max_cell: Vector3i) -> int:
		if max_cell.x < min_cell.x:
			return 0
		var bits := 0
		for axis in 3:
			if min_cell[axis] == 0:
				bits |= 1 << (axis * 2)
			if max_cell[axis] == VoxelFrame.CHUNK_SIZE - 1:
				bits |= 1 << (axis * 2 + 1)
		return bits


	func _compact() -> void:
		ensure_dense()
		var used_ids: Array = []
		var seen := {}
		for slot in grid.size():
			var id := grid[slot]
			if id > 0 and not seen.has(id):
				seen[id] = true
				used_ids.append(id)
		for key: int in face_materials:
			var face_id: int = face_materials[key]
			if face_id > 0 and not seen.has(face_id):
				seen[face_id] = true
				used_ids.append(face_id)
		used_ids.sort()
		var remap := PackedInt32Array()
		remap.resize(materials.size() / MATERIAL_STRIDE + 1)
		remap.fill(0)
		var compacted := PackedFloat32Array()
		var unique := {}
		var next_id := 1
		for id: int in used_ids:
			var base: int = (id - 1) * MATERIAL_STRIDE
			var key := materials.slice(base, base + MATERIAL_STRIDE)
			var existing: int = unique.get(key, -1)
			if existing < 0:
				existing = next_id
				unique[key] = existing
				compacted.append_array(key)
				next_id += 1
			remap[id] = existing
		var usage := PackedInt32Array()
		usage.resize(next_id)
		for slot in grid.size():
			var remapped := remap[grid[slot]]
			grid[slot] = remapped
			if remapped > 0:
				usage[remapped] += 1
		var compacted_faces := {}
		for key: int in face_materials:
			var old_id: int = face_materials[key]
			if old_id <= 0 or old_id >= remap.size():
				continue
			var remapped_id := remap[old_id]
			var slot := key / VoxelFrame.FACE_SLOTS
			var base := grid[slot]
			if remapped_id <= 0 or remapped_id == base:
				continue
			compacted_faces[key] = remapped_id
			usage[remapped_id] += 1
		var shared := false
		for id in range(1, usage.size()):
			if usage[id] > 1:
				shared = true
				break


		face_materials = compacted_faces
		materials = compacted
		shared_materials = shared


	func get_color(cell_position: Vector3i) -> Color:
		var id := material_id(cell_position)
		if id == 0:
			return Color.TRANSPARENT
		var base := (id - 1) * MATERIAL_STRIDE
		return Color(materials[base], materials[base + 1], materials[base + 2], materials[base + 3])


	func get_emission(cell_position: Vector3i) -> Color:
		var id := material_id(cell_position)
		if id == 0:
			return DEFAULT_EMISSION
		var base := (id - 1) * MATERIAL_STRIDE + MATERIAL_EMISSION
		return Color(materials[base], materials[base + 1], materials[base + 2])


	func get_metallic(cell_position: Vector3i) -> float:
		var id := material_id(cell_position)
		return materials[(id - 1) * MATERIAL_STRIDE + MATERIAL_METALLIC] if id > 0 else DEFAULT_METALLIC


	func get_roughness(cell_position: Vector3i) -> float:
		var id := material_id(cell_position)
		return materials[(id - 1) * MATERIAL_STRIDE + MATERIAL_ROUGHNESS] if id > 0 else DEFAULT_ROUGHNESS


	func get_material(cell_position: Vector3i) -> PackedFloat32Array:
		var id := material_id(cell_position)
		if id == 0:
			return VoxelFrame.material(Color.TRANSPARENT)
		return materials.slice((id - 1) * MATERIAL_STRIDE, id * MATERIAL_STRIDE)


	func world_cells() -> Array[Vector3i]:
		var cell_positions: Array[Vector3i] = []
		var size := VoxelFrame.CHUNK_SIZE
		if grid.is_empty():
			cell_positions.resize(_sparse_slots.size())
			for index in _sparse_slots.size():
				var slot := _sparse_slots[index]
				cell_positions[index] = origin() + Vector3i(slot % size, (slot / size) % size, slot / (size * size))
			return cell_positions
		cell_positions.resize(occupied_count)
		var written := 0
		for slot in grid.size():
			if grid[slot] > 0:
				cell_positions[written] = origin() + Vector3i(slot % size, (slot / size) % size, slot / (size * size))
				written += 1
		return cell_positions


	func get_bounds() -> AABB:
		if bounds_dirty:
			var min_cell := Vector3i.MAX
			var max_cell := Vector3i.MIN
			var size := VoxelFrame.CHUNK_SIZE
			if grid.is_empty():
				for index in _sparse_slots.size():
					var slot := _sparse_slots[index]
					var local_cell := Vector3i(slot % size, (slot / size) % size, slot / (size * size))
					min_cell = Vector3i(mini(min_cell.x, local_cell.x), mini(min_cell.y, local_cell.y), mini(min_cell.z, local_cell.z))
					max_cell = Vector3i(maxi(max_cell.x, local_cell.x), maxi(max_cell.y, local_cell.y), maxi(max_cell.z, local_cell.z))
			else:
				for slot in grid.size():
					if grid[slot] == 0:
						continue
					var local_cell := Vector3i(slot % size, (slot / size) % size, slot / (size * size))
					min_cell = Vector3i(mini(min_cell.x, local_cell.x), mini(min_cell.y, local_cell.y), mini(min_cell.z, local_cell.z))
					max_cell = Vector3i(maxi(max_cell.x, local_cell.x), maxi(max_cell.y, local_cell.y), maxi(max_cell.z, local_cell.z))
			if max_cell.x < min_cell.x:
				occupied_bounds = AABB()
			else:
				occupied_bounds = AABB(Vector3(origin() + min_cell) - Vector3.ONE * 0.5, Vector3(max_cell - min_cell + Vector3i.ONE))
			bounds_dirty = false
		return occupied_bounds


	func on_bounds(cell_position: Vector3i) -> bool:
		var min_cell := Vector3i(occupied_bounds.position + Vector3.ONE * 0.5)
		var max_cell := Vector3i(occupied_bounds.end - Vector3.ONE * 0.5)
		return cell_position.x == min_cell.x or cell_position.y == min_cell.y or cell_position.z == min_cell.z or cell_position.x == max_cell.x or cell_position.y == max_cell.y or cell_position.z == max_cell.z


	func grow_bounds(cell_position: Vector3i) -> void:
		if bounds_dirty:
			return
		var cell_bounds := AABB(Vector3(cell_position) - Vector3.ONE * 0.5, Vector3.ONE)
		occupied_bounds = occupied_bounds.merge(cell_bounds) if occupied_bounds.has_volume() else cell_bounds


var chunks: Dictionary = {}
var _shared_chunks: Dictionary = {}


var _bounds := AABB()
var _bounds_dirty := true
var _bounds_chunk_count := -1


func count() -> int:
	var cell_count := 0
	for chunk in chunks.values():
		cell_count += chunk.occupied_count
	return cell_count


static func chunk_position(cell_position: Vector3i) -> Vector3i:
	return Vector3i(cell_position.x >> CHUNK_SHIFT, cell_position.y >> CHUNK_SHIFT, cell_position.z >> CHUNK_SHIFT)


static func pack_chunks(chunk_locations: Array, chunks: Array) -> Array:
	var count := chunk_locations.size()
	var locations := PackedInt32Array()
	locations.resize(count * 3)
	var grids: Array = []
	grids.resize(count)
	var sparse_slots: Array = []
	sparse_slots.resize(count)
	var sparse_values: Array = []
	sparse_values.resize(count)
	for index in count:
		var location: Vector3i = chunk_locations[index]
		var chunk: Chunk = chunks[index]
		locations[index * 3] = location.x
		locations[index * 3 + 1] = location.y
		locations[index * 3 + 2] = location.z
		grids[index] = chunk.grid
		sparse_slots[index] = chunk._sparse_slots
		sparse_values[index] = chunk._sparse_values
	return [locations, grids, sparse_slots, sparse_values]


func clear() -> void:
	chunks = {}
	_shared_chunks = {}
	_bounds_dirty = true
	_bounds_chunk_count = -1


func material_id(cell_position: Vector3i) -> int:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.material_id(cell_position) if chunk else 0


func occupancy_rows_at(location: Vector3i) -> OccupancyRows:
	var chunk: Chunk = chunks.get(location)
	return chunk.occupancy_rows() if chunk else null


func has(cell_position: Vector3i) -> bool:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk != null and chunk.has(cell_position)


func get_color(cell_position: Vector3i) -> Color:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.get_color(cell_position) if chunk else Color.TRANSPARENT


func get_emission(cell_position: Vector3i) -> Color:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.get_emission(cell_position) if chunk else DEFAULT_EMISSION


func get_metallic(cell_position: Vector3i) -> float:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.get_metallic(cell_position) if chunk else DEFAULT_METALLIC


func get_roughness(cell_position: Vector3i) -> float:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.get_roughness(cell_position) if chunk else DEFAULT_ROUGHNESS


func get_material(cell_position: Vector3i) -> PackedFloat32Array:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.get_material(cell_position) if chunk else material(Color.TRANSPARENT)


func matches(cell_position: Vector3i, cell_material: PackedFloat32Array) -> bool:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk != null and chunk.matches(cell_position, cell_material)


func writable_chunk(location: Vector3i) -> Chunk:
	var chunk: Chunk = chunks.get(location)
	if chunk == null:
		chunk = Chunk.new()
		chunk.location = location
		chunks[location] = chunk
	elif _shared_chunks.has(location):
		chunk = chunk.copy()
		chunks[location] = chunk
		_shared_chunks.erase(location)
	return chunk


func face_material_id(cell_position: Vector3i, face: int) -> int:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.face_material_id(cell_position, face) if chunk else 0


func face_material(cell_position: Vector3i, face: int) -> PackedFloat32Array:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	return chunk.face_material(cell_position, face) if chunk else material(Color.TRANSPARENT)


func compact_materials(location: Vector3i) -> void:
	var chunk: Chunk = chunks.get(location)
	if chunk == null or chunk.materials.size() <= MATERIAL_STRIDE * 4:
		return
	var target := writable_chunk(location)
	target.compact_materials()
	target.voxel_revision += 1
	target.serialized_record.clear()


func set_face_material(cell_position: Vector3i, face: int, cell_material: PackedFloat32Array) -> void:
	if face < 0 or face >= FACE_SLOTS:
		return
	var location := chunk_position(cell_position)
	var chunk: Chunk = chunks.get(location)
	if chunk == null or chunk.material_id(cell_position) == 0:
		return
	var key := chunk.face_key(cell_position, face)
	if is_empty(cell_material) and not chunk.face_materials.has(key):
		return
	if chunk.face_material(cell_position, face) == cell_material:
		return
	var target := writable_chunk(location)
	target.set_face_material(cell_position, face, cell_material)
	target.voxel_revision += 1
	target.serialized_record.clear()


func clear_face_material(cell_position: Vector3i, face: int) -> void:
	if face < 0 or face >= FACE_SLOTS:
		return
	var location := chunk_position(cell_position)
	var chunk: Chunk = chunks.get(location)
	if chunk == null or not chunk.face_materials.has(chunk.face_key(cell_position, face)):
		return
	var target := writable_chunk(location)
	target.clear_face_material(cell_position, face)
	target.voxel_revision += 1
	target.serialized_record.clear()


func clear_face_materials(cell_position: Vector3i) -> void:
	var location := chunk_position(cell_position)
	var chunk: Chunk = chunks.get(location)
	if chunk == null:
		return
	var slot := Chunk.cell_slot(cell_position - chunk.origin())
	var found := false
	for face in FACE_SLOTS:
		if chunk.face_materials.has(slot * FACE_SLOTS + face):
			found = true
			break
	if not found:
		return
	var target := writable_chunk(location)
	target.clear_face_materials(cell_position)
	target.voxel_revision += 1
	target.serialized_record.clear()


func face_overrides(cell_position: Vector3i) -> Dictionary:
	var chunk: Chunk = chunks.get(chunk_position(cell_position))
	if chunk == null:
		return {}
	var slot := Chunk.cell_slot(cell_position - chunk.origin())
	var overrides := {}
	for face in FACE_SLOTS:
		if chunk.face_materials.has(slot * FACE_SLOTS + face):
			overrides[face] = chunk.face_material(cell_position, face)
	return overrides


func set_face_overrides(cell_position: Vector3i, faces: Dictionary) -> void:
	var location := chunk_position(cell_position)
	var chunk: Chunk = chunks.get(location)
	if chunk == null or chunk.material_id(cell_position) == 0:
		return
	var needed := false
	for face in faces:
		if faces[face] != chunk.face_material(cell_position, face):
			needed = true
			break
	if not needed:
		for face in FACE_SLOTS:
			if not faces.has(face) and chunk.face_materials.has(chunk.face_key(cell_position, face)):
				needed = true
				break
	if not needed:
		return
	var target := writable_chunk(location)
	for face in FACE_SLOTS:
		if faces.has(face):
			target.set_face_material(cell_position, face, faces[face])
		else:
			target.clear_face_material(cell_position, face)
	target.voxel_revision += 1
	target.serialized_record.clear()


func set_cell(cell_position: Vector3i, cell_material: PackedFloat32Array) -> void:
	var chunk_location := chunk_position(cell_position)
	var chunk: Chunk = chunks.get(chunk_location)
	var erased := is_empty(cell_material)
	var id: int = chunk.material_id(cell_position) if chunk else 0
	if erased:
		if id == 0:
			return
	elif id > 0 and chunk.matches(cell_position, cell_material):
		return
	if chunk == null or _shared_chunks.has(chunk_location):
		chunk = writable_chunk(chunk_location)
	if erased:
		chunk.erase(cell_position)
		if chunk.on_bounds(cell_position):
			chunk.bounds_dirty = true
	else:
		chunk.store(cell_position, cell_material)
		chunk.grow_bounds(cell_position)
	chunk.voxel_revision += 1
	chunk.serialized_record.clear()
	chunk.positions_by_color.clear()
	if chunk.occupied_count == 0:
		chunks.erase(chunk_location)
	_bounds_dirty = true


func set_cells(cell_materials: Dictionary, edit_job: EditJob = null, uniform_material: Variant = null) -> Array[Vector3i]:
	var changes := VoxelChangeSet.new()
	changes.add_cells(cell_materials)
	return set_change_set(changes, edit_job, uniform_material)


func set_change_set(changes: VoxelChangeSet, edit_job: EditJob = null, uniform_material: Variant = null) -> Array[Vector3i]:
	var started := Time.get_ticks_usec()
	if changes == null:
		return []
	if edit_job != null:
		var context := edit_job.edit_context
		if context != null and not context.is_identity():
			changes = changes.filtered(context)
		edit_job.applied_changes = changes
		edit_job.clear_applied_cells()
	_bounds_dirty = true
	var location_count := changes.chunk_count()
	var completed := 0
	var changed_chunks: Array[Vector3i] = []
	for index in location_count:
		if edit_job != null and not edit_job.checkpoint(completed):
			return []
		var chunk_location := Vector3i(changes.locations[index * 3], changes.locations[index * 3 + 1], changes.locations[index * 3 + 2])
		var chunk: Chunk = chunks.get(chunk_location)
		var chunk_origin := chunk_location * CHUNK_SIZE
		var chunk_slots: PackedInt32Array = changes.slots[index]
		var chunk_ids: PackedInt32Array = changes.ids[index]


		var copy_for_write := func() -> Chunk:
			var target: Chunk = null
			if chunk == null:
				target = Chunk.new()
			elif _shared_chunks.has(chunk_location):
				target = chunk.copy()
			else:
				target = chunk
			target.location = chunk_location
			chunks[chunk_location] = target
			_shared_chunks.erase(chunk_location)
			return target
		var start := chunk if chunk else Chunk.new()
		var outcome: Array = _apply_changes_native(start, chunk_slots, chunk_ids, changes.materials, uniform_material, chunk_origin, copy_for_write)
		if outcome.is_empty():
			push_error("The change-set write stopped: the native kernel returned no result. Build the extension in native/ with `scons` and reopen the project.")
			return []
		var face_bits: int = outcome[1]
		completed += chunk_slots.size()
		if outcome[2] == 0:
			continue
		chunk = outcome[0]
		if chunk == null:
			chunks.erase(chunk_location)
			_shared_chunks.erase(chunk_location)
		else:
			_clear_erased_faces(chunk, chunk_slots)
			chunk.voxel_revision += 1
			chunk.serialized_record.clear()
			chunk.positions_by_color.clear()
			if chunk.occupied_count == 0:
				chunks.erase(chunk_location)
			else:
				chunk.get_bounds()
		changed_chunks.append(chunk_location)
		for offset in _touched_neighbors(face_bits):
			changed_chunks.append(chunk_location + offset)
	if edit_job != null:
		edit_job.checkpoint(completed)
	_profile_set_cells_calls += 1
	_profile_set_cells_us += Time.get_ticks_usec() - started
	_profile_cell_writes += changes.write_count
	return changed_chunks


static func _clear_erased_faces(chunk: Chunk, written_slots: PackedInt32Array) -> void:
	if chunk.face_materials.is_empty():
		return
	var removed := false
	for slot in written_slots:
		if chunk.grid[slot] != 0:
			continue
		for face in FACE_SLOTS:
			if chunk.face_materials.erase(slot * FACE_SLOTS + face):
				removed = true
	if removed:
		chunk._refresh_shared_materials_if_no_faces()


func _apply_changes_native(start: Chunk, chunk_slots: PackedInt32Array, chunk_ids: PackedInt32Array, set_materials: PackedFloat32Array, uniform_material: Variant, chunk_origin: Vector3i, copy_for_write: Callable) -> Array:
	var uniform := PackedFloat32Array()
	if uniform_material != null:
		uniform = uniform_material
	var result := LVENativeKernels.apply_change_set(
		start.grid, start._sparse_slots, start._sparse_values, start.materials,
		start.occupied_count, start.shared_materials,
		Vector3i(start.occupied_bounds.position + Vector3.ONE * 0.5) - chunk_origin,
		Vector3i(start.occupied_bounds.end - Vector3.ONE * 0.5) - chunk_origin,
		start.bounds_dirty, chunk_slots, chunk_ids, set_materials, uniform)
	if result.is_empty():
		return []
	var changed: int = result[3]
	if changed == 0:
		return [start, 0, 0]
	var occupied: int = result[2]
	var bulk: bool = result[11]
	var target: Chunk
	if bulk and occupied == 0:
		target = null
	else:
		target = copy_for_write.call()
		target.ensure_dense()
		target.grid = result[0]
		target.materials = result[1]
		target.occupied_count = occupied
		target.shared_materials = bool(result[10])
		target.occupancy_revision += int(result[5])
		if bulk:
			target.bounds_dirty = false
			target.occupied_bounds = AABB(Vector3(chunk_origin) - Vector3.ONE * 0.5, Vector3.ONE * CHUNK_SIZE)
		else:
			if bool(result[6]):
				target.bounds_dirty = true
			if bool(result[9]) and not target.bounds_dirty:
				var min_cell: Vector3i = result[7]
				var max_cell: Vector3i = result[8]
				var batch_bounds := AABB(Vector3(chunk_origin + min_cell) - Vector3.ONE * 0.5, Vector3(max_cell - min_cell + Vector3i.ONE))
				target.occupied_bounds = target.occupied_bounds.merge(batch_bounds) if target.occupied_bounds.has_volume() else batch_bounds
			if target.occupied_count > 0 and target.materials.size() > target.occupied_count * MATERIAL_STRIDE * 2:
				target._compact()
	return [target, int(result[4]), changed]


static func _face_bits(local_cell: Vector3i, reach := 0) -> int:
	var bits := 0
	for axis in 3:
		if local_cell[axis] <= reach:
			bits |= 1 << (axis * 2)
		if local_cell[axis] >= CHUNK_SIZE - 1 - reach:
			bits |= 1 << (axis * 2 + 1)
	return bits


static func crosstalk_chunks(cell_position: Vector3i, reach := 0) -> Array[Vector3i]:
	var local_cell := cell_position - chunk_position(cell_position) * CHUNK_SIZE
	return _touched_neighbors(_face_bits(local_cell, reach))


static func neighbor_chunks(location: Vector3i) -> Array[Vector3i]:
	var neighbors: Array[Vector3i] = []
	for offset in _crosstalk_offsets():
		neighbors.append(location + offset)
	return neighbors


static func _touched_neighbors(face_bits: int) -> Array[Vector3i]:
	var touched: Array[Vector3i] = []
	if face_bits == 0:
		return touched
	for offset in _crosstalk_offsets():
		var crosses_changed_face := true
		for axis in 3:
			var direction: int = offset[axis]
			if direction != 0 and (face_bits & (1 << (axis * 2 + (1 if direction > 0 else 0)))) == 0:
				crosses_changed_face = false
				break
		if crosses_changed_face:
			touched.append(offset)
	return touched


static var _crosstalk_offsets_cache: Array[Vector3i] = []


static func _static_init() -> void:
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var offset := Vector3i(x, y, z)
				if offset != Vector3i.ZERO:
					_crosstalk_offsets_cache.append(offset)


static func _crosstalk_offsets() -> Array[Vector3i]:
	return _crosstalk_offsets_cache


func capture() -> Dictionary:
	var started := Time.get_ticks_usec()
	_shared_chunks = chunks.duplicate()
	var snapshot := chunks.duplicate()
	_profile_capture_calls += 1
	_profile_capture_us += Time.get_ticks_usec() - started
	return snapshot


func restore(chunk_snapshot: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	chunks = chunk_snapshot.duplicate()
	_shared_chunks = chunks.duplicate()
	_bounds_dirty = true
	_bounds_chunk_count = -1
	_profile_restore_calls += 1
	_profile_restore_us += Time.get_ticks_usec() - started


func copy_frame() -> VoxelFrame:
	_profile_copy_frame_calls += 1
	var frame_copy := VoxelFrame.new()
	frame_copy.restore(capture())
	frame_copy.delay_ms = delay_ms
	return frame_copy


func copy_chunks(locations: Array[Vector3i]) -> VoxelFrame:
	var selected := {}
	for location in locations:
		if selected.has(location):
			continue
		var chunk: Chunk = chunks.get(location)
		if chunk == null:
			continue
		selected[location] = chunk
		_shared_chunks[location] = true
	var frame_copy := VoxelFrame.new()
	frame_copy.restore(selected)
	frame_copy.delay_ms = delay_ms
	return frame_copy


static func job_frame(source: VoxelFrame) -> VoxelFrame:
	var frame_copy := job_frame_of_snapshot(source.chunks)
	frame_copy.delay_ms = source.delay_ms
	return frame_copy


static func job_frame_of_snapshot(snapshot: Dictionary) -> VoxelFrame:
	_profile_job_frame_calls += 1
	var frame_copy := VoxelFrame.new()
	frame_copy.chunks = snapshot.duplicate()
	frame_copy._shared_chunks = frame_copy.chunks.duplicate()
	return frame_copy


func apply_published(locations: Array[Vector3i], published: VoxelFrame) -> void:
	var started := Time.get_ticks_usec()
	_bounds_dirty = true
	_bounds_chunk_count = -1
	for location in locations:
		var chunk: Chunk = published.chunks.get(location)
		if chunk == null:
			chunks.erase(location)
			_shared_chunks.erase(location)
			continue
		chunks[location] = chunk
		if published._shared_chunks.has(location):
			_shared_chunks[location] = true
		else:
			_shared_chunks.erase(location)
	_profile_publish_calls += 1
	_profile_publish_us += Time.get_ticks_usec() - started


func positions() -> Array[Vector3i]:
	var cell_positions: Array[Vector3i] = []
	for chunk in chunks.values():
		cell_positions.append_array(chunk.world_cells())
	return cell_positions


func cells_with_color(color: Color) -> Array[Vector3i]:
	var matching_positions: Array[Vector3i] = []
	for chunk in chunks.values():
		if chunk.positions_by_color.is_empty():
			for cell_position in chunk.world_cells():
				var cell_color: Color = chunk.get_color(cell_position)
				if not chunk.positions_by_color.has(cell_color):
					chunk.positions_by_color[cell_color] = []
				chunk.positions_by_color[cell_color].append(cell_position)
		for cell_position in chunk.positions_by_color.get(color, []):
			matching_positions.append(cell_position)
	return matching_positions


func get_bounds() -> AABB:
	if not _bounds_dirty and chunks.size() == _bounds_chunk_count:
		return _bounds
	var started := Time.get_ticks_usec()
	var frame_bounds := AABB()
	for chunk in chunks.values():
		var chunk_bounds: AABB = chunk.get_bounds()


		if not chunk_bounds.has_volume():
			continue
		frame_bounds = frame_bounds.merge(chunk_bounds) if frame_bounds.has_volume() else chunk_bounds
	_bounds = frame_bounds
	_bounds_chunk_count = chunks.size()
	_bounds_dirty = false
	_profile_bounds_rescan_calls += 1
	_profile_bounds_rescan_us += Time.get_ticks_usec() - started
	return _bounds


func invalidate_bounds() -> void:
	_bounds_dirty = true
	_bounds_chunk_count = -1
	for chunk in chunks.values():
		chunk.bounds_dirty = true


func _encode() -> PackedByteArray:
	return var_to_bytes(storage_data())


func storage_data() -> Array:
	var serialized_chunks: Array = []
	for chunk_location in chunks:
		var chunk: Chunk = chunks[chunk_location]
		if chunk.serialized_record.size() != STORAGE_RECORD_SIZE:
			chunk.serialized_record = _encode_chunk(chunk, chunk_location)
		serialized_chunks.append(chunk.serialized_record)
	return [STORAGE_VERSION, serialized_chunks]


static func _encode_chunk(chunk: Chunk, chunk_location: Vector3i) -> Array:
	var material_table := material(Color.TRANSPARENT)
	var material_ids := {}
	material_ids[material_table.slice(0, MATERIAL_STRIDE)] = 0


	var material_values := {}
	var cell_ids := PackedInt32Array()
	cell_ids.resize(CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE)


	var sparse := chunk.grid.is_empty()
	var sparse_slots := chunk._sparse_slots
	var sparse_values := chunk._sparse_values
	var count := sparse_slots.size() if sparse else chunk.grid.size()
	for index in count:
		var slot: int
		var id: int
		if sparse:
			slot = sparse_slots[index]
			id = sparse_values[index]
		else:
			slot = index
			id = chunk.grid[index]
		if id == 0:
			continue
		var cell_material: PackedFloat32Array
		if material_values.has(id):
			cell_material = material_values[id]
		else:
			cell_material = chunk.materials.slice((id - 1) * MATERIAL_STRIDE, id * MATERIAL_STRIDE)
			material_values[id] = cell_material
		var material_id: int = material_ids.get(cell_material, -1)
		if material_id < 0:
			material_id = material_table.size() / MATERIAL_STRIDE
			material_ids[cell_material] = material_id
			material_table.append_array(cell_material)
		cell_ids[slot] = material_id
	var octree_nodes := PackedInt32Array()
	_encode_region(cell_ids, Vector3i.ZERO, CHUNK_SIZE, octree_nodes)
	var face_records := PackedInt32Array()
	if not chunk.face_materials.is_empty():
		var face_keys: Array = chunk.face_materials.keys()
		face_keys.sort()
		for key: int in face_keys:
			var id: int = chunk.face_materials[key]
			if id <= 0 or id * MATERIAL_STRIDE > chunk.materials.size():
				continue
			var face_material := chunk.materials.slice((id - 1) * MATERIAL_STRIDE, id * MATERIAL_STRIDE)
			var slot := key / FACE_SLOTS
			var base_id: int = cell_ids[slot] if slot < cell_ids.size() else 0
			var material_id: int = material_ids.get(face_material, -1)
			if material_id < 0:
				material_id = material_table.size() / MATERIAL_STRIDE
				material_ids[face_material] = material_id
				material_table.append_array(face_material)
			if material_id == base_id:
				continue
			face_records.append(key)
			face_records.append(material_id)
	return [chunk_location, material_table, octree_nodes, face_records]


static func _encode_region(cell_value_ids: PackedInt32Array, region_origin: Vector3i, region_size: int, octree_nodes: PackedInt32Array) -> void:
	var region_value_id := cell_value_ids[region_origin.x + CHUNK_SIZE * (region_origin.y + CHUNK_SIZE * region_origin.z)]
	var is_uniform := true
	for z in range(region_origin.z, region_origin.z + region_size):
		for y in range(region_origin.y, region_origin.y + region_size):
			for x in range(region_origin.x, region_origin.x + region_size):
				if cell_value_ids[x + CHUNK_SIZE * (y + CHUNK_SIZE * z)] != region_value_id:
					is_uniform = false
		if not is_uniform:
			break
	if is_uniform:
		octree_nodes.append(region_value_id)
		return
	octree_nodes.append(-1)
	var child_size := region_size >> 1
	for child_index in 8:
		var child_offset := Vector3i(child_index & 1, (child_index >> 1) & 1, (child_index >> 2) & 1) * child_size
		_encode_region(cell_value_ids, region_origin + child_offset, child_size, octree_nodes)


func _decode(encoded_voxels: PackedByteArray) -> void:
	var serialized_frame: Variant = bytes_to_var(encoded_voxels)
	if validate_storage(serialized_frame) < 0:
		push_error("Invalid voxel storage")
		return
	restore_storage(serialized_frame)


func restore_storage(serialized_frame: Array) -> void:
	var version: int = serialized_frame[0]
	var restored_chunks := {}
	for serialized_chunk in serialized_frame[1]:
		var chunk_location: Vector3i = serialized_chunk[0]
		var chunk := Chunk.new()
		chunk.location = chunk_location
		var chunk_origin := chunk_location * CHUNK_SIZE
		var octree_nodes: PackedInt32Array
		if version >= 3:
			octree_nodes = serialized_chunk[2]
		else:
			octree_nodes = serialized_chunk[serialized_chunk.size() - 1]
		if version >= 3:
			var material_table: PackedFloat32Array = serialized_chunk[1]


			if _has_empty_stored_entry(material_table):
				continue


			chunk.materials = material_table.slice(MATERIAL_STRIDE)
			var usage := PackedInt32Array()
			usage.resize(chunk.materials.size() / MATERIAL_STRIDE + 1)
			_decode_materials(octree_nodes, [0], chunk_origin, CHUNK_SIZE, chunk, usage)
			var compacted_faces := false
			if version >= 4:
				var face_records: PackedInt32Array = serialized_chunk[3]
				for index in range(0, face_records.size(), 2):
					chunk.face_materials[face_records[index]] = face_records[index + 1]
				if not face_records.is_empty():
					chunk._compact()
					compacted_faces = true
			if not compacted_faces:
				for material_id in range(1, usage.size()):
					if usage[material_id] > 1:
						chunk.shared_materials = true
						break
		else:
			var emission_table := PackedColorArray()
			var finish_table := PackedColorArray()
			if version == 2:
				emission_table = serialized_chunk[2]
				finish_table = serialized_chunk[3]
			_decode_region(octree_nodes, [0], serialized_chunk[1], emission_table, finish_table, chunk_origin, CHUNK_SIZE, chunk)


			chunk._compact()
		chunk.compress_if_sparse()

		if chunk.occupied_count == 0:
			continue
		chunk.bounds_dirty = true
		if version == STORAGE_VERSION:
			chunk.serialized_record = serialized_chunk
		restored_chunks[chunk_location] = chunk
	restore(restored_chunks)


const MAX_STORED_VOXELS := 4 * 1024 * 1024

const MAX_STORED_CHUNKS := 65536

const MAX_CHUNK_COORDINATE := 65535


static func validate_storage(data: Variant, voxel_limit := MAX_STORED_VOXELS) -> int:
	if not data is Array or data.size() != 2 or not data[0] is int or data[0] < 1 or data[0] > STORAGE_VERSION or not data[1] is Array:
		return -1
	if data[1].size() > MAX_STORED_CHUNKS:
		return -1
	var version: int = data[0]
	var locations := {}
	var occupied := 0
	for record in data[1]:
		if not _valid_record(record, version):
			return -1
		var location: Vector3i = record[0]
		if absi(location.x) > MAX_CHUNK_COORDINATE or absi(location.y) > MAX_CHUNK_COORDINATE or absi(location.z) > MAX_CHUNK_COORDINATE or locations.has(location):
			return -1
		locations[location] = true
		var value_count := -1
		if version >= 3:
			var material_table: PackedFloat32Array = record[1]
			if not _valid_material_values(material_table):
				return -1
			value_count = material_table.size() / MATERIAL_STRIDE
		else:
			var color_table: PackedColorArray = record[1]
			if not _valid_colors(color_table):
				return -1
			var emission_table := PackedColorArray()
			var finish_table := PackedColorArray()
			if version == 2:
				emission_table = record[2]
				finish_table = record[3]
				if not _valid_material_table(emission_table, finish_table):
					return -1
			value_count = color_table.size() * (emission_table.size() + 1)
		var nodes: PackedInt32Array = record[2] if version >= 4 else record[record.size() - 1]
		if nodes.is_empty() or nodes.size() > 4681:
			return -1
		var cursor := [0]
		var chunk_count := _validate_region(nodes, cursor, value_count, CHUNK_SIZE)
		if chunk_count < 0 or cursor[0] != nodes.size():
			return -1
		if version >= 4:
			var face_records: PackedInt32Array = record[3]
			if face_records.size() % 2 != 0 or face_records.size() > CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE * FACE_SLOTS * 2:
				return -1
			if not face_records.is_empty():
				var cell_ids := PackedInt32Array()
				cell_ids.resize(CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE)
				_decode_value_region(nodes, [0], Vector3i.ZERO, CHUNK_SIZE, cell_ids)
				var seen_faces := {}
				for index in range(0, face_records.size(), 2):
					var key := face_records[index]
					var material_id := face_records[index + 1]
					if key < 0 or key >= CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE * FACE_SLOTS or seen_faces.has(key):
						return -1
					if material_id < 1 or material_id >= value_count:
						return -1
					if cell_ids[key / FACE_SLOTS] == 0:
						return -1
					if material_id == cell_ids[key / FACE_SLOTS]:
						return -1
					seen_faces[key] = true
		occupied += chunk_count
		if occupied > voxel_limit:
			return -1
	return occupied


static func _valid_record(record: Variant, version: int) -> bool:
	var record_size := STORAGE_RECORD_SIZE if version >= 4 else (VERSION_3_RECORD_SIZE if version == 3 else (VERSION_2_RECORD_SIZE if version == 2 else VERSION_1_RECORD_SIZE))
	if not record is Array or record.size() != record_size or not record[0] is Vector3i:
		return false
	if version >= 4:
		return record[1] is PackedFloat32Array and record[2] is PackedInt32Array and record[3] is PackedInt32Array
	if version == 3:
		return record[1] is PackedFloat32Array and record[2] is PackedInt32Array
	if version == 2:
		return record[1] is PackedColorArray and record[2] is PackedColorArray and record[3] is PackedColorArray and record[4] is PackedInt32Array
	return record[1] is PackedColorArray and record[2] is PackedInt32Array


static func _valid_colors(color_table: PackedColorArray) -> bool:
	if color_table.is_empty() or color_table.size() > 4097 or color_table[0] != Color.TRANSPARENT:
		return false
	for color in color_table:
		if not is_finite(color.r) or not is_finite(color.g) or not is_finite(color.b) or not is_finite(color.a):
			return false
		if color.r < 0.0 or color.r > 1.0 or color.g < 0.0 or color.g > 1.0 or color.b < 0.0 or color.b > 1.0 or color.a < 0.0 or color.a > 1.0:
			return false
	return true


static func _valid_material_values(material_table: PackedFloat32Array) -> bool:
	if material_table.size() < MATERIAL_STRIDE or material_table.size() > 4097 * MATERIAL_STRIDE or material_table.size() % MATERIAL_STRIDE != 0:
		return false
	if not is_empty(material_table.slice(0, MATERIAL_STRIDE)):
		return false
	for value in material_table:
		if not is_finite(value) or value < 0.0 or value > 1.0:
			return false
	return true


static func _has_empty_stored_entry(material_table: PackedFloat32Array) -> bool:
	for entry in range(1, material_table.size() / MATERIAL_STRIDE):
		if is_empty(material_table.slice(entry * MATERIAL_STRIDE, (entry + 1) * MATERIAL_STRIDE)):
			return true
	return false


static func _valid_material_table(emission_table: PackedColorArray, finish_table: PackedColorArray) -> bool:
	if emission_table.size() != finish_table.size() or emission_table.size() > 4096:
		return false
	for index in emission_table.size():
		var emission: Color = emission_table[index]
		var finish: Color = finish_table[index]
		for value in [emission.r, emission.g, emission.b, finish.r, finish.g]:
			if not is_finite(value) or value < 0.0 or value > 1.0:
				return false
	return true


static func _validate_region(nodes: PackedInt32Array, cursor: Array, value_count: int, size: int) -> int:
	if cursor[0] >= nodes.size():
		return -1
	var value_id := nodes[cursor[0]]
	cursor[0] += 1
	if value_id >= 0:
		return (0 if value_id == 0 else size * size * size) if value_id < value_count else -1
	if value_id != -1 or size == 1:
		return -1
	var occupied := 0
	for child in 8:
		var child_count := _validate_region(nodes, cursor, value_count, size >> 1)
		if child_count < 0:
			return -1
		occupied += child_count
	return occupied


static func _decode_region(octree_nodes: PackedInt32Array, node_cursor: Array, color_table: PackedColorArray, emission_table: PackedColorArray, finish_table: PackedColorArray, region_origin: Vector3i, region_size: int, chunk: Chunk) -> void:
	var cell_value_id := octree_nodes[node_cursor[0]]
	node_cursor[0] += 1
	if cell_value_id == 0:
		return
	if cell_value_id > 0:
		var material_count := emission_table.size() + 1
		var cell_color: Color = color_table[floori(cell_value_id / float(material_count))]
		var finish_slot := cell_value_id % material_count
		var cell_material := material(cell_color)
		if finish_slot != 0:
			var finish: Color = finish_table[finish_slot - 1]
			cell_material = material(cell_color, emission_table[finish_slot - 1], finish.r, finish.g)
		_fill_cells(chunk, region_origin, region_size, cell_material)
		return
	var child_size := region_size >> 1
	for child_index in 8:
		var child_offset := Vector3i(child_index & 1, (child_index >> 1) & 1, (child_index >> 2) & 1) * child_size
		_decode_region(octree_nodes, node_cursor, color_table, emission_table, finish_table, region_origin + child_offset, child_size, chunk)


static func _decode_value_region(octree_nodes: PackedInt32Array, node_cursor: Array, region_origin: Vector3i, region_size: int, cell_ids: PackedInt32Array) -> void:
	var material_id := octree_nodes[node_cursor[0]]
	node_cursor[0] += 1
	if material_id == 0:
		return
	if material_id > 0:
		var z_step := CHUNK_SIZE * CHUNK_SIZE
		for z in range(region_origin.z, region_origin.z + region_size):
			var z_base := z * z_step
			for y in range(region_origin.y, region_origin.y + region_size):
				var row_start := z_base + y * CHUNK_SIZE + region_origin.x
				for x in region_size:
					cell_ids[row_start + x] = material_id
		return
	var child_size := region_size >> 1
	for child_index in 8:
		var child_offset := Vector3i(child_index & 1, (child_index >> 1) & 1, (child_index >> 2) & 1) * child_size
		_decode_value_region(octree_nodes, node_cursor, region_origin + child_offset, child_size, cell_ids)


static func _decode_materials(octree_nodes: PackedInt32Array, node_cursor: Array, region_origin: Vector3i, region_size: int, chunk: Chunk, usage: PackedInt32Array) -> void:
	var material_id := octree_nodes[node_cursor[0]]
	node_cursor[0] += 1
	if material_id == 0:
		return
	if material_id > 0:
		_fill_material_region(chunk, region_origin, region_size, material_id, usage)
		return
	var child_size := region_size >> 1
	for child_index in 8:
		var child_offset := Vector3i(child_index & 1, (child_index >> 1) & 1, (child_index >> 2) & 1) * child_size
		_decode_materials(octree_nodes, node_cursor, region_origin + child_offset, child_size, chunk, usage)


static func _fill_material_region(chunk: Chunk, region_origin: Vector3i, region_size: int, material_id: int, usage: PackedInt32Array) -> void:
	var local_origin := region_origin - chunk.origin()
	var z_step := CHUNK_SIZE * CHUNK_SIZE
	var y_step := CHUNK_SIZE
	for z in region_size:
		var z_base := (local_origin.z + z) * z_step
		for y in region_size:
			var row_start := z_base + (local_origin.y + y) * y_step + local_origin.x
			for x in region_size:
				chunk.grid[row_start + x] = material_id
	var volume := region_size * region_size * region_size
	chunk.occupied_count += volume
	if material_id < usage.size():
		usage[material_id] += volume


static func _fill_cells(chunk: Chunk, region_origin: Vector3i, region_size: int, cell_material: PackedFloat32Array) -> void:
	var local_origin := region_origin - chunk.origin()
	var z_step := CHUNK_SIZE * CHUNK_SIZE
	var y_step := CHUNK_SIZE
	for z in range(local_origin.z, local_origin.z + region_size):
		var z_base := z * z_step
		for y in range(local_origin.y, local_origin.y + region_size):
			var row_start := z_base + y * y_step + local_origin.x
			for x in range(local_origin.x, local_origin.x + region_size):
				chunk.materials.append_array(cell_material)
				chunk.grid[row_start + (x - local_origin.x)] = chunk.materials.size() / MATERIAL_STRIDE
				chunk.occupied_count += 1

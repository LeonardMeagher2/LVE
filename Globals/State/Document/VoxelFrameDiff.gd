class_name VoxelFrameDiff
extends RefCounted


const CHECKPOINT_INTERVAL := 4096
const SURFACE_CELL_REACH := 2
const SURFACE_CELL_OVERLAP := SURFACE_CELL_REACH + 1

var compared_chunks := 0
var skipped_chunks := 0
var compared_cells := 0
var changed_minimum := Vector3i(1 << 30, 1 << 30, 1 << 30)
var changed_maximum := Vector3i(-(1 << 30), -(1 << 30), -(1 << 30))

var _changed := {}
var _changed_chunks := {}


func compare(frames: Array[VoxelFrame], checkpoint := Callable()) -> bool:
	_changed.clear()
	_changed_chunks.clear()
	compared_chunks = 0
	skipped_chunks = 0
	compared_cells = 0
	changed_minimum = Vector3i(1 << 30, 1 << 30, 1 << 30)
	changed_maximum = Vector3i(-(1 << 30), -(1 << 30), -(1 << 30))
	if frames.size() < 2:
		return true
	var locations := {}
	for frame in frames:
		for location: Vector3i in frame.chunks:
			locations[location] = true
	var keys: Array = locations.keys()
	for location: Vector3i in keys:
		if not _compare_chunk(location, frames, checkpoint):
			return false
	return true


func has_changes() -> bool:
	return not _changed.is_empty()


func changed_count() -> int:
	return _changed.size()


func is_cell_stable(cell: Vector3i) -> bool:
	return not _changed.has(cell)


func is_chunk_stable(location: Vector3i) -> bool:
	return not _changed_chunks.has(location)


func is_point_stable(point: Vector3, margin := 0) -> bool:
	if _changed.is_empty():
		return true
	var low := Vector3i(floori(point.x), floori(point.y), floori(point.z))
	var high := low
	if margin > 0:
		low -= Vector3i.ONE * margin
		high += Vector3i.ONE * margin
	if high.x < changed_minimum.x or low.x > changed_maximum.x or high.y < changed_minimum.y or low.y > changed_maximum.y or high.z < changed_minimum.z or low.z > changed_maximum.z:
		return true
	for z in range(low.z, high.z + 1):
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				if _changed.has(Vector3i(x, y, z)):
					return false
	return true


func _compare_chunk(location: Vector3i, frames: Array[VoxelFrame], checkpoint: Callable) -> bool:
	var chunks: Array[VoxelFrame.Chunk] = []
	var missing := false
	for frame in frames:
		var chunk: VoxelFrame.Chunk = frame.chunks.get(location)
		if chunk == null:
			missing = true
		else:
			chunks.append(chunk)
	if not missing:
		var first_key: PackedInt64Array = chunks[0].content_key()
		var same := true
		for index in range(1, chunks.size()):
			if chunks[index].content_key() != first_key:
				same = false
				break
		if same:
			skipped_chunks += 1
			return true
	compared_chunks += 1
	if missing:
		for chunk in chunks:
			for cell in chunk.world_cells():
				_mark(cell)
				if not _advance(checkpoint):
					return false
		return true
	var cells := {}
	for chunk in chunks:
		for cell in chunk.world_cells():
			cells[cell] = true
	var has_faces := false
	for chunk in chunks:
		if not chunk.face_materials.is_empty():
			has_faces = true
			break
	var cell_keys: Array = cells.keys()
	for cell: Vector3i in cell_keys:
		var material := PackedFloat32Array()
		var faces := PackedFloat32Array()
		var found := false
		for frame in frames:
			var chunk: VoxelFrame.Chunk = frame.chunks.get(location)
			if chunk == null or not chunk.has(cell):
				_mark(cell)
				break
			if not found:
				material = chunk.get_material(cell)
				if has_faces:
					faces = _face_materials(chunk, cell)
				found = true
			elif not chunk.matches(cell, material) or (has_faces and _face_materials(chunk, cell) != faces):
				_mark(cell)
				break
		if not _advance(checkpoint):
			return false
	return true


static func _face_materials(chunk: VoxelFrame.Chunk, cell: Vector3i) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	for face in VoxelFrame.FACE_SLOTS:
		values.append_array(chunk.face_material(cell, face))
	return values


func _advance(checkpoint: Callable) -> bool:
	compared_cells += 1
	if compared_cells % CHECKPOINT_INTERVAL == 0 and checkpoint.is_valid():
		return checkpoint.call(compared_cells)
	return true


func _mark(cell: Vector3i) -> void:
	if _changed.has(cell):
		return
	_changed[cell] = true
	changed_minimum = changed_minimum.min(cell)
	changed_maximum = changed_maximum.max(cell)
	var size := VoxelFrame.CHUNK_SIZE
	var low := Vector3i(ceili(float(cell.x - size - SURFACE_CELL_OVERLAP) / size), ceili(float(cell.y - size - SURFACE_CELL_OVERLAP) / size), ceili(float(cell.z - size - SURFACE_CELL_OVERLAP) / size))
	var high := Vector3i(floori(float(cell.x + SURFACE_CELL_REACH) / size), floori(float(cell.y + SURFACE_CELL_REACH) / size), floori(float(cell.z + SURFACE_CELL_REACH) / size))
	for z in range(low.z, high.z + 1):
		for y in range(low.y, high.y + 1):
			for x in range(low.x, high.x + 1):
				_changed_chunks[Vector3i(x, y, z)] = true

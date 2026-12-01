class_name VoxelMeshBuilder
extends RefCounted


const CHUNK_SIZE := VoxelFrame.CHUNK_SIZE
const PADDED_CHUNK_SIZE := CHUNK_SIZE + 2
const PADDED_AXIS_STRIDE := [1, PADDED_CHUNK_SIZE, PADDED_CHUNK_SIZE * PADDED_CHUNK_SIZE]
const PADDED_ORIGIN := 1 + PADDED_CHUNK_SIZE * (1 + PADDED_CHUNK_SIZE)
const SURFACE := preload("./VoxelSurface.gd")

var source_frame: VoxelFrame
var chunk_location := Vector3i.ZERO
var smooth_normals := false
var texture_materials := true
var slice_axis := -1
var slice_index := 0
var slice_count := 1
var worker_task_id := -1
var surface_arrays: Array = []
var geometry_bytes := 0
var atlas_size := Vector2i.ZERO
var atlas_albedo := PackedByteArray()
var atlas_orm := PackedByteArray()
var atlas_emission := PackedByteArray()
var atlas: RefCounted
var enclosed_shortcut := true
var enclosed_culled := false
var profile := false
var snapshot_us := 0
var scan_us := 0
var finish_us := 0
var snapshot_chunks := 0
var snapshot_cells := 0
var snapshot_decodes := 0
var scan_queries := 0
var group_count := 0


func run() -> void:
	var frame := source_frame
	if enclosed_shortcut and slice_axis < 0 and frame != null and _enclosed(frame, chunk_location):
		enclosed_culled = true
		source_frame = null
		_finish_enclosed(frame)
		return
	var snapshot_started_us := Time.get_ticks_usec() if profile else 0
	var snapshot := _snapshot(source_frame, chunk_location, smooth_normals, profile, slice_axis, slice_index, slice_count)
	var padded_cell_colors: PackedColorArray = snapshot[0]
	var padded_cell_materials: PackedInt32Array = snapshot[1]
	var materials: PackedFloat32Array = snapshot[2]
	var occupied_planes: PackedInt32Array = snapshot[3]
	if profile:
		snapshot_us += Time.get_ticks_usec() - snapshot_started_us
		var reads: Array = snapshot[4]
		snapshot_chunks += reads[0]
		snapshot_cells += reads[1]
		snapshot_decodes += reads[2]
		scan_queries += _scan_query_count(occupied_planes)
	var chunk: VoxelFrame.Chunk = frame.chunks.get(chunk_location) if frame != null else null
	var sparse := chunk != null and chunk.is_sparse()
	source_frame = null
	if texture_materials and frame != null:
		var surface := SURFACE.new()
		var native_started_us := Time.get_ticks_usec() if profile else 0
		surface.run_native(padded_cell_colors, padded_cell_materials, materials, occupied_planes, smooth_normals)
		if profile:
			finish_us += Time.get_ticks_usec() - native_started_us
			group_count += surface.group_count
		if surface.error != OK:
			push_error("The native textured surface returned no mesh")
			_clear_surface()
			return
		surface_arrays = surface.arrays
		atlas = surface.atlas
		atlas_size = atlas.size
		if atlas.albedo:
			atlas_albedo = atlas.albedo.get_data()
			atlas_orm = atlas.orm.get_data()
			atlas_emission = atlas.emission.get_data()
		geometry_bytes = surface_arrays[Mesh.ARRAY_VERTEX].size() * 32 + surface_arrays[Mesh.ARRAY_INDEX].size() * 4
		return
	var greedy_started_us := Time.get_ticks_usec() if profile else 0
	var greedy: Array
	if sparse:
		greedy = _greedy_sparse(padded_cell_colors, padded_cell_materials, materials, occupied_planes)
	else:
		greedy = _greedy_dense(padded_cell_colors, padded_cell_materials, materials, occupied_planes)
	if profile:
		scan_us += Time.get_ticks_usec() - greedy_started_us
	var vertex_positions: PackedVector3Array = greedy[0]
	var vertex_normals: PackedVector3Array = greedy[1]
	var vertex_colors: PackedColorArray = greedy[2]
	var triangle_indices: PackedInt32Array = greedy[3]
	surface_arrays.resize(Mesh.ARRAY_MAX)
	surface_arrays[Mesh.ARRAY_VERTEX] = vertex_positions
	surface_arrays[Mesh.ARRAY_NORMAL] = vertex_normals
	surface_arrays[Mesh.ARRAY_COLOR] = vertex_colors
	surface_arrays[Mesh.ARRAY_INDEX] = triangle_indices
	geometry_bytes = vertex_positions.size() * 40 + triangle_indices.size() * 4
	if texture_materials:
		var surface_started_us := Time.get_ticks_usec() if profile else 0
		var surface := SURFACE.new()
		surface.run(surface_arrays, frame, Vector3(chunk_location * CHUNK_SIZE), Callable(), smooth_normals)
		if profile:
			finish_us += Time.get_ticks_usec() - surface_started_us
		surface_arrays = surface.arrays
		atlas = surface.atlas
		atlas_size = atlas.size
		if atlas.albedo:
			atlas_albedo = atlas.albedo.get_data()
			atlas_orm = atlas.orm.get_data()
			atlas_emission = atlas.emission.get_data()
		geometry_bytes = surface_arrays[Mesh.ARRAY_VERTEX].size() * 32 + surface_arrays[Mesh.ARRAY_INDEX].size() * 4


func _greedy_dense(padded_cell_colors: PackedColorArray, padded_cell_materials: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array) -> Array:
	var native: Array = _native_greedy(padded_cell_colors, padded_cell_materials, materials, occupied_planes)
	if native.is_empty():
		push_error("The native greedy kernel returned no arrays")
	return native


func _native_greedy(padded_cell_colors: PackedColorArray, padded_cell_materials: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array) -> Array:
	if not LVENativeKernels.available():
		return []
	var arrays: Array = LVENativeKernels.build_greedy(padded_cell_colors, padded_cell_materials, materials, occupied_planes, smooth_normals)
	if arrays.size() != 4:
		return []
	return arrays


func _greedy_sparse(padded_cell_colors: PackedColorArray, padded_cell_materials: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array) -> Array:
	var native: Array = _native_greedy(padded_cell_colors, padded_cell_materials, materials, occupied_planes)
	if native.is_empty():
		push_error("The native greedy kernel returned no arrays")
	return native


func _finish_enclosed(frame: VoxelFrame) -> void:
	if texture_materials and frame != null:
		surface_arrays.resize(Mesh.ARRAY_MAX)
		surface_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
		surface_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
		surface_arrays[Mesh.ARRAY_COLOR] = PackedColorArray()
		surface_arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
		surface_arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
		atlas = SURFACE.ATLAS.new()
		atlas.bake(Callable())
		atlas_size = atlas.size
		atlas_albedo = PackedByteArray()
		atlas_orm = PackedByteArray()
		atlas_emission = PackedByteArray()
		geometry_bytes = 0
		return
	surface_arrays.resize(Mesh.ARRAY_MAX)
	surface_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	surface_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	surface_arrays[Mesh.ARRAY_COLOR] = PackedColorArray()
	surface_arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	geometry_bytes = 0
	if texture_materials:
		var surface := SURFACE.new()
		surface.run(surface_arrays, frame, Vector3(chunk_location * CHUNK_SIZE), Callable(), smooth_normals)
		surface_arrays = surface.arrays
		atlas = surface.atlas
		atlas_size = atlas.size
		if atlas.albedo:
			atlas_albedo = atlas.albedo.get_data()
			atlas_orm = atlas.orm.get_data()
			atlas_emission = atlas.emission.get_data()
		geometry_bytes = surface_arrays[Mesh.ARRAY_VERTEX].size() * 32 + surface_arrays[Mesh.ARRAY_INDEX].size() * 4


func _clear_surface() -> void:
	surface_arrays.resize(Mesh.ARRAY_MAX)
	surface_arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	surface_arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	surface_arrays[Mesh.ARRAY_COLOR] = PackedColorArray()
	surface_arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	surface_arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array()
	atlas = null
	atlas_size = Vector2i.ZERO
	atlas_albedo = PackedByteArray()
	atlas_orm = PackedByteArray()
	atlas_emission = PackedByteArray()
	geometry_bytes = 0


static func _enclosed(frame: VoxelFrame, location: Vector3i) -> bool:
	var cells := CHUNK_SIZE * CHUNK_SIZE * CHUNK_SIZE
	var chunk: VoxelFrame.Chunk = frame.chunks.get(location)
	if chunk == null or chunk.occupied_count != cells:
		return false
	for axis in 3:
		for direction in [1, -1]:
			var neighbor_location := location
			neighbor_location[axis] += direction
			var neighbor: VoxelFrame.Chunk = frame.chunks.get(neighbor_location)
			if neighbor == null or neighbor.occupied_count != cells:
				return false
			if not _opaque_plane(neighbor, axis, 0 if direction > 0 else CHUNK_SIZE - 1):
				return false
	return _opaque_materials(chunk)


static func _opaque_plane(neighbor: VoxelFrame.Chunk, axis: int, layer: int) -> bool:
	var grid := neighbor.grid
	var materials := neighbor.materials
	var first_axis := (axis + 1) % 3
	var second_axis := (axis + 2) % 3
	var first_stride := 1 if first_axis == 0 else (CHUNK_SIZE if first_axis == 1 else CHUNK_SIZE * CHUNK_SIZE)
	var second_stride := 1 if second_axis == 0 else (CHUNK_SIZE if second_axis == 1 else CHUNK_SIZE * CHUNK_SIZE)
	var base := layer * (1 if axis == 0 else (CHUNK_SIZE if axis == 1 else CHUNK_SIZE * CHUNK_SIZE))
	for first in CHUNK_SIZE:
		var row := base + first * first_stride
		for second in CHUNK_SIZE:
			var id := grid[row + second * second_stride]
			if id <= 0:
				return false
			if materials[(id - 1) * VoxelFrame.MATERIAL_STRIDE + 3] < 1.0:
				return false
	return true


static func _opaque_materials(chunk: VoxelFrame.Chunk) -> bool:
	var materials := chunk.materials
	var index := 3
	while index < materials.size():
		if materials[index] < 1.0:
			return false
		index += VoxelFrame.MATERIAL_STRIDE
	return true


static func neighbor_offsets(use_smooth_normals: bool) -> Array[Vector3i]:
	var offsets: Array[Vector3i] = [Vector3i.ZERO]
	if not use_smooth_normals:
		offsets.append_array(VoxelFrame.DIRECTIONS)
		return offsets
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var offset := Vector3i(x, y, z)
				if offset != Vector3i.ZERO:
					offsets.append(offset)
	return offsets


static func _corner_normal(corner: Vector3i, padded_cell_colors: PackedColorArray) -> Vector3:
	var normal := Vector3.ZERO
	for z in 2:
		for y in 2:
			for x in 2:
				var sample := corner + Vector3i.ONE + Vector3i(x, y, z)
				if padded_cell_colors[sample.x + PADDED_CHUNK_SIZE * (sample.y + PADDED_CHUNK_SIZE * sample.z)] != Color.TRANSPARENT:
					normal += Vector3(0.5 - x, 0.5 - y, 0.5 - z)
	return normal.normalized()


static func _snapshot(frame: VoxelFrame, location: Vector3i, use_smooth_normals: bool, count_reads := false, slice_axis := -1, slice_index := 0, slice_count := 1) -> Array:
	var native: Array = _native_snapshot(frame, location, use_smooth_normals, count_reads, slice_axis, slice_index, slice_count)
	if native.is_empty():
		push_error("The native snapshot kernel returned no arrays")
	return native


static func _native_snapshot(frame: VoxelFrame, location: Vector3i, use_smooth_normals: bool, count_reads: bool, slice_axis: int, slice_index: int, slice_count: int) -> Array:
	if not LVENativeKernels.available():
		return []
	var offsets := PackedInt32Array()
	var grids: Array = []
	var sparse_slots: Array = []
	var sparse_values: Array = []
	var material_tables: Array = []
	for offset: Vector3i in neighbor_offsets(use_smooth_normals):
		offsets.append(offset.x)
		offsets.append(offset.y)
		offsets.append(offset.z)
		var chunk: VoxelFrame.Chunk = frame.chunks.get(location + offset)
		if chunk == null:
			grids.append(PackedInt32Array())
			sparse_slots.append(PackedInt32Array())
			sparse_values.append(PackedInt32Array())
			material_tables.append(PackedFloat32Array())
			continue
		grids.append(chunk.grid)
		sparse_slots.append(chunk._sparse_slots)
		sparse_values.append(chunk._sparse_values)
		material_tables.append(chunk.materials)
	var arrays: Array = LVENativeKernels.build_snapshot(offsets, grids, sparse_slots, sparse_values, material_tables, location, slice_axis, slice_index, slice_count, count_reads)
	if arrays.size() != 5:
		return []
	return arrays


static func _scan_query_count(occupied_planes: PackedInt32Array) -> int:
	var queries := 0
	for axis in 3:
		var bits := occupied_planes[axis]
		var layers := 0
		while bits != 0:
			layers += bits & 1
			bits >>= 1
		queries += 2 * CHUNK_SIZE * CHUNK_SIZE * layers
	return queries

class_name VoxelMarchingMeshBuilder
extends RefCounted


const CHUNK_SIZE := VoxelFrame.CHUNK_SIZE
const ATLAS := preload("./VoxelAtlas.gd")
const SAMPLE_PADDING := 3
const MESH_PADDING := 2
const SAMPLE_SIZE := CHUNK_SIZE + SAMPLE_PADDING * 2
const FACE_OFFSETS: Array[Vector3i] = [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1),
]
const EDGE_OFFSETS: Array[Vector3i] = [
	Vector3i(1, 1, 0), Vector3i(1, -1, 0), Vector3i(-1, 1, 0), Vector3i(-1, -1, 0),
	Vector3i(1, 0, 1), Vector3i(1, 0, -1), Vector3i(-1, 0, 1), Vector3i(-1, 0, -1),
	Vector3i(0, 1, 1), Vector3i(0, 1, -1), Vector3i(0, -1, 1), Vector3i(0, -1, -1),
]
const CORNER_OFFSETS: Array[Vector3i] = [
	Vector3i(0, 0, 0), Vector3i(1, 0, 0), Vector3i(0, 1, 0), Vector3i(1, 1, 0),
	Vector3i(0, 0, 1), Vector3i(1, 0, 1), Vector3i(0, 1, 1), Vector3i(1, 1, 1),
]
const EDGE_CORNERS: Array = [
	[0, 1], [1, 3], [3, 2], [2, 0],
	[4, 5], [5, 7], [7, 6], [6, 4],
	[0, 4], [1, 5], [3, 7], [2, 6],
]
const FACES: Array = [
	[[0, 1, 3, 2], [0, 1, 2, 3]],
	[[4, 5, 7, 6], [4, 5, 6, 7]],
	[[0, 2, 6, 4], [3, 11, 7, 8]],
	[[1, 3, 7, 5], [1, 10, 5, 9]],
	[[0, 4, 5, 1], [8, 4, 9, 0]],
	[[2, 3, 7, 6], [2, 10, 6, 11]],
]
const FACE_AXES: Array[int] = [2, 0, 1]
const COMPONENT_STEPS: Array[int] = [-1, 1, -4, 4]
const CORNER_STEPS := [
	0,
	1,
	SAMPLE_SIZE,
	SAMPLE_SIZE + 1,
	SAMPLE_SIZE * SAMPLE_SIZE,
	SAMPLE_SIZE * SAMPLE_SIZE + 1,
	SAMPLE_SIZE * SAMPLE_SIZE + SAMPLE_SIZE,
	SAMPLE_SIZE * SAMPLE_SIZE + SAMPLE_SIZE + 1,
]
const PRESENT_SELF := 13
const FIELD_RADIUS := 2
const DEGENERATE_NORMAL_KEY := -999999
const DISSOLVE_LINK_LIMIT := 9
const DISSOLVE_CREASE_COSINE := 0.9063077870366499
const DISSOLVE_NORMAL_COSINE := 0.9902680687415704
const DISSOLVE_COLOUR_LIMIT := 0.02
const DISSOLVE_PLANAR_LIMIT := 0.2
const DISSOLVE_QUALITY_LIMIT := 0.022
const DISSOLVE_AREA_LIMIT := 0.000001
const FIELD_SIZE := SAMPLE_SIZE + FIELD_RADIUS * 2
const FIELD_PADDING := SAMPLE_PADDING + FIELD_RADIUS
const FIELD_CORNER_STEPS := [
	0,
	1,
	FIELD_SIZE,
	FIELD_SIZE + 1,
	FIELD_SIZE * FIELD_SIZE,
	FIELD_SIZE * FIELD_SIZE + 1,
	FIELD_SIZE * FIELD_SIZE + FIELD_SIZE,
	FIELD_SIZE * FIELD_SIZE + FIELD_SIZE + 1,
]


var source_frame: VoxelFrame
var chunk_location := Vector3i.ZERO
var surface_arrays: Array = []
var atlas: RefCounted
var atlas_size := Vector2i.ZERO
var atlas_albedo := PackedByteArray()
var atlas_orm := PackedByteArray()
var atlas_emission := PackedByteArray()
var geometry_bytes := 0
var enclosed_culled := false
var worker_task_id := -1
var profile := false
var sample_us := 0
var field_us := 0
var cells_us := 0
var cells_seen := 0
var cells_active := 0
var drop_us := 0
var normals_us := 0
var merge_us := 0
var dissolve_us := 0
var atlas_us := 0
var smooth_normals := false
var merge_coplanar := true
var dissolve_limited := true
var dissolve_link_limit := DISSOLVE_LINK_LIMIT
var skip_atlas := false
var skip_normals := false
var vertex_materials := PackedInt32Array()
var material_table := PackedFloat32Array()
var slice_axis := -1
var slice_index := 0
var slice_count := 1
var per_material := false
var hard_boundaries := false
var ignore_materials := false
var trace_native_edges := false
var _pinned_seams: Dictionary = {}
var _dissolve_edge_set: Dictionary = {}
var _triangle_spread := 0.0
var _triangle_quality := 0.0
var _triangle_covers := false

var material_groups: Array = []


func run() -> void:
	var frame := source_frame
	source_frame = null
	var occupancy := PackedByteArray()
	var material_ids := PackedInt32Array()
	var materials := PackedFloat32Array()
	var present := PackedByteArray()
	var occupied := -1
	if frame != null:
		var sample_started := Time.get_ticks_usec() if profile else 0
		var sampled := _sample(frame, chunk_location, slice_axis, slice_index, slice_count)
		if profile:
			sample_us = Time.get_ticks_usec() - sample_started
		occupancy = sampled[0]
		material_ids = sampled[1]
		materials = sampled[2]
		present = sampled[3]
		occupied = sampled[4]
		if ignore_materials:
			material_ids.fill(0)
			materials = VoxelFrame.material(Color.WHITE)
	_build(occupancy, material_ids, materials, present, occupied)


func _sample(frame: VoxelFrame, location: Vector3i, slice_axis: int, slice_index: int, slice_count: int) -> Array:
	var cells := SAMPLE_SIZE * SAMPLE_SIZE * SAMPLE_SIZE
	var occupancy := PackedByteArray()
	occupancy.resize(cells)
	var material_ids := PackedInt32Array()
	material_ids.resize(cells)
	var materials := VoxelFrame.material(Color.TRANSPARENT)
	var material_table := {}
	var sample_origin := location * CHUNK_SIZE - Vector3i.ONE * SAMPLE_PADDING
	var present := PackedByteArray()
	present.resize(27)
	var occupied := 0
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var neighbor_location := location + Vector3i(x, y, z)
				if slice_axis >= 0:
					var first_layer := neighbor_location[slice_axis] * CHUNK_SIZE
					if first_layer + CHUNK_SIZE <= slice_index or first_layer >= slice_index + slice_count:
						continue
				if frame.chunks.has(neighbor_location):
					present[(x + 1) + 3 * ((y + 1) + 3 * (z + 1))] = 1
	var slice_last := slice_index + slice_count
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var neighbor: VoxelFrame.Chunk = frame.chunks.get(location + Vector3i(x, y, z))
				if neighbor == null:
					continue
				var origin_delta := neighbor.origin() - sample_origin
				var x_first := maxi(0, -origin_delta.x)
				var x_last := mini(CHUNK_SIZE, SAMPLE_SIZE - origin_delta.x)
				var y_first := maxi(0, -origin_delta.y)
				var y_last := mini(CHUNK_SIZE, SAMPLE_SIZE - origin_delta.y)
				var z_first := maxi(0, -origin_delta.z)
				var z_last := mini(CHUNK_SIZE, SAMPLE_SIZE - origin_delta.z)
				var rows := neighbor.occupancy_rows()
				var neighbor_materials := neighbor.materials
				var row_ids := {}
				for row in rows.masks.size():
					var mask := rows.masks[row]
					if mask == 0:
						continue
					var local_y := row % CHUNK_SIZE
					var local_z := row / CHUNK_SIZE
					if local_y < y_first or local_y >= y_last or local_z < z_first or local_z >= z_last:
						continue
					var sample_y := origin_delta.y + local_y
					var sample_z := origin_delta.z + local_z
					while mask != 0:
						var local_x := VoxelFrame.Chunk.first_column(mask)
						mask &= mask - 1
						if local_x < x_first or local_x >= x_last:
							continue
						if slice_axis >= 0:
							var local_layer := local_x if slice_axis == 0 else (local_y if slice_axis == 1 else local_z)
							var layer := neighbor.location[slice_axis] * CHUNK_SIZE + local_layer
							if layer < slice_index or layer >= slice_last:
								continue
						var id := neighbor.cell_id_at_slot(row * CHUNK_SIZE + local_x)
						if id == 0:
							continue
						var sample_x := origin_delta.x + local_x
						var index := sample_x + SAMPLE_SIZE * (sample_y + SAMPLE_SIZE * sample_z)
						occupancy[index] = 1
						occupied += 1
						var base := (id - 1) * VoxelFrame.MATERIAL_STRIDE
						var cell_material := neighbor_materials.slice(base, base + VoxelFrame.MATERIAL_STRIDE)
						var material_id: int = row_ids.get(id, 0)
						if material_id == 0:
							material_id = material_table.get(cell_material, 0)
							if material_id == 0:
								material_id = materials.size() / VoxelFrame.MATERIAL_STRIDE
								material_table[cell_material] = material_id
								materials.append_array(cell_material)
							row_ids[id] = material_id
						material_ids[index] = material_id
	return [occupancy, material_ids, materials, present, occupied]


func _build(occupancy: PackedByteArray, material_ids: PackedInt32Array, materials: PackedFloat32Array, present: PackedByteArray, occupied := -1) -> void:
	if present.is_empty() or present[PRESENT_SELF] == 0:
		_set_empty()
		return
	if occupied == 0 or occupied == occupancy.size():
		enclosed_culled = occupied == occupancy.size()
		_set_empty()
		return
	enclosed_culled = false
	_pinned_seams.clear()
	if not _native_surface(occupancy, material_ids, materials, present, occupied):
		push_error("The native marching kernel returned no surface")
		_set_empty()


func _native_surface(occupancy: PackedByteArray, material_ids: PackedInt32Array, materials: PackedFloat32Array, present: PackedByteArray, occupied: int) -> bool:
	if not LVENativeKernels.available():
		return false
	if material_ids.size() != occupancy.size() or present.size() != 27:
		return false
	var started := Time.get_ticks_usec() if profile else 0
	var result: Array = LVENativeKernels.build_marching(
		occupancy, material_ids, materials, present, occupied,
		smooth_normals, merge_coplanar, dissolve_limited, dissolve_link_limit, skip_normals, trace_native_edges
	)
	if result.is_empty():
		return false
	if profile:
		cells_us += Time.get_ticks_usec() - started
	var vertices: PackedVector3Array = result[0]
	var vertex_normals: PackedVector3Array = result[1]
	var vertex_colors: PackedColorArray = result[2]
	var native_indices: PackedInt32Array = result[3]
	var native_materials: PackedInt32Array = result[4]
	var native_table: PackedFloat32Array = result[5]
	if trace_native_edges:
		var native_edges: PackedInt64Array = result[6]
		_dissolve_edge_set.clear()
		for edge: int in native_edges:
			_dissolve_edge_set[edge] = true
	vertex_materials = native_materials
	material_table = native_table
	var atlas_started := Time.get_ticks_usec() if profile else 0
	var uvs := _build_atlas_uvs(native_materials, native_table) if not skip_atlas else PackedVector2Array()
	if profile:
		atlas_us += Time.get_ticks_usec() - atlas_started
	surface_arrays.resize(Mesh.ARRAY_MAX)
	surface_arrays[Mesh.ARRAY_VERTEX] = vertices
	surface_arrays[Mesh.ARRAY_NORMAL] = vertex_normals
	surface_arrays[Mesh.ARRAY_COLOR] = vertex_colors
	surface_arrays[Mesh.ARRAY_INDEX] = native_indices
	surface_arrays[Mesh.ARRAY_TEX_UV] = uvs
	geometry_bytes = vertices.size() * (48 if not uvs.is_empty() else 40) + native_indices.size() * 4
	return true


func _set_empty() -> void:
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
	vertex_materials = PackedInt32Array()
	material_table = PackedFloat32Array()
	merge_us = 0
	dissolve_us = 0


func _build_atlas_uvs(vertex_materials: PackedInt32Array, materials: PackedFloat32Array) -> PackedVector2Array:
	atlas = null
	atlas_size = Vector2i.ZERO
	atlas_albedo = PackedByteArray()
	atlas_orm = PackedByteArray()
	atlas_emission = PackedByteArray()
	if vertex_materials.is_empty():
		return PackedVector2Array()
	var used := {}
	for id: int in vertex_materials:
		used[id] = true
	var ids: Array = used.keys()
	ids.sort()
	var bake := ATLAS.new()
	var checkpoint := func(_index: int) -> bool: return true
	var patch_of := {}
	for id: int in ids:
		var base := id * VoxelFrame.MATERIAL_STRIDE
		var patch: int = bake.add_patch(materials.slice(base, base + VoxelFrame.MATERIAL_STRIDE), Vector2i.ONE, checkpoint)
		if patch < 0:
			return PackedVector2Array()
		patch_of[id] = patch
	if bake.bake(checkpoint) != OK or bake.albedo == null:
		return PackedVector2Array()
	var centre_of := {}
	for id: int in ids:
		var corners: PackedVector2Array = bake.patch_uvs(patch_of[id])
		var centre := (corners[0] + corners[2]) * 0.5
		centre_of[id] = Vector2(centre.x, 1.0 - centre.y)
	var uvs := PackedVector2Array()
	uvs.resize(vertex_materials.size())
	for index in vertex_materials.size():
		uvs[index] = centre_of[vertex_materials[index]]
	atlas = bake
	atlas_size = bake.size
	atlas_albedo = bake.albedo.get_data()
	atlas_orm = bake.orm.get_data()
	atlas_emission = bake.emission.get_data()
	return uvs
	surface_arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array()



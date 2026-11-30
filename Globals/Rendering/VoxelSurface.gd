extends RefCounted


const ATLAS := preload("./VoxelAtlas.gd")
const REGION := preload("./VoxelPlanarRegion.gd")
const PADDED_CHUNK_SIZE := VoxelFrame.CHUNK_SIZE + 2
const CORNER_RANGE := VoxelFrame.CHUNK_SIZE + 1
var arrays: Array = []
var atlas: RefCounted
var error: Error = OK
var cell_materials := {}
var group_count := 0


func run(source_arrays: Array, frame: VoxelFrame, origin := Vector3.ZERO, checkpoint := Callable(), smooth_normals := false) -> void:
	atlas = ATLAS.new()
	error = OK
	var raw := checkpoint
	checkpoint = _latched_checkpoint(checkpoint)
	arrays = _build(source_arrays, frame, origin, atlas, checkpoint, raw, smooth_normals)
	if arrays.is_empty():
		error = ERR_UNAVAILABLE
		return
	error = atlas.bake(checkpoint)
	if error == OK and not _finish_uvs(arrays, atlas, checkpoint):
		arrays = []
		error = ERR_UNAVAILABLE


func run_groups(groups: Dictionary, frame: VoxelFrame, origin := Vector3.ZERO, checkpoint := Callable(), smooth_normals := false, corner_occupancy: Variant = null) -> void:
	atlas = ATLAS.new()
	error = OK
	var raw := checkpoint
	checkpoint = _latched_checkpoint(checkpoint)
	arrays = _finish(groups, frame, origin, atlas, checkpoint, raw, smooth_normals, corner_occupancy)
	if arrays.is_empty():
		error = ERR_UNAVAILABLE
		return
	error = atlas.bake(checkpoint)
	if error == OK and not _finish_uvs(arrays, atlas, checkpoint):
		arrays = []
		error = ERR_UNAVAILABLE


func run_native(padded_colors: PackedColorArray, padded_ids: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array, smooth_normals: bool, checkpoint := Callable()) -> void:
	arrays = []
	error = OK
	group_count = 0
	if not LVENativeKernels.available():
		error = ERR_UNAVAILABLE
		return
	var result: Array = LVENativeKernels.build_surface(padded_colors, padded_ids, materials, occupied_planes, smooth_normals)
	if result.size() != 6 or not (result[0] is PackedVector3Array) or not (result[4] is PackedFloat32Array):
		error = ERR_UNAVAILABLE
		return
	var patch_materials: PackedFloat32Array = result[4]
	if patch_materials.size() % VoxelFrame.MATERIAL_STRIDE != 0:
		error = ERR_UNAVAILABLE
		return
	checkpoint = _latched_checkpoint(checkpoint)
	atlas = ATLAS.new()
	for offset in range(0, patch_materials.size(), VoxelFrame.MATERIAL_STRIDE):
		if atlas.add_patch(patch_materials.slice(offset, offset + VoxelFrame.MATERIAL_STRIDE), Vector2i.ONE, checkpoint) < 0:
			error = ERR_UNAVAILABLE
			return
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = result[0]
	arrays[Mesh.ARRAY_NORMAL] = result[1]
	arrays[Mesh.ARRAY_INDEX] = result[2]
	arrays[Mesh.ARRAY_TEX_UV] = result[3]
	var stats: Variant = result[5]
	if stats is PackedInt32Array and stats.size() == 3:
		group_count = stats[0]
	error = atlas.bake(checkpoint)
	if error == OK and not _finish_uvs(arrays, atlas, checkpoint):
		arrays = []
		error = ERR_UNAVAILABLE


func build_projected(source_arrays: Array, frame: VoxelFrame, shared_atlas: RefCounted, checkpoint := Callable(), smooth_normals := false) -> void:
	atlas = shared_atlas
	error = OK
	var raw := checkpoint
	checkpoint = _latched_checkpoint(checkpoint)
	cell_materials = {}
	arrays = _build(source_arrays, frame, Vector3.ZERO, atlas, checkpoint, raw, smooth_normals, true, cell_materials)
	if arrays.is_empty():
		error = ERR_UNAVAILABLE


static func finish_shared_uvs(target: Array, bake: RefCounted, checkpoint: Callable) -> bool:
	return _finish_uvs(target, bake, checkpoint)


static func merge(source_arrays: Array, checkpoint := Callable()) -> Array:
	var raw := checkpoint
	checkpoint = _latched_checkpoint(checkpoint)
	var bake := ATLAS.new()
	var result := _build(source_arrays, null, Vector3.ZERO, bake, checkpoint, raw, false)
	if result.is_empty() or bake.bake(checkpoint) != OK:
		return []
	if not _finish_uvs(result, bake, checkpoint):
		return []
	return result


static func _latched_checkpoint(checkpoint: Callable) -> Callable:
	var state := {"cancelled": false}
	return func(progress: int) -> bool:
		if not state.cancelled and checkpoint.is_valid():
			state.cancelled = not checkpoint.call(progress)
		return not state.cancelled


static func _build(source_arrays: Array, frame: VoxelFrame, world_origin: Vector3, bake: RefCounted, checkpoint: Callable, raw: Callable, smooth_normals: bool, projected := false, cell_materials = null) -> Array:
	if not checkpoint.call(0):
		return []
	var groups: Variant = _groups_from_arrays(source_arrays, frame, world_origin, checkpoint, smooth_normals, projected, cell_materials)
	if groups == null:
		return []
	return _finish(groups, frame, world_origin, bake, checkpoint, raw, smooth_normals, null, projected)


static func _groups_from_arrays(source_arrays: Array, frame: VoxelFrame, world_origin: Vector3, checkpoint: Callable, smooth_normals: bool, projected := false, cell_materials = null) -> Variant:
	var use_corner_normals := smooth_normals and frame != null
	var groups := {}
	if not source_arrays.is_empty():
		var source_positions: PackedVector3Array = source_arrays[Mesh.ARRAY_VERTEX]
		var source_normals: PackedVector3Array = source_arrays[Mesh.ARRAY_NORMAL]
		var source_indices: PackedInt32Array = source_arrays[Mesh.ARRAY_INDEX]
		for offset in range(0, source_indices.size(), 6):
			if not checkpoint.call(offset / 6):
				return null
			var first := source_indices[offset]
			var origin := source_positions[first]
			var edge_a := source_positions[source_indices[offset + 1]] - origin
			var edge_b := source_positions[source_indices[offset + 2]] - origin
			var normal := -edge_a.cross(edge_b).normalized()
			var axis := normal.abs().max_axis_index()
			var plane := Vector3i(axis, roundi(normal[axis]), roundi(origin[axis] * 2))
			var column_axis := (axis + 1) % 3
			var row_axis := (axis + 2) % 3
			var corners := [0, 2, 1, 4] if plane.y > 0 else [0, 1, 2, 5]
			var width := roundi(source_positions[source_indices[offset + corners[1]]][column_axis] - origin[column_axis])
			var height := roundi(source_positions[source_indices[offset + corners[3]]][row_axis] - origin[row_axis])
			var face_normals := PackedVector3Array()
			for corner: int in corners:
				face_normals.append(source_normals[source_indices[offset + corner]])
			var start := Vector2i(roundi(origin[column_axis] + 0.5), roundi(origin[row_axis] + 0.5))
			var plane_key := [plane]
			var plane_group: Dictionary = {}
			if projected:
				if not groups.has(plane_key):
					groups[plane_key] = {"plane": plane, "cells": {}, "materials": [], "material_ids": {}, "normals": {}}
				plane_group = groups[plane_key]
			var quad_material: PackedFloat32Array
			if frame:
				var anchor := origin + world_origin
				anchor[axis] -= plane.y * 0.5
				anchor[column_axis] += 0.5
				anchor[row_axis] += 0.5
				var anchor_cell := Vector3i(anchor.round())
				var anchor_chunk: VoxelFrame.Chunk = frame.chunks[VoxelFrame.chunk_position(anchor_cell)]
				quad_material = anchor_chunk.get_material(anchor_cell)
			else:
				quad_material = VoxelFrame.material(source_arrays[Mesh.ARRAY_COLOR][first])
			for y in height:
				if not checkpoint.call(offset / 6):
					return null
				for x in width:
					var point := start + Vector2i(x, y)
					var material := quad_material
					if frame and cell_materials != null:
						var sample := origin + world_origin
						sample[axis] -= plane.y * 0.5
						sample[column_axis] += x + 0.5
						sample[row_axis] += y + 0.5
						cell_materials[Vector3i(sample.round())] = material
					if projected:
						var material_id: int = plane_group.material_ids.get(material, -1)
						if material_id < 0:
							material_id = plane_group.materials.size()
							plane_group.materials.append(material)
							plane_group.material_ids[material] = material_id
						plane_group.cells[point] = material_id
						continue
					var key := [plane, material]
					if not groups.has(key):
						groups[key] = {"plane": plane, "material": material, "cells": {}, "normals": {}}
					var group: Dictionary = groups[key]
					group.cells[point] = true
					if not use_corner_normals:
						for corner in 4:
							var corner_offset := Vector2i(1 if corner in [1, 2] else 0, 1 if corner in [2, 3] else 0)
							var uv := Vector2(Vector2i(x, y) + corner_offset) / Vector2(width, height)
							group.normals[point + corner_offset] = _interpolate_normal(face_normals, uv)
	return groups


static func _finish(groups: Dictionary, frame: VoxelFrame, world_origin: Vector3, bake: RefCounted, checkpoint: Callable, raw: Callable, smooth_normals: bool, corner_occupancy: Variant = null, projected := false) -> Array:
	var use_corner_normals := smooth_normals and (frame != null or corner_occupancy != null)
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var patch_ids := PackedInt32Array()
	var protect_started := Time.get_ticks_usec()
	var protected := _protect_groups(groups, checkpoint, raw, projected)
	_profile_add("protect", protect_started)
	if protected.is_empty():
		return []
	var triangulate_started := Time.get_ticks_usec()
	if not _triangulate_groups(groups, protected, checkpoint, raw, projected):
		return []
	_profile_add("triangulate", triangulate_started)
	var vertices := {}
	var corner_cache := {}
	var corner_table := PackedFloat32Array()
	var corner_seen := PackedByteArray()
	var use_corner_table := false
	if use_corner_normals and corner_occupancy != null:
		var corner_count := CORNER_RANGE * CORNER_RANGE * CORNER_RANGE
		corner_table.resize(corner_count * 3)
		corner_seen.resize(corner_count)
		use_corner_table = true
	var vertex_map := PackedInt32Array()
	var vertices_started := Time.get_ticks_usec()
	var native_mode := _native_finish_mode(groups, use_corner_table, use_corner_normals, projected)
	if native_mode > 0:
		var native: Array = _native_finish(groups, bake, corner_occupancy, native_mode == 2)
		if not native.is_empty():
			_profile_add("vertices", vertices_started)
			return native
	var group_index := 0
	for group: Dictionary in groups.values():
		if not checkpoint.call(0):
			return []
		var plane: Vector3i = group.plane
		var patch: int
		if projected:
			patch = group_index
		else:
			patch = bake.add_patch(group.material, Vector2i.ONE, checkpoint)
			if patch < 0:
				return []
		group_index += 1
		var fallback_normal := Vector3.ZERO
		fallback_normal[plane.x] = plane.y
		var flat: bool = not use_corner_normals and group.normals.is_empty()
		var axis0: int = plane.x
		var plane_z := plane.z * 0.5
		var plane_slot := floori(plane.z * 0.5) + 1
		var group_vertices = {} if flat else null
		var second := 2 if plane.y > 0 else 1
		var third := 1 if plane.y > 0 else 2
		for polygon: Dictionary in group.polygons:
			vertex_map.clear()
			for point: Vector2 in polygon.points:
				var dbl := Vector3i.ZERO
				if axis0 == 0:
					dbl.x = plane.z
					dbl.y = roundi(2.0 * point.x - 1.0)
					dbl.z = roundi(2.0 * point.y - 1.0)
				elif axis0 == 1:
					dbl.y = plane.z
					dbl.x = roundi(2.0 * point.y - 1.0)
					dbl.z = roundi(2.0 * point.x - 1.0)
				else:
					dbl.z = plane.z
					dbl.x = roundi(2.0 * point.x - 1.0)
					dbl.y = roundi(2.0 * point.y - 1.0)
				var position := Vector3.ZERO
				if not use_corner_table:
					if axis0 == 0:
						position.x = plane_z
						position.y = point.x - 0.5
						position.z = point.y - 0.5
					elif axis0 == 1:
						position.y = plane_z
						position.x = point.y - 0.5
						position.z = point.x - 0.5
					else:
						position.z = plane_z
						position.x = point.x - 0.5
						position.y = point.y - 0.5
				var normal: Vector3
				if flat:
					normal = fallback_normal
				elif use_corner_table:
					var cx := 0
					var cy := 0
					var cz := 0
					if axis0 == 0:
						cx = plane_slot
						cy = floori(point.x - 0.5) + 1
						cz = floori(point.y - 0.5) + 1
					elif axis0 == 1:
						cx = floori(point.y - 0.5) + 1
						cy = plane_slot
						cz = floori(point.x - 0.5) + 1
					else:
						cx = floori(point.x - 0.5) + 1
						cy = floori(point.y - 0.5) + 1
						cz = plane_slot
					var base := (cz * CORNER_RANGE + cy) * CORNER_RANGE + cx
					if corner_seen[base] == 0:
						var corner_normal := _corner_normal_occupied(Vector3i(cx, cy, cz), corner_occupancy)
						var nb := base * 3
						corner_table[nb] = corner_normal.x
						corner_table[nb + 1] = corner_normal.y
						corner_table[nb + 2] = corner_normal.z
						if corner_normal.is_zero_approx():
							corner_seen[base] = 1
							normal = fallback_normal
						else:
							corner_seen[base] = 2
							normal = corner_normal
					elif corner_seen[base] == 2:
						normal = Vector3(corner_table[base * 3], corner_table[base * 3 + 1], corner_table[base * 3 + 2])
					else:
						normal = fallback_normal
				else:
					normal = _vertex_normal(group, frame, use_corner_normals, point, position, world_origin, fallback_normal, corner_occupancy, corner_cache)
				if flat:
					var existing: int = group_vertices.get(dbl, -1)
					if existing < 0:
						existing = positions.size()
						group_vertices[dbl] = existing
						positions.append(position)
						normals.append(fallback_normal)
						if not projected:
							patch_ids.append(patch)
					vertex_map.append(existing)
				else:
					var key := [dbl, normal, patch]
					var existing: int = vertices.get(key, -1)
					if existing < 0:
						existing = positions.size()
						vertices[key] = existing
						if use_corner_table:
							if axis0 == 0:
								position.x = plane_z
								position.y = point.x - 0.5
								position.z = point.y - 0.5
							elif axis0 == 1:
								position.y = plane_z
								position.x = point.y - 0.5
								position.z = point.x - 0.5
							else:
								position.z = plane_z
								position.x = point.x - 0.5
								position.y = point.y - 0.5
						positions.append(position)
						normals.append(normal)
						if not projected:
							patch_ids.append(patch)
					vertex_map.append(existing)
			var offset := 0
			var index_count: int = polygon.indices.size()
			while offset < index_count:
				indices.append(vertex_map[polygon.indices[offset]])
				indices.append(vertex_map[polygon.indices[offset + second]])
				indices.append(vertex_map[polygon.indices[offset + third]])
				offset += 3
	result[Mesh.ARRAY_VERTEX] = positions
	result[Mesh.ARRAY_NORMAL] = normals
	result[Mesh.ARRAY_INDEX] = indices
	result[Mesh.ARRAY_TEX_UV] = patch_ids
	_profile_add("vertices", vertices_started)
	return result


static func _native_uvs(patch_ids: PackedInt32Array, bake: RefCounted) -> PackedVector2Array:
	if bake == null or not LVENativeKernels.available():
		return PackedVector2Array()
	var patches: Variant = bake.get(&"patches")
	var atlas_size: Variant = bake.get(&"size")
	if not (patches is Array) or not (atlas_size is Vector2i):
		return PackedVector2Array()
	var size_value: Vector2i = atlas_size
	if size_value.x <= 0 or size_value.y <= 0:
		return PackedVector2Array()
	var patch_list: Array = patches
	var patch_data := PackedInt32Array()
	patch_data.resize(patch_list.size() * 4)
	var cursor := 0
	for patch: Dictionary in patch_list:
		var position: Vector2i = patch.position
		var patch_size: Vector2i = patch.size
		patch_data[cursor] = position.x
		patch_data[cursor + 1] = position.y
		patch_data[cursor + 2] = patch_size.x
		patch_data[cursor + 3] = patch_size.y
		cursor += 4
	return LVENativeKernels.assign_uvs(patch_ids, patch_data, size_value.x, size_value.y)


static func _native_finish_mode(groups: Dictionary, use_corner_table: bool, use_corner_normals: bool, projected: bool) -> int:
	if projected or not LVENativeKernels.available():
		return 0
	if use_corner_table:
		return 2
	if use_corner_normals:
		return 0
	for group: Dictionary in groups.values():
		if not group.normals.is_empty():
			return 0
	return 1


static func _native_finish(groups: Dictionary, bake: RefCounted, corner_occupancy: Variant, corner_mode: bool) -> Array:
	var group_data := PackedInt32Array()
	var polygon_data := PackedInt32Array()
	var points := PackedVector2Array()
	var indices := PackedInt32Array()
	var group_index := 0
	for group: Dictionary in groups.values():
		var plane: Vector3i = group.plane
		var patch: int = bake.add_patch(group.material, Vector2i.ONE)
		if patch < 0:
			return []
		group_data.append(plane.x)
		group_data.append(plane.y)
		group_data.append(plane.z)
		group_data.append(patch)
		for polygon: Dictionary in group.polygons:
			var polygon_points: PackedVector2Array = polygon.points
			var polygon_indices: PackedInt32Array = polygon.indices
			polygon_data.append(group_index)
			polygon_data.append(points.size())
			polygon_data.append(polygon_points.size())
			polygon_data.append(indices.size())
			polygon_data.append(polygon_indices.size())
			points.append_array(polygon_points)
			indices.append_array(polygon_indices)
		group_index += 1
	var corner_ids := PackedInt32Array()
	if corner_mode and corner_occupancy is PackedInt32Array:
		corner_ids = corner_occupancy
	var arrays: Array = LVENativeKernels.finish_surface(group_data, polygon_data, points, indices, corner_ids, corner_mode)
	if arrays.size() != 4:
		return []
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = arrays[0]
	result[Mesh.ARRAY_NORMAL] = arrays[1]
	result[Mesh.ARRAY_INDEX] = arrays[2]
	result[Mesh.ARRAY_TEX_UV] = arrays[3]
	return result


static var profile := false


static func _triangulate_task(index: int, context: Dictionary) -> void:
	var group: Dictionary = context["work"][index]
	var polygons: Array = _group_polygons(group, context["protected"][index], context["raw"])
	context["lock"].lock()
	context["results"][index] = polygons
	context["lock"].unlock()


static func _group_polygons(group: Dictionary, protected: Dictionary, raw: Callable) -> Array:
	if not group.unit_loops:
		var native := _native_polygons(group, protected, raw)
		if not native.is_empty():
			return native
	return REGION.triangulate(group.cells, protected, raw, group.raw_loops, group.unit_loops)


static func _native_polygons(group: Dictionary, protected: Dictionary, raw: Callable) -> Array:
	var polygons: Array = []
	if not LVENativeKernels.available():
		return polygons
	if raw.is_valid() and not raw.call(0):
		return polygons
	var cells: Dictionary = group.cells
	if cells.is_empty():
		return polygons
	var cell_points := PackedInt32Array()
	cell_points.resize(cells.size() * 2)
	var cursor := 0
	for cell: Vector2i in cells:
		cell_points[cursor] = cell.x
		cell_points[cursor + 1] = cell.y
		cursor += 2
	var protected_points := PackedInt32Array()
	protected_points.resize(protected.size() * 2)
	cursor = 0
	for point: Vector2i in protected:
		protected_points[cursor] = point.x
		protected_points[cursor + 1] = point.y
		cursor += 2
	var prepared_points := PackedVector2Array()
	var prepared_counts := PackedInt32Array()
	for loop: PackedVector2Array in group.raw_loops:
		prepared_counts.append(loop.size())
		prepared_points.append_array(loop)
	var result: Array = LVENativeKernels.region_polygons(cell_points, protected_points, prepared_points, prepared_counts, group.unit_loops)
	if result.size() != 6:
		return polygons
	if not (result[0] is PackedVector2Array) or not (result[1] is PackedInt32Array):
		return polygons
	if not (result[2] is PackedInt32Array) or not (result[3] is PackedInt32Array):
		return polygons
	if not (result[4] is PackedInt32Array) or not (result[5] is PackedInt32Array):
		return polygons
	var points: PackedVector2Array = result[0]
	var indices: PackedInt32Array = result[1]
	var point_offsets: PackedInt32Array = result[2]
	var point_counts: PackedInt32Array = result[3]
	var index_offsets: PackedInt32Array = result[4]
	var index_counts: PackedInt32Array = result[5]
	if point_offsets.size() != point_counts.size():
		return polygons
	if point_offsets.size() != index_offsets.size() or index_offsets.size() != index_counts.size():
		return polygons
	for polygon_index in point_offsets.size():
		var point_start: int = point_offsets[polygon_index]
		var point_count: int = point_counts[polygon_index]
		var index_start: int = index_offsets[polygon_index]
		var index_count: int = index_counts[polygon_index]
		if point_count <= 0 or point_start < 0 or point_start + point_count > points.size():
			polygons.clear()
			return polygons
		if index_count <= 0 or index_start < 0 or index_start + index_count > indices.size():
			polygons.clear()
			return polygons
		polygons.append({
			"points": points.slice(point_start, point_start + point_count),
			"indices": indices.slice(index_start, index_start + index_count),
		})
	return polygons


static func _profile_add(key: String, started: int) -> void:
	if profile:
		print("MEASURE surface_stage: %s_ms=%d" % [key, (Time.get_ticks_usec() - started) / 1000])


static func _group_loops(cells: Dictionary, raw: Callable) -> Array[PackedVector2Array]:
	var native := _native_loops(cells)
	if not native.is_empty():
		return native
	return REGION.raw_loops(cells, raw)


static func _native_loops(cells: Dictionary) -> Array[PackedVector2Array]:
	var loops: Array[PackedVector2Array] = []
	if not LVENativeKernels.available():
		return loops
	var points := PackedInt32Array()
	points.resize(cells.size() * 2)
	var cursor := 0
	for cell: Vector2i in cells:
		points[cursor] = cell.x
		points[cursor + 1] = cell.y
		cursor += 2
	var result: Array = LVENativeKernels.planar_loops(points)
	if result.size() != 2:
		return loops
	if not (result[0] is PackedVector2Array) or not (result[1] is PackedInt32Array):
		return loops
	var flat: PackedVector2Array = result[0]
	var counts: PackedInt32Array = result[1]
	var offset := 0
	for count: int in counts:
		if count <= 0 or offset + count > flat.size():
			loops.clear()
			return loops
		loops.append(flat.slice(offset, offset + count))
		offset += count
	if offset != flat.size():
		loops.clear()
	return loops


static func _protect_task(index: int, context: Dictionary) -> void:
	var group: Dictionary = context["work"][index]
	var plane: Vector3i = group.plane
	var axis0: int = plane.x
	var loops: Array = _group_loops(group.cells, context["raw"])
	var turns := 0
	var positions := {}
	for loop: PackedVector2Array in loops:
		var size := loop.size()
		if size > 0:
			var previous: Vector2 = loop[size - 1]
			for point_index in size:
				var point: Vector2 = loop[point_index]
				var next: Vector2
				if point_index + 1 < size:
					next = loop[point_index + 1]
				else:
					next = loop[0]
				if (point - previous).cross(next - point) != 0.0:
					turns += 1
					var dbl := Vector3i.ZERO
					if axis0 == 0:
						dbl.x = plane.z
						dbl.y = roundi(2.0 * point.x - 1.0)
						dbl.z = roundi(2.0 * point.y - 1.0)
					elif axis0 == 1:
						dbl.y = plane.z
						dbl.x = roundi(2.0 * point.y - 1.0)
						dbl.z = roundi(2.0 * point.x - 1.0)
					else:
						dbl.z = plane.z
						dbl.x = roundi(2.0 * point.x - 1.0)
						dbl.y = roundi(2.0 * point.y - 1.0)
					positions[dbl] = true
				previous = point
	context["lock"].lock()
	context["results"][index] = [loops, turns, positions]
	context["lock"].unlock()


static func _protect_groups(groups: Dictionary, checkpoint: Callable, raw: Callable, parallel := false) -> Dictionary:
	var protected_positions := {}
	var protected_planes := {}
	var uses_planes := false
	var work: Array = groups.values()
	var context := {"work": work, "raw": raw, "results": {}, "lock": Mutex.new()}
	if not checkpoint.call(0):
		return {}
	if work.size() > 1 and not profile and parallel:
		var task_group := WorkerThreadPool.add_group_task(_protect_task.bind(context), work.size(), -1, false, "protect planes")
		WorkerThreadPool.wait_for_group_task_completion(task_group)
	else:
		for index in work.size():
			_protect_task(index, context)
	for index in work.size():
		if not checkpoint.call(0):
			return {}
		var group: Dictionary = work[index]
		var result: Array = context["results"][index]
		group.raw_loops = result[0]
		group.unit_loops = int(result[1]) == group.cells.size() * 4
		protected_planes[group.plane] = {}
		var positions: Dictionary = result[2]
		for dbl: Vector3i in positions:
			protected_positions[dbl] = true
		if not group.unit_loops:
			uses_planes = true
	if uses_planes:
		_protect(protected_positions, protected_planes)
	return {"positions": protected_positions, "planes": protected_planes}


static func _triangulate_groups(groups: Dictionary, protected: Dictionary, checkpoint: Callable, raw: Callable, parallel := false) -> bool:
	var protected_positions: Dictionary = protected.positions
	var protected_planes: Dictionary = protected.planes
	while true:
		var added := {}
		var work: Array = groups.values()
		var work_protected: Array = []
		for group: Dictionary in work:
			work_protected.append(protected_planes[group.plane])
		var context := {"work": work, "protected": work_protected, "raw": raw, "results": {}, "lock": Mutex.new()}
		if work.size() > 1 and not profile and parallel:
			var task_group := WorkerThreadPool.add_group_task(_triangulate_task.bind(context), work.size(), -1, false, "triangulate planes")
			WorkerThreadPool.wait_for_group_task_completion(task_group)
		else:
			for index in work.size():
				if profile:
					var group_started := Time.get_ticks_usec()
					_triangulate_task(index, context)
					var group: Dictionary = work[index]
					print("MEASURE surface_group: cells=%d polygons=%d ms=%d" % [group.cells.size(), context["results"][index].size(), (Time.get_ticks_usec() - group_started) / 1000])
				else:
					_triangulate_task(index, context)
		for index in work.size():
			var group: Dictionary = work[index]
			if not checkpoint.call(0):
				return false
			group.polygons = context["results"][index]
			if group.polygons.is_empty():
				return false
			if not group.unit_loops:
				var grp_axis0: int = group.plane.x
				var grp_axis1: int = (group.plane.x + 1) % 3
				var grp_axis2: int = (group.plane.x + 2) % 3
				var grp_plane_z: int = group.plane.z
				for polygon: Dictionary in group.polygons:
					for point: Vector2 in polygon.points:
						var corner := Vector3i.ZERO
						corner[grp_axis0] = grp_plane_z
						corner[grp_axis1] = roundi(2.0 * point.x - 1.0)
						corner[grp_axis2] = roundi(2.0 * point.y - 1.0)
						if not protected_positions.has(corner):
							protected_positions[corner] = true
							added[corner] = true
		if added.is_empty():
			break
		_protect(added, protected_planes)
	return true


static func _vertex_normal(group: Dictionary, frame: VoxelFrame, use_corner_normals: bool, point: Vector2, local_position: Vector3, world_origin: Vector3, fallback_normal: Vector3, corner_occupancy: Variant, corner_cache: Dictionary) -> Vector3:
	if not use_corner_normals:
		var flat: Vector3 = group.normals.get(Vector2i(point), fallback_normal)
		return fallback_normal if flat.is_zero_approx() else flat
	var corner: Vector3i
	var cached: Variant
	if corner_occupancy != null:
		corner = Vector3i(floori(local_position.x), floori(local_position.y), floori(local_position.z)) + Vector3i.ONE
		cached = corner_cache.get(corner, null)
		if cached == null:
			cached = _corner_normal_occupied(corner, corner_occupancy)
			corner_cache[corner] = cached
	else:
		var world_position := local_position + world_origin
		corner = Vector3i(floori(world_position.x), floori(world_position.y), floori(world_position.z))
		cached = corner_cache.get(corner, null)
		if cached == null:
			cached = _corner_normal(frame, world_position)
			corner_cache[corner] = cached
	var normal: Vector3 = cached
	return fallback_normal if normal.is_zero_approx() else normal


static func _corner_normal(frame: VoxelFrame, world_position: Vector3) -> Vector3:
	var base := Vector3i(floori(world_position.x), floori(world_position.y), floori(world_position.z))
	var nx := 0.0
	var ny := 0.0
	var nz := 0.0
	for z in 2:
		for y in 2:
			for x in 2:
				if frame.has(base + Vector3i(x, y, z)):
					nx += 0.5 - x
					ny += 0.5 - y
					nz += 0.5 - z
	return Vector3(nx, ny, nz).normalized()


static func _corner_normal_occupied(padded_corner: Vector3i, padded_occupancy: PackedInt32Array) -> Vector3:
	var nx := 0.0
	var ny := 0.0
	var nz := 0.0
	var base := padded_corner.x + PADDED_CHUNK_SIZE * (padded_corner.y + PADDED_CHUNK_SIZE * padded_corner.z)
	var s2 := PADDED_CHUNK_SIZE * PADDED_CHUNK_SIZE
	for z in 2:
		var idx_z := s2 * z
		for y in 2:
			var idx_y := PADDED_CHUNK_SIZE * y
			for x in 2:
				if padded_occupancy[base + x + idx_y + idx_z] != 0:
					nx += 0.5 - x
					ny += 0.5 - y
					nz += 0.5 - z
	return Vector3(nx, ny, nz).normalized()


static func _protect(positions: Dictionary, planes: Dictionary) -> void:
	for point: Vector3i in positions:
		var px := point.x
		var py := point.y
		var pz := point.z
		for sign_value in [-1, 1]:
			var plane := Vector3i(0, sign_value, px)
			if planes.has(plane):
				planes[plane][Vector2i((py + 1) / 2, (pz + 1) / 2)] = true
		for sign_value in [-1, 1]:
			var plane := Vector3i(1, sign_value, py)
			if planes.has(plane):
				planes[plane][Vector2i((pz + 1) / 2, (px + 1) / 2)] = true
		for sign_value in [-1, 1]:
			var plane := Vector3i(2, sign_value, pz)
			if planes.has(plane):
				planes[plane][Vector2i((px + 1) / 2, (py + 1) / 2)] = true


static func _position(plane: Vector3i, point: Vector2) -> Vector3:
	var position := Vector3.ZERO
	position[plane.x] = plane.z * 0.5
	position[(plane.x + 1) % 3] = point.x - 0.5
	position[(plane.x + 2) % 3] = point.y - 0.5
	return position


static func _interpolate_normal(normals: PackedVector3Array, uv: Vector2) -> Vector3:
	if uv.y <= uv.x:
		return (normals[0] * (1.0 - uv.x) + normals[1] * (uv.x - uv.y) + normals[2] * uv.y).normalized()
	return (normals[0] * (1.0 - uv.y) + normals[2] * uv.x + normals[3] * (uv.y - uv.x)).normalized()


static func _finish_uvs(target: Array, bake: RefCounted, checkpoint: Callable) -> bool:
	var patch_ids: PackedInt32Array = target[Mesh.ARRAY_TEX_UV]
	var local_uvs := PackedVector2Array()
	var candidate: Variant = target[Mesh.ARRAY_TEX_UV2]
	if candidate is PackedVector2Array and candidate.size() == patch_ids.size():
		local_uvs = candidate
	var uses_local := not local_uvs.is_empty()
	if not uses_local:
		var native: PackedVector2Array = _native_uvs(patch_ids, bake)
		if native.size() == patch_ids.size():
			target[Mesh.ARRAY_TEX_UV] = native
			target[Mesh.ARRAY_TEX_UV2] = null
			return true
	var uvs := PackedVector2Array()
	var samples := {}
	for index in patch_ids.size():
		if uvs.size() % 4096 == 0 and not checkpoint.call(uvs.size()):
			return false
		var patch: int = patch_ids[index]
		if not samples.has(patch):
			samples[patch] = bake.patch_uvs(patch)
		if uses_local:
			var corners: PackedVector2Array = samples[patch]
			var origin := corners[0]
			var extent := corners[2] - corners[0]
			var uv := origin + local_uvs[index] * extent
			uvs.append(Vector2(uv.x, 1.0 - uv.y))
		else:
			var centre: PackedVector2Array = samples[patch]
			var uv := (centre[0] + centre[2]) * 0.5
			uvs.append(Vector2(uv.x, 1.0 - uv.y))
	target[Mesh.ARRAY_TEX_UV] = uvs
	target[Mesh.ARRAY_TEX_UV2] = null
	return true

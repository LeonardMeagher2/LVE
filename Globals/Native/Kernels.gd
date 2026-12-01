class_name LVENativeKernels
extends RefCounted


const NATIVE_SINGLETON := &"LVENative"
const REQUIRED_VERSION := 19

static var _reported_missing := false
static var _availability_checked := false
static var _available := false


static func available() -> bool:
	if _availability_checked:
		return _available
	_availability_checked = true
	if not Engine.has_singleton(NATIVE_SINGLETON):
		return false
	var version := int(Engine.get_singleton(NATIVE_SINGLETON).call("native_version"))
	_available = version >= REQUIRED_VERSION
	if not _available:
		push_error("The LVENative extension reports version %d. Version %d or newer is required. Build it in native/ with `scons` and reopen the project." % [version, REQUIRED_VERSION])
	return _available


static func probe() -> int:
	if not Engine.has_singleton(NATIVE_SINGLETON):
		_report_missing()
		return -1
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("native_version")
	return int(result)


static func count_values(values: PackedInt32Array) -> int:
	if not available():
		_report_missing()
		return -1
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("count_values", values)
	return int(result)


static func build_greedy(padded_colors: PackedColorArray, padded_ids: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array, smooth_normals: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("build_greedy", padded_colors, padded_ids, materials, occupied_planes, smooth_normals)
	if result is Array:
		return result
	return []


static func build_snapshot(offsets: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, chunk_materials: Array, origin_chunk: Vector3i, slice_axis: int, slice_index: int, slice_count: int, count_reads: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("build_snapshot", offsets, grids, sparse_slots, sparse_values, chunk_materials, origin_chunk, slice_axis, slice_index, slice_count, count_reads)
	if result is Array:
		return result
	return []


static func finish_surface(groups: PackedInt32Array, polygons: PackedInt32Array, points: PackedVector2Array, indices: PackedInt32Array, corner_ids: PackedInt32Array, corner_mode: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("finish_surface", groups, polygons, points, indices, corner_ids, corner_mode)
	if result is Array:
		return result
	return []


static func assign_uvs(patch_ids: PackedInt32Array, patch_data: PackedInt32Array, atlas_width: int, atlas_height: int) -> PackedVector2Array:
	if not available():
		_report_missing()
		return PackedVector2Array()
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("assign_uvs", patch_ids, patch_data, atlas_width, atlas_height)
	if result is PackedVector2Array:
		return result
	return PackedVector2Array()


static func planar_loops(points: PackedInt32Array) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("planar_loops", points)
	if result is Array:
		return result
	return []


static func region_polygons(cells: PackedInt32Array, protected_points: PackedInt32Array, prepared_points: PackedVector2Array, prepared_counts: PackedInt32Array, prepared_units: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("region_polygons", cells, protected_points, prepared_points, prepared_counts, prepared_units)
	if result is Array:
		return result
	return []


static func build_surface(padded_colors: PackedColorArray, padded_ids: PackedInt32Array, materials: PackedFloat32Array, occupied_planes: PackedInt32Array, smooth_normals: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("build_surface", padded_colors, padded_ids, materials, occupied_planes, smooth_normals)
	if result is Array:
		return result
	return []


static func build_marching(occupancy: PackedByteArray, material_ids: PackedInt32Array, materials: PackedFloat32Array, present: PackedByteArray, occupied: int, smooth_normals: bool, merge_coplanar: bool, dissolve_limited: bool, dissolve_link_limit: int, skip_normals: bool, collect_dissolve_edges: bool) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("build_marching", occupancy, material_ids, materials, present, occupied, smooth_normals, merge_coplanar, dissolve_limited, dissolve_link_limit, skip_normals, collect_dissolve_edges)
	if result is Array:
		return result
	return []


static func build_outline(locations: PackedInt32Array, grids: Array, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("build_outline", locations, grids, cancel)
	if result is Array:
		return result
	return []


static func ray_voxel(origin: Vector3, direction: Vector3, bounds: AABB, locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, slice_axis: int, slice_first: int, slice_count: int) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("ray_voxel", origin, direction, bounds, locations, grids, sparse_slots, sparse_values, slice_axis, slice_first, slice_count)
	if result is Array:
		return result
	return []


static func search_region(locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, materials: Array, seed: Vector3i, target: PackedFloat32Array, connected: bool, slice_axis: int, slice_first: int, slice_count: int, mask: PackedInt32Array, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("search_region", locations, grids, sparse_slots, sparse_values, materials, seed, target, connected, slice_axis, slice_first, slice_count, mask, cancel)
	if result is Array:
		return result
	return []


static func spray_candidates(center: Vector3i, size: int, min_chunk: Vector3i, max_chunk: Vector3i, row_masks: Array, selection_masks: Array, use_selection: bool, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("spray_candidates", center, size, min_chunk, max_chunk, row_masks, selection_masks, use_selection, cancel)
	if result is Array:
		return result
	return []


static func terrain_surface_along(locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, point: Vector3, normal: Vector3, direction: Vector3, depth: int) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_surface_along", locations, grids, sparse_slots, sparse_values, point, normal, direction, depth)
	if result is Array:
		return result
	return []


static func terrain_surface_batch(locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, points: PackedVector3Array, normal: Vector3, direction: Vector3, depth: int) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_surface_batch", locations, grids, sparse_slots, sparse_values, points, normal, direction, depth)
	if result is Array:
		return result
	return []


static func terrain_smooth_fields(offsets: PackedInt32Array, weights: PackedFloat64Array, bases: PackedInt32Array, selection: PackedInt32Array, slice_axis: int, slice_index: int, slice_count: int, bounded_axes: int, bounds_min: Vector3i, bounds_max: Vector3i, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_smooth_fields", offsets, weights, bases, selection, slice_axis, slice_index, slice_count, bounded_axes, bounds_min, bounds_max, cancel)
	if result is Array:
		return result
	return []


static func terrain_sample_map(locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, center_point: Vector3, base_tangent_u: Vector3, base_tangent_v: Vector3, field_centers: PackedFloat32Array, field_origins: PackedFloat32Array, field_normals: PackedFloat32Array, field_tangent_u: PackedFloat32Array, field_tangent_v: PackedFloat32Array, field_directions: PackedFloat32Array, field_masks: PackedInt32Array, disk_u: PackedInt32Array, disk_v: PackedInt32Array, disk_weights: PackedFloat64Array, known_anchors: PackedInt32Array, known_surfaces: PackedInt32Array, known_keys: PackedInt32Array, known_key_surfaces: PackedInt32Array, base_keys: PackedInt32Array, base_values: PackedInt32Array, none_cell: Vector3i, origin_twice: Vector3i, floor_axis: int, floor_cell: int, depth: int, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_sample_map", locations, grids, sparse_slots, sparse_values, center_point, base_tangent_u, base_tangent_v, field_centers, field_origins, field_normals, field_tangent_u, field_tangent_v, field_directions, field_masks, disk_u, disk_v, disk_weights, known_anchors, known_surfaces, known_keys, known_key_surfaces, base_keys, base_values, none_cell, origin_twice, floor_axis, floor_cell, depth, cancel)
	if result is Array:
		return result
	return []


static func terrain_collect_steps(anchors: PackedInt32Array, surfaces: PackedInt32Array, points: PackedFloat32Array, normals: PackedFloat32Array, planes: PackedFloat32Array, seeds: PackedInt32Array, weights: PackedFloat64Array, group_by_column: bool, strength: int, none_cell: Vector3i) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_collect_steps", anchors, surfaces, points, normals, planes, seeds, weights, group_by_column, strength, none_cell)
	if result is Array:
		return result
	return []


static func terrain_build_steps(locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, anchors: PackedInt32Array, surfaces: PackedInt32Array, seeds: PackedInt32Array, normals: PackedFloat32Array, steps: PackedInt32Array, selection: PackedInt32Array, slice_axis: int, slice_index: int, slice_count: int, bounded_axes: int, bounds_min: Vector3i, bounds_max: Vector3i, add: bool, none_cell: Vector3i, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("terrain_build_steps", locations, grids, sparse_slots, sparse_values, anchors, surfaces, seeds, normals, steps, selection, slice_axis, slice_index, slice_count, bounded_axes, bounds_min, bounds_max, add, none_cell, cancel)
	if result is Array:
		return result
	return []


static func dissolve_surface(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, link_limit: int, crease_cosine: float, normal_cosine: float) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("dissolve_surface", positions, normals, colors, materials, indices, link_limit, crease_cosine, normal_cosine)
	if result is Array:
		return result
	return []


static func merge_planar_regions(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, cosine: float, plane_limit: float) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("merge_planar_regions", positions, normals, colors, materials, indices, cosine, plane_limit)
	if result is Array:
		return result
	return []


static func dissolve_collinear(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, iterations: int, crease_cosine: float) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("dissolve_collinear", positions, normals, colors, materials, indices, iterations, crease_cosine)
	if result is Array:
		return result
	return []


static func dissolve_coplanar(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, cosine: float, iterations: int) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("dissolve_coplanar", positions, normals, colors, materials, indices, cosine, iterations)
	if result is Array:
		return result
	return []


static func gif_lzw_encode(indices: PackedByteArray, min_code_size: int) -> PackedByteArray:
	if not available():
		_report_missing()
		return PackedByteArray()
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("gif_lzw_encode", indices, min_code_size)
	if result is PackedByteArray:
		return result
	return PackedByteArray()


static func gif_index_image(rgba: PackedByteArray, width: int, height: int, palette: PackedInt32Array, alpha_threshold: int) -> PackedByteArray:
	if not available():
		_report_missing()
		return PackedByteArray()
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("gif_index_image", rgba, width, height, palette, alpha_threshold)
	if result is PackedByteArray:
		return result
	return PackedByteArray()


static func apply_change_set(grid: PackedInt32Array, sparse_slots: PackedInt32Array, sparse_values: PackedInt32Array, materials: PackedFloat32Array, occupied: int, shared: bool, bounds_min: Vector3i, bounds_max: Vector3i, bounds_dirty: bool, incoming_slots: PackedInt32Array, incoming_ids: PackedInt32Array, set_materials: PackedFloat32Array, uniform_material: PackedFloat32Array) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("apply_change_set", grid, sparse_slots, sparse_values, materials, occupied, shared, bounds_min, bounds_max, bounds_dirty, incoming_slots, incoming_ids, set_materials, uniform_material)
	if result is Array:
		return result
	return []


static func expand_offsets(offsets: PackedInt32Array, centers: PackedInt32Array, offset_ids: PackedInt32Array, uniform_id: int, materials: PackedFloat32Array, existing_only: bool, locations: PackedInt32Array, grids: Array, sparse_slots: Array, sparse_values: Array, cancel: Callable) -> Array:
	if not available():
		_report_missing()
		return []
	var native: Object = Engine.get_singleton(NATIVE_SINGLETON)
	var result: Variant = native.call("expand_offsets", offsets, centers, offset_ids, uniform_id, materials, existing_only, locations, grids, sparse_slots, sparse_values, cancel)
	if result is Array:
		return result
	return []


static func _report_missing() -> void:
	if _reported_missing:
		return
	_reported_missing = true
	push_warning("The LVENative extension is not loaded. Build it with `scons` in native/ and reopen the project.")

class_name TerrainPreview
extends RefCounted


const CANCEL_CHECKPOINT := 16
const VoxelFalloff := preload("res://Globals/State/Tools/VoxelFalloff.gd")


class SurfaceCache extends RefCounted:
	var surfaces := {}
	var records := PackedInt32Array()
	var offsets := {}

	func set_surface(key: Vector3i, surface: Vector3i) -> void:
		surfaces[key] = surface
		var offset: int = offsets.get(key, -1)
		if offset >= 0:
			records[offset + 3] = surface.x
			records[offset + 4] = surface.y
			records[offset + 5] = surface.z
			return
		offsets[key] = records.size()
		_append(key, surface)

	func first_surface(key: Vector3i, surface: Vector3i) -> Vector3i:
		if surfaces.has(key):
			return surfaces[key]
		set_surface(key, surface)
		return surface

	func clear() -> void:
		surfaces = {}
		records = PackedInt32Array()
		offsets = {}

	func duplicated() -> SurfaceCache:
		var copy := SurfaceCache.new()
		copy.surfaces = surfaces.duplicate()
		copy.records = records.duplicate()
		copy.offsets = offsets.duplicate()
		return copy

	func packed() -> PackedInt32Array:
		if records.size() == surfaces.size() * 6:
			return records
		records = PackedInt32Array()
		offsets = {}
		for key: Vector3i in surfaces:
			var surface: Vector3i = surfaces[key]
			offsets[key] = records.size()
			_append(key, surface)
		return records

	func _append(key: Vector3i, surface: Vector3i) -> void:
		records.append(key.x)
		records.append(key.y)
		records.append(key.z)
		records.append(surface.x)
		records.append(surface.y)
		records.append(surface.z)

	static func of(source: Variant) -> SurfaceCache:
		if source is SurfaceCache:
			return source
		var cache := SurfaceCache.new()
		if source is Dictionary:
			cache.surfaces = source
		return cache


static func depth_for(radius: int) -> int:
	return footprint_depth(radius)


static func footprint_depth(size: int) -> int:
	return TerrainGeometry.read_depth(size)


static func masks_for(context: VoxelFrame.EditContext) -> Array:
	var masks := []
	if context == null:
		masks.append(0)
		return masks
	for mask in 8:
		if (mask & ~context.axes) == 0:
			masks.append(mask)
	return masks


static func compute_sample_map(frame: VoxelFrame, terrain_frame: TerrainFrame, center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, depth: int, known: Dictionary = {}, job: VoxelFrame.EditJob = null, query: TerrainQueryContext = null, base_known: Variant = null, floor_axis := 1, floor_cell := 0, known_columns: Variant = null) -> Dictionary:
	var bases := SurfaceCache.of(base_known)
	var columns := SurfaceCache.of(known_columns)
	if query == null:
		var native: Variant = _native_sample_map(frame, terrain_frame, center_point, radius, falloff, context, depth, known, job, bases, floor_axis, floor_cell, columns)
		if native is Dictionary:
			return native
	return _sample_map_body(frame, terrain_frame, center_point, radius, falloff, context, depth, known, job, query, bases.surfaces, floor_axis, floor_cell, columns.surfaces)


static func _sample_map_body(frame: VoxelFrame, terrain_frame: TerrainFrame, center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, depth: int, known: Dictionary, job: VoxelFrame.EditJob, query: TerrainQueryContext, base_known: Dictionary, floor_axis: int, floor_cell: int, known_columns: Dictionary) -> Dictionary:
	var masks := masks_for(context)
	var candidates := []
	var completed := 0
	var mask_normals: Array = []
	var mask_points: Array = []
	var mask_records: Array = []
	var all_points := PackedVector3Array()
	for mask in masks:
		var reflected := terrain_frame.reflected(context, mask)
		var center := center_point if mask == 0 else TerrainFrame.mirror_point(center_point, context, mask)
		var request_points := PackedVector3Array()
		var request_records := PackedInt32Array()
		for entry in TerrainGeometry.disk_offsets(radius):
			var weight := VoxelFalloff.weight_at(entry["distance"], float(radius), falloff, TerrainGeometry.disk_inner(radius))
			if weight <= 0.0:
				continue
			var point: Vector3 = center + float(entry["u"]) * reflected.tangent_u + float(entry["v"]) * reflected.tangent_v
			var base_point: Vector3 = center_point + float(entry["u"]) * terrain_frame.tangent_u + float(entry["v"]) * terrain_frame.tangent_v
			var anchor := TerrainGeometry.cell_at(base_point) if mask == 0 else context.reflect(TerrainGeometry.cell_at(base_point), mask)
			var seed0 := TerrainGeometry.cell_at(base_point)
			seed0[floor_axis] = floor_cell
			var seed := seed0 if mask == 0 else context.reflect(seed0, mask)
			var base_key := TerrainGeometry.column_key(anchor, reflected.normal)
			var tracked := known.has(anchor) or known_columns.has(base_key)
			var surface := VoxelPicking.NONE
			if known.has(anchor):
				surface = known[anchor]
			elif known_columns.has(base_key):
				surface = known_columns[base_key]
			else:
				request_points.append(point)
				request_records.append(candidates.size())
				all_points.append(point)
			candidates.append({
				"anchor": anchor,
				"point": point,
				"normal": reflected.normal,
				"plane_origin": reflected.origin,
				"weight": weight,
				"surface": surface,
				"base_surface": VoxelPicking.NONE,
				"seed": seed,
				"claim": anchor,
				"tracked": tracked,
				"base_key": base_key,
			})
			completed += 1
			if job != null and completed % CANCEL_CHECKPOINT == 0 and not job.checkpoint(completed):
				return {}
		mask_normals.append(reflected.normal)
		mask_points.append(request_points)
		mask_records.append(request_records)
	if job != null and not job.checkpoint(completed):
		return {}
	if not all_points.is_empty():
		var view := TerrainGeometry.surface_view_for_points(frame, all_points, depth)
		for index in masks.size():
			var request_points: PackedVector3Array = mask_points[index]
			if request_points.is_empty():
				continue
			var normal: Vector3 = mask_normals[index]
			var indices: PackedInt32Array = mask_records[index]
			var records := TerrainGeometry.surface_batch(view, request_points, normal, depth)
			if records.size() == request_points.size() * 4:
				for point_index in request_points.size():
					var record := point_index * 4
					if records[record] == 0:
						continue
					candidates[indices[point_index]]["surface"] = Vector3i(records[record + 1], records[record + 2], records[record + 3])
			else:
				for point_index in request_points.size():
					candidates[indices[point_index]]["surface"] = TerrainGeometry.surface_along_view(view, frame, request_points[point_index], normal, depth, query)
	for candidate: Dictionary in candidates:
		var surface: Vector3i = candidate["surface"]
		if surface != VoxelPicking.NONE and not bool(candidate["tracked"]):
			if TerrainGeometry.is_occupied(frame, {}, TerrainGeometry.next_cell(surface, candidate["normal"])):
				surface = VoxelPicking.NONE
				candidate["surface"] = surface
		var base_key: Vector3i = candidate["base_key"]
		var base: Vector3i
		if base_known.has(base_key):
			base = base_known[base_key]
		else:
			base = surface
			base_known[base_key] = base
		candidate["base_surface"] = base
		candidate["claim"] = surface if surface != VoxelPicking.NONE else candidate["anchor"]
	return TerrainGeometry.resolve_samples(candidates)


static func _append_vector(array: PackedFloat32Array, vector: Vector3) -> void:
	array.append(vector.x)
	array.append(vector.y)
	array.append(vector.z)


static func _append_cell(array: PackedInt32Array, cell: Vector3i) -> void:
	array.append(cell.x)
	array.append(cell.y)
	array.append(cell.z)


static func _native_sample_map(frame: VoxelFrame, terrain_frame: TerrainFrame, center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, depth: int, known: Dictionary, job: VoxelFrame.EditJob, base_known: Variant, floor_axis: int, floor_cell: int, known_columns: Variant) -> Variant:
	if terrain_frame == null or not LVENativeKernels.available():
		return null
	var bases := SurfaceCache.of(base_known)
	var columns := SurfaceCache.of(known_columns)
	var origin_twice := context.origin_twice if context != null else Vector3i.ZERO
	var fields := PackedFloat32Array()
	var field_masks := PackedInt32Array()
	var low := center_point
	var high := center_point
	for mask in masks_for(context):
		var reflected := terrain_frame.reflected(context, mask)
		var center := center_point if mask == 0 else TerrainFrame.mirror_point(center_point, context, mask)
		_append_vector(fields, center)
		_append_vector(fields, reflected.origin)
		_append_vector(fields, reflected.normal)
		_append_vector(fields, reflected.tangent_u)
		_append_vector(fields, reflected.tangent_v)
		_append_vector(fields, reflected.normal.normalized())
		field_masks.append(mask)
		low = Vector3(minf(low.x, center.x), minf(low.y, center.y), minf(low.z, center.z))
		high = Vector3(maxf(high.x, center.x), maxf(high.y, center.y), maxf(high.z, center.z))
	var span := TerrainGeometry.read_margin(maxi(radius, 1), depth)
	var view := TerrainGeometry.surface_view(
		frame,
		Vector3i(floori(low.x) - span, floori(low.y) - span, floori(low.z) - span),
		Vector3i(floori(high.x) + span, floori(high.y) + span, floori(high.z) + span))
	var disk := _weighted_disk(maxi(radius, 1), falloff)
	var disk_u: PackedInt32Array = disk[0]
	var disk_v: PackedInt32Array = disk[1]
	var disk_weights: PackedFloat64Array = disk[2]
	var known_records := PackedInt32Array()
	for anchor: Vector3i in known:
		var surface: Vector3i = known[anchor]
		_append_cell(known_records, anchor)
		_append_cell(known_records, surface)
	var known_key_records := columns.packed()
	var base_records := bases.packed()
	var cancel := Callable(job, "checkpoint") if job != null else Callable()
	var native_result: Array = LVENativeKernels.terrain_sample_map(
		view[0], view[1], view[2], view[3], center_point,
		terrain_frame.tangent_u, terrain_frame.tangent_v,
		fields, field_masks,
		disk_u, disk_v, disk_weights,
		known_records, known_key_records, base_records,
		VoxelPicking.NONE, origin_twice, floor_axis, floor_cell, maxi(depth, 0), cancel)
	if native_result.size() != 13:
		return null
	if int(native_result[0]) == 0:
		return {}
	var anchors: PackedInt32Array = native_result[1]
	var surfaces: PackedInt32Array = native_result[2]
	var base_surfaces: PackedInt32Array = native_result[3]
	var seeds: PackedInt32Array = native_result[4]
	var claims: PackedInt32Array = native_result[5]
	var keys: PackedInt32Array = native_result[6]
	var points: PackedFloat32Array = native_result[7]
	var normals: PackedFloat32Array = native_result[8]
	var planes: PackedFloat32Array = native_result[9]
	var weights: PackedFloat64Array = native_result[10]
	var tracked: PackedByteArray = native_result[11]
	var new_bases: PackedInt32Array = native_result[12]
	var count := anchors.size() / 3
	var samples := {}
	for index in count:
		var cursor := index * 3
		var anchor := Vector3i(anchors[cursor], anchors[cursor + 1], anchors[cursor + 2])
		samples[anchor] = {
			"anchor": anchor,
			"point": Vector3(points[cursor], points[cursor + 1], points[cursor + 2]),
			"normal": Vector3(normals[cursor], normals[cursor + 1], normals[cursor + 2]),
			"plane_origin": Vector3(planes[cursor], planes[cursor + 1], planes[cursor + 2]),
			"weight": weights[index],
			"surface": Vector3i(surfaces[cursor], surfaces[cursor + 1], surfaces[cursor + 2]),
			"base_surface": Vector3i(base_surfaces[cursor], base_surfaces[cursor + 1], base_surfaces[cursor + 2]),
			"seed": Vector3i(seeds[cursor], seeds[cursor + 1], seeds[cursor + 2]),
			"claim": Vector3i(claims[cursor], claims[cursor + 1], claims[cursor + 2]),
			"tracked": tracked[index] != 0,
			"base_key": Vector3i(keys[cursor], keys[cursor + 1], keys[cursor + 2]),
		}
	for index in new_bases.size() / 6:
		var cursor := index * 6
		var key := Vector3i(new_bases[cursor], new_bases[cursor + 1], new_bases[cursor + 2])
		var value := Vector3i(new_bases[cursor + 3], new_bases[cursor + 4], new_bases[cursor + 5])
		bases.set_surface(key, value)
	return samples


static func _weighted_disk(radius: int, falloff: float) -> Array:
	var key := "%d:%s" % [radius, falloff]
	_weighted_sphere_lock.lock()
	var cached: Array = _weighted_disk_cache.get(key, [])
	_weighted_sphere_lock.unlock()
	if not cached.is_empty():
		return cached
	var offsets := TerrainGeometry.disk_offsets(radius)
	var inner := TerrainGeometry.disk_inner(radius)
	var count := offsets.size()
	var us := PackedInt32Array()
	us.resize(count)
	var vs := PackedInt32Array()
	vs.resize(count)
	var weights := PackedFloat64Array()
	weights.resize(count)
	for index in count:
		var entry: Dictionary = offsets[index]
		us[index] = entry["u"]
		vs[index] = entry["v"]
		weights[index] = VoxelFalloff.weight_at(entry["distance"], float(radius), falloff, inner)
	var result := [us, vs, weights]
	result.make_read_only()
	_weighted_sphere_lock.lock()
	_weighted_disk_cache[key] = result
	_weighted_sphere_lock.unlock()
	return result


static var _weighted_disk_cache := {}


static var _weighted_sphere_cache := {}
static var _weighted_sphere_lock := Mutex.new()

static func compute_smooth_fields(center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, job: VoxelFrame.EditJob = null) -> Array:
	var native: Variant = _native_smooth_fields(center_point, radius, falloff, context, job)
	if native is Array:
		return native
	return _smooth_fields_body(center_point, radius, falloff, context, job)


static func _native_smooth_fields(center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, job: VoxelFrame.EditJob) -> Variant:
	if not LVENativeKernels.available():
		return null
	var sphere := _weighted_sphere(radius, falloff)
	var packed_offsets: PackedInt32Array = sphere[2]
	var sphere_weights: PackedFloat64Array = sphere[1]
	var bases := PackedInt32Array()
	for mask in masks_for(context):
		var center := center_point if mask == 0 else TerrainFrame.mirror_point(center_point, context, mask)
		var base := TerrainGeometry.cell_at(center)
		bases.append(base.x)
		bases.append(base.y)
		bases.append(base.z)
	var selection_cells := PackedInt32Array()
	var selection: Dictionary = context.selection if context != null else {}
	for cell: Vector3i in selection:
		selection_cells.append(cell.x)
		selection_cells.append(cell.y)
		selection_cells.append(cell.z)
	var slice_axis := context.slice_axis if context != null else -1
	var slice_index := context.slice_index if context != null else 0
	var slice_count := context.slice_count if context != null else 1
	var bounded_axes := context.bounded_axes if context != null else 0
	var bounds_min := context.bounds_min if context != null else Vector3i.ZERO
	var bounds_max := context.bounds_max if context != null else Vector3i.ZERO
	var cancel := Callable(job, "checkpoint") if job != null else Callable()
	var native_result: Array = LVENativeKernels.terrain_smooth_fields(packed_offsets, sphere_weights, bases, selection_cells, slice_axis, slice_index, slice_count, bounded_axes, bounds_min, bounds_max, cancel)
	if native_result.size() != 5:
		return null
	if int(native_result[0]) == 0:
		return []
	var starts: PackedInt32Array = native_result[1]
	var counts: PackedInt32Array = native_result[2]
	var flat_cells: PackedInt32Array = native_result[3]
	var flat_weights: PackedFloat64Array = native_result[4]
	var fields := []
	var cursor := 0
	for index in starts.size():
		var count := counts[index]
		var cells := []
		var weights := {}
		for offset in count:
			var base := (cursor + offset) * 3
			var cell := Vector3i(flat_cells[base], flat_cells[base + 1], flat_cells[base + 2])
			cells.append(cell)
			weights[cell] = flat_weights[cursor + offset]
		fields.append({"cells": cells, "weights": weights})
		cursor += count
	return fields


static func _smooth_fields_body(center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, job: VoxelFrame.EditJob = null) -> Array:
	var fields := []
	var completed := 0
	var selection: Dictionary = context.selection if context != null else {}
	var sphere := _weighted_sphere(radius, falloff)
	var offset_cells: Array = sphere[0]
	var sphere_weights: PackedFloat64Array = sphere[1]
	var offset_count := offset_cells.size()
	for mask in masks_for(context):
		var center := center_point if mask == 0 else TerrainFrame.mirror_point(center_point, context, mask)
		var base := TerrainGeometry.cell_at(center)
		var cells := []
		var weights := {}
		for i in offset_count:
			var weight := sphere_weights[i]
			if weight <= 0.0:
				continue
			var cell: Vector3i = base + offset_cells[i]
			completed += 1
			if job != null and completed % CANCEL_CHECKPOINT == 0 and not job.checkpoint(completed):
				return []
			if TerrainGeometry.allows(selection, cell) and (context == null or context.allows(cell)):
				cells.append(cell)
				weights[cell] = weight
		fields.append({
			"cells": cells,
			"weights": weights,
		})
	return fields


static func _weighted_sphere(radius: int, falloff: float) -> Array:
	var key := "%d:%s" % [radius, falloff]
	_weighted_sphere_lock.lock()
	var cached: Array = _weighted_sphere_cache.get(key, [])
	_weighted_sphere_lock.unlock()
	if not cached.is_empty():
		return cached
	var offsets := TerrainGeometry.sphere_offsets(radius)
	var count := offsets.size()
	var offset_cells := []
	var weights := PackedFloat64Array()
	weights.resize(count)
	var packed := []
	for i in count:
		var entry: Dictionary = offsets[i]
		var off: Vector3i = entry["offset"]
		offset_cells.append(off)
		weights[i] = VoxelFalloff.weight_at(float(entry["distance"]), float(radius), falloff, 0.0)
		packed.append((((off.y + 64) * 128 + (off.z + 64)) * 128 + (off.x + 64)) * (1 << 18) + i)
	packed.sort()
	var sorted_cells := []
	sorted_cells.resize(count)
	var sorted_weights := PackedFloat64Array()
	sorted_weights.resize(count)
	for i in count:
		var index: int = packed[i] % (1 << 18)
		sorted_cells[i] = offset_cells[index]
		sorted_weights[i] = weights[index]
	var sorted_packed := PackedInt32Array()
	sorted_packed.resize(count * 3)
	for i in count:
		var cell: Vector3i = sorted_cells[i]
		sorted_packed[i * 3] = cell.x
		sorted_packed[i * 3 + 1] = cell.y
		sorted_packed[i * 3 + 2] = cell.z
	var result := [sorted_cells, sorted_weights, sorted_packed]
	result.make_read_only()
	_weighted_sphere_lock.lock()
	_weighted_sphere_cache[key] = result
	_weighted_sphere_lock.unlock()
	return result


static func center_surface(samples: Dictionary, center_point: Vector3) -> Vector3i:
	var best := VoxelPicking.NONE
	var best_distance := INF
	for anchor in samples:
		var sample: Dictionary = samples[anchor]
		var point: Vector3 = sample["point"]
		var distance := point.distance_squared_to(center_point)
		if distance < best_distance:
			best_distance = distance
			best = sample.get("base_surface", sample["surface"])
	return best


static func compute_hover_frame(frame: VoxelFrame, hit: Vector3i, entry: Vector3i, target: Vector3i, radius: int, floor_axis: int, floor_index: int, forward: Vector3, job: VoxelFrame.EditJob = null, query: TerrainQueryContext = null) -> Dictionary:
	if frame == null:
		return {}
	if hit == VoxelPicking.NONE:
		if target == VoxelPicking.NONE:
			return {}
		var level := float(floor_index) - 0.5
		var floor_sign := 1 if target[floor_axis] >= floor_index else -1
		var floor_frame := TerrainFrame.from_floor(floor_axis, floor_sign, level, target)
		return {"frame": floor_frame, "point": floor_frame.origin, "seed_empty": true}
	var use_entry := entry
	if use_entry == Vector3i.ZERO:
		use_entry = Vector3i.ZERO
		use_entry[VoxelPicking.view_axis(forward)] = 1
	var fallback := TerrainFrame.from_face(hit, use_entry)
	var hover_frame := TerrainFrame.from_surface(frame, hit, use_entry, radius, fallback, job, query)
	return {"frame": hover_frame, "point": hover_frame.origin, "seed_empty": false}


static func watch_half(radius: int) -> int:
	return radius + 2 * TerrainGeometry.read_depth(radius) + 3


static func watch_region(active: VoxelFrame, center: Vector3i, half: int) -> PackedInt64Array:
	if active == null:
		return PackedInt64Array()
	var low := VoxelFrame.chunk_position(center - Vector3i.ONE * half)
	var high := VoxelFrame.chunk_position(center + Vector3i.ONE * half)
	var box_count := (high.x - low.x + 1) * (high.y - low.y + 1) * (high.z - low.z + 1)
	var records: Array = []
	if active.chunks.size() <= box_count:
		for location: Vector3i in active.chunks:
			if location.x < low.x or location.x > high.x:
				continue
			if location.y < low.y or location.y > high.y:
				continue
			if location.z < low.z or location.z > high.z:
				continue
			var chunk: VoxelFrame.Chunk = active.chunks[location]
			records.append(location.x)
			records.append(location.y)
			records.append(location.z)
			records.append(chunk.get_instance_id())
			records.append(chunk.voxel_revision)
	else:
		for z in range(low.z, high.z + 1):
			for y in range(low.y, high.y + 1):
				for x in range(low.x, high.x + 1):
					var chunk: VoxelFrame.Chunk = active.chunks.get(Vector3i(x, y, z))
					if chunk == null:
						continue
					records.append(x)
					records.append(y)
					records.append(z)
					records.append(chunk.get_instance_id())
					records.append(chunk.voxel_revision)
	return PackedInt64Array(records)


static func watch_chunks(active: VoxelFrame, center: Vector3i, half: int) -> Array[Vector3i]:
	var locations: Array[Vector3i] = []
	if active == null:
		return locations
	var low := VoxelFrame.chunk_position(center - Vector3i.ONE * half)
	var high := VoxelFrame.chunk_position(center + Vector3i.ONE * half)
	var box_count := (high.x - low.x + 1) * (high.y - low.y + 1) * (high.z - low.z + 1)
	if active.chunks.size() <= box_count:
		for location: Vector3i in active.chunks:
			if location.x < low.x or location.x > high.x:
				continue
			if location.y < low.y or location.y > high.y:
				continue
			if location.z < low.z or location.z > high.z:
				continue
			locations.append(location)
	else:
		for z in range(low.z, high.z + 1):
			for y in range(low.y, high.y + 1):
				for x in range(low.x, high.x + 1):
					var location := Vector3i(x, y, z)
					if active.chunks.has(location):
						locations.append(location)
	return locations


class Request extends RefCounted:
	var id := 0
	var intent := 0
	var epoch := 0
	var frame: VoxelFrame
	var frame_id := 0
	var hit := VoxelPicking.NONE
	var entry := Vector3i.ZERO
	var target := VoxelPicking.NONE
	var forward := Vector3.BACK
	var floor_axis := 1
	var floor_index := 0
	var radius := 4
	var camera := Transform3D()
	var projection := Projection()
	var viewport := Vector2i.ZERO
	var born_us := 0
	var key: Array = []
	var surface_watch := PackedInt64Array()


class HoverJob extends VoxelFrame.EditJob:
	var request: Request
	var ok := false
	var hover_frame: TerrainFrame
	var surface_us := 0
	var surface_ran := false

	func run() -> void:
		var req := request
		stage("Reading hover surface", 1)
		if not checkpoint(0):
			return
		var query := TerrainQueryContext.new(req.frame)
		var started := Time.get_ticks_usec()
		var hover := TerrainPreview.compute_hover_frame(req.frame, req.hit, req.entry, req.target, req.radius, req.floor_axis, req.floor_index, req.forward, self, query)
		surface_us = Time.get_ticks_usec() - started
		surface_ran = true
		if not checkpoint(0):
			return
		if hover.is_empty():
			ok = true
			return
		self.hover_frame = hover["frame"]
		ok = true


var provider: Callable
var publisher: Callable
var pauser: Callable = Callable()
var view_provider: Callable = Callable()
var hider: Callable = Callable()

var _cache_valid := false
var _cache_key: Array = []
var _cache_surface_watch := PackedInt64Array()
var _hover_frame: TerrainFrame
var _cache_camera := Transform3D()
var _cache_projection := Projection()
var _cache_viewport := Vector2i.ZERO
var _cache_view_axis := -1
var _stash_frame: TerrainFrame
var _stash_key: Array = []
var _stash_surface_watch := PackedInt64Array()
var _stash_camera := Transform3D()
var _stash_projection := Projection()
var _stash_viewport := Vector2i.ZERO
var _stash_view_axis := -1
var hover_surface_count := 0

var _dirty := true
var _epoch := 0
var _request_id := 0
var _published_id := 0
var _intent := 0
var _job: HoverJob

var launches := 0
var publishes := 0
var discarded := 0
var snapshot_us := 0
var hover_frame_calls := 0
var hover_frame_us := 0
var hover_frame_hits := 0
var hover_frame_misses := 0

var stale_position_publishes := 0
var last_publish_age_us := 0
var max_publish_age_us := 0
var last_publish_target := VoxelPicking.NONE
var last_publish_target_matches := true


func is_dirty() -> bool:
	return _dirty


func is_settled() -> bool:
	return _job == null and not _dirty


func is_running() -> bool:
	return _job != null


func hover_frame() -> TerrainFrame:
	return _hover_frame


func reset_counters() -> void:
	launches = 0
	publishes = 0
	discarded = 0
	snapshot_us = 0
	hover_frame_calls = 0
	hover_frame_us = 0
	hover_frame_hits = 0
	hover_frame_misses = 0
	hover_surface_count = 0
	stale_position_publishes = 0
	last_publish_age_us = 0
	max_publish_age_us = 0
	last_publish_target = VoxelPicking.NONE
	last_publish_target_matches = true


func counters() -> Dictionary:
	return {
		"launches": launches, "publishes": publishes, "discarded": discarded,
		"snapshot_us": snapshot_us,
		"hover_calls": hover_frame_calls, "hover_us": hover_frame_us,
		"hover_hits": hover_frame_hits, "hover_misses": hover_frame_misses,
		"hover_surface": hover_surface_count,
		"stale_position_publishes": stale_position_publishes,
		"last_publish_age_us": last_publish_age_us,
		"max_publish_age_us": max_publish_age_us,
		"last_publish_target_matches": last_publish_target_matches,
	}


func mark_intent() -> void:
	_dirty = true
	_intent += 1


func invalidate() -> void:
	_stash_from_cache()
	_epoch += 1
	_intent += 1
	_cache_valid = false
	_dirty = true
	if _job != null:
		_job.cancel()
	if hider.is_valid():
		hider.call()


func _stash_from_cache() -> void:
	if not _cache_valid or _hover_frame == null:
		return
	_stash_frame = _hover_frame
	_stash_key = _cache_key
	_stash_surface_watch = _cache_surface_watch
	_stash_camera = _cache_camera
	_stash_projection = _cache_projection
	_stash_viewport = _cache_viewport
	_stash_view_axis = _cache_view_axis


func clear_all() -> void:
	_epoch += 1
	_cache_valid = false
	_dirty = false
	if _job != null:
		_job.cancel()
	_publish()


func publish_now() -> void:
	_epoch += 1
	_cache_valid = false
	_dirty = false
	if _job != null:
		_job.cancel()
	_publish()


func cancel_pending() -> void:
	_epoch += 1
	if _job != null:
		_job.cancel()


func join() -> void:
	if _job == null:
		return
	_job.cancel()
	_job.wait_for_worker()
	_job = null


func process() -> void:
	poll()
	if not _dirty:
		return
	_evaluate()


func refresh() -> void:
	poll()
	_evaluate()


func stashed_frame(inputs: Dictionary) -> TerrainFrame:
	if _stash_frame == null:
		return null
	var live: VoxelFrame = inputs.get("frame")
	var hit: Vector3i = inputs.get("hit", VoxelPicking.NONE)
	if live == null or hit == VoxelPicking.NONE:
		return null
	if _key_of(inputs) != _stash_key:
		return null
	if VoxelPicking.view_axis(inputs.get("forward", Vector3.BACK)) != _stash_view_axis:
		return null
	var half := watch_half(int(inputs["radius"]))
	if watch_region(live, hit, half) != _stash_surface_watch:
		return null
	if not _stashed_view_matches(inputs):
		return null
	return _stash_frame


func _stashed_view_matches(inputs: Dictionary) -> bool:
	if not view_provider.is_valid():
		return true
	var view: Dictionary = view_provider.call()
	if view.is_empty() or not bool(view.get("valid", false)):
		return true
	if view["viewport"] != _stash_viewport:
		return false
	if not (view["camera"] as Transform3D).is_equal_approx(_stash_camera):
		return false
	return _projection_equal(view["projection"], _stash_projection)


func _evaluate() -> void:
	if _job != null:
		return
	if pauser.is_valid() and pauser.call():
		return
	if not provider.is_valid():
		return
	var inputs: Dictionary = provider.call()
	if inputs.is_empty() or not bool(inputs.get("ready", false)):
		_hide()
		return
	var live: VoxelFrame = inputs["frame"]
	var hit: Vector3i = inputs["hit"]
	var target: Vector3i = inputs["target"]
	if live == null or (hit == VoxelPicking.NONE and target == VoxelPicking.NONE):
		_hide()
		return
	var half := watch_half(int(inputs["radius"]))
	if _cache_valid and _matches(inputs, live, hit, half):
		_dirty = false
		hover_frame_hits += 1
		last_publish_target = target
		last_publish_target_matches = true
		_publish()
		return
	_launch(inputs, live, hit, half)


func poll() -> void:
	if _job == null:
		return
	if not WorkerThreadPool.is_task_completed(_job.worker_task_id):
		return
	_job.wait_for_worker()
	var job := _job
	_job = null
	_consume(job)


func _consume(job: HoverJob) -> void:
	if job.surface_ran:
		hover_frame_calls += 1
		hover_frame_us += job.surface_us
	if not job.ok:
		discarded += 1
		return
	if job.request.epoch != _epoch:
		discarded += 1
		return
	if job.request.id <= _published_id:
		discarded += 1
		return
	if pauser.is_valid() and pauser.call():
		discarded += 1
		return
	var request := job.request
	var inputs: Dictionary = provider.call() if provider.is_valid() else {}
	var live: VoxelFrame = inputs.get("frame") if not inputs.is_empty() else null
	if not _still_valid(request, inputs, live):
		discarded += 1
		_dirty = true
		return
	if not _camera_matches(request):
		discarded += 1
		_dirty = true
		return
	_cache_valid = true
	_cache_key = request.key
	_cache_surface_watch = request.surface_watch
	_cache_camera = request.camera
	_cache_projection = request.projection
	_cache_viewport = request.viewport
	_cache_view_axis = VoxelPicking.view_axis(request.forward)
	_hover_frame = job.hover_frame
	if _hover_frame != null and _hover_frame.follows_surface:
		hover_surface_count += 1
	_published_id = request.id
	hover_frame_misses += 1
	publishes += 1
	var age_us := Time.get_ticks_usec() - request.born_us
	last_publish_age_us = age_us
	max_publish_age_us = maxi(max_publish_age_us, age_us)
	last_publish_target = request.target
	var current_target: Vector3i = inputs.get("target", request.target) if not inputs.is_empty() else request.target
	last_publish_target_matches = current_target == request.target
	if not last_publish_target_matches:
		stale_position_publishes += 1
	_publish()
	_dirty = _intent != request.intent


func _still_valid(request: Request, inputs: Dictionary, live: VoxelFrame) -> bool:
	if inputs.is_empty() or not bool(inputs.get("ready", false)) or live == null:
		return false
	if int(inputs["frame_id"]) != request.frame_id:
		return false
	if int(inputs["radius"]) != request.radius:
		return false
	if int(inputs["floor_axis"]) != request.floor_axis or int(inputs["floor_index"]) != request.floor_index:
		return false
	var half := watch_half(request.radius)
	if request.hit == VoxelPicking.NONE:
		if not request.surface_watch.is_empty():
			return false
	elif watch_region(live, request.hit, half) != request.surface_watch:
		return false
	return true


func _launch(inputs: Dictionary, live: VoxelFrame, hit: Vector3i, half: int) -> void:
	var started := Time.get_ticks_usec()
	var request := Request.new()
	request.id = _request_id + 1
	request.intent = _intent
	request.epoch = _epoch
	var center := hit
	if center == VoxelPicking.NONE:
		center = inputs.get("target", VoxelPicking.NONE)
	if center != VoxelPicking.NONE:
		var reach := half + int(inputs["radius"]) + 1
		request.frame = live.copy_chunks(watch_chunks(live, center, reach))
	else:
		request.frame = live.copy_frame()
	request.frame_id = int(inputs["frame_id"])
	request.hit = hit
	request.entry = inputs["entry"]
	request.target = inputs["target"]
	request.forward = inputs["forward"]
	request.floor_axis = int(inputs["floor_axis"])
	request.floor_index = int(inputs["floor_index"])
	request.radius = int(inputs["radius"])
	request.camera = inputs["camera"]
	request.projection = inputs["projection"]
	request.viewport = inputs["viewport"]
	request.born_us = Time.get_ticks_usec()
	request.key = _key_of(inputs)
	request.surface_watch = watch_region(live, hit, half) if hit != VoxelPicking.NONE else PackedInt64Array()
	snapshot_us += Time.get_ticks_usec() - started
	var job := HoverJob.new()
	job.request = request
	_request_id = request.id
	launches += 1
	job.worker_task_id = WorkerThreadPool.add_task(job.run, false, "Terrain preview")
	_job = job


func _matches(inputs: Dictionary, live: VoxelFrame, hit: Vector3i, half: int) -> bool:
	if _key_of(inputs) != _cache_key:
		return false
	if hit == VoxelPicking.NONE:
		if not _cache_surface_watch.is_empty():
			return false
	elif watch_region(live, hit, half) != _cache_surface_watch:
		return false
	return true


func _key_of(inputs: Dictionary) -> Array:
	return [
		inputs["hit"].x, inputs["hit"].y, inputs["hit"].z,
		inputs["target"].x, inputs["target"].y, inputs["target"].z,
		inputs["radius"],
		inputs["floor_axis"], inputs["floor_index"],
		inputs["frame_id"],
	]


func _camera_matches(request: Request) -> bool:
	if not view_provider.is_valid():
		return true
	var view: Dictionary = view_provider.call()
	if view.is_empty() or not bool(view.get("valid", false)):
		return true
	if view["viewport"] != request.viewport:
		return false
	if not (view["camera"] as Transform3D).is_equal_approx(request.camera):
		return false
	return _projection_equal(view["projection"], request.projection)


static func _projection_equal(first: Projection, second: Projection) -> bool:
	return first.x.is_equal_approx(second.x) and first.y.is_equal_approx(second.y) and first.z.is_equal_approx(second.z) and first.w.is_equal_approx(second.w)


func _hide() -> void:
	_epoch += 1
	_cache_valid = false
	_dirty = false
	if _job != null:
		_job.cancel()
	_publish()


func _publish() -> void:
	if publisher.is_valid():
		publisher.call()

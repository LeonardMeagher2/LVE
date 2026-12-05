extends RefCounted


const REGION := preload("./VoxelPlanarRegion.gd")
static var profile := false


static func _triangulate_task(index: int, context: Dictionary) -> void:
	var group: Dictionary = context["work"][index]
	var polygons: Array = _group_polygons(group, context["protected"][index], context["raw"])
	context["lock"].lock()
	context["results"][index] = polygons
	context["lock"].unlock()


static func _group_polygons(group: Dictionary, protected: Dictionary, raw: Callable) -> Array:
	if not group.unit_loops:
		return _native_polygons(group, protected, raw)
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


static func _group_loops(cells: Dictionary) -> Variant:
	var loops: Array[PackedVector2Array] = _native_loops(cells)
	if loops.is_empty() and not cells.is_empty():
		return null
	return loops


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
	var found: Variant = _group_loops(group.cells)
	if not found is Array:
		context["lock"].lock()
		context["results"][index] = null
		context["lock"].unlock()
		return
	var loops: Array = found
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


static func _protect_groups(groups: Dictionary, checkpoint: Callable, parallel := false) -> Dictionary:
	var protected_positions := {}
	var protected_planes := {}
	var uses_planes := false
	var work: Array = groups.values()
	var context := {"work": work, "results": {}, "lock": Mutex.new()}
	if not checkpoint.call(0):
		return {}
	if work.size() > 1 and not profile and parallel:
		var task_group := WorkerThreadPool.add_group_task(_protect_task.bind(context), work.size(), -1, true, "protect planes")
		WorkerThreadPool.wait_for_group_task_completion(task_group)
	else:
		for index in work.size():
			_protect_task(index, context)
	for index in work.size():
		if not checkpoint.call(0):
			return {}
		var group: Dictionary = work[index]
		var result: Variant = context["results"][index]
		if not result is Array:
			return {}
		group.raw_loops = result[0]
		group.unit_loops = int(result[1]) == group.cells.size() * 4
		if not protected_planes.has(group.plane):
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
			var task_group := WorkerThreadPool.add_group_task(_triangulate_task.bind(context), work.size(), -1, true, "triangulate planes")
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

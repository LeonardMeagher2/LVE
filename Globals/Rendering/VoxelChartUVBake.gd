extends RefCounted


const STRIDE := VoxelFrame.MATERIAL_STRIDE
const MAX_PATCH_SIZE := 4096
const CHART_TRIANGLE_LIMIT := 65536
const AREA_EPSILON := 0.00000000000001
const BARY_EPSILON := 0.00001
const UV_QUANTUM := 1024.0
const PROJECT_MIN_DOT := 0.95
const STABLE_PLANE_DOT := 0.9999
const REFERENCE_NORMAL_DOT := 0.5
const REFERENCE_MAX_DISTANCE := 1.0
const REFERENCE_GUTTER_DEPTH := 0.3
const REFERENCE_TIE_DISTANCE := 0.01

static var profile := false
static var verbose := false
static var profile_us := {}
static var profile_lock := Mutex.new()


static func set_profile(value: bool, verbose_value := false) -> void:
	profile = value
	verbose = verbose_value


static func build(positions: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, atlas: RefCounted, checkpoint: Callable, density: float, smooth_field := false, material_reference = null, stable_triangles := PackedByteArray()) -> Array:
	var triangle_count := indices.size() / 3
	if triangle_count == 0 or positions.is_empty():
		return []
	if not checkpoint.call(0):
		return []
	var total_started := Time.get_ticks_usec()
	if profile:
		profile_us.clear()
	var setup_started := Time.get_ticks_usec()
	var triangle_normals := PackedVector3Array()
	triangle_normals.resize(triangle_count)
	var triangle_areas := PackedFloat32Array()
	triangle_areas.resize(triangle_count)
	var vertex_ids := _position_ids(positions)
	for triangle in triangle_count:
		var first := indices[triangle * 3]
		var second := indices[triangle * 3 + 1]
		var third := indices[triangle * 3 + 2]
		var winding := (positions[second] - positions[first]).cross(positions[third] - positions[first])
		if winding.length_squared() > AREA_EPSILON:
			triangle_normals[triangle] = -winding.normalized()
			triangle_areas[triangle] = winding.length() * 0.5
	_profile_add("setup", setup_started)
	var normals_started := Time.get_ticks_usec()
	var global_normals := {}
	var stable_global_normals := {}
	if smooth_field:
		global_normals = _global_normals(normals, indices, vertex_ids, triangle_normals, triangle_areas, PackedByteArray())
		if stable_triangles.size() == triangle_count:
			stable_global_normals = _global_normals(normals, indices, vertex_ids, triangle_normals, triangle_areas, stable_triangles)
	_profile_add("normals", normals_started)
	var edges_started := Time.get_ticks_usec()
	var edges := _edge_triangles(indices, vertex_ids)
	_profile_add("edges", edges_started)
	var charts_started := Time.get_ticks_usec()
	var charts := _build_charts(positions, indices, vertex_ids, edges, checkpoint, stable_triangles)
	_profile_add("charts", charts_started)
	if profile:
		print("MEASURE chart_partition: charts=%d charts_ms=%d" % [charts.size(), int(profile_us.get("charts", 0)) / 1000])
	if charts.is_empty():
		return []
	var uv_positions := PackedVector3Array()
	var uv_normals := PackedVector3Array()
	var uv_indices := PackedInt32Array()
	var patch_ids := PackedInt32Array()
	var local_uvs := PackedVector2Array()
	var chart_loop_started := Time.get_ticks_usec()
	if charts.size() > 1:
		if not _bake_charts_parallel(charts, positions, indices, corner_materials, material_table, frame, triangle_normals, triangle_areas, vertex_ids, global_normals, stable_global_normals, smooth_field, material_reference, atlas, density, checkpoint, uv_positions, uv_normals, uv_indices, patch_ids, local_uvs):
			return []
	else:
		var chart_processed := 0
		for chart: Dictionary in charts:
			if not checkpoint.call(uv_positions.size()):
				return []
			var chart_started := Time.get_ticks_usec()
			var chart_globals := global_normals
			if chart.get("stable", false) and not stable_global_normals.is_empty():
				chart_globals = stable_global_normals
			var field := _smooth_field(chart, indices, vertex_ids, triangle_normals, triangle_areas, chart_globals, smooth_field)
			var island := _bake_chart(chart, positions, indices, corner_materials, material_table, frame, triangle_normals, material_reference, atlas, checkpoint, density)
			if island.is_empty():
				return []
			_emit_chart(chart, positions, indices, vertex_ids, field, island, uv_positions, uv_normals, uv_indices, patch_ids, local_uvs)
			_profile_add("chart_bake", chart_started)
			chart_processed += 1
			if profile and verbose and (chart_processed % 8 == 0 or Time.get_ticks_usec() - chart_started > 1000000):
				print("MEASURE chart_progress: chart=%d/%d triangles=%d chart_ms=%d total_ms=%d" % [chart_processed, charts.size(), chart.triangles.size(), (Time.get_ticks_usec() - chart_started) / 1000, (Time.get_ticks_usec() - chart_loop_started) / 1000])
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = uv_positions
	result[Mesh.ARRAY_NORMAL] = uv_normals
	result[Mesh.ARRAY_INDEX] = uv_indices
	result[Mesh.ARRAY_TEX_UV] = patch_ids
	result[Mesh.ARRAY_TEX_UV2] = local_uvs
	if profile:
		profile_us["total"] = Time.get_ticks_usec() - total_started
		print("MEASURE chart_profile: triangles=%d charts=%d %s" % [triangle_count, charts.size(), _profile_line()])
	return result


static func _profile_add(key: String, started: int) -> void:
	if not profile:
		return
	var elapsed := Time.get_ticks_usec() - started
	profile_lock.lock()
	profile_us[key] = int(profile_us.get(key, 0)) + elapsed
	profile_lock.unlock()
	if verbose:
		print("MEASURE chart_stage: %s_ms=%d" % [key, elapsed / 1000])


static func _profile_line() -> String:
	var parts := PackedStringArray()
	for key in profile_us:
		parts.append("%s_ms=%d" % [key, int(profile_us[key]) / 1000])
	return ", ".join(parts)


static func _global_normals(normals: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, triangle_normals: PackedVector3Array, triangle_areas: PackedFloat32Array, stable_filter: PackedByteArray) -> Dictionary:
	var triangle_count := indices.size() / 3
	var source_normal_sums := {}
	for triangle in triangle_count:
		if triangle_areas[triangle] <= 0.0:
			continue
		if not stable_filter.is_empty() and stable_filter[triangle] == 0:
			continue
		for corner in 3:
			var source := indices[triangle * 3 + corner]
			var id: int = vertex_ids[source]
			source_normal_sums[id] = source_normal_sums.get(id, Vector3.ZERO) + normals[source] * triangle_areas[triangle]
	var result := {}
	for id: int in source_normal_sums:
		var normal: Vector3 = source_normal_sums[id]
		if normal.length_squared() > AREA_EPSILON:
			result[id] = normal.normalized()
	var fallback_sums := {}
	for triangle in triangle_count:
		var area := triangle_areas[triangle]
		if area <= 0.0:
			continue
		if not stable_filter.is_empty() and stable_filter[triangle] == 0:
			continue
		for corner in 3:
			var id: int = vertex_ids[indices[triangle * 3 + corner]]
			if result.has(id):
				continue
			fallback_sums[id] = fallback_sums.get(id, Vector3.ZERO) + triangle_normals[triangle] * area
	for id: int in fallback_sums:
		var normal: Vector3 = fallback_sums[id]
		result[id] = normal.normalized() if normal.length_squared() > AREA_EPSILON else Vector3.UP
	return result


static func _position_ids(positions: PackedVector3Array) -> PackedInt32Array:
	var ids := {}
	var vertex_ids := PackedInt32Array()
	vertex_ids.resize(positions.size())
	var next_id := 0
	for vertex in positions.size():
		var position := positions[vertex]
		var key := Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))
		var id: int = ids.get(key, -1)
		if id < 0:
			id = next_id
			next_id += 1
			ids[key] = id
		vertex_ids[vertex] = id
	return vertex_ids


static func _edge_triangles(indices: PackedInt32Array, vertex_ids: PackedInt32Array) -> Dictionary:
	var edges := {}
	for triangle in indices.size() / 3:
		for corner in 3:
			var first: int = vertex_ids[indices[triangle * 3 + corner]]
			var second: int = vertex_ids[indices[triangle * 3 + (corner + 1) % 3]]
			var key := Vector2i(mini(first, second), maxi(first, second))
			var owners: Array = edges.get(key, [])
			if owners.is_empty():
				edges[key] = owners
			owners.append(triangle)
	return edges


static func _build_charts(positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, edges: Dictionary, checkpoint: Callable, stable_triangles := PackedByteArray()) -> Array:
	var triangle_count := indices.size() / 3
	var stable_mode := stable_triangles.size() == triangle_count
	var triangle_normals := PackedVector3Array()
	triangle_normals.resize(triangle_count)
	for triangle in triangle_count:
		triangle_normals[triangle] = _triangle_normal(triangle, positions, indices)
	var parents: Array[int] = []
	parents.resize(triangle_count)
	for triangle in triangle_count:
		parents[triangle] = triangle
	for triangle in triangle_count:
		if triangle % 512 == 0 and not checkpoint.call(triangle):
			return []
		for corner in 3:
			var first: int = vertex_ids[indices[triangle * 3 + corner]]
			var second: int = vertex_ids[indices[triangle * 3 + (corner + 1) % 3]]
			var key := Vector2i(mini(first, second), maxi(first, second))
			for neighbor: int in edges[key]:
				if neighbor <= triangle:
					continue
				if stable_mode and (stable_triangles[triangle] != 0) != (stable_triangles[neighbor] != 0):
					continue
				if triangle_normals[triangle].dot(triangle_normals[neighbor]) < PROJECT_MIN_DOT:
					continue
				if stable_mode and stable_triangles[triangle] != 0 and triangle_normals[triangle].dot(triangle_normals[neighbor]) < STABLE_PLANE_DOT:
					continue
				_join_charts(parents, triangle, neighbor)
	var groups := {}
	for triangle in triangle_count:
		var root := _chart_root(parents, triangle)
		if not groups.has(root):
			groups[root] = []
		groups[root].append(triangle)
	var roots: Array = groups.keys()
	roots.sort()
	var charts: Array = []
	for root in roots:
		var triangles: Array = groups[root]
		var start := 0
		while start < triangles.size():
			var count := mini(CHART_TRIANGLE_LIMIT, triangles.size() - start)
			var batch: Array = triangles.slice(start, start + count)
			var stable: bool = stable_mode and stable_triangles[batch[0]] != 0
			charts.append(_new_component(batch, positions, indices, stable))
			start += count
	return charts


static func _triangle_normal(triangle: int, positions: PackedVector3Array, indices: PackedInt32Array) -> Vector3:
	var first := positions[indices[triangle * 3]]
	var second := positions[indices[triangle * 3 + 1]]
	var third := positions[indices[triangle * 3 + 2]]
	var winding := (second - first).cross(third - first)
	return -winding.normalized() if winding.length_squared() > AREA_EPSILON else Vector3.UP


static func _chart_root(parents: Array[int], index: int) -> int:
	while parents[index] != index:
		parents[index] = parents[parents[index]]
		index = parents[index]
	return index


static func _join_charts(parents: Array[int], first: int, second: int) -> void:
	var first_root := _chart_root(parents, first)
	var second_root := _chart_root(parents, second)
	if first_root != second_root:
		parents[second_root] = first_root


static func _new_component(triangles: Array, positions: PackedVector3Array, indices: PackedInt32Array, stable: bool) -> Dictionary:
	var axis := Vector3.ZERO
	for triangle: int in triangles:
		var first := positions[indices[triangle * 3]]
		var second := positions[indices[triangle * 3 + 1]]
		var third := positions[indices[triangle * 3 + 2]]
		axis += -(second - first).cross(third - first)
	axis = axis.normalized() if axis.length_squared() > AREA_EPSILON else Vector3.UP
	var origin := positions[indices[triangles[0] * 3]]
	var tangent := _axis_tangent(axis)
	var bitangent := axis.cross(tangent)
	var points := {}
	var minimum := Vector2(INF, INF)
	var maximum := Vector2(-INF, -INF)
	for triangle: int in triangles:
		var projected := PackedVector2Array()
		for corner in 3:
			var offset := positions[indices[triangle * 3 + corner]] - origin
			projected.append(Vector2(offset.dot(tangent), offset.dot(bitangent)))
		points[triangle] = projected
		minimum = minimum.min(projected[0]).min(projected[1]).min(projected[2])
		maximum = maximum.max(projected[0]).max(projected[1]).max(projected[2])
	return {"triangles": triangles, "points": points, "origin": origin, "axis": axis, "tangent": tangent, "bitangent": bitangent, "stable": stable, "min": minimum, "max": maximum}


static func _axis_tangent(normal: Vector3) -> Vector3:
	var dominant := 0
	if absf(normal.y) > absf(normal[dominant]):
		dominant = 1
	if absf(normal.z) > absf(normal[dominant]):
		dominant = 2
	var axis := Vector3.RIGHT
	if dominant == 0:
		axis = Vector3.UP * _axis_sign(normal.x)
	elif dominant == 1:
		axis = Vector3.FORWARD * _axis_sign(normal.y)
	else:
		axis = Vector3.RIGHT * _axis_sign(normal.z)
	var tangent := axis - normal * normal.dot(axis)
	return tangent.normalized()


static func _axis_sign(value: float) -> float:
	return -1.0 if value < 0.0 else 1.0


static func _cover_triangles(chart: Dictionary, filled: PackedByteArray, size: Vector2i, minimum: Vector2, density: float, triangle_filled: PackedByteArray) -> Array:
	var result := []
	var radius := 2.0 / density
	for chart_index in chart.triangles.size():
		if triangle_filled[chart_index] != 0:
			continue
		var triangle: int = chart.triangles[chart_index]
		var points: PackedVector2Array = chart.points[triangle]
		var low := points[0].min(points[1]).min(points[2])
		var high := points[0].max(points[1]).max(points[2])
		var low_x := maxi(0, floori((low.x - minimum.x) * density) - 2)
		var high_x := mini(size.x - 1, ceili((high.x - minimum.x) * density) + 2)
		var low_y := maxi(0, floori((low.y - minimum.y) * density) - 2)
		var high_y := mini(size.y - 1, ceili((high.y - minimum.y) * density) + 2)
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				var texel := y * size.x + x
				if filled[texel] != 0:
					continue
				var point := Vector2((x + 0.5) / density + minimum.x, (y + 0.5) / density + minimum.y)
				var closest := _closest_triangle_point(point, points)
				if point.distance_squared_to(closest) > radius * radius:
					continue
				filled[texel] = 1
				var sample := _inside_sample(closest, points, density)
				result.append({"texel": texel, "triangle": triangle, "weights": _triangle_weights(points, sample)})
	return result


static func _inside_sample(closest: Vector2, points: PackedVector2Array, density: float) -> Vector2:
	var centroid := (points[0] + points[1] + points[2]) / 3.0
	var offset := centroid - closest
	var length := offset.length()
	if length <= 0.0:
		return closest
	return closest + offset * minf(0.1, (0.25 / density) / length)


static func _closest_triangle_point(point: Vector2, points: PackedVector2Array) -> Vector2:
	var weights := _triangle_weights(points, point)
	if weights.x >= -BARY_EPSILON and weights.y >= -BARY_EPSILON and weights.z >= -BARY_EPSILON:
		return point
	var closest := points[0]
	var best := INF
	for corner in 3:
		var candidate := Geometry2D.get_closest_point_to_segment(point, points[corner], points[(corner + 1) % 3])
		var distance := point.distance_squared_to(candidate)
		if distance < best:
			best = distance
			closest = candidate
	return closest


static func _texel_touches(point0: Vector2, point1: Vector2, point2: Vector2, centre: Vector2, edge1: Vector2, edge2: Vector2, determinant: float) -> bool:
	for offset in [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(-0.5, 0.5), Vector2(0.5, 0.5)]:
		var corner: Vector2 = centre + offset
		var delta := corner - point0
		var second := delta.cross(edge2) / determinant
		var third := edge1.cross(delta) / determinant
		if second >= -BARY_EPSILON and third >= -BARY_EPSILON and 1.0 - second - third >= -BARY_EPSILON:
			return true
	return false


static func _triangle_weights(points: PackedVector2Array, point: Vector2) -> Vector3:
	var edge_first := points[1] - points[0]
	var edge_second := points[2] - points[0]
	var determinant := edge_first.cross(edge_second)
	if absf(determinant) <= AREA_EPSILON:
		return Vector3(1, 0, 0)
	var offset := point - points[0]
	var second_weight := offset.cross(edge_second) / determinant
	var third_weight := edge_first.cross(offset) / determinant
	return Vector3(1.0 - second_weight - third_weight, second_weight, third_weight)


static func _corner_key(vertex_id: int, point: Vector2) -> Vector3i:
	return Vector3i(roundi(point.x * UV_QUANTUM), roundi(point.y * UV_QUANTUM), vertex_id)


static func _smooth_field(chart: Dictionary, indices: PackedInt32Array, vertex_ids: PackedInt32Array, triangle_normals: PackedVector3Array, triangle_areas: PackedFloat32Array, global_normals: Dictionary, smooth_field: bool) -> Dictionary:
	var normal_sums := {}
	for triangle: int in chart.triangles:
		var normal := triangle_normals[triangle]
		var area := triangle_areas[triangle]
		if area <= 0.0:
			continue
		var points: PackedVector2Array = chart.points[triangle]
		for corner in 3:
			var id: int = vertex_ids[indices[triangle * 3 + corner]]
			var key := _corner_key(id, points[corner])
			normal_sums[key] = normal_sums.get(key, Vector3.ZERO) + normal * area
	var field := {"normals": {}}
	for key: Vector3i in normal_sums:
		var normal: Vector3
		if smooth_field and global_normals.has(key.z):
			normal = global_normals[key.z]
		else:
			normal = normal_sums[key]
			normal = normal.normalized() if normal.length_squared() > AREA_EPSILON else Vector3.UP
		field.normals[key] = normal
	return field



static func _bake_chart(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, triangle_normals: PackedVector3Array, material_reference, atlas: RefCounted, checkpoint: Callable, density: float) -> Dictionary:
	var island := _bake_chart_image(chart, positions, indices, corner_materials, material_table, frame, triangle_normals, material_reference, checkpoint, density)
	if island.is_empty():
		return {}
	var patch_started := Time.get_ticks_usec()
	var patch: int = atlas.add_patch(island.image, island.size, checkpoint, island.get("mask", PackedByteArray()))
	_profile_add("patch_add", patch_started)
	if patch < 0:
		return {}
	island.patch = patch
	return island


static func _bake_chart_image(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, triangle_normals: PackedVector3Array, material_reference, checkpoint: Callable, density: float) -> Dictionary:
	var init_started := Time.get_ticks_usec()
	var lattice_phase := 0.5 if int(density) % 2 == 0 else 0.0
	var projected_origin := Vector2(chart.origin.dot(chart.tangent), chart.origin.dot(chart.bitangent))
	var first_texel := Vector2i(floori((projected_origin.x + chart.min.x) * density - lattice_phase + 0.5), floori((projected_origin.y + chart.min.y) * density - lattice_phase + 0.5))
	var patch_start := (Vector2(first_texel) + Vector2(lattice_phase, lattice_phase) - Vector2(0.5, 0.5)) / density
	var size := Vector2i(maxi(ceili((projected_origin.x + chart.max.x) * density - first_texel.x - lattice_phase + 0.5) + 1, 1), maxi(ceili((projected_origin.y + chart.max.y) * density - first_texel.y - lattice_phase + 0.5) + 1, 1))
	var minimum := patch_start - projected_origin
	if size.x > MAX_PATCH_SIZE or size.y > MAX_PATCH_SIZE:
		return {}
	if profile and verbose:
		print("MEASURE chart_patch_begin: size=%s triangles=%d" % [size, chart.triangles.size()])
	var image := PackedFloat32Array()
	image.resize(size.x * size.y * STRIDE)
	var filled := PackedByteArray()
	filled.resize(size.x * size.y)
	var cell_materials := {}
	var uniform_cells := {}
	var triangle_filled := PackedByteArray()
	triangle_filled.resize(chart.triangles.size())
	var use_reference_raster: bool = material_reference != null
	var shape_points := PackedVector3Array()
	var shape_triangles := PackedInt32Array()
	var material_written := PackedByteArray()
	if use_reference_raster:
		shape_points.resize(size.x * size.y)
		shape_triangles.resize(size.x * size.y)
		material_written.resize(size.x * size.y)
	_profile_add("patch_init", init_started)
	var raster_started := Time.get_ticks_usec()
	for chart_index in chart.triangles.size():
		var triangle: int = chart.triangles[chart_index]
		if checkpoint.is_valid() and not checkpoint.call(triangle):
			return {}
		var points: PackedVector2Array = chart.points[triangle]
		var point0 := (points[0] - minimum) * density
		var point1 := (points[1] - minimum) * density
		var point2 := (points[2] - minimum) * density
		var edge1 := point1 - point0
		var edge2 := point2 - point0
		var determinant := edge1.cross(edge2)
		if absf(determinant) <= AREA_EPSILON:
			continue
		var low_x := maxi(0, floori(minf(minf(point0.x, point1.x), point2.x)) - (1 if use_reference_raster else 0))
		var high_x := mini(size.x - 1, ceili(maxf(maxf(point0.x, point1.x), point2.x)) + (1 if use_reference_raster else 0))
		var low_y := maxi(0, floori(minf(minf(point0.y, point1.y), point2.y)) - (1 if use_reference_raster else 0))
		var high_y := mini(size.y - 1, ceili(maxf(maxf(point0.y, point1.y), point2.y)) + (1 if use_reference_raster else 0))
		var first := indices[triangle * 3]
		var second := indices[triangle * 3 + 1]
		var third := indices[triangle * 3 + 2]
		var material0 := 0
		var material1 := 0
		var material2 := 0
		if frame == null:
			material0 = corner_materials[triangle * 3] * STRIDE
			material1 = corner_materials[triangle * 3 + 1] * STRIDE
			material2 = corner_materials[triangle * 3 + 2] * STRIDE
		var face_normal := triangle_normals[triangle]
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				var offset := Vector2(x + 0.5, y + 0.5) - point0
				var second_weight := offset.cross(edge2) / determinant
				var third_weight := edge1.cross(offset) / determinant
				var first_weight := 1.0 - second_weight - third_weight
				if first_weight < -BARY_EPSILON or second_weight < -BARY_EPSILON or third_weight < -BARY_EPSILON:
					if not use_reference_raster or not _texel_touches(point0, point1, point2, Vector2(x + 0.5, y + 0.5), edge1, edge2, determinant):
						continue
				var texel := y * size.x + x
				var base := texel * STRIDE
				var point := positions[first] * first_weight + positions[second] * second_weight + positions[third] * third_weight
				if use_reference_raster:
					shape_points[texel] = point
					shape_triangles[texel] = triangle
				elif frame == null and material_reference == null:
					for component in STRIDE:
						image[base + component] = material_table[material0 + component] * first_weight + material_table[material1 + component] * second_weight + material_table[material2 + component] * third_weight
				else:
					var cell := Vector3i((point - face_normal * 0.5).round())
					var material := _texel_material(frame, material_reference, point, face_normal, cell, cell_materials, uniform_cells)
					for component in STRIDE:
						image[base + component] = material[component]
				filled[texel] = 1
				triangle_filled[chart_index] = 1
	var uncovered := _cover_triangles(chart, filled, size, minimum, density, triangle_filled)
	for fill: Dictionary in uncovered:
		var texel: int = fill.texel
		var triangle: int = fill.triangle
		var weights: Vector3 = fill.weights
		var first := indices[triangle * 3]
		var second := indices[triangle * 3 + 1]
		var third := indices[triangle * 3 + 2]
		var point := positions[first] * weights.x + positions[second] * weights.y + positions[third] * weights.z
		var base := texel * STRIDE
		if use_reference_raster:
			shape_points[texel] = point
			shape_triangles[texel] = triangle
		elif frame == null and material_reference == null:
			var corner0 := corner_materials[triangle * 3] * STRIDE
			var corner1 := corner_materials[triangle * 3 + 1] * STRIDE
			var corner2 := corner_materials[triangle * 3 + 2] * STRIDE
			for component in STRIDE:
				image[base + component] = material_table[corner0 + component] * weights.x + material_table[corner1 + component] * weights.y + material_table[corner2 + component] * weights.z
		else:
			var face_normal := triangle_normals[triangle]
			var cell := Vector3i((point - face_normal * 0.5).round())
			var material := _texel_material(frame, material_reference, point, face_normal, cell, cell_materials, uniform_cells)
			for component in STRIDE:
				image[base + component] = material[component]
		filled[texel] = 1
	_profile_add("patch_raster", raster_started)
	var mask := filled.duplicate()
	var reference_started := Time.get_ticks_usec()
	if use_reference_raster:
		_rasterize_reference(chart, material_reference, positions, indices, triangle_normals, frame, density, minimum, size, filled, shape_points, shape_triangles, image, material_written, cell_materials, uniform_cells)
	_profile_add("patch_reference", reference_started)
	var dilate_started := Time.get_ticks_usec()
	var queue: Array[int] = []
	for texel in filled.size():
		if filled[texel] != 0:
			queue.append(texel)
	var cursor := 0
	while cursor < queue.size():
		var source: int = queue[cursor]
		cursor += 1
		var source_x := source % size.x
		var source_y := source / size.x
		for offset_y in range(-1, 2):
			var neighbor_y := source_y + offset_y
			if neighbor_y < 0 or neighbor_y >= size.y:
				continue
			for offset_x in range(-1, 2):
				if offset_x == 0 and offset_y == 0:
					continue
				if offset_x != 0 and offset_y != 0:
					continue
				var neighbor_x := source_x + offset_x
				if neighbor_x < 0 or neighbor_x >= size.x:
					continue
				var texel := neighbor_y * size.x + neighbor_x
				if filled[texel] != 0:
					continue
				var base := texel * STRIDE
				var source_base := source * STRIDE
				for component in STRIDE:
					image[base + component] = image[source_base + component]
				filled[texel] = 1
				queue.append(texel)
	_profile_add("patch_dilate", dilate_started)
	return {"image": image, "min": minimum, "size": size, "density": density, "mask": mask}


static func _bake_charts_parallel(charts: Array, positions: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, triangle_normals: PackedVector3Array, triangle_areas: PackedFloat32Array, vertex_ids: PackedInt32Array, global_normals: Dictionary, stable_global_normals: Dictionary, smooth_field: bool, material_reference, atlas: RefCounted, density: float, checkpoint: Callable, uv_positions: PackedVector3Array, uv_normals: PackedVector3Array, uv_indices: PackedInt32Array, patch_ids: PackedInt32Array, local_uvs: PackedVector2Array) -> bool:
	var context := {
		"positions": positions,
		"indices": indices,
		"corner_materials": corner_materials,
		"material_table": material_table,
		"frame": frame,
		"triangle_normals": triangle_normals,
		"triangle_areas": triangle_areas,
		"vertex_ids": vertex_ids,
		"global_normals": global_normals,
		"stable_global_normals": stable_global_normals,
		"smooth_field": smooth_field,
		"material_reference": material_reference,
		"density": density,
		"charts": [],
		"results": {},
		"lock": Mutex.new(),
		"task_sum": 0,
		"task_max": 0,
		"task_count": 0,
	}
	var batch_size := 512
	var start := 0
	while start < charts.size():
		var end := mini(start + batch_size, charts.size())
		context["charts"] = charts.slice(start, end)
		context["results"] = {}
		var batch_charts: Array = context["charts"]
		var group_started := Time.get_ticks_usec()
		var group := WorkerThreadPool.add_group_task(_bake_chart_task.bind(context), batch_charts.size(), -1, true, "bake charts")
		WorkerThreadPool.wait_for_group_task_completion(group)
		for offset in batch_charts.size():
			if not checkpoint.call(uv_positions.size()):
				return false
			var chart: Dictionary = batch_charts[offset]
			var result: Array = context["results"][offset]
			var island: Dictionary = result[0]
			if island.is_empty():
				return false
			var patch: int = atlas.add_patch(island.image, island.size, checkpoint, island.get("mask", PackedByteArray()))
			if patch < 0:
				return false
			island.patch = patch
			_emit_chart(chart, positions, indices, vertex_ids, result[1], island, uv_positions, uv_normals, uv_indices, patch_ids, local_uvs)
		if profile:
			print("MEASURE chart_tasks: count=%d sum_ms=%d max_ms=%d wall_ms=%d" % [int(context["task_count"]), int(context["task_sum"]) / 1000, int(context["task_max"]) / 1000, (Time.get_ticks_usec() - group_started) / 1000])
		start = end
	return true


static func _bake_chart_task(index: int, context: Dictionary) -> void:
	var task_started := Time.get_ticks_usec() if profile else 0
	var chart: Dictionary = context["charts"][index]
	var chart_globals: Dictionary = context["global_normals"]
	if chart.get("stable", false) and not context["stable_global_normals"].is_empty():
		chart_globals = context["stable_global_normals"]
	var field := _smooth_field(chart, context["indices"], context["vertex_ids"], context["triangle_normals"], context["triangle_areas"], chart_globals, context["smooth_field"])
	var island := _bake_chart_image(chart, context["positions"], context["indices"], context["corner_materials"], context["material_table"], context["frame"], context["triangle_normals"], context["material_reference"], Callable(), context["density"])
	context["lock"].lock()
	context["results"][index] = [island, field]
	if profile:
		var task_us := Time.get_ticks_usec() - task_started
		context["task_sum"] = int(context["task_sum"]) + task_us
		context["task_max"] = maxi(int(context["task_max"]), task_us)
		context["task_count"] = int(context["task_count"]) + 1
	context["lock"].unlock()


static func _rasterize_reference(chart: Dictionary, reference, positions: PackedVector3Array, indices: PackedInt32Array, triangle_normals: PackedVector3Array, frame: VoxelFrame, density: float, minimum: Vector2, size: Vector2i, filled: PackedByteArray, shape_points: PackedVector3Array, shape_triangles: PackedInt32Array, image: PackedFloat32Array, material_written: PackedByteArray, cell_materials: Dictionary, uniform_cells: Dictionary) -> void:
	var collect_started := Time.get_ticks_usec()
	var bounds := _chart_reference_bounds(chart, positions, indices)
	var candidates := _collect_reference_candidates(reference, bounds)
	_profile_add("reference_collect", collect_started)
	var best_distance := PackedFloat32Array()
	best_distance.resize(size.x * size.y)
	best_distance.fill(INF)
	var inside := filled.duplicate()
	var sample_points := PackedVector3Array()
	var sample_normals := PackedVector3Array()
	sample_points.resize(size.x * size.y)
	sample_normals.resize(size.x * size.y)
	var chart_origin: Vector3 = chart.origin
	var chart_tangent: Vector3 = chart.tangent
	var chart_bitangent: Vector3 = chart.bitangent
	for y in size.y:
		for x in size.x:
			var texel := y * size.x + x
			var offset := minimum + Vector2(x + 0.5, y + 0.5) / density
			sample_points[texel] = chart_origin + chart_tangent * offset.x + chart_bitangent * offset.y
			sample_normals[texel] = chart.axis
	for texel in size.x * size.y:
		if inside[texel] != 0:
			sample_points[texel] = shape_points[texel]
			sample_normals[texel] = triangle_normals[shape_triangles[texel]]
	var best_frame := PackedByteArray()
	best_frame.resize(size.x * size.y)
	var context := {
		"reference": reference,
		"frame": frame,
		"cell_materials": cell_materials,
		"triangle_normals": triangle_normals,
		"axis": chart.axis,
		"tangent": chart.tangent,
		"bitangent": chart.bitangent,
		"origin": chart.origin,
		"depth_min": bounds["depth_min"],
		"depth_max": bounds["depth_max"],
		"density": density,
		"minimum": minimum,
		"size": size,
		"filled": filled,
		"inside": inside,
		"sample_points": sample_points,
		"sample_normals": sample_normals,
		"shape_points": shape_points,
		"shape_triangles": shape_triangles,
		"image": image,
		"material_written": material_written,
		"best_distance": best_distance,
		"best_frame": best_frame,
	}
	var raster_started := Time.get_ticks_usec()
	for triangle: int in candidates:
		_rasterize_reference_triangle(triangle, context)
	_profile_add("reference_candidates", raster_started)
	var fallback_started := Time.get_ticks_usec()
	for texel in size.x * size.y:
		if filled[texel] == 0 or material_written[texel] != 0:
			continue
		var triangle := shape_triangles[texel]
		var point := shape_points[texel]
		var face_normal := triangle_normals[triangle]
		var cell := Vector3i((point - face_normal * 0.5).round())
		var material := _texel_material(frame, reference, point, face_normal, cell, cell_materials, uniform_cells)
		var base := texel * STRIDE
		for component in STRIDE:
			image[base + component] = material[component]
	_profile_add("reference_fallback", fallback_started)


static func _chart_reference_bounds(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array) -> Dictionary:
	var origin: Vector3 = chart.origin
	var axis: Vector3 = chart.axis
	var depth_min := INF
	var depth_max := -INF
	var world_minimum := Vector3(INF, INF, INF)
	var world_maximum := Vector3(-INF, -INF, -INF)
	for triangle: int in chart.triangles:
		for corner in 3:
			var point := positions[indices[triangle * 3 + corner]]
			var depth := (point - origin).dot(axis)
			depth_min = minf(depth_min, depth)
			depth_max = maxf(depth_max, depth)
			world_minimum = world_minimum.min(point)
			world_maximum = world_maximum.max(point)
	return {
		"depth_min": depth_min - 1.0,
		"depth_max": depth_max + 1.0,
		"minimum": world_minimum - Vector3.ONE,
		"maximum": world_maximum + Vector3.ONE,
	}


static func _collect_reference_candidates(reference, bounds: Dictionary) -> Array:
	var world_minimum: Vector3 = bounds["minimum"]
	var world_maximum: Vector3 = bounds["maximum"]
	var found := {}
	for query_axis in 3:
		var query_column := (query_axis + 1) % 3
		var query_row := (query_axis + 2) % 3
		var query_bounds := Rect2(Vector2(world_minimum[query_column], world_minimum[query_row]), Vector2(world_maximum[query_column] - world_minimum[query_column], world_maximum[query_row] - world_minimum[query_row]))
		var query_depth_min := world_minimum[query_axis]
		var query_depth_max := world_maximum[query_axis]
		for query_sign in [-1, 1]:
			reference.collect_triangles_on_plane(Vector2i(query_axis, query_sign), query_bounds, query_depth_min, query_depth_max, found)
	return found.keys()


static func _rasterize_reference_triangle(triangle: int, context: Dictionary) -> void:
	var reference = context["reference"]
	var indices: PackedInt32Array = reference.indices
	var first_index: int = indices[triangle * 3]
	var second_index: int = indices[triangle * 3 + 1]
	var third_index: int = indices[triangle * 3 + 2]
	var first: Vector3 = reference.positions[first_index]
	var second: Vector3 = reference.positions[second_index]
	var third: Vector3 = reference.positions[third_index]
	var normal := (second - first).cross(third - first)
	if normal.length_squared() <= AREA_EPSILON:
		return
	var surface := {
		"first": first,
		"second": second,
		"third": third,
		"normal": -normal.normalized(),
		"first_base": first_index * STRIDE,
		"second_base": second_index * STRIDE,
		"third_base": third_index * STRIDE,
	}
	if not _reference_triangle_reaches(context, surface):
		return
	var rectangle := _reference_triangle_rectangle(context, surface)
	var stride: int = context["size"].x
	var inside: PackedByteArray = context["inside"]
	var sample_points: PackedVector3Array = context["sample_points"]
	var sample_normals: PackedVector3Array = context["sample_normals"]
	var best_distance: PackedFloat32Array = context["best_distance"]
	var best_frame: PackedByteArray = context["best_frame"]
	var material_written: PackedByteArray = context["material_written"]
	var filled: PackedByteArray = context["filled"]
	var origin: Vector3 = context["origin"]
	var axis: Vector3 = context["axis"]
	var surface_normal: Vector3 = surface["normal"]
	var distance_limit := REFERENCE_MAX_DISTANCE * REFERENCE_MAX_DISTANCE
	var triangle_edge_first := second - first
	var triangle_edge_second := third - first
	for y in range(rectangle.position.y, rectangle.end.y):
		var row := y * stride
		for x in range(rectangle.position.x, rectangle.end.x):
			var texel := row + x
			var point := sample_points[texel]
			if sample_normals[texel].dot(surface_normal) < REFERENCE_NORMAL_DOT:
				continue
			var offset := point - first
			var dot_first := triangle_edge_first.dot(offset)
			var dot_second := triangle_edge_second.dot(offset)
			var sample_first := 0.0
			var sample_second := 0.0
			var sample_third := 0.0
			var sample_distance := 0.0
			if dot_first <= 0.0 and dot_second <= 0.0:
				sample_first = 1.0
				sample_distance = point.distance_squared_to(first)
			else:
				var second_offset := point - second
				var dot_third := triangle_edge_first.dot(second_offset)
				var dot_fourth := triangle_edge_second.dot(second_offset)
				if dot_third >= 0.0 and dot_fourth <= dot_third:
					sample_second = 1.0
					sample_distance = point.distance_squared_to(second)
				else:
					var third_edge := dot_first * dot_fourth - dot_third * dot_second
					if third_edge <= 0.0 and dot_first >= 0.0 and dot_third <= 0.0:
						var weight := dot_first / (dot_first - dot_third)
						sample_first = 1.0 - weight
						sample_second = weight
						sample_distance = point.distance_squared_to(first + triangle_edge_first * weight)
					else:
						var third_offset := point - third
						var dot_fifth := triangle_edge_first.dot(third_offset)
						var dot_sixth := triangle_edge_second.dot(third_offset)
						if dot_sixth >= 0.0 and dot_fifth <= dot_sixth:
							sample_third = 1.0
							sample_distance = point.distance_squared_to(third)
						else:
							var second_edge := dot_fifth * dot_second - dot_first * dot_sixth
							if second_edge <= 0.0 and dot_second >= 0.0 and dot_sixth <= 0.0:
								var weight := dot_second / (dot_second - dot_sixth)
								sample_first = 1.0 - weight
								sample_third = weight
								sample_distance = point.distance_squared_to(first + triangle_edge_second * weight)
							else:
								var first_edge := dot_third * dot_sixth - dot_fifth * dot_fourth
								if first_edge <= 0.0 and dot_fourth - dot_third >= 0.0 and dot_fifth - dot_sixth >= 0.0:
									var weight := (dot_fourth - dot_third) / ((dot_fourth - dot_third) + (dot_fifth - dot_sixth))
									sample_second = 1.0 - weight
									sample_third = weight
									sample_distance = point.distance_squared_to(second + (third - second) * weight)
								else:
									var denominator := first_edge + second_edge + third_edge
									if absf(denominator) <= AREA_EPSILON:
										sample_first = 1.0
										sample_distance = point.distance_squared_to(first)
									else:
										var second_weight := second_edge / denominator
										var third_weight := third_edge / denominator
										sample_first = 1.0 - second_weight - third_weight
										sample_second = second_weight
										sample_third = third_weight
										sample_distance = point.distance_squared_to(first + triangle_edge_first * second_weight + triangle_edge_second * third_weight)
			if sample_distance > distance_limit:
				continue
			var best: float = best_distance[texel]
			if sample_distance > best + REFERENCE_TIE_DISTANCE:
				continue
			var frame_matches := _reference_matches_frame(surface, point, texel, context)
			if sample_distance > best - REFERENCE_TIE_DISTANCE:
				if not frame_matches or best_frame[texel] != 0:
					continue
			var closest := first * sample_first + second * sample_second + third * sample_third
			if inside[texel] == 0 and absf((closest - origin).dot(axis)) > REFERENCE_GUTTER_DEPTH:
				continue
			best_distance[texel] = sample_distance
			best_frame[texel] = 1 if frame_matches else 0
			material_written[texel] = 1
			filled[texel] = 1
			_write_reference_material(texel, Vector3(sample_first, sample_second, sample_third), surface, context)


static func _reference_triangle_reaches(context: Dictionary, surface: Dictionary) -> bool:
	var origin: Vector3 = context["origin"]
	var axis: Vector3 = context["axis"]
	var first: Vector3 = surface["first"]
	var second: Vector3 = surface["second"]
	var third: Vector3 = surface["third"]
	var first_depth := (first - origin).dot(axis)
	var second_depth := (second - origin).dot(axis)
	var third_depth := (third - origin).dot(axis)
	if maxf(first_depth, maxf(second_depth, third_depth)) < context["depth_min"]:
		return false
	return minf(first_depth, minf(second_depth, third_depth)) <= context["depth_max"]


static func _reference_triangle_rectangle(context: Dictionary, surface: Dictionary) -> Rect2i:
	var origin: Vector3 = context["origin"]
	var tangent: Vector3 = context["tangent"]
	var bitangent: Vector3 = context["bitangent"]
	var density: float = context["density"]
	var minimum: Vector2 = context["minimum"]
	var size: Vector2i = context["size"]
	var first_uv := Vector2((surface["first"] - origin).dot(tangent), (surface["first"] - origin).dot(bitangent))
	var second_uv := Vector2((surface["second"] - origin).dot(tangent), (surface["second"] - origin).dot(bitangent))
	var third_uv := Vector2((surface["third"] - origin).dot(tangent), (surface["third"] - origin).dot(bitangent))
	var point0 := (first_uv - minimum) * density
	var point1 := (second_uv - minimum) * density
	var point2 := (third_uv - minimum) * density
	if absf((point1 - point0).cross(point2 - point0)) <= AREA_EPSILON:
		return Rect2i()
	var margin := ceili(REFERENCE_MAX_DISTANCE * density)
	var low := Vector2i(
		maxi(0, floori(minf(minf(point0.x, point1.x), point2.x)) - margin),
		maxi(0, floori(minf(minf(point0.y, point1.y), point2.y)) - margin)
	)
	var high := Vector2i(
		mini(size.x - 1, ceili(maxf(maxf(point0.x, point1.x), point2.x)) + margin),
		mini(size.y - 1, ceili(maxf(maxf(point0.y, point1.y), point2.y)) + margin)
	)
	if high.x < low.x or high.y < low.y:
		return Rect2i()
	return Rect2i(low, high - low + Vector2i.ONE)


static func _reference_matches_frame(surface: Dictionary, point: Vector3, texel: int, context: Dictionary) -> bool:
	var frame: VoxelFrame = context["frame"]
	if frame == null:
		return false
	var values: PackedFloat32Array = context["reference"].values
	var first_base: int = surface["first_base"]
	var second_base: int = surface["second_base"]
	var third_base: int = surface["third_base"]
	for component in STRIDE:
		if values[first_base + component] != values[second_base + component] or values[first_base + component] != values[third_base + component]:
			return false
	var normal: Vector3 = context["sample_normals"][texel]
	var cell := Vector3i((point - normal * 0.5).round())
	var material := _frame_material(frame, point, normal, cell, context["cell_materials"])
	for component in STRIDE:
		if absf(values[first_base + component] - material[component]) > 0.0001:
			return false
	return true


static func _write_reference_material(texel: int, weights: Vector3, surface: Dictionary, context: Dictionary) -> void:
	var values: PackedFloat32Array = context["reference"].values
	var image: PackedFloat32Array = context["image"]
	var base := texel * STRIDE
	var first_base: int = surface["first_base"]
	var second_base: int = surface["second_base"]
	var third_base: int = surface["third_base"]
	for component in STRIDE:
		var first_value := values[first_base + component]
		var second_value := values[second_base + component]
		var third_value := values[third_base + component]
		if first_value == second_value and first_value == third_value:
			image[base + component] = first_value
		else:
			image[base + component] = first_value * weights.x + second_value * weights.y + third_value * weights.z


static func _texel_material(frame: VoxelFrame, material_reference, point: Vector3, face_normal: Vector3, cell: Vector3i, cache: Dictionary, uniform_cache: Dictionary) -> PackedFloat32Array:
	if frame != null:
		var cached: Variant = uniform_cache.get(cell, null)
		if cached is PackedFloat32Array:
			return cached
		if material_reference == null:
			var direct := _frame_material(frame, point, face_normal, cell, cache)
			uniform_cache[cell] = direct
			return direct
		if cached == null:
			var material := _frame_material(frame, point, face_normal, cell, cache)
			if _cell_neighborhood_uniform(frame, cell, material):
				uniform_cache[cell] = material
				return material
			uniform_cache[cell] = false
	if material_reference != null:
		var sampled: Variant = material_reference.material_at(point)
		if sampled is PackedFloat32Array and not sampled.is_empty() and sampled[3] > 0.0:
			return sampled
	if frame == null:
		return PackedFloat32Array()
	return _frame_material(frame, point, face_normal, cell, cache)


static func _cell_neighborhood_uniform(frame: VoxelFrame, cell: Vector3i, material: PackedFloat32Array) -> bool:
	if material.is_empty():
		return false
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				var probe := cell + Vector3i(x, y, z)
				if not frame.has(probe):
					continue
				if not frame.matches(probe, material):
					return false
	return true


static func _frame_material(frame: VoxelFrame, point: Vector3, face_normal: Vector3, cell: Vector3i, cache: Dictionary) -> PackedFloat32Array:
	var material: PackedFloat32Array = cache.get(cell, PackedFloat32Array())
	if not material.is_empty():
		return material
	if frame.has(cell):
		material = frame.get_material(cell)
	else:
		var best := INF
		var best_cell := cell
		var found := false
		for z in range(-1, 2):
			for y in range(-1, 2):
				for x in range(-1, 2):
					var candidate := cell + Vector3i(x, y, z)
					if not frame.has(candidate):
						continue
					var distance := (Vector3(candidate) - point).length_squared()
					if distance < best:
						best = distance
						best_cell = candidate
						found = true
		if not found:
			var opposite := Vector3i((point + face_normal * 0.5).round())
			if frame.has(opposite):
				best_cell = opposite
				found = true
		material = frame.get_material(best_cell) if found else VoxelFrame.material(Color.WHITE)
	cache[cell] = material
	return material


static func _emit_chart(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, field: Dictionary, island: Dictionary, uv_positions: PackedVector3Array, uv_normals: PackedVector3Array, uv_indices: PackedInt32Array, patch_ids: PackedInt32Array, local_uvs: PackedVector2Array) -> void:
	var emitted := {}
	var minimum: Vector2 = island.min
	var size: Vector2i = island.size
	var density: float = island.density
	var patch: int = island.patch
	for triangle: int in chart.triangles:
		var points: PackedVector2Array = chart.points[triangle]
		for corner in 3:
			var source := indices[triangle * 3 + corner]
			var point := points[corner]
			var key := _corner_key(vertex_ids[source], point)
			var uv_index: int = emitted.get(key, -1)
			if uv_index < 0:
				uv_index = uv_positions.size()
				emitted[key] = uv_index
				var normal: Vector3 = field.normals.get(key, Vector3.UP)
				uv_positions.append(positions[source])
				uv_normals.append(normal)
				patch_ids.append(patch)
				local_uvs.append(((point - minimum) * density) / Vector2(size))
			uv_indices.append(uv_index)


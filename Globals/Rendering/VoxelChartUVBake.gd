extends RefCounted


const STRIDE := VoxelFrame.MATERIAL_STRIDE
const MARGIN := 1
const MAX_PATCH_SIZE := 4096
const CHART_TRIANGLE_LIMIT := 65536
const AREA_EPSILON := 0.00000000000001
const BARY_EPSILON := 0.00001
const SAT_EPSILON := 0.000001
const UV_QUANTUM := 1024.0
const FLAT_NORMAL := 0xFFFF8080
const PROJECT_MIN_DOT := 0.95
const STABLE_PLANE_DOT := 0.9999

static var profile := false
static var verbose := false
static var profile_us := {}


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
	var charts := _build_charts(positions, indices, vertex_ids, edges, density, checkpoint, stable_triangles)
	_profile_add("charts", charts_started)
	if profile:
		print("MEASURE chart_partition: charts=%d charts_ms=%d" % [charts.size(), int(profile_us.get("charts", 0)) / 1000])
	if charts.is_empty():
		return []
	var uv_positions := PackedVector3Array()
	var uv_normals := PackedVector3Array()
	var uv_tangents := PackedFloat32Array()
	var uv_indices := PackedInt32Array()
	var patch_ids := PackedInt32Array()
	var local_uvs := PackedVector2Array()
	var chart_loop_started := Time.get_ticks_usec()
	var chart_processed := 0
	for chart: Dictionary in charts:
		if not checkpoint.call(uv_positions.size()):
			return []
		var chart_started := Time.get_ticks_usec()
		var chart_globals := global_normals
		if chart.get("stable", false) and not stable_global_normals.is_empty():
			chart_globals = stable_global_normals
		var field := _smooth_field(chart, positions, indices, vertex_ids, triangle_normals, triangle_areas, chart_globals, smooth_field)
		var island := _bake_chart(chart, positions, normals, indices, corner_materials, material_table, frame, vertex_ids, triangle_normals, field, material_reference, atlas, checkpoint, density, smooth_field)
		if island.is_empty():
			return []
		_emit_chart(chart, positions, indices, vertex_ids, field, island, uv_positions, uv_normals, uv_tangents, uv_indices, patch_ids, local_uvs)
		_profile_add("chart_bake", chart_started)
		chart_processed += 1
		if profile and verbose and (chart_processed % 8 == 0 or Time.get_ticks_usec() - chart_started > 1000000):
			print("MEASURE chart_progress: chart=%d/%d triangles=%d chart_ms=%d total_ms=%d" % [chart_processed, charts.size(), chart.triangles.size(), (Time.get_ticks_usec() - chart_started) / 1000, (Time.get_ticks_usec() - chart_loop_started) / 1000])
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = uv_positions
	result[Mesh.ARRAY_NORMAL] = uv_normals
	result[Mesh.ARRAY_TANGENT] = uv_tangents
	result[Mesh.ARRAY_INDEX] = uv_indices
	result[Mesh.ARRAY_TEX_UV] = patch_ids
	result[Mesh.ARRAY_TEX_UV2] = local_uvs
	if profile:
		profile_us["total"] = Time.get_ticks_usec() - total_started
		print("MEASURE chart_profile: triangles=%d charts=%d %s" % [triangle_count, charts.size(), _profile_line()])
	return result


static func _profile_add(key: String, started: int) -> void:
	if profile:
		var elapsed := Time.get_ticks_usec() - started
		profile_us[key] = int(profile_us.get(key, 0)) + elapsed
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


static func _build_charts(positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, edges: Dictionary, density: float, checkpoint: Callable, stable_triangles := PackedByteArray()) -> Array:
	var triangle_count := indices.size() / 3
	var stable_mode := stable_triangles.size() == triangle_count
	var seeds: Array[int] = []
	if stable_mode:
		for triangle in triangle_count:
			if stable_triangles[triangle] != 0:
				seeds.append(triangle)
	for triangle in triangle_count:
		seeds.append(triangle)
	var chart_of := PackedInt32Array()
	chart_of.resize(triangle_count)
	chart_of.fill(-1)
	var charts: Array = []
	for seed in seeds:
		if not checkpoint.call(seed):
			return []
		if chart_of[seed] >= 0:
			continue
		var chart := _new_chart(seed, positions, indices)
		chart.density = density
		chart.stable = stable_mode and stable_triangles[seed] != 0
		chart_of[seed] = charts.size()
		var queue: Array[int] = [seed]
		var cursor := 0
		while cursor < queue.size() and chart.triangles.size() < CHART_TRIANGLE_LIMIT:
			var current: int = queue[cursor]
			cursor += 1
			if current % 512 == 0 and not checkpoint.call(current):
				return []
			for corner in 3:
				var first: int = vertex_ids[indices[current * 3 + corner]]
				var second: int = vertex_ids[indices[current * 3 + (corner + 1) % 3]]
				var key := Vector2i(mini(first, second), maxi(first, second))
				for neighbor: int in edges[key]:
					if neighbor == current or chart_of[neighbor] >= 0:
						continue
					if stable_mode and (stable_triangles[neighbor] != 0) != chart.stable:
						continue
					var placed := _try_project(chart, neighbor, positions, indices)
					if not placed:
						continue
					chart_of[neighbor] = charts.size()
					queue.append(neighbor)
		charts.append(chart)
	return charts


static func _new_chart(seed: int, positions: PackedVector3Array, indices: PackedInt32Array) -> Dictionary:
	var first := positions[indices[seed * 3]]
	var second := positions[indices[seed * 3 + 1]]
	var third := positions[indices[seed * 3 + 2]]
	var winding := (second - first).cross(third - first)
	var normal := -winding.normalized() if winding.length_squared() > AREA_EPSILON else Vector3.UP
	var points := PackedVector2Array()
	var tangent := _axis_tangent(normal)
	var bitangent := normal.cross(tangent)
	for corner in 3:
		var point := positions[indices[seed * 3 + corner]] - first
		points.append(Vector2(point.dot(tangent), point.dot(bitangent)))
	var chart := {"triangles": [seed], "points": {seed: points}, "grid": {}, "cell": maxf((second - first).length(), 0.5), "origin": first, "axis": normal, "tangent": tangent, "bitangent": bitangent, "stable": false, "min": points[0].min(points[1]).min(points[2]), "max": points[0].max(points[1]).max(points[2])}
	_add_to_grid(chart, seed, points)
	return chart


static func _axis_tangent(normal: Vector3) -> Vector3:
	var tangent := Vector3.RIGHT - normal * normal.x
	if tangent.length_squared() <= AREA_EPSILON:
		tangent = Vector3.UP - normal * normal.y
	if tangent.length_squared() <= AREA_EPSILON:
		tangent = Vector3.FORWARD - normal * normal.z
	return tangent.normalized()


static func _try_project(chart: Dictionary, triangle: int, positions: PackedVector3Array, indices: PackedInt32Array) -> bool:
	var first := positions[indices[triangle * 3]]
	var second := positions[indices[triangle * 3 + 1]]
	var third := positions[indices[triangle * 3 + 2]]
	var winding := (second - first).cross(third - first)
	if winding.length_squared() <= AREA_EPSILON:
		return false
	var normal := -winding.normalized()
	if chart.get("stable", false) and normal.dot(chart.axis) < STABLE_PLANE_DOT:
		return false
	if normal.dot(chart.axis) <= PROJECT_MIN_DOT:
		return false
	var origin: Vector3 = chart.origin
	var tangent: Vector3 = chart.tangent
	var bitangent: Vector3 = chart.bitangent
	var points := PackedVector2Array()
	for point: Vector3 in [first, second, third]:
		var offset := point - origin
		points.append(Vector2(offset.dot(tangent), offset.dot(bitangent)))
	if _overlaps(chart, triangle, points):
		return false
	var minimum: Vector2 = chart.min.min(points[0]).min(points[1]).min(points[2])
	var maximum: Vector2 = chart.max.max(points[0]).max(points[1]).max(points[2])
	if maxf(maximum.x - minimum.x, maximum.y - minimum.y) > MAX_PATCH_SIZE / maxf(chart.density, 1.0):
		return false
	chart.min = minimum
	chart.max = maximum
	chart.triangles.append(triangle)
	chart.points[triangle] = points
	_add_to_grid(chart, triangle, points)
	return true


static func _add_to_grid(chart: Dictionary, triangle: int, points: PackedVector2Array) -> void:
	var cell_size: float = chart.cell
	var low := Vector2i(floori(minf(points[0].x, minf(points[1].x, points[2].x)) / cell_size), floori(minf(points[0].y, minf(points[1].y, points[2].y)) / cell_size))
	var high := Vector2i(floori(maxf(points[0].x, maxf(points[1].x, points[2].x)) / cell_size), floori(maxf(points[0].y, maxf(points[1].y, points[2].y)) / cell_size))
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var key := Vector2i(x, y)
			var bucket: Array = chart.grid.get(key, [])
			if bucket.is_empty():
				chart.grid[key] = bucket
			bucket.append(triangle)


static func _overlaps(chart: Dictionary, triangle: int, points: PackedVector2Array) -> bool:
	var cell_size: float = chart.cell
	var low := Vector2i(floori(minf(points[0].x, minf(points[1].x, points[2].x)) / cell_size), floori(minf(points[0].y, minf(points[1].y, points[2].y)) / cell_size))
	var high := Vector2i(floori(maxf(points[0].x, maxf(points[1].x, points[2].x)) / cell_size), floori(maxf(points[0].y, maxf(points[1].y, points[2].y)) / cell_size))
	var tested := {}
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			for other: int in chart.grid.get(Vector2i(x, y), []):
				if other == triangle or tested.has(other):
					continue
				tested[other] = true
				if _triangles_overlap(points, chart.points[other]):
					return true
	return false


static func _triangles_overlap(first: PackedVector2Array, second: PackedVector2Array) -> bool:
	for polygon: PackedVector2Array in [first, second]:
		for corner in 3:
			var edge := polygon[(corner + 1) % 3] - polygon[corner]
			var axis := Vector2(-edge.y, edge.x)
			var first_min := INF
			var first_max := -INF
			for point: Vector2 in first:
				var value := point.dot(axis)
				first_min = minf(first_min, value)
				first_max = maxf(first_max, value)
			var second_min := INF
			var second_max := -INF
			for point: Vector2 in second:
				var value := point.dot(axis)
				second_min = minf(second_min, value)
				second_max = maxf(second_max, value)
			if first_max < second_min + SAT_EPSILON or second_max < first_min + SAT_EPSILON:
				return false
	return true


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
		var low_x := maxi(MARGIN, floori((low.x - minimum.x) * density + MARGIN) - 2)
		var high_x := mini(size.x - MARGIN - 1, ceili((high.x - minimum.x) * density + MARGIN) + 2)
		var low_y := maxi(MARGIN, floori((low.y - minimum.y) * density + MARGIN) - 2)
		var high_y := mini(size.y - MARGIN - 1, ceili((high.y - minimum.y) * density + MARGIN) + 2)
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				var texel := y * size.x + x
				if filled[texel] != 0:
					continue
				var point := Vector2((x + 0.5 - MARGIN) / density + minimum.x, (y + 0.5 - MARGIN) / density + minimum.y)
				var closest := _closest_triangle_point(point, points)
				if point.distance_squared_to(closest) > radius * radius:
					continue
				filled[texel] = 1
				result.append({"texel": texel, "triangle": triangle, "weights": _triangle_weights(points, closest)})
	return result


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


static func _smooth_field(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, triangle_normals: PackedVector3Array, triangle_areas: PackedFloat32Array, global_normals: Dictionary, smooth_field: bool) -> Dictionary:
	var normal_sums := {}
	var tangent_sums := {}
	var fallback := Vector3.ZERO
	for triangle: int in chart.triangles:
		var normal := triangle_normals[triangle]
		var area := triangle_areas[triangle]
		if area <= 0.0:
			continue
		var tangent := _triangle_tangent(chart, triangle, positions, indices)
		if fallback.is_zero_approx():
			fallback = tangent
		var points: PackedVector2Array = chart.points[triangle]
		for corner in 3:
			var id: int = vertex_ids[indices[triangle * 3 + corner]]
			var key := _corner_key(id, points[corner])
			normal_sums[key] = normal_sums.get(key, Vector3.ZERO) + normal * area
			tangent_sums[key] = tangent_sums.get(key, Vector3.ZERO) + tangent * area
	var field := {"normals": {}, "tangents": {}}
	for key: Vector3i in normal_sums:
		var normal: Vector3
		if smooth_field and global_normals.has(key.z):
			normal = global_normals[key.z]
		else:
			normal = normal_sums[key]
			normal = normal.normalized() if normal.length_squared() > AREA_EPSILON else Vector3.UP
		var tangent: Vector3 = tangent_sums[key]
		tangent -= normal * normal.dot(tangent)
		if tangent.length_squared() <= AREA_EPSILON:
			tangent = fallback - normal * normal.dot(fallback)
		if tangent.length_squared() <= AREA_EPSILON:
			tangent = normal.cross(Vector3.RIGHT)
		if tangent.length_squared() <= AREA_EPSILON:
			tangent = normal.cross(Vector3.UP)
		field.normals[key] = normal
		field.tangents[key] = tangent.normalized()
	return field


static func _triangle_tangent(chart: Dictionary, triangle: int, positions: PackedVector3Array, indices: PackedInt32Array) -> Vector3:
	var points: PackedVector2Array = chart.points[triangle]
	var first := positions[indices[triangle * 3]]
	var edge_first := positions[indices[triangle * 3 + 1]] - first
	var edge_second := positions[indices[triangle * 3 + 2]] - first
	var uv_first := points[1] - points[0]
	var uv_second := points[2] - points[0]
	var determinant := uv_first.x * uv_second.y - uv_first.y * uv_second.x
	if absf(determinant) <= AREA_EPSILON:
		var fallback := edge_first
		return fallback.normalized() if fallback.length_squared() > AREA_EPSILON else Vector3.RIGHT
	var tangent := (edge_first * uv_second.y - edge_second * uv_first.y) / determinant
	return tangent.normalized() if tangent.length_squared() > AREA_EPSILON else Vector3.RIGHT


static func _bake_chart(chart: Dictionary, positions: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, vertex_ids: PackedInt32Array, triangle_normals: PackedVector3Array, field: Dictionary, material_reference, atlas: RefCounted, checkpoint: Callable, density: float, smooth_field: bool) -> Dictionary:
	var init_started := Time.get_ticks_usec()
	chart.density = density
	var minimum: Vector2 = chart.min
	var maximum: Vector2 = chart.max
	var extent := maximum - minimum
	var content := Vector2i(maxi(roundi(extent.x * density) + 1, 1), maxi(roundi(extent.y * density) + 1, 1))
	var size := content + Vector2i(MARGIN * 2, MARGIN * 2)
	if size.x > MAX_PATCH_SIZE or size.y > MAX_PATCH_SIZE:
		return {}
	if profile and verbose:
		print("MEASURE chart_patch_begin: size=%s triangles=%d" % [size, chart.triangles.size()])
	var image := PackedFloat32Array()
	image.resize(size.x * size.y * STRIDE)
	var normal_texels := PackedByteArray()
	normal_texels.resize(size.x * size.y * 4)
	for texel in size.x * size.y:
		normal_texels.encode_u32(texel * 4, FLAT_NORMAL)
	var filled := PackedByteArray()
	filled.resize(size.x * size.y)
	var cell_materials := {}
	var uniform_cells := {}
	var triangle_filled := PackedByteArray()
	triangle_filled.resize(chart.triangles.size())
	var use_reference_raster: bool = material_reference != null
	var shape_depth := PackedFloat32Array()
	var shape_points := PackedVector3Array()
	var shape_triangles := PackedInt32Array()
	var material_written := PackedByteArray()
	if use_reference_raster:
		shape_depth.resize(size.x * size.y)
		shape_depth.fill(INF)
		shape_points.resize(size.x * size.y)
		shape_triangles.resize(size.x * size.y)
		material_written.resize(size.x * size.y)
	_profile_add("patch_init", init_started)
	var raster_started := Time.get_ticks_usec()
	for chart_index in chart.triangles.size():
		var triangle: int = chart.triangles[chart_index]
		if not checkpoint.call(triangle):
			return {}
		var points: PackedVector2Array = chart.points[triangle]
		var point0 := (points[0] - minimum) * density + Vector2(MARGIN, MARGIN)
		var point1 := (points[1] - minimum) * density + Vector2(MARGIN, MARGIN)
		var point2 := (points[2] - minimum) * density + Vector2(MARGIN, MARGIN)
		var edge1 := point1 - point0
		var edge2 := point2 - point0
		var determinant := edge1.cross(edge2)
		if absf(determinant) <= AREA_EPSILON:
			continue
		var low_x := maxi(0, floori(minf(minf(point0.x, point1.x), point2.x)))
		var high_x := mini(size.x - 1, ceili(maxf(maxf(point0.x, point1.x), point2.x)))
		var low_y := maxi(0, floori(minf(minf(point0.y, point1.y), point2.y)))
		var high_y := mini(size.y - 1, ceili(maxf(maxf(point0.y, point1.y), point2.y)))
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
		var key0 := _corner_key(vertex_ids[first], points[0])
		var key1 := _corner_key(vertex_ids[second], points[1])
		var key2 := _corner_key(vertex_ids[third], points[2])
		var normal0: Vector3 = field.normals.get(key0, Vector3.UP)
		var normal1: Vector3 = field.normals.get(key1, Vector3.UP)
		var normal2: Vector3 = field.normals.get(key2, Vector3.UP)
		var tangent0: Vector3 = field.tangents.get(key0, Vector3.RIGHT)
		var tangent1: Vector3 = field.tangents.get(key1, Vector3.RIGHT)
		var tangent2: Vector3 = field.tangents.get(key2, Vector3.RIGHT)
		var face_normal := triangle_normals[triangle]
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				var offset := Vector2(x + 0.5, y + 0.5) - point0
				var second_weight := offset.cross(edge2) / determinant
				var third_weight := edge1.cross(offset) / determinant
				var first_weight := 1.0 - second_weight - third_weight
				if first_weight < -BARY_EPSILON or second_weight < -BARY_EPSILON or third_weight < -BARY_EPSILON:
					continue
				var texel := y * size.x + x
				var base := texel * STRIDE
				var point := positions[first] * first_weight + positions[second] * second_weight + positions[third] * third_weight
				if use_reference_raster:
					shape_points[texel] = point
					shape_triangles[texel] = triangle
					shape_depth[texel] = (point - chart.origin).dot(chart.axis)
				elif frame == null and material_reference == null:
					for component in STRIDE:
						image[base + component] = material_table[material0 + component] * first_weight + material_table[material1 + component] * second_weight + material_table[material2 + component] * third_weight
				else:
					var cell := Vector3i((point - face_normal * 0.5).round())
					var material := _texel_material(frame, material_reference, point, face_normal, cell, cell_materials, uniform_cells)
					for component in STRIDE:
						image[base + component] = material[component]
				var smooth_normal := (normal0 * first_weight + normal1 * second_weight + normal2 * third_weight).normalized()
				var tangent := (tangent0 * first_weight + tangent1 * second_weight + tangent2 * third_weight)
				tangent -= smooth_normal * smooth_normal.dot(tangent)
				tangent = tangent.normalized() if tangent.length_squared() > AREA_EPSILON else tangent0
				var bitangent := smooth_normal.cross(tangent)
				var detail: Vector3 = (normals[first] * first_weight + normals[second] * second_weight + normals[third] * third_weight)
				if smooth_field:
					detail = smooth_normal
				elif detail.length_squared() <= AREA_EPSILON:
					detail = face_normal
				else:
					detail = detail.normalized()
				var encoded := Vector3(detail.dot(tangent), detail.dot(bitangent), detail.dot(smooth_normal))
				if encoded.length_squared() > AREA_EPSILON:
					encoded = encoded.normalized()
				if encoded.z > 0.999:
					encoded = Vector3(0.0, 0.0, 1.0)
				encoded = encoded * 0.5 + Vector3(0.5, 0.5, 0.5)
				normal_texels[texel * 4] = roundi(clampf(encoded.x * 255.0, 0.0, 255.0))
				normal_texels[texel * 4 + 1] = roundi(clampf(encoded.y * 255.0, 0.0, 255.0))
				normal_texels[texel * 4 + 2] = roundi(clampf(encoded.z * 255.0, 0.0, 255.0))
				normal_texels[texel * 4 + 3] = 255
				filled[texel] = 1
				triangle_filled[chart_index] = 1
	var uncovered := _cover_triangles(chart, filled, size, minimum, density, triangle_filled)
	for fill: Dictionary in uncovered:
		var texel: int = fill.texel
		var triangle: int = fill.triangle
		var weights: Vector3 = fill.weights
		var points: PackedVector2Array = chart.points[triangle]
		var first := indices[triangle * 3]
		var second := indices[triangle * 3 + 1]
		var third := indices[triangle * 3 + 2]
		var point := positions[first] * weights.x + positions[second] * weights.y + positions[third] * weights.z
		var base := texel * STRIDE
		if use_reference_raster:
			shape_points[texel] = point
			shape_triangles[texel] = triangle
			shape_depth[texel] = (point - chart.origin).dot(chart.axis)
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
		var key0 := _corner_key(vertex_ids[first], points[0])
		var key1 := _corner_key(vertex_ids[second], points[1])
		var key2 := _corner_key(vertex_ids[third], points[2])
		var normal0: Vector3 = field.normals.get(key0, Vector3.UP)
		var normal1: Vector3 = field.normals.get(key1, Vector3.UP)
		var normal2: Vector3 = field.normals.get(key2, Vector3.UP)
		var tangent0: Vector3 = field.tangents.get(key0, Vector3.RIGHT)
		var tangent1: Vector3 = field.tangents.get(key1, Vector3.RIGHT)
		var tangent2: Vector3 = field.tangents.get(key2, Vector3.RIGHT)
		var smooth_normal := (normal0 * weights.x + normal1 * weights.y + normal2 * weights.z).normalized()
		var tangent := (tangent0 * weights.x + tangent1 * weights.y + tangent2 * weights.z)
		tangent -= smooth_normal * smooth_normal.dot(tangent)
		tangent = tangent.normalized() if tangent.length_squared() > AREA_EPSILON else tangent0
		var bitangent := smooth_normal.cross(tangent)
		var detail: Vector3 = (normals[first] * weights.x + normals[second] * weights.y + normals[third] * weights.z)
		if smooth_field:
			detail = smooth_normal
		elif detail.length_squared() <= AREA_EPSILON:
			detail = triangle_normals[triangle]
		else:
			detail = detail.normalized()
		var encoded := Vector3(detail.dot(tangent), detail.dot(bitangent), detail.dot(smooth_normal))
		if encoded.length_squared() > AREA_EPSILON:
			encoded = encoded.normalized()
		if encoded.z > 0.999:
			encoded = Vector3(0.0, 0.0, 1.0)
		encoded = encoded * 0.5 + Vector3(0.5, 0.5, 0.5)
		normal_texels[texel * 4] = roundi(clampf(encoded.x * 255.0, 0.0, 255.0))
		normal_texels[texel * 4 + 1] = roundi(clampf(encoded.y * 255.0, 0.0, 255.0))
		normal_texels[texel * 4 + 2] = roundi(clampf(encoded.z * 255.0, 0.0, 255.0))
		normal_texels[texel * 4 + 3] = 255
		filled[texel] = 1
	_profile_add("patch_raster", raster_started)
	var reference_started := Time.get_ticks_usec()
	if use_reference_raster:
		_rasterize_reference(chart, material_reference, positions, indices, triangle_normals, frame, density, minimum, size, filled, shape_depth, shape_points, shape_triangles, image, material_written, cell_materials, uniform_cells)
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
				for component in 4:
					normal_texels[texel * 4 + component] = normal_texels[source * 4 + component]
				filled[texel] = 1
				queue.append(texel)
	_profile_add("patch_dilate", dilate_started)
	var patch_started := Time.get_ticks_usec()
	var patch: int = atlas.add_patch(image, size, checkpoint, normal_texels)
	_profile_add("patch_add", patch_started)
	if patch < 0:
		return {}
	return {"patch": patch, "min": minimum, "size": size, "density": density}


static func _rasterize_reference(chart: Dictionary, reference, positions: PackedVector3Array, indices: PackedInt32Array, triangle_normals: PackedVector3Array, frame: VoxelFrame, density: float, minimum: Vector2, size: Vector2i, filled: PackedByteArray, shape_depth: PackedFloat32Array, shape_points: PackedVector3Array, shape_triangles: PackedInt32Array, image: PackedFloat32Array, material_written: PackedByteArray, cell_materials: Dictionary, uniform_cells: Dictionary) -> void:
	var tangent: Vector3 = chart.tangent
	var bitangent: Vector3 = chart.bitangent
	var origin: Vector3 = chart.origin
	var depth_min := INF
	var depth_max := -INF
	var world_minimum := Vector3(INF, INF, INF)
	var world_maximum := Vector3(-INF, -INF, -INF)
	for triangle: int in chart.triangles:
		for corner in 3:
			var point := positions[indices[triangle * 3 + corner]]
			var depth := (point - origin).dot(chart.axis)
			depth_min = minf(depth_min, depth)
			depth_max = maxf(depth_max, depth)
			world_minimum = world_minimum.min(point)
			world_maximum = world_maximum.max(point)
	depth_min -= 1.0
	depth_max += 1.0
	var found := {}
	var collect_started := Time.get_ticks_usec()
	for query_axis in 3:
		var query_column := (query_axis + 1) % 3
		var query_row := (query_axis + 2) % 3
		var query_bounds := Rect2(Vector2(world_minimum[query_column], world_minimum[query_row]), Vector2(world_maximum[query_column] - world_minimum[query_column], world_maximum[query_row] - world_minimum[query_row])).grow(1.0)
		var query_depth_min := world_minimum[query_axis] - 1.0
		var query_depth_max := world_maximum[query_axis] + 1.0
		for query_sign in [-1, 1]:
			reference.collect_triangles_on_plane(Vector2i(query_axis, query_sign), query_bounds, query_depth_min, query_depth_max, found)
	_profile_add("reference_collect", collect_started)
	var candidates: Array = found.keys()
	var raster_started := Time.get_ticks_usec()
	var best_error := PackedFloat32Array()
	best_error.resize(size.x * size.y)
	best_error.fill(INF)
	var reference_indices: PackedInt32Array = reference.indices
	var reference_positions: PackedVector3Array = reference.positions
	var reference_values: PackedFloat32Array = reference.values
	for triangle: int in candidates:
		var first_index := reference_indices[triangle * 3]
		var second_index := reference_indices[triangle * 3 + 1]
		var third_index := reference_indices[triangle * 3 + 2]
		var first := reference_positions[first_index]
		var second := reference_positions[second_index]
		var third := reference_positions[third_index]
		var first_depth := (first - origin).dot(chart.axis)
		var second_depth := (second - origin).dot(chart.axis)
		var third_depth := (third - origin).dot(chart.axis)
		if maxf(first_depth, maxf(second_depth, third_depth)) < depth_min or minf(first_depth, minf(second_depth, third_depth)) > depth_max:
			continue
		var first_uv := Vector2((first - origin).dot(tangent), (first - origin).dot(bitangent))
		var second_uv := Vector2((second - origin).dot(tangent), (second - origin).dot(bitangent))
		var third_uv := Vector2((third - origin).dot(tangent), (third - origin).dot(bitangent))
		var point0 := (first_uv - minimum) * density + Vector2(MARGIN, MARGIN)
		var point1 := (second_uv - minimum) * density + Vector2(MARGIN, MARGIN)
		var point2 := (third_uv - minimum) * density + Vector2(MARGIN, MARGIN)
		var edge1 := point1 - point0
		var edge2 := point2 - point0
		var determinant := edge1.cross(edge2)
		if absf(determinant) <= AREA_EPSILON:
			continue
		var low_x := maxi(0, floori(minf(minf(point0.x, point1.x), point2.x)))
		var high_x := mini(size.x - 1, ceili(maxf(maxf(point0.x, point1.x), point2.x)))
		var low_y := maxi(0, floori(minf(minf(point0.y, point1.y), point2.y)))
		var high_y := mini(size.y - 1, ceili(maxf(maxf(point0.y, point1.y), point2.y)))
		var first_base := first_index * STRIDE
		var second_base := second_index * STRIDE
		var third_base := third_index * STRIDE
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				var texel := y * size.x + x
				if filled[texel] == 0:
					continue
				var offset := Vector2(x + 0.5, y + 0.5) - point0
				var second_weight := offset.cross(edge2) / determinant
				var third_weight := edge1.cross(offset) / determinant
				var first_weight := 1.0 - second_weight - third_weight
				if first_weight < -BARY_EPSILON or second_weight < -BARY_EPSILON or third_weight < -BARY_EPSILON:
					continue
				var reference_depth := first_depth * first_weight + second_depth * second_weight + third_depth * third_weight
				var error := absf(reference_depth - shape_depth[texel])
				if error >= best_error[texel]:
					continue
				best_error[texel] = error
				material_written[texel] = 1
				var base := texel * STRIDE
				for component in STRIDE:
					var first_value := reference_values[first_base + component]
					var second_value := reference_values[second_base + component]
					var third_value := reference_values[third_base + component]
					if first_value == second_value and first_value == third_value:
						image[base + component] = first_value
					else:
						image[base + component] = first_value * first_weight + second_value * second_weight + third_value * third_weight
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


static func _texel_material(frame: VoxelFrame, material_reference, point: Vector3, face_normal: Vector3, cell: Vector3i, cache: Dictionary, uniform_cache: Dictionary) -> PackedFloat32Array:
	if frame != null:
		var cached: Variant = uniform_cache.get(cell, null)
		if cached is PackedFloat32Array:
			return cached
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


static func _emit_chart(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, field: Dictionary, island: Dictionary, uv_positions: PackedVector3Array, uv_normals: PackedVector3Array, uv_tangents: PackedFloat32Array, uv_indices: PackedInt32Array, patch_ids: PackedInt32Array, local_uvs: PackedVector2Array) -> void:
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
				var tangent: Vector3 = field.tangents.get(key, Vector3.RIGHT)
				uv_positions.append(positions[source])
				uv_normals.append(normal)
				uv_tangents.append(tangent.x)
				uv_tangents.append(tangent.y)
				uv_tangents.append(tangent.z)
				uv_tangents.append(1.0)
				patch_ids.append(patch)
				local_uvs.append(((point - minimum) * density + Vector2(MARGIN, MARGIN)) / Vector2(size))
			uv_indices.append(uv_index)


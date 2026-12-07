extends RefCounted


const STRIDE := VoxelFrame.MATERIAL_STRIDE
const MAX_PATCH_SIZE := 4096
const CHART_TRIANGLE_LIMIT := 65536
const AREA_EPSILON := 0.00000000000001
const BARY_EPSILON := 0.00001
const UV_QUANTUM := 1024.0
const PROJECT_MIN_DOT := 0.95

static var profile := false
static var verbose := false
static var profile_us := {}
static var profile_lock := Mutex.new()


static func set_profile(value: bool, verbose_value := false) -> void:
	profile = value
	verbose = verbose_value


static func build(positions: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, atlas: RefCounted, checkpoint: Callable, density: float, smooth_field := false, surface_materials: Dictionary = {}, thread_budget := 0) -> Array:
	var job := prepare_job(positions, normals, indices, corner_materials, material_table, frame, checkpoint, density, smooth_field, surface_materials, thread_budget)
	if job.is_empty():
		return []
	bake_job(job)
	return commit_job(job, atlas, checkpoint)


static func prepare_job(positions: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, checkpoint: Callable, density: float, smooth_field: bool, surface_materials: Dictionary = {}, thread_budget := 0) -> Dictionary:
	var triangle_count := indices.size() / 3
	if triangle_count == 0 or positions.is_empty():
		return {}
	if not checkpoint.call(0):
		return {}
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
	if smooth_field:
		global_normals = _global_normals(normals, indices, vertex_ids, triangle_normals, triangle_areas)
	_profile_add("normals", normals_started)
	var edges_started := Time.get_ticks_usec()
	var edges := _edge_triangles(indices, vertex_ids)
	_profile_add("edges", edges_started)
	var charts_started := Time.get_ticks_usec()
	var charts := _build_charts(positions, indices, vertex_ids, edges, checkpoint)
	_profile_add("charts", charts_started)
	if profile:
		print("MEASURE chart_partition: charts=%d charts_ms=%d" % [charts.size(), int(profile_us.get("charts", 0)) / 1000])
	if charts.is_empty():
		return {}
	return {
		"positions": positions,
		"indices": indices,
		"vertex_ids": vertex_ids,
		"charts": charts,
		"context": {
			"positions": positions,
			"indices": indices,
			"corner_materials": corner_materials,
			"material_table": material_table,
			"frame": frame,
			"triangle_normals": triangle_normals,
			"triangle_areas": triangle_areas,
			"vertex_ids": vertex_ids,
			"global_normals": global_normals,
			"smooth_field": smooth_field,
			"surface_materials": surface_materials,
			"density": density,
			"charts": charts,
			"results": {},
			"lock": Mutex.new(),
			"checkpoint": checkpoint if charts.size() <= 1 else Callable(),
			"task_sum": 0,
			"task_max": 0,
			"task_count": 0,
			"thread_budget": thread_budget,
		},
	}


static func bake_job(job: Dictionary) -> void:
	var charts: Array = job["charts"]
	var context: Dictionary = job["context"]
	if charts.size() > 1:
		var budget: int = int(context.get("thread_budget", 0))
		var tasks := -1
		if budget > 0:
			tasks = clampi(charts.size(), 1, budget)
		var group := WorkerThreadPool.add_group_task(_bake_chart_task.bind(context), charts.size(), tasks, true, "bake charts")
		WorkerThreadPool.wait_for_group_task_completion(group)
		return
	_bake_chart_task(0, context)


static func bake_chart_at(index: int, job: Dictionary) -> void:
	_bake_chart_task(index, job["context"])


static func commit_job(job: Dictionary, atlas: RefCounted, checkpoint: Callable) -> Array:
	var context: Dictionary = job["context"]
	var charts: Array = job["charts"]
	var positions: PackedVector3Array = job["positions"]
	var indices: PackedInt32Array = job["indices"]
	var vertex_ids: PackedInt32Array = job["vertex_ids"]
	var uv_positions := PackedVector3Array()
	var uv_normals := PackedVector3Array()
	var uv_indices := PackedInt32Array()
	var patch_ids := PackedInt32Array()
	var local_uvs := PackedVector2Array()
	var commit_started := Time.get_ticks_usec()
	for chart_index in charts.size():
		if not checkpoint.call(uv_positions.size()):
			return []
		var chart: Dictionary = charts[chart_index]
		var result: Array = context["results"][chart_index]
		var island: Dictionary = result[0]
		if island.is_empty():
			return []
		var patch: int = atlas.add_patch(island.image, island.size, checkpoint, island.get("mask", PackedByteArray()))
		if patch < 0:
			return []
		island.patch = patch
		_emit_chart(chart, positions, indices, vertex_ids, result[1], island, uv_positions, uv_normals, uv_indices, patch_ids, local_uvs)
	_profile_add("chart_commit", commit_started)
	if profile:
		print("MEASURE chart_tasks: count=%d sum_ms=%d max_ms=%d" % [int(context["task_count"]), int(context["task_sum"]) / 1000, int(context["task_max"]) / 1000])
		print("MEASURE chart_profile: charts=%d %s" % [charts.size(), _profile_line()])
	var result := []
	result.resize(Mesh.ARRAY_MAX)
	result[Mesh.ARRAY_VERTEX] = uv_positions
	result[Mesh.ARRAY_NORMAL] = uv_normals
	result[Mesh.ARRAY_INDEX] = uv_indices
	result[Mesh.ARRAY_TEX_UV] = patch_ids
	result[Mesh.ARRAY_TEX_UV2] = local_uvs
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


static func _global_normals(normals: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, triangle_normals: PackedVector3Array, triangle_areas: PackedFloat32Array) -> Dictionary:
	var triangle_count := indices.size() / 3
	var source_normal_sums := {}
	for triangle in triangle_count:
		if triangle_areas[triangle] <= 0.0:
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


static func _build_charts(positions: PackedVector3Array, indices: PackedInt32Array, vertex_ids: PackedInt32Array, edges: Dictionary, checkpoint: Callable) -> Array:
	var triangle_count := indices.size() / 3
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
				if triangle_normals[triangle].dot(triangle_normals[neighbor]) < PROJECT_MIN_DOT:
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
			charts.append(_new_component(batch, positions, indices))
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


static func _new_component(triangles: Array, positions: PackedVector3Array, indices: PackedInt32Array) -> Dictionary:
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
	return {"triangles": triangles, "points": points, "origin": origin, "axis": axis, "tangent": tangent, "bitangent": bitangent, "min": minimum, "max": maximum}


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



static func _bake_chart_image(chart: Dictionary, positions: PackedVector3Array, indices: PackedInt32Array, corner_materials: PackedInt32Array, material_table: PackedFloat32Array, frame: VoxelFrame, triangle_normals: PackedVector3Array, checkpoint: Callable, density: float, surface_materials: Dictionary = {}) -> Dictionary:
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
				if frame == null:
					for component in STRIDE:
						image[base + component] = material_table[material0 + component] * first_weight + material_table[material1 + component] * second_weight + material_table[material2 + component] * third_weight
				else:
					var cell := Vector3i((point - face_normal * 0.5).round())
					var material := _texel_material(frame, point, face_normal, cell, cell_materials, uniform_cells, surface_materials)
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
		if frame == null:
			var corner0 := corner_materials[triangle * 3] * STRIDE
			var corner1 := corner_materials[triangle * 3 + 1] * STRIDE
			var corner2 := corner_materials[triangle * 3 + 2] * STRIDE
			for component in STRIDE:
				image[base + component] = material_table[corner0 + component] * weights.x + material_table[corner1 + component] * weights.y + material_table[corner2 + component] * weights.z
		else:
			var face_normal := triangle_normals[triangle]
			var cell := Vector3i((point - face_normal * 0.5).round())
			var material := _texel_material(frame, point, face_normal, cell, cell_materials, uniform_cells, surface_materials)
			for component in STRIDE:
				image[base + component] = material[component]
		filled[texel] = 1
	_profile_add("patch_raster", raster_started)
	var mask := filled.duplicate()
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


static func _bake_chart_task(index: int, context: Dictionary) -> void:
	var task_started := Time.get_ticks_usec() if profile else 0
	var chart: Dictionary = context["charts"][index]
	var field := _smooth_field(chart, context["indices"], context["vertex_ids"], context["triangle_normals"], context["triangle_areas"], context["global_normals"], context["smooth_field"])
	var island := _bake_chart_image(chart, context["positions"], context["indices"], context["corner_materials"], context["material_table"], context["frame"], context["triangle_normals"], context["checkpoint"], context["density"], context["surface_materials"])
	context["lock"].lock()
	context["results"][index] = [island, field]
	if profile:
		var task_us := Time.get_ticks_usec() - task_started
		context["task_sum"] = int(context["task_sum"]) + task_us
		context["task_max"] = maxi(int(context["task_max"]), task_us)
		context["task_count"] = int(context["task_count"]) + 1
	context["lock"].unlock()


static func _texel_material(frame: VoxelFrame, point: Vector3, face_normal: Vector3, cell: Vector3i, cache: Dictionary, uniform_cache: Dictionary, surface_materials: Dictionary = {}) -> PackedFloat32Array:
	var face := _face_from_normal(face_normal)
	if not surface_materials.is_empty():
		var shared: Variant = surface_materials.get(Vector4i(cell.x, cell.y, cell.z, face))
		if shared is PackedFloat32Array:
			return shared
	if frame != null:
		var cached: Variant = uniform_cache.get(cell, null)
		if cached is PackedFloat32Array:
			return cached
		var direct := _frame_material(frame, point, face_normal, cell, face, cache)
		uniform_cache[cell] = direct
		return direct
	return PackedFloat32Array()


static func _face_from_normal(face_normal: Vector3) -> int:
	var axis := face_normal.abs().max_axis_index()
	return axis * 2 + (1 if face_normal[axis] > 0.0 else 0)


static func _frame_material(frame: VoxelFrame, point: Vector3, face_normal: Vector3, cell: Vector3i, face: int, cache: Dictionary) -> PackedFloat32Array:
	var material: PackedFloat32Array = cache.get(cell, PackedFloat32Array())
	if not material.is_empty():
		return material
	if frame.has(cell):
		material = frame.face_material(cell, face)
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
		material = frame.face_material(best_cell, face) if found else VoxelFrame.material(Color.WHITE)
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


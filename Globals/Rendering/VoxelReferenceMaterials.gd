extends RefCounted


const STRIDE := VoxelFrame.MATERIAL_STRIDE
const LEAF_SIZE := 8
const GRID_CELL := 1.0
const DEPTH_CELL := 1.0
static var profile := false
static var material_at_calls := 0
static var plane_grid_us := 0

var positions := PackedVector3Array()
var indices := PackedInt32Array()
var values := PackedFloat32Array()
var _plane_grid := {}
var _order := PackedInt32Array()
var _centroids := PackedVector3Array()
var _node_minimum := PackedVector3Array()
var _node_maximum := PackedVector3Array()
var _node_first := PackedInt32Array()
var _node_count := PackedInt32Array()
var _node_left := PackedInt32Array()
var _node_right := PackedInt32Array()
var _tree_built := false
var _tree_lock := Mutex.new()
var _grid_lock := Mutex.new()
var _grid_ready := false


func build(source_positions: PackedVector3Array, source_indices: PackedInt32Array, source_values: PackedFloat32Array) -> void:
	positions = source_positions
	indices = source_indices
	values = source_values
	_plane_grid.clear()
	_tree_built = false
	_grid_ready = false
	plane_grid_us = 0
	_order.clear()
	_centroids.clear()
	_node_minimum.clear()
	_node_maximum.clear()
	_node_first.clear()
	_node_count.clear()
	_node_left.clear()
	_node_right.clear()


func _ensure_tree() -> void:
	if _tree_built:
		return
	_tree_lock.lock()
	if _tree_built:
		_tree_lock.unlock()
		return
	_tree_built = true
	var triangle_count := indices.size() / 3
	if triangle_count == 0 or values.size() != positions.size() * STRIDE:
		_tree_lock.unlock()
		return
	var centroid_started := Time.get_ticks_usec() if profile else 0
	_order.resize(triangle_count)
	_centroids.resize(triangle_count)
	for triangle in triangle_count:
		_order[triangle] = triangle
		_centroids[triangle] = (positions[indices[triangle * 3]] + positions[indices[triangle * 3 + 1]] + positions[indices[triangle * 3 + 2]]) / 3.0
	var centroid_us := Time.get_ticks_usec() - centroid_started if profile else 0
	var node_started := Time.get_ticks_usec() if profile else 0
	_build_node(0, triangle_count)
	if profile:
		print("MEASURE reference_profile: triangles=%d centroids_ms=%d tree_ms=%d nodes=%d" % [triangle_count, centroid_us / 1000, (Time.get_ticks_usec() - node_started) / 1000, _node_count.size()])
	_tree_lock.unlock()


func collect_triangles_on_plane(plane: Vector2i, bounds: Rect2, depth_min: float, depth_max: float, found: Dictionary) -> void:
	if not _grid_ready:
		_grid_lock.lock()
		if not _grid_ready:
			_build_plane_grid()
			_grid_ready = true
		_grid_lock.unlock()
	var low_x := floori(bounds.position.x / GRID_CELL)
	var low_y := floori(bounds.position.y / GRID_CELL)
	var high_x := floori((bounds.position.x + bounds.size.x) / GRID_CELL)
	var high_y := floori((bounds.position.y + bounds.size.y) / GRID_CELL)
	var low_depth := floori(depth_min / DEPTH_CELL)
	var high_depth := floori(depth_max / DEPTH_CELL)
	for depth_cell in range(low_depth, high_depth + 1):
		var cells: Dictionary = _plane_grid.get(Vector3i(plane.x, plane.y, depth_cell), {})
		for y in range(low_y, high_y + 1):
			for x in range(low_x, high_x + 1):
				for triangle: int in cells.get(Vector2i(x, y), PackedInt32Array()):
					found[triangle] = true


func _build_plane_grid() -> void:
	var grid_started := Time.get_ticks_usec() if profile else 0
	_plane_grid.clear()
	for triangle in indices.size() / 3:
		var first := positions[indices[triangle * 3]]
		var second := positions[indices[triangle * 3 + 1]]
		var third := positions[indices[triangle * 3 + 2]]
		var winding := (second - first).cross(third - first)
		if winding.length_squared() <= 0.0000000001:
			continue
		var normal := -winding.normalized()
		var axis := normal.abs().max_axis_index()
		var sign := 1 if normal[axis] >= 0.0 else -1
		var column := (axis + 1) % 3
		var row := (axis + 2) % 3
		var minimum := Vector2(minf(minf(first[column], second[column]), third[column]), minf(minf(first[row], second[row]), third[row]))
		var maximum := Vector2(maxf(maxf(first[column], second[column]), third[column]), maxf(maxf(first[row], second[row]), third[row]))
		var low_x := floori(minimum.x / GRID_CELL)
		var low_y := floori(minimum.y / GRID_CELL)
		var high_x := floori(maximum.x / GRID_CELL)
		var high_y := floori(maximum.y / GRID_CELL)
		var minimum_depth := minf(minf(first[axis], second[axis]), third[axis])
		var maximum_depth := maxf(maxf(first[axis], second[axis]), third[axis])
		var low_depth := floori(minimum_depth / DEPTH_CELL)
		var high_depth := floori(maximum_depth / DEPTH_CELL)
		for depth_cell in range(low_depth, high_depth + 1):
			var plane_key := Vector3i(axis, sign, depth_cell)
			var cells: Dictionary = _plane_grid.get(plane_key, {})
			for y in range(low_y, high_y + 1):
				for x in range(low_x, high_x + 1):
					var cell_key := Vector2i(x, y)
					var bucket: PackedInt32Array = cells.get(cell_key, PackedInt32Array())
					bucket.append(triangle)
					cells[cell_key] = bucket
			_plane_grid[plane_key] = cells
	if profile:
		plane_grid_us += Time.get_ticks_usec() - grid_started
		print("MEASURE reference_grid: planes=%d grid_ms=%d" % [_plane_grid.size(), plane_grid_us / 1000])


func material_at(point: Vector3) -> PackedFloat32Array:
	if profile:
		material_at_calls += 1
	var result := PackedFloat32Array()
	_ensure_tree()
	if _node_minimum.is_empty():
		return result
	var best_distance := INF
	var best_triangle := -1
	var best_weights := Vector3.ZERO
	var stack := PackedInt32Array([0])
	while not stack.is_empty():
		var node := stack[stack.size() - 1]
		stack.resize(stack.size() - 1)
		if _node_distance_squared(point, node) >= best_distance:
			continue
		var first := _node_first[node]
		var count := _node_count[node]
		if _node_left[node] < 0:
			for entry in range(first, first + count):
				var triangle := _order[entry]
				var sample := _closest(point, triangle)
				if sample.is_empty():
					continue
				var distance: float = sample[2]
				if distance >= best_distance:
					continue
				best_distance = distance
				best_triangle = triangle
				best_weights = sample[1]
			continue
		stack.append(_node_left[node])
		stack.append(_node_right[node])
	if best_triangle < 0:
		return result
	result.resize(STRIDE)
	var first_base := indices[best_triangle * 3] * STRIDE
	var second_base := indices[best_triangle * 3 + 1] * STRIDE
	var third_base := indices[best_triangle * 3 + 2] * STRIDE
	for component in STRIDE:
		var first_value := values[first_base + component]
		if first_value == values[second_base + component] and first_value == values[third_base + component]:
			result[component] = first_value
			continue
		result[component] = first_value * best_weights.x + values[second_base + component] * best_weights.y + values[third_base + component] * best_weights.z
	return result


func _build_node(first: int, count: int) -> int:
	var node := _node_minimum.size()
	var minimum := Vector3(INF, INF, INF)
	var maximum := Vector3(-INF, -INF, -INF)
	for entry in range(first, first + count):
		var triangle := _order[entry]
		for corner in 3:
			var point := positions[indices[triangle * 3 + corner]]
			minimum = minimum.min(point)
			maximum = maximum.max(point)
	_node_minimum.append(minimum)
	_node_maximum.append(maximum)
	_node_first.append(first)
	_node_count.append(count)
	_node_left.append(-1)
	_node_right.append(-1)
	if count <= LEAF_SIZE:
		return node
	var centroid_minimum := Vector3(INF, INF, INF)
	var centroid_maximum := Vector3(-INF, -INF, -INF)
	for entry in range(first, first + count):
		var centroid := _centroids[_order[entry]]
		centroid_minimum = centroid_minimum.min(centroid)
		centroid_maximum = centroid_maximum.max(centroid)
	var extent := centroid_maximum - centroid_minimum
	var axis := extent.max_axis_index()
	var slice: Array[int] = []
	for entry in range(first, first + count):
		slice.append(_order[entry])
	slice.sort_custom(func(one: int, other: int) -> bool: return _centroids[one][axis] < _centroids[other][axis])
	for entry in count:
		_order[first + entry] = slice[entry]
	var middle := count / 2
	_node_left[node] = _build_node(first, middle)
	_node_right[node] = _build_node(first + middle, count - middle)
	return node


func _node_distance_squared(point: Vector3, node: int) -> float:
	var offset := Vector3.ZERO
	var minimum := _node_minimum[node]
	var maximum := _node_maximum[node]
	for axis in 3:
		if point[axis] < minimum[axis]:
			offset[axis] = minimum[axis] - point[axis]
		elif point[axis] > maximum[axis]:
			offset[axis] = point[axis] - maximum[axis]
	return offset.length_squared()


func _closest(point: Vector3, triangle: int) -> Array:
	var first := positions[indices[triangle * 3]]
	var second := positions[indices[triangle * 3 + 1]]
	var third := positions[indices[triangle * 3 + 2]]
	var edge_first := second - first
	var edge_second := third - first
	var offset := point - first
	var dot_first := edge_first.dot(offset)
	var dot_second := edge_second.dot(offset)
	if dot_first <= 0.0 and dot_second <= 0.0:
		return [first, Vector3(1.0, 0.0, 0.0), point.distance_squared_to(first)]
	var second_offset := point - second
	var dot_third := edge_first.dot(second_offset)
	var dot_fourth := edge_second.dot(second_offset)
	if dot_third >= 0.0 and dot_fourth <= dot_third:
		return [second, Vector3(0.0, 1.0, 0.0), point.distance_squared_to(second)]
	var third_edge := dot_first * dot_fourth - dot_third * dot_second
	if third_edge <= 0.0 and dot_first >= 0.0 and dot_third <= 0.0:
		var weight := dot_first / (dot_first - dot_third)
		var closest := first + edge_first * weight
		return [closest, Vector3(1.0 - weight, weight, 0.0), point.distance_squared_to(closest)]
	var third_offset := point - third
	var dot_fifth := edge_first.dot(third_offset)
	var dot_sixth := edge_second.dot(third_offset)
	if dot_sixth >= 0.0 and dot_fifth <= dot_sixth:
		return [third, Vector3(0.0, 0.0, 1.0), point.distance_squared_to(third)]
	var second_edge := dot_fifth * dot_second - dot_first * dot_sixth
	if second_edge <= 0.0 and dot_second >= 0.0 and dot_sixth <= 0.0:
		var weight := dot_second / (dot_second - dot_sixth)
		var closest := first + edge_second * weight
		return [closest, Vector3(1.0 - weight, 0.0, weight), point.distance_squared_to(closest)]
	var first_edge := dot_third * dot_sixth - dot_fifth * dot_fourth
	if first_edge <= 0.0 and dot_fourth - dot_third >= 0.0 and dot_fifth - dot_sixth >= 0.0:
		var weight := (dot_fourth - dot_third) / ((dot_fourth - dot_third) + (dot_fifth - dot_sixth))
		var closest := second + (third - second) * weight
		return [closest, Vector3(0.0, 1.0 - weight, weight), point.distance_squared_to(closest)]
	var denominator := first_edge + second_edge + third_edge
	if absf(denominator) <= 0.000000000001:
		return []
	var second_weight := second_edge / denominator
	var third_weight := third_edge / denominator
	var closest := first + edge_first * second_weight + edge_second * third_weight
	return [closest, Vector3(1.0 - second_weight - third_weight, second_weight, third_weight), point.distance_squared_to(closest)]

extends RefCounted


const DISSOLVE_LINK_LIMIT := 9
const DISSOLVE_CREASE_COSINE := 0.9063077870366499
const DISSOLVE_NORMAL_COSINE := 0.9902680687415704
const DISSOLVE_COLOUR_LIMIT := 0.02
const DISSOLVE_PLANAR_LIMIT := 0.2
const DISSOLVE_QUALITY_LIMIT := 0.022
const DISSOLVE_AREA_LIMIT := 0.000001

var use_native := true
var dissolve_link_limit := DISSOLVE_LINK_LIMIT
var dissolve_crease_degrees := 25.0
var dissolve_normal_degrees := 8.0
var _dissolve_crease_cosine := DISSOLVE_CREASE_COSINE
var _dissolve_normal_cosine := DISSOLVE_NORMAL_COSINE
var _dissolve_next := PackedInt32Array()
var _dissolve_next_stamp := PackedInt32Array()
var _dissolve_previous_stamp := PackedInt32Array()
var _dissolve_stamp := 0
var _dissolve_points := PackedVector3Array()
var _dissolve_normals := PackedVector3Array()
var _dissolve_colours := PackedColorArray()
var _dissolve_flat := PackedVector2Array()
var _dissolve_outward := Vector3.ZERO
var _dissolve_removed_position := Vector3.ZERO
var _dissolve_flat_point := Vector2.ZERO
var _dissolve_removed_normal := Vector3.ZERO
var _dissolve_removed_colour := Color.WHITE
var _dissolve_edge_set: Dictionary = {}
var _triangle_spread := 0.0
var _triangle_quality := 0.0
var _triangle_covers := false


var profile := false
var profile_us := {}
var profile_lock := Mutex.new()


func _profile_add(key: String, started: int) -> void:
	if not profile:
		return
	var elapsed := Time.get_ticks_usec() - started
	profile_lock.lock()
	profile_us[key] = int(profile_us.get(key, 0)) + elapsed
	profile_lock.unlock()


func dissolve_surface(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
	_dissolve_crease_cosine = cos(deg_to_rad(clampf(dissolve_crease_degrees, 0.0, 89.0)))
	_dissolve_normal_cosine = cos(deg_to_rad(clampf(dissolve_normal_degrees, 0.0, 89.0)))
	if use_native:
		var native := LVENativeKernels.dissolve_surface(positions, normals, colors, materials, indices, dissolve_link_limit, _dissolve_crease_cosine, _dissolve_normal_cosine)
		if native.size() == 5:
			return native
	return _dissolve_smooth_vertices(positions, normals, colors, materials, indices)


func _dissolve_smooth_vertices(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
	if indices.is_empty():
		return [positions, normals, colors, indices, materials]
	var triangle_count := indices.size() / 3
	var triangle_normals := PackedVector3Array()
	triangle_normals.resize(triangle_count)
	var seam_started := Time.get_ticks_usec() if profile else 0
	for triangle in triangle_count:
		var base := triangle * 3
		var first := positions[indices[base]]
		var winding := (positions[indices[base + 1]] - first).cross(positions[indices[base + 2]] - first)
		if winding.length_squared() < 0.0000000001:
			continue
		triangle_normals[triangle] = -winding.normalized()
	var seam := _dissolve_seam_vertices(positions, triangle_normals, indices)
	_profile_add("seam", seam_started)
	var triangles := indices.duplicate()
	var vertex_triangles := {}
	var register_started := Time.get_ticks_usec() if profile else 0
	for triangle in triangle_count:
		_register_merge_triangle(triangle, triangles, vertex_triangles)
	_profile_add("register", register_started)
	var removed := PackedByteArray()
	removed.resize(triangle_count + 64)
	var dirty := PackedByteArray()
	dirty.resize(positions.size())
	_dissolve_next.resize(positions.size())
	_dissolve_next_stamp.resize(positions.size())
	_dissolve_previous_stamp.resize(positions.size())
	var queue: Array[int] = []
	var queued := PackedByteArray()
	queued.resize(positions.size())
	for vertex in positions.size():
		if seam[vertex] != 0:
			continue
		if not vertex_triangles.has(vertex):
			continue
		var incident: Array = vertex_triangles[vertex]
		if incident.size() >= 3 and incident.size() <= dissolve_link_limit:
			queue.append(vertex)
			queued[vertex] = 1
	var dissolved := 0
	var loop_started := Time.get_ticks_usec() if profile else 0
	while not queue.is_empty():
		var vertex: int = queue.pop_back()
		queued[vertex] = 0
		if seam[vertex] != 0:
			continue
		var incident: Array = vertex_triangles[vertex]
		if dirty[vertex] != 0:
			dirty[vertex] = 0
			var write := 0
			for read in incident.size():
				var triangle_index: int = incident[read]
				if removed[triangle_index] == 0:
					incident[write] = triangle_index
					write += 1
			if write != incident.size():
				incident.resize(write)
		if incident.size() < 3:
			continue
		var vertex_started := Time.get_ticks_usec() if profile else 0
		var added := _dissolve_vertex(vertex, triangles, positions, normals, colors, materials, triangle_normals, vertex_triangles, removed)
		_profile_add("vertex_total", vertex_started)
		if added.is_empty():
			continue
		for triangle_index: int in incident:
			removed[triangle_index] = 1
		dissolved += 1
		var first_triangle := triangles.size() / 3
		triangles.append_array(added)
		if removed.size() < triangles.size() / 3:
			removed.resize(triangles.size() / 3 + 64)
		for index in range(0, added.size(), 3):
			var triangle_index := first_triangle + index / 3
			for corner in 3:
				var link_vertex := added[index + corner]
				dirty[link_vertex] = 1
				var link_incident: Array = vertex_triangles[link_vertex]
				link_incident.append(triangle_index)
				vertex_triangles[link_vertex] = link_incident
				if queued[link_vertex] != 0:
					continue
				if seam[link_vertex] != 0:
					continue
				if link_incident.size() >= 3 and link_incident.size() <= dissolve_link_limit:
					queue.append(link_vertex)
					queued[link_vertex] = 1
	if dissolved == 0:
		return [positions, normals, colors, indices, materials]
	_profile_add("dissolve_loop", loop_started)
	var removed_triangles := {}
	var compact_started := Time.get_ticks_usec() if profile else 0
	for triangle in triangles.size() / 3:
		if removed[triangle] != 0:
			removed_triangles[triangle] = true
	var compacted := _compact_mesh(positions, normals, colors, materials, triangles, removed_triangles)
	_profile_add("dissolve_compact", compact_started)
	return compacted


func _dissolve_seam_vertices(positions: PackedVector3Array, triangle_normals: PackedVector3Array, indices: PackedInt32Array) -> PackedByteArray:
	var seam := PackedByteArray()
	seam.resize(positions.size())
	var edges := {}
	for triangle in indices.size() / 3:
		var base := triangle * 3
		for corner in 3:
			var first := indices[base + corner]
			var second := indices[base + (corner + 1) % 3]
			if first == second:
				continue
			var low := first if first < second else second
			var high := second if first < second else first
			var key := (low << 32) | high
			if not edges.has(key):
				edges[key] = triangle
				continue
			var other: int = edges[key]
			if other < 0:
				seam[low] = 1
				seam[high] = 1
				continue
			if triangle_normals[other].dot(triangle_normals[triangle]) < _dissolve_crease_cosine:
				seam[low] = 1
				seam[high] = 1
			edges[key] = -1
	for key: int in edges:
		if edges[key] >= 0:
			seam[key >> 32] = 1
			seam[key & 0xFFFFFFFF] = 1
	var known := {}
	for index in positions.size():
		var key := _position_key(positions[index])
		if known.has(key):
			seam[index] = 1
			seam[known[key]] = 1
		else:
			known[key] = index
	_dissolve_edge_set = edges
	return seam


static func _dissolve_edge_key(first: int, second: int) -> int:
	return (first << 32) | second if first < second else (second << 32) | first


func _dissolve_vertex(vertex: int, triangles: PackedInt32Array, positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, triangle_normals: PackedVector3Array, vertex_triangles: Dictionary, removed: PackedByteArray) -> PackedInt32Array:
	var incident: Array = vertex_triangles[vertex]
	var count := incident.size()
	if count < 3 or count > dissolve_link_limit:
		return PackedInt32Array()
	var material := materials[vertex]
	for triangle_index: int in incident:
		var base := triangle_index * 3
		if materials[triangles[base]] != material or materials[triangles[base + 1]] != material or materials[triangles[base + 2]] != material:
			return PackedInt32Array()
	_dissolve_stamp += 1
	var stamp := _dissolve_stamp
	var next_of := _dissolve_next
	var next_stamp := _dissolve_next_stamp
	var previous_stamp := _dissolve_previous_stamp
	var start := -1
	var links := 0
	for triangle_index: int in incident:
		var base := triangle_index * 3
		var corner := -1
		if triangles[base] == vertex:
			corner = 0
		elif triangles[base + 1] == vertex:
			corner = 1
		elif triangles[base + 2] == vertex:
			corner = 2
		else:
			return PackedInt32Array()
		var first := triangles[base + (corner + 1) % 3]
		var second := triangles[base + (corner + 2) % 3]
		if first == second:
			return PackedInt32Array()
		if next_stamp[first] == stamp or previous_stamp[second] == stamp:
			return PackedInt32Array()
		if start < 0:
			start = first
		next_of[first] = second
		next_stamp[first] = stamp
		previous_stamp[second] = stamp
		links += 1
	if links != count:
		return PackedInt32Array()
	var cycle := PackedInt32Array()
	cycle.resize(count)
	cycle[0] = start
	var current := next_of[start]
	var filled := 1
	while current != start:
		if filled >= count or next_stamp[current] != stamp:
			return PackedInt32Array()
		cycle[filled] = current
		filled += 1
		current = next_of[current]
	if filled != count:
		return PackedInt32Array()
	var outward := Vector3.ZERO
	for triangle_index: int in incident:
		var base := triangle_index * 3
		var first := positions[triangles[base]]
		outward -= (positions[triangles[base + 1]] - first).cross(positions[triangles[base + 2]] - first)
	if outward.length_squared() < 0.0000000001:
		return PackedInt32Array()
	_dissolve_outward = outward.normalized()
	var removed_position := positions[vertex]
	var offset := 0.0
	for index in count:
		offset = maxf(offset, absf((positions[cycle[index]] - removed_position).dot(_dissolve_outward)))
	if offset > DISSOLVE_PLANAR_LIMIT:
		return PackedInt32Array()
	var axis := Vector3.RIGHT
	if absf(_dissolve_outward.y) <= absf(_dissolve_outward.x) and absf(_dissolve_outward.y) <= absf(_dissolve_outward.z):
		axis = Vector3.UP
	elif absf(_dissolve_outward.z) <= absf(_dissolve_outward.x):
		axis = Vector3.FORWARD
	var across := _dissolve_outward.cross(axis)
	if across.length_squared() < 0.0000000001:
		return PackedInt32Array()
	across = across.normalized()
	var down := _dissolve_outward.cross(across)
	if _dissolve_points.size() < dissolve_link_limit:
		_dissolve_points.resize(dissolve_link_limit)
		_dissolve_normals.resize(dissolve_link_limit)
		_dissolve_colours.resize(dissolve_link_limit)
		_dissolve_flat.resize(dissolve_link_limit)
	for index in count:
		var point := positions[cycle[index]]
		_dissolve_points[index] = point
		_dissolve_normals[index] = normals[cycle[index]]
		_dissolve_colours[index] = colors[cycle[index]]
		_dissolve_flat[index] = Vector2(point.dot(across), point.dot(down))
	_dissolve_flat_point = Vector2(removed_position.dot(across), removed_position.dot(down))
	var area := 0.0
	for index in count:
		area += _dissolve_flat[index].cross(_dissolve_flat[(index + 1) % count])
	if absf(area) < DISSOLVE_AREA_LIMIT * 4.0:
		return PackedInt32Array()
	if area < 0.0:
		for index in count:
			_dissolve_flat[index] = Vector2(_dissolve_flat[index].x, -_dissolve_flat[index].y)
		_dissolve_flat_point = Vector2(_dissolve_flat_point.x, -_dissolve_flat_point.y)
	_dissolve_removed_normal = normals[vertex]
	_dissolve_removed_colour = colors[vertex]
	_dissolve_removed_position = removed_position
	var triangulate_started := Time.get_ticks_usec() if profile else 0
	var list := _dissolve_triangulate(count)
	_profile_add("vertex_triangulate", triangulate_started)
	if list.is_empty():
		return PackedInt32Array()
	var diagonal_keys := PackedInt64Array()
	for index in range(0, list.size(), 3):
		for corner in 3:
			var first := list[index + corner]
			var second := list[index + (corner + 1) % 3]
			var step := (second - first + count) % count
			if step == 1 or step == count - 1:
				continue
			var key := _dissolve_edge_key(cycle[first], cycle[second])
			if diagonal_keys.has(key):
				continue
			if _dissolve_edge_set.has(key):
				return PackedInt32Array()
			diagonal_keys.append(key)
	var covered := false
	var check_started := Time.get_ticks_usec() if profile else 0
	for index in range(0, list.size(), 3):
		if not _dissolve_triangle_check(list[index], list[index + 1], list[index + 2]):
			return PackedInt32Array()
		if _triangle_covers:
			covered = true
	_profile_add("vertex_check", check_started)
	if not covered:
		return PackedInt32Array()
	for key: int in diagonal_keys:
		_dissolve_edge_set[key] = true
	var added := PackedInt32Array()
	added.resize(list.size())
	for index in list.size():
		added[index] = cycle[list[index]]
	return added


func _dissolve_triangulate(count: int) -> PackedInt32Array:
	if count <= 3:
		if not _dissolve_shape(0, 1, 2):
			return PackedInt32Array()
		return PackedInt32Array([0, 1, 2])
	for index in count:
		var first := _dissolve_flat[index]
		var second := _dissolve_flat[(index + 1) % count]
		var third := _dissolve_flat[(index + 2) % count]
		if (second - first).cross(third - second) <= 0.0:
			return _dissolve_ear_triangulation(count)
	var first := -1
	var second := -1
	var third := -1
	var first_distance := INF
	var second_distance := INF
	var third_distance := INF
	for index in count:
		var distance := _dissolve_flat[index].distance_squared_to(_dissolve_flat_point)
		if distance < first_distance:
			third = second
			third_distance = second_distance
			second = first
			second_distance = first_distance
			first = index
			first_distance = distance
		elif distance < second_distance:
			third = second
			third_distance = second_distance
			second = index
			second_distance = distance
		elif distance < third_distance:
			third = index
			third_distance = distance
	var best_apex := -1
	var best_spread := INF
	var best_quality := -1.0
	for apex: int in [first, second, third]:
		if apex < 0:
			continue
		var spread := 0.0
		var quality := 1.0
		var valid := true
		for step in range(1, count - 1):
			if not _dissolve_shape(apex, (apex + step) % count, (apex + step + 1) % count):
				valid = false
				break
			spread = maxf(spread, _triangle_spread)
			quality = minf(quality, _triangle_quality)
		if not valid:
			continue
		if spread < best_spread - 0.0000001 or (spread < best_spread + 0.0000001 and quality > best_quality + 0.0000001):
			best_spread = spread
			best_quality = quality
			best_apex = apex
	if best_apex < 0:
		return _dissolve_ear_triangulation(count)
	var list := PackedInt32Array()
	list.resize((count - 2) * 3)
	var cursor := 0
	for step in range(1, count - 1):
		list[cursor] = best_apex
		list[cursor + 1] = (best_apex + step) % count
		list[cursor + 2] = (best_apex + step + 1) % count
		cursor += 3
	return list


func _dissolve_ear_triangulation(count: int) -> PackedInt32Array:
	var remaining := PackedInt32Array()
	remaining.resize(count)
	for index in count:
		remaining[index] = index
	var list := PackedInt32Array()
	while remaining.size() > 3:
		var size := remaining.size()
		var chosen := -1
		var tried := PackedByteArray()
		tried.resize(size)
		while chosen < 0:
			var best_position := -1
			var best_spread := INF
			var best_quality := -1.0
			for position in size:
				if tried[position] != 0:
					continue
				if not _dissolve_shape(remaining[(position + size - 1) % size], remaining[position], remaining[(position + 1) % size]):
					tried[position] = 1
					continue
				var spread := _triangle_spread
				var quality := _triangle_quality
				if size == 4:
					var tail_first := remaining[(position + 1) % size]
					var tail_second := remaining[(position + 2) % size]
					var tail_last := remaining[(position + 3) % size]
					if not _dissolve_shape(tail_first, tail_second, tail_last):
						tried[position] = 1
						continue
				if spread < best_spread - 0.0000001 or (spread < best_spread + 0.0000001 and quality > best_quality + 0.0000001):
					best_spread = spread
					best_quality = quality
					best_position = position
			if best_position < 0:
				return PackedInt32Array()
			if not _dissolve_ear_clear(best_position, remaining):
				tried[best_position] = 1
				continue
			chosen = best_position
		list.append(remaining[(chosen + size - 1) % size])
		list.append(remaining[chosen])
		list.append(remaining[(chosen + 1) % size])
		remaining.remove_at(chosen)
	if not _dissolve_shape(remaining[0], remaining[1], remaining[2]):
		return PackedInt32Array()
	list.append(remaining[0])
	list.append(remaining[1])
	list.append(remaining[2])
	return list


func _dissolve_ear_clear(position: int, remaining: PackedInt32Array) -> bool:
	var size := remaining.size()
	var a := _dissolve_flat[remaining[(position + size - 1) % size]]
	var b := _dissolve_flat[remaining[position]]
	var c := _dissolve_flat[remaining[(position + 1) % size]]
	for index in size:
		if index == position or index == (position + size - 1) % size or index == (position + 1) % size:
			continue
		var point := _dissolve_flat[remaining[index]]
		if (b - a).cross(point - a) > 0.0 and (c - b).cross(point - b) > 0.0 and (a - c).cross(point - c) > 0.0:
			return false
	return true


func _dissolve_shape(first: int, middle: int, last: int) -> bool:
	var a := _dissolve_flat[first]
	var b := _dissolve_flat[middle]
	var c := _dissolve_flat[last]
	var area := (b - a).cross(c - a)
	if area <= DISSOLVE_AREA_LIMIT:
		return false
	var shape := area / (a.distance_squared_to(b) + b.distance_squared_to(c) + c.distance_squared_to(a))
	if shape < DISSOLVE_QUALITY_LIMIT:
		return false
	var offset := _dissolve_flat_point - a
	var flat_middle := offset.cross(c - a) / area
	var flat_last := (b - a).cross(offset) / area
	var flat_first := 1.0 - flat_middle - flat_last
	if flat_first > -0.001 and flat_middle > -0.001 and flat_last > -0.001:
		var point_a := _dissolve_points[first]
		var point_b := _dissolve_points[middle]
		var point_c := _dissolve_points[last]
		var winding := (point_b - point_a).cross(point_c - point_a)
		var squared := winding.length_squared()
		if squared < 0.0000000000000001:
			return false
		var side := _dissolve_removed_position - point_a
		var weight_middle := clampf((point_c - point_a).cross(side).dot(winding) / squared, 0.0, 1.0)
		var weight_last := clampf((point_b - point_a).cross(side).dot(winding) / squared, 0.0, 1.0)
		var weight_first := clampf(1.0 - weight_middle - weight_last, 0.0, 1.0)
		var total := weight_first + weight_middle + weight_last
		if total <= 0.0:
			return false
		var inverse := 1.0 / total
		weight_first *= inverse
		weight_middle *= inverse
		weight_last *= inverse
		var normal_a := _dissolve_normals[first]
		var normal_b := _dissolve_normals[middle]
		var normal_c := _dissolve_normals[last]
		var blended := normal_a * weight_first + normal_b * weight_middle + normal_c * weight_last
		if blended.length_squared() < 0.0000000001:
			return false
		if blended.normalized().dot(_dissolve_removed_normal) < _dissolve_normal_cosine:
			return false
		var colour := _dissolve_colours[first] * weight_first + _dissolve_colours[middle] * weight_middle + _dissolve_colours[last] * weight_last
		if absf(colour.r - _dissolve_removed_colour.r) > DISSOLVE_COLOUR_LIMIT or absf(colour.g - _dissolve_removed_colour.g) > DISSOLVE_COLOUR_LIMIT or absf(colour.b - _dissolve_removed_colour.b) > DISSOLVE_COLOUR_LIMIT:
			return false
	var normal_first := _dissolve_normals[first]
	var normal_second := _dissolve_normals[middle]
	var normal_third := _dissolve_normals[last]
	var spread := 2.0 - 2.0 * normal_first.dot(normal_second)
	spread = maxf(spread, 2.0 - 2.0 * normal_second.dot(normal_third))
	spread = maxf(spread, 2.0 - 2.0 * normal_third.dot(normal_first))
	_triangle_spread = spread
	_triangle_quality = shape
	return true


func _dissolve_triangle_check(first: int, middle: int, last: int) -> bool:
	var point_a := _dissolve_points[first]
	var point_b := _dissolve_points[middle]
	var point_c := _dissolve_points[last]
	var winding := (point_b - point_a).cross(point_c - point_a)
	if winding.dot(_dissolve_outward) >= 0.0:
		return false
	var squared := winding.length_squared()
	if squared < 0.0000000000000001:
		return false
	var a := _dissolve_flat[first]
	var b := _dissolve_flat[middle]
	var c := _dissolve_flat[last]
	var area := (b - a).cross(c - a)
	if area <= DISSOLVE_AREA_LIMIT:
		return false
	var offset := _dissolve_flat_point - a
	var flat_middle := offset.cross(c - a) / area
	var flat_last := (b - a).cross(offset) / area
	var flat_first := 1.0 - flat_middle - flat_last
	_triangle_covers = flat_first > -0.001 and flat_middle > -0.001 and flat_last > -0.001
	if not _triangle_covers:
		return true
	var side := _dissolve_removed_position - point_a
	var weight_middle := clampf((point_c - point_a).cross(side).dot(winding) / squared, 0.0, 1.0)
	var weight_last := clampf((point_b - point_a).cross(side).dot(winding) / squared, 0.0, 1.0)
	var weight_first := clampf(1.0 - weight_middle - weight_last, 0.0, 1.0)
	var total := weight_first + weight_middle + weight_last
	if total <= 0.0:
		return false
	var inverse := 1.0 / total
	weight_first *= inverse
	weight_middle *= inverse
	weight_last *= inverse
	var normal_a := _dissolve_normals[first]
	var normal_b := _dissolve_normals[middle]
	var normal_c := _dissolve_normals[last]
	var blended := normal_a * weight_first + normal_b * weight_middle + normal_c * weight_last
	if blended.length_squared() < 0.0000000001:
		return false
	var dot := blended.normalized().dot(_dissolve_removed_normal)
	if dot < _dissolve_normal_cosine:
		return false
	var colour := _dissolve_colours[first] * weight_first + _dissolve_colours[middle] * weight_middle + _dissolve_colours[last] * weight_last
	var colour_error := maxf(maxf(absf(colour.r - _dissolve_removed_colour.r), absf(colour.g - _dissolve_removed_colour.g)), absf(colour.b - _dissolve_removed_colour.b))
	if colour_error > DISSOLVE_COLOUR_LIMIT:
		return false
	return true


func _compact_mesh(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, triangles: PackedInt32Array, removed: Dictionary) -> Array:
	var kept := PackedInt32Array()
	for triangle in triangles.size() / 3:
		if removed.has(triangle):
			continue
		kept.append(triangles[triangle * 3])
		kept.append(triangles[triangle * 3 + 1])
		kept.append(triangles[triangle * 3 + 2])
	var vertex_map := {}
	var merged_positions := PackedVector3Array()
	var merged_normals := PackedVector3Array()
	var merged_colors := PackedColorArray()
	var merged_materials := PackedInt32Array()
	for vertex: int in kept:
		if vertex_map.has(vertex):
			continue
		vertex_map[vertex] = merged_positions.size()
		merged_positions.append(positions[vertex])
		merged_normals.append(normals[vertex])
		merged_colors.append(colors[vertex])
		merged_materials.append(materials[vertex])
	var merged_indices := PackedInt32Array()
	merged_indices.resize(kept.size())
	for index in kept.size():
		merged_indices[index] = vertex_map[kept[index]]
	return [merged_positions, merged_normals, merged_colors, merged_indices, merged_materials]




func _register_merge_triangle(triangle: int, triangles: PackedInt32Array, vertex_triangles: Dictionary) -> void:
	var base := triangle * 3
	for corner in 3:
		var vertex := triangles[base + corner]
		if vertex_triangles.has(vertex):
			var incident: Array = vertex_triangles[vertex]
			incident.append(triangle)
		else:
			vertex_triangles[vertex] = [triangle]




static func _position_key(point: Vector3) -> Vector3i:
	return Vector3i(roundi(point.x * 1024.0), roundi(point.y * 1024.0), roundi(point.z * 1024.0))


func merge_planar_regions(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, angle_degrees := 5.0, plane_limit := 0.2) -> Array:
	if use_native:
		var native_cosine := cos(deg_to_rad(clampf(angle_degrees, 0.0, 89.0)))
		var native := LVENativeKernels.merge_planar_regions(positions, normals, colors, materials, indices, native_cosine, plane_limit)
		if native.size() == 5:
			return native
	var weld_started := Time.get_ticks_usec() if profile else 0
	var welded := _weld_positions(positions, normals, colors, materials, indices)
	positions = welded[0]
	normals = welded[1]
	colors = welded[2]
	materials = welded[3]
	indices = welded[4]
	_profile_add("planar_weld", weld_started)
	if indices.is_empty():
		return [positions, normals, colors, indices, materials]
	var setup_started := Time.get_ticks_usec() if profile else 0
	var triangle_count := indices.size() / 3
	var triangle_normals := PackedVector3Array()
	triangle_normals.resize(triangle_count)
	var triangle_planes := PackedFloat32Array()
	triangle_planes.resize(triangle_count)
	var edges := {}
	for triangle in triangle_count:
		var base := triangle * 3
		var first := positions[indices[base]]
		var second := positions[indices[base + 1]]
		var third := positions[indices[base + 2]]
		var winding := (second - first).cross(third - first)
		if winding.length_squared() > 0.00000000000001:
			var normal := -winding.normalized()
			triangle_normals[triangle] = normal
			triangle_planes[triangle] = normal.dot(first)
		for corner in 3:
			var first_index := indices[base + corner]
			var second_index := indices[base + (corner + 1) % 3]
			var key := (mini(first_index, second_index) << 32) | maxi(first_index, second_index)
			var owners: Array = edges.get(key, [])
			if owners.is_empty():
				edges[key] = owners
			owners.append(triangle)
	var cosine := cos(deg_to_rad(clampf(angle_degrees, 0.0, 89.0)))
	var region_of := PackedInt32Array()
	region_of.resize(triangle_count)
	region_of.fill(-1)
	var triangles := indices.duplicate()
	var removed := {}
	var merged := false
	var live_keys := {}
	for triangle in triangle_count:
		var triangle_key := _triangle_key(indices[triangle * 3], indices[triangle * 3 + 1], indices[triangle * 3 + 2])
		live_keys[triangle_key] = live_keys.get(triangle_key, 0) + 1
	_profile_add("planar_setup", setup_started)
	var grow_started := Time.get_ticks_usec() if profile else 0
	for seed in triangle_count:
		if region_of[seed] >= 0 or triangle_normals[seed].length_squared() <= 0.00000000000001:
			continue
		var normal := triangle_normals[seed]
		var plane := triangle_planes[seed]
		var region: Array[int] = [seed]
		var queue: Array[int] = [seed]
		region_of[seed] = seed
		while not queue.is_empty():
			var current: int = queue.pop_back()
			for corner in 3:
				var first_index := indices[current * 3 + corner]
				var second_index := indices[current * 3 + (corner + 1) % 3]
				var key := (mini(first_index, second_index) << 32) | maxi(first_index, second_index)
				for neighbor: int in edges[key]:
					if neighbor == current or region_of[neighbor] >= 0:
						continue
					if triangle_normals[neighbor].dot(normal) < cosine:
						continue
					var inside := true
					for vertex in 3:
						var point := positions[indices[neighbor * 3 + vertex]]
						if absf(point.dot(normal) - plane) > plane_limit:
							inside = false
							break
					if not inside:
						continue
					region_of[neighbor] = seed
					queue.append(neighbor)
					region.append(neighbor)
		if region.size() < 2:
			continue
		var replacement := _ear_clip_region(positions, region, indices, normal)
		if replacement.is_empty():
			continue
		if not _valid_replacement(region, indices, replacement):
			continue
		var region_keys := {}
		for triangle: int in region:
			region_keys[_triangle_key(indices[triangle * 3], indices[triangle * 3 + 1], indices[triangle * 3 + 2])] = true
		var collision := false
		for triangle in replacement.size() / 3:
			var replacement_key := _triangle_key(replacement[triangle * 3], replacement[triangle * 3 + 1], replacement[triangle * 3 + 2])
			if live_keys.has(replacement_key) and not region_keys.has(replacement_key):
				collision = true
				break
		if collision:
			continue
		merged = true
		for triangle: int in region:
			var key := _triangle_key(indices[triangle * 3], indices[triangle * 3 + 1], indices[triangle * 3 + 2])
			live_keys[key] -= 1
			if live_keys[key] <= 0:
				live_keys.erase(key)
			removed[triangle] = true
		for triangle in replacement.size() / 3:
			var key := _triangle_key(replacement[triangle * 3], replacement[triangle * 3 + 1], replacement[triangle * 3 + 2])
			live_keys[key] = live_keys.get(key, 0) + 1
		triangles.append_array(replacement)
	_profile_add("planar_grow", grow_started)
	if not merged:
		return [positions, normals, colors, indices, materials]
	var compact_started := Time.get_ticks_usec() if profile else 0
	var compacted := _compact_mesh(positions, normals, colors, materials, triangles, removed)
	_profile_add("planar_compact", compact_started)
	return compacted


func _weld_positions(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
	var lookup := {}
	var counts := PackedInt32Array()
	var canonical := PackedInt32Array()
	canonical.resize(positions.size())
	var out_positions := PackedVector3Array()
	var out_normals := PackedVector3Array()
	var out_colors := PackedColorArray()
	var out_materials := PackedInt32Array()
	var wants_colors := colors.size() == positions.size()
	for vertex in positions.size():
		var key := _position_key(positions[vertex])
		var target: int = lookup.get(key, -1)
		if target < 0:
			target = out_positions.size()
			lookup[key] = target
			out_positions.append(positions[vertex])
			out_normals.append(normals[vertex])
			out_colors.append(colors[vertex] if wants_colors else Color.WHITE)
			out_materials.append(materials[vertex])
			counts.append(1)
		else:
			out_normals[target] = out_normals[target] + normals[vertex]
			if wants_colors:
				out_colors[target] = out_colors[target] + colors[vertex]
			counts[target] += 1
		canonical[vertex] = target
	for target in out_normals.size():
		var normal := out_normals[target]
		out_normals[target] = normal.normalized() if normal.length_squared() > 0.0000000001 else Vector3.UP
		if wants_colors:
			out_colors[target] = out_colors[target] / float(maxi(counts[target], 1))
	var out_indices := PackedInt32Array()
	for triangle in indices.size() / 3:
		var first := canonical[indices[triangle * 3]]
		var second := canonical[indices[triangle * 3 + 1]]
		var third := canonical[indices[triangle * 3 + 2]]
		if first == second or second == third or first == third:
			continue
		out_indices.append(first)
		out_indices.append(second)
		out_indices.append(third)
	return [out_positions, out_normals, out_colors, out_materials, out_indices]


func _valid_replacement(region: Array[int], indices: PackedInt32Array, replacement: PackedInt32Array) -> bool:
	var boundary := {}
	var region_edges := {}
	for triangle: int in region:
		for corner in 3:
			var first := indices[triangle * 3 + corner]
			var second := indices[triangle * 3 + (corner + 1) % 3]
			var key := (mini(first, second) << 32) | maxi(first, second)
			region_edges[key] = region_edges.get(key, 0) + 1
	for key: int in region_edges:
		if region_edges[key] == 1:
			boundary[key] = true
		elif region_edges[key] != 2:
			return false
	var replacement_edges := {}
	for triangle in replacement.size() / 3:
		for corner in 3:
			var first := replacement[triangle * 3 + corner]
			var second := replacement[triangle * 3 + (corner + 1) % 3]
			var key := (mini(first, second) << 32) | maxi(first, second)
			replacement_edges[key] = replacement_edges.get(key, 0) + 1
	for key: int in replacement_edges:
		var expected := 1 if boundary.has(key) else 2
		if replacement_edges[key] != expected:
			return false
	for key: int in boundary:
		if replacement_edges.get(key, 0) != 1:
			return false
	return true


func _triangle_key(first: int, second: int, third: int) -> Vector3i:
	var low := mini(mini(first, second), third)
	var high := maxi(maxi(first, second), third)
	return Vector3i(low, first + second + third - low - high, high)


func _ear_clip_region(positions: PackedVector3Array, region: Array[int], indices: PackedInt32Array, normal: Vector3) -> PackedInt32Array:
	var edge_count := {}
	for triangle: int in region:
		for corner in 3:
			var first := indices[triangle * 3 + corner]
			var second := indices[triangle * 3 + (corner + 1) % 3]
			var key := (mini(first, second) << 32) | maxi(first, second)
			edge_count[key] = edge_count.get(key, 0) + 1
	var links := {}
	for key: int in edge_count:
		if edge_count[key] != 1:
			continue
		var first := key >> 32
		var second := key & 0xFFFFFFFF
		var first_links: Array = links.get(first, [])
		if first_links.is_empty():
			links[first] = first_links
		first_links.append(second)
		var second_links: Array = links.get(second, [])
		if second_links.is_empty():
			links[second] = second_links
		second_links.append(first)
	if links.size() < 3:
		return PackedInt32Array()
	for vertex: int in links:
		if links[vertex].size() != 2:
			return PackedInt32Array()
	var start: int = links.keys()[0]
	var loop := PackedInt32Array()
	loop.append(start)
	var previous := -1
	var current := start
	while true:
		var neighbors: Array = links[current]
		var next: int = neighbors[0] if neighbors[0] != previous else neighbors[1]
		if next == start:
			break
		if loop.has(next) or loop.size() > links.size():
			return PackedInt32Array()
		loop.append(next)
		previous = current
		current = next
	if loop.size() != links.size():
		return PackedInt32Array()
	var tangent := Vector3.RIGHT - normal * normal.x
	if tangent.length_squared() <= 0.00000000000001:
		tangent = Vector3.UP - normal * normal.y
	if tangent.length_squared() <= 0.00000000000001:
		tangent = Vector3.FORWARD - normal * normal.z
	tangent = tangent.normalized()
	var bitangent := normal.cross(tangent)
	var flat := PackedVector2Array()
	for vertex: int in loop:
		var point := positions[vertex]
		flat.append(Vector2(point.dot(tangent), point.dot(bitangent)))
	var area := 0.0
	for index in flat.size():
		area += flat[index].cross(flat[(index + 1) % flat.size()])
	if absf(area) <= 0.0000001:
		return PackedInt32Array()
	if area < 0.0:
		flat.reverse()
		loop.reverse()
	if not _simple_loop(flat):
		return PackedInt32Array()
	var result := _ear_clip(flat, loop)
	if result.is_empty():
		return PackedInt32Array()
	for triangle in range(0, result.size(), 3):
		var first := result[triangle]
		var second := result[triangle + 1]
		var third := result[triangle + 2]
		var face := (positions[second] - positions[first]).cross(positions[third] - positions[first])
		if face.length_squared() <= 0.000000000001:
			return PackedInt32Array()
		if face.dot(normal) > 0.0:
			result[triangle + 1] = third
			result[triangle + 2] = second
	return result


func _simple_loop(flat: PackedVector2Array) -> bool:
	var count := flat.size()
	for first in count:
		var first_start := flat[first]
		var first_end := flat[(first + 1) % count]
		for second in range(first + 2, count):
			if first == 0 and second == count - 1:
				continue
			var second_start := flat[second]
			var second_end := flat[(second + 1) % count]
			if _segments_cross(first_start, first_end, second_start, second_end):
				return false
	return true


func _segments_cross(first_start: Vector2, first_end: Vector2, second_start: Vector2, second_end: Vector2) -> bool:
	var first_side := (first_end - first_start).cross(second_start - first_start)
	var second_side := (first_end - first_start).cross(second_end - first_start)
	var third_side := (second_end - second_start).cross(first_start - second_start)
	var fourth_side := (second_end - second_start).cross(first_end - second_start)
	return (first_side > 0.000000001 and second_side < -0.000000001 or first_side < -0.000000001 and second_side > 0.000000001) and (third_side > 0.000000001 and fourth_side < -0.000000001 or third_side < -0.000000001 and fourth_side > 0.000000001)


func _ear_clip(flat: PackedVector2Array, loop: PackedInt32Array) -> PackedInt32Array:
	var remaining: Array[int] = []
	for index in flat.size():
		remaining.append(index)
	var result := PackedInt32Array()
	var guard := 0
	var limit := flat.size() * flat.size()
	while remaining.size() > 3 and guard < limit:
		guard += 1
		var best_position := -1
		var best_diagonal := INF
		var best_quality := -1.0
		var fallback_position := -1
		var fallback_diagonal := INF
		for position in remaining.size():
			var previous := remaining[(position + remaining.size() - 1) % remaining.size()]
			var current := remaining[position]
			var next := remaining[(position + 1) % remaining.size()]
			var first := flat[previous]
			var second := flat[current]
			var third := flat[next]
			if (second - first).cross(third - second) <= 0.000000001:
				continue
			var contains := false
			for other: int in remaining:
				if other == previous or other == current or other == next:
					continue
				if _point_in_triangle(flat[other], first, second, third):
					contains = true
					break
			if contains:
				continue
			var diagonal := first.distance_squared_to(third)
			if diagonal < fallback_diagonal:
				fallback_diagonal = diagonal
				fallback_position = position
			var quality := _ear_quality(first, second, third)
			if quality < 0.005:
				continue
			if diagonal < best_diagonal - 0.0000001 or (absf(diagonal - best_diagonal) <= 0.0000001 and quality > best_quality):
				best_position = position
				best_diagonal = diagonal
				best_quality = quality
		if best_position < 0:
			best_position = fallback_position
		if best_position < 0:
			return PackedInt32Array()
		var previous := remaining[(best_position + remaining.size() - 1) % remaining.size()]
		var current := remaining[best_position]
		var next := remaining[(best_position + 1) % remaining.size()]
		result.append(loop[previous])
		result.append(loop[current])
		result.append(loop[next])
		remaining.remove_at(best_position)
	if remaining.size() != 3:
		return PackedInt32Array()
	result.append(loop[remaining[0]])
	result.append(loop[remaining[1]])
	result.append(loop[remaining[2]])
	return result


func _ear_quality(first: Vector2, second: Vector2, third: Vector2) -> float:
	var longest := maxf(first.distance_squared_to(second), maxf(second.distance_squared_to(third), third.distance_squared_to(first)))
	if longest <= 0.000000000001:
		return 0.0
	return absf((second - first).cross(third - first)) / longest


static func _point_in_triangle(point: Vector2, first: Vector2, second: Vector2, third: Vector2) -> bool:
	var first_edge := (second - first).cross(point - first)
	var second_edge := (third - second).cross(point - second)
	var third_edge := (first - third).cross(point - third)
	return first_edge >= -0.000000001 and second_edge >= -0.000000001 and third_edge >= -0.000000001


func dissolve_collinear(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, iterations := 4) -> Array:
	if use_native:
		var native := LVENativeKernels.dissolve_collinear(positions, normals, colors, materials, indices, iterations, _dissolve_crease_cosine)
		if native.size() == 5:
			return native
	var current_positions := positions
	var current_normals := normals
	var current_colors := colors
	var current_materials := materials
	var current_indices := indices
	for _iteration in iterations:
		var register_started := Time.get_ticks_usec() if profile else 0
		var triangles := current_indices.duplicate()
		var vertex_triangles := {}
		for triangle in current_indices.size() / 3:
			for corner in 3:
				var vertex := current_indices[triangle * 3 + corner]
				var incident: Array = vertex_triangles.get(vertex, [])
				if incident.is_empty():
					vertex_triangles[vertex] = incident
				incident.append(triangle)
		_profile_add("straight_register", register_started)
		var removed := {}
		var changed := false
		var search_us := 0
		var scan_started := Time.get_ticks_usec() if profile else 0
		for vertex: int in vertex_triangles:
			var incident: Array = vertex_triangles[vertex]
			if incident.size() < 3:
				continue
			var blocked := false
			for triangle: int in incident:
				if removed.has(triangle):
					blocked = true
					break
			if blocked:
				continue
			var links := {}
			for triangle: int in incident:
				var first := -1
				var second := -1
				for corner in 3:
					var candidate := current_indices[triangle * 3 + corner]
					if candidate == vertex:
						continue
					if first < 0:
						first = candidate
					else:
						second = candidate
				if first < 0 or second < 0:
					blocked = true
					break
				_append_link(links, first, second)
				_append_link(links, second, first)
			if blocked:
				continue
			var order := _link_cycle(links)
			if order.size() < 4:
				continue
			var applied := false
			var vertex_position := current_positions[vertex]
			var pair_started := Time.get_ticks_usec() if profile else 0
			for first_index in order.size():
				if applied:
					break
				var first := order[first_index]
				for second_index in range(first_index + 2, order.size()):
					if first_index == 0 and second_index == order.size() - 1:
						continue
					var second := order[second_index]
					var first_direction := (current_positions[first] - vertex_position).normalized()
					var second_direction := (current_positions[second] - vertex_position).normalized()
					if first_direction.dot(second_direction) > -0.999:
						continue
					var first_chain := PackedInt32Array()
					for index in range(first_index, second_index + 1):
						first_chain.append(order[index])
					var second_chain := PackedInt32Array()
					for index in range(second_index, order.size()):
						second_chain.append(order[index])
					for index in range(0, first_index + 1):
						second_chain.append(order[index])
					if first_chain.size() < 3 or second_chain.size() < 3:
						continue
					var first_normal := _side_normal(current_positions, current_indices, incident, first_chain)
					var second_normal := _side_normal(current_positions, current_indices, incident, second_chain)
					if first_normal.is_zero_approx() or second_normal.is_zero_approx():
						continue
					var first_polygon := _triangulate_polygon(current_positions, first_chain, first_normal)
					var second_polygon := _triangulate_polygon(current_positions, second_chain, second_normal)
					if first_polygon.is_empty() or second_polygon.is_empty():
						continue
					if not _valid_collinear(first_chain, first_polygon) or not _valid_collinear(second_chain, second_polygon):
						continue
					for triangle: int in incident:
						removed[triangle] = true
					triangles.append_array(first_polygon)
					triangles.append_array(second_polygon)
					changed = true
					applied = true
					break
			if profile:
				search_us += Time.get_ticks_usec() - pair_started
		if profile:
			_profile_add("straight_scan", scan_started)
			_profile_add("straight_search", Time.get_ticks_usec() - search_us)
		if not changed:
			break
		var compact_started := Time.get_ticks_usec() if profile else 0
		var compacted := _compact_mesh(current_positions, current_normals, current_colors, current_materials, triangles, removed)
		_profile_add("straight_compact", compact_started)
		current_positions = compacted[0]
		current_normals = compacted[1]
		current_colors = compacted[2]
		current_indices = compacted[3]
		current_materials = compacted[4]
	return [current_positions, current_normals, current_colors, current_indices, current_materials]


func dissolve_coplanar(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, angle_degrees := 1.0, iterations := 4) -> Array:
	var cosine := cos(deg_to_rad(clampf(angle_degrees, 0.0, 89.0)))
	if use_native:
		var native := LVENativeKernels.dissolve_coplanar(positions, normals, colors, materials, indices, cosine, iterations)
		if native.size() == 5:
			return native
	var current_positions := positions
	var current_normals := normals
	var current_colors := colors
	var current_materials := materials
	var current_indices := indices
	for _iteration in iterations:
		var triangles := current_indices.duplicate()
		var vertex_triangles := {}
		for triangle in current_indices.size() / 3:
			for corner in 3:
				var vertex := current_indices[triangle * 3 + corner]
				var incident: Array = vertex_triangles.get(vertex, [])
				if incident.is_empty():
					vertex_triangles[vertex] = incident
				incident.append(triangle)
		var removed := {}
		var changed := false
		for vertex: int in vertex_triangles:
			var incident: Array = vertex_triangles[vertex]
			if incident.size() < 3:
				continue
			var blocked := false
			for triangle: int in incident:
				if removed.has(triangle):
					blocked = true
					break
			if blocked:
				continue
			var links := {}
			var first_normal := Vector3.ZERO
			var coplanar := true
			for triangle: int in incident:
				var first := -1
				var second := -1
				var a := current_positions[current_indices[triangle * 3]]
				var b := current_positions[current_indices[triangle * 3 + 1]]
				var c := current_positions[current_indices[triangle * 3 + 2]]
				var winding := (b - a).cross(c - a)
				if winding.length_squared() <= 0.000000000001:
					coplanar = false
					break
				var face := -winding.normalized()
				if first_normal.is_zero_approx():
					first_normal = face
				elif first_normal.dot(face) < cosine:
					coplanar = false
					break
				for corner in 3:
					var candidate := current_indices[triangle * 3 + corner]
					if candidate == vertex:
						continue
					if first < 0:
						first = candidate
					else:
						second = candidate
				if first < 0 or second < 0:
					coplanar = false
					break
				_append_link(links, first, second)
				_append_link(links, second, first)
			if not coplanar:
				continue
			var cycle := _link_cycle(links)
			if cycle.size() < 3:
				continue
			var polygon := _triangulate_polygon(current_positions, cycle, first_normal)
			if polygon.is_empty():
				continue
			if not _valid_collinear(cycle, polygon):
				continue
			for triangle: int in incident:
				removed[triangle] = true
			triangles.append_array(polygon)
			changed = true
		if not changed:
			break
		var compacted := _compact_mesh(current_positions, current_normals, current_colors, current_materials, triangles, removed)
		current_positions = compacted[0]
		current_normals = compacted[1]
		current_colors = compacted[2]
		current_indices = compacted[3]
		current_materials = compacted[4]
	return [current_positions, current_normals, current_colors, current_indices, current_materials]


func _side_normal(positions: PackedVector3Array, indices: PackedInt32Array, incident: Array, chain: PackedInt32Array) -> Vector3:
	var normal := Vector3.ZERO
	for index in range(chain.size() - 1):
		var face := _face_normal(positions, indices, incident, chain[index], chain[index + 1])
		if face.is_zero_approx():
			return Vector3.ZERO
		if normal.is_zero_approx():
			normal = face
		elif normal.dot(face) < _dissolve_crease_cosine:
			return Vector3.ZERO
	return normal


func _triangulate_polygon(positions: PackedVector3Array, polygon: PackedInt32Array, normal: Vector3) -> PackedInt32Array:
	var tangent := Vector3.RIGHT - normal * normal.x
	if tangent.length_squared() <= 0.00000000000001:
		tangent = Vector3.UP - normal * normal.y
	if tangent.length_squared() <= 0.00000000000001:
		tangent = Vector3.FORWARD - normal * normal.z
	tangent = tangent.normalized()
	var bitangent := normal.cross(tangent)
	var flat := PackedVector2Array()
	for vertex: int in polygon:
		var point := positions[vertex]
		flat.append(Vector2(point.dot(tangent), point.dot(bitangent)))
	var area := 0.0
	for index in flat.size():
		area += flat[index].cross(flat[(index + 1) % flat.size()])
	if absf(area) <= 0.0000001:
		return PackedInt32Array()
	if area < 0.0:
		flat.reverse()
		polygon.reverse()
	if not _simple_loop(flat):
		return PackedInt32Array()
	var result := _ear_clip(flat, polygon)
	if result.is_empty():
		return PackedInt32Array()
	for triangle in range(0, result.size(), 3):
		var first := result[triangle]
		var second := result[triangle + 1]
		var third := result[triangle + 2]
		var face := (positions[second] - positions[first]).cross(positions[third] - positions[first])
		if face.length_squared() <= 0.000000000001:
			return PackedInt32Array()
		if face.dot(normal) > 0.0:
			result[triangle + 1] = third
			result[triangle + 2] = second
	return result


func _valid_collinear(chain: PackedInt32Array, polygon: PackedInt32Array) -> bool:
	var boundary := {}
	for index in range(chain.size() - 1):
		var first := chain[index]
		var second := chain[index + 1]
		boundary[(mini(first, second) << 32) | maxi(first, second)] = true
	var first := chain[chain.size() - 1]
	var second := chain[0]
	boundary[(mini(first, second) << 32) | maxi(first, second)] = true
	var counts := {}
	for triangle in polygon.size() / 3:
		for corner in 3:
			var edge_first := polygon[triangle * 3 + corner]
			var edge_second := polygon[triangle * 3 + (corner + 1) % 3]
			var key := (mini(edge_first, edge_second) << 32) | maxi(edge_first, edge_second)
			counts[key] = counts.get(key, 0) + 1
	for key: int in counts:
		var expected := 1 if boundary.has(key) else 2
		if counts[key] != expected:
			return false
	for key: int in boundary:
		if counts.get(key, 0) != 1:
			return false
	return true


func _append_link(links: Dictionary, first: int, second: int) -> void:
	var neighbors: Array = links.get(first, [])
	if neighbors.is_empty():
		links[first] = neighbors
	neighbors.append(second)


func _link_cycle(links: Dictionary) -> PackedInt32Array:
	var start: int = links.keys()[0]
	var order := PackedInt32Array()
	order.append(start)
	var previous := -1
	var current := start
	while order.size() < links.size():
		var neighbors: Array = links[current]
		if neighbors.size() != 2:
			return PackedInt32Array()
		var next: int = neighbors[0] if neighbors[0] != previous else neighbors[1]
		if next == start or order.has(next):
			return PackedInt32Array()
		order.append(next)
		previous = current
		current = next
	if not links[current].has(start):
		return PackedInt32Array()
	return order


func _face_normal(positions: PackedVector3Array, indices: PackedInt32Array, incident: Array, first: int, second: int) -> Vector3:
	for triangle: int in incident:
		var found := 0
		for corner in 3:
			var vertex := indices[triangle * 3 + corner]
			if vertex == first or vertex == second:
				found += 1
		if found != 2:
			continue
		var a := positions[indices[triangle * 3]]
		var b := positions[indices[triangle * 3 + 1]]
		var c := positions[indices[triangle * 3 + 2]]
		var winding := (b - a).cross(c - a)
		if winding.length_squared() > 0.000000000001:
			return -winding.normalized()
	return Vector3.ZERO



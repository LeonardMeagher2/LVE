class_name VoxelPicking
extends RefCounted


const NONE:Vector3i = Vector3i(Vector3.INF)

static func start_pick(origin: Vector3, dir: Vector3, frame: VoxelFrame, forward: Vector3, slice := false) -> PickResult:
	if slice:
		var sliced := ray_voxel(origin, dir, frame, AABB(), State.floor_axis, State.slice_first(), State.slice_count())
		if sliced.hit != VoxelPicking.NONE:
			sliced.target = sliced.hit
			sliced.add_target = sliced.hit + sliced.entry
			sliced.plane = view_plane(sliced.target, origin, forward)
			return sliced
		return slice_pick(origin, dir, frame)
	var res := ray_voxel(origin, dir, frame)
	if res.hit != VoxelPicking.NONE:
		res.target = res.hit
		res.add_target = res.hit + res.entry
		res.plane = view_plane(res.target, origin, forward)
		return res
	return ground_pick(origin, dir, forward)


static func slice_pick(origin: Vector3, dir: Vector3, frame: VoxelFrame) -> PickResult:
	var axis := State.floor_axis
	var denom := dir[axis]
	if absf(denom) < 1e-8:
		return PickResult.new()
	var level := State.slice_level()
	var t: float = (level - origin[axis]) / denom
	if t <= 0.0:
		return PickResult.new()
	var point: Vector3 = origin + dir * t
	var cell := Vector3i(floori(point.x + 0.5), floori(point.y + 0.5), floori(point.z + 0.5))
	cell[axis] = State.floor_index
	var res := PickResult.new()
	res.target = cell
	res.add_target = cell
	res.hit = cell if frame != null and frame.has(cell) else VoxelPicking.NONE
	res.plane = slice_plane()
	return res


static func slice_plane() -> StrokePlane:
	var axis := State.floor_axis
	var plane := StrokePlane.new()
	plane.axis = axis
	plane.cell_index = State.floor_index
	var point := Vector3.ZERO
	point[axis] = State.slice_level()
	plane.point = point
	var normal := Vector3.ZERO
	normal[axis] = 1.0
	plane.normal = normal
	return plane


static func drag_pick(origin: Vector3, dir: Vector3, frame: VoxelFrame, plane: StrokePlane) -> PickResult:
	var denom := dir.dot(plane.normal)
	if absf(denom) < 1e-8:
		return PickResult.new()
	var t: float = (plane.point - origin).dot(plane.normal) / denom
	if t <= 0.0:
		return PickResult.new()
	var gp: Vector3 = origin + dir * t
	var c := Vector3i(int(floori(gp.x + 0.5)), int(floori(gp.y + 0.5)), int(floori(gp.z + 0.5)))
	c[plane.axis] = plane.cell_index
	var res := PickResult.new()
	res.target = c
	res.hit = c if frame != null and frame.has(c) else VoxelPicking.NONE
	return res


static func view_axis(forward: Vector3) -> int:
	var toward: Vector3 = -forward
	var x := absf(toward.x)
	var y := absf(toward.y)
	var z := absf(toward.z)
	if y >= x and y >= z:
		return 1
	if z >= x:
		return 2
	return 0


static func view_plane(target: Vector3i, origin: Vector3, forward: Vector3) -> StrokePlane:
	var axis := view_axis(forward)
	var side := 1.0 if origin[axis] >= float(target[axis]) else -1.0
	var plane := StrokePlane.new()
	plane.axis = axis
	plane.cell_index = target[axis]
	var pt := Vector3.ZERO
	pt[axis] += float(target[axis]) + 0.5 * side
	plane.point = pt
	var n := Vector3.ZERO
	n[axis] = 1.0
	plane.normal = n
	return plane


static func view_plane_through(point: Vector3, forward: Vector3) -> StrokePlane:
	var plane := StrokePlane.new()
	plane.axis = view_axis(forward)
	plane.cell_index = 0
	plane.point = point
	var n := Vector3.ZERO
	n[plane.axis] = 1.0
	plane.normal = n
	return plane


static func ray_voxel(origin: Vector3, dir: Vector3, frame: VoxelFrame, supplied_bounds := AABB(), slice_axis := -1, slice_first := 0, slice_count := 0) -> PickResult:
	var res := PickResult.new()
	if frame == null:
		return res
	if dir == Vector3.ZERO:
		return res
	var bounds := supplied_bounds
	if not bounds.has_volume():
		bounds = frame.get_bounds()
	if not bounds.has_volume():
		return res
	var native := _native_ray_voxel(origin, dir, frame, bounds, slice_axis, slice_first, slice_count)
	if native.size() == 3:
		if bool(native[0]):
			res.hit = native[1]
			res.entry = native[2]
		return res
	push_error("The native picking kernel returned no cell")
	return res


static func _native_ray_voxel(origin: Vector3, dir: Vector3, frame: VoxelFrame, bounds: AABB, slice_axis: int, slice_first: int, slice_count: int) -> Array:
	if not LVENativeKernels.available():
		return []
	var locations := PackedInt32Array()
	var grids: Array = []
	var sparse_slots: Array = []
	var sparse_values: Array = []
	for location: Vector3i in frame.chunks:
		var chunk: VoxelFrame.Chunk = frame.chunks[location]
		locations.append(location.x)
		locations.append(location.y)
		locations.append(location.z)
		grids.append(chunk.grid)
		sparse_slots.append(chunk._sparse_slots)
		sparse_values.append(chunk._sparse_values)
	var result: Array = LVENativeKernels.ray_voxel(origin, dir, bounds, locations, grids, sparse_slots, sparse_values, slice_axis, slice_first, slice_count)
	if result.size() != 3:
		return []
	return result


static func ground_pick(origin: Vector3, dir: Vector3, forward: Vector3) -> PickResult:
	var axis := State.floor_axis
	var denom := dir[axis]
	if absf(denom) < 1e-8:
		return PickResult.new()
	var level := float(State.floor_index) - 0.5
	var t: float = (level - origin[axis]) / denom
	if t <= 0.0:
		return PickResult.new()
	var p: Vector3 = origin + dir * t
	var c := Vector3i.ZERO
	for i in 3:
		if i != axis:
			c[i] = int(floori(p[i] + 0.5))
	if origin[axis] >= level:
		c[axis] = State.floor_index
	else:
		c[axis] = State.floor_index - 1
	var res := PickResult.new()
	res.target = c
	res.add_target = c
	res.plane = view_plane(c, origin, forward)
	return res

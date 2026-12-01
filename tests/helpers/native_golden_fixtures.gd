extends RefCounted


const MATERIAL := Color.WHITE


static func outline_names() -> Array[String]:
	return ["single", "unit", "chunk", "two_chunks", "negative", "shell", "scattered", "random", "wide"]


static func outline_shapes() -> Array:
	var shapes: Array = []
	shapes.append(_box(Vector3i(2, 3, 4), Vector3i(2, 3, 4)))
	shapes.append(_box(Vector3i.ZERO, Vector3i.ONE))
	shapes.append(_box(Vector3i.ZERO, Vector3i(15, 15, 15)))
	shapes.append(_box(Vector3i.ZERO, Vector3i(31, 15, 15)))
	shapes.append(_box(Vector3i(-14, -7, -5), Vector3i(3, 4, 6)))
	shapes.append(_shell(Vector3i(0, 0, 0), Vector3i(19, 19, 19)))
	shapes.append(_scattered(20, 2))
	shapes.append(_random(8, 71))
	shapes.append(_box(Vector3i.ZERO, Vector3i(63, 31, 31)))
	return shapes


static func picking_names() -> Array[String]:
	return ["box", "single", "sparse", "negative"]


static func picking_frames() -> Array[VoxelFrame]:
	var frames: Array[VoxelFrame] = []
	var box := VoxelFrame.new()
	_fill_box(box, Vector3i(-2, -2, -2), Vector3i(6, 5, 4))
	frames.append(box)
	var single := VoxelFrame.new()
	single.set_cell(Vector3i(3, 1, 4), VoxelFrame.material(MATERIAL))
	frames.append(single)
	var sparse := VoxelFrame.new()
	for index in 40:
		sparse.set_cell(Vector3i((index * 3) % 20, (index * 7) % 12, (index * 11) % 20), VoxelFrame.material(MATERIAL))
	for location: Vector3i in sparse.chunks:
		var chunk: VoxelFrame.Chunk = sparse.chunks[location]
		chunk.compress_if_sparse()
	frames.append(sparse)
	var negative := VoxelFrame.new()
	_fill_box(negative, Vector3i(-20, -6, -18), Vector3i(-9, -2, -8))
	frames.append(negative)
	return frames


static func hash_floats(values: PackedFloat32Array) -> int:
	var hash := 1469598103934665603
	for byte: int in values.to_byte_array():
		hash = (hash ^ byte) * 1099511628211
		hash = hash & 0x7fffffffffffffff
	return hash


static func picking_rays(bounds: AABB) -> Array:
	var rays: Array = []
	var center := bounds.get_center()
	for index in 28:
		var angle := index * 0.7337 + 0.17
		var lift := 0.3 + (index % 6) * 0.19
		var target := center + Vector3(
			((index * 5) % 7) * 0.37 - 1.1,
			((index * 3) % 5) * 0.41 - 0.8,
			((index * 2) % 6) * 0.43 - 1.2
		)
		var origin := target + Vector3(cos(angle) * 43.25, lift * 37.5, sin(angle) * 39.75)
		rays.append([origin, (target - origin).normalized(), -1, 0, 0])
	for axis in 3:
		rays.append([Vector3(40.25, 22.75, 30.25), Vector3(-1.0, -0.6, -0.8).normalized(), axis, -4, 3])
	return rays


static func _box(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	selection.from_box(min_corner, max_corner)
	return selection


static func _shell(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				var inside := x > min_corner.x and x < max_corner.x and y > min_corner.y and y < max_corner.y and z > min_corner.z and z < max_corner.z
				if not inside:
					selection.add(Vector3i(x, y, z))
	return selection


static func _scattered(side: int, step: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(0, side, step):
		for y in range(0, side, step):
			for x in range(0, side, step):
				selection.add(Vector3i(x, y, z))
	return selection


static func _random(side: int, seed: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in side:
		for y in side:
			for x in side:
				seed = (seed * 1103515245 + 12345) & 0x7fffffff
				if seed % 100 < 40:
					selection.add(Vector3i(x, y, z))
	return selection


static func _fill_box(frame: VoxelFrame, min_cell: Vector3i, max_cell: Vector3i) -> void:
	var material := VoxelFrame.material(MATERIAL)
	var cells := {}
	for z in range(min_cell.z, max_cell.z + 1):
		for y in range(min_cell.y, max_cell.y + 1):
			for x in range(min_cell.x, max_cell.x + 1):
				cells[Vector3i(x, y, z)] = material
	frame.set_cells(cells)

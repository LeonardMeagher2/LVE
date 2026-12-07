extends RefCounted


const NEIGHBORS := [
	Vector3i.LEFT,
	Vector3i.RIGHT,
	Vector3i.DOWN,
	Vector3i.UP,
	Vector3i.FORWARD,
	Vector3i.BACK,
]


static func is_exposed(frame, cell: Vector3i) -> bool:
	if not frame.has(cell):
		return false
	for neighbor: Vector3i in NEIGHBORS:
		if not frame.has(cell + neighbor):
			return true
	return false


static func is_face_exposed(frame, cell: Vector3i, face: int, slice_axis := -1, slice_index := 0, slice_count := 1) -> bool:
	if face < 0 or face >= NEIGHBORS.size():
		return false
	if not frame.has(cell):
		return false
	var neighbor: Vector3i = cell + NEIGHBORS[face]
	if slice_axis >= 0 and (neighbor[slice_axis] < slice_index or neighbor[slice_axis] >= slice_index + slice_count):
		return true
	return not frame.has(neighbor)

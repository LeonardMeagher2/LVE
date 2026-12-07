extends VoxelTool


var _face := -1


func apply(_target: Vector3i, hit: Vector3i) -> bool:
	if hit == VoxelPicking.NONE or not State.can_edit(hit):
		return false
	if not State.has_cell(hit):
		return false
	State.set_material(_sample(hit))
	return false


func finish_on_switch() -> void:
	cancel_stroke()


func _pick_start(origin: Vector3, dir: Vector3) -> PickResult:
	var pick := super._pick_start(origin, dir)
	_face = VoxelFrame.face_index(pick.entry) if pick.hit != VoxelPicking.NONE and not State.slice_enabled else -1
	return pick


func _sample(cell: Vector3i) -> PackedFloat32Array:
	var frame := State.get_current_voxel_frame()
	if _face >= 0:
		return frame.face_material(cell, _face)
	return frame.get_material(cell)

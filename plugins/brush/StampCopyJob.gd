extends VoxelFrame.EditJob


var source_frame: VoxelFrame
var selection_mask := {}
var pattern := {}
var pattern_materials := {}
var pattern_faces := {}
var center := Vector3i.ZERO
var center_pattern := true
var _colors := {}
var _materials := {}
var _faces := {}
var _bounds := AABB()


func run() -> void:
	stage("Preparing voxel source", selection_mask.size() if not selection_mask.is_empty() else source_frame.count())
	var completed := 0
	if selection_mask.is_empty():
		for chunk in source_frame.chunks.values():
			for cell_position: Vector3i in chunk.world_cells():
				_include(cell_position, chunk.get_material(cell_position))
				completed += 1
				if completed % 4096 == 0 and not checkpoint(completed):
					return
	else:
		for cell_position: Vector3i in selection_mask:
			_include(cell_position, source_frame.get_material(cell_position))
			completed += 1
			if completed % 4096 == 0 and not checkpoint(completed):
				return
	center = Vector3i(_bounds.get_center().floor()) if center_pattern else Vector3i.ZERO
	stage("Preparing voxel pattern", _colors.size())
	completed = 0
	for cell_position: Vector3i in _colors:
		var offset := cell_position - center
		pattern[offset] = _colors[cell_position]
		pattern_materials[offset] = _materials[cell_position]
		if _faces.has(cell_position):
			pattern_faces[offset] = _faces[cell_position]
		completed += 1
		if completed % 4096 == 0 and not checkpoint(completed):
			return


func _include(cell_position: Vector3i, cell_material: PackedFloat32Array) -> void:
	var cell_color := VoxelFrame.material_color(cell_material)
	if cell_color == Color.TRANSPARENT:
		return
	_colors[cell_position] = cell_color
	_materials[cell_position] = cell_material
	var overrides := source_frame.face_overrides(cell_position)
	var kept := {}
	for face: int in overrides:
		if overrides[face] != cell_material:
			kept[face] = overrides[face]
	if not kept.is_empty():
		_faces[cell_position] = kept
	var cell_bounds := AABB(Vector3(cell_position) - Vector3.ONE * 0.5, Vector3.ONE)
	_bounds = _bounds.merge(cell_bounds) if _bounds.has_volume() else cell_bounds

extends MeshInstance3D


const VoxelPreviewScript := preload("res://Globals/Rendering/VoxelPreview.gd")

const FACE_OFFSET := 0.01

const CLEAR_COLOR := Color(1.0, 0.25, 0.2, 0.6)

var clear_display := false

var _paint_material := _make_paint_material()

var _clear_material := _make_clear_material()

var _installed_cells := {}


class Quads extends RefCounted:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	var cells := {}


static func build_quads(targets: Array, job: VoxelFrame.EditJob = null) -> Quads:
	var quads := Quads.new()
	var keys := {}
	var cells := {}
	var completed := 0
	for target: Array in targets:
		var cell: Vector3i = target[0]
		var face: int = target[1]
		completed += 1
		if job != null and completed % 4096 == 0 and not job.checkpoint(completed):
			return Quads.new()
		if face < 0 or face >= VoxelFrame.FACE_SLOTS:
			continue
		var key := Vector4i(cell.x, cell.y, cell.z, face)
		if keys.has(key):
			continue
		keys[key] = true
		cells[cell] = true
		_append_quad(quads, cell, face)
	cells.make_read_only()
	quads.cells = cells
	return quads


static func _append_quad(quads: Quads, cell: Vector3i, face: int) -> void:
	var axis := face >> 1
	var positive := (face & 1) == 1
	var normal := Vector3.ZERO
	normal[axis] = 1.0 if positive else -1.0
	var center := Vector3(cell) + normal * (0.5 + FACE_OFFSET)
	var across := Vector3.ZERO
	across[(axis + 1) % 3] = 0.5
	var along := Vector3.ZERO
	along[(axis + 2) % 3] = 0.5
	var base := quads.vertices.size()
	quads.vertices.append(center - across - along)
	quads.vertices.append(center + across - along)
	quads.vertices.append(center + across + along)
	quads.vertices.append(center - across + along)
	for _index in 4:
		quads.normals.append(normal)
	var order := [0, 2, 1, 0, 3, 2] if positive else [0, 1, 2, 0, 2, 3]
	for offset: int in order:
		quads.indices.append(base + offset)


func show_quads(quads: Quads, brush_material: PackedFloat32Array, clear: bool) -> void:
	if quads == null or quads.vertices.is_empty():
		hide_preview()
		return
	clear_display = clear
	if clear:
		material_override = _clear_material
	else:
		VoxelPreviewScript._apply_material(_paint_material, brush_material)
		material_override = _paint_material
	mesh = _mesh_from(quads)
	_installed_cells = quads.cells
	visible = true


func hide_preview() -> void:
	clear_display = false
	_installed_cells = {}
	mesh = null
	visible = false


func installed_cells() -> Dictionary:
	return _installed_cells


func is_settled() -> bool:
	return true


static func _mesh_from(quads: Quads) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = quads.vertices
	arrays[Mesh.ARRAY_NORMAL] = quads.normals
	arrays[Mesh.ARRAY_INDEX] = quads.indices
	var surface := ArrayMesh.new()
	surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return surface


static func _make_paint_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = false
	return material


static func _make_clear_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_color = CLEAR_COLOR
	return material

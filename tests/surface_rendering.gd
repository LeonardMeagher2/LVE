extends "res://tests/test.gd"

const SURFACE := preload("res://Globals/Rendering/VoxelSurface.gd")

var renderer: VoxelRenderer
var first_mesh: Mesh
var quads := 0
var _textured_slice: VoxelMeshBuilder
var _blocky_slice: VoxelMeshBuilder


func _ready() -> void:
	timeout = 30.0
	test("surface rendering merges faces, closes chunk seams, and reuses cached frame meshes", _run)
	test("a slice build keeps only the floor layer geometry", _slice_mesh, "slice_mesh")
	test("a slice build with no cells on the layer returns an empty mesh", _empty_slice_mesh, "empty_slice_mesh")


func _run() -> void:
	step("Given a solid red chunk and the surface renderer", func():
		State.document = VoxelDocument.new()
		for z in 16:
			for y in 16:
				for x in 16:
					State.paint(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
		renderer = load("res://ui/Viewport/VoxelRenderer.tscn").instantiate()
		main.add_child(renderer)
	)
	await _settle()
	step("Then the solid chunk has six outward faces", func():
		quads = _quad_count()
		expect(quads == 6, "the solid chunk renders six merged quads")
		first_mesh = _mesh_at(Vector3.ZERO)
		expect(first_mesh != null, "the solid chunk has a mesh")
		if first_mesh:
			var arrays := first_mesh.surface_get_arrays(0)
			var unit_normals := true
			for normal in arrays[Mesh.ARRAY_NORMAL]:
				unit_normals = unit_normals and normal.length() == 1.0
			expect(unit_normals, "the faces have unit normals")
			var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			var clockwise := true
			for i in range(0, indices.size(), 3):
				var a := vertices[indices[i]]
				var b := vertices[indices[i + 1]]
				var c := vertices[indices[i + 2]]
				clockwise = clockwise and (b - a).cross(c - a).dot(arrays[Mesh.ARRAY_NORMAL][indices[i]]) < 0
			expect(clockwise, "the exterior faces have clockwise winding")
	)
	step("When the user adds an adjacent solid chunk", func():
		var tx := State.begin_edit()
		for z in 16:
			for y in 16:
				for x in range(16, 32):
					State.paint(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
		State.finish_edit(tx)
		var affected: Array[Vector3i] = []
		State.cells_changed.emit(0, affected)
	)
	await _settle()
	step("Then the two chunks have no internal seam faces", func():
		expect(_quad_count() == 10, "the two chunks render ten exterior quads")
	)
	step("When the user undoes the added chunk", func():
		State.undo_redo.undo()
	)
	await _settle()
	step("Then the original mesh is reused", func():
		expect(_quad_count() == 6, "undo restores six exterior quads")
		expect(_mesh_at(Vector3.ZERO) == first_mesh, "undo reuses the cached original mesh")
	)
	step("When the user switches away and back while a mesh job is pending", func():
		State.add_frame()
		State.paint(Vector3i(-1, 0, 0), VoxelFrame.material(Color.BLUE))
		State.current_frame = 0
	)
	await _settle()
	step("Then the current frame has the original cached geometry", func():
		expect(_mesh_at(Vector3.ZERO) == first_mesh, "frame switching reuses the cached mesh")
		expect(_quad_count() == 6, "a stale job leaves the current frame unchanged")
	)
	step("When the user switches to the negative-coordinate blue voxel", func():
		State.current_frame = 1
	)
	await _settle()
	step("Then the voxel renders with its original color and location", func():
		var surface := _mesh_at(Vector3(-16, 0, 0))
		expect(surface != null, "the negative chunk has a visible mesh")
		if surface:
			var material: StandardMaterial3D = renderer._chunk_instances[Vector3i(-1, 0, 0)].material_override
			var image := material.albedo_texture.get_image()
			expect(image.get_pixel(1, 1) == Color.BLUE, "the voxel's atlas is blue")
			expect(surface.get_aabb().position == Vector3(14.5, -0.5, -0.5), "the voxel retains its chunk-local position")
	)


func _slice_mesh() -> void:
	step("Given two stacked cells in one chunk", func():
		var frame := VoxelFrame.new()
		frame.set_cells({
			Vector3i(0, 2, 0): VoxelFrame.material(Color.RED),
			Vector3i(0, 3, 0): VoxelFrame.material(Color.RED),
		})
		var full := _build_slice_mesh(frame, -1, 0)
		var sliced := _build_slice_mesh(frame, Vector3.Axis.AXIS_Y, 2)
		expect(_highest_vertex(full) == 3.5, "the full build keeps the upper cell")
		expect(_highest_vertex(sliced) == 2.5, "the slice build closes the layer like a lone cell")
	)
	step("Then every slice vertex lies on the layer", func():
		var frame := VoxelFrame.new()
		frame.set_cells({
			Vector3i(0, 2, 0): VoxelFrame.material(Color.RED),
			Vector3i(0, 5, 0): VoxelFrame.material(Color.RED),
		})
		var sliced := _build_slice_mesh(frame, Vector3.Axis.AXIS_Y, 2)
		var vertices: PackedVector3Array = sliced[Mesh.ARRAY_VERTEX]
		var on_layer := true
		for vertex: Vector3 in vertices:
			if vertex.y != 1.5 and vertex.y != 2.5:
				on_layer = false
		expect(on_layer, "every vertex of the slice build lies on layer 2")
	)
	step("Then a slab build keeps only its layer range", func():
		var frame := VoxelFrame.new()
		for y in [1, 2, 3, 4]:
			frame.set_cell(Vector3i(0, y, 0), VoxelFrame.material(Color.RED))
		var slab := _build_slice_mesh(frame, Vector3.Axis.AXIS_Y, 1, 3)
		var vertices: PackedVector3Array = slab[Mesh.ARRAY_VERTEX]
		var inside := true
		for vertex: Vector3 in vertices:
			if vertex.y < 0.5 or vertex.y > 3.5:
				inside = false
		expect(inside, "every vertex of the slab build lies between layers 1 and 3")
		expect(_highest_vertex(slab) == 3.5, "the slab build closes on its top layer")
	)


func _empty_slice_mesh() -> void:
	var frame := VoxelFrame.new()
	frame.set_cells({
		Vector3i(0, 0, 0): VoxelFrame.material(Color.RED),
		Vector3i(0, 1, 0): VoxelFrame.material(Color.RED),
	})
	step("Given a chunk with cells but none on layer five", func():
		expect(frame.count() == 2, "the chunk holds two cells on the other layers")
	)
	step("When the textured build slices layer five", func():
		_textured_slice = _slice_builder(frame, Vector3.Axis.AXIS_Y, 5, true)
	)
	step("Then the textured build returns an empty mesh and a zero atlas", func():
		var builder := _textured_slice
		expect(builder != null, "the textured build ran")
		if builder == null:
			return
		expect(builder.surface_arrays.size() == Mesh.ARRAY_MAX, "the textured build returns a full array set")
		expect(builder.atlas_size == Vector2i.ZERO, "the textured build bakes a zero-size atlas")
		if builder.surface_arrays.size() == Mesh.ARRAY_MAX:
			expect(builder.surface_arrays[Mesh.ARRAY_VERTEX].size() == 0, "the textured build emits no vertex")
			expect(builder.surface_arrays[Mesh.ARRAY_INDEX].size() == 0, "the textured build emits no triangle")
	)
	step("Then the textured surface reports no error for the empty layer", func():
		var snapshot := VoxelMeshBuilder._snapshot(frame, Vector3i.ZERO, false, false, Vector3.Axis.AXIS_Y, 5, 1)
		expect(snapshot.size() == 5, "the sliced snapshot returns its arrays")
		if snapshot.size() != 5:
			return
		var surface := SURFACE.new()
		surface.run_native(snapshot[0], snapshot[1], snapshot[2], snapshot[3], PackedInt32Array(), false)
		expect(surface.error == OK, "the textured surface reports no error when the layer holds no cell")
		if surface.error == OK:
			expect(surface.atlas.size == Vector2i.ZERO, "the textured surface bakes no atlas for the empty layer")
			expect(surface.arrays[Mesh.ARRAY_VERTEX].size() == 0, "the textured surface emits no vertex for the empty layer")
	)
	step("When the blocky build slices layer five", func():
		_blocky_slice = _slice_builder(frame, Vector3.Axis.AXIS_Y, 5, false)
	)
	step("Then the blocky build returns an empty mesh", func():
		var builder := _blocky_slice
		expect(builder != null, "the blocky build ran")
		if builder == null:
			return
		expect(builder.surface_arrays.size() == Mesh.ARRAY_MAX, "the blocky build returns a full array set")
		expect(builder.atlas_size == Vector2i.ZERO, "the blocky build bakes no atlas")
		if builder.surface_arrays.size() == Mesh.ARRAY_MAX:
			expect(builder.surface_arrays[Mesh.ARRAY_VERTEX].size() == 0, "the blocky build emits no vertex")
			expect(builder.surface_arrays[Mesh.ARRAY_INDEX].size() == 0, "the blocky build emits no triangle")
	)


func _slice_builder(frame: VoxelFrame, slice_axis: int, slice_index: int, texture: bool) -> VoxelMeshBuilder:
	var builder := VoxelMeshBuilder.new()
	builder.source_frame = frame
	builder.chunk_location = Vector3i.ZERO
	builder.slice_axis = slice_axis
	builder.slice_index = slice_index
	builder.texture_materials = texture
	builder.run()
	return builder


func _highest_vertex(arrays: Array) -> float:
	var highest := -INF
	for vertex: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
		highest = maxf(highest, vertex.y)
	return highest


func _build_slice_mesh(frame: VoxelFrame, slice_axis: int, slice_index: int, slice_count := 1) -> Array:
	var builder := VoxelMeshBuilder.new()
	builder.source_frame = frame
	builder.chunk_location = Vector3i.ZERO
	builder.slice_axis = slice_axis
	builder.slice_index = slice_index
	builder.slice_count = slice_count
	builder.run()
	return builder.surface_arrays


func _settle() -> void:
	while not renderer.is_settled():
		await get_tree().process_frame


func _mesh_at(position: Vector3) -> Mesh:
	for child in renderer.get_children():
		if child is MeshInstance3D and child.visible and child.position == position:
			return child.mesh
	return null


func _quad_count() -> int:
	var total := 0
	for child in renderer.get_children():
		if child is MeshInstance3D and child.visible:
			total += child.mesh.surface_get_array_index_len(0) / 6
	return total

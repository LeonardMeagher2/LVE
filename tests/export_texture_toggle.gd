extends "res://tests/test.gd"

const EXPORT := preload("res://plugins/Export/GLTFExport.gd")
const FIXTURE := preload("res://tests/helpers/marching_fixture.gd")
const OUTPUT := "user://untextured_export.glb"
var frame: VoxelFrame
var job: RefCounted
var export_error := OK


func _ready() -> void:
	timeout = 30.0
	test("the blocky export can keep vertex colors without an atlas", _untextured_blocky, "untextured_blocky")
	test("the low-poly export can keep vertex colors without an atlas", _untextured_marching, "untextured_marching")
	test("the untextured glTF keeps COLOR_0 and no texture", _untextured_gltf, "untextured_gltf")


func _untextured_blocky() -> void:
	step("Given a block with a red and a blue half", func():
		frame = VoxelFrame.new()
		for z in 2:
			for y in 2:
				for x in 4:
					frame.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED if x < 2 else Color.BLUE))
	)
	step("When the export builds the block without a texture", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.textured = false
		job.center_origin = false
		job.run()
	)
	step("Then the frame keeps vertex colors and no atlas", func():
		expect(job.error == OK, "the untextured blocky job completes")
		var arrays: Array = job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_COLOR] is PackedColorArray, "the frame carries vertex colors")
		expect(arrays[Mesh.ARRAY_TEX_UV] == null, "the frame carries no atlas UVs")
		expect(job.shared_atlas == null, "the job bakes no atlas")
		expect(job.shared_material != null and job.shared_material.vertex_color_use_as_albedo, "the material reads the vertex colors")
		_assert_compact(arrays, true, false)
		_assert_triangle_materials(arrays)
	)
	step("When the export builds the same block with a texture", func():
		var textured_job := EXPORT.ExportJob.new()
		textured_job.frames.append(frame)
		textured_job.center_origin = false
		textured_job.run()
		expect(textured_job.error == OK, "the textured blocky job completes")
		var arrays: Array = textured_job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array, "the textured frame carries atlas UVs")
		expect(arrays[Mesh.ARRAY_COLOR] == null, "the textured frame carries no vertex colors")
		expect(textured_job.shared_atlas != null, "the textured job bakes an atlas")
		_assert_compact(arrays, false, true)
	)


func _untextured_marching() -> void:
	step("Given a sphere with four materials", func():
		frame = FIXTURE.sphere_frame(3, 4)
	)
	step("When the export builds the sphere without a texture", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.mesh_style = 1
		job.smooth_normals = true
		job.textured = false
		job.center_origin = false
		job.run()
	)
	step("Then the frame keeps vertex colors and no atlas", func():
		expect(job.error == OK, "the untextured marching job completes")
		var arrays: Array = job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_COLOR] is PackedColorArray, "the marching frame carries vertex colors")
		expect(arrays[Mesh.ARRAY_TEX_UV] == null, "the marching frame carries no atlas UVs")
		expect(job.shared_atlas == null, "the marching job bakes no atlas")
		_assert_compact(arrays, true, false)
		_assert_triangle_materials(arrays)
	)


func _untextured_gltf() -> void:
	step("Given a two-color document", func():
		State.document = VoxelDocument.new()
		State.document.mesh_style = 0
		frame = State.get_current_voxel_frame()
		for z in 2:
			for y in 2:
				for x in 4:
					frame.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED if x < 2 else Color.BLUE))
		DirAccess.remove_absolute(OUTPUT)
	)
	step("When the user exports without a texture", func():
		DirAccess.remove_absolute(OUTPUT)
	)
	export_error = await plugin("ExportPlugin").export_gltf_settings(OUTPUT, {"textured": false, "center": false})
	step("Then the GLB keeps vertex colors and indexed surfaces", func():
		expect(export_error == OK, "the untextured GLB exports successfully")
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		expect(document.append_from_file(OUTPUT, state) == OK, "the untextured GLB imports successfully")
		if state.get_meshes().is_empty():
			expect(false, "the GLB contains a mesh")
			return
		var mesh: ImporterMesh = state.get_meshes()[0].mesh
		expect(mesh.get_surface_count() >= 1, "the frame has a surface")
		for surface in mesh.get_surface_count():
			var arrays := mesh.get_surface_arrays(surface)
			expect(arrays[Mesh.ARRAY_COLOR] is PackedColorArray, "the GLB keeps COLOR_0")
			expect(arrays[Mesh.ARRAY_TEX_UV] == null, "the GLB carries no atlas UVs")
			expect(arrays[Mesh.ARRAY_INDEX].size() > 0, "the GLB uses an index buffer")
			var material := mesh.get_surface_material(surface) as StandardMaterial3D
			expect(material != null and material.albedo_texture == null, "the GLB material has no albedo texture")
			expect(material != null and material.vertex_color_use_as_albedo, "the GLB material reads the vertex colors")
	)
	if FileAccess.file_exists(OUTPUT):
		DirAccess.remove_absolute(OUTPUT)


func _assert_triangle_materials(arrays: Array) -> void:
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var same_material := true
	for triangle in indices.size() / 3:
		var first := indices[triangle * 3]
		same_material = same_material and colors[indices[triangle * 3 + 1]] == colors[first] and colors[indices[triangle * 3 + 2]] == colors[first]
	expect(same_material, "every triangle stays inside one material")


func _assert_compact(arrays: Array, expect_colors: bool, expect_uvs: bool) -> void:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var colors := PackedColorArray()
	var has_colors: bool = arrays[Mesh.ARRAY_COLOR] is PackedColorArray
	if has_colors:
		colors = arrays[Mesh.ARRAY_COLOR]
	var uvs := PackedVector2Array()
	var has_uvs: bool = arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array
	if has_uvs:
		uvs = arrays[Mesh.ARRAY_TEX_UV]
	expect(has_colors == expect_colors, "the vertex color channel matches the export mode")
	expect(has_uvs == expect_uvs, "the UV channel matches the export mode")
	expect(indices.size() > 0, "the frame uses an index buffer")
	expect(colors.is_empty() or colors.size() == positions.size(), "each vertex has one color")
	expect(uvs.is_empty() or uvs.size() == positions.size(), "each vertex has one UV")
	var used := {}
	var keys := {}
	var duplicates := 0
	for index in indices:
		if index < 0 or index >= positions.size():
			expect(false, "every index stays inside the vertex array")
			return
		used[index] = true
	for vertex in positions.size():
		var key := [positions[vertex], normals[vertex], colors[vertex] if has_colors else Color.WHITE, uvs[vertex] if has_uvs else Vector2.ZERO]
		if keys.has(key):
			duplicates += 1
		keys[key] = true
	expect(used.size() == positions.size(), "every exported vertex is referenced")
	expect(duplicates == 0, "no vertex repeats its position, normal, color, and UV")

extends "res://tests/test.gd"

const EXPORT := preload("res://plugins/Export/GLTFExport.gd")
const FIXTURE := preload("res://tests/helpers/marching_fixture.gd")
const OUTPUT := "user://simple_texture_export.glb"
var frame: VoxelFrame
var job: RefCounted
var export_error := OK


func _ready() -> void:
	timeout = 30.0
	test("blocky uses one palette texel per material", _palette_blocky, "palette_blocky")
	test("low-poly uses the same one-texel palette", _palette_marching, "palette_marching")
	test("the simple texture glTF keeps one palette image", _palette_gltf, "palette_gltf")


func _palette_blocky() -> void:
	step("Given a block with a red and a blue half", func():
		frame = VoxelFrame.new()
		for z in 2:
			for y in 2:
				for x in 4:
					frame.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED if x < 2 else Color.BLUE))
	)
	step("When the export uses the simple texture", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.textured = false
		job.center_origin = false
		job.run()
	)
	step("Then the frame splits by material and samples a two-texel palette", func():
		expect(job.error == OK, "the simple blocky job completes")
		var arrays: Array = job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array, "the frame carries palette UVs")
		expect(arrays[Mesh.ARRAY_COLOR] == null, "the frame carries no vertex colors")
		expect(job.shared_atlas != null and job.shared_atlas.patches.size() == 2, "the palette holds one patch per material")
		expect(job.shared_material != null and job.shared_material.albedo_texture != null, "the material samples the palette")
		_assert_compact(arrays)
		_assert_triangle_patches(arrays, job.shared_atlas)
	)
	step("When the export uses the baked atlas", func():
		var baked_job := EXPORT.ExportJob.new()
		baked_job.frames.append(frame)
		baked_job.center_origin = false
		baked_job.run()
		expect(baked_job.error == OK, "the baked blocky job completes")
		var arrays: Array = baked_job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array, "the baked frame carries atlas UVs")
		expect(arrays[Mesh.ARRAY_COLOR] == null, "the baked frame carries no vertex colors")
		expect(baked_job.shared_atlas != null and baked_job.shared_atlas.patches.size() > 2, "the baked atlas holds chart patches")
		_assert_compact(arrays)
	)


func _palette_marching() -> void:
	step("Given a sphere with four materials", func():
		frame = FIXTURE.sphere_frame(3, 4)
	)
	step("When the export uses the simple texture", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.mesh_style = 1
		job.smooth_normals = true
		job.textured = false
		job.center_origin = false
		job.run()
	)
	step("Then the frame splits by material and samples the same palette setup", func():
		expect(job.error == OK, "the simple marching job completes")
		var arrays: Array = job.frame_surfaces[0]
		expect(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array, "the marching frame carries palette UVs")
		expect(arrays[Mesh.ARRAY_COLOR] == null, "the marching frame carries no vertex colors")
		print("MEASURE palette_marching: patches=%d" % (job.shared_atlas.patches.size() if job.shared_atlas != null else -1))
		expect(job.shared_atlas != null and job.shared_atlas.patches.size() == 4, "the palette holds one patch per material")
		expect(job.shared_material != null and job.shared_material.albedo_texture != null, "the material samples the palette")
		_assert_compact(arrays)
		_assert_triangle_patches(arrays, job.shared_atlas)
	)


func _palette_gltf() -> void:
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
	step("When the user exports with the simple texture", func():
		DirAccess.remove_absolute(OUTPUT)
	)
	export_error = await plugin("ExportPlugin").export_gltf_settings(OUTPUT, {"textured": false, "center": false})
	step("Then the GLB keeps one palette image and indexed surfaces", func():
		expect(export_error == OK, "the simple texture GLB exports successfully")
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		expect(document.append_from_file(OUTPUT, state) == OK, "the simple texture GLB imports successfully")
		if state.get_meshes().is_empty():
			expect(false, "the GLB contains a mesh")
			return
		var mesh: ImporterMesh = state.get_meshes()[0].mesh
		expect(mesh.get_surface_count() == 1, "the frame has one surface")
		var arrays := mesh.get_surface_arrays(0)
		expect(arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array, "the GLB keeps texture UVs")
		expect(arrays[Mesh.ARRAY_COLOR] == null, "the GLB carries no vertex colors")
		expect(arrays[Mesh.ARRAY_INDEX].size() > 0, "the GLB uses an index buffer")
		var material := mesh.get_surface_material(0) as StandardMaterial3D
		expect(material != null and material.albedo_texture != null, "the GLB material samples the palette")
	)
	if FileAccess.file_exists(OUTPUT):
		DirAccess.remove_absolute(OUTPUT)


func _assert_triangle_patches(arrays: Array, atlas: RefCounted) -> void:
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var same_patch := true
	for triangle in indices.size() / 3:
		var first := _patch_index(atlas, uvs[indices[triangle * 3]])
		same_patch = same_patch and first == _patch_index(atlas, uvs[indices[triangle * 3 + 1]]) and first == _patch_index(atlas, uvs[indices[triangle * 3 + 2]])
	expect(same_patch, "every triangle stays inside one material patch")


func _patch_index(atlas: RefCounted, uv: Vector2) -> int:
	var point := uv * Vector2(atlas.size)
	for index in atlas.patches.size():
		var patch: Dictionary = atlas.patches[index]
		var position: Vector2i = patch.position
		var size: Vector2i = patch.size
		if point.x >= position.x and point.y >= position.y and point.x < position.x + size.x and point.y < position.y + size.y:
			return index
	return -1


func _assert_compact(arrays: Array) -> void:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var uvs := PackedVector2Array()
	var has_uvs: bool = arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array
	if has_uvs:
		uvs = arrays[Mesh.ARRAY_TEX_UV]
	expect(has_uvs, "the frame carries texture UVs")
	expect(arrays[Mesh.ARRAY_COLOR] == null, "the frame carries no vertex colors")
	expect(indices.size() > 0, "the frame uses an index buffer")
	expect(uvs.size() == positions.size(), "each vertex has one UV")
	var used := {}
	var keys := {}
	var duplicates := 0
	for index in indices:
		if index < 0 or index >= positions.size():
			expect(false, "every index stays inside the vertex array")
			return
		used[index] = true
	for vertex in positions.size():
		var key := [positions[vertex], normals[vertex], uvs[vertex]]
		if keys.has(key):
			duplicates += 1
		keys[key] = true
	expect(used.size() == positions.size(), "every exported vertex is referenced")
	expect(duplicates == 0, "no vertex repeats its position, normal, and UV")

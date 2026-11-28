extends "res://tests/test.gd"


const EXPORT := preload("res://plugins/Export/GLTFExport.gd")
const FIXTURE := preload("res://tests/helpers/marching_fixture.gd")
const VIEW := preload("res://tests/helpers/marching_view.gd")
const MESH_SAMPLES := preload("res://tests/helpers/mesh_samples.gd")
const ROUND_TRIP := "user://low_poly_export.glb"
const EXPECTED_FLAT_GEOMETRY_VERTICES := 244
const EXPECTED_GEOMETRY_VERTICES := 78
const EXPECTED_UV_VERTICES := 240
const EXPECTED_TRIANGLES := 152

var frame: VoxelFrame
var job: RefCounted
var reference_triangles := 0
var export_error := OK
var imported_arrays: Array
var _chunk_geometry_vertex_count := 0
var _chunk_triangle_count := 0
var _chunk_dissolved_count := 0
var _smooth_geometry_vertex_count := 0
var _smooth_uv_vertex_count := 0
var _smooth_triangle_count := 0


func _ready() -> void:
	timeout = 60.0
	test("the low-poly style exports its marching mesh with atlas UVs", _run)
	test("the smooth export welds the frame and dissolves it once", _smooth_export, "export_smooth_weld")


func _run() -> void:
	step("Given a floor and wall in the low-poly style", func():
		frame = VoxelFrame.new()
		var red := VoxelFrame.material(Color.RED)
		var blue := VoxelFrame.material(Color.BLUE)
		for z in 3:
			for x in 3:
				frame.set_cell(Vector3i(x, 0, z), red)
		for z in 3:
			for y in range(1, 4):
				frame.set_cell(Vector3i(0, y, z), blue)
		frame.set_cell(Vector3i(16, 0, 0), VoxelFrame.material(Color.GREEN))
		reference_triangles = _marching_triangles(frame)
	)
	step("When the exporter builds the low-poly frame", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.mesh_style = 1
		job.center_origin = false
		job.run()
	)
	step("Then the mesh keeps the marching triangles and the shared atlas", func():
		expect(job.error == OK, "the low-poly job completes")
		expect(job.frame_surfaces.size() == 1, "the job builds one frame")
		var arrays: Array = job.frame_surfaces[0]
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		expect(not positions.is_empty(), "the export mesh has positions")
		expect(arrays[Mesh.ARRAY_INDEX].size() / 3 == reference_triangles, "the export keeps the marching triangle count")
		expect(uvs.size() == positions.size(), "each vertex carries an atlas UV")
		expect(job.shared_atlas != null and job.shared_atlas.albedo != null, "the frame has a baked atlas")
		var image: Image = job.shared_atlas.albedo
		var colors := {}
		for uv: Vector2 in uvs:
			var texel := image.get_pixelv(Vector2i(uv * Vector2(image.get_size())))
			colors[texel.to_html(false)] = true
		expect(colors.size() == 3, "the atlas holds the three frame materials")
		var bounds := _bounds(positions)
		expect(bounds.size.x > 16.0, "the export covers both chunks")
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		expect(tangents.size() == positions.size() * 4, "each vertex carries a tangent frame")
		var decoded: Array = MESH_SAMPLES.facet_mismatches(arrays, job.shared_atlas.normal, job.shared_atlas.size)
		expect(decoded[1] > 20, "the normal map covers the exported facets")
		expect(decoded[0] <= maxi(1, int(decoded[1]) / 20), "the normal map restores the flat facets outside crease texels")
	)
	await _round_trip()
	step("Then the GLB keeps the low-poly UVs", func():
		expect(export_error == OK, "the low-poly GLB exports successfully")
		if imported_arrays.is_empty():
			expect(false, "the imported GLB keeps its geometry")
			return
		expect(imported_arrays[Mesh.ARRAY_TEX_UV].size() == imported_arrays[Mesh.ARRAY_VERTEX].size(), "the imported GLB keeps one UV per vertex")
		expect(imported_arrays[Mesh.ARRAY_INDEX].size() / 3 == reference_triangles, "the imported GLB keeps the triangle count")
	)
	if FileAccess.file_exists(ROUND_TRIP):
		DirAccess.remove_absolute(ROUND_TRIP)


func _marching_triangles(source: VoxelFrame) -> int:
	var triangles := 0
	for location: Vector3i in source.chunks:
		var builder := VoxelMarchingMeshBuilder.new()
		builder.source_frame = source
		builder.chunk_location = location
		builder.skip_atlas = true
		builder.ignore_materials = true
		builder.run()
		triangles += builder.surface_arrays[Mesh.ARRAY_INDEX].size() / 3
	return triangles


func _smooth_export() -> void:
	step("Given a smooth sphere of four materials across eight chunks", func():
		var material_frame := FIXTURE.sphere_frame(4, 4)
		_chunk_geometry_vertex_count = _chunk_geometry_vertices(material_frame)
		_chunk_triangle_count = _chunk_triangles(material_frame)
		_chunk_dissolved_count = _chunk_triangles(material_frame, true)
		frame = material_frame
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.mesh_style = 1
		job.smooth_normals = true
		job.center_origin = false
		job.run()
		expect(_chunk_triangle_count > 0, "the smooth fixture builds a surface")
	)
	step("Then the frame welds across the chunk boundaries", func():
		expect(job.error == OK, "the smooth job completes")
		var arrays: Array = job.frame_surfaces[0]
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
		_smooth_uv_vertex_count = MESH_SAMPLES.uv_vertex_count(arrays)
		_smooth_geometry_vertex_count = MESH_SAMPLES.geometry_vertex_count(arrays)
		_smooth_triangle_count = arrays[Mesh.ARRAY_INDEX].size() / 3
		print("MEASURE export_smooth_weld: chunk_geometry_vertices=%d chunk_triangles=%d chunk_dissolved=%d export_geometry_vertices=%d export_uv_vertices=%d export_triangles=%d" % [
			_chunk_geometry_vertex_count, _chunk_triangle_count, _chunk_dissolved_count, _smooth_geometry_vertex_count, _smooth_uv_vertex_count, _smooth_triangle_count,
		])
		expect(_smooth_geometry_vertex_count < _chunk_geometry_vertex_count, "the weld removes the chunk boundary duplicates")
		expect(not uvs.is_empty() and uvs.size() == positions.size(), "each UV vertex keeps its atlas UV")
		expect(job.shared_material != null and job.shared_material.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR, "the smooth export filters its atlas linearly")

	)
	step("Then one global dissolve removes triangles without a seam", func():
		expect(_smooth_triangle_count < _chunk_triangle_count, "the global dissolve removes triangles")
		expect(_smooth_geometry_vertex_count == EXPECTED_GEOMETRY_VERTICES, "the export keeps its geometry vertex count")
		expect(_smooth_uv_vertex_count == EXPECTED_UV_VERTICES, "the export adds one UV vertex per chart corner")
		expect(_smooth_triangle_count == EXPECTED_TRIANGLES, "the export keeps its dissolved triangle count")
		var arrays: Array = job.frame_surfaces[0]
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var view = VIEW.new(self)
		view.positions = positions
		view.indices = indices
		expect(view.closed(), "the dissolved export has no boundary")
		expect(view.duplicates() == 0, "no triangle is emitted twice")
		expect(_manifold(positions, indices), "every export edge joins two triangles")

		var unit := true
		for normal: Vector3 in normals:
			if absf(normal.length() - 1.0) > 0.001:
				unit = false
		expect(unit, "each export normal has unit length")
	)
	step("Then the material pattern does not add geometry", func():
		var plain_job = EXPORT.ExportJob.new()
		plain_job.frames.append(FIXTURE.sphere_frame(4, 1))
		plain_job.mesh_style = 1
		plain_job.smooth_normals = true
		plain_job.center_origin = false
		plain_job.run()
		var plain: Array = plain_job.frame_surfaces[0]
		expect(MESH_SAMPLES.uv_vertex_count(plain) == _smooth_uv_vertex_count, "the material pattern keeps the same UV vertex count")
		expect(plain[Mesh.ARRAY_INDEX].size() == _smooth_triangle_count * 3, "the material pattern keeps the same triangle count")
		expect(_triangle_positions(plain) == _triangle_positions(job.frame_surfaces[0]), "the material pattern keeps the same position triangles")
	)
	step("Then the flat export keeps one facet normal per triangle", func():
		var flat_job = EXPORT.ExportJob.new()
		flat_job.frames.append(frame)
		flat_job.mesh_style = 1
		flat_job.center_origin = false
		flat_job.run()
		expect(flat_job.error == OK, "the flat job completes")
		var arrays: Array = flat_job.frame_surfaces[0]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var shared := 0
		for triangle in indices.size() / 3:
			var first := normals[indices[triangle * 3]]
			if first.is_equal_approx(normals[indices[triangle * 3 + 1]]) and first.is_equal_approx(normals[indices[triangle * 3 + 2]]):
				shared += 1
		expect(shared == indices.size() / 3, "every flat triangle keeps one facet normal")
		expect(tangents.size() == arrays[Mesh.ARRAY_VERTEX].size() * 4, "the flat export keeps its tangent frames")
		expect(flat_job.shared_atlas.normal != null, "the flat export keeps its normal map")
		print("MEASURE export_flat: geometry_vertices=%d uv_vertices=%d triangles=%d" % [MESH_SAMPLES.geometry_vertex_count(arrays), arrays[Mesh.ARRAY_VERTEX].size(), indices.size() / 3])
		expect(MESH_SAMPLES.geometry_vertex_count(arrays) == EXPECTED_FLAT_GEOMETRY_VERTICES, "the flat export keeps its geometry vertex count")
		expect(MESH_SAMPLES.uv_vertex_count(arrays) == 502, "the flat export keeps the undissolved UV vertex count")
	)


func _chunk_geometry_vertices(source: VoxelFrame) -> int:
	var vertices := 0
	for location: Vector3i in source.chunks:
		var builder := VoxelMarchingMeshBuilder.new()
		builder.source_frame = source
		builder.chunk_location = location
		builder.smooth_normals = true
		builder.skip_atlas = true
		builder.dissolve_limited = false
		builder.ignore_materials = true
		builder.run()
		vertices += builder.surface_arrays[Mesh.ARRAY_VERTEX].size()
	return vertices


func _chunk_triangles(source: VoxelFrame, dissolve := false) -> int:
	var triangles := 0
	for location: Vector3i in source.chunks:
		var builder := VoxelMarchingMeshBuilder.new()
		builder.source_frame = source
		builder.chunk_location = location
		builder.smooth_normals = true
		builder.skip_atlas = true
		builder.dissolve_limited = dissolve
		builder.ignore_materials = true
		builder.run()
		triangles += builder.surface_arrays[Mesh.ARRAY_INDEX].size() / 3
	return triangles


func _triangle_positions(arrays: Array) -> Array[String]:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var triangles: Array[String] = []
	for offset in range(0, indices.size(), 3):
		var corners: Array[String] = []
		for corner in 3:
			corners.append(str(positions[indices[offset + corner]]))
		corners.sort()
		triangles.append(str(corners))
	triangles.sort()
	return triangles


func _manifold(positions: PackedVector3Array, indices: PackedInt32Array) -> bool:
	var canonical := PackedInt32Array()
	canonical.resize(positions.size())
	var lookup := {}
	for index in positions.size():
		var key := Vector3i(roundi(positions[index].x * 1024.0), roundi(positions[index].y * 1024.0), roundi(positions[index].z * 1024.0))
		if not lookup.has(key):
			lookup[key] = lookup.size()
		canonical[index] = lookup[key]
	var edges := {}
	for triangle in indices.size() / 3:
		for corner in 3:
			var first := canonical[indices[triangle * 3 + corner]]
			var second := canonical[indices[triangle * 3 + (corner + 1) % 3]]
			if first == second:
				return false
			var key := Vector2i(mini(first, second), maxi(first, second))
			edges[key] = edges.get(key, 0) + 1
	for key: Vector2i in edges:
		if edges[key] != 2:
			return false
	return true


func _bounds(positions: PackedVector3Array) -> AABB:
	var box := AABB(positions[0], Vector3.ZERO)
	for position: Vector3 in positions:
		box = box.expand(position)
	return box


func _round_trip() -> void:
	State.document = VoxelDocument.new()
	State.document.frames[0] = frame.copy_frame()
	State.document.mesh_style = 1
	export_error = await plugin("ExportPlugin")._gltf.export_gltf(ROUND_TRIP, false)
	if export_error != OK:
		return
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	if document.append_from_file(ROUND_TRIP, state) == OK and not state.get_meshes().is_empty():
		imported_arrays = state.get_meshes()[0].mesh.get_surface_arrays(0)




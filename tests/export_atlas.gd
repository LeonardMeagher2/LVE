extends "res://tests/test.gd"

const EXPORT := preload("res://plugins/Export/GLTFExport.gd")
const ATLAS := preload("res://Globals/Rendering/VoxelAtlas.gd")
const CHART := preload("res://Globals/Rendering/VoxelChartUVBake.gd")
const SURFACE := preload("res://Globals/Rendering/VoxelSurface.gd")
const MESH_SAMPLES := preload("res://tests/helpers/mesh_samples.gd")
const ATLAS_TEST_PADDING := 3
var frame: VoxelFrame
var job: RefCounted
var flat_index_count := 0
var mask_large_id := -1
var mask_small_id := -1


func _ready() -> void:
	test("export atlases remove material splits and preserve every face sample", _run)
	test("large charts keep every face corner and normal", _large_chart_faces)
	test("long thin chart triangles keep every face sample", _long_bar)
	test("static blocky voxels keep their atlas UVs across animation frames", _stable_blocky_uvs, "stable_blocky_uvs", {"timeout": 30.0})
	test("static and dynamic surfaces keep one normal at the seam", _split_normals, "split_normals", {"timeout": 30.0})
	test("a thin triangle bleeds its own material into the atlas margin", _triangle_bleed, "triangle_bleed")
	test("a chart edge keeps its own material in the gutter", _cover_edge_material, "cover_edge_material")
	test("mirrored charts keep mirrored texels", _mirror_charts, "mirror_charts")
	test("the atlas pads every patch for interpolation", _atlas_padding, "atlas_padding")
	test("masked atlas patches nest inside each other's empty corners", _atlas_mask_packing, "atlas_mask_packing")


func _run() -> void:
	step("Given a box with different material values in every voxel", func():
		frame = VoxelFrame.new()
		for z in 2:
			for y in 3:
				for x in 4:
					frame.set_cell(Vector3i(x - 2, y + 15, z), VoxelFrame.material(Color(0.2 + x * 0.2, y * 0.3, z * 0.5), Color(x, y * 0.5, z * 0.25), x / 3.0, y / 2.0))
	)
	step("When the flat export mesh and textures are built", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
		job.run()
	)
	step("Then the box planes split at material borders", func():
		expect(job.error == OK, "the atlas bake completes")
		var arrays: Array = job.frame_surfaces[0]
		flat_index_count = arrays[Mesh.ARRAY_INDEX].size()
		expect(flat_index_count == 312, "sixty material faces produce one hundred four triangles")
		print("MEASURE export_atlas: flat_uv_vertices=%d flat_geometry_vertices=%d flat_triangles=%d" % [arrays[Mesh.ARRAY_VERTEX].size(), MESH_SAMPLES.geometry_vertex_count(arrays), flat_index_count / 3])
		expect(arrays[Mesh.ARRAY_VERTEX].size() == 94, "the chart split keeps one UV vertex per material face corner (%d)" % arrays[Mesh.ARRAY_VERTEX].size())
		expect(MESH_SAMPLES.geometry_vertex_count(arrays) == 54, "the box keeps one geometry position per material face corner")
		var uv_grid_aligned := true
		for uv: Vector2 in arrays[Mesh.ARRAY_TEX_UV]:
			var point := uv * Vector2(job.shared_atlas.size)
			uv_grid_aligned = uv_grid_aligned and absf(point.x - roundf(point.x)) < 0.001 and absf(point.y - roundf(point.y)) < 0.001
		expect(uv_grid_aligned, "the chart corners stay on the atlas texel grid")
		expect(_positive_uv_areas(arrays, job.shared_atlas.size), "every box face keeps its UV orientation")
		expect(arrays[Mesh.ARRAY_TEX_UV].size() == arrays[Mesh.ARRAY_VERTEX].size(), "the exported mesh carries one UV per vertex")
		expect(arrays[Mesh.ARRAY_TEX_UV2] == null, "the exported mesh carries no second UV channel")
		_expect_samples(true)
	)
	step("When the same frame uses smooth normals", func():
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
		job.smooth_normals = true
		job.run()
	)
	step("Then smooth normals retain their geometry and all material samples", func():
		expect(job.frame_surfaces[0][Mesh.ARRAY_INDEX].size() == flat_index_count, "smooth shading retains the flat topology count")
		expect(job.frame_surfaces[0][Mesh.ARRAY_VERTEX].size() < flat_index_count, "the smooth triangles share welded vertices")
		print("MEASURE export_atlas: smooth_uv_vertices=%d" % job.frame_surfaces[0][Mesh.ARRAY_VERTEX].size())
		var unit_normals := true
		for normal: Vector3 in job.frame_surfaces[0][Mesh.ARRAY_NORMAL]:
			unit_normals = unit_normals and absf(normal.length() - 1.0) < 0.001
		expect(unit_normals, "all smooth normals have unit length")
		_expect_samples()
	)
	step("Then repeated uniform patches share one padded texel", func():
		var atlas := ATLAS.new()
		var material := VoxelFrame.material(Color(0.25, 0.5, 0.75, 0.5))
		var repeated := PackedFloat32Array()
		for index in 12:
			repeated.append_array(material)
		var first := atlas.add_patch(repeated, Vector2i(4, 3))
		var second := atlas.add_patch(material, Vector2i.ONE)
		expect(first == second and atlas.patches.size() == 1, "equal patterns deduplicate after uniform compression")
		expect(atlas.bake(func(_progress): return true) == OK, "the compact atlas bakes")
		expect(atlas.size == Vector2i(3, 3), "one texel and its gutter occupy nine pixels")
		expect(atlas.has_transparency, "the atlas detects partial alpha")
		expect(atlas.albedo.get_pixel(0, 0) == atlas.albedo.get_pixel(1, 1), "the gutter repeats the edge sample")
	)
	step("Then mixed patch sizes pack without large gaps", func():
		var atlas := ATLAS.new()
		var sizes := [Vector2i(10, 10), Vector2i(20, 5), Vector2i(5, 20), Vector2i(8, 8), Vector2i(30, 2), Vector2i(2, 30)]
		for size: Vector2i in sizes:
			var materials := PackedFloat32Array()
			for texel in size.x * size.y:
				materials.append_array(VoxelFrame.material(Color(texel / 255.0, size.x / 64.0, size.y / 64.0)))
			atlas.add_patch(materials, size)
		expect(atlas.bake(func(_progress): return true) == OK, "the mixed atlas bakes")
		var used := 0
		for patch in atlas.patches:
			used += (patch.size.x + 2) * (patch.size.y + 2)
		expect(atlas.size.x * atlas.size.y <= used * 2, "the packed atlas stays within twice the padded area (%s for %d)" % [atlas.size, used])
	)
	step("Then atlas limits and cancellation return explicit errors", func():
		var atlas := ATLAS.new()
		var materials := PackedFloat32Array()
		for index in ATLAS.MAX_SIZE:
			materials.append_array(VoxelFrame.material(Color.RED if index % 2 else Color.BLUE))
		atlas.add_patch(materials, Vector2i(ATLAS.MAX_SIZE, 1))
		expect(atlas.bake(func(_progress): return true) == ERR_OUT_OF_MEMORY, "an oversized atlas fails before image allocation")
		atlas = ATLAS.new()
		atlas.add_patch(VoxelFrame.material(Color.RED), Vector2i.ONE)
		expect(atlas.bake(func(_progress): return false) == ERR_UNAVAILABLE, "cancellation stops the bake")
		atlas = ATLAS.new()
		var repeated := PackedFloat32Array()
		for index in 4097:
			repeated.append_array(VoxelFrame.material(Color.RED))
		expect(atlas.add_patch(repeated, Vector2i(4097, 1), func(_progress): return false) == -1, "cancellation stops uniform patch compression")
		expect(atlas.add_patch(materials, Vector2i(ATLAS.MAX_SIZE, 1), func(_progress): return false) == -1, "cancellation stops the emission scan")
	)
	job = null


func _expect_samples(check_normals := false) -> void:
	var arrays: Array = job.frame_surfaces[0]
	var atlas: RefCounted = job.shared_atlas
	var samples_match := true
	var normals_match := true
	var samples := 0
	var centers_aligned := true
	for cell: Vector3i in frame.positions():
		for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.DOWN, Vector3i.UP, Vector3i.FORWARD, Vector3i.BACK]:
			if frame.has(cell + direction):
				continue
			var point := Vector3(cell) + Vector3(direction) * 0.5
			var uv: Variant = MESH_SAMPLES.uv_at(arrays, point, Vector3(direction))
			if uv == null:
				samples_match = false
				continue
			var grid_point: Vector2 = uv * Vector2(atlas.size)
			centers_aligned = centers_aligned and absf(grid_point.x - floorf(grid_point.x) - 0.5) < 0.01 and absf(grid_point.y - floorf(grid_point.y) - 0.5) < 0.01
			var texel := Vector2i(uv * Vector2(atlas.size))
			var color: Color = atlas.albedo.get_pixelv(texel)
			var finish: Color = atlas.orm.get_pixelv(texel)
			var emission: Color = atlas.emission.get_pixelv(texel).srgb_to_linear() * atlas.emission_energy
			var source := frame.get_color(cell)
			samples_match = samples_match and _near_color(color, source, 0.005)
			samples_match = samples_match and absf(finish.g - frame.get_roughness(cell)) < 0.005
			samples_match = samples_match and absf(finish.b - frame.get_metallic(cell)) < 0.005
			samples_match = samples_match and _near_color(emission, frame.get_emission(cell), 0.03, false)
			if check_normals:
				var sample: Variant = MESH_SAMPLES.sample_at(arrays, point, Vector3(direction))
				normals_match = normals_match and sample != null and (sample.normal as Vector3).dot(Vector3(direction)) > 0.98
			samples += 1
	expect(samples == 52, "every exposed voxel face is sampled on all six sides")
	expect(centers_aligned, "every face sample lands on an atlas texel center")
	expect(samples_match, "the UVs preserve albedo, roughness, metallic, and HDR emission at every sample")
	if check_normals:
		expect(normals_match, "the vertex normals keep every flat face normal")


func _large_chart_faces() -> void:
	var large := VoxelFrame.new()
	for z in 16:
		for y in 16:
			for x in 16:
				large.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
	step("Given a sixteen-voxel cube with one chart net", func():
		frame = large
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
		job.run()
	)
	step("Then every face center reconstructs its outward normal", func():
		expect(job.error == OK, "the large cube exports")
		var arrays: Array = job.frame_surfaces[0]
		print("MEASURE export_atlas: large_uv_vertices=%d" % arrays[Mesh.ARRAY_VERTEX].size())
		expect(arrays[Mesh.ARRAY_VERTEX].size() == 24, "the large cube keeps one UV vertex per face corner")
		expect(MESH_SAMPLES.geometry_vertex_count(arrays) == 8, "the large cube keeps eight geometry positions")
		var matches := 0
		for axis in 3:
			for side in 2:
				var direction := Vector3.ZERO
				direction[axis] = 1.0 if side == 1 else -1.0
				var point := Vector3.ONE * 7.5
				point[axis] = -0.5 if side == 0 else 15.5
				var sample: Variant = MESH_SAMPLES.sample_at(arrays, point, direction)
				matches += 1 if sample != null and (sample.normal as Vector3).dot(direction) > 0.95 else 0
		expect(matches == 6, "all six face centers keep the flat normal (%d/6)" % matches)
	)


func _long_bar() -> void:
	var bar := VoxelFrame.new()
	for y in 32:
		bar.set_cell(Vector3i(0, y, 0), VoxelFrame.material(Color(0.1 + y * 0.02, 0.2, 0.3), Color(y * 0.1, 0.0, 0.0), y / 32.0, 1.0 - y / 32.0))
	step("Given a one-voxel bar with thirty-two different materials", func():
		frame = bar
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
		job.run()
	)
	step("Then every long face keeps its own material", func():
		expect(job.error == OK, "the bar exports")
		var arrays: Array = job.frame_surfaces[0]
		var atlas: RefCounted = job.shared_atlas
		var samples := 0
		var matches := true
		for cell: Vector3i in frame.positions():
			for direction: Vector3i in [Vector3i.LEFT, Vector3i.RIGHT, Vector3i.DOWN, Vector3i.UP, Vector3i.FORWARD, Vector3i.BACK]:
				if frame.has(cell + direction):
					continue
				var uv: Variant = MESH_SAMPLES.uv_at(arrays, Vector3(cell) + Vector3(direction) * 0.5, Vector3(direction))
				if uv == null:
					matches = false
					continue
				var texel := Vector2i(uv * Vector2(atlas.size))
				var color: Color = atlas.albedo.get_pixelv(texel)
				var finish: Color = atlas.orm.get_pixelv(texel)
				var emission: Color = atlas.emission.get_pixelv(texel).srgb_to_linear() * atlas.emission_energy
				matches = matches and _near_color(color, frame.get_color(cell), 0.005)
				matches = matches and absf(finish.g - frame.get_roughness(cell)) < 0.005
				matches = matches and absf(finish.b - frame.get_metallic(cell)) < 0.005
				matches = matches and _near_color(emission, frame.get_emission(cell), 0.03, false)
				samples += 1
		expect(samples == 130, "every bar face is sampled")
		expect(matches, "every long thin face keeps its albedo, finish, and emission")
		print("MEASURE export_atlas: bar_atlas=%s bar_uv_vertices=%d" % [atlas.size, arrays[Mesh.ARRAY_VERTEX].size()])
	)


func _stable_blocky_uvs() -> void:
	var frame_a := VoxelFrame.new()
	var frame_b := VoxelFrame.new()
	step("Given a static blocky slab and a voxel that moves along its front plane", func():
		for x in 6:
			for y in 2:
				frame_a.set_cell(Vector3i(x, y, 0), VoxelFrame.material(Color.RED))
				frame_b.set_cell(Vector3i(x, y, 0), VoxelFrame.material(Color.RED))
		frame_a.set_cell(Vector3i(6, 0, 0), VoxelFrame.material(Color.BLUE))
		frame_b.set_cell(Vector3i(6, 1, 0), VoxelFrame.material(Color.BLUE))
		job = EXPORT.ExportJob.new()
		job.frames.append(frame_a)
		job.frames.append(frame_b)
		job.smooth_normals = false
		job.center_origin = false
	)
	step("When the two blocky frames export into one atlas", func():
		job.run()
	)
	step("Then the static blocky faces keep the same UVs and texels", func():
		expect(job.error == OK, "the two-frame blocky export completes")
		expect(job.frame_surfaces.size() == 2, "the blocky job builds two frames")
		expect(job.blocky_chart_builds == 1, "the static blocky chart builds once")
		expect(job.blocky_chart_reuses == 1, "the second frame reuses the static blocky chart")
		var front_a: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[0], Vector3(1.5, 0.0, -0.5), Vector3(0, 0, -1))
		var front_b: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[1], Vector3(1.5, 0.0, -0.5), Vector3(0, 0, -1))
		expect(front_a != null and front_b != null, "both blocky frames sample the static front face")
		if front_a != null and front_b != null:
			expect(front_a == front_b, "the static blocky front face keeps its UV")
			_expect_texel_color(front_a, Color.RED, "the static blocky front face samples red in both frames")
		var back_a: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[0], Vector3(1.5, 0.0, 0.5), Vector3(0, 0, 1))
		var back_b: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[1], Vector3(1.5, 0.0, 0.5), Vector3(0, 0, 1))
		expect(back_a != null and back_b != null, "both blocky frames sample the static back face")
		if back_a != null and back_b != null:
			expect(back_a == back_b, "the static blocky back face keeps its UV")
			_expect_texel_color(back_a, Color.RED, "the static blocky back face samples red in both frames")
		print("MEASURE stable_blocky_uvs: atlas=%s patches=%d" % [job.shared_atlas.size, job.shared_atlas.patches.size()])
	)
	job = null


func _split_normals() -> void:
	step("Given a slab and a voxel on its edge", func():
		var frame_a := VoxelFrame.new()
		var frame_b := VoxelFrame.new()
		for x in 4:
			for y in 4:
				frame_a.set_cell(Vector3i(x, y, 0), VoxelFrame.material(Color.RED))
				frame_b.set_cell(Vector3i(x, y, 0), VoxelFrame.material(Color.RED))
		frame_a.set_cell(Vector3i(4, 1, 0), VoxelFrame.material(Color.RED))
		job = EXPORT.ExportJob.new()
		job.frames.append(frame_a)
		job.frames.append(frame_b)
		job.smooth_normals = true
		job.center_origin = false
	)
	step("When the two frames export", func():
		job.run()
	)
	step("Then every shared position keeps one normal", func():
		expect(job.error == OK, "the export completes")
		var differing := 0
		for frame_index in job.frame_surfaces.size():
			var arrays: Array = job.frame_surfaces[frame_index]
			var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
			var seen := {}
			for vertex in positions.size():
				var key := Vector3i(roundi(positions[vertex].x * 1024.0), roundi(positions[vertex].y * 1024.0), roundi(positions[vertex].z * 1024.0))
				if seen.has(key):
					var previous: Vector3 = seen[key]
					if previous.distance_to(normals[vertex]) > 0.001:
						differing += 1
				else:
					seen[key] = normals[vertex]
		expect(differing == 0, "the split keeps one normal for each position (%d differ)" % differing)
	)
	job = null


func _triangle_bleed() -> void:
	var red := VoxelFrame.material(Color.RED)
	var blue := VoxelFrame.material(Color.BLUE)
	var table := PackedFloat32Array()
	table.append_array(red)
	table.append_array(blue)
	var positions := PackedVector3Array([
		Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(0, 4, 0),
		Vector3(0, 0, 0), Vector3(4, 0, 0), Vector3(0, -0.05, 0),
	])
	var normals := PackedVector3Array()
	for index in 6:
		normals.append(Vector3(0, 0, -1))
	var indices := PackedInt32Array([0, 1, 2, 3, 5, 4])
	var corners := PackedInt32Array([0, 0, 0, 1, 1, 1])
	var atlas := ATLAS.new()
	var arrays := CHART.build(positions, normals, indices, corners, table, null, atlas, func(_progress): return true, 1.0, false)
	step("Given a chart with a wide triangle and a thin triangle of another material", func():
		expect(atlas.bake(func(_progress): return true) == OK, "the bleed atlas bakes")
		expect(SURFACE.finish_shared_uvs(arrays, atlas, func(_progress): return true), "the bleed UVs finish")
	)
	step("Then the thin triangle bleeds its own color into the margin", func():
		var uv: Variant = MESH_SAMPLES.uv_at(arrays, Vector3(4.0 / 3.0, -0.02, 0.0), Vector3(0, 0, -1))
		expect(uv != null, "the thin triangle samples its UV")
		if uv != null:
			var texel := Vector2i(uv * Vector2(atlas.size))
			var color: Color = atlas.albedo.get_pixelv(texel)
			expect(_near_color(color, Color.BLUE, 0.02), "the thin triangle keeps its own material")
	)


func _cover_edge_material() -> void:
	var frame := VoxelFrame.new()
	frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	frame.set_cell(Vector3i.RIGHT, VoxelFrame.material(Color.BLUE))
	var positions := PackedVector3Array([
		Vector3(0.5, 0.5, -0.5), Vector3(0.5, 0.5, 0.5), Vector3(0.3, 0.5, 0.5),
	])
	var normals := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	var indices := PackedInt32Array([0, 1, 2])
	var atlas := ATLAS.new()
	var arrays := CHART.build(positions, normals, indices, PackedInt32Array(), PackedFloat32Array(), frame, atlas, func(_progress): return true, 1.0, false)
	step("Given a thin chart on a cell edge next to another material", func():
		expect(not arrays.is_empty(), "the chart builds")
		expect(atlas.bake(func(_progress): return true) == OK, "the atlas bakes")
		expect(SURFACE.finish_shared_uvs(arrays, atlas, func(_progress): return true), "the UVs finish")
	)
	step("Then the cover texel at the chart edge keeps the chart material", func():
		var uv: Variant = MESH_SAMPLES.uv_at(arrays, Vector3(0.4, 0.5, 0.2), Vector3.UP)
		expect(uv != null, "the thin chart samples its UV")
		if uv != null:
			var texel := Vector2i(uv * Vector2(atlas.size))
			var colour: Color = atlas.albedo.get_pixelv(texel)
			expect(_near_color(colour, Color.RED, 0.02), "the edge texel keeps the red cell material")
	)


func _mirror_charts() -> void:
	var mirror_frame := VoxelFrame.new()
	for y in 2:
		for x in range(-2, 2):
			mirror_frame.set_cell(Vector3i(x, y, 0), VoxelFrame.material(Color.RED if x == 0 else Color.BLUE))
	var positions := PackedVector3Array([
		Vector3(0.1, 0.0, 0.5), Vector3(0.1, 1.0, 0.5), Vector3(1.5, 0.0, 0.5),
		Vector3(1.5, 0.0, 0.5), Vector3(0.1, 1.0, 0.5), Vector3(1.5, 1.0, 0.5),
		Vector3(-0.1, 0.0, 0.5), Vector3(-1.5, 0.0, 0.5), Vector3(-0.1, 1.0, 0.5),
		Vector3(-1.5, 0.0, 0.5), Vector3(-1.5, 1.0, 0.5), Vector3(-0.1, 1.0, 0.5),
	])
	var normals := PackedVector3Array()
	for index in positions.size():
		normals.append(Vector3.BACK)
	var indices := PackedInt32Array([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
	var atlas := ATLAS.new()
	var arrays := CHART.build(positions, normals, indices, PackedInt32Array(), PackedFloat32Array(), mirror_frame, atlas, func(_progress): return true, 4.0, false)
	step("Given two mirrored charts over a material boundary", func():
		expect(not arrays.is_empty(), "both mirrored charts build")
		expect(atlas.bake(func(_progress): return true) == OK, "the mirrored atlas bakes")
		expect(SURFACE.finish_shared_uvs(arrays, atlas, func(_progress): return true), "the mirrored UVs finish")
	)
	step("Then both charts sample the same material at mirrored points", func():
		var positive_uv: Variant = MESH_SAMPLES.uv_at(arrays, Vector3(0.525, 0.5, 0.5), Vector3.BACK)
		var negative_uv: Variant = MESH_SAMPLES.uv_at(arrays, Vector3(-0.525, 0.5, 0.5), Vector3.BACK)
		expect(positive_uv != null and negative_uv != null, "both mirrored points sample their charts")
		if positive_uv != null and negative_uv != null:
			var positive_texel := Vector2i((positive_uv as Vector2) * Vector2(atlas.size))
			var negative_texel := Vector2i((negative_uv as Vector2) * Vector2(atlas.size))
			var positive_colour: Color = atlas.albedo.get_pixelv(positive_texel)
			var negative_colour: Color = atlas.albedo.get_pixelv(negative_texel)
			print("MEASURE mirror_charts: atlas=%s positive=%s/%s negative=%s/%s" % [atlas.size, positive_texel, positive_colour, negative_texel, negative_colour])
			expect(_near_color(positive_colour, Color.BLUE, 0.02), "the positive chart keeps the far cell material")
			expect(_near_color(negative_colour, Color.BLUE, 0.02), "the negative chart keeps the far cell material")
	)


func _atlas_padding() -> void:
	var atlas := ATLAS.new()
	atlas.padding = ATLAS_TEST_PADDING
	var red := VoxelFrame.material(Color.RED)
	var blue := VoxelFrame.material(Color.BLUE)
	step("Given two one-texel patches with interpolation padding", func():
		atlas.add_patch(red, Vector2i.ONE)
		atlas.add_patch(blue, Vector2i.ONE)
		expect(atlas.bake(func(_progress): return true) == OK, "the padded atlas bakes")
	)
	step("Then each patch pads with its own color", func():
		var border := ATLAS_TEST_PADDING
		var first: Dictionary = atlas.patches[0]
		var second: Dictionary = atlas.patches[1]
		var gap_x := maxi(second.position.x - (first.position.x + first.size.x), first.position.x - (second.position.x + second.size.x))
		var gap_y := maxi(second.position.y - (first.position.y + first.size.y), first.position.y - (second.position.y + second.size.y))
		expect(maxi(gap_x, gap_y) >= border * 2, "the patches keep their interpolation pads apart")
		expect(first.position == Vector2i.ONE * border, "the first patch keeps the padding before it")
		var first_color := _flipped_pixel(atlas, first.position - Vector2i.ONE)
		var second_color := _flipped_pixel(atlas, second.position - Vector2i.ONE)
		expect(_near_color(first_color, Color.RED, 0.01), "the first patch repeats its edge color")
		expect(_near_color(second_color, Color.BLUE, 0.01), "the second patch repeats its edge color")
	)


func _flipped_pixel(atlas: RefCounted, position: Vector2i) -> Color:
	return atlas.albedo.get_pixelv(Vector2i(position.x, atlas.size.y - 1 - position.y))


func _atlas_mask_packing() -> void:
	var atlas := ATLAS.new()
	atlas.compress_uniform = false
	var large := Vector2i(12, 12)
	var large_mask := PackedByteArray()
	large_mask.resize(large.x * large.y)
	large_mask.fill(1)
	for y in range(6, large.y):
		for x in range(6, large.x):
			large_mask[y * large.x + x] = 0
	var large_materials := PackedFloat32Array()
	for index in large.x * large.y:
		large_materials.append_array(VoxelFrame.material(Color.RED))
	var small := Vector2i(2, 2)
	var small_mask := PackedByteArray([1, 1, 1, 1])
	var small_materials := PackedFloat32Array()
	for index in small.x * small.y:
		small_materials.append_array(VoxelFrame.material(Color.BLUE))
	step("Given a large L-shaped patch and a small patch", func():
		mask_large_id = atlas.add_patch(large_materials, large, Callable(), large_mask)
		mask_small_id = atlas.add_patch(small_materials, small, Callable(), small_mask)
		expect(mask_large_id >= 0 and mask_small_id >= 0, "both masked patches enter the atlas")
		expect(atlas.bake(func(_progress): return true) == OK, "the masked atlas bakes")
	)
	step("Then the small patch nests in the cleared corner", func():
		var large_patch: Dictionary = atlas.patches[mask_large_id]
		var small_patch: Dictionary = atlas.patches[mask_small_id]
		var large_start: Vector2i = large_patch.position
		var small_start: Vector2i = small_patch.position
		expect(small_start.x >= large_start.x and small_start.y >= large_start.y, "the small patch starts inside the large patch box")
		expect(small_start.x + small.x <= large_start.x + large.x, "the small patch ends inside the large patch box")
		expect(small_start.y + small.y <= large_start.y + large.y, "the small patch stays inside the large patch box")
		expect(atlas.size.x * atlas.size.y <= 14 * 14, "the atlas keeps the large box area")
		var small_center: Color = _flipped_pixel(atlas, small_start + small / 2)
		expect(_near_color(small_center, Color.BLUE, 0.01), "the nested patch keeps its own color")
		var large_center: Color = _flipped_pixel(atlas, large_start + Vector2i(2, 2))
		print("MEASURE mask_pack: size=%s large=%s small=%s ids=%d,%d sizes=%s,%s large_pixel=%s small_pixel=%s" % [atlas.size, large_start, small_start, mask_large_id, mask_small_id, large_patch.size, small_patch.size, large_center, small_center])
		expect(_near_color(large_center, Color.RED, 0.01), "the large patch keeps its own color")
	)


func _positive_uv_areas(arrays: Array, atlas_size: Vector2i) -> bool:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var texture := Vector2(atlas_size)
	for triangle in indices.size() / 3:
		var first := indices[triangle * 3]
		var second := indices[triangle * 3 + 1]
		var third := indices[triangle * 3 + 2]
		var uv_a := uvs[first] * texture
		var uv_b := uvs[second] * texture
		var uv_c := uvs[third] * texture
		if (uv_b - uv_a).cross(uv_c - uv_a) <= 0.0:
			return false
	return true


func _expect_texel_color(uv: Vector2, expected: Color, message: String) -> void:
	var texel := Vector2i(uv * Vector2(job.shared_atlas.size))
	var actual: Color = job.shared_atlas.albedo.get_pixelv(texel)
	expect(_near_color(actual, expected, 0.02), message)


func _near_color(actual: Color, expected: Color, tolerance: float, alpha := true) -> bool:
	return absf(actual.r - expected.r) < tolerance and absf(actual.g - expected.g) < tolerance and absf(actual.b - expected.b) < tolerance and (not alpha or absf(actual.a - expected.a) < tolerance)

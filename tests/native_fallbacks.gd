extends "res://tests/test.gd"


const ATLAS := preload("res://Globals/Rendering/VoxelAtlas.gd")
const CLEANUP := preload("res://Globals/Rendering/VoxelSurfaceCleanup.gd")
const SPRAY := preload("res://plugins/paint/SprayOccupancyIndex.gd")
const SURFACE := preload("res://Globals/Rendering/VoxelSurface.gd")
const TOOL_SETTINGS := preload("res://plugins/Terrain/TerrainToolSettings.gd")
const UV := preload("res://Globals/Rendering/VoxelSurfaceUv.gd")


var _always := Callable()
var _tool_script: Script = preload("res://plugins/Terrain/TerrainTool.gd")
var _sample_maps: Array = []
var _groups := {}
var _fixture := {}
var _detail := ""
var _compared := 0
var _mismatches := 0
var _kernel_total := 0
var _kernel_hits := 0


func _ready() -> void:
	timeout = 30.0
	test("the GDScript step collector matches the kernel on a rough hill", _collect_steps_parity, "collect_steps_fallback")
	test("the GDScript loop builder matches the kernel on a document slab", _group_loops_parity, "group_loops_fallback")
	test("the GDScript vertex loop matches the kernel finish on a document slab", _finish_parity, "finish_fallback")
	test("the GDScript UV loop matches the kernel atlas lookup", _uv_parity, "uv_fallback")
	test("the GDScript spray walk matches the kernel walk on a document blob", _spray_parity, "spray_fallback")
	test("the GDScript sample applier matches the kernel build steps", _terrain_apply_parity, "terrain_apply_fallback")


func before_test() -> void:
	_always = Callable(self, "always_true")
	LVENativeKernels.reset_availability_for_test()
	State.document = VoxelDocument.new()
	_sample_maps = []
	_groups = {}
	_fixture = {}
	_detail = ""
	_compared = 0
	_mismatches = 0
	_kernel_total = 0
	_kernel_hits = 0


func after_test() -> void:
	LVENativeKernels.reset_availability_for_test()


func always_true(_progress: int) -> bool:
	return true


func _steps_shaped(steps: Array) -> bool:
	for row: Variant in steps:
		if not (row is Dictionary):
			return false
		var entry: Dictionary = row
		for key in ["anchor", "key", "point", "normal", "plane_origin", "surface", "seed", "steps"]:
			if not entry.has(key):
				return false
		if not (entry["anchor"] is Vector3i) or not (entry["key"] is Vector3i):
			return false
		if not (entry["surface"] is Vector3i) or not (entry["seed"] is Vector3i):
			return false
		if not (entry["point"] is Vector3) or not (entry["normal"] is Vector3) or not (entry["plane_origin"] is Vector3):
			return false
		if not (entry["steps"] is int) or int(entry["steps"]) <= 0:
			return false
	return true


func _loops_shaped(loops: Array) -> bool:
	for loop: Variant in loops:
		if not (loop is PackedVector2Array):
			return false
		if (loop as PackedVector2Array).is_empty():
			return false
	return true


func _collect_steps_parity() -> void:
	step("Given a rough hill and its sample map at two falloffs", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		_sample_maps.append(_sample_map(0.0))
		_sample_maps.append(_sample_map(0.75))
		var sizes := PackedInt32Array()
		for entry: Dictionary in _sample_maps:
			sizes.append(entry.size())
		expect(sizes[0] >= 20 and sizes[1] >= 20, "both sample maps hold at least twenty samples (%s)" % str(sizes))
	)
	step("When the kernel collects the steps and the kernel is then forced unavailable", func():
		_compared = 0
		_mismatches = 0
		_kernel_total = 0
		_kernel_hits = 0
		_detail = ""
		for samples: Dictionary in _sample_maps:
			for tool in [TOOL_SETTINGS.Tools.BUILD, TOOL_SETTINGS.Tools.SMOOTH, TOOL_SETTINGS.Tools.FLATTEN]:
				for strength in [1, 2, 3, 8]:
					var native: Variant = TerrainPrep._native_collect_steps(samples, tool, strength)
					LVENativeKernels.set_available_for_test(false)
					var body := TerrainPrep.collect_steps(samples, tool, strength)
					LVENativeKernels.reset_availability_for_test()
					_compared += 1
					if not (native is Array):
						_mismatches += 1
						if _detail.is_empty():
							_detail = " (tool %d strength %d returned no kernel step list)" % [tool, strength]
						continue
					var kernel_steps: Array = native
					_kernel_hits += 1
					_kernel_total += kernel_steps.size()
					if not _steps_shaped(kernel_steps):
						_mismatches += 1
						if _detail.is_empty():
							_detail = " (tool %d strength %d returned a malformed kernel step list)" % [tool, strength]
						continue
					if kernel_steps == body:
						continue
					_mismatches += 1
					if _detail.is_empty():
						_detail = " (tool %d strength %d returns %d kernel steps against %d GDScript steps)" % [tool, strength, kernel_steps.size(), body.size()]
	)
	step("Then every step list is equal", func():
		expect(_compared == 24, "the comparison covers every tool, strength and falloff")
		expect(_kernel_hits == _compared, "the kernel returned a shaped step list for every tool, strength and falloff")
		expect(_kernel_total > 0, "the kernel collected steps for the maps")
		expect(_mismatches == 0, "every collected step list matches the GDScript grouping (%d of %d mismatched)%s" % [_mismatches, _compared, _detail])
	)


func _group_loops_parity() -> void:
	step("Given the plane and material groups of a checked document slab", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		var fixture := _surface_fixture()
		var source: Array = fixture["source"]
		var vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
		expect(vertices.size() > 0, "the builder meshed the document slab")
		_groups = SURFACE._groups_from_arrays(source, fixture["frame"], Vector3.ZERO, _always, false)
		expect(_groups.size() >= 6, "the slab forms six or more plane and material groups")
	)
	step("When the loop builder runs with the kernel and then with the kernel forced unavailable", func():
		_compared = 0
		_mismatches = 0
		_kernel_total = 0
		_kernel_hits = 0
		_detail = ""
		for group: Dictionary in _groups.values():
			var cells: Dictionary = group.cells
			if cells.is_empty():
				continue
			var native: Array[PackedVector2Array] = CLEANUP._native_loops(cells)
			LVENativeKernels.set_available_for_test(false)
			var body := CLEANUP._group_loops(cells, _always)
			LVENativeKernels.reset_availability_for_test()
			_compared += 1
			if native.is_empty() or not _loops_shaped(native):
				_mismatches += 1
				if _detail.is_empty():
					_detail = " (plane %s returned no shaped kernel loops)" % str(group.plane)
				continue
			_kernel_hits += 1
			_kernel_total += native.size()
			if native == body:
				continue
			_mismatches += 1
			if _detail.is_empty():
				_detail = " (plane %s has %d kernel loops against %d GDScript loops)" % [str(group.plane), native.size(), body.size()]
	)
	step("Then every loop list is equal", func():
		expect(_compared >= 6, "every plane and material group reached the comparison")
		expect(_kernel_hits == _compared, "the kernel built shaped loops for every group")
		expect(_kernel_total > 0, "the kernel built loops for the groups")
		expect(_mismatches == 0, "every loop list matches the GDScript contours (%d of %d mismatched)%s" % [_mismatches, _compared, _detail])
	)


func _finish_parity() -> void:
	step("Given a checked document slab meshed by the builder", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		_fixture = _surface_fixture()
		var source: Array = _fixture["source"]
		var vertices: PackedVector3Array = source[Mesh.ARRAY_VERTEX]
		expect(vertices.size() > 0, "the builder meshed the document slab")
		var groups := _flat_groups(source, _fixture["frame"])
		expect(groups.size() >= 6, "the slab forms six or more plane and material groups")
		expect(SURFACE._native_finish_mode(groups, false, false, false) == 1, "the flat groups take the native finish")
	)
	step("When the surface finish runs with the kernel and then with the kernel forced unavailable", func():
		var bake_native := ATLAS.new()
		var native_groups := _flat_groups(_fixture["source"], _fixture["frame"])
		var native_protected: Dictionary = SURFACE._protect_groups(native_groups, _always, _always, false)
		expect(not native_protected.is_empty(), "the flat groups protect for the native finish")
		expect(SURFACE._triangulate_groups(native_groups, native_protected, _always, _always, false), "the flat groups triangulate for the native finish")
		var native_arrays: Array = SURFACE._native_finish(native_groups, bake_native, null, false)
		LVENativeKernels.set_available_for_test(false)
		var bake_body := ATLAS.new()
		var body_arrays: Array = SURFACE._finish(_flat_groups(_fixture["source"], _fixture["frame"]), _fixture["frame"], Vector3.ZERO, bake_body, _always, _always, false)
		LVENativeKernels.reset_availability_for_test()
		bake_native.bake(_always)
		bake_body.bake(_always)
		_fixture["native_arrays"] = native_arrays
		_fixture["body_arrays"] = body_arrays
		_fixture["bake_native"] = bake_native
		_fixture["bake_body"] = bake_body
	)
	step("Then both finishes return the same vertices, normals, indices and patch ids", func():
		var native_arrays: Array = _fixture["native_arrays"]
		var body_arrays: Array = _fixture["body_arrays"]
		expect(native_arrays.size() == Mesh.ARRAY_MAX, "the kernel finish returns a full mesh array set")
		expect(body_arrays.size() == Mesh.ARRAY_MAX, "the GDScript vertex loop returns a full mesh array set")
		if native_arrays.size() != Mesh.ARRAY_MAX or body_arrays.size() != Mesh.ARRAY_MAX:
			return
		var native_vertices: PackedVector3Array = native_arrays[Mesh.ARRAY_VERTEX]
		var body_vertices: PackedVector3Array = body_arrays[Mesh.ARRAY_VERTEX]
		expect(native_vertices.size() > 0, "the kernel finish emitted vertices")
		expect(body_vertices.size() > 0, "the GDScript vertex loop emitted vertices")
		expect(body_vertices == native_vertices, "the GDScript vertices equal the kernel vertices")
		expect(body_arrays[Mesh.ARRAY_NORMAL] == native_arrays[Mesh.ARRAY_NORMAL], "the GDScript normals equal the kernel normals")
		expect(body_arrays[Mesh.ARRAY_INDEX] == native_arrays[Mesh.ARRAY_INDEX], "the GDScript indices equal the kernel indices")
		expect(body_arrays[Mesh.ARRAY_TEX_UV] == native_arrays[Mesh.ARRAY_TEX_UV], "the GDScript patch ids equal the kernel patch ids")
		var bake_native: Variant = _fixture["bake_native"]
		var bake_body: Variant = _fixture["bake_body"]
		expect(bake_native.patches.size() == bake_body.patches.size(), "both finishes registered the same number of atlas patches")
		expect(bake_native.size == bake_body.size, "both finishes baked the same atlas size")
	)
	step("Then the flat group input reproduces the production mesh", func():
		var bake := ATLAS.new()
		var production: Array = SURFACE._build(_fixture["source"], _fixture["frame"], Vector3.ZERO, bake, _always, _always, false)
		var body_arrays: Array = _fixture["body_arrays"]
		expect(production.size() == Mesh.ARRAY_MAX, "the production build returns a full mesh array set")
		expect(production[Mesh.ARRAY_VERTEX] == body_arrays[Mesh.ARRAY_VERTEX], "the flat group vertices equal the production vertices")
		expect(production[Mesh.ARRAY_NORMAL] == body_arrays[Mesh.ARRAY_NORMAL], "the flat group normals equal the production normals")
		expect(production[Mesh.ARRAY_INDEX] == body_arrays[Mesh.ARRAY_INDEX], "the flat group indices equal the production indices")
		expect(production[Mesh.ARRAY_TEX_UV] == body_arrays[Mesh.ARRAY_TEX_UV], "the flat group patch ids equal the production patch ids")
	)


func _uv_parity() -> void:
	step("Given the finished surface of a document slab and its baked atlas", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		_fixture = _finished_fixture()
		var arrays: Array = _fixture["arrays"]
		expect(arrays.size() == Mesh.ARRAY_MAX, "the surface finish returns a full mesh array set")
		var bake: Variant = _fixture["atlas"]
		expect(bake.size.x > 0, "the atlas baked a texture side")
	)
	step("When the UV loop runs with the kernel and then with the kernel forced unavailable", func():
		var arrays: Array = _fixture["arrays"]
		var bake: Variant = _fixture["atlas"]
		var patch_ids: PackedInt32Array = arrays[Mesh.ARRAY_TEX_UV]
		var kernel_uvs: PackedVector2Array = UV._native_uvs(patch_ids, bake)
		var native_target: Array = arrays.duplicate()
		var native_ok: bool = UV._finish_uvs(native_target, bake, _always)
		LVENativeKernels.set_available_for_test(false)
		var body_target: Array = arrays.duplicate()
		var body_ok: bool = UV._finish_uvs(body_target, bake, _always)
		LVENativeKernels.reset_availability_for_test()
		_fixture["patch_ids"] = patch_ids
		_fixture["kernel_uvs"] = kernel_uvs
		_fixture["native_target"] = native_target
		_fixture["native_ok"] = native_ok
		_fixture["body_target"] = body_target
		_fixture["body_ok"] = body_ok
	)
	step("Then both UV loops produce the same coordinates", func():
		expect(bool(_fixture["native_ok"]), "the kernel UV loop succeeds")
		expect(bool(_fixture["body_ok"]), "the GDScript UV loop succeeds")
		var patch_ids: PackedInt32Array = _fixture["patch_ids"]
		var kernel_uvs: PackedVector2Array = _fixture["kernel_uvs"]
		expect(kernel_uvs.size() == patch_ids.size(), "the kernel maps every patch id to a UV")
		expect(patch_ids.size() > 0, "the finished surface carries patch ids")
		var native_target: Array = _fixture["native_target"]
		var body_target: Array = _fixture["body_target"]
		var native_uvs: PackedVector2Array = native_target[Mesh.ARRAY_TEX_UV]
		var body_uvs: PackedVector2Array = body_target[Mesh.ARRAY_TEX_UV]
		expect(native_uvs.size() == patch_ids.size(), "the kernel UV loop fills every vertex")
		expect(body_uvs.size() == patch_ids.size(), "the GDScript UV loop fills every vertex")
		expect(body_uvs == native_uvs, "the GDScript UVs equal the kernel UVs")
		expect(native_uvs == kernel_uvs, "the kernel UV loop keeps the direct lookup")
		expect(native_target[Mesh.ARRAY_TEX_UV2] == null, "the kernel UV loop clears the local UV slot")
		expect(body_target[Mesh.ARRAY_TEX_UV2] == null, "the GDScript UV loop clears the local UV slot")
	)


func _spray_parity() -> void:
	step("Given an eight-cube document blob and its surface index", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		_fixture = {"frame": _blob_frame()}
		var frame: VoxelFrame = _fixture["frame"]
		expect(frame.chunks.size() > 0, "the blob lives in a chunk")
	)
	step("When the spray walk runs with the kernel and then with the kernel forced unavailable", func():
		var frame: VoxelFrame = _fixture["frame"]
		_compared = 0
		_mismatches = 0
		_kernel_total = 0
		_detail = ""
		for brush_size in [1, 3, 5, 9]:
			for center: Vector3i in [Vector3i(3, 3, 3), Vector3i(1, 2, 5), Vector3i(6, 5, 2)]:
				var surface := SPRAY.SurfaceIndex.new()
				surface.frame = frame
				var native := SPRAY.build_candidates(center, frame, brush_size, {}, null, null, null, surface)
				var probe := SPRAY.Candidates.new()
				probe.surface = surface
				if SPRAY._native_candidates(center, frame, brush_size, null, null, probe):
					_kernel_total += 1
				LVENativeKernels.set_available_for_test(false)
				var body := SPRAY.build_candidates(center, frame, brush_size, {}, null, null, null, surface)
				LVENativeKernels.reset_availability_for_test()
				_compared += 1
				if native.total != body.total:
					_mismatches += 1
					if _detail.is_empty():
						_detail = " (size %d counts %d kernel cells against %d GDScript cells)" % [brush_size, native.total, body.total]
					continue
				for index in native.total:
					if native.candidate(index) == body.candidate(index):
						continue
					_mismatches += 1
					if _detail.is_empty():
						_detail = " (size %d differs at rank %d: %s against %s)" % [brush_size, index, str(native.candidate(index)), str(body.candidate(index))]
					break
	)
	step("Then every walk yields the same cells in the same order", func():
		expect(_compared == 12, "the comparison covers every brush size and centre")
		expect(_kernel_total == _compared, "the kernel served every walk")
		expect(_mismatches == 0, "every spray walk matches the GDScript chunk walk (%d of %d mismatched)%s" % [_mismatches, _compared, _detail])
	)


func _terrain_apply_parity() -> void:
	step("Given a rough hill and the build steps of its sample map", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native extension is loaded")
		var samples := TerrainPrep.collect_steps(_sample_map(0.75), TOOL_SETTINGS.Tools.BUILD, 2)
		expect(samples.size() >= 20, "the build tool collects at least twenty steps")
		_fixture = {"samples": samples, "frame": _terrain_frame()}
	)
	step("When the job applies the samples through the kernel and then through the GDScript body", func():
		var samples: Array = _fixture["samples"]
		var probe: Variant = _build_job(samples, _fixture["frame"])
		expect(probe._apply_build_samples_native() == 1, "the kernel applies the build samples")
		var native_frame := _terrain_frame()
		var native_job: Variant = _build_job(samples, native_frame)
		var native_ok: bool = native_job._apply_samples()
		var body_frame := _terrain_frame()
		var body_job: Variant = _build_job(samples, body_frame)
		var body_ok: bool = body_job._apply_samples_body()
		_fixture["native_job"] = native_job
		_fixture["body_job"] = body_job
		_fixture["native_frame"] = native_frame
		_fixture["body_frame"] = body_frame
		_fixture["native_ok"] = native_ok
		_fixture["body_ok"] = body_ok
	)
	step("Then both paths record the same surfaces, columns and voxels", func():
		expect(bool(_fixture["native_ok"]), "the kernel path reports success")
		expect(bool(_fixture["body_ok"]), "the GDScript path reports success")
		var native_job: Variant = _fixture["native_job"]
		var body_job: Variant = _fixture["body_job"]
		expect(native_job.surfaces.size() > 0, "the kernel path records surfaces")
		expect(native_job.surfaces == body_job.surfaces, "both paths record the same surfaces")
		expect(native_job.applied_columns == body_job.applied_columns, "both paths record the same columns")
		var native_frame: VoxelFrame = _fixture["native_frame"]
		var body_frame: VoxelFrame = _fixture["body_frame"]
		expect(native_frame.chunks.size() > 0, "the kernel path writes voxels")
		expect(_cells_equal(native_frame, body_frame), "both paths write the same voxels")
	)


func _terrain_frame() -> VoxelFrame:
	State.document = VoxelDocument.new()
	var frame: VoxelFrame = State.get_current_voxel_frame()
	var changes := {}
	var material := VoxelFrame.material(Color.WHITE)
	for x in range(-12, 13):
		for z in range(-12, 13):
			var height := posmod(x * 5 + z * 3, 4)
			for y in range(-2, height + 1):
				changes[Vector3i(x, y, z)] = material
	frame.set_cells(changes)
	return frame


func _build_job(samples: Array, frame: VoxelFrame) -> Variant:
	var job: Variant = _tool_script.get_script_constant_map()["TerrainTickJob"].new()
	job.tool = TOOL_SETTINGS.Tools.BUILD
	job.build_mode = TOOL_SETTINGS.BuildMode.ADD
	job.material = VoxelFrame.material(Color.from_rgba8(90, 170, 120))
	job.samples = samples
	job.edited_frame = frame
	return job


func _cells_equal(first: VoxelFrame, second: VoxelFrame) -> bool:
	if first.chunks.size() != second.chunks.size():
		return false
	for location: Vector3i in first.chunks:
		if not second.chunks.has(location):
			return false
		var origin := location * VoxelFrame.CHUNK_SIZE
		for x in VoxelFrame.CHUNK_SIZE:
			for y in VoxelFrame.CHUNK_SIZE:
				for z in VoxelFrame.CHUNK_SIZE:
					var cell := origin + Vector3i(x, y, z)
					if first.has(cell) != second.has(cell):
						return false
					if first.has(cell) and first.get_material(cell) != second.get_material(cell):
						return false
	return true


func _sample_map(falloff: float) -> Dictionary:
	var frame := _terrain_frame()
	var base := TerrainFrame.from_face(Vector3i(0, 3, 0), Vector3i(0, 1, 0))
	return TerrainPreview.compute_sample_map(frame, base, Vector3(0.25, 3.75, 0.25), 9, falloff, null, 16, {}, null, null, {}, 1, 0, {})


func _surface_fixture() -> Dictionary:
	State.document = VoxelDocument.new()
	var palette := [
		Color.from_rgba8(200, 60, 60),
		Color.from_rgba8(60, 160, 210),
		Color.from_rgba8(220, 200, 90),
	]
	for z in 8:
		for x in 8:
			var color: Color = palette[posmod(x + z * 2, 3)]
			State.paint(Vector3i(x, 0, z), VoxelFrame.material(color))
	State.paint(Vector3i(3, 1, 4), VoxelFrame.material(palette[0]))
	var frame: VoxelFrame = State.get_current_voxel_frame()
	var builder := VoxelMeshBuilder.new()
	builder.source_frame = frame
	builder.chunk_location = Vector3i.ZERO
	builder.texture_materials = false
	builder.run()
	return {"frame": frame, "source": builder.surface_arrays}


func _flat_groups(source: Array, frame: VoxelFrame) -> Dictionary:
	var groups: Dictionary = SURFACE._groups_from_arrays(source, frame, Vector3.ZERO, _always, false)
	for group: Dictionary in groups.values():
		group.normals.clear()
	return groups


func _finished_fixture() -> Dictionary:
	var fixture := _surface_fixture()
	var bake := ATLAS.new()
	var arrays: Array = SURFACE._build(fixture["source"], fixture["frame"], Vector3.ZERO, bake, _always, _always, false)
	if not arrays.is_empty():
		bake.bake(_always)
	return {"arrays": arrays, "atlas": bake}


func _blob_frame() -> VoxelFrame:
	State.document = VoxelDocument.new()
	var material := VoxelFrame.material(Color.from_rgba8(60, 140, 220))
	for x in 8:
		for y in 8:
			for z in 8:
				State.paint(Vector3i(x, y, z), material)
	return State.get_current_voxel_frame()

extends RefCounted


var host: Node
var _export_job: ExportJob
var _export_root: Node3D
var _export_operation_id := 0


func _init(owner_node: Node) -> void:
	host = owner_node


class ExportJob extends VoxelFrame.EditJob:
	const WELD_EPSILON := 0.00001
	const ATLAS := preload("res://Globals/Rendering/VoxelAtlas.gd")
	const SURFACE := preload("res://Globals/Rendering/VoxelSurface.gd")
	const CHART := preload("res://Globals/Rendering/VoxelChartUVBake.gd")
	const FRAME_DIFF := preload("res://Globals/State/Document/VoxelFrameDiff.gd")
	const BLOCKY_DENSITY := 1.0
	var frames: Array[VoxelFrame] = []
	var tags: Array[AnimationTag] = []
	var frame_surfaces: Array[Array] = []
	var shared_atlas: RefCounted
	var shared_material: StandardMaterial3D
	var error := OK
	var center_origin := true
	var smooth_normals := false
	var unlit := false
	var textured := true
	var frame_diff: VoxelFrameDiff
	var blocky_stable_mesh: Array = []
	var blocky_chart_cache := {}
	var blocky_chart_builds := 0
	var blocky_chart_reuses := 0
	var profile := false
	var chart_profile := false
	var thread_budget := 0
	var chart_verbose := false
	var profile_us := {}
	var _profile_lock := Mutex.new()
	var _blocky_task_frame: VoxelFrame
	var _blocky_task_locations: Array = []
	var _blocky_task_results: Dictionary = {}
	var _blocky_task_lock := Mutex.new()

	func run() -> void:
		var total := 0
		for frame in frames:
			total += frame.chunks.size()
		stage("Building export meshes", total)
		if textured and frames.size() > 1:
			stage("Comparing animation frames", -1)
			var diff_started := Time.get_ticks_usec()
			frame_diff = FRAME_DIFF.new()
			var diff_completed := frame_diff.compare(frames, checkpoint)
			_profile_add("diff", diff_started)
			if not diff_completed:
				return
		shared_atlas = ATLAS.new()
		shared_atlas.profile = profile
		shared_atlas.thread_budget = thread_budget
		shared_atlas.padding = 1
		shared_atlas.compress_uniform = true
		var completed := 0
		var min_position := Vector3(INF, INF, INF)
		var max_position := Vector3(-INF, -INF, -INF)
		var vertex_count := 0
		for frame_index in frames.size():
			var frame := frames[frame_index]
			if textured and frame_diff != null:
				if blocky_stable_mesh.is_empty():
					var stable_started := Time.get_ticks_usec()
					var stable_mesh := _build_blocky_mesh(_stable_blocky_frame(frame))
					_profile_add("blocky", stable_started)
					if stable_mesh.is_empty():
						error = ERR_UNAVAILABLE
						return
					blocky_stable_mesh = stable_mesh
					for position: Vector3 in blocky_stable_mesh[Mesh.ARRAY_VERTEX]:
						min_position = min_position.min(position)
						max_position = max_position.max(position)
				var dynamic_started := Time.get_ticks_usec()
				var dynamic_mesh := _build_blocky_mesh(_dynamic_blocky_frame(frame))
				_profile_add("blocky", dynamic_started)
				if dynamic_mesh.is_empty():
					error = ERR_UNAVAILABLE
					return
				for position: Vector3 in dynamic_mesh[Mesh.ARRAY_VERTEX]:
					min_position = min_position.min(position)
					max_position = max_position.max(position)
				frame_surfaces.append(dynamic_mesh)
				completed += frame.chunks.size()
				continue
			var blocky_started := Time.get_ticks_usec()
			var blocky_mesh := _build_blocky_mesh(frame)
			_profile_add("blocky", blocky_started)
			if blocky_mesh.is_empty():
				error = ERR_UNAVAILABLE
				return
			for position: Vector3 in blocky_mesh[Mesh.ARRAY_VERTEX]:
				min_position = min_position.min(position)
				max_position = max_position.max(position)
			frame_surfaces.append(blocky_mesh)
			completed += frame.chunks.size()
		checkpoint(completed)
		if textured:
			for frame_index in frame_surfaces.size():
				stage("Preparing frame %d/%d surfaces" % [frame_index + 1, frames.size()], -1)
				var chart_started := Time.get_ticks_usec()
				var baked: Array
				if frame_diff != null:
					var static_key := _stable_key(blocky_stable_mesh[Mesh.ARRAY_VERTEX], blocky_stable_mesh[Mesh.ARRAY_INDEX])
					var use_cached: bool = not blocky_chart_cache.is_empty() and blocky_chart_cache.get("key") == static_key
					if use_cached:
						blocky_chart_reuses += 1
					else:
						if not blocky_chart_cache.is_empty():
							push_warning("LVE: the static blocky surface changed at frame %d" % frame_index)
						blocky_chart_builds += 1
						var stable_welded := _weld_frame(blocky_stable_mesh, frame_index)
						var static_baked := _blocky_charts(stable_welded, frames[frame_index])
						if error != OK:
							return
						_cache_chart_block(static_baked, static_key)
					var dynamic_welded := _weld_frame(frame_surfaces[frame_index], frame_index)
					var dynamic_baked := _blocky_charts(dynamic_welded, frames[frame_index])
					if error != OK:
						return
					baked = _combine_chart_arrays(blocky_chart_cache, dynamic_baked)
				else:
					var weld_started := Time.get_ticks_usec()
					var welded := _weld_frame(frame_surfaces[frame_index], frame_index)
					_profile_add("blocky_weld", weld_started)
					if welded.is_empty():
						return
					baked = _blocky_charts(welded, frames[frame_index])
					if error != OK:
						return
				if frame_diff != null and smooth_normals:
					_apply_blocky_normals(baked, frames[frame_index])
				frame_surfaces[frame_index] = baked
				_profile_add("chart", chart_started)
				vertex_count += baked[Mesh.ARRAY_VERTEX].size()
			if not frame_surfaces.is_empty():
				stage("Baking export atlas", -1)
				var bake_started := Time.get_ticks_usec()
				error = shared_atlas.bake(checkpoint)
				_profile_add("bake", bake_started)
				if error != OK:
					return
				for arrays in frame_surfaces:
					var uv_started := Time.get_ticks_usec()
					var uvs_finished := SURFACE.finish_shared_uvs(arrays, shared_atlas, checkpoint)
					_profile_add("uv", uv_started)
					if not uvs_finished:
						error = ERR_UNAVAILABLE
						return
				shared_material = _create_export_material(shared_atlas)
		else:
			for frame_index in frame_surfaces.size():
				stage("Preparing frame %d/%d surfaces" % [frame_index + 1, frames.size()], -1)
				var weld_started := Time.get_ticks_usec()
				var welded := _weld_frame(frame_surfaces[frame_index], frame_index)
				_profile_add("blocky_weld", weld_started)
				if welded.is_empty():
					return
				var surface := SURFACE.new()
				var palette_started := Time.get_ticks_usec()
				surface.build_palette(welded, frames[frame_index], shared_atlas, checkpoint, smooth_normals)
				_profile_add("blocky_project", palette_started)
				error = surface.error
				if error != OK:
					return
				frame_surfaces[frame_index] = surface.arrays
				vertex_count += surface.arrays[Mesh.ARRAY_VERTEX].size()
			if not frame_surfaces.is_empty():
				stage("Baking export atlas", -1)
				var bake_started := Time.get_ticks_usec()
				error = shared_atlas.bake(checkpoint)
				_profile_add("bake", bake_started)
				if error != OK:
					return
				for arrays in frame_surfaces:
					var uv_started := Time.get_ticks_usec()
					var uvs_finished := SURFACE.finish_shared_uvs(arrays, shared_atlas, checkpoint)
					_profile_add("uv", uv_started)
					if not uvs_finished:
						error = ERR_UNAVAILABLE
						return
				shared_material = _create_export_material(shared_atlas)
		if vertex_count == 0:
			return
		var center := (min_position + max_position) * 0.5
		if not center_origin:
			center = Vector3.ZERO
		stage("Centering export meshes", vertex_count)
		completed = 0
		for arrays in frame_surfaces:
			var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for vertex_index in positions.size():
				positions[vertex_index] -= center
				completed += 1
				if completed % 4096 == 0 and not checkpoint(completed):
					return
			arrays[Mesh.ARRAY_VERTEX] = positions
		checkpoint(completed)
		stage("Validating export meshes", vertex_count)
		for arrays in frame_surfaces:
			if not _compact_frame(arrays):
				error = ERR_INVALID_DATA
				return
		if profile:
			var parts := PackedStringArray()
			for key in ["diff", "blocky", "blocky_weld", "blocky_project", "blocky_chart", "chart", "bake", "uv"]:
				parts.append("%s_ms=%d" % [key, int(profile_us.get(key, 0)) / 1000])
			print("MEASURE export_profile: %s" % ", ".join(parts))


	func _profile_add(key: String, started: int) -> void:
		if not profile:
			return
		var elapsed := Time.get_ticks_usec() - started
		_profile_lock.lock()
		profile_us[key] = int(profile_us.get(key, 0)) + elapsed
		_profile_lock.unlock()
		print("MEASURE export_stage: %s_ms=%d" % [key, elapsed / 1000])


	func _apply_blocky_normals(arrays: Array, frame: VoxelFrame) -> void:
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		if normals.size() != positions.size():
			return
		var values := {}
		for vertex in positions.size():
			var key := _position_key(positions[vertex])
			var value: Variant = values.get(key)
			if value == null:
				value = SURFACE._corner_normal(frame, positions[vertex])
				values[key] = value
			var normal: Vector3 = value
			if not normal.is_zero_approx():
				normals[vertex] = normal
		arrays[Mesh.ARRAY_NORMAL] = normals


	func _position_key(position: Vector3) -> Vector3i:
		return Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))


	func _stable_key(positions: PackedVector3Array, indices: PackedInt32Array) -> Array:
		var hashes := PackedInt64Array()
		hashes.resize(positions.size())
		for vertex in positions.size():
			hashes[vertex] = hash(_position_key(positions[vertex]))
		hashes.sort()
		return [indices.size() / 3, hashes]


	func _combine_chart_arrays(static_cache: Dictionary, dynamic_baked: Array) -> Array:
		var static_uv_vertices: int = static_cache["uv_vertices"]
		var positions: PackedVector3Array = static_cache["positions"].duplicate()
		var normals: PackedVector3Array = static_cache["normals"].duplicate()
		var indices: PackedInt32Array = static_cache["indices"].duplicate()
		var uvs: PackedInt32Array = static_cache["uvs"].duplicate()
		var local_uvs: PackedVector2Array = static_cache["local"].duplicate()
		if not dynamic_baked.is_empty():
			var dynamic_positions: PackedVector3Array = dynamic_baked[Mesh.ARRAY_VERTEX]
			var dynamic_normals: PackedVector3Array = dynamic_baked[Mesh.ARRAY_NORMAL]
			var dynamic_indices: PackedInt32Array = dynamic_baked[Mesh.ARRAY_INDEX]
			var dynamic_uvs: PackedInt32Array = dynamic_baked[Mesh.ARRAY_TEX_UV]
			var dynamic_local: Variant = dynamic_baked[Mesh.ARRAY_TEX_UV2]
			positions.append_array(dynamic_positions)
			normals.append_array(dynamic_normals)
			for index: int in dynamic_indices:
				indices.append(static_uv_vertices + index)
			uvs.append_array(dynamic_uvs)
			if dynamic_local is PackedVector2Array:
				local_uvs.append_array(dynamic_local)
		var result := []
		result.resize(Mesh.ARRAY_MAX)
		result[Mesh.ARRAY_VERTEX] = positions
		result[Mesh.ARRAY_NORMAL] = normals
		result[Mesh.ARRAY_INDEX] = indices
		result[Mesh.ARRAY_TEX_UV] = uvs
		result[Mesh.ARRAY_TEX_UV2] = local_uvs if not local_uvs.is_empty() else null
		return result


	func _create_export_material(atlas: RefCounted) -> StandardMaterial3D:
		var material: StandardMaterial3D = atlas.create_material(null, BaseMaterial3D.TEXTURE_FILTER_NEAREST)
		material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
		var albedo: Image = atlas.albedo.duplicate()
		albedo.convert(Image.FORMAT_RGB8)
		material.albedo_texture = ImageTexture.create_from_image(albedo)
		return material


	func _build_blocky_chunk(frame: VoxelFrame, chunk_location: Vector3i) -> Array:
		var mesh_job := VoxelMeshBuilder.new()
		mesh_job.source_frame = frame
		mesh_job.chunk_location = chunk_location
		mesh_job.smooth_normals = smooth_normals
		mesh_job.texture_materials = false
		mesh_job.run()
		var positions: PackedVector3Array = mesh_job.surface_arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = mesh_job.surface_arrays[Mesh.ARRAY_NORMAL]
		var colors := PackedColorArray()
		colors.resize(mesh_job.surface_arrays[Mesh.ARRAY_COLOR].size())
		for color_index in colors.size():
			colors[color_index] = mesh_job.surface_arrays[Mesh.ARRAY_COLOR][color_index].srgb_to_linear()
		var indices: PackedInt32Array = mesh_job.surface_arrays[Mesh.ARRAY_INDEX]
		return [positions, normals, colors, indices]


	func _blocky_charts(source_arrays: Array, frame: VoxelFrame) -> Array:
		CHART.set_profile(profile and chart_profile, chart_verbose)
		SURFACE.profile = profile
		if source_arrays.is_empty() or source_arrays[Mesh.ARRAY_VERTEX].is_empty():
			return []
		var project_started := Time.get_ticks_usec()
		var surface := SURFACE.new()
		surface.build_projected(source_arrays, frame, ATLAS.new(), checkpoint, smooth_normals)
		_profile_add("blocky_project", project_started)
		error = surface.error
		if error != OK:
			return []
		var geometry: Array = surface.arrays
		if geometry[Mesh.ARRAY_VERTEX].is_empty():
			return []
		var chart_started := Time.get_ticks_usec()
		var baked: Array = CHART.build(geometry[Mesh.ARRAY_VERTEX], geometry[Mesh.ARRAY_NORMAL], geometry[Mesh.ARRAY_INDEX], PackedInt32Array(), PackedFloat32Array(), frame, shared_atlas, checkpoint, BLOCKY_DENSITY, smooth_normals, surface.cell_materials, thread_budget)
		_profile_add("blocky_chart", chart_started)
		if baked.is_empty():
			error = ERR_UNAVAILABLE
			return []
		return baked


	func _build_blocky_mesh(frame: VoxelFrame) -> Array:
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var locations: Array = frame.chunks.keys()
		_blocky_task_frame = frame
		_blocky_task_locations = locations
		_blocky_task_results = {}
		if not checkpoint(0):
			return []
		if locations.size() > 1:
			var task_group := WorkerThreadPool.add_group_task(_build_blocky_chunk_task, locations.size(), -1, true, "export blocky chunks")
			WorkerThreadPool.wait_for_group_task_completion(task_group)
		else:
			for index in locations.size():
				_build_blocky_chunk_task(index)
		_blocky_task_frame = null
		_blocky_task_locations = []
		var results: Dictionary = _blocky_task_results
		_blocky_task_results = {}
		var chunk_index := 0
		for index in locations.size():
			var location: Vector3i = locations[index]
			if not checkpoint(chunk_index):
				return []
			chunk_index += 1
			var chunk: Array = results[index]
			var chunk_positions: PackedVector3Array = chunk[0]
			var chunk_normals: PackedVector3Array = chunk[1]
			var chunk_colors: PackedColorArray = chunk[2]
			var chunk_indices: PackedInt32Array = chunk[3]
			if chunk_positions.is_empty():
				continue
			var first_vertex := positions.size()
			var origin := Vector3(location * VoxelFrame.CHUNK_SIZE)
			for position: Vector3 in chunk_positions:
				positions.append(position + origin)
			normals.append_array(chunk_normals)
			colors.append_array(chunk_colors)
			for triangle_index: int in chunk_indices:
				indices.append(first_vertex + triangle_index)
		var result := []
		result.resize(Mesh.ARRAY_MAX)
		result[Mesh.ARRAY_VERTEX] = positions
		result[Mesh.ARRAY_NORMAL] = normals
		result[Mesh.ARRAY_COLOR] = colors
		result[Mesh.ARRAY_INDEX] = indices
		return result


	func _build_blocky_chunk_task(index: int) -> void:
		var result := _build_blocky_chunk(_blocky_task_frame, _blocky_task_locations[index])
		_blocky_task_lock.lock()
		_blocky_task_results[index] = result
		_blocky_task_lock.unlock()


	func _stable_blocky_frame(source: VoxelFrame) -> VoxelFrame:
		var result := VoxelFrame.new()
		for cell: Vector3i in source.positions():
			if frame_diff.is_cell_stable(cell):
				result.set_cell(cell, source.get_material(cell))
		return result


	func _dynamic_blocky_frame(source: VoxelFrame) -> VoxelFrame:
		var result := VoxelFrame.new()
		for cell: Vector3i in source.positions():
			if not frame_diff.is_cell_stable(cell):
				result.set_cell(cell, source.get_material(cell))
		return result


	func _cache_chart_block(baked: Array, key: Array) -> void:
		if baked.is_empty():
			blocky_chart_cache = {
				"key": key,
				"uv_vertices": 0,
				"positions": PackedVector3Array(),
				"normals": PackedVector3Array(),
				"indices": PackedInt32Array(),
				"uvs": PackedInt32Array(),
				"local": PackedVector2Array(),
			}
			return
		var positions: PackedVector3Array = baked[Mesh.ARRAY_VERTEX]
		var local: Variant = baked[Mesh.ARRAY_TEX_UV2]
		blocky_chart_cache = {
			"key": key,
			"uv_vertices": positions.size(),
			"positions": positions.duplicate(),
			"normals": baked[Mesh.ARRAY_NORMAL].duplicate(),
			"indices": baked[Mesh.ARRAY_INDEX].duplicate(),
			"uvs": baked[Mesh.ARRAY_TEX_UV].duplicate(),
			"local": local.duplicate() if local is PackedVector2Array else PackedVector2Array(),
		}


	func _weld_frame(arrays: Array, frame_index: int) -> Array:
		var source_positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if source_positions.is_empty():
			return arrays
		var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var source_colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var source_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var vertex_map := PackedInt32Array()
		vertex_map.resize(source_positions.size())
		var buckets := {}
		stage("Welding frame %d/%d positions" % [frame_index + 1, frames.size()], source_positions.size())
		for vertex_index in source_positions.size():
			if vertex_index % 256 == 0 and not checkpoint(vertex_index):
				return []
			var position := source_positions[vertex_index]
			var bucket := Vector3i((position / WELD_EPSILON).floor())
			var match_index := _weld_match(positions, normals, buckets, bucket, position, source_normals[vertex_index])
			if match_index == -1:
				match_index = positions.size()
				positions.append(position)
				normals.append(source_normals[vertex_index])
				colors.append(source_colors[vertex_index])
				if not buckets.has(bucket):
					buckets[bucket] = []
				buckets[bucket].append(match_index)
			vertex_map[vertex_index] = match_index
		var indices := PackedInt32Array()
		indices.resize(source_indices.size())
		for index in source_indices.size():
			indices[index] = vertex_map[source_indices[index]]
		var welded := arrays.duplicate()
		welded[Mesh.ARRAY_VERTEX] = positions
		welded[Mesh.ARRAY_NORMAL] = normals
		welded[Mesh.ARRAY_COLOR] = colors
		welded[Mesh.ARRAY_INDEX] = indices
		return welded


	func _weld_match(positions: PackedVector3Array, normals: PackedVector3Array, buckets: Dictionary, bucket: Vector3i, position: Vector3, normal: Vector3) -> int:
		var match_index := _bucket_match(positions, normals, buckets, bucket, position, normal)
		if match_index != -1:
			return match_index
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					if x == 0 and y == 0 and z == 0:
						continue
					match_index = _bucket_match(positions, normals, buckets, bucket + Vector3i(x, y, z), position, normal)
					if match_index != -1:
						return match_index
		return -1


	func _bucket_match(positions: PackedVector3Array, normals: PackedVector3Array, buckets: Dictionary, key: Vector3i, position: Vector3, normal: Vector3) -> int:
		if not buckets.has(key):
			return -1
		for candidate: int in buckets[key]:
			if normals[candidate] == normal and positions[candidate].distance_squared_to(position) <= WELD_EPSILON * WELD_EPSILON:
				return candidate
		return -1


	func _compact_frame(arrays: Array) -> bool:
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if positions.is_empty():
			return true
		if normals.size() != positions.size() or indices.is_empty():
			return false
		var uvs := PackedVector2Array()
		var uv_data: Variant = arrays[Mesh.ARRAY_TEX_UV]
		var has_uvs: bool = uv_data is PackedVector2Array and uv_data.size() == positions.size()
		if has_uvs:
			uvs = uv_data
		var colors := PackedColorArray()
		var color_data: Variant = arrays[Mesh.ARRAY_COLOR]
		var has_colors: bool = color_data is PackedColorArray and color_data.size() == positions.size()
		if has_colors:
			colors = color_data
		var tangents := PackedFloat32Array()
		var tangent_data: Variant = arrays[Mesh.ARRAY_TANGENT]
		var has_tangents: bool = tangent_data is PackedFloat32Array and tangent_data.size() == positions.size() * 4
		if has_tangents:
			tangents = tangent_data
		var remap := PackedInt32Array()
		remap.resize(positions.size())
		remap.fill(-1)
		var compact_positions := PackedVector3Array()
		var compact_normals := PackedVector3Array()
		var compact_indices := PackedInt32Array()
		var compact_uvs := PackedVector2Array()
		var compact_colors := PackedColorArray()
		var compact_tangents := PackedFloat32Array()
		var unique := {}
		for index in indices.size():
			var source := indices[index]
			if source < 0 or source >= positions.size():
				return false
			var target := remap[source]
			if target < 0:
				var key := [positions[source], normals[source], colors[source] if has_colors else Color.WHITE, uvs[source] if has_uvs else Vector2.ZERO, Vector4(tangents[source * 4], tangents[source * 4 + 1], tangents[source * 4 + 2], tangents[source * 4 + 3]) if has_tangents else Vector4.ZERO]
				target = unique.get(key, -1)
				if target < 0:
					target = compact_positions.size()
					unique[key] = target
					remap[source] = target
					compact_positions.append(positions[source])
					compact_normals.append(normals[source])
					if has_uvs:
						compact_uvs.append(uvs[source])
					if has_colors:
						compact_colors.append(colors[source])
					if has_tangents:
						compact_tangents.append_array(PackedFloat32Array([tangents[source * 4], tangents[source * 4 + 1], tangents[source * 4 + 2], tangents[source * 4 + 3]]))
			compact_indices.append(target)
		arrays[Mesh.ARRAY_VERTEX] = compact_positions
		arrays[Mesh.ARRAY_NORMAL] = compact_normals
		arrays[Mesh.ARRAY_INDEX] = compact_indices
		arrays[Mesh.ARRAY_TEX_UV] = compact_uvs if has_uvs else null
		arrays[Mesh.ARRAY_TEX_UV2] = null
		arrays[Mesh.ARRAY_COLOR] = compact_colors if has_colors else null
		arrays[Mesh.ARRAY_TANGENT] = compact_tangents if has_tangents else null
		return true


static func interactive_thread_budget() -> int:
	var cores := OS.get_processor_count()
	return maxi(1, cores - maxi(2, cores / 4))


func cancel() -> void:
	if _export_job and _export_job.worker_task_id >= 0:
		_export_job.cancel()
		_export_job.wait_for_worker()
	_finish_export()


func abandon() -> void:
	if _export_job:
		_export_job.cancel()
	_finish_export()


func export_gltf(path: String, center_origin := true, tag_index := -1, overrides := {}) -> Error:
	if State.edit_busy() or _export_job:
		return ERR_BUSY
	State.stop()
	var job := ExportJob.new()
	job.thread_budget = interactive_thread_budget()
	job.center_origin = center_origin
	job.smooth_normals = bool(overrides.get("smooth_normals", State.document.smooth_normals))
	job.unlit = bool(overrides.get("unlit", false))
	job.textured = bool(overrides.get("textured", State.document.export_settings.get("textured", false)))
	var selected_tag := State.document.get_tag(tag_index)
	var first := selected_tag.from if selected_tag else 0
	var last := selected_tag.to if selected_tag else State.get_frame_count() - 1
	for index in range(first, last + 1):
		job.frames.append(State.get_voxel_frame(index).copy_frame())
	for index in State.document.tags.size():
		if selected_tag and index != tag_index:
			continue
		var tag: AnimationTag = State.document.tags[index].duplicate()
		tag.from -= first
		tag.to -= first
		job.tags.append(tag)
	_export_job = job
	_export_operation_id = State.begin_operation("Exporting", -1, true, host, cancel)
	var operation_id := _export_operation_id
	job.worker_task_id = WorkerThreadPool.add_task(job.run, false, "glTF export meshes")
	while job.worker_task_id >= 0 and not WorkerThreadPool.is_task_completed(job.worker_task_id):
		if not State.has_operation(operation_id):
			job.cancel()
		var progress := job.progress()
		State.update_operation(_export_operation_id, progress[1], progress[2], progress[0])
		await State.get_tree().process_frame
	if job.worker_task_id < 0:
		return ERR_UNAVAILABLE
	job.wait_for_worker()
	if _export_job != job:
		return ERR_UNAVAILABLE
	if not is_instance_valid(host) or not host.is_inside_tree() or not State.has_operation(operation_id):
		_finish_export()
		return ERR_UNAVAILABLE
	if job.error != OK:
		var error: Error = job.error
		_finish_export()
		push_error("LVE: export failed with error %d; the texture atlas limit is %d" % [error, job.ATLAS.MAX_SIZE])
		return error
	_export_root = Node3D.new()
	_export_root.name = "LVE"
	var slice_started_us := Time.get_ticks_usec()
	for frame_index in job.frames.size():
		State.update_operation(_export_operation_id, frame_index, job.frames.size(), "Preparing glTF scene")
		var frame_node: Node3D
		var arrays := job.frame_surfaces[frame_index]
		if not arrays[Mesh.ARRAY_VERTEX].is_empty():
			var material: StandardMaterial3D = job.shared_material
			if job.unlit:
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			var frame_mesh := ArrayMesh.new()
			frame_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			frame_mesh.surface_set_material(0, material)
			var mesh_instance := MeshInstance3D.new()
			mesh_instance.mesh = frame_mesh
			frame_node = mesh_instance
		else:
			frame_node = Node3D.new()
		frame_node.name = "Frame_%d" % frame_index
		if frame_index != 0:
			frame_node.scale = Vector3.ONE * 0.000001
		_export_root.add_child(frame_node)
		frame_node.owner = _export_root
		if Time.get_ticks_usec() - slice_started_us >= State.WORK_SLICE_US:
			await State.get_tree().process_frame
			if _export_job != job:
				return ERR_UNAVAILABLE
			if not is_instance_valid(host) or not host.is_inside_tree() or not State.has_operation(operation_id):
				_finish_export()
				return ERR_UNAVAILABLE
			slice_started_us = Time.get_ticks_usec()
	var player := AnimationPlayer.new()
	player.name = "AnimationPlayer"
	_export_root.add_child(player)
	player.owner = _export_root
	var library := AnimationLibrary.new()
	player.add_animation_library("", library)
	for tag in job.tags:
		_add_export_clip(library, tag.name, _tag_sequence(tag), job.frames, tag.repeats == 0)
	State.update_operation(_export_operation_id, 0, -1, "Writing glTF")
	var gltf_document := GLTFDocument.new()
	gltf_document.root_node_mode = GLTFDocument.ROOT_NODE_MODE_KEEP_ROOT
	var gltf_state := GLTFState.new()
	var error := gltf_document.append_from_scene(_export_root, gltf_state)
	if error == OK:
		error = gltf_document.write_to_filesystem(gltf_state, path)
	_finish_export()
	if error != OK:
		push_error("LVE: glTF export failed: %s" % error_string(error))
	return error


func _finish_export() -> void:
	_export_job = null
	State.finish_operation(_export_operation_id)
	_export_operation_id = 0
	if is_instance_valid(_export_root):
		_export_root.free()
	_export_root = null


func _tag_sequence(tag: AnimationTag) -> Array[int]:
	var cycle: Array[int] = []
	if tag.loop_mode in [AnimationTag.LoopMode.REVERSE, AnimationTag.LoopMode.PING_PONG_REVERSE]:
		for frame_index in range(tag.to, tag.from - 1, -1):
			cycle.append(frame_index)
		if tag.loop_mode == AnimationTag.LoopMode.PING_PONG_REVERSE:
			for frame_index in range(tag.from + 1, tag.to):
				cycle.append(frame_index)
	else:
		for frame_index in range(tag.from, tag.to + 1):
			cycle.append(frame_index)
		if tag.loop_mode == AnimationTag.LoopMode.PING_PONG:
			for frame_index in range(tag.to - 1, tag.from, -1):
				cycle.append(frame_index)
	var sequence: Array[int] = []
	for _repeat in maxi(tag.repeats, 1):
		sequence.append_array(cycle)
	if tag.loop_mode == AnimationTag.LoopMode.PING_PONG and tag.repeats > 0 and tag.from != tag.to:
		sequence.append(tag.from)
	elif tag.loop_mode == AnimationTag.LoopMode.PING_PONG_REVERSE and tag.repeats > 0 and tag.from != tag.to:
		sequence.append(tag.to)
	return sequence


func _add_export_clip(library: AnimationLibrary, clip_name: String, sequence: Array[int], frames: Array[VoxelFrame], looping: bool) -> void:
	var animation := Animation.new()
	animation.loop_mode = Animation.LOOP_LINEAR if looping else Animation.LOOP_NONE
	for frame_index in frames.size():
		var track := animation.add_track(Animation.TYPE_SCALE_3D)
		animation.track_set_path(track, NodePath("Frame_%d:scale" % frame_index))
		animation.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
		animation.track_set_interpolation_loop_wrap(track, false)
		animation.scale_track_insert_key(track, 0.0, Vector3.ONE if frame_index == sequence[0] else Vector3.ZERO)
	var time := 0.0
	for step_index in sequence.size():
		var frame_index := sequence[step_index]
		time += maxf(frames[frame_index].delay_ms, 1.0) / 1000.0
		if step_index + 1 < sequence.size():
			var next_frame := sequence[step_index + 1]
			if next_frame != frame_index:
				animation.scale_track_insert_key(frame_index, time, Vector3.ZERO)
				animation.scale_track_insert_key(next_frame, time, Vector3.ONE)
	animation.length = time
	for frame_index in frames.size():
		animation.scale_track_insert_key(frame_index, time, Vector3.ONE if frame_index == sequence.back() else Vector3.ZERO)
	var name_base := clip_name
	for character in ["/", ":", "[", "]", "."]:
		name_base = name_base.replace(character, "_")
	if name_base.is_empty() or name_base == "RESET":
		name_base = "Animation"
	if not looping:
		var lower_name := name_base.to_lower()
		if lower_name.begins_with("loop") or lower_name.begins_with("cycle"):
			name_base = "Clip_" + name_base
		if lower_name.ends_with("loop") or lower_name.ends_with("cycle"):
			name_base += "_once"
	var loop_suffix := "_loop" if looping else ""
	var name_candidate := name_base + loop_suffix
	var suffix := 2
	while library.has_animation(name_candidate):
		name_candidate = "%s_%d%s" % [name_base, suffix, loop_suffix]
		suffix += 1
	library.add_animation(name_candidate, animation)

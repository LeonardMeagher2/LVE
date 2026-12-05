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
	const MATERIAL_REFERENCE := preload("res://Globals/Rendering/VoxelReferenceMaterials.gd")
	const SIMPLIFIER := preload("res://Globals/Rendering/VoxelMeshSimplifier.gd")
	const FRAME_DIFF := preload("res://Globals/State/Document/VoxelFrameDiff.gd")
	const BLOCKY_DENSITY := 1.0
	const MARCHING_DENSITY := 4.0
	const ATLAS_PADDING := 3
	const STABLE_MARGIN := 1
	const NORMAL_EPSILON := 0.0000000001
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
	var mesh_style := 0
	var frame_diff: VoxelFrameDiff
	var static_cache := {}
	var static_chart_cache := {}
	var chunk_shape_cache := {}
	var chunk_reference_cache := {}
	var blocky_stable_mesh: Array = []
	var blocky_chart_cache := {}
	var blocky_chart_builds := 0
	var blocky_chart_reuses := 0
	var static_mesh_builds := 0
	var static_mesh_reuses := 0
	var profile := false
	var chart_profile := false
	var thread_budget := 0
	var chart_verbose := false
	var profile_us := {}
	var _task_lock := Mutex.new()
	var _profile_lock := Mutex.new()
	var _blocky_task_frame: VoxelFrame
	var _blocky_task_locations: Array = []
	var _blocky_task_results: Dictionary = {}
	var _blocky_task_lock := Mutex.new()
	var point_stability := {}

	func run() -> void:
		MATERIAL_REFERENCE.profile = profile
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
		if textured:
			shared_atlas = ATLAS.new()
			shared_atlas.profile = profile
			shared_atlas.thread_budget = thread_budget
			shared_atlas.padding = ATLAS_PADDING if mesh_style == 1 and smooth_normals else 1
			shared_atlas.compress_uniform = mesh_style == 0
		var completed := 0
		var min_position := Vector3(INF, INF, INF)
		var max_position := Vector3(-INF, -INF, -INF)
		var vertex_count := 0
		var pending: Array = []
		for frame_index in frames.size():
			var frame := frames[frame_index]
			if mesh_style == 1:
				pending.append({"frame": frame, "frame_index": frame_index, "entries": _marching_entries(frame, frame_index == 0)})
				completed += frame.chunks.size()
				continue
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
			if textured:
				for position: Vector3 in blocky_mesh[Mesh.ARRAY_VERTEX]:
					min_position = min_position.min(position)
					max_position = max_position.max(position)
				frame_surfaces.append(blocky_mesh)
			else:
				var welded := _weld_frame(blocky_mesh, frame_index, true)
				if welded.is_empty():
					error = ERR_UNAVAILABLE
					return
				var simplified := _simplify_blocky(welded, frame_index)
				if simplified.is_empty():
					error = ERR_UNAVAILABLE
					return
				var final_mesh := _weld_frame(simplified, frame_index, true)
				if final_mesh.is_empty():
					error = ERR_UNAVAILABLE
					return
				for position: Vector3 in final_mesh[Mesh.ARRAY_VERTEX]:
					min_position = min_position.min(position)
					max_position = max_position.max(position)
				frame_surfaces.append(final_mesh)
				vertex_count += final_mesh[Mesh.ARRAY_VERTEX].size()
			completed += frame.chunks.size()
		if not pending.is_empty():
			_build_marching_chunks(pending)
			for payload: Dictionary in pending:
				_prepare_marching_frame(payload)
				if error != OK:
					return
			_simplify_pending_frames(pending)
			for payload: Dictionary in pending:
				_merge_marching_frame(payload)
				if error != OK:
					return
			if textured:
				for payload: Dictionary in pending:
					_prepare_chart_frame(payload)
					if error != OK:
						return
				_bake_chart_frames(pending)
				for payload: Dictionary in pending:
					var bounds := _commit_chart_frame(payload)
					if error != OK:
						return
					min_position = min_position.min(bounds[0])
					max_position = max_position.max(bounds[1])
					vertex_count += bounds[2]
			else:
				for payload: Dictionary in pending:
					var arrays := _untextured_marching_arrays(payload)
					for position: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
						min_position = min_position.min(position)
						max_position = max_position.max(position)
					frame_surfaces.append(arrays)
					vertex_count += arrays[Mesh.ARRAY_VERTEX].size()
			pending = []
		checkpoint(completed)
		if textured:
			for frame_index in frame_surfaces.size():
				if mesh_style == 1:
					continue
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
				shared_material = _create_export_material(shared_atlas, BaseMaterial3D.TEXTURE_FILTER_LINEAR if mesh_style == 1 and smooth_normals else BaseMaterial3D.TEXTURE_FILTER_NEAREST)
		else:
			shared_material = _create_vertex_color_material()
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
			for key in ["diff", "raw", "blocky", "weld", "split", "static", "dynamic", "combine", "reference", "blocky_weld", "blocky_project", "blocky_chart", "chart", "bake", "uv"]:
				parts.append("%s_ms=%d" % [key, int(profile_us.get(key, 0)) / 1000])
			print("MEASURE export_profile: %s" % ", ".join(parts))

	func _task_count(elements: int) -> int:
		if thread_budget <= 0:
			return -1
		return clampi(elements, 1, thread_budget)

	func _profile_add(key: String, started: int) -> void:
		if not profile:
			return
		var elapsed := Time.get_ticks_usec() - started
		_profile_lock.lock()
		profile_us[key] = int(profile_us.get(key, 0)) + elapsed
		_profile_lock.unlock()
		print("MEASURE export_stage: %s_ms=%d" % [key, elapsed / 1000])

	func _simplify_pending_frames(pending: Array) -> void:
		if profile:
			for payload: Dictionary in pending:
				var input: Array = payload["dynamic_input"]
				print("MEASURE dynamic_key: index=%d hash=%d vertices=%d triangles=%d" % [payload["frame_index"], hash(_stable_key(input[0], input[4])), input[0].size(), input[4].size() / 3])
		var started := Time.get_ticks_usec()
		if pending.size() > 1:
			var group := WorkerThreadPool.add_group_task(_simplify_pending_task.bind(pending), pending.size(), _task_count(pending.size()), true, "simplify frames")
			WorkerThreadPool.wait_for_group_task_completion(group)
		else:
			for index in pending.size():
				_simplify_pending_task(index, pending)
		_profile_add("dynamic", started)


	func _simplify_pending_task(index: int, pending: Array) -> void:
		var payload: Dictionary = pending[index]
		var started := Time.get_ticks_usec() if profile else 0
		var simplified := _simplify_marching(payload["dynamic_input"])
		if profile:
			print("MEASURE simplify_task: index=%d ms=%d" % [payload["frame_index"], (Time.get_ticks_usec() - started) / 1000])
		_task_lock.lock()
		payload["dynamic"] = simplified
		_task_lock.unlock()


	func _marching_entries(frame: VoxelFrame, first_frame: bool) -> Array:
		var entries: Array = []
		for chunk_location: Vector3i in frame.chunks.keys():
			if not first_frame and frame_diff != null and frame_diff.is_chunk_stable(chunk_location):
				continue
			entries.append([chunk_location, true, true])
		return entries


	func _build_marching_chunks(pending: Array) -> void:
		var work: Array = []
		for payload: Dictionary in pending:
			var entries: Array = payload["entries"]
			payload["results"] = {}
			for index in entries.size():
				work.append([payload, index])
		var started := Time.get_ticks_usec()
		if work.size() > 1:
			var group := WorkerThreadPool.add_group_task(_build_marching_chunk.bind(work), work.size(), _task_count(work.size()), true, "export chunks")
			WorkerThreadPool.wait_for_group_task_completion(group)
		else:
			for index in work.size():
				_build_marching_chunk(index, work)
		_profile_add("raw", started)


	func _build_marching_chunk(index: int, work: Array) -> void:
		var item: Array = work[index]
		var payload: Dictionary = item[0]
		var entry_index: int = item[1]
		var frame: VoxelFrame = payload["frame"]
		var entry: Array = payload["entries"][entry_index]
		var location: Vector3i = entry[0]
		var started := Time.get_ticks_usec() if profile else 0
		var shape: Array = _build_chunk_shape(frame, location) if entry[1] else chunk_shape_cache[location]
		var shape_us := Time.get_ticks_usec() - started if profile else 0
		var reference_started := Time.get_ticks_usec() if profile else 0
		var reference: Array = _build_chunk_reference(frame, location, Vector3(location * VoxelFrame.CHUNK_SIZE)) if entry[2] else chunk_reference_cache[location]
		var reference_us := Time.get_ticks_usec() - reference_started if profile else 0
		_task_lock.lock()
		payload["results"][entry_index] = [shape, reference, shape_us, reference_us]
		_task_lock.unlock()


	func _prepare_marching_frame(payload: Dictionary) -> void:
		var frame: VoxelFrame = payload["frame"]
		var frame_index: int = payload["frame_index"]
		var entries: Array = payload["entries"]
		var results: Dictionary = payload["results"]
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var vertex_materials := PackedInt32Array()
		var reference_positions := PackedVector3Array()
		var reference_indices := PackedInt32Array()
		var reference_values := PackedFloat32Array()
		var completed := 0
		var assemble_started := Time.get_ticks_usec()
		var shape_us_total := 0
		var reference_us_total := 0
		var locations: Array = frame.chunks.keys()
		var built := {}
		for index in entries.size():
			built[entries[index][0]] = results[index]
		for chunk_location: Vector3i in locations:
			if not checkpoint(completed):
				error = ERR_UNAVAILABLE
				return
			var origin := Vector3(chunk_location * VoxelFrame.CHUNK_SIZE)
			var chunk_stable: bool = frame_diff != null and frame_diff.is_chunk_stable(chunk_location)
			var pair: Array = built.get(chunk_location, [])
			var shape: Array
			var reference: Array
			if pair.is_empty():
				shape = chunk_shape_cache.get(chunk_location, []) as Array
				reference = chunk_reference_cache.get(chunk_location, []) as Array
				if shape.is_empty() or reference.is_empty():
					error = ERR_UNAVAILABLE
					return
			else:
				shape = pair[0] as Array
				reference = pair[1] as Array
				if pair.size() > 3:
					shape_us_total += int(pair[2])
					reference_us_total += int(pair[3])
				if chunk_stable:
					chunk_shape_cache[chunk_location] = shape
					chunk_reference_cache[chunk_location] = reference
			var source_positions: PackedVector3Array = shape[0]
			if not source_positions.is_empty():
				var first_vertex := positions.size()
				for position: Vector3 in source_positions:
					positions.append(position + origin)
				normals.append_array(shape[1])
				colors.append_array(shape[2])
				var source_indices: PackedInt32Array = shape[3]
				for triangle_index: int in source_indices:
					indices.append(first_vertex + triangle_index)
			var chunk_positions: PackedVector3Array = reference[0]
			var chunk_indices: PackedInt32Array = reference[1]
			var chunk_values: PackedFloat32Array = reference[2]
			var first_reference := reference_positions.size()
			reference_positions.append_array(chunk_positions)
			for triangle_index: int in chunk_indices:
				reference_indices.append(first_reference + triangle_index)
			reference_values.append_array(chunk_values)
			completed += 1
			if profile and completed % 16 == 0:
				print("MEASURE export_raw: chunks=%d" % completed)
		_profile_add("raw_assemble", assemble_started)
		if profile:
			print("MEASURE export_chunks: shape_ms=%d reference_ms=%d chunks=%d" % [shape_us_total / 1000, reference_us_total / 1000, completed])
		vertex_materials.resize(positions.size())
		if indices.is_empty():
			return
		var weld_started := Time.get_ticks_usec()
		var welded := _weld_marching(positions, normals, colors, vertex_materials, indices)
		_profile_add("weld", weld_started)
		if welded.is_empty():
			error = ERR_UNAVAILABLE
			return
		positions = welded[0]
		normals = welded[1]
		colors = welded[2]
		vertex_materials = welded[3]
		indices = welded[4]
		payload["full_normals"] = _weld_normals(positions, normals) if smooth_normals and frame_diff != null else {}
		payload["reference_positions"] = reference_positions
		payload["reference_indices"] = reference_indices
		payload["reference_values"] = reference_values
		if frame_diff != null:
			var split_started := Time.get_ticks_usec()
			var split := _split_marching(positions, normals, colors, vertex_materials, indices)
			_profile_add("split", split_started)
			payload["split"] = split
			payload["dynamic_input"] = split[1]
			return
		payload["split"] = []
		payload["dynamic_input"] = [positions, normals, colors, vertex_materials, indices]


	func _merge_marching_frame(payload: Dictionary) -> void:
		var frame_index: int = payload["frame_index"]
		var split: Array = payload["split"]
		var dynamic_mesh: Array = payload["dynamic"]
		var reference_positions: PackedVector3Array = payload["reference_positions"]
		var positions: PackedVector3Array = dynamic_mesh[0]
		var normals: PackedVector3Array = dynamic_mesh[1]
		var colors: PackedColorArray = dynamic_mesh[2]
		var indices: PackedInt32Array = dynamic_mesh[4]
		var stable_triangles := PackedByteArray()
		var static_mesh: Array = []
		payload["use_cached_charts"] = false
		if frame_diff != null:
			var static_started := Time.get_ticks_usec()
			static_mesh = _stable_marching(split[0], frame_index)
			_profile_add("static", static_started)
			payload["use_cached_charts"] = not static_chart_cache.is_empty() and static_chart_cache.get("key") == static_cache.get("key")
			var combine_started := Time.get_ticks_usec()
			var combined := _combine_marching(static_mesh, dynamic_mesh)
			_profile_add("combine", combine_started)
			positions = combined[0]
			normals = combined[1]
			colors = combined[2]
			indices = combined[4]
			stable_triangles = combined[5]
		var reference_started := Time.get_ticks_usec()
		var material_reference = null
		if textured and not reference_positions.is_empty():
			material_reference = MATERIAL_REFERENCE.new()
			material_reference.build(reference_positions, payload["reference_indices"], payload["reference_values"])
			MATERIAL_REFERENCE.material_at_calls = 0
		_profile_add("reference", reference_started)
		var min_position := Vector3(INF, INF, INF)
		var max_position := Vector3(-INF, -INF, -INF)
		for position: Vector3 in positions:
			min_position = min_position.min(position)
			max_position = max_position.max(position)
		payload["positions"] = positions
		payload["normals"] = normals
		payload["colors"] = colors
		payload["indices"] = indices
		payload["stable_triangles"] = stable_triangles
		payload["material_reference"] = material_reference
		payload["static_triangles"] = static_mesh[4].size() / 3 if not static_mesh.is_empty() else 0
		payload["min"] = min_position
		payload["max"] = max_position


	func _prepare_chart_frame(payload: Dictionary) -> void:
		if payload["use_cached_charts"]:
			return
		CHART.set_profile(profile and chart_profile, chart_verbose)
		var job := CHART.prepare_job(payload["positions"], payload["normals"], payload["indices"], PackedInt32Array(), PackedFloat32Array(), payload["frame"], checkpoint, MARCHING_DENSITY, smooth_normals, payload["material_reference"], payload["stable_triangles"], {}, thread_budget)
		if job.is_empty():
			error = ERR_UNAVAILABLE
			return
		payload["chart_job"] = job


	func _bake_chart_frames(pending: Array) -> void:
		var work: Array = []
		var jobs: Array = []
		for payload: Dictionary in pending:
			if not payload.has("chart_job"):
				continue
			var job: Dictionary = payload["chart_job"]
			jobs.append(job)
			for index in job["charts"].size():
				work.append([jobs.size() - 1, index])
		if work.is_empty():
			return
		var started := Time.get_ticks_usec()
		if work.size() > 1:
			var group := WorkerThreadPool.add_group_task(_bake_chart_work.bind(jobs, work), work.size(), _task_count(work.size()), true, "bake charts")
			WorkerThreadPool.wait_for_group_task_completion(group)
		else:
			_bake_chart_work(0, jobs, work)
		_profile_add("chart", started)


	func _bake_chart_work(index: int, jobs: Array, work: Array) -> void:
		var item: Array = work[index]
		CHART.bake_chart_at(item[1], jobs[item[0]])


	func _commit_chart_frame(payload: Dictionary) -> Array:
		var chart_started := Time.get_ticks_usec()
		var baked: Array = []
		if payload["use_cached_charts"]:
			var dynamic_mesh: Array = payload["dynamic"]
			var dynamic_baked: Array = []
			var dynamic_indices: PackedInt32Array = dynamic_mesh[4]
			if not dynamic_indices.is_empty():
				var dynamic_positions: PackedVector3Array = dynamic_mesh[0]
				var dynamic_normals: PackedVector3Array = dynamic_mesh[1]
				dynamic_baked = CHART.build(dynamic_positions, dynamic_normals, dynamic_indices, PackedInt32Array(), PackedFloat32Array(), payload["frame"], shared_atlas, checkpoint, MARCHING_DENSITY, smooth_normals, payload["material_reference"], PackedByteArray(), {}, thread_budget)
			baked = _combine_chart_arrays(static_chart_cache, dynamic_baked)
		else:
			baked = CHART.commit_job(payload["chart_job"], shared_atlas, checkpoint)
			if not baked.is_empty() and frame_diff != null:
				_cache_static_charts(baked, int(payload["static_triangles"]))
		_profile_add("chart_commit", chart_started)
		if profile:
			print("MEASURE reference_queries: calls=%d" % MATERIAL_REFERENCE.material_at_calls)
		if baked.is_empty():
			error = ERR_UNAVAILABLE
			return [Vector3.ZERO, Vector3.ZERO, 0]
		if smooth_normals and frame_diff != null:
			_apply_normals(baked, payload["full_normals"])
		frame_surfaces.append(baked)
		return [payload["min"], payload["max"], baked[Mesh.ARRAY_VERTEX].size()]


	func _weld_normals(positions: PackedVector3Array, normals: PackedVector3Array) -> Dictionary:
		var result := {}
		for vertex in positions.size():
			result[_position_key(positions[vertex])] = normals[vertex]
		return result


	func _apply_normals(arrays: Array, values: Dictionary) -> void:
		if values.is_empty():
			return
		var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		if normals.size() != positions.size():
			return
		for vertex in positions.size():
			var normal: Variant = values.get(_position_key(positions[vertex]))
			if normal is Vector3:
				normals[vertex] = normal
		arrays[Mesh.ARRAY_NORMAL] = normals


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


	func _is_point_stable(point: Vector3) -> bool:
		var key := Vector3i(floori(point.x), floori(point.y), floori(point.z))
		if point_stability.has(key):
			return point_stability[key]
		var stable := frame_diff.is_point_stable(point, STABLE_MARGIN)
		point_stability[key] = stable
		return stable


	func _split_marching(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, vertex_materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
		var static_vertices := PackedByteArray()
		static_vertices.resize(positions.size())
		for vertex in positions.size():
			static_vertices[vertex] = 1 if _is_point_stable(positions[vertex]) else 0
		var static_indices := PackedInt32Array()
		var dynamic_indices := PackedInt32Array()
		for triangle in indices.size() / 3:
			var first := indices[triangle * 3]
			var second := indices[triangle * 3 + 1]
			var third := indices[triangle * 3 + 2]
			if static_vertices[first] != 0 and static_vertices[second] != 0 and static_vertices[third] != 0:
				static_indices.append(first)
				static_indices.append(second)
				static_indices.append(third)
			else:
				dynamic_indices.append(first)
				dynamic_indices.append(second)
				dynamic_indices.append(third)
		var static_mesh := _subset_marching(positions, normals, colors, vertex_materials, static_indices)
		var dynamic_mesh := _subset_marching(positions, normals, colors, vertex_materials, dynamic_indices)
		static_mesh[1] = _rebuild_marching_normals(static_mesh[0], static_mesh[4])
		dynamic_mesh[1] = _rebuild_marching_normals(dynamic_mesh[0], dynamic_mesh[4])
		return [static_mesh, dynamic_mesh]


	func _subset_marching(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, vertex_materials: PackedInt32Array, source_indices: PackedInt32Array) -> Array:
		var remap := PackedInt32Array()
		remap.resize(positions.size())
		remap.fill(-1)
		var out_positions := PackedVector3Array()
		var out_normals := PackedVector3Array()
		var out_colors := PackedColorArray()
		var out_materials := PackedInt32Array()
		var out_indices := PackedInt32Array()
		for source: int in source_indices:
			var target := remap[source]
			if target < 0:
				target = out_positions.size()
				remap[source] = target
				out_positions.append(positions[source])
				out_normals.append(normals[source])
				out_colors.append(colors[source])
				out_materials.append(vertex_materials[source])
			out_indices.append(target)
		return [out_positions, out_normals, out_colors, out_materials, out_indices]


	func _rebuild_marching_normals(positions: PackedVector3Array, indices: PackedInt32Array) -> PackedVector3Array:
		var result := PackedVector3Array()
		result.resize(positions.size())
		result.fill(Vector3.UP)
		if indices.is_empty():
			return result
		if smooth_normals:
			var sums := {}
			for triangle in indices.size() / 3:
				var first := positions[indices[triangle * 3]]
				var second := positions[indices[triangle * 3 + 1]]
				var third := positions[indices[triangle * 3 + 2]]
				var winding := (second - first).cross(third - first)
				if winding.length_squared() <= NORMAL_EPSILON:
					continue
				var normal := -winding.normalized() * (winding.length() * 0.5)
				for corner in 3:
					var key := _position_key(positions[indices[triangle * 3 + corner]])
					sums[key] = sums.get(key, Vector3.ZERO) + normal
			for vertex in positions.size():
				var key := _position_key(positions[vertex])
				var normal: Vector3 = sums.get(key, Vector3.ZERO)
				result[vertex] = normal.normalized() if normal.length_squared() > NORMAL_EPSILON else Vector3.UP
			return result
		for triangle in indices.size() / 3:
			var first := positions[indices[triangle * 3]]
			var second := positions[indices[triangle * 3 + 1]]
			var third := positions[indices[triangle * 3 + 2]]
			var winding := (second - first).cross(third - first)
			if winding.length_squared() <= NORMAL_EPSILON:
				continue
			var normal := -winding.normalized()
			result[indices[triangle * 3]] = normal
			result[indices[triangle * 3 + 1]] = normal
			result[indices[triangle * 3 + 2]] = normal
		return result


	func _position_key(position: Vector3) -> Vector3i:
		return Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))


	func _stable_marching(mesh: Array, frame_index: int) -> Array:
		var key := _stable_key(mesh[0], mesh[4])
		if not static_cache.is_empty():
			if static_cache.get("key") == key:
				static_mesh_reuses += 1
				return static_cache["mesh"]
			push_warning("LVE: the static export surface changed at frame %d" % frame_index)
			static_chart_cache.clear()
			static_mesh_builds += 1
			return _simplify_marching(mesh)
		var simplified := _simplify_marching(mesh)
		static_cache = {"key": key, "mesh": simplified}
		static_mesh_builds += 1
		return simplified


	func _stable_key(positions: PackedVector3Array, indices: PackedInt32Array) -> Array:
		var hashes := PackedInt64Array()
		hashes.resize(positions.size())
		for vertex in positions.size():
			hashes[vertex] = hash(_position_key(positions[vertex]))
		hashes.sort()
		return [indices.size() / 3, hashes]


	func _simplify_marching(mesh: Array) -> Array:
		var positions: PackedVector3Array = mesh[0]
		var normals: PackedVector3Array = mesh[1]
		var colors: PackedColorArray = mesh[2]
		var vertex_materials: PackedInt32Array = mesh[3]
		var indices: PackedInt32Array = mesh[4]
		if not smooth_normals or indices.is_empty():
			return [positions, normals, colors, vertex_materials, indices]
		var simplifier := SIMPLIFIER.new()
		simplifier.dissolve_link_limit = 64
		simplifier.dissolve_crease_degrees = 5.0
		simplifier.dissolve_normal_degrees = 5.0
		var fill := colors
		if fill.size() != positions.size():
			fill = PackedColorArray()
			fill.resize(positions.size())
			fill.fill(Color.WHITE)
		var simplify_started := Time.get_ticks_usec()
		var dissolved := simplifier.dissolve_surface(positions, normals, colors if colors.size() == positions.size() else fill, vertex_materials, indices)
		_profile_add("simplify_dissolve", simplify_started)
		if dissolved.size() == 5:
			positions = dissolved[0]
			normals = dissolved[1]
			colors = dissolved[2]
			indices = dissolved[3]
			vertex_materials = dissolved[4]
		simplify_started = Time.get_ticks_usec()
		var planar := simplifier.merge_planar_regions(positions, normals, colors, vertex_materials, indices, 5.0, 0.2)
		_profile_add("simplify_planar", simplify_started)
		if planar.size() == 5:
			positions = planar[0]
			normals = planar[1]
			colors = planar[2]
			indices = planar[3]
			vertex_materials = planar[4]
		simplify_started = Time.get_ticks_usec()
		var cleaned := simplifier.dissolve_surface(positions, normals, colors, vertex_materials, indices)
		_profile_add("simplify_clean", simplify_started)
		if cleaned.size() == 5:
			positions = cleaned[0]
			normals = cleaned[1]
			colors = cleaned[2]
			indices = cleaned[3]
			vertex_materials = cleaned[4]
		simplify_started = Time.get_ticks_usec()
		var straight := simplifier.dissolve_collinear(positions, normals, colors, vertex_materials, indices, 12)
		_profile_add("simplify_straight", simplify_started)
		if straight.size() == 5:
			positions = straight[0]
			normals = straight[1]
			colors = straight[2]
			indices = straight[3]
			vertex_materials = straight[4]
		simplify_started = Time.get_ticks_usec()
		var coplanar := simplifier.dissolve_coplanar(positions, normals, colors, vertex_materials, indices, 1.0, 8)
		_profile_add("simplify_coplanar", simplify_started)
		if coplanar.size() == 5:
			positions = coplanar[0]
			normals = coplanar[1]
			colors = coplanar[2]
			indices = coplanar[3]
			vertex_materials = coplanar[4]
		simplify_started = Time.get_ticks_usec()
		var straight_again := simplifier.dissolve_collinear(positions, normals, colors, vertex_materials, indices, 12)
		_profile_add("simplify_straight2", simplify_started)
		if straight_again.size() == 5:
			positions = straight_again[0]
			normals = straight_again[1]
			colors = straight_again[2]
			indices = straight_again[3]
			vertex_materials = straight_again[4]
		return [positions, normals, colors, vertex_materials, indices]


	func _combine_marching(static_mesh: Array, dynamic_mesh: Array) -> Array:
		var static_positions: PackedVector3Array = static_mesh[0]
		var dynamic_positions: PackedVector3Array = dynamic_mesh[0]
		var positions := static_positions.duplicate()
		positions.append_array(dynamic_positions)
		var static_normals: PackedVector3Array = static_mesh[1]
		var dynamic_normals: PackedVector3Array = dynamic_mesh[1]
		var normals := static_normals.duplicate()
		normals.append_array(dynamic_normals)
		var static_colors: PackedColorArray = static_mesh[2]
		var dynamic_colors: PackedColorArray = dynamic_mesh[2]
		var colors := static_colors.duplicate()
		colors.append_array(dynamic_colors)
		var static_materials: PackedInt32Array = static_mesh[3]
		var dynamic_materials: PackedInt32Array = dynamic_mesh[3]
		var vertex_materials := static_materials.duplicate()
		vertex_materials.append_array(dynamic_materials)
		var static_indices: PackedInt32Array = static_mesh[4]
		var dynamic_indices: PackedInt32Array = dynamic_mesh[4]
		var indices := static_indices.duplicate()
		var offset := static_positions.size()
		for index: int in dynamic_indices:
			indices.append(offset + index)
		var static_triangles := static_indices.size() / 3
		var total_triangles := static_triangles + dynamic_indices.size() / 3
		var stable := PackedByteArray()
		stable.resize(total_triangles)
		stable.fill(1)
		for triangle in range(static_triangles, total_triangles):
			stable[triangle] = 0
		return [positions, normals, colors, vertex_materials, indices, stable]


	func _cache_static_charts(baked: Array, static_triangles: int) -> void:
		var indices: PackedInt32Array = baked[Mesh.ARRAY_INDEX]
		var static_index_count := mini(static_triangles * 3, indices.size())
		var uv_vertex_count := 0
		for index in range(static_index_count):
			uv_vertex_count = maxi(uv_vertex_count, indices[index] + 1)
		var positions: PackedVector3Array = baked[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = baked[Mesh.ARRAY_NORMAL]
		var uvs: PackedInt32Array = baked[Mesh.ARRAY_TEX_UV]
		var local_uvs: PackedVector2Array = baked[Mesh.ARRAY_TEX_UV2]
		static_chart_cache = {
			"key": static_cache.get("key"),
			"uv_vertices": uv_vertex_count,
			"positions": positions.slice(0, uv_vertex_count),
			"normals": normals.slice(0, uv_vertex_count),
			"indices": indices.slice(0, static_index_count),
			"uvs": uvs.slice(0, uv_vertex_count),
			"local": local_uvs.slice(0, uv_vertex_count),
		}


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


	func _create_export_material(atlas: RefCounted, filter: BaseMaterial3D.TextureFilter) -> StandardMaterial3D:
		var material: StandardMaterial3D = atlas.create_material(null, filter)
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
		var baked: Array = CHART.build(geometry[Mesh.ARRAY_VERTEX], geometry[Mesh.ARRAY_NORMAL], geometry[Mesh.ARRAY_INDEX], PackedInt32Array(), PackedFloat32Array(), frame, shared_atlas, checkpoint, BLOCKY_DENSITY, smooth_normals, null, PackedByteArray(), surface.cell_materials, thread_budget)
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


	func _build_chunk_shape(frame: VoxelFrame, chunk_location: Vector3i) -> Array:
		var mesh_job := VoxelMarchingMeshBuilder.new()
		mesh_job.profile = profile
		mesh_job.source_frame = frame
		mesh_job.chunk_location = chunk_location
		mesh_job.smooth_normals = smooth_normals
		mesh_job.skip_atlas = true
		mesh_job.dissolve = VoxelMarchingMeshBuilder.Dissolve.OFF
		mesh_job.uniform_material = true
		mesh_job.run()
		if profile:
			print("MEASURE chunk_shape: sample=%d cells=%d" % [mesh_job.sample_us, mesh_job.cells_us])
		var positions: PackedVector3Array = mesh_job.surface_arrays[Mesh.ARRAY_VERTEX]
		var normals: PackedVector3Array = mesh_job.surface_arrays[Mesh.ARRAY_NORMAL]
		var source_colors: PackedColorArray = mesh_job.surface_arrays[Mesh.ARRAY_COLOR]
		var colors := PackedColorArray()
		colors.resize(source_colors.size())
		for color_index in colors.size():
			colors[color_index] = source_colors[color_index].srgb_to_linear()
		var indices: PackedInt32Array = mesh_job.surface_arrays[Mesh.ARRAY_INDEX]
		return [positions, normals, colors, indices]


	func _build_chunk_reference(frame: VoxelFrame, chunk_location: Vector3i, origin: Vector3) -> Array:
		var reference_job := VoxelMarchingMeshBuilder.new()
		reference_job.profile = profile
		reference_job.source_frame = frame
		reference_job.chunk_location = chunk_location
		reference_job.skip_atlas = true
		reference_job.raw_normals = true
		reference_job.dissolve = VoxelMarchingMeshBuilder.Dissolve.OFF
		reference_job.run()
		if profile:
			print("MEASURE chunk_reference: sample=%d cells=%d" % [reference_job.sample_us, reference_job.cells_us])
		var source_positions: PackedVector3Array = reference_job.surface_arrays[Mesh.ARRAY_VERTEX]
		var material_ids := reference_job.vertex_materials
		if source_positions.is_empty() or material_ids.size() != source_positions.size():
			return [PackedVector3Array(), PackedInt32Array(), PackedFloat32Array()]
		var positions := PackedVector3Array()
		positions.resize(source_positions.size())
		for vertex in source_positions.size():
			positions[vertex] = source_positions[vertex] + origin
		var reference_indices: PackedInt32Array = reference_job.surface_arrays[Mesh.ARRAY_INDEX]
		var material_table := reference_job.material_table
		var stride := VoxelFrame.MATERIAL_STRIDE
		var values := PackedFloat32Array()
		values.resize(material_ids.size() * stride)
		for vertex in material_ids.size():
			var base := material_ids[vertex] * stride
			for component in stride:
				values[vertex * stride + component] = material_table[base + component]
		return [positions, reference_indices, values]


	func _weld_marching(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, vertex_materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
		var count := positions.size()
		var vertex_map := PackedInt32Array()
		vertex_map.resize(count)
		var merged_positions := PackedVector3Array()
		var merged_normals := PackedVector3Array()
		var merged_colors := PackedColorArray()
		var merged_materials := PackedInt32Array()
		var merged_counts := PackedInt32Array()
		var wants_colours := not colors.is_empty()
		var position_normals := {}
		if smooth_normals:
			for vertex in count:
				var position := positions[vertex]
				var position_key := Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))
				position_normals[position_key] = position_normals.get(position_key, Vector3.ZERO) + normals[vertex]
		var buckets := {}
		stage("Welding frame positions", count)
		for vertex in count:
			if vertex % 2048 == 0 and not checkpoint(vertex):
				return []
			var position := positions[vertex]
			var material := vertex_materials[vertex]
			var key := Vector4i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0), material)
			var target := -1
			if smooth_normals:
				target = buckets.get(key, -1)
			else:
				var normal := normals[vertex]
				var normal_key := Vector3i(roundi(normal.x * 1024.0), roundi(normal.y * 1024.0), roundi(normal.z * 1024.0))
				var by_normal: Dictionary = buckets.get(key, {})
				target = by_normal.get(normal_key, -1)
				if target >= 0:
					vertex_map[vertex] = target
					continue
				by_normal[normal_key] = merged_positions.size()
				buckets[key] = by_normal
				target = -1
			if target < 0:
				vertex_map[vertex] = merged_positions.size()
				merged_positions.append(position)
				merged_normals.append(normals[vertex])
				merged_colors.append(colors[vertex] if wants_colours else Color.WHITE)
				merged_materials.append(material)
				merged_counts.append(1)
				if smooth_normals:
					buckets[key] = merged_positions.size() - 1
				continue
			vertex_map[vertex] = target
			merged_normals[target] = merged_normals[target] + normals[vertex]
			if wants_colours:
				merged_colors[target] = merged_colors[target] + colors[vertex]
			merged_counts[target] += 1
		if smooth_normals:
			for vertex in merged_normals.size():
				var position := merged_positions[vertex]
				var position_key := Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))
				var shared: Vector3 = position_normals.get(position_key, Vector3.ZERO)
				merged_normals[vertex] = shared.normalized() if shared.length_squared() > 0.0000000001 else Vector3.UP
				if wants_colours:
					var divisor := float(maxi(merged_counts[vertex], 1))
					merged_colors[vertex] = merged_colors[vertex] / divisor
		var merged_indices := PackedInt32Array()
		merged_indices.resize(indices.size())
		for index in indices.size():
			merged_indices[index] = vertex_map[indices[index]]
		return [merged_positions, merged_normals, merged_colors, merged_materials, merged_indices]


	func _weld_frame(arrays: Array, frame_index: int, preserve_colors := false) -> Array:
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
			var source_color := source_colors[vertex_index] if source_colors.size() == source_positions.size() else Color.WHITE
			var match_index := _weld_match(positions, normals, colors, buckets, bucket, position, source_normals[vertex_index], source_color, preserve_colors)
			if match_index == -1:
				match_index = positions.size()
				positions.append(position)
				normals.append(source_normals[vertex_index])
				colors.append(source_color)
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


	func _weld_match(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, buckets: Dictionary, bucket: Vector3i, position: Vector3, normal: Vector3, color: Color, match_color: bool) -> int:
		var match_index := _bucket_match(positions, normals, colors, buckets, bucket, position, normal, color, match_color)
		if match_index != -1:
			return match_index
		for x in range(-1, 2):
			for y in range(-1, 2):
				for z in range(-1, 2):
					if x == 0 and y == 0 and z == 0:
						continue
					match_index = _bucket_match(positions, normals, colors, buckets, bucket + Vector3i(x, y, z), position, normal, color, match_color)
					if match_index != -1:
						return match_index
		return -1


	func _bucket_match(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, buckets: Dictionary, key: Vector3i, position: Vector3, normal: Vector3, color: Color, match_color: bool) -> int:
		if not buckets.has(key):
			return -1
		for candidate: int in buckets[key]:
			if normals[candidate] == normal and positions[candidate].distance_squared_to(position) <= WELD_EPSILON * WELD_EPSILON and (not match_color or colors[candidate] == color):
				return candidate
		return -1


	func _simplify_blocky(arrays: Array, frame_index: int) -> Array:
		if smooth_normals:
			return arrays
		var source_positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		if source_positions.is_empty():
			return arrays
		var source_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var source_colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var source_indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		if source_colors.size() != source_positions.size():
			return arrays
		var quad_count: int = source_indices.size() / 6
		if quad_count == 0:
			return arrays
		stage("Simplifying frame %d/%d" % [frame_index + 1, frames.size()], quad_count)
		var planes := {}
		var face_count := 0
		for quad_index in quad_count:
			if not checkpoint(quad_index):
				return []
			var first_vertex := source_indices[quad_index * 6]
			var origin := source_positions[first_vertex]
			var normal := source_normals[first_vertex]
			var axis := 0 if normal.x != 0 else (1 if normal.y != 0 else 2)
			var column_axis := (axis + 1) % 3
			var row_axis := (axis + 2) % 3
			var plane_key := Vector3i(axis, int(normal[axis]), roundi(origin[axis] * 2))
			var face_cells: Dictionary = planes.get(plane_key, {})
			planes[plane_key] = face_cells
			var column := roundi(origin[column_axis] + 0.5)
			var row := roundi(origin[row_axis] + 0.5)
			var column_vertex := source_indices[quad_index * 6 + (2 if normal[axis] > 0 else 1)]
			var row_vertex := source_indices[quad_index * 6 + (4 if normal[axis] > 0 else 5)]
			var width := roundi(source_positions[column_vertex][column_axis] - origin[column_axis])
			var height := roundi(source_positions[row_vertex][row_axis] - origin[row_axis])
			for row_offset in height:
				for column_offset in width:
					face_cells[Vector2i(column + column_offset, row + row_offset)] = source_colors[first_vertex]
			face_count += width * height
		stage("Merging frame %d/%d surfaces" % [frame_index + 1, frames.size()], face_count)
		var positions := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var indices := PackedInt32Array()
		var completed := 0
		for plane_key: Vector3i in planes:
			var face_cells: Dictionary = planes[plane_key]
			var face_positions := face_cells.keys()
			face_positions.sort_custom(func(first, second): return first.y < second.y or (first.y == second.y and first.x < second.x))
			var column_axis := (plane_key.x + 1) % 3
			var row_axis := (plane_key.x + 2) % 3
			var normal := Vector3.ZERO
			normal[plane_key.x] = plane_key.y
			for face_position: Vector2i in face_positions:
				if not face_cells.has(face_position):
					continue
				if not checkpoint(completed):
					return []
				var color: Color = face_cells[face_position]
				var width := 1
				while face_cells.get(face_position + Vector2i(width, 0), Color.TRANSPARENT) == color:
					width += 1
				var height := 1
				var row_matches := true
				while row_matches:
					for column_offset in width:
						if face_cells.get(face_position + Vector2i(column_offset, height), Color.TRANSPARENT) != color:
							row_matches = false
							break
					if row_matches:
						height += 1
				var origin := Vector3.ZERO
				origin[plane_key.x] = plane_key.z * 0.5
				origin[column_axis] = face_position.x - 0.5
				origin[row_axis] = face_position.y - 0.5
				var column_edge := Vector3.ZERO
				var row_edge := Vector3.ZERO
				column_edge[column_axis] = width
				row_edge[row_axis] = height
				var first_vertex := positions.size()
				positions.append_array(PackedVector3Array([origin, origin + column_edge, origin + column_edge + row_edge, origin + row_edge]))
				for _corner in 4:
					normals.append(normal)
					colors.append(color)
				if plane_key.y > 0:
					indices.append_array(PackedInt32Array([first_vertex, first_vertex + 2, first_vertex + 1, first_vertex, first_vertex + 3, first_vertex + 2]))
				else:
					indices.append_array(PackedInt32Array([first_vertex, first_vertex + 1, first_vertex + 2, first_vertex, first_vertex + 2, first_vertex + 3]))
				for row_offset in height:
					for column_offset in width:
						face_cells.erase(face_position + Vector2i(column_offset, row_offset))
					completed += width
					if not checkpoint(completed):
						return []
		if indices.size() >= source_indices.size():
			return arrays
		var simplified := arrays.duplicate()
		simplified[Mesh.ARRAY_VERTEX] = positions
		simplified[Mesh.ARRAY_NORMAL] = normals
		simplified[Mesh.ARRAY_COLOR] = colors
		simplified[Mesh.ARRAY_INDEX] = indices
		return simplified


	func _untextured_marching_arrays(payload: Dictionary) -> Array:
		var positions: PackedVector3Array = payload["positions"]
		var normals: PackedVector3Array = payload["normals"]
		var colors: PackedColorArray = payload["colors"]
		var indices: PackedInt32Array = payload["indices"]
		if colors.size() != positions.size():
			colors.resize(positions.size())
			colors.fill(Color.WHITE)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = positions
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = indices
		return arrays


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


	func _create_vertex_color_material() -> StandardMaterial3D:
		var material := StandardMaterial3D.new()
		material.vertex_color_use_as_albedo = true
		material.vertex_color_is_srgb = false
		material.roughness = 1.0
		material.metallic = 0.0
		return material


func _add_untextured_surfaces(frame_mesh: ArrayMesh, arrays: Array, material: StandardMaterial3D) -> void:
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var triangle_count := indices.size() / 3
	if triangle_count < 2:
		frame_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		frame_mesh.surface_set_material(0, material)
		return
	var split_triangle := triangle_count / 2
	for triangle_range: Vector2i in [Vector2i(0, split_triangle), Vector2i(split_triangle, triangle_count)]:
		var surface_arrays := _surface_slice(arrays, triangle_range.x * 3, triangle_range.y * 3)
		frame_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
		frame_mesh.surface_set_material(frame_mesh.get_surface_count() - 1, material)


func _surface_slice(arrays: Array, start_index: int, end_index: int) -> Array:
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX].slice(start_index, end_index)
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var remap := {}
	for index in indices.size():
		var source: int = indices[index]
		if not remap.has(source):
			remap[source] = positions.size()
			positions.append(arrays[Mesh.ARRAY_VERTEX][source])
			normals.append(arrays[Mesh.ARRAY_NORMAL][source])
			colors.append(arrays[Mesh.ARRAY_COLOR][source])
		indices[index] = remap[source]
	var surface_arrays := arrays.duplicate()
	surface_arrays[Mesh.ARRAY_VERTEX] = positions
	surface_arrays[Mesh.ARRAY_NORMAL] = normals
	surface_arrays[Mesh.ARRAY_COLOR] = colors
	surface_arrays[Mesh.ARRAY_INDEX] = indices
	return surface_arrays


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
	job.textured = bool(overrides.get("textured", State.document.export_settings.get("textured", true)))
	job.mesh_style = State.document.mesh_style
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
			if job.textured:
				frame_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
				frame_mesh.surface_set_material(0, material)
			else:
				_add_untextured_surfaces(frame_mesh, arrays, material)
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

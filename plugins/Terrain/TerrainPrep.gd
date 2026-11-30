class_name TerrainPrep
extends RefCounted


const TerrainSettings := preload("./TerrainToolSettings.gd")


static func column_key(sample: Dictionary) -> Vector3i:
	var normal: Vector3 = sample["normal"]
	var cell: Vector3i = sample["surface"]
	if cell == VoxelPicking.NONE:
		cell = TerrainGeometry.cell_at((sample["point"] as Vector3) - normal * 0.5)
	return TerrainGeometry.column_key(cell, normal)


static func progress_key(sample: Dictionary, tool: int) -> Vector3i:
	if tool == TerrainSettings.Tools.BUILD:
		return column_key(sample)
	return sample["anchor"]


static func collect_steps(samples: Dictionary, tool: int, strength: int) -> Array:
	var native: Variant = _native_collect_steps(samples, tool, strength)
	if native is Array:
		return native
	var out := []
	var order := []
	var best := {}
	for anchor in samples:
		var sample: Dictionary = samples[anchor]
		var key := progress_key(sample, tool)
		if not best.has(key):
			best[key] = {"sample": sample, "weight": 0.0}
			order.append(key)
		var entry: Dictionary = best[key]
		entry["weight"] = maxf(float(entry["weight"]), float(sample["weight"]))
	for key in order:
		var entry: Dictionary = best[key]
		var steps := roundi(float(strength) * float(entry["weight"]))
		if steps <= 0:
			continue
		var sample: Dictionary = entry["sample"]
		out.append({
			"anchor": sample["anchor"],
			"key": key,
			"point": sample["point"],
			"normal": sample["normal"],
			"plane_origin": sample["plane_origin"],
			"surface": sample["surface"],
			"seed": sample.get("seed", sample["anchor"]),
			"steps": steps,
		})
	return out


static func _native_collect_steps(samples: Dictionary, tool: int, strength: int) -> Variant:
	if not LVENativeKernels.available():
		return null
	var anchors := PackedInt32Array()
	var surfaces := PackedInt32Array()
	var points := PackedFloat32Array()
	var normals := PackedFloat32Array()
	var planes := PackedFloat32Array()
	var seeds := PackedInt32Array()
	var weights := PackedFloat64Array()
	for anchor: Vector3i in samples:
		var sample: Dictionary = samples[anchor]
		var surface: Vector3i = sample["surface"]
		var point: Vector3 = sample["point"]
		var normal: Vector3 = sample["normal"]
		var plane: Vector3 = sample["plane_origin"]
		var seed: Vector3i = sample.get("seed", sample["anchor"])
		anchors.append(anchor.x)
		anchors.append(anchor.y)
		anchors.append(anchor.z)
		surfaces.append(surface.x)
		surfaces.append(surface.y)
		surfaces.append(surface.z)
		seeds.append(seed.x)
		seeds.append(seed.y)
		seeds.append(seed.z)
		points.append(point.x)
		points.append(point.y)
		points.append(point.z)
		normals.append(normal.x)
		normals.append(normal.y)
		normals.append(normal.z)
		planes.append(plane.x)
		planes.append(plane.y)
		planes.append(plane.z)
		weights.append(float(sample["weight"]))
	var native_result: Array = LVENativeKernels.terrain_collect_steps(anchors, surfaces, points, normals, planes, seeds, weights, tool == TerrainSettings.Tools.BUILD, strength, VoxelPicking.NONE)
	if native_result.size() != 9:
		return null
	var count: int = native_result[0]
	var step_anchors: PackedInt32Array = native_result[1]
	var keys: PackedInt32Array = native_result[2]
	var step_points: PackedFloat32Array = native_result[3]
	var step_normals: PackedFloat32Array = native_result[4]
	var step_planes: PackedFloat32Array = native_result[5]
	var step_surfaces: PackedInt32Array = native_result[6]
	var step_seeds: PackedInt32Array = native_result[7]
	var steps: PackedInt32Array = native_result[8]
	var out := []
	for index in count:
		var cursor := index * 3
		out.append({
			"anchor": Vector3i(step_anchors[cursor], step_anchors[cursor + 1], step_anchors[cursor + 2]),
			"key": Vector3i(keys[cursor], keys[cursor + 1], keys[cursor + 2]),
			"point": Vector3(step_points[cursor], step_points[cursor + 1], step_points[cursor + 2]),
			"normal": Vector3(step_normals[cursor], step_normals[cursor + 1], step_normals[cursor + 2]),
			"plane_origin": Vector3(step_planes[cursor], step_planes[cursor + 1], step_planes[cursor + 2]),
			"surface": Vector3i(step_surfaces[cursor], step_surfaces[cursor + 1], step_surfaces[cursor + 2]),
			"seed": Vector3i(step_seeds[cursor], step_seeds[cursor + 1], step_seeds[cursor + 2]),
			"steps": steps[index],
		})
	return out


static func known_surfaces(samples: Dictionary) -> Dictionary:
	var known := {}
	for anchor in samples:
		var sample: Dictionary = samples[anchor]
		known[sample["anchor"]] = sample["surface"]
	return known


static func smooth_surface_frame(frame: VoxelFrame, stroke_frame: TerrainFrame, center_point: Vector3, entry: Vector3i, radius: int, depth: int) -> TerrainFrame:
	if stroke_frame == null:
		return null
	var hit := TerrainGeometry.cell_at(center_point)
	var axis := TerrainGeometry.dominant_axis(stroke_frame.normal)
	var use_entry := Vector3i.ZERO
	use_entry[axis] = 1 if stroke_frame.normal[axis] >= 0.0 else -1
	if entry != Vector3i.ZERO and absf(Vector3(entry).normalized().dot(stroke_frame.normal)) < 0.5:
		use_entry = entry
	if not frame.has(hit):
		var surface := TerrainGeometry.surface_along(frame, center_point, Vector3(use_entry).normalized(), depth, {})
		if surface == VoxelPicking.NONE:
			return stroke_frame
		hit = surface
	return TerrainFrame.from_surface(frame, hit, use_entry, radius, stroke_frame)


static func smooth_fields(center_point: Vector3, radius: int, falloff: float, context: VoxelFrame.EditContext, selection: Dictionary, job: VoxelFrame.EditJob = null) -> Array:
	var use_context := context
	if use_context != null and not is_same(use_context.selection, selection):
		use_context = use_context.duplicate()
		use_context.selection = selection
	return TerrainPreview.compute_smooth_fields(center_point, radius, falloff, use_context, job)

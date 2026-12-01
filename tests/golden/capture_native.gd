extends Node


const FIXTURES := preload("res://tests/helpers/native_golden_fixtures.gd")
const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")
const OUTLINE_PATH := "res://tests/golden/outline.json"
const PICKING_PATH := "res://tests/golden/picking.json"
const MARCHING_PATH := "res://tests/golden/marching.json"
const SIMPLIFY_PATH := "res://tests/golden/simplify.json"
const GIF_PATH := "res://tests/golden/gif.json"
const CHANGE_SET_PATH := "res://tests/golden/change_set.json"
const MESHER_PATH := "res://tests/golden/mesher.json"


func _ready() -> void:
	var outline_written := _capture_outline()
	var picking_written := _capture_picking()
	var marching_written := _capture_marching()
	var simplify_written := _capture_simplify()
	var gif_written := _capture_gif()
	var change_set_written := _capture_change_set()
	var mesher_written := _capture_mesher()
	get_tree().quit(0 if outline_written and picking_written and marching_written and simplify_written and gif_written and change_set_written and mesher_written else 1)


func _capture_outline() -> bool:
	var shapes: Array = FIXTURES.outline_shapes()
	var names: Array = FIXTURES.outline_names()
	var entries: Array = []
	for index in shapes.size():
		var selection: VoxelSelection = shapes[index]
		var native: PackedVector3Array = PREVIEW._outline_from_masks(selection.mask_chunks())
		var values := _floats(native)
		var entry := {
			"name": names[index],
			"count": values.size(),
			"hash": str(FIXTURES.hash_floats(values)),
		}
		if native.size() <= 64:
			entry["vertices"] = values
		entries.append(entry)
	return _write(OUTLINE_PATH, {"shapes": entries})


func _capture_picking() -> bool:
	var frames: Array[VoxelFrame] = FIXTURES.picking_frames()
	var names: Array = FIXTURES.picking_names()
	var entries: Array = []
	for frame_index in frames.size():
		var frame: VoxelFrame = frames[frame_index]
		var bounds := frame.get_bounds()
		if not bounds.has_volume():
			push_error("The picking fixture %s has no bounds" % names[frame_index])
			return false
		var hits: Array = []
		for ray: Array in FIXTURES.picking_rays(bounds):
			var native: Array = PICKING._native_ray_voxel(ray[0], ray[1], frame, bounds, ray[2], ray[3], ray[4])
			if native.size() != 3:
				push_error("The native picking kernel failed for %s" % names[frame_index])
				return false
			var hit := bool(native[0])
			if hit:
				hits.append([1, native[1].x, native[1].y, native[1].z, native[2].x, native[2].y, native[2].z])
			else:
				hits.append([0])
		entries.append({"name": names[frame_index], "hits": hits})
	return _write(PICKING_PATH, {"frames": entries})


func _capture_marching() -> bool:
	var entries: Array = []
	var flags: Array = FIXTURES.marching_flags()
	for case: Dictionary in FIXTURES.marching_frames():
		var frame: VoxelFrame = case["frame"]
		var locations: Array = frame.chunks.keys()
		locations.sort()
		for location: Vector3i in locations:
			for flag_index in flags.size():
				entries.append(FIXTURES.marching_entry(frame, case["name"], location, flag_index, flags[flag_index]))
	return _write(MARCHING_PATH, {"cases": entries})



func _capture_simplify() -> bool:
	var entries: Array = []
	var operations: Array = FIXTURES.simplify_operations()
	for fixture_index in FIXTURES.simplify_fixtures().size():
		for operation: Array in operations:
			entries.append(FIXTURES.simplify_entry(fixture_index, operation[0], operation[1]))
	return _write(SIMPLIFY_PATH, {"cases": entries})


func _capture_mesher() -> bool:
	var entries: Array = []
	var fixtures: Array = FIXTURES.mesher_fixtures()
	for case_index in fixtures.size():
		var locations: Array = fixtures[case_index]["locations"]
		for location_index in locations.size():
			for smooth in [false, true]:
				for texture in [false, true]:
					entries.append(FIXTURES.mesher_entry(case_index, location_index, smooth, texture))
	return _write(MESHER_PATH, {"cases": entries})


func _capture_change_set() -> bool:
	var entries: Array = []
	for index in FIXTURES.change_set_cases().size():
		entries.append(FIXTURES.change_set_entry(index))
	return _write(CHANGE_SET_PATH, {"cases": entries})


func _capture_gif() -> bool:
	return _write(GIF_PATH, {"case": FIXTURES.gif_entry()})


func _floats(vertices: PackedVector3Array) -> Array[float]:
	var values: Array[float] = []
	for vertex: Vector3 in vertices:
		values.append(vertex.x)
		values.append(vertex.y)
		values.append(vertex.z)
	return values


func _write(path: String, payload: Variant) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write %s" % path)
		return false
	file.store_string(JSON.stringify(payload))
	file.close()
	print("Wrote %s" % path)
	return true

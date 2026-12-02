extends Node


const FIXTURES := preload("res://tests/helpers/native_golden_fixtures.gd")
const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")
const GOLDEN := "res://tests/golden/"
const FIXTURE_SUFFIX := ".json"
const CAPTURED_SUFFIX := ".captured.json"
const MATCH := "match"
const DIFFERS := "differs"
const MISSING := "missing"
const FAILED := "failed"


func _ready() -> void:
	var statuses: Array[String] = []
	statuses.append(_capture_outline())
	statuses.append(_capture_picking())
	statuses.append(_capture_marching())
	statuses.append(_capture_simplify())
	statuses.append(_capture_gif())
	statuses.append(_capture_change_set())
	statuses.append(_capture_mesher())
	var failed := false
	for status in statuses:
		if status != MATCH:
			failed = true
	if failed:
		print("A fixture differs or is missing. Review each captured file, then move it over its fixture by hand.")
	get_tree().quit(1 if failed else 0)


func _capture_outline() -> String:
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
	return _capture("outline", {"shapes": entries})


func _capture_picking() -> String:
	var frames: Array[VoxelFrame] = FIXTURES.picking_frames()
	var names: Array = FIXTURES.picking_names()
	var entries: Array = []
	for frame_index in frames.size():
		var frame: VoxelFrame = frames[frame_index]
		var bounds := frame.get_bounds()
		if not bounds.has_volume():
			push_error("The picking fixture %s has no bounds" % names[frame_index])
			return FAILED
		var hits: Array = []
		for ray: Array in FIXTURES.picking_rays(bounds):
			var native: Array = PICKING._native_ray_voxel(ray[0], ray[1], frame, bounds, ray[2], ray[3], ray[4])
			if native.size() != 3:
				push_error("The native picking kernel failed for %s" % names[frame_index])
				return FAILED
			var hit := bool(native[0])
			if hit:
				hits.append([1, native[1].x, native[1].y, native[1].z, native[2].x, native[2].y, native[2].z])
			else:
				hits.append([0])
		entries.append({"name": names[frame_index], "hits": hits})
	return _capture("picking", {"frames": entries})


func _capture_marching() -> String:
	var entries: Array = []
	var flags: Array = FIXTURES.marching_flags()
	for case: Dictionary in FIXTURES.marching_frames():
		var frame: VoxelFrame = case["frame"]
		var locations: Array = frame.chunks.keys()
		locations.sort()
		for location: Vector3i in locations:
			for flag_index in flags.size():
				entries.append(FIXTURES.marching_entry(frame, case["name"], location, flag_index, flags[flag_index]))
	return _capture("marching", {"cases": entries})


func _capture_simplify() -> String:
	var entries: Array = []
	var operations: Array = FIXTURES.simplify_operations()
	for fixture_index in FIXTURES.simplify_fixtures().size():
		for operation: Array in operations:
			entries.append(FIXTURES.simplify_entry(fixture_index, operation[0], operation[1]))
	return _capture("simplify", {"cases": entries})


func _capture_mesher() -> String:
	var entries: Array = []
	var fixtures: Array = FIXTURES.mesher_fixtures()
	for case_index in fixtures.size():
		var locations: Array = fixtures[case_index]["locations"]
		for location_index in locations.size():
			for smooth in [false, true]:
				for texture in [false, true]:
					entries.append(FIXTURES.mesher_entry(case_index, location_index, smooth, texture))
	return _capture("mesher", {"cases": entries})


func _capture_change_set() -> String:
	var entries: Array = []
	for index in FIXTURES.change_set_cases().size():
		entries.append(FIXTURES.change_set_entry(index))
	return _capture("change_set", {"cases": entries})


func _capture_gif() -> String:
	return _capture("gif", {"case": FIXTURES.gif_entry()})


func _floats(vertices: PackedVector3Array) -> Array[float]:
	var values: Array[float] = []
	for vertex: Vector3 in vertices:
		values.append(vertex.x)
		values.append(vertex.y)
		values.append(vertex.z)
	return values


func _capture(name: String, payload: Variant) -> String:
	var captured_path := GOLDEN + name + CAPTURED_SUFFIX
	var fixture_path := GOLDEN + name + FIXTURE_SUFFIX
	var text := JSON.stringify(payload)
	if not _write(captured_path, text):
		print("%s: %s" % [name, FAILED])
		return FAILED
	if not FileAccess.file_exists(fixture_path):
		print("%s: %s, no fixture at %s" % [name, MISSING, fixture_path])
		return MISSING
	if FileAccess.get_file_as_string(fixture_path) != text:
		print("%s: %s, compare %s with %s" % [name, DIFFERS, captured_path, fixture_path])
		return DIFFERS
	print("%s: %s" % [name, MATCH])
	if DirAccess.remove_absolute(captured_path) != OK:
		push_error("Cannot remove %s" % captured_path)
	return MATCH


func _write(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write %s" % path)
		return false
	file.store_string(text)
	file.close()
	print("Wrote %s" % path)
	return true

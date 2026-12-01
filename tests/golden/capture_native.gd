extends Node


const FIXTURES := preload("res://tests/helpers/native_golden_fixtures.gd")
const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")
const OUTLINE_PATH := "res://tests/golden/outline.json"
const PICKING_PATH := "res://tests/golden/picking.json"


func _ready() -> void:
	var outline_written := _capture_outline()
	var picking_written := _capture_picking()
	get_tree().quit(0 if outline_written and picking_written else 1)


func _capture_outline() -> bool:
	var shapes: Array = FIXTURES.outline_shapes()
	var names: Array = FIXTURES.outline_names()
	var entries: Array = []
	for index in shapes.size():
		var selection: VoxelSelection = shapes[index]
		var masks := selection.mask_chunks()
		var native: PackedVector3Array = PREVIEW._outline_from_masks(masks)
		var reference: PackedVector3Array = PREVIEW._outline_from_masks_reference(masks)
		if native != reference:
			push_error("The native outline differs from the reference for %s" % names[index])
			return false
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
			var reference := PICKING._ray_voxel_reference(ray[0], ray[1], frame, bounds, ray[2], ray[3], ray[4])
			if native.size() != 3:
				push_error("The native picking kernel failed for %s" % names[frame_index])
				return false
			var hit := bool(native[0])
			if hit != (reference.hit != VoxelPicking.NONE):
				push_error("The native picking hit differs from the reference for %s" % names[frame_index])
				return false
			if hit and (native[1] != reference.hit or native[2] != reference.entry):
				push_error("The native picking cell differs from the reference for %s" % names[frame_index])
				return false
			if hit:
				hits.append([1, native[1].x, native[1].y, native[1].z, native[2].x, native[2].y, native[2].z])
			else:
				hits.append([0])
		entries.append({"name": names[frame_index], "hits": hits})
	return _write(PICKING_PATH, {"frames": entries})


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

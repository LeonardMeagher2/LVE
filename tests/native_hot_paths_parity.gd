extends "res://tests/test.gd"


const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")
const FIXTURES := preload("res://tests/helpers/native_golden_fixtures.gd")

var _outline_cases := 0
var _pick_cases := 0
var _mismatches: Array[String] = []


func _ready() -> void:
	timeout = 120.0
	test("the native outline matches the GDScript builder element for element", _outline_parity, "native_outline_parity")
	test("the native picking walk matches the GDScript walk", _pick_parity, "native_pick_parity")


func _outline_parity() -> void:
	step("Given selections that span chunks, negative cells, and scattered cells", func():
		expect(LVENativeKernels.available(), "the native library is loaded")
		expect(LVENativeKernels.probe() >= 9, "the native library includes the outline kernel")
	)
	step("Then every shape has the same vertices in the same order", func():
		for selection: VoxelSelection in FIXTURES.outline_shapes():
			_outline_cases += 1
			var masks := selection.mask_chunks()
			var reference := PREVIEW._outline_from_masks_reference(masks)
			var native := PREVIEW._native_outline(masks)
			if native.size() != 2 or int(native[0]) != 1:
				_mismatches.append("outline native result for %d cells" % selection.count())
			elif native[1] != reference:
				_mismatches.append("outline vertices for %d cells" % selection.count())
			if PREVIEW._outline_from_masks(masks) != reference:
				_mismatches.append("outline fallback wiring for %d cells" % selection.count())
		expect(_outline_cases >= 8, "the outline set holds the required shapes")
		expect(_mismatches.is_empty(), "the native outline keeps the exact vertices%s" % _first_mismatch())
	)
	step("Then a cancelled job returns no outline", func():
		var selection := VoxelSelection.new()
		selection.from_box(Vector3i.ZERO, Vector3i(20, 20, 20))
		var job := VoxelFrame.EditJob.new()
		job.cancel()
		expect(PREVIEW._outline_from_masks(selection.mask_chunks(), job).is_empty(), "the native outline stops at a cancelled job")
	)


func _pick_parity() -> void:
	var frames: Array[VoxelFrame] = FIXTURES.picking_frames()
	step("Given frames with a solid box, a single cell, a sparse set, and negative cells", func():
		for frame: VoxelFrame in frames:
			expect(frame.get_bounds().has_volume(), "the picking fixture has bounds")
		expect(frames.size() == 4, "the picking fixtures exist")
	)
	step("Then every ray reports the same hit and entry face", func():
		for frame: VoxelFrame in frames:
			var bounds := frame.get_bounds()
			expect(bounds.has_volume(), "the picking fixture has bounds")
			for ray: Array in FIXTURES.picking_rays(bounds):
				_compare_ray(frame, bounds, ray[0], ray[1], ray[2], ray[3], ray[4])
		expect(_pick_cases >= 100, "the picking set holds enough rays")
		expect(_mismatches.is_empty(), "the native picking walk matches the reference%s" % _first_mismatch())
	)


func _compare_ray(frame: VoxelFrame, bounds: AABB, origin: Vector3, direction: Vector3, slice_axis: int, slice_first: int, slice_count: int) -> void:
	_pick_cases += 1
	var native := PICKING._native_ray_voxel(origin, direction, frame, bounds, slice_axis, slice_first, slice_count)
	if native.size() != 3:
		_mismatches.append("picking native result at %s" % origin)
		return
	var reference := PICKING._ray_voxel_reference(origin, direction, frame, bounds, slice_axis, slice_first, slice_count)
	var native_hit := bool(native[0])
	if native_hit != (reference.hit != VoxelPicking.NONE):
		_mismatches.append("picking hit at %s aim %s" % [origin, direction])
		return
	if native_hit and (native[1] != reference.hit or native[2] != reference.entry):
		_mismatches.append("picking cell or entry at %s aim %s" % [origin, direction])
	var live := PICKING.ray_voxel(origin, direction, frame, bounds, slice_axis, slice_first, slice_count)
	if live.hit != reference.hit or live.entry != reference.entry:
		_mismatches.append("picking wiring at %s aim %s" % [origin, direction])


func _first_mismatch() -> String:
	return "" if _mismatches.is_empty() else " (first: %s)" % _mismatches[0]

extends "res://tests/test.gd"


const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")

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
		for selection: VoxelSelection in _outline_shapes():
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
	var frames: Array[VoxelFrame] = []
	step("Given frames with a solid box, a single cell, a sparse set, and negative cells", func():
		var box := VoxelFrame.new()
		_fill_box(box, Vector3i(-2, -2, -2), Vector3i(6, 5, 4))
		frames.append(box)
		var single := VoxelFrame.new()
		single.set_cell(Vector3i(3, 1, 4), VoxelFrame.material(Color.WHITE))
		frames.append(single)
		var sparse := VoxelFrame.new()
		for index in 40:
			sparse.set_cell(Vector3i((index * 3) % 20, (index * 7) % 12, (index * 11) % 20), VoxelFrame.material(Color.WHITE))
		for location: Vector3i in sparse.chunks:
			var chunk: VoxelFrame.Chunk = sparse.chunks[location]
			chunk.compress_if_sparse()
			expect(chunk.is_sparse(), "the sparse picking chunk uses slots")
		frames.append(sparse)
		var negative := VoxelFrame.new()
		_fill_box(negative, Vector3i(-20, -6, -18), Vector3i(-9, -2, -8))
		frames.append(negative)
		expect(frames.size() == 4, "the picking fixtures exist")
	)
	step("Then every ray reports the same hit and entry face", func():
		for frame: VoxelFrame in frames:
			var bounds := frame.get_bounds()
			expect(bounds.has_volume(), "the picking fixture has bounds")
			for ray: Array in _rays(bounds):
				_compare_ray(frame, bounds, ray[0], ray[1], -1, 0, 0)
			for axis in 3:
				_compare_ray(frame, bounds, Vector3(40.25, 22.75, 30.25), Vector3(-1.0, -0.6, -0.8).normalized(), axis, -4, 3)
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


func _rays(bounds: AABB) -> Array:
	var rays := []
	var center := bounds.get_center()
	for index in 28:
		var angle := index * 0.7337 + 0.17
		var lift := 0.3 + (index % 6) * 0.19
		var target := center + Vector3(
			((index * 5) % 7) * 0.37 - 1.1,
			((index * 3) % 5) * 0.41 - 0.8,
			((index * 2) % 6) * 0.43 - 1.2
		)
		var origin := target + Vector3(cos(angle) * 43.25, lift * 37.5, sin(angle) * 39.75)
		rays.append([origin, (target - origin).normalized()])
	return rays


func _outline_shapes() -> Array:
	var shapes: Array = []
	shapes.append(_box(Vector3i(2, 3, 4), Vector3i(2, 3, 4)))
	shapes.append(_box(Vector3i.ZERO, Vector3i.ONE))
	shapes.append(_box(Vector3i.ZERO, Vector3i(15, 15, 15)))
	shapes.append(_box(Vector3i.ZERO, Vector3i(31, 15, 15)))
	shapes.append(_box(Vector3i(-14, -7, -5), Vector3i(3, 4, 6)))
	shapes.append(_shell(Vector3i(0, 0, 0), Vector3i(19, 19, 19)))
	shapes.append(_scattered(20, 2))
	shapes.append(_random(8, 71))
	shapes.append(_box(Vector3i.ZERO, Vector3i(63, 31, 31)))
	return shapes


func _box(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	selection.from_box(min_corner, max_corner)
	return selection


func _shell(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				var inside := x > min_corner.x and x < max_corner.x and y > min_corner.y and y < max_corner.y and z > min_corner.z and z < max_corner.z
				if not inside:
					selection.add(Vector3i(x, y, z))
	return selection


func _scattered(side: int, step: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(0, side, step):
		for y in range(0, side, step):
			for x in range(0, side, step):
				selection.add(Vector3i(x, y, z))
	return selection


func _random(side: int, seed: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in side:
		for y in side:
			for x in side:
				seed = (seed * 1103515245 + 12345) & 0x7fffffff
				if seed % 100 < 40:
					selection.add(Vector3i(x, y, z))
	return selection


func _fill_box(frame: VoxelFrame, min_cell: Vector3i, max_cell: Vector3i) -> void:
	var material := VoxelFrame.material(Color.WHITE)
	var cells := {}
	for z in range(min_cell.z, max_cell.z + 1):
		for y in range(min_cell.y, max_cell.y + 1):
			for x in range(min_cell.x, max_cell.x + 1):
				cells[Vector3i(x, y, z)] = material
	frame.set_cells(cells)


func _first_mismatch() -> String:
	return "" if _mismatches.is_empty() else " (first: %s)" % _mismatches[0]

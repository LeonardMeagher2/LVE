extends "res://tests/test.gd"


const VoxelFalloff := preload("res://Globals/State/Tools/VoxelFalloff.gd")
const TERRAIN := preload("res://plugins/Terrain/TerrainTool.gd")
const SmoothOperation := preload("res://plugins/Terrain/SmoothOperation.gd")
const TerrainGeometry := preload("res://plugins/Terrain/TerrainGeometry.gd")

const REACH := 2

var _fixtures := {}
var _materials := {}


func _ready() -> void:
	timeout = 30.0
	test("the gather preserves normalized kernels and distant sparse cells", _expect_halo_bounds, "occupancy_halo")
	test("the smoothing moves cells only inside the kernel halo", _expect_smoothing, "occupancy_smoothing")
	test("a cancelled gather stops before it scans the whole box", _expect_cancellation, "occupancy_cancel")


func _build_fixtures() -> void:
	if not _fixtures.is_empty():
		return
	_add_fixture("medium_rough", _plate(Vector3i.ZERO, 40, 3, true), Vector3(0.0, -1.0, 0.0), 16, Vector3.UP, 2)
	_add_fixture("large_rough", _plate(Vector3i.ZERO, 40, 3, true), Vector3(0.0, -1.0, 0.0), 32, Vector3.UP, 0.2)


func _add_fixture(label: String, frame: VoxelFrame, center: Vector3, radius: int, normal: Vector3, passes: int) -> void:
	var patch := _patch(frame, center, radius, 0.5, normal)
	_fixtures[label] = {
		"frame": frame,
		"cells": patch["cells"],
		"weights": patch["weights"],
		"passes": passes,
	}


func _fixture(label: String) -> Dictionary:
	_build_fixtures()
	return _fixtures[label]


func _plate(center: Vector3i, size: int, layers: int, rough: bool) -> VoxelFrame:
	var cells := {}
	for x in range(center.x - size, center.x + size + 1):
		for z in range(center.z - size, center.z + size + 1):
			var top := center.y - 1
			if rough and (x + z) % 3 == 0:
				top -= 1
			for y in range(top - layers + 1, top + 1):
				cells[Vector3i(x, y, z)] = _material_for(x, z)
	return _frame_of(cells)


func _frame_of(cells: Dictionary) -> VoxelFrame:
	var frame := VoxelFrame.new()
	frame.set_cells(cells, null, null)
	return frame


func _material_for(x: int, z: int) -> PackedFloat32Array:
	var key := Vector2i(x % 7, z % 5)
	if not _materials.has(key):
		_materials[key] = VoxelFrame.material(Color(float(key.x) / 7.0, float(key.y) / 5.0, 0.5, 1.0))
	return _materials[key]


func _patch(frame: VoxelFrame, center: Vector3, radius: int, falloff: float, normal: Vector3) -> Dictionary:
	var axis := TerrainGeometry.dominant_axis(normal)
	var cardinal := Vector3.ZERO
	cardinal[axis] = 1.0 if normal[axis] >= 0.0 else -1.0
	var tangent_u := Vector3.ZERO
	var tangent_v := Vector3.ZERO
	tangent_u[(axis + 1) % 3] = 1.0
	tangent_v[(axis + 2) % 3] = 1.0
	var depth := mini(64, maxi(8, radius * 2))
	var region := {}
	for entry in TerrainGeometry.disk_offsets(radius):
		var weight := VoxelFalloff.weight_at(entry["distance"], float(radius), falloff, TerrainGeometry.disk_inner(radius))
		if weight <= 0.0:
			continue
		var point: Vector3 = center + float(entry["u"]) * tangent_u + float(entry["v"]) * tangent_v
		var surface := TerrainGeometry.surface_along(frame, point, cardinal, depth)
		if surface == VoxelPicking.NONE:
			continue
		for step in range(-REACH, REACH + 1):
			var cell := surface
			cell[axis] += step
			region[cell] = maxf(float(region.get(cell, 0.0)), weight)
	var cells := []
	var weights := {}
	for cell: Vector3i in region:
		cells.append(cell)
		weights[cell] = float(region[cell])
	cells.sort_custom(func(a: Vector3i, b: Vector3i) -> bool: return a.y < b.y if a.y != b.y else (a.z < b.z if a.z != b.z else a.x < b.x))
	return {"cells": cells, "weights": weights}


func _expected_occupancy(filled: Dictionary, radius: int) -> Dictionary:
	var offsets: Array[Vector3i] = []
	for x in range(-radius, radius + 1):
		for y in range(-radius, radius + 1):
			for z in range(-radius, radius + 1):
				offsets.append(Vector3i(x, y, z))
	var expected := {}
	for cell: Vector3i in filled:
		for offset: Vector3i in offsets:
			var point: Vector3i = cell + offset
			if filled.has(point):
				expected[point] = true
	return expected


func _expect_halo_bounds() -> void:
	step("Given a block five cells wide that crosses negative chunk boundaries", func():
		var center := Vector3i(-16, -16, -16)
		var filled := {}
		for x in range(-2, 3):
			for y in range(-2, 3):
				for z in range(-2, 3):
					filled[center + Vector3i(x, y, z)] = VoxelFrame.material(Color.RED)
		var source := _frame_of(filled)
		var job: Variant = _job(source.copy_frame(), filled.keys(), 1)
		var actual: Variant = job._occupancy(filled.keys())
		expect(actual is Dictionary, "the gather returns an occupancy")
		var gathered: Dictionary = actual if actual is Dictionary else {}
		expect(gathered.size() == 125, "the gather reads every cell of the block")
		expect(gathered == _expected_occupancy(filled, SmoothOperation.KERNEL_RADIUS), "radius one gathers exactly the twenty-seven-neighborhood of the candidates")
	)
	step("When two candidates are very far apart", func():
		var distant := Vector3i(1 << 24, 0, 0)
		var filled := {
			Vector3i.ZERO: VoxelFrame.material(Color.RED),
			distant: VoxelFrame.material(Color.BLUE),
		}
		var source := _frame_of(filled)
		var job: Variant = _job(source.copy_frame(), filled.keys(), 1)
		var actual: Variant = job._occupancy(filled.keys())
		expect(actual is Dictionary, "the sparse gather returns an occupancy")
		var gathered: Dictionary = actual if actual is Dictionary else {}
		expect(gathered == _expected_occupancy(filled, SmoothOperation.KERNEL_RADIUS), "distant cells keep the exact sparse gather")
		expect(job.gather_reads == 54, "the sparse guard reads only two kernels")
	)


func _expect_smoothing() -> void:
	var fixture: Dictionary = _fixture("medium_rough")
	var source: VoxelFrame = fixture["frame"]
	var before := source.capture()
	var cells: Array = fixture["cells"]
	var candidates := {}
	var low: Vector3i = cells[0]
	var high: Vector3i = cells[0]
	for cell: Vector3i in cells:
		candidates[cell] = true
		low = low.min(cell)
		high = high.max(cell)
	var halo := SmoothOperation.required_halo(SmoothOperation.KERNEL_RADIUS)
	var job: Variant = _job(source.copy_frame(), cells, int(fixture["passes"]), fixture["weights"])
	job.run()
	step("When the rough plate is smoothed with its weights", func():
		expect(not job.cancelled, "the smoothing job completes")
		expect(not job.applied_cells.is_empty(), "the rough plate changes at least one voxel")
		var fills := 0
		var removals := 0
		for cell: Vector3i in job.applied_cells:
			if VoxelFrame.is_empty(job.applied_cells[cell]):
				removals += 1
			else:
				fills += 1
		print("MEASURE terrain_occupancy smoothing: cells=%d fills=%d removals=%d" % [cells.size(), fills, removals])
		expect(fills > 0 or removals > 0, "at least one cell rose or fell")
	)
	step("Then every changed cell lies inside the kernel halo of a candidate", func():
		var outside := 0
		var unreachable := 0
		for cell: Vector3i in job.applied_cells:
			if cell.x < low.x - halo or cell.y < low.y - halo or cell.z < low.z - halo or cell.x > high.x + halo or cell.y > high.y + halo or cell.z > high.z + halo:
				outside += 1
				continue
			var near := false
			for x in range(-SmoothOperation.KERNEL_RADIUS, SmoothOperation.KERNEL_RADIUS + 1):
				for y in range(-SmoothOperation.KERNEL_RADIUS, SmoothOperation.KERNEL_RADIUS + 1):
					for z in range(-SmoothOperation.KERNEL_RADIUS, SmoothOperation.KERNEL_RADIUS + 1):
						if candidates.has(cell + Vector3i(x, y, z)):
							near = true
							break
					if near:
						break
				if near:
					break
			if not near:
				unreachable += 1
		expect(outside == 0, "no cell outside the kernel halo changed")
		expect(unreachable == 0, "every changed cell lies within the kernel radius of a candidate")
	)
	step("Then the smoothed frame keeps its source snapshot", func():
		expect(VoxelEditTransaction._chunks_equal(before, source.capture()), "the smoothing job preserves the source frame")
	)


class CancelJob extends TERRAIN.SmoothJob:
	var stops_after := 0
	var checks := 0

	func checkpoint(completed: int) -> bool:
		checks += 1
		if checks > stops_after:
			cancel()
		return super.checkpoint(completed)


func _expect_cancellation() -> void:
	var fixture: Dictionary = _fixture("large_rough")
	var cells: Array = fixture["cells"]
	var source: VoxelFrame = fixture["frame"]
	var before := source.count()
	var full: Variant = _job(source.copy_frame(), cells, int(fixture["passes"]), fixture["weights"], true)
	full.stops_after = 100000
	var started := Time.get_ticks_usec()
	full._occupancy(cells)
	var full_us := Time.get_ticks_usec() - started
	var full_reads: int = full.gather_reads
	var candidate_checks := cells.size() / TERRAIN.OCCUPANCY_READ_CHECKPOINT
	var stops_after := candidate_checks + 2
	var job: Variant = _job(source.copy_frame(), cells, int(fixture["passes"]), fixture["weights"], true)
	job.stops_after = stops_after
	started = Time.get_ticks_usec()
	var gathered = job._occupancy(cells)
	var stopped_us := Time.get_ticks_usec() - started
	step("Given the maximum rough patch on the box path", func():
		expect(full_reads != cells.size() * 27, "the cancellation fixture takes the box scan")
	)
	step("When a job cancels two chunk checks into the box scan", func():
		expect(gathered == null, "the cancelled gather returns null")
		expect(job.checks == stops_after + 1, "the gather stops at the requested checkpoint")
		expect(job.checks > candidate_checks + 1, "the stop lands inside the box scan")
		expect(job.gather_reads > 0 and job.gather_reads < full_reads, "the stopped scan made only part of the reads")
		print("MEASURE terrain_occupancy cancel: cells=%d stops_after=%d checks=%d reads=%d of %d stopped %d us of a full %d us gather" % [
			cells.size(), stops_after, job.checks, job.gather_reads, full_reads, stopped_us, full_us,
		])
	)
	step("When the same job runs from its entry", func():
		var entry: Variant = _job(source.copy_frame(), cells, int(fixture["passes"]), fixture["weights"], true)
		entry.stops_after = 0
		entry.run()
		expect(entry.cancelled, "the pre-cancelled job reports its cancellation")
		expect(entry.changed_chunks.is_empty(), "the pre-cancelled job writes nothing")
		expect(entry.changed_chunks.is_empty(), "the pre-cancelled job publishes no chunk")
	)
	step("When a full job runs on the same fixture", func():
		var done: Variant = _job(source.copy_frame(), cells, int(fixture["passes"]), fixture["weights"], true)
		done.stops_after = 100000
		done.run()
		expect(not done.cancelled, "the uncancelled job completes")
	)
	step("Then the cancelled jobs left the source untouched", func():
		expect(source.count() == before, "a cancelled gather writes no cell")
	)


func _job(frame: VoxelFrame, cells: Array, passes: int, weights := {}, cancelling := false) -> Variant:
	var job: Variant = CancelJob.new() if cancelling else TERRAIN.SmoothJob.new()
	job.edited_frame = frame
	job.fields = [{"cells": cells, "weights": weights.duplicate()}]
	job.passes = passes
	job.radius = SmoothOperation.KERNEL_RADIUS
	job.remove_threshold = SmoothOperation.REMOVE_THRESHOLD
	job.add_threshold = SmoothOperation.ADD_THRESHOLD
	return job

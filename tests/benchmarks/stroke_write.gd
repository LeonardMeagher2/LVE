extends "res://tests/test.gd"


const BrushScript := preload("res://plugins/brush/BrushTool.gd")
const BrushSettings := preload("res://plugins/brush/BrushToolSettings.gd")

const DIAMETER := 64
const CENTERS := 4
const MODEL := 64
const SAMPLES := 5

var _offsets: Array[Vector3i] = []


func _ready() -> void:
	timeout = 300.0
	test("maximum-diameter stroke write cost", _measure, "stroke_write")


func _measure() -> void:
	step("Given a 64-cube model and a maximum-diameter material", func():
		var material := VoxelFrame.material(Color.WHITE)
		var cells := {}
		for z in MODEL:
			for y in MODEL:
				for x in MODEL:
					cells[Vector3i(x, y, z)] = material
		base_frame = VoxelFrame.new()
		base_frame.set_cells(cells)
		stroke_material = VoxelFrame.material(Color.RED)
		expect(base_frame.count() == MODEL * MODEL * MODEL, "the model holds every cell")
	)
	step("When the stroke change set is built", func():
		_offsets = _sphere_offsets(DIAMETER)
		var centers: Array[Vector3i] = []
		for center_index in CENTERS:
			centers.append(Vector3i(16 + center_index * 8, 32, 32))
		var started := Time.get_ticks_usec()
		var offset_triples := VoxelChangeSet.pack_cells(_offsets)
		var center_triples := VoxelChangeSet.pack_cells(centers)
		changes = VoxelChangeSet.new()
		var built := changes.add_offsets(offset_triples, center_triples, stroke_material)
		build_us = Time.get_ticks_usec() - started
		expect(built, "the bulk stroke build succeeds")
		expect(changes.chunk_count() > 0, "the stroke spans chunks")
	)
	step("Then the bulk build matches the per-cell build", func():
		_expect_bulk_parity()
	)
	step("Then the change set is applied to a copy of the model", func():
		var samples: Array[int] = []
		for index in SAMPLES:
			var frame := VoxelFrame.job_frame(base_frame)
			var started := Time.get_ticks_usec()
			frame.set_change_set(changes, null, stroke_material)
			samples.append(Time.get_ticks_usec() - started)
		samples.sort()
		applied_us = samples[samples.size() / 2]
		print("MEASURE stroke_write shape: diameter %d offsets %d cells %d centers %d build %d us" % [
			DIAMETER, _offsets.size(), changes.write_count, CENTERS, build_us,
		])
		print("MEASURE stroke_write native=%s apply: min %d us median %d us max %d us" % [
			str(LVENativeKernels.available()), samples[0], applied_us, samples[samples.size() - 1],
		])
	)
	step("Then a real brush job reports its whole stamp cost", func():
		_measure_brush_job()
	)


func _expect_bulk_parity() -> void:
	var offsets := _sphere_offsets(9)
	var centers: Array[Vector3i] = [Vector3i.ZERO, Vector3i(3, 0, 0), Vector3i(-2, 1, 0)]
	var offset_triples := VoxelChangeSet.pack_cells(offsets)
	var center_triples := VoxelChangeSet.pack_cells(centers)
	var bulk := VoxelChangeSet.new()
	expect(bulk.add_offsets(offset_triples, center_triples, stroke_material), "the uniform bulk build succeeds")
	var reference := VoxelChangeSet.new()
	for center in centers:
		for offset in offsets:
			reference.add(center + offset, stroke_material)
	expect(bulk.to_dictionary() == reference.to_dictionary(), "the uniform bulk build matches the per-cell build")

	var second := VoxelFrame.material(Color.GREEN)
	var offset_ids := PackedInt32Array()
	offset_ids.resize(offsets.size())
	var patterned := VoxelChangeSet.new()
	for index in offsets.size():
		offset_ids[index] = patterned.material_id(second if index % 2 == 0 else stroke_material)
	expect(patterned.add_offset_ids(offset_triples, center_triples, offset_ids), "the per-offset bulk build succeeds")
	var pattern_reference := VoxelChangeSet.new()
	for center in centers:
		for index in offsets.size():
			pattern_reference.add(center + offsets[index], second if index % 2 == 0 else stroke_material)
	expect(patterned.to_dictionary() == pattern_reference.to_dictionary(), "the per-offset bulk build matches the per-cell build")

	var existing := VoxelFrame.new()
	existing.set_cell(Vector3i.ZERO, stroke_material)
	existing.set_cell(Vector3i(1, 0, 0), stroke_material)
	var filtered := VoxelChangeSet.new()
	expect(filtered.add_offsets(offset_triples, center_triples, stroke_material, existing), "the existing-only bulk build succeeds")
	var filtered_reference := VoxelChangeSet.new()
	for center in centers:
		for offset in offsets:
			var cell := center + offset
			if existing.has(cell):
				filtered_reference.add(cell, stroke_material)
	expect(filtered.to_dictionary() == filtered_reference.to_dictionary(), "the existing-only bulk build matches the per-cell build")


func _measure_brush_job() -> void:
	var pattern := {}
	for offset in _offsets:
		pattern[offset] = Color.WHITE
	var centers: Array[Vector3i] = []
	for center_index in CENTERS:
		centers.append(Vector3i(16 + center_index * 8, 32, 32))
	var samples: Array[int] = []
	var cell_count := 0
	for index in SAMPLES:
		var job := BrushScript.BrushJob.new()
		job.centers = centers
		job.pattern = pattern
		job.offsets = _offsets
		job.diameter = DIAMETER
		job.shape = BrushSettings.BrushShape.SPHERE
		job.material = stroke_material
		job.edited_frame = VoxelFrame.job_frame(base_frame)
		var started := Time.get_ticks_usec()
		job.run()
		samples.append(Time.get_ticks_usec() - started)
		cell_count = job.cell_changes.write_count
	samples.sort()
	print("MEASURE stroke_write brushjob: cells %d min %d us median %d us max %d us" % [
		cell_count, samples[0], samples[samples.size() / 2], samples[samples.size() - 1],
	])


func _sphere_offsets(diameter: int) -> Array[Vector3i]:
	var radius := (diameter - 1) * 0.5
	var limit := ceili(radius)
	var offsets: Array[Vector3i] = []
	for z in range(-limit, limit + 1):
		for y in range(-limit, limit + 1):
			for x in range(-limit, limit + 1):
				if Vector3(x, y, z).length() <= radius + 0.5:
					offsets.append(Vector3i(x, y, z))
	return offsets


var base_frame: VoxelFrame
var stroke_material: PackedFloat32Array
var changes: VoxelChangeSet
var build_us := 0
var applied_us := 0

extends "res://tests/test.gd"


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
		changes = VoxelChangeSet.new()
		var started := Time.get_ticks_usec()
		for center_index in CENTERS:
			var center := Vector3i(16 + center_index * 8, 32, 32)
			for offset in _offsets:
				changes.add(center + offset, stroke_material)
		build_us = Time.get_ticks_usec() - started
		expect(changes.chunk_count() > 0, "the stroke spans chunks")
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
			DIAMETER, _offsets.size(), changes.cell_count, CENTERS, build_us,
		])
		print("MEASURE stroke_write native=%s apply: min %d us median %d us max %d us" % [
			str(LVENativeKernels.available()), samples[0], applied_us, samples[samples.size() - 1],
		])
	)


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

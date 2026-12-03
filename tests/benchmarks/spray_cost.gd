extends "res://tests/test.gd"


const SpraySampler := preload("res://plugins/paint/SpraySampler.gd")
const VoxelBrushSize := preload("res://Globals/State/Tools/VoxelBrushSize.gd")
const VoxelPreview := preload("res://Globals/Rendering/VoxelPreview.gd")

const SEED := 20261025
const WIDTHS := [1, 9, 17, 33, 64]
const AB_SAMPLES := 5
const AB_WARMUPS := 1

var frame: VoxelFrame
var _sink := 0
var _compared := 0
var _failures := 0


func _ready() -> void:
	timeout = 120.0
	test("the indexed spray holds exposed cells at every width", _cost, "spray_cost")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.clear_selection()
	State.undo_redo.clear_history()
	frame = State.get_current_voxel_frame()
	await get_tree().process_frame


func _cost() -> void:
	_compared = 0
	_failures = 0
	step("Given dense, plate, and sparse fixtures at every width", func():
		for fixture in ["dense", "plate", "sparse"]:
			for width in WIDTHS:
				var center := _rebuild_fixture(fixture)
				var cache := SpraySampler.ShapeCache.new()
				var live_report := {}
				var cold_live := _time_live(center, width, cache, live_report)
				print("MEASURE spray_cost %s/%d cold: live %d us, index_builds=%d grid_reads=%d row_ops=%d" % [
					fixture, width, cold_live,
					int(live_report.get("index_builds", 0)), int(live_report.get("index_grid_reads", 0)),
					int(live_report.get("row_ops", 0)),
				])
				_compared += 1
				if not _valid_sample(_live_sample(center, width, cache), center, width):
					_failures += 1
				for _warmup in AB_WARMUPS:
					_time_live(center, width, cache)
				var live_times: Array[int] = []
				for _sample in AB_SAMPLES:
					live_times.append(_time_live(center, width, cache))
				var live_median := _median(live_times)
				print("MEASURE spray_cost %s/%d: live %d us, samples %d" % [
					fixture, width, live_median, live_times.size(),
				])
	)
	step("Then every sampled batch holds distinct exposed cells inside its search sphere", func():
		expect(_compared == 3 * WIDTHS.size(), "every fixture and width sampled")
		expect(_failures == 0, "every sample holds distinct exposed occupied cells inside the search sphere")
	)


func _rebuild_fixture(fixture: String) -> Vector3i:
	if fixture == "dense":
		_new_frame()
		_fill_box(Vector3i.ZERO, Vector3i.ONE * 63, VoxelFrame.material(Color.BLUE))
		frame.restore(frame.chunks)
		return Vector3i(32, 63, 32)
	if fixture == "plate":
		_new_frame()
		_fill_box(Vector3i.ZERO, Vector3i(127, 0, 127), VoxelFrame.material(Color.BLUE))
		frame.restore(frame.chunks)
		return Vector3i(64, 0, 64)
	_use_sparse()
	return Vector3i.ZERO


func _live_sample(center: Vector3i, width: int, cache, report := {}) -> Array[Vector3i]:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	return SpraySampler.sample(center, frame, VoxelFrame.EditContext.new(), 1, width, 8, rng, VoxelFrame.material(Color.WHITE), cache, null, report)


func _valid_sample(cells: Array[Vector3i], center: Vector3i, width: int) -> bool:
	if cells.size() > 8:
		return false
	if cells.is_empty():
		for offset: Vector3i in VoxelBrushSize.sphere_offsets(width):
			var cell := center + offset
			if frame.has(cell) and _exposed(cell):
				return false
		return true
	var seen := {}
	for cell: Vector3i in cells:
		if seen.has(cell):
			return false
		seen[cell] = true
		if not frame.has(cell):
			return false
		if not _exposed(cell):
			return false
		if not VoxelBrushSize.contains_sphere(width, cell - center):
			return false
	return true


func _exposed(cell: Vector3i) -> bool:
	for direction in VoxelFrame.DIRECTIONS:
		if not frame.has(cell + direction):
			return true
	return false


func _time_live(center: Vector3i, width: int, cache, report := {}) -> int:
	var started := Time.get_ticks_usec()
	var cells := _live_sample(center, width, cache, report)
	var payload := VoxelPreview.build_solid_payload(cells, Color.WHITE)
	_sink = payload.spots.size()
	return Time.get_ticks_usec() - started


func _new_frame() -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()


func _fill_box(min_cell: Vector3i, max_cell: Vector3i, cell_material: PackedFloat32Array) -> void:
	var min_chunk := VoxelFrame.chunk_position(min_cell)
	var max_chunk := VoxelFrame.chunk_position(max_cell)
	for cz in range(min_chunk.z, max_chunk.z + 1):
		for cy in range(min_chunk.y, max_chunk.y + 1):
			for cx in range(min_chunk.x, max_chunk.x + 1):
				var location := Vector3i(cx, cy, cz)
				var chunk: VoxelFrame.Chunk = frame.chunks.get(location)
				if chunk == null:
					chunk = VoxelFrame.Chunk.new()
					chunk.location = location
					frame.chunks[location] = chunk
				var origin := location * VoxelFrame.CHUNK_SIZE
				var low := Vector3i(maxi(min_cell.x, origin.x), maxi(min_cell.y, origin.y), maxi(min_cell.z, origin.z)) - origin
				var high := Vector3i(mini(max_cell.x, origin.x + VoxelFrame.CHUNK_SIZE - 1), mini(max_cell.y, origin.y + VoxelFrame.CHUNK_SIZE - 1), mini(max_cell.z, origin.z + VoxelFrame.CHUNK_SIZE - 1)) - origin
				if low.x > high.x or low.y > high.y or low.z > high.z:
					continue
				var count := 0
				if low == Vector3i.ZERO and high == Vector3i.ONE * (VoxelFrame.CHUNK_SIZE - 1):
					chunk.grid.fill(1)
					count = VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE
				else:
					for lz in range(low.z, high.z + 1):
						for ly in range(low.y, high.y + 1):
							for lx in range(low.x, high.x + 1):
								chunk.grid[VoxelFrame.Chunk.cell_slot(Vector3i(lx, ly, lz))] = 1
								count += 1
				chunk.materials = cell_material.duplicate()
				chunk.shared_materials = true
				chunk.occupied_count = count
				chunk.voxel_revision = 1
				chunk.bounds_dirty = false
				chunk.occupied_bounds = AABB(Vector3(origin + low) - Vector3.ONE * 0.5, Vector3(high - low + Vector3i.ONE))


func _use_sparse() -> void:
	_new_frame()
	var cells := {}
	for index in 40:
		var cell := Vector3i(index * 3 - 60, 0, (index % 7) * 5 - 15)
		cells[cell] = VoxelFrame.material(Color.BLUE)
	cells[Vector3i.ZERO] = VoxelFrame.material(Color.BLUE)
	frame.set_cells(cells)
	State.document._bounds_dirty = true


func _median(values: Array[int]) -> int:
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2]

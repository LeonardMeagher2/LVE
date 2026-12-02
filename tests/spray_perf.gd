extends "res://tests/test.gd"


const VoxelBrushSize := preload("res://Globals/State/Tools/VoxelBrushSize.gd")
const SpraySampler := preload("res://plugins/paint/SpraySampler.gd")

const SEED := 20261020
const AB_SAMPLES := 5
const AB_WARMUPS := 1
const SETTINGS := [[1, 9, 8], [8, 17, 16], [32, 33, 64]]
const SETTING_NAMES := ["default", "medium", "max"]

var _settings := preload("res://plugins/paint/PaintSettings.tres")

var tool: Node3D
var frame: VoxelFrame
var _cursor: MeshInstance3D
var _sink := 0
var _sample_compared := 0
var _sample_failures := 0
var _hover_compared := 0


func _ready() -> void:
	timeout = 110.0
	test("the spray sample stays on exposed occupied cells at every setting", _perf, "spray_perf")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.clear_selection()
	State.undo_redo.clear_history()
	State.symmetry_axes = 0
	State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	State.current_color = Color.RED
	_settings.diameter = 1
	_settings.spot_diameter = 1
	_settings.spray_size = 9
	_settings.speed = 8
	select_toolbar_item("paint", "Spray Can")
	tool = plugin("PaintPlugin")._spray_tool
	_cursor = tool.get_node("Cursor")
	frame = State.get_current_voxel_frame()
	await get_tree().process_frame


func _dense_cells(half: int) -> Dictionary:
	var cells := {}
	for x in range(-half, half + 1):
		for y in range(-half, half + 1):
			for z in range(-half, half + 1):
				cells[Vector3i(x, y, z)] = VoxelFrame.material(Color.BLUE)
	return cells


func _plate_cells() -> Dictionary:
	var cells := {}
	for x in range(-32, 33):
		for z in range(-32, 33):
			cells[Vector3i(x, 0, z)] = VoxelFrame.material(Color.BLUE)
	return cells


func _sparse_cells() -> Dictionary:
	var cells := {}
	for index in 40:
		cells[Vector3i(index * 3, 0, (index % 7) * 5)] = VoxelFrame.material(Color.BLUE)
	return cells


func _use_fixture(cells: Dictionary) -> void:
	State.document = VoxelDocument.new()
	frame = State.get_current_voxel_frame()
	frame.set_cells(cells)
	State.document._bounds_dirty = true


func _identity_context() -> VoxelFrame.EditContext:
	return VoxelFrame.EditContext.new()


func _live_sample(center: Vector3i, context: VoxelFrame.EditContext, seed_value: int) -> Array[Vector3i]:
	tool.seed_spray(seed_value)
	tool._batch_material = VoxelFrame.material(Color.WHITE)
	return tool._sample(center, frame, context)


func _valid_sample(cells: Array[Vector3i], center: Vector3i, context: VoxelFrame.EditContext) -> bool:
	var reach := VoxelBrushSize.reach(_settings.spray_size) + VoxelBrushSize.reach(_settings.spot_diameter)
	var limit := reach * reach
	if cells.is_empty():
		return not _has_pool(center, context, reach, limit)
	var seen := {}
	for cell: Vector3i in cells:
		if seen.has(cell):
			return false
		seen[cell] = true
		if not frame.has(cell):
			return false
		if not _exposed(cell):
			return false
		if Vector3(cell - center).length_squared() > limit:
			return false
		if context != null and not context.selection.is_empty() and not context.selection.has(cell):
			return false
	return true


func _exposed(cell: Vector3i) -> bool:
	for direction in VoxelFrame.DIRECTIONS:
		if not frame.has(cell + direction):
			return true
	return false


func _has_pool(center: Vector3i, context: VoxelFrame.EditContext, reach: int, limit: int) -> bool:
	for x in range(-reach, reach + 1):
		for y in range(-reach, reach + 1):
			for z in range(-reach, reach + 1):
				if x * x + y * y + z * z > limit:
					continue
				var cell := center + Vector3i(x, y, z)
				if not frame.has(cell) or not _exposed(cell):
					continue
				if context != null and not context.selection.is_empty() and not context.selection.has(cell):
					continue
				return true
	return false


func _time_live(center: Vector3i, context: VoxelFrame.EditContext, seed_value: int) -> int:
	var started := Time.get_ticks_usec()
	var cells := _live_sample(center, context, seed_value)
	_sink = cells.size()
	return Time.get_ticks_usec() - started


func _measure_sample(label: String, center: Vector3i) -> void:
	var context := _identity_context()
	var sample := _live_sample(center, context, SEED)
	_sample_compared += 1
	if not _valid_sample(sample, center, context):
		_sample_failures += 1
	var live_times: Array[int] = []
	for warmup in AB_WARMUPS:
		_time_live(center, context, SEED)
	for _index in AB_SAMPLES:
		live_times.append(_time_live(center, context, SEED))
	var live_median := _median(live_times)
	print("MEASURE spray sample %s: cells=%d live %d us, samples %d" % [
		label, frame.count(), live_median, live_times.size(),
	])


func _time_old_hover() -> int:
	var started := Time.get_ticks_usec()
	var holds := true
	for cell in tool._batch_cells:
		if not frame.has(cell):
			holds = false
			break
	var spots := {}
	var color := Color.WHITE
	for cell in tool._batch_cells:
		spots[cell] = color
	var same: bool = spots.size() == tool._batch_cells.size()
	if same:
		for cell in tool._batch_cells:
			if not spots.has(cell):
				same = false
				break
	_cursor.set_brush_material(tool._batch_material)
	_sink = spots.size() if holds and same else -1
	return Time.get_ticks_usec() - started


func _time_new_hover() -> int:
	var started := Time.get_ticks_usec()
	tool.update_visual(tool._last_pick)
	_sink = tool._batch_cells.size()
	return Time.get_ticks_usec() - started


func _measure_hover(label: String, center: Vector3i) -> void:
	var pick := PickResult.new()
	pick.target = center
	pick.hit = center
	var started := Time.get_ticks_usec()
	tool.update_visual(pick)
	var request_us := Time.get_ticks_usec() - started
	_hover_compared += 1
	var reach := VoxelBrushSize.reach(_settings.spray_size) + VoxelBrushSize.reach(_settings.spot_diameter)
	var estimate := SpraySampler.occupied_estimate(frame, center, reach)
	if tool._hover_sample_job != null:
		print("MEASURE spray hover %s: worker queue (inline path off), request %d us, estimate %d, work %d, spot %d, search %d, speed %d, batch=%d" % [
			label, request_us, estimate, tool.last_work_estimate, _settings.spot_diameter, _settings.spray_size, _settings.speed, tool._batch_cells.size(),
		])
		return
	var old_times: Array[int] = []
	var new_times: Array[int] = []
	for warmup in AB_WARMUPS:
		_time_old_hover()
		_time_new_hover()
	for sample in AB_SAMPLES:
		if sample % 2 == 0:
			old_times.append(_time_old_hover())
			new_times.append(_time_new_hover())
		else:
			new_times.append(_time_new_hover())
			old_times.append(_time_old_hover())
	var old_median := _median(old_times)
	var new_median := _median(new_times)
	print("MEASURE spray hover A/B %s: cells=%d estimate=%d work=%d old %d us, new %d us, gain %.2fx, samples %d/%d" % [
		label, tool._batch_cells.size(), estimate, tool.last_work_estimate, old_median, new_median,
		float(old_median) / maxf(1.0, float(new_median)), old_times.size(), new_times.size(),
	])


func _perf() -> void:
	_sample_compared = 0
	_sample_failures = 0
	_hover_compared = 0
	step("When the live sampler runs on the dense, plate, and sparse fixtures at every setting", func():
		for fixture in ["dense", "plate", "sparse"]:
			if fixture == "dense":
				_use_fixture(_dense_cells(16))
			elif fixture == "plate":
				_use_fixture(_plate_cells())
			else:
				_use_fixture(_sparse_cells())
			for setting in SETTINGS.size():
				_settings.spot_diameter = SETTINGS[setting][0]
				_settings.spray_size = SETTINGS[setting][1]
				_settings.speed = SETTINGS[setting][2]
				_measure_sample("%s/%s" % [fixture, SETTING_NAMES[setting]], Vector3i.ZERO)
				_measure_hover("%s/%s" % [fixture, SETTING_NAMES[setting]], Vector3i.ZERO)
	)
	step("Then every timed sample stays on exposed occupied cells", func():
		expect(_sample_compared == 9, "every fixture and setting sampled its batch")
		expect(_sample_failures == 0, "every timed sample holds distinct exposed occupied cells inside its search sphere")
		expect(_hover_compared == 9, "every fixture and setting measured its hover")
	)


func _median(samples: Array[int]) -> int:
	var sorted := samples.duplicate()
	sorted.sort()
	return sorted[sorted.size() / 2]

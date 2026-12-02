extends "res://tests/test.gd"


const ProbeScript := preload("./terrain_normals_probe.gd")


class CancelJob extends VoxelFrame.EditJob:
	var calls := 0
	var limit := 0

	func checkpoint(_completed: int) -> bool:
		calls += 1
		return calls <= limit

var _settings := preload("res://plugins/Terrain/TerrainSettings.tres")
var _viewport: SubViewport
var _tool
var _frame: VoxelFrame
var _press := Vector2.ZERO
var _burial := {}


func _ready() -> void:
	test("Surface reads a non-cardinal normal and locks it for the stroke", _surface_gradient, "surface_gradient")
	test("the native surface walk finds open surfaces on a rough fixture", _surface_along_behaviour, "surface_along_parity")
	test("the native smooth fields keep weights inside their context", _smooth_fields_behaviour, "smooth_fields_parity")
	test("the native sample map anchors live surfaces on a rough fixture", _sample_map_behaviour, "sample_map_parity")
	test("the native sample map discards a surface buried by the cell-centre step", _burial_behaviour, "burial_parity")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.clear_selection()
	State.undo_redo.clear_history()
	State.symmetry_axes = 0
	State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	State.current_color = Color.from_rgba8(200, 60, 60)
	State.floor_axis = Vector3.Axis.AXIS_Y
	State.floor_index = 0
	_settings.tool = _settings.Tools.BUILD
	_settings.build_mode = _settings.BuildMode.ADD
	_settings.radius = 7
	_settings.strength = 1.0
	_settings.falloff = 0.0
	_viewport = editor_viewport()
	_viewport.get_parent().stretch = false
	_viewport.size = Vector2i(800, 500)
	activate_tool("terrain")
	var terrain := plugin("TerrainPlugin")
	terrain.activate_tool()
	terrain.deactivate_tool()
	_tool = preload("res://plugins/Terrain/TerrainTool.tscn").instantiate()
	_tool.set_script(ProbeScript)
	if _tool._settings == null:
		_tool._settings = _settings
	terrain.add_editor_node(_tool)
	_tool.set_process(true)
	_frame = State.get_current_voxel_frame()
	_burial = {}
	camera_rig().is_orthogonal = true
	camera_rig().set_view("top")
	await get_tree().process_frame


func after_test() -> void:
	if is_instance_valid(_tool):
		if _tool._edit != null:
			_tool.finish_on_switch()
			await _wait_idle()
		plugin("TerrainPlugin").remove_editor_node(_tool)
		_tool.free()
	_tool = null


func _surface_gradient() -> void:
	step("Given a two-level step and the Surface source", func():
		_view("top")
		_stair()
		_settings.tool = _settings.Tools.SMOOTH
		_settings.radius = 7
		_press = _pos(Vector3(0, 1, 0))
		_tool.reset_normals_probe()
	)
	step("When the user hovers over the step edge", func():
		_hover(_press)
	)
	step("Then the hover poses the cheap face frame and reads no surface", func():
		expect(_tool.surface_calls == 0, "the hover reads no pick surface")
		expect(_tool.surface_frames == 0, "the hover read no surface")
	)
	step("When the user presses", func():
		_button(true, _press)
	)
	step("Then the press locks a surface frame frame", func():
		expect(_tool._stroke_frame != null, "the press opens a stroke frame")
		expect(_tool._stroke_frame.follows_surface, "the Surface source reads the local surface")
		expect(_tool.surface_frames >= 1, "the press returned a surface frame")
		expect(absf(_tool._stroke_frame.normal.y) < 0.995, "the surface normal is not the flat face normal")
		_button(false, _press)
	)
	await _wait_idle()


func _view(view: String) -> void:
	State.floor_axis = _floor_axis(view)
	camera_rig().set_view(view)
	camera_rig().is_orthogonal = true


func _floor_axis(view: String) -> int:
	if view in ["top", "bottom"]:
		return Vector3.Axis.AXIS_Y
	if view in ["front", "back"]:
		return Vector3.Axis.AXIS_Z
	return Vector3.Axis.AXIS_X


func _axis_of(view: String) -> int:
	return _floor_axis(view)


func _pos(world: Vector3) -> Vector2:
	return camera_rig().unproject_position(world)


func _button(pressed: bool, pos: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.pressed = pressed
	event.position = pos
	_viewport.push_input(event)


func _hover(pos: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = pos
	_viewport.push_input(event)


func _wait_idle() -> void:
	while _tool._edit != null:
		await get_tree().process_frame


func _stair() -> void:
	var changes := {}
	for x in range(-4, 1):
		for z in range(-3, 4):
			changes[Vector3i(x, 0, z)] = VoxelFrame.material(Color.WHITE)
	for x in range(1, 5):
		for z in range(-3, 4):
			changes[Vector3i(x, 0, z)] = VoxelFrame.material(Color.WHITE)
			changes[Vector3i(x, 1, z)] = VoxelFrame.material(Color.WHITE)
	_frame.set_cells(changes)
	sync_viewport()


func _flat_plate() -> void:
	var changes := {}
	for x in range(-34, 35):
		for z in range(-34, 35):
			changes[Vector3i(x, 0, z)] = VoxelFrame.material(Color.WHITE)
	_frame.set_cells(changes)
	sync_viewport()


func _solid_block() -> void:
	State.document = VoxelDocument.new()
	_frame = State.get_current_voxel_frame()
	var changes := {}
	for x in range(-3, 4):
		for y in range(-3, 4):
			for z in range(-3, 4):
				changes[Vector3i(x, y, z)] = VoxelFrame.material(Color.WHITE)
	_frame.set_cells(changes)
	sync_viewport()


func _spike() -> void:
	State.document = VoxelDocument.new()
	_frame = State.get_current_voxel_frame()
	var changes := {}
	for x in range(-4, 5):
		for z in range(-4, 5):
			changes[Vector3i(x, 0, z)] = VoxelFrame.material(Color.from_rgba8(90, 160, 220))
	for y in range(1, 7):
		changes[Vector3i(0, y, 0)] = VoxelFrame.material(Color.from_rgba8(90, 160, 220))
	_frame.set_cells(changes)
	sync_viewport()


func _surface_along_behaviour() -> void:
	expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native terrain walk is loaded")
	var changes := {}
	var material := VoxelFrame.material(Color.WHITE)
	for x in range(-21, 22):
		for z in range(-21, 22):
			var height := posmod(x * 7 + z * 13, 5)
			for y in range(-1, height + 1):
				changes[Vector3i(x, y, z)] = material
	for y in range(-2, 5):
		changes[Vector3i(9, y, -9)] = material
	changes[Vector3i(0, 7, 0)] = material
	changes[Vector3i(48, 0, 48)] = material
	_frame.set_cells(changes)
	sync_viewport()
	var checked := 0
	var buried := 0
	var context := TerrainQueryContext.new(_frame)
	var normals: Array[Vector3] = [
		Vector3.UP, Vector3.DOWN, Vector3.RIGHT, Vector3.LEFT, Vector3.BACK, Vector3.FORWARD,
		Vector3(0.3, 1.0, 0.2).normalized(), Vector3(1.0, 0.25, -0.4).normalized(),
	]
	for x in range(-21, 22, 7):
		for z in range(-21, 22, 7):
			for y in [-2, 1, 4, 9, 20]:
				var point := Vector3(float(x) + 0.25, float(y) + 0.75, float(z) + 0.5)
				for normal in normals:
					for depth in [1, 3, 8, 32]:
						var surface := TerrainGeometry.surface_along(_frame, point, normal, depth)
						if surface == VoxelPicking.NONE:
							continue
						checked += 1
						if not TerrainGeometry.is_occupied(_frame, {}, surface):
							buried += 1
						elif TerrainGeometry.is_occupied(_frame, {}, TerrainGeometry.next_cell(surface, normal, point)):
							buried += 1
	expect(checked > 100, "the walk finds many surfaces on the rough fixture")
	expect(buried == 0, "every found surface is occupied and open toward its normal")
	var probe_point := Vector3(0.25, 4.75, 0.25)
	var probe_surface := TerrainGeometry.surface_along(_frame, probe_point, Vector3.UP, 8)
	expect(probe_surface == Vector3i(0, 7, 0), "the walk finds the raised cell above the probe ray")
	var capped := TerrainGeometry.surface_along(_frame, probe_point, Vector3.UP, 1)
	expect(capped == VoxelPicking.NONE, "a shallow walk stops before the far raised cell")
	var outside := TerrainGeometry.surface_along(_frame, Vector3(100.25, 0.75, 100.25), Vector3.UP, 32, context)
	expect(outside == VoxelPicking.NONE, "the query context rejects a point outside its bounds")


func _smooth_contexts() -> Array:
	var out := []
	out.append({"context": null, "center": Vector3(0.75, 0.25, -0.5)})
	out.append({"context": VoxelFrame.EditContext.new(), "center": Vector3(3.25, 1.75, 2.25)})
	var mirror := VoxelFrame.EditContext.new()
	mirror.axes = 3
	mirror.origin_twice = Vector3i(1, 0, -3)
	out.append({"context": mirror, "center": Vector3(-4.25, 2.75, 5.25)})
	var selected := VoxelFrame.EditContext.new()
	var selection := {}
	for x in range(-3, 4):
		for z in range(-3, 4):
			selection[Vector3i(x, 0, z)] = true
	selection[Vector3i(7, 1, -7)] = true
	selected.selection = selection
	out.append({"context": selected, "center": Vector3(0.75, 0.25, 0.75)})
	var sliced := VoxelFrame.EditContext.new()
	sliced.slice_axis = 1
	sliced.slice_index = -2
	sliced.slice_count = 4
	out.append({"context": sliced, "center": Vector3(1.25, 0.5, 1.25)})
	var bounded := VoxelFrame.EditContext.new()
	bounded.bounded_axes = 5
	bounded.bounds_min = Vector3i(-2, -2, -2)
	bounded.bounds_max = Vector3i(3, 3, 3)
	out.append({"context": bounded, "center": Vector3(0.5, 0.5, 0.5)})
	return out


func _smooth_fields_behaviour() -> void:
	expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native smooth field is loaded")
	var cell_count := 0
	var bad_weight := 0
	var outside := 0
	var field_count := 0
	for radius in [1, 2, 5, 9, 16, 32]:
		for falloff in [0.0, 0.5, 1.0]:
			for scenario in _smooth_contexts():
				var context: VoxelFrame.EditContext = scenario["context"]
				var fields := TerrainPreview.compute_smooth_fields(scenario["center"], radius, falloff, context)
				field_count += fields.size()
				if fields.size() != TerrainPreview.masks_for(context).size():
					outside += 1
				for field: Dictionary in fields:
					var cells: Array = field["cells"]
					var weights: Dictionary = field["weights"]
					for cell: Vector3i in cells:
						cell_count += 1
						var weight := float(weights.get(cell, 0.0))
						if weight <= 0.0 or weight > 1.000001:
							bad_weight += 1
						if context != null and not context.allows(cell):
							outside += 1
						if context != null and not TerrainGeometry.allows(context.selection, cell):
							outside += 1
	expect(cell_count > 0, "the smooth fields hold cells on the fixtures")
	expect(field_count > 0, "the smooth fields cover every symmetry mask")
	expect(bad_weight == 0, "every smooth cell carries a positive weight of at most one")
	expect(outside == 0, "every smooth cell stays inside the selection, bounds and field count")
	var cancelled := CancelJob.new()
	cancelled.limit = 0
	var stopped := TerrainPreview.compute_smooth_fields(Vector3(2.25, 0.75, -3.25), 9, 0.5, VoxelFrame.EditContext.new(), cancelled)
	expect(stopped.is_empty(), "a cancelled smooth gather returns no fields")
	expect(cancelled.calls > 0, "a cancelled smooth gather checks the job")
	var complete := CancelJob.new()
	complete.limit = 100000
	var complete_fields := TerrainPreview.compute_smooth_fields(Vector3(2.25, 0.75, -3.25), 9, 0.5, VoxelFrame.EditContext.new(), complete)
	expect(not complete_fields.is_empty(), "an uncancelled smooth gather returns its fields")


func _sample_map_behaviour() -> void:
	expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native sample map is loaded")
	var changes := {}
	var material := VoxelFrame.material(Color.WHITE)
	for x in range(-21, 22):
		for z in range(-21, 22):
			var height := posmod(x * 7 + z * 13, 5)
			for y in range(-1, height + 1):
				changes[Vector3i(x, y, z)] = material
	_frame.set_cells(changes)
	sync_viewport()
	var base := TerrainFrame.from_face(Vector3i(0, 4, 0), Vector3i(0, 1, 0))
	var mirror := VoxelFrame.EditContext.new()
	mirror.axes = 3
	mirror.origin_twice = Vector3i(1, 0, -3)
	var contexts: Array = [null, VoxelFrame.EditContext.new(), mirror]
	var center := Vector3(0.25, 4.75, 0.25)
	var checked := 0
	var invalid := 0
	var empty := 0
	var base_total := 0
	for radius in [1, 4, 9, 16]:
		for falloff in [0.0, 0.5]:
			for context: VoxelFrame.EditContext in contexts:
				var bases := TerrainPreview.SurfaceCache.new()
				var samples := TerrainPreview.compute_sample_map(_frame, base, center, radius, falloff, context, 16, {}, null, null, bases, 1, 0, {})
				base_total += bases.surfaces.size()
				if samples.is_empty():
					empty += 1
					continue
				for anchor: Vector3i in samples:
					var sample: Dictionary = samples[anchor]
					checked += 1
					if sample["anchor"] != anchor or not (sample["surface"] is Vector3i) or not (sample["base_key"] is Vector3i):
						invalid += 1
						continue
					var weight := float(sample["weight"])
					if weight <= 0.0 or weight > 1.000001:
						invalid += 1
					var surface: Vector3i = sample["surface"]
					if surface != VoxelPicking.NONE and not TerrainGeometry.is_occupied(_frame, {}, surface):
						invalid += 1
	expect(empty == 0, "every sample map holds samples on the rough fixture")
	expect(checked > 0, "the sample maps hold many anchors")
	expect(invalid == 0, "every sample carries its anchor, a live surface and a positive weight")
	expect(base_total > 0, "the sample maps record their base columns")
	var first := TerrainPreview.compute_sample_map(_frame, base, center, 4, 0.0, null, 16, {}, null, null, TerrainPreview.SurfaceCache.new(), 1, 0, {})
	var known := {}
	for anchor: Vector3i in first:
		known[anchor] = first[anchor]["surface"]
	var repeated := TerrainPreview.compute_sample_map(_frame, base, center, 4, 0.0, null, 16, known.duplicate(), null, null, TerrainPreview.SurfaceCache.new(), 1, 0, {})
	var kept := 0
	var changed := 0
	for anchor: Vector3i in known:
		if not repeated.has(anchor):
			changed += 1
			continue
		kept += 1
		if repeated[anchor]["surface"] != known[anchor]:
			changed += 1
	expect(kept > 0, "the known anchor cache keeps its anchors")
	expect(changed == 0, "every known anchor keeps its surface")


func _burial_behaviour() -> void:
	var normal := Vector3(0.25, 1.0, 0.125)
	var point := Vector3(0.0, -0.4375, 0.4375)
	var frame := TerrainFrame.new()
	frame.normal = normal
	frame.tangent_u = normal.cross(Vector3.RIGHT).normalized()
	frame.tangent_v = normal.cross(frame.tangent_u).normalized()
	frame.axis = TerrainGeometry.dominant_axis(normal)
	frame.sign = 1
	frame.origin = point
	frame.follows_surface = true
	step("Given one occupied cell with an occupied cell directly above it", func():
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native sample map is loaded")
		expect(TerrainGeometry.cardinal_axis(normal) < 0, "the frame normal is tilted off the axes")
		var changes := {}
		changes[Vector3i(0, 0, 0)] = VoxelFrame.material(Color.WHITE)
		changes[Vector3i(0, 1, 0)] = VoxelFrame.material(Color.WHITE)
		_frame.set_cells(changes)
		sync_viewport()
		expect(TerrainGeometry.cell_at(point) == Vector3i.ZERO, "the sample point rounds to the occupied cell")
		expect(TerrainGeometry.is_occupied(_frame, {}, Vector3i(0, 0, 0)), "the fixture fills the cell under the sample point")
		expect(TerrainGeometry.is_occupied(_frame, {}, Vector3i(0, 1, 0)), "the fixture fills the cell above the surface")
		expect(not TerrainGeometry.is_occupied(_frame, {}, Vector3i(0, 0, 1)), "the fixture leaves the sideways neighbour empty")
		expect(TerrainGeometry.next_cell(Vector3i(0, 0, 0), normal) == Vector3i(0, 1, 0), "the cell-centre origin steps into the occupied cell above")
		expect(TerrainGeometry.next_cell(Vector3i(0, 0, 0), normal, point) == Vector3i(0, 0, 1), "the sample point origin steps sideways into the empty cell")
	)
	step("When the kernel builds the sample map", func():
		var native_known := {}
		var native_bases := {}
		_burial["native"] = TerrainPreview.compute_sample_map(_frame, frame, point, 1, 0.0, null, 16, native_known, null, null, native_bases, 1, 0, {})
		_burial["bases"] = native_bases
	)
	step("Then the map discards the surface that the cell centre buries", func():
		var native: Variant = _burial["native"]
		expect(native is Dictionary, "the kernel returns a sample table")
		if not (native is Dictionary):
			return
		var samples: Dictionary = native
		expect(samples.size() == 1, "the single disk point yields one sample")
		var anchor := Vector3i(0, 0, 0)
		expect(samples.has(anchor), "the kernel anchors the sample on the occupied cell")
		if samples.has(anchor):
			expect(samples[anchor]["surface"] == VoxelPicking.NONE, "the kernel discards the surface buried by the cell-centre step")
		var bases: Dictionary = _burial["bases"]
		expect(not bases.is_empty(), "the map records the base column")
	)


func _near_cell(view: String) -> Vector3i:
	match view:
		"top":
			return Vector3i(0, 3, 0)
		"bottom":
			return Vector3i(0, -3, 0)
		"front":
			return Vector3i(0, 0, 3)
		"back":
			return Vector3i(0, 0, -3)
		"left":
			return Vector3i(-3, 0, 0)
	return Vector3i(3, 0, 0)

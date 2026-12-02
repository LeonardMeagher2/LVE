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
	test("the native surface walk matches the GDScript walk on a rough fixture", _surface_along_parity, "surface_along_parity")
	test("the native smooth fields match the GDScript gather for every context", _smooth_fields_parity, "smooth_fields_parity")
	test("the native sample map matches the GDScript sample map on a rough fixture", _sample_map_parity, "sample_map_parity")
	test("the native sample map discards a surface buried by the cell-centre step", _burial_parity, "burial_parity")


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


func _surface_along_parity() -> void:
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
	var compared := 0
	var mismatches := 0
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
						var g := point + Vector3(0.5, 0.5, 0.5)
						var origin_cell := Vector3i(floori(g.x), floori(g.y), floori(g.z))
						var expected := TerrainGeometry._surface_along_body(_frame, {}, point, normal, depth, origin_cell)
						var actual := TerrainGeometry.surface_along(_frame, point, normal, depth, {})
						compared += 1
						if expected != actual:
							mismatches += 1
						if depth == 8 and normal == Vector3.UP:
							var with_context := TerrainGeometry.surface_along(_frame, point, normal, depth, {}, context)
							if with_context != expected:
								mismatches += 1
	for extra: Vector3 in [Vector3(48.25, 0.75, 48.25), Vector3(48.75, 5.25, 48.25), Vector3(100.25, 0.75, 100.25)]:
		for normal: Vector3 in [Vector3.UP, Vector3.DOWN, Vector3(0.3, 1.0, 0.2).normalized()]:
			var g := extra + Vector3(0.5, 0.5, 0.5)
			var origin_cell := Vector3i(floori(g.x), floori(g.y), floori(g.z))
			var expected := TerrainGeometry._surface_along_body(_frame, {}, extra, normal, 32, origin_cell)
			var actual := TerrainGeometry.surface_along(_frame, extra, normal, 32, {})
			compared += 1
			if expected != actual:
				mismatches += 1
	expect(compared > 1000, "the parity fixture compares many surface reads")
	expect(mismatches == 0, "every native surface read matches the GDScript walk (%d of %d mismatched)" % [mismatches, compared])
	var probe_point := Vector3(0.25, 4.75, 0.25)
	var probe_g := probe_point + Vector3(0.5, 0.5, 0.5)
	var probe_origin := Vector3i(floori(probe_g.x), floori(probe_g.y), floori(probe_g.z))
	var probe_view: Array = TerrainGeometry.surface_view_for(_frame, probe_point, 8)
	var probe_native: Variant = TerrainGeometry._native_surface_along(probe_view, probe_point, Vector3.UP, 8)
	expect(probe_native is Vector3i, "the native surface walk returns a cell for the probe ray")
	expect(probe_native != VoxelPicking.NONE, "the native surface walk finds a surface for the probe ray")
	expect(probe_native == Vector3i(0, 7, 0), "the native surface walk finds the raised cell above the probe ray")
	expect(probe_native == TerrainGeometry._surface_along_body(_frame, {}, probe_point, Vector3.UP, 8, probe_origin), "the direct kernel walk matches the GDScript walk")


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


func _smooth_fields_parity() -> void:
	expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native smooth field is loaded")
	var compared := 0
	var mismatches := 0
	for radius in [1, 2, 5, 9, 16, 32]:
		for falloff in [0.0, 0.5, 1.0]:
			for scenario in _smooth_contexts():
				var context: VoxelFrame.EditContext = scenario["context"]
				var center: Vector3 = scenario["center"]
				var native := TerrainPreview.compute_smooth_fields(center, radius, falloff, context)
				var reference := TerrainPreview._smooth_fields_body(center, radius, falloff, context)
				compared += 1
				if native != reference:
					mismatches += 1
	for limit in [0, 1, 2, 3]:
		var native_job := CancelJob.new()
		native_job.limit = limit
		var native_cancel := TerrainPreview.compute_smooth_fields(Vector3(2.25, 0.75, -3.25), 9, 0.5, VoxelFrame.EditContext.new(), native_job)
		var body_job := CancelJob.new()
		body_job.limit = limit
		var body_cancel := TerrainPreview._smooth_fields_body(Vector3(2.25, 0.75, -3.25), 9, 0.5, VoxelFrame.EditContext.new(), body_job)
		compared += 1
		if native_cancel != body_cancel or native_job.calls != body_job.calls:
			mismatches += 1
	expect(compared >= 40, "the smooth parity covers every context and cancel point")
	expect(mismatches == 0, "every native smooth field matches the GDScript gather (%d of %d mismatched)" % [mismatches, compared])


func _sample_map_parity() -> void:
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
	var probe: Variant = TerrainPreview._native_sample_map(_frame, base, center, 4, 0.0, null, 16, {}, null, {}, 1, 0, {})
	expect(probe is Dictionary, "the native sample map returns a table for the probe")
	if probe is Dictionary:
		var probe_samples: Dictionary = probe
		expect(probe_samples.size() > 0, "the native sample map finds samples on the rough fixture")
		var probe_surfaces := 0
		var probe_shaped := true
		for probe_anchor: Vector3i in probe_samples:
			var sample: Variant = probe_samples[probe_anchor]
			if not (sample is Dictionary):
				probe_shaped = false
				break
			var probe_entry: Dictionary = sample
			if not (probe_entry.get("surface") is Vector3i) or not (probe_entry.get("base_key") is Vector3i):
				probe_shaped = false
				break
			if not (probe_entry.get("point") is Vector3) or not (probe_entry.get("normal") is Vector3):
				probe_shaped = false
				break
			if not (probe_entry.get("anchor") is Vector3i):
				probe_shaped = false
				break
			if probe_entry["surface"] != VoxelPicking.NONE:
				probe_surfaces += 1
		expect(probe_shaped, "every native sample carries a cell, vector and surface field")
		expect(probe_surfaces > 0, "the native sample map reports a surface for some sample")
	var compared := 0
	var mismatches := 0
	for radius in [1, 4, 9, 16]:
		for falloff in [0.0, 0.5]:
			for context: VoxelFrame.EditContext in contexts:
				var native_known := {}
				var reference_known := {}
				var native_bases := {}
				var reference_bases := {}
				var native := TerrainPreview.compute_sample_map(_frame, base, center, radius, falloff, context, 16, native_known, null, null, native_bases, 1, 0, {})
				var reference := TerrainPreview._sample_map_body(_frame, base, center, radius, falloff, context, 16, reference_known, null, null, reference_bases, 1, 0, {})
				compared += 1
				if native != reference or native_bases != reference_bases:
					mismatches += 1
				if reference.is_empty():
					continue
				var known_anchors := {}
				var known_columns := {}
				for anchor: Vector3i in reference:
					known_anchors[anchor] = reference[anchor]["surface"]
					var key: Vector3i = reference[anchor]["base_key"]
					if not known_columns.has(key):
						known_columns[key] = reference[anchor]["surface"]
				var cached_native := TerrainPreview.compute_sample_map(_frame, base, center, radius, falloff, context, 16, known_anchors.duplicate(), null, null, native_bases.duplicate(), 1, 0, known_columns.duplicate())
				var cached_reference := TerrainPreview._sample_map_body(_frame, base, center, radius, falloff, context, 16, known_anchors.duplicate(), null, null, reference_bases.duplicate(), 1, 0, known_columns.duplicate())
				compared += 1
				if cached_native != cached_reference:
					mismatches += 1
	expect(compared >= 40, "the sample map parity covers every radius, falloff and context")
	expect(mismatches == 0, "every native sample map matches the GDScript sample map (%d of %d mismatched)" % [mismatches, compared])


func _burial_parity() -> void:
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
	step("When the kernel and the GDScript body build the sample map", func():
		var native_known := {}
		var reference_known := {}
		var native_bases := {}
		var reference_bases := {}
		_burial["native"] = TerrainPreview.compute_sample_map(_frame, frame, point, 1, 0.0, null, 16, native_known, null, null, native_bases, 1, 0, {})
		_burial["reference"] = TerrainPreview._sample_map_body(_frame, frame, point, 1, 0.0, null, 16, reference_known, null, null, reference_bases, 1, 0, {})
		_burial["native_bases"] = native_bases
		_burial["reference_bases"] = reference_bases
	)
	step("Then both discard the surface that the cell centre buries", func():
		var native: Variant = _burial["native"]
		var reference: Variant = _burial["reference"]
		expect(native is Dictionary, "the kernel returns a sample table")
		expect(reference is Dictionary, "the GDScript body returns a sample table")
		if not (native is Dictionary) or not (reference is Dictionary):
			return
		var native_samples: Dictionary = native
		var reference_samples: Dictionary = reference
		expect(reference_samples.size() == 1, "the single disk point yields one sample")
		expect(native_samples.size() == reference_samples.size(), "the kernel yields the same sample count as the body")
		var anchor := Vector3i(0, 0, 0)
		expect(reference_samples.has(anchor), "the body anchors the sample on the occupied cell")
		expect(native_samples.has(anchor), "the kernel anchors the sample on the occupied cell")
		if reference_samples.has(anchor):
			expect(reference_samples[anchor]["surface"] == VoxelPicking.NONE, "the body discards the surface buried by the cell-centre step")
		if native_samples.has(anchor):
			expect(native_samples[anchor]["surface"] == VoxelPicking.NONE, "the kernel discards the surface buried by the cell-centre step")
		expect(native_samples == reference_samples, "the kernel sample map equals the GDScript sample map")
		expect(_burial["native_bases"] == _burial["reference_bases"], "both maps record the same base columns")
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

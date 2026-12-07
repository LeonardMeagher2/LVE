extends "res://tests/test.gd"


const SIZE := 96
const FRAMES := 8
const VIEWS := 8
const LEGACY_TILE := 64


func _ready() -> void:
	timeout = 300.0
	test("measure a sampled sprite tile", _run, "benchmark")


func _run() -> void:
	step("Given a solid 96-cube in eight frames", func():
		State.stop()
		State.document = VoxelDocument.new()
		var offsets := PackedInt32Array()
		offsets.resize(SIZE * SIZE * SIZE * 3)
		var cursor := 0
		for z in SIZE:
			for y in SIZE:
				for x in SIZE:
					offsets[cursor] = x
					offsets[cursor + 1] = y
					offsets[cursor + 2] = z
					cursor += 3
		var changes := VoxelChangeSet.new()
		changes.add_offsets(offsets, PackedInt32Array([0, 0, 0]), VoxelFrame.material(Color.WHITE))
		var frame: VoxelFrame = State.document.frames[0]
		frame.set_change_set(changes)
		State.document._bounds_dirty = true
		for index in range(1, FRAMES):
			State.document.add_frame(0)
		State.frames_changed.emit()
		expect(State.document.frames.size() == FRAMES, "the benchmark document holds eight frames")
		expect(State.get_voxel_frame(0).count() == SIZE * SIZE * SIZE, "the benchmark model is solid")
	)
	var exporter: Node = plugin("ExportPlugin")
	exporter._restore_export_settings()
	exporter._sheet_settings.get_node("ViewRow/View").select(2)
	exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
	exporter._sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(true)
	exporter._sheet_settings.get_node("TurntableRow/Views").set_value_no_signal(VIEWS)
	var base := {
		"first_frame": 0,
		"last_frame": FRAMES - 1,
		"view": "front",
		"views": VIEWS,
		"pixel_art": true,
		"ramp_steps": 4,
		"palette": false,
		"metadata": false,
		"normal": false,
		"specular": false,
	}
	var derived := base.duplicate()
	derived["pixels_per_voxel"] = 1
	step("Then the derived tile samples eight frames from eight views", func():
		expect(true, "the derived measurement starts")
	)
	await _measure(exporter, derived, "derived shadows off", false)
	await _measure(exporter, derived, "derived shadows on", true)
	var fixed := base.duplicate()
	fixed["tile_size"] = LEGACY_TILE
	step("Then a legacy sixty-four pixel tile samples the same model", func():
		expect(true, "the legacy measurement starts")
	)
	await _measure(exporter, fixed, "legacy shadows off", false)
	exporter.show_editor_tab()


func _benchmark_lighting(shadows: bool) -> Dictionary:
	var direction := Vector3(0.4, 1.0, 0.7).normalized()
	var x := direction.cross(Vector3.UP).normalized()
	var y := direction.cross(x).normalized()
	return {
		"basis": Basis(x, y, direction),
		"color": Color(1, 1, 1, 1),
		"ambient_color": Color(0.1, 0.1, 0.1, 1),
		"shadows": shadows,
		"shaded": true,
		"view_locked": false,
		"view_basis": Basis.IDENTITY,
	}


func _measure(exporter: Node, settings: Dictionary, label: String, shadows: bool) -> void:
	State.document.lighting_settings = _benchmark_lighting(shadows)
	var tiles := FRAMES * VIEWS
	var frames: Array[VoxelFrame] = []
	for index in FRAMES:
		frames.append(State.get_voxel_frame(index).copy_frame())
	var plan_start := Time.get_ticks_usec()
	var plan: Dictionary = exporter._sprite_plan("front", VIEWS, frames, settings)
	var plan_us := Time.get_ticks_usec() - plan_start
	var tile: Vector2i = plan.tile
	var render_settings := settings.duplicate()
	render_settings.outputs = ["color"]
	await _render(exporter, frames, plan, render_settings)
	var timings := {}
	render_settings.timings = timings
	var started := Time.get_ticks_usec()
	var images: Variant = await _render(exporter, frames, plan, render_settings)
	var total := Time.get_ticks_usec() - started
	var pack_us := int(timings.get("pack", 0))
	var kernel_us := int(timings.get("kernel", 0))
	var passes_us := int(timings.get("passes", 0))
	var count := float(maxi(1, tiles))
	print("%s: tile %s, %d tiles, plan %d us, wall %d us, pack %d us, kernel %d us, passes %d us" % [label, tile, tiles, plan_us, total, pack_us, kernel_us, passes_us])
	print("%s per tile: wall %.1f us, pack %.1f us, kernel %.1f us, passes %.1f us" % [label, float(total) / count, float(pack_us) / count, float(kernel_us) / count, float(passes_us) / count])
	expect(images is Dictionary, "the %s sheet renders" % label)


func _render(exporter: Node, frames: Array[VoxelFrame], plan: Dictionary, settings: Dictionary) -> Variant:
	exporter._cancel_requested = false
	exporter._operation_id = State.begin_operation("Benchmark")
	var images: Variant = await exporter._render_sheet(frames, plan, settings, State.document, -1)
	State.finish_operation(exporter._operation_id)
	exporter._operation_id = 0
	return images

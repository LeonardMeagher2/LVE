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
		"outline": true,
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
	await _measure(exporter, derived, "derived", "user://sprite_benchmark_derived.png")
	var fixed := base.duplicate()
	fixed["tile_size"] = LEGACY_TILE
	step("Then a legacy sixty-four pixel tile samples the same model", func():
		expect(true, "the legacy measurement starts")
	)
	await _measure(exporter, fixed, "legacy", "user://sprite_benchmark_legacy.png")
	exporter.show_editor_tab()


func _measure(exporter: Node, settings: Dictionary, label: String, path: String) -> void:
	var tiles := FRAMES * VIEWS
	var frames: Array[VoxelFrame] = []
	for index in FRAMES:
		frames.append(State.get_voxel_frame(index).copy_frame())
	var plan_start := Time.get_ticks_usec()
	var plan: Dictionary = exporter._sprite_plan("front", VIEWS, frames, settings)
	var plan_us := Time.get_ticks_usec() - plan_start
	var tile: Vector2i = plan.tile
	var first := Time.get_ticks_usec()
	var warm_error: Error = await exporter.export_sprite_sheet_settings(path, settings)
	var warm := Time.get_ticks_usec() - first
	var second := Time.get_ticks_usec()
	var error: Error = await exporter.export_sprite_sheet_settings(path, settings)
	var total := Time.get_ticks_usec() - second
	print("%s: tile %s, %d tiles, rays %d us, warmup %d us, total %d us, %.1f us per tile" % [label, tile, tiles, plan_us, warm, total, float(total) / float(maxi(1, tiles))])
	expect(error == OK and warm_error == OK, "the %s sheet exports" % label)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

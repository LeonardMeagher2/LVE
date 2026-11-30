extends "res://tests/test.gd"


func _ready() -> void:
	test("the stamp reads the visible layer composite", _composite_source, "stamp_composite")


func _composite_source() -> void:
	var path := "user://stamp_layer_%s.lve" % Time.get_ticks_usec()
	step("Given a file with a visible layer, a hidden layer, and an empty frame", func():
		var document := VoxelDocument.new()
		document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		document.layers.append(document.make_layer("Hidden"))
		document.edit_layer = 1
		document.set_cell(0, Vector3i.RIGHT, VoxelFrame.material(Color.BLUE))
		document.layers[1].visible = false
		document.add_frame()
		document.invalidate_bounds()
		expect(document.save_file(path) == OK, "the source document saves")
	)
	var stamp := plugin("StampPlugin")
	step("When the stamp opens the file", func():
		expect(stamp != null, "the stamp plugin exists")
		if stamp != null:
			stamp.open_source_file(path)
	)
	step("Then the stamp uses the visible composite and skips the empty frame", func():
		if stamp == null:
			return
		var frames: Array = stamp.get("_file_frames")
		var indices: Array = stamp.get("_file_frame_indices")
		expect(frames.size() == 1, "the empty frame is skipped")
		expect(indices.size() == 1 and int(indices[0]) == 0, "the original frame number is kept")
		if frames.size() == 1:
			expect(frames[0].get_color(Vector3i.ZERO) == Color.RED, "the visible layer is stamped")
			expect(not frames[0].has(Vector3i.RIGHT), "the hidden layer stays out")
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

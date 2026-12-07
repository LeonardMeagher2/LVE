extends "res://tests/mcp_server.gd"


const FACE_LEFT := 0
const FACE_RIGHT := 1
const FACE_UP := 3


func _ready() -> void:
	timeout = 30.0
	test("paint_face sets a face and get_faces reads it", _paint_and_read, "paint_face_read")
	test("paint_face with clear removes the override", _paint_clear, "paint_face_clear")
	test("one undo removes the painted face", _paint_undo, "paint_face_undo")
	test("paint_face rejects an empty cell", _paint_empty, "paint_face_empty")
	test("paint_face rejects an invalid face and color", _paint_invalid, "paint_face_invalid")
	test("paint_face applies the drawing symmetry", _paint_symmetry, "paint_face_symmetry")
	test("paint_face writes no duplicate face record", _paint_no_duplicate, "paint_face_no_duplicate")


func _set_cell(cell_position: Vector3i, color: Color) -> void:
	State.get_current_voxel_frame().set_cell(cell_position, VoxelFrame.material(color))
	State.document._bounds_dirty = true


func _paint_and_read() -> void:
	step("Given a red cell at the origin", func():
		_set_cell(Vector3i.ZERO, Color.RED)
	)
	var response := await _call("paint_face", {"position": [0, 0, 0], "face": "right", "material": "#0000ff"})
	var data := _result_data(response)
	step("Then the right face is blue and the cell material stays red", func():
		var frame := State.get_current_voxel_frame()
		expect(not _is_error(response), "paint_face succeeds")
		expect(frame.face_overrides(Vector3i.ZERO).has(FACE_RIGHT), "the right face holds an override")
		var face_material := frame.face_material(Vector3i.ZERO, FACE_RIGHT)
		expect(face_material[0] == 0.0 and face_material[2] == 1.0, "the right face is blue")
		expect(frame.get_color(Vector3i.ZERO).r == 1.0, "the cell keeps the red material")
		expect(int(data.get("face", -1)) == FACE_RIGHT, "the result names the face")
		expect(int(data.get("changed_cells", -1)) == 1, "the result counts one changed cell")
		expect(int(data.get("chunks", -1)) == 1, "the result counts one chunk")
		expect(bool(data.get("cleared", true)) == false, "the result does not report a clear")
		expect(State.undo_redo.get_history_count() == 1, "the paint is one history action")
	)
	var read_response := await _call("get_faces", {})
	var read := _result_data(read_response)
	step("When the agent reads the faces", func():
		var faces: Array = read.get("faces", [])
		expect(not _is_error(read_response), "get_faces succeeds")
		expect(int(read.get("count", -1)) == 1, "get_faces returns one face record")
		expect(faces.size() == 1, "the faces array holds one record")
		if faces.size() == 1:
			var record: Array = faces[0]
			expect(int(record[0]) == 0 and int(record[1]) == 0 and int(record[2]) == 0, "the record names the origin cell")
			expect(int(record[3]) == FACE_RIGHT, "the record names the right face")
			var materials: Array = read.get("materials", [])
			expect(int(record[4]) >= 0 and int(record[4]) < materials.size(), "the material index points into the table")
			if int(record[4]) >= 0 and int(record[4]) < materials.size():
				var material_data: Dictionary = materials[int(record[4])]
				var color := Color.from_string(str(material_data.get("color", "")), Color.BLACK)
				expect(color.b == 1.0 and color.r == 0.0, "the table carries the blue color")
				expect(str(material_data.get("key", "")).begins_with("#0000ff"), "the table carries the material key")
		var scanned: Dictionary = read.get("scanned_bounds", {})
		var scanned_min: Array = scanned.get("min", [])
		var scanned_max: Array = scanned.get("max", [])
		var scanned_origin := scanned_min.size() == 3 and int(scanned_min[0]) == 0 and int(scanned_min[1]) == 0 and int(scanned_min[2]) == 0
		var scanned_end := scanned_max.size() == 3 and int(scanned_max[0]) == 0 and int(scanned_max[1]) == 0 and int(scanned_max[2]) == 0
		expect(scanned_origin and scanned_end, "the scan covers the frame bounds")
		expect(not bool(read.get("truncated", true)), "the read is not truncated")
	)
	var boxed := _result_data(await _call("get_faces", {"min": [1, 0, 0], "max": [2, 2, 2]}))
	step("Then a box away from the cell returns no face", func():
		expect(int(boxed.get("count", -1)) == 0, "the box read is empty")
	)


func _paint_clear() -> void:
	step("Given a cell with a green up face", func():
		_set_cell(Vector3i.ZERO, Color.RED)
	)
	await _call("paint_face", {"position": [0, 0, 0], "face": "up", "material": "#00ff00"})
	var response := await _call("paint_face", {"position": [0, 0, 0], "face": "up", "clear": true})
	var data := _result_data(response)
	step("Then the override is removed and the face falls back to red", func():
		var frame := State.get_current_voxel_frame()
		expect(not _is_error(response), "clear succeeds")
		expect(frame.face_overrides(Vector3i.ZERO).is_empty(), "the cell holds no override")
		var face_material := frame.face_material(Vector3i.ZERO, FACE_UP)
		expect(face_material[0] == 1.0 and face_material[2] == 0.0, "the up face is red again")
		expect(bool(data.get("cleared", false)), "the result reports the clear")
		expect(int(data.get("changed_cells", -1)) == 1, "the clear counts one changed cell")
	)
	var read := _result_data(await _call("get_faces", {}))
	step("Then get_faces returns no record", func():
		expect(int(read.get("count", -1)) == 0, "the frame holds no face record")
	)


func _paint_undo() -> void:
	step("Given a cell with one painted face", func():
		_set_cell(Vector3i.ZERO, Color.RED)
	)
	await _call("paint_face", {"position": [0, 0, 0], "face": "left", "material": "#0000ff"})
	step("When the user undoes the action", func():
		expect(State.undo_redo.get_history_count() == 1, "the paint is one history action")
		State.undo_redo.undo()
	)
	var read := _result_data(await _call("get_faces", {}))
	step("Then the painted face is gone", func():
		var frame := State.get_current_voxel_frame()
		expect(frame.face_overrides(Vector3i.ZERO).is_empty(), "the undo removes the face override")
		expect(int(read.get("count", -1)) == 0, "get_faces returns no record after the undo")
	)


func _paint_empty() -> void:
	step("Given an empty frame", func():
		pass
	)
	var response := await _call("paint_face", {"position": [5, 0, 0], "face": "right", "material": "#0000ff"})
	step("Then the empty cell is a tool error and nothing is written", func():
		expect(_is_error(response), "paint_face fails on an empty cell")
		expect(State.get_current_voxel_frame().count() == 0, "the frame stays empty")
		expect(State.undo_redo.get_history_count() == 0, "the call creates no history action")
	)


func _paint_invalid() -> void:
	step("Given a red cell at the origin", func():
		_set_cell(Vector3i.ZERO, Color.RED)
	)
	var bad_face := await _call("paint_face", {"position": [0, 0, 0], "face": "sideways", "material": "#0000ff"})
	var bad_direction := await _call("paint_face", {"position": [0, 0, 0], "face": [1, 1, 0], "material": "#0000ff"})
	var bad_color := await _call("paint_face", {"position": [0, 0, 0], "face": "right", "material": "nope"})
	var bad_object := await _call("paint_face", {"position": [0, 0, 0], "face": "right", "material": {"metallic": 0.5}})
	step("Then each invalid call is a tool error and writes nothing", func():
		expect(_is_error(bad_face), "an unknown face name is an error")
		expect(_is_error(bad_direction), "a diagonal direction is an error")
		expect(_is_error(bad_color), "an invalid color is an error")
		expect(_is_error(bad_object), "a material object without a color is an error")
		expect(State.get_current_voxel_frame().face_overrides(Vector3i.ZERO).is_empty(), "no face is written")
		expect(State.undo_redo.get_history_count() == 0, "the calls create no history action")
	)


func _paint_symmetry() -> void:
	step("Given two cells mirrored across X and X symmetry enabled", func():
		_set_cell(Vector3i(2, 0, 0), Color.RED)
		_set_cell(Vector3i(-3, 0, 0), Color.RED)
		State.symmetry_axes = 1
		State.symmetry_origin = State.DEFAULT_SYMMETRY_ORIGIN
	)
	var response := await _call("paint_face", {"position": [2, 0, 0], "face": "right", "material": "#0000ff"})
	var data := _result_data(response)
	step("Then the mirrored cell holds the mirrored face", func():
		var frame := State.get_current_voxel_frame()
		expect(not _is_error(response), "the symmetric paint succeeds")
		expect(frame.face_overrides(Vector3i(2, 0, 0)).has(FACE_RIGHT), "the source cell holds the right face")
		expect(frame.face_overrides(Vector3i(-3, 0, 0)).has(FACE_LEFT), "the mirror cell holds the left face")
		expect(int(data.get("changed_cells", -1)) == 2, "the call counts two changed cells")
		expect(int(data.get("chunks", -1)) == 2, "the cells lie in two chunks")
	)
	var read := _result_data(await _call("get_faces", {}))
	step("Then get_faces returns two records", func():
		expect(int(read.get("count", -1)) == 2, "get_faces returns two records")
	)


func _paint_no_duplicate() -> void:
	step("Given symmetry across X and Y around the origin", func():
		_set_cell(Vector3i.ZERO, Color.RED)
		State.symmetry_axes = 3
		State.symmetry_origin = Vector3.ZERO
	)
	var response := await _call("paint_face", {"position": [0, 0, 0], "face": "up", "material": "#0000ff"})
	var data := _result_data(response)
	step("Then the overlapping masks count one changed cell", func():
		var frame := State.get_current_voxel_frame()
		expect(not _is_error(response), "the symmetric paint succeeds")
		expect(int(data.get("changed_cells", -1)) == 1, "the overlapping masks count one cell")
		expect(int(data.get("chunks", -1)) == 1, "the cell lies in one chunk")
		expect(int(frame.face_overrides(Vector3i.ZERO).size()) == 2, "the cell holds the up and down faces")
	)
	var read := _result_data(await _call("get_faces", {}))
	step("Then the records are unique", func():
		var faces: Array = read.get("faces", [])
		var seen := {}
		var unique := true
		for value in faces:
			var record: Array = value
			var key := "%d|%d|%d|%d" % [int(record[0]), int(record[1]), int(record[2]), int(record[3])]
			if seen.has(key):
				unique = false
			seen[key] = true
		expect(faces.size() == 2, "the two distinct faces are present")
		expect(unique, "no face record repeats")
	)

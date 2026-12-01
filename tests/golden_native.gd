extends "res://tests/test.gd"


const FIXTURES := preload("res://tests/helpers/native_golden_fixtures.gd")
const PREVIEW := preload("res://Globals/Rendering/VoxelPreview.gd")
const PICKING := preload("res://Globals/State/Tools/VoxelPicking.gd")
const OUTLINE_PATH := "res://tests/golden/outline.json"
const PICKING_PATH := "res://tests/golden/picking.json"
const MARCHING_PATH := "res://tests/golden/marching.json"
const SIMPLIFY_PATH := "res://tests/golden/simplify.json"
const GIF_PATH := "res://tests/golden/gif.json"
const CHANGE_SET_PATH := "res://tests/golden/change_set.json"
const MESHER_PATH := "res://tests/golden/mesher.json"

var _mismatches: Array[String] = []


func _ready() -> void:
	timeout = 120.0
	test("the outline matches its frozen output", _outline, "golden_outline")
	test("picking matches its frozen output", _picking, "golden_picking")
	test("marching matches its frozen output", _marching, "golden_marching")
	test("the simplifier matches its frozen output", _simplify, "golden_simplify")
	test("the GIF codec matches its frozen output", _gif, "golden_gif")
	test("the change set matches its frozen chunks", _change_set, "golden_change_set")
	test("the chunk mesher matches its frozen output", _mesher, "golden_mesher")


func _outline() -> void:
	_mismatches.clear()
	var golden := _golden(OUTLINE_PATH)
	step("Given the frozen outline output", func():
		expect(not golden.is_empty(), "the outline golden file exists")
		expect((golden.get("shapes", []) as Array).size() == FIXTURES.outline_names().size(), "the outline golden holds every shape")
	)
	step("Then every shape builds the same vertices", func():
		var shapes: Array = FIXTURES.outline_shapes()
		var entries: Array = golden.get("shapes", [])
		for index in mini(shapes.size(), entries.size()):
			var selection: VoxelSelection = shapes[index]
			var entry: Dictionary = entries[index]
			var actual := _floats(PREVIEW._outline_from_masks(selection.mask_chunks()))
			if actual.size() != int(entry.get("count", -1)):
				_mismatches.append("%s outline has %d values, frozen %d" % [entry.get("name", "shape"), actual.size(), int(entry.get("count", -1))])
				continue
			if FIXTURES.hash_floats(actual) != int(str(entry.get("hash", "0"))):
				_mismatches.append("%s outline changed its vertices" % entry.get("name", "shape"))
				continue
			if entry.has("vertices"):
				var expected := PackedFloat32Array(entry["vertices"])
				if actual != expected:
					_mismatches.append("%s outline changed a stored vertex" % entry.get("name", "shape"))
		expect(_mismatches.is_empty(), "the outline keeps its frozen vertices%s" % _first_mismatch())
	)


func _picking() -> void:
	_mismatches.clear()
	var golden := _golden(PICKING_PATH)
	step("Given the frozen picking output", func():
		expect(not golden.is_empty(), "the picking golden file exists")
		expect((golden.get("frames", []) as Array).size() == FIXTURES.picking_names().size(), "the picking golden holds every frame")
	)
	step("Then every ray reports the same hit and entry face", func():
		var frames: Array[VoxelFrame] = FIXTURES.picking_frames()
		var entries: Array = golden.get("frames", [])
		var comparisons := 0
		for frame_index in mini(frames.size(), entries.size()):
			var frame: VoxelFrame = frames[frame_index]
			var entry: Dictionary = entries[frame_index]
			var bounds := frame.get_bounds()
			var rays: Array = FIXTURES.picking_rays(bounds)
			var hits: Array = entry.get("hits", [])
			for ray_index in mini(rays.size(), hits.size()):
				var ray: Array = rays[ray_index]
				var result := PICKING.ray_voxel(ray[0], ray[1], frame, bounds, ray[2], ray[3], ray[4])
				var expected: Array = hits[ray_index]
				var expected_hit := int(expected[0]) != 0
				comparisons += 1
				if (result.hit != VoxelPicking.NONE) != expected_hit:
					_mismatches.append("%s ray %d changed its hit" % [entry.get("name", "frame"), ray_index])
					continue
				if not expected_hit:
					continue
				var cells := [result.hit.x, result.hit.y, result.hit.z, result.entry.x, result.entry.y, result.entry.z]
				var frozen := [int(expected[1]), int(expected[2]), int(expected[3]), int(expected[4]), int(expected[5]), int(expected[6])]
				if cells != frozen:
					_mismatches.append("%s ray %d changed its cell" % [entry.get("name", "frame"), ray_index])
		expect(comparisons >= 100, "the picking golden covers enough rays")
		expect(_mismatches.is_empty(), "picking keeps its frozen hits%s" % _first_mismatch())
	)


func _marching() -> void:
	_mismatches.clear()
	var golden := _golden(MARCHING_PATH)
	var frames_by_name := {}
	for case: Dictionary in FIXTURES.marching_frames():
		frames_by_name[case["name"]] = case["frame"]
	var flags: Array = FIXTURES.marching_flags()
	var entries: Array = golden.get("cases", [])
	step("Given the frozen marching output", func():
		expect(not golden.is_empty(), "the marching golden file exists")
		expect(entries.size() >= 80, "the marching golden covers every fixture and flag set")
	)
	step("Then every surface keeps its arrays, materials and atlas", func():
		for entry: Dictionary in entries:
			var name: String = entry.get("name", "")
			var frame: VoxelFrame = frames_by_name.get(name)
			if frame == null:
				_mismatches.append("%s: the fixture is missing" % name)
				continue
			var location_values: Array = entry.get("location", [0, 0, 0])
			var location := Vector3i(int(location_values[0]), int(location_values[1]), int(location_values[2]))
			var flag_index := int(entry.get("flags", 0))
			var actual := FIXTURES.marching_entry(frame, name, location, flag_index, flags[flag_index])
			if actual != entry:
				_mismatches.append("%s %s flags %d changed" % [name, location, flag_index])
		expect(_mismatches.is_empty(), "marching keeps its frozen output%s" % _first_mismatch())
	)


func _simplify() -> void:
	_mismatches.clear()
	var golden := _golden(SIMPLIFY_PATH)
	var entries: Array = golden.get("cases", [])
	step("Given the frozen simplifier output", func():
		expect(not golden.is_empty(), "the simplifier golden file exists")
		expect(entries.size() >= 20, "the simplifier golden covers every pass")
	)
	step("Then every pass keeps its arrays and materials", func():
		for entry: Dictionary in entries:
			var setup: Array = []
			var setup_values: Array = entry.get("setup", [])
			if setup_values.size() == 2:
				setup = [int(float(setup_values[0])), float(setup_values[1])]
			var actual := FIXTURES.simplify_entry(int(entry.get("fixture", "0")), entry.get("operation", ""), setup)
			if actual != entry:
				_mismatches.append("%s %s changed" % [entry.get("operation", ""), entry.get("fixture", "")])
		expect(_mismatches.is_empty(), "the simplifier keeps its frozen output%s" % _first_mismatch())
	)


func _mesher() -> void:
	_mismatches.clear()
	var golden := _golden(MESHER_PATH)
	var entries: Array = golden.get("cases", [])
	step("Given the frozen chunk mesher output", func():
		expect(not golden.is_empty(), "the mesher golden file exists")
		expect(entries.size() >= 60, "the mesher golden covers every case and flag")
	)
	step("Then every chunk keeps its arrays and atlas", func():
		for entry: Dictionary in entries:
			var actual := FIXTURES.mesher_entry(int(entry.get("case", "0")), int(entry.get("location_index", "0")), entry.get("smooth", "false") == "true", entry.get("texture", "false") == "true")
			if actual != entry:
				_mismatches.append("%s %s smooth=%s texture=%s changed" % [entry.get("case", ""), entry.get("location_index", ""), entry.get("smooth", ""), entry.get("texture", "")])
		expect(_mismatches.is_empty(), "the chunk mesher keeps its frozen output%s" % _first_mismatch())
	)


func _change_set() -> void:
	_mismatches.clear()
	var golden := _golden(CHANGE_SET_PATH)
	var entries: Array = golden.get("cases", [])
	step("Given the frozen change-set chunks", func():
		expect(not golden.is_empty(), "the change-set golden file exists")
		expect(entries.size() >= 45, "the change-set golden covers every case in every chunk")
	)
	step("Then every write leaves the same chunk", func():
		for index in entries.size():
			var actual := FIXTURES.change_set_entry(index)
			if actual != entries[index]:
				_mismatches.append("%s changed" % entries[index].get("label", ""))
		expect(_mismatches.is_empty(), "the change set keeps its frozen chunks%s" % _first_mismatch())
	)


func _gif() -> void:
	var golden := _golden(GIF_PATH)
	var entry: Dictionary = golden.get("case", {})
	step("Given the frozen GIF output", func():
		expect(not golden.is_empty(), "the GIF golden file exists")
	)
	step("Then the index pass, the LZW stream and the file keep their bytes", func():
		var actual := FIXTURES.gif_entry()
		expect(actual == entry, "the GIF codec keeps its frozen bytes")
	)


func _floats(vertices: PackedVector3Array) -> PackedFloat32Array:
	var values := PackedFloat32Array()
	values.resize(vertices.size() * 3)
	for index in vertices.size():
		values[index * 3] = vertices[index].x
		values[index * 3 + 1] = vertices[index].y
		values[index * 3 + 2] = vertices[index].z
	return values


func _golden(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _first_mismatch() -> String:
	return "" if _mismatches.is_empty() else " (first: %s)" % _mismatches[0]

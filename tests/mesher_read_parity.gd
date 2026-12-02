extends "res://tests/test.gd"


const REF := preload("res://tests/mesher_read_reference.gd")
const CHUNK := VoxelFrame.CHUNK_SIZE

var _cases: Array = []
var _textured: Array = []


func _ready() -> void:
	timeout = 120.0
	test("the rewritten read path matches the frozen body on every case", _parity, "mesher_read_parity")
	test("the textured path keeps its index, UV, normal, and atlas invariants", _textured_invariants, "textured_invariants")


func _parity() -> void:
	step("Given dense, mixed, translucent, holed, negative, multichunk, and sparse cases", func():
		_cases = _build_cases()
		expect(_cases.size() >= 7, "the case set covers the required shapes")
	)
	step("Then the padded snapshot matches the frozen snapshot on every case", func():
		for case in _cases:
			for smooth in [false, true]:
				var current := VoxelMeshBuilder._snapshot(case.frame, case.locations[0], smooth)
				var frozen := REF.snapshot(case.frame, case.locations[0], smooth)
				expect(
					current[0] == frozen[0] and current[1] == frozen[1] and current[2] == frozen[2] and current[3] == frozen[3],
					"%s smooth=%s: the padded snapshot matches" % [case.name, str(smooth)]
				)
	)
	step("Then the builder arrays, atlas, and bytes match the frozen body", func():
		for case in _cases:
			for location: Vector3i in case.locations:
				for smooth in [false, true]:
					_check(case.name, case.frame, location, smooth)
	)


func _check(name: String, frame: VoxelFrame, location: Vector3i, smooth: bool) -> void:
	var builder := VoxelMeshBuilder.new()
	builder.enclosed_shortcut = false
	builder.source_frame = frame
	builder.chunk_location = location
	builder.smooth_normals = smooth
	builder.texture_materials = false
	builder.run()
	var frozen: Dictionary = REF.build(frame, location, smooth, false)
	var label := "%s %s smooth=%s" % [name, str(location), str(smooth)]
	expect(_arrays_equal(builder.surface_arrays, frozen.arrays), "%s: every array matches by element type and value" % label)
	expect(builder.atlas_size == frozen.atlas_size, "%s: the atlas size matches" % label)
	expect(builder.geometry_bytes == frozen.geometry_bytes, "%s: the geometry bytes match" % label)


func _arrays_equal(first: Array, second: Array) -> bool:
	if first.size() != second.size():
		return false
	for index in first.size():
		if typeof(first[index]) != typeof(second[index]):
			return false
		if first[index] != second[index]:
			return false
	return true


func _build_cases() -> Array:
	var opaque := VoxelFrame.material(Color.from_rgba8(90, 160, 220))
	var second := VoxelFrame.material(Color.from_rgba8(220, 120, 70), Color(0.2, 0.1, 0.0), 0.8, 0.2)
	var third := VoxelFrame.material(Color(0.1, 0.4, 0.9), Color.BLACK, 0.0, 1.0)
	var translucent := VoxelFrame.material(Color(1.0, 0.0, 0.0, 0.5))
	var cases: Array = []

	var dense := VoxelFrame.new()
	_fill_box(dense, Vector3i.ZERO, Vector3i.ONE * (CHUNK - 1), opaque)
	cases.append({"name": "dense opaque", "frame": dense, "locations": [Vector3i.ZERO]})

	var mixed := VoxelFrame.new()
	var mixed_cells := {}
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				match (x + y + z) % 3:
					0: mixed_cells[Vector3i(x, y, z)] = opaque
					1: mixed_cells[Vector3i(x, y, z)] = second
					_: mixed_cells[Vector3i(x, y, z)] = third
	mixed.set_cells(mixed_cells)
	cases.append({"name": "mixed PBR", "frame": mixed, "locations": [Vector3i.ZERO]})

	var holed := VoxelFrame.new()
	var hole_cells := {}
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				if y == 0 and not (x == 7 and z == 8):
					hole_cells[Vector3i(x, y, z)] = opaque
	holed.set_cells(hole_cells)
	cases.append({"name": "holed plate", "frame": holed, "locations": [Vector3i.ZERO]})

	var own_translucent := VoxelFrame.new()
	_fill_box(own_translucent, Vector3i.ZERO, Vector3i.ONE * (CHUNK - 1), opaque)
	own_translucent.set_cell(Vector3i(8, 8, 8), translucent)
	cases.append({"name": "own translucent", "frame": own_translucent, "locations": [Vector3i.ZERO]})

	var neighbor_translucent := VoxelFrame.new()
	_fill_box(neighbor_translucent, Vector3i.ZERO, Vector3i(CHUNK * 2 - 1, CHUNK - 1, CHUNK - 1), opaque)
	neighbor_translucent.set_cell(Vector3i(CHUNK, 5, 5), translucent)
	cases.append({"name": "neighbor translucent", "frame": neighbor_translucent, "locations": [Vector3i.ZERO, Vector3i(1, 0, 0)]})

	var sparse := VoxelFrame.new()
	var sparse_cells := {}
	for index in 96:
		sparse_cells[Vector3i(index % 4 + index, (index * 5) % 16, (index * 7) % 16)] = opaque
	sparse.set_cells(sparse_cells)
	cases.append({"name": "sparse", "frame": sparse, "locations": [Vector3i.ZERO]})

	var negative := VoxelFrame.new()
	_fill_box(negative, Vector3i(-CHUNK, -CHUNK, -CHUNK), Vector3i(-1, -1, -1), second)
	cases.append({"name": "negative coords", "frame": negative, "locations": [Vector3i(-1, -1, -1)]})

	var multichunk := VoxelFrame.new()
	var multi_cells := {}
	for z in CHUNK * 2:
		for y in CHUNK * 2:
			for x in CHUNK * 2:
				multi_cells[Vector3i(x, y, z)] = second if (x + y + z) % 2 == 0 else third
	multichunk.set_cells(multi_cells)
	var multi_locations: Array[Vector3i] = []
	for cz in 2:
		for cy in 2:
			for cx in 2:
				multi_locations.append(Vector3i(cx, cy, cz))
	cases.append({"name": "multichunk", "frame": multichunk, "locations": multi_locations})

	return cases


func _fill_box(frame: VoxelFrame, min_cell: Vector3i, max_cell: Vector3i, material: PackedFloat32Array) -> void:
	var cells := {}
	for z in range(min_cell.z, max_cell.z + 1):
		for y in range(min_cell.y, max_cell.y + 1):
			for x in range(min_cell.x, max_cell.x + 1):
				cells[Vector3i(x, y, z)] = material
	frame.set_cells(cells)


func _textured_invariants() -> void:
	step("Given dense, mixed, holed, sparse, and negative chunks", func():
		_textured = _textured_cases()
		expect(_textured.size() >= 5, "the invariant set covers the required shapes")
	)
	step("Then every textured build keeps its index, UV, and normal invariants", func():
		for case in _textured:
			for smooth in [false, true]:
				var builder := _textured_build(case.frame, case.locations[0], smooth)
				_expect_textured("%s smooth=%s" % [case.name, str(smooth)], builder.surface_arrays, builder.atlas_size, smooth)
	)
	step("Then a repeated textured build returns the same arrays", func():
		for case in _textured:
			for smooth in [false, true]:
				var first := _textured_build(case.frame, case.locations[0], smooth)
				var second := _textured_build(case.frame, case.locations[0], smooth)
				var label := "%s smooth=%s" % [case.name, str(smooth)]
				expect(_arrays_equal(second.surface_arrays, first.surface_arrays), "%s: the repeated textured build matches every array" % label)
				expect(second.atlas_size == first.atlas_size, "%s: the repeated textured build bakes the same atlas size" % label)
	)
	step("Then an empty slice returns an empty mesh and a zero atlas", func():
		var frame := VoxelFrame.new()
		frame.set_cells({
			Vector3i(0, 0, 0): VoxelFrame.material(Color.from_rgba8(90, 160, 220)),
			Vector3i(0, 1, 0): VoxelFrame.material(Color.from_rgba8(90, 160, 220)),
		})
		var builder := VoxelMeshBuilder.new()
		builder.enclosed_shortcut = false
		builder.source_frame = frame
		builder.chunk_location = Vector3i.ZERO
		builder.slice_axis = Vector3.Axis.AXIS_Y
		builder.slice_index = 5
		builder.run()
		expect(builder.surface_arrays.size() == Mesh.ARRAY_MAX, "the empty textured build returns a full array set")
		if builder.surface_arrays.size() == Mesh.ARRAY_MAX:
			expect(builder.surface_arrays[Mesh.ARRAY_VERTEX].size() == 0, "the empty textured build emits no vertex")
		expect(builder.atlas_size == Vector2i.ZERO, "the empty textured build bakes a zero-size atlas")
	)


func _textured_build(frame: VoxelFrame, location: Vector3i, smooth: bool) -> VoxelMeshBuilder:
	var builder := VoxelMeshBuilder.new()
	builder.enclosed_shortcut = false
	builder.source_frame = frame
	builder.chunk_location = location
	builder.smooth_normals = smooth
	builder.texture_materials = true
	builder.run()
	return builder


func _expect_textured(label: String, arrays: Array, atlas_size: Vector2i, smooth: bool) -> void:
	expect(arrays.size() == Mesh.ARRAY_MAX, "%s: the textured build returns a full array set" % label)
	if arrays.size() != Mesh.ARRAY_MAX:
		return
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	expect(vertices.size() > 0, "%s: the textured build emits vertices" % label)
	expect(indices.size() % 3 == 0, "%s: the textured index count forms whole triangles" % label)
	var in_range := true
	for index: int in indices:
		if index < 0 or index >= vertices.size():
			in_range = false
			break
	expect(in_range, "%s: every textured triangle index addresses a vertex" % label)
	expect(uvs.size() == vertices.size(), "%s: the textured UV array matches the vertex count" % label)
	var inside := true
	for uv: Vector2 in uvs:
		if uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
			inside = false
			break
	expect(inside, "%s: every textured UV lies inside the atlas rectangle" % label)
	expect(normals.size() == vertices.size(), "%s: the textured normal array matches the vertex count" % label)
	var unit := true
	for normal: Vector3 in normals:
		if not is_equal_approx(normal.length(), 1.0):
			unit = false
			break
	expect(unit, "%s: every textured normal is unit length" % label)
	if not smooth:
		var aligned := true
		for flat_normal: Vector3 in normals:
			if absf(absf(flat_normal.x) + absf(flat_normal.y) + absf(flat_normal.z) - 1.0) > 1e-4:
				aligned = false
				break
		expect(aligned, "%s: every flat textured normal is axis aligned" % label)
	var non_empty := vertices.size() > 0
	var atlas_present := atlas_size.x > 0 and atlas_size.y > 0
	expect(atlas_present == non_empty, "%s: the atlas is present exactly when the mesh is not empty" % label)


func _textured_cases() -> Array:
	var opaque := VoxelFrame.material(Color.from_rgba8(90, 160, 220))
	var second := VoxelFrame.material(Color.from_rgba8(220, 120, 70), Color(0.2, 0.1, 0.0), 0.8, 0.2)
	var cases: Array = []
	var dense := VoxelFrame.new()
	_fill_box(dense, Vector3i.ZERO, Vector3i.ONE * (CHUNK - 1), opaque)
	cases.append({"name": "dense opaque", "frame": dense, "locations": [Vector3i.ZERO]})
	var mixed := VoxelFrame.new()
	var mixed_cells := {}
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				mixed_cells[Vector3i(x, y, z)] = opaque if (x + y + z) % 2 == 0 else second
	mixed.set_cells(mixed_cells)
	cases.append({"name": "mixed materials", "frame": mixed, "locations": [Vector3i.ZERO]})
	var holed := VoxelFrame.new()
	var hole_cells := {}
	for z in CHUNK:
		for y in CHUNK:
			for x in CHUNK:
				if y == 0 and not (x == 5 and z == 6):
					hole_cells[Vector3i(x, y, z)] = opaque
	holed.set_cells(hole_cells)
	cases.append({"name": "holed plate", "frame": holed, "locations": [Vector3i.ZERO]})
	var sparse := VoxelFrame.new()
	var sparse_cells := {}
	for index in 48:
		sparse_cells[Vector3i((index * 5) % CHUNK, (index * 7) % CHUNK, (index * 11) % CHUNK)] = opaque
	sparse.set_cells(sparse_cells)
	cases.append({"name": "sparse", "frame": sparse, "locations": [Vector3i.ZERO]})
	var negative := VoxelFrame.new()
	_fill_box(negative, Vector3i(-CHUNK, -CHUNK, -CHUNK), Vector3i(-1, -1, -1), second)
	cases.append({"name": "negative coords", "frame": negative, "locations": [Vector3i(-1, -1, -1)]})
	return cases

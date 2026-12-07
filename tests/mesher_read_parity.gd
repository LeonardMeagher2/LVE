extends "res://tests/test.gd"


const CHUNK := VoxelFrame.CHUNK_SIZE

var _cases: Array = []
var _textured: Array = []


func _ready() -> void:
	timeout = 120.0
	test("the rewritten read path keeps every mesh invariant on each case", _parity, "mesher_read_parity")
	test("the textured path keeps its index, UV, normal, and atlas invariants", _textured_invariants, "textured_invariants")
	test("the greedy mesher splits a plane at a face material", _greedy_face_plane, "greedy_face_materials")


func _parity() -> void:
	step("Given dense, mixed, translucent, holed, negative, multichunk, and sparse cases", func():
		_cases = _build_cases()
		expect(_cases.size() >= 7, "the case set covers the required shapes")
	)
	step("Then every case emits whole quads on the half-integer lattice with axis-aligned flat normals", func():
		for case in _cases:
			for location: Vector3i in case.locations:
				for smooth in [false, true]:
					_check(case.name, case.frame, location, smooth)
	)
	step("Then one filled chunk emits six quads", func():
		var dense := VoxelFrame.new()
		_fill_box(dense, Vector3i.ZERO, Vector3i.ONE * (CHUNK - 1), VoxelFrame.material(Color.from_rgba8(90, 160, 220)))
		var builder := _build(dense, Vector3i.ZERO, false)
		var vertices := _vertices(builder)
		var indices := _indices(builder)
		var normals := _normals(builder)
		expect(vertices.size() == 24, "a filled chunk emits 24 vertices")
		expect(indices.size() == 36, "a filled chunk emits 36 indices")
		var six_quads := true
		for direction: Vector3 in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
			if _count_normals(normals, direction) != 4:
				six_quads = false
				break
		expect(six_quads, "each of the six face directions holds exactly one quad")
	)
	step("Then one missing cell adds faces to a plate", func():
		var opaque := VoxelFrame.material(Color.from_rgba8(90, 160, 220))
		var solid_cells := {}
		for z in CHUNK:
			for x in CHUNK:
				solid_cells[Vector3i(x, 0, z)] = opaque
		var solid := VoxelFrame.new()
		solid.set_cells(solid_cells)
		var holed_cells := solid_cells.duplicate()
		holed_cells.erase(Vector3i(7, 0, 8))
		var holed := VoxelFrame.new()
		holed.set_cells(holed_cells)
		var solid_vertices := _vertices(_build(solid, Vector3i.ZERO, false)).size()
		var holed_vertices := _vertices(_build(holed, Vector3i.ZERO, false)).size()
		expect(solid_vertices == 24, "the solid plate emits six quads")
		expect(holed_vertices > solid_vertices, "the holed plate emits more quads than the solid plate")
	)
	step("Then a solid neighbour removes the shared faces and a translucent neighbour adds them", func():
		var opaque := VoxelFrame.material(Color.from_rgba8(90, 160, 220))
		var translucent := VoxelFrame.material(Color(1.0, 0.0, 0.0, 0.5))
		var solid_cells := {}
		var translucent_cells := {}
		for x in CHUNK * 2:
			for y in CHUNK:
				for z in CHUNK:
					var cell := Vector3i(x, y, z)
					solid_cells[cell] = opaque
					translucent_cells[cell] = opaque if x < CHUNK else translucent
		var solid_pair := VoxelFrame.new()
		solid_pair.set_cells(solid_cells)
		var translucent_pair := VoxelFrame.new()
		translucent_pair.set_cells(translucent_cells)
		var enclosed := _build(solid_pair, Vector3i.ZERO, false)
		var enclosed_next := _build(solid_pair, Vector3i(1, 0, 0), false)
		expect(_count_normals(_normals(enclosed), Vector3.RIGHT) == 0, "a solid neighbour leaves no face on the shared +X plane")
		expect(_count_normals(_normals(enclosed_next), Vector3.LEFT) == 0, "a solid neighbour leaves no face on the shared -X plane")
		expect(_vertices(enclosed).size() == 20, "the enclosed chunk emits only its five outer quads")
		var open := _build(translucent_pair, Vector3i.ZERO, false)
		expect(_count_normals(_normals(open), Vector3.RIGHT) == 4, "a translucent neighbour adds one quad on the shared plane")
		expect(_vertices(open).size() == 24, "the chunk with a translucent neighbour emits all six quads")
	)
	step("Then every snapshot feeds its mesh from its own material table", func():
		for case in _cases:
			for location: Vector3i in case.locations:
				for smooth in [false, true]:
					var label := "%s %s smooth=%s" % [case.name, str(location), str(smooth)]
					var snapshot := VoxelMeshBuilder._snapshot(case.frame, location, smooth)
					expect(snapshot.size() == 5, "%s: the snapshot returns its five arrays" % label)
					if snapshot.size() != 5:
						continue
					var table: PackedFloat32Array = snapshot[2]
					expect(table.size() % VoxelFrame.MATERIAL_STRIDE == 0, "%s: the material table holds whole rows" % label)
					var builder := _build(case.frame, location, smooth)
					expect(builder.surface_arrays.size() == Mesh.ARRAY_MAX, "%s: the build returns a full array set" % label)
					if builder.surface_arrays.size() != Mesh.ARRAY_MAX:
						continue
					var colors: PackedColorArray = builder.surface_arrays[Mesh.ARRAY_COLOR]
					var from_table := colors.size() > 0
					for color: Color in colors:
						if not _color_in_table(color, table):
							from_table = false
							break
					expect(from_table, "%s: every vertex color comes from the snapshot material table" % label)
	)
	step("Then one emptied cell changes both the snapshot and the mesh", func():
		var dense := VoxelFrame.new()
		_fill_box(dense, Vector3i.ZERO, Vector3i.ONE * (CHUNK - 1), VoxelFrame.material(Color.from_rgba8(90, 160, 220)))
		var before_snapshot := VoxelMeshBuilder._snapshot(dense, Vector3i.ZERO, false)
		expect(before_snapshot.size() == 5, "the filled snapshot returns its five arrays")
		if before_snapshot.size() != 5:
			return
		var before_filled := _filled_samples(before_snapshot[0])
		var before_vertices := _vertices(_build(dense, Vector3i.ZERO, false)).size()
		expect(before_filled == CHUNK * CHUNK * CHUNK, "a filled chunk snapshots every cell")
		expect(before_vertices == 24, "a filled chunk emits six quads")
		dense.set_cell(Vector3i(8, 8, 8), VoxelFrame.material(Color.TRANSPARENT))
		var after_snapshot := VoxelMeshBuilder._snapshot(dense, Vector3i.ZERO, false)
		expect(after_snapshot.size() == 5, "the edited snapshot returns its five arrays")
		if after_snapshot.size() != 5:
			return
		var after_filled := _filled_samples(after_snapshot[0])
		var after_vertices := _vertices(_build(dense, Vector3i.ZERO, false)).size()
		expect(after_filled == before_filled - 1, "the emptied cell leaves the snapshot")
		expect(after_vertices == before_vertices + 24, "the emptied cell exposes six more quads")
	)


func _check(name: String, frame: VoxelFrame, location: Vector3i, smooth: bool) -> void:
	var builder := _build(frame, location, smooth)
	var label := "%s %s smooth=%s" % [name, str(location), str(smooth)]
	expect(builder.surface_arrays.size() == Mesh.ARRAY_MAX, "%s: the build returns a full array set" % label)
	if builder.surface_arrays.size() != Mesh.ARRAY_MAX:
		return
	var vertices: PackedVector3Array = builder.surface_arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = builder.surface_arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = builder.surface_arrays[Mesh.ARRAY_INDEX]
	expect(vertices.size() > 0, "%s: the build emits vertices" % label)
	expect(vertices.size() % 4 == 0, "%s: the vertices form whole quads" % label)
	expect(indices.size() == vertices.size() * 3 / 2, "%s: every quad emits two triangles" % label)
	var in_range := true
	for index: int in indices:
		if index < 0 or index >= vertices.size():
			in_range = false
			break
	expect(in_range, "%s: every index addresses a vertex" % label)
	expect(normals.size() == vertices.size(), "%s: the normal array matches the vertex count" % label)
	var on_lattice := true
	for vertex: Vector3 in vertices:
		if not _on_lattice(vertex):
			on_lattice = false
			break
	expect(on_lattice, "%s: every vertex sits on the half-integer lattice inside the chunk box" % label)
	if smooth:
		var unit := true
		for normal: Vector3 in normals:
			if not is_equal_approx(normal.length(), 1.0):
				unit = false
				break
		expect(unit, "%s: every smooth normal is unit length" % label)
	else:
		var aligned := true
		for normal: Vector3 in normals:
			if not _axis_aligned(normal):
				aligned = false
				break
		expect(aligned, "%s: every flat normal is axis aligned" % label)


func _build(frame: VoxelFrame, location: Vector3i, smooth: bool) -> VoxelMeshBuilder:
	var builder := VoxelMeshBuilder.new()
	builder.enclosed_shortcut = false
	builder.source_frame = frame
	builder.chunk_location = location
	builder.smooth_normals = smooth
	builder.texture_materials = false
	builder.run()
	return builder


func _vertices(builder: VoxelMeshBuilder) -> PackedVector3Array:
	if builder.surface_arrays.size() != Mesh.ARRAY_MAX:
		return PackedVector3Array()
	return builder.surface_arrays[Mesh.ARRAY_VERTEX]


func _normals(builder: VoxelMeshBuilder) -> PackedVector3Array:
	if builder.surface_arrays.size() != Mesh.ARRAY_MAX:
		return PackedVector3Array()
	return builder.surface_arrays[Mesh.ARRAY_NORMAL]


func _indices(builder: VoxelMeshBuilder) -> PackedInt32Array:
	if builder.surface_arrays.size() != Mesh.ARRAY_MAX:
		return PackedInt32Array()
	return builder.surface_arrays[Mesh.ARRAY_INDEX]


func _on_lattice(vertex: Vector3) -> bool:
	for axis in 3:
		var doubled: float = vertex[axis] * 2.0
		if absf(doubled - roundf(doubled)) > 1e-4:
			return false
		if absi(int(roundf(doubled))) % 2 != 1:
			return false
		if doubled < -1.0 or doubled > float(CHUNK * 2 - 1):
			return false
	return true


func _axis_aligned(normal: Vector3) -> bool:
	var single := 0
	var zeroes := 0
	for axis in 3:
		var value: float = normal[axis]
		if absf(absf(value) - 1.0) < 1e-4:
			single += 1
		elif absf(value) < 1e-4:
			zeroes += 1
	return single == 1 and zeroes == 2


func _count_normals(normals: PackedVector3Array, direction: Vector3) -> int:
	var total := 0
	for normal: Vector3 in normals:
		if normal.is_equal_approx(direction):
			total += 1
	return total


func _filled_samples(colors: PackedColorArray) -> int:
	var total := 0
	for color: Color in colors:
		if color != Color(1.0, 1.0, 1.0, 0.0):
			total += 1
	return total


func _color_in_table(color: Color, table: PackedFloat32Array) -> bool:
	var stride := VoxelFrame.MATERIAL_STRIDE
	var row := 0
	while row + stride <= table.size():
		if (
			is_equal_approx(color.r, table[row])
			and is_equal_approx(color.g, table[row + 1])
			and is_equal_approx(color.b, table[row + 2])
			and is_equal_approx(color.a, table[row + 3])
		):
			return true
		row += stride
	return false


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


func _greedy_face_plane() -> void:
	var base := VoxelFrame.material(Color.from_rgba8(90, 160, 220))
	var left := VoxelFrame.material(Color.from_rgba8(220, 60, 60))
	var right := VoxelFrame.material(Color.from_rgba8(60, 220, 120))
	step("Given two adjacent cells with the same base material", func():
		var plain := VoxelFrame.new()
		plain.set_cells({Vector3i(3, 3, 3): base, Vector3i(4, 3, 3): base})
		var builder := _build(plain, Vector3i.ZERO, false)
		expect(_vertices(builder).size() == 24, "the plain cell pair emits six quads (%d vertices)" % _vertices(builder).size())
		expect(_count_normals(_normals(builder), Vector3.BACK) == 4, "the plain plus Z plane merges into one quad (%d vertices)" % _count_normals(_normals(builder), Vector3.BACK))
	)
	step("When each cell paints its plus Z face with a different material", func():
		var split := VoxelFrame.new()
		split.set_cells({Vector3i(3, 3, 3): base, Vector3i(4, 3, 3): base})
		split.set_face_material(Vector3i(3, 3, 3), VoxelFrame.face_index(Vector3i.BACK), left)
		split.set_face_material(Vector3i(4, 3, 3), VoxelFrame.face_index(Vector3i.BACK), right)
		var builder := _build(split, Vector3i.ZERO, false)
		expect(_vertices(builder).size() == 28, "the face split emits seven quads (%d vertices)" % _vertices(builder).size())
		expect(_count_normals(_normals(builder), Vector3.BACK) == 8, "the plus Z plane splits into one quad per face material (%d vertices)" % _count_normals(_normals(builder), Vector3.BACK))
		var colors := _plane_colors(builder, Vector3.BACK)
		expect(colors.size() == 2, "the split plus Z plane holds two face colors (%d)" % colors.size())
	)


func _plane_colors(builder: VoxelMeshBuilder, direction: Vector3) -> Array:
	var colors: PackedColorArray = builder.surface_arrays[Mesh.ARRAY_COLOR]
	var normals: PackedVector3Array = builder.surface_arrays[Mesh.ARRAY_NORMAL]
	var found: Array = []
	for index in normals.size():
		if normals[index].is_equal_approx(direction) and not found.has(colors[index]):
			found.append(colors[index])
	return found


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

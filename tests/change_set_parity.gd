extends "res://tests/test.gd"


const LOCATIONS: Array[Vector3i] = [Vector3i.ZERO, Vector3i(2, 3, 4), Vector3i(-1, -2, 3)]
const WHITE := Color(0.9, 0.9, 0.9)
const RED := Color(0.8, 0.2, 0.2)

var _cases := 0
var _mismatches: Array[String] = []


func _ready() -> void:
	timeout = 180.0
	test("the native change set matches the GDScript write path", _parity, "change_set_parity")


func _parity() -> void:
	step("Given the native library and chunk locations around the origin", func():
		expect(LVENativeKernels.available(), "the native library is loaded")
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native library includes the change-set kernel")
	)
	step("When each write runs through both paths", func():
		for location: Vector3i in LOCATIONS:
			_run_location(location)
	)
	step("Then every write commits the same chunk state", func():
		expect(_cases >= 45, "the run covers every write case in every chunk")
		if not _mismatches.is_empty():
			print("CHANGE SET MISMATCH: %s" % [_mismatches.slice(0, 8)])
		expect(_mismatches.is_empty(), "the native change set keeps the reference state")
	)


func _run_location(location: Vector3i) -> void:
	var material := VoxelFrame.material(WHITE)
	var other := VoxelFrame.material(RED)
	var empty := VoxelFrame.material(Color.TRANSPARENT)
	var origin := location * VoxelFrame.CHUNK_SIZE
	var block := _box(origin + Vector3i(2, 2, 2), origin + Vector3i(9, 9, 9), material)
	var small := _box(origin + Vector3i(2, 2, 2), origin + Vector3i(3, 3, 3), material)
	var solid := _box(origin, origin + Vector3i(15, 15, 15), material)
	var mixed := _cell(origin + Vector3i(2, 2, 2), empty)
	mixed[origin + Vector3i(10, 10, 10)] = material
	mixed[origin + Vector3i(9, 9, 9)] = empty
	var uniform := _cell(origin + Vector3i(1, 1, 1), other)
	uniform[origin + Vector3i(2, 2, 2)] = other

	_case("paint an interior cell", location, {}, _cell(origin + Vector3i(5, 5, 5), material), null)
	_case("paint an edge cell", location, {}, _cell(origin + Vector3i(15, 5, 5), material), null)
	_case("dirty an empty chunk", location, {}, _cell(origin + Vector3i(5, 5, 5), empty), null)
	_case("erase an interior cell", location, block, _cell(origin + Vector3i(5, 5, 5), empty), null)
	_case("erase the lowest corner", location, block, _cell(origin + Vector3i(2, 2, 2), empty), null)
	_case("erase the highest corner", location, block, _cell(origin + Vector3i(9, 9, 9), empty), null)
	_case("erase one cell of the bounds", location, block, _cell(origin + Vector3i(2, 5, 5), empty), null)
	_case("paint and erase together", location, block, mixed, null)
	_case("replace a material", location, block, _cell(origin + Vector3i(5, 5, 5), other), null)
	_case("fill the chunk", location, block, _box(origin, origin + Vector3i(15, 15, 15), material), null)
	_case("empty the chunk", location, solid, _box(origin, origin + Vector3i(15, 15, 15), empty), null)
	_case("fill an empty chunk with empty cells", location, {}, _box(origin, origin + Vector3i(15, 15, 15), empty), null)
	_case("write a uniform material into a shared chunk", location, solid, uniform, other)
	_case("erase a sparse corner", location, small, _cell(origin + Vector3i(2, 2, 2), empty), null, true)
	_case("paint a sparse cell", location, small, _cell(origin + Vector3i(7, 7, 7), material), null, true)


func _case(label: String, location: Vector3i, setup: Dictionary, cells: Dictionary, uniform_material: Variant, sparse := false) -> void:
	_cases += 1
	var frame := VoxelFrame.new()
	if not setup.is_empty():
		frame.set_cells(setup)
	var start: VoxelFrame.Chunk = frame.chunks.get(location)
	if start == null:
		start = VoxelFrame.Chunk.new()
		start.location = location
	if sparse:
		start.compress_if_sparse()
		if not start.is_sparse():
			_mismatches.append("%s %s: the fixture is not sparse" % [label, location])
			return
	var changes := VoxelChangeSet.from_dictionary(cells)
	if changes.chunk_count() != 1:
		_mismatches.append("%s %s: the write spans %d chunks" % [label, location, changes.chunk_count()])
		return
	var native_outcome := _native_write(frame, start, changes, uniform_material, location)
	var reference_target := start.copy()
	reference_target.location = location
	var reference_copy := func() -> VoxelFrame.Chunk:
		return reference_target
	var reference_outcome: Array = start.apply_changes(cells, location * VoxelFrame.CHUNK_SIZE, reference_copy, uniform_material)
	_compare(label, location, native_outcome, reference_outcome)


func _native_write(frame: VoxelFrame, start: VoxelFrame.Chunk, changes: VoxelChangeSet, uniform_material: Variant, location: Vector3i) -> Array:
	var copy := func() -> VoxelFrame.Chunk:
		var target: VoxelFrame.Chunk = start.copy()
		target.location = location
		return target
	return frame._apply_changes_native(start, changes.slots[0], changes.ids[0], changes.materials, uniform_material, location * VoxelFrame.CHUNK_SIZE, copy)


func _compare(label: String, location: Vector3i, native_outcome: Array, reference_outcome: Array) -> void:
	if native_outcome.size() != 3:
		_mismatches.append("%s %s: the native kernel returned %s" % [label, location, native_outcome])
		return
	if int(native_outcome[2]) != int(reference_outcome[2]):
		_mismatches.append("%s %s: changed %d, reference %d" % [label, location, int(native_outcome[2]), int(reference_outcome[2])])
	if int(native_outcome[1]) != int(reference_outcome[1]):
		_mismatches.append("%s %s: face bits %d, reference %d" % [label, location, int(native_outcome[1]), int(reference_outcome[1])])
	if int(native_outcome[2]) == 0:
		return
	_compare_chunk(label, location, native_outcome[0], reference_outcome[0])


func _compare_chunk(label: String, location: Vector3i, native_chunk: VoxelFrame.Chunk, reference_chunk: VoxelFrame.Chunk) -> void:
	if native_chunk == null or reference_chunk == null:
		if native_chunk != reference_chunk:
			_mismatches.append("%s %s: one path drops the chunk" % [label, location])
		return
	if native_chunk.grid != reference_chunk.grid:
		_mismatches.append("%s %s: the grids differ" % [label, location])
	if native_chunk.materials != reference_chunk.materials:
		_mismatches.append("%s %s: the material rows differ" % [label, location])
	if native_chunk.occupied_count != reference_chunk.occupied_count:
		_mismatches.append("%s %s: occupied %d, reference %d" % [label, location, native_chunk.occupied_count, reference_chunk.occupied_count])
	if native_chunk.shared_materials != reference_chunk.shared_materials:
		_mismatches.append("%s %s: shared materials %s, reference %s" % [label, location, native_chunk.shared_materials, reference_chunk.shared_materials])
	if native_chunk.occupancy_revision != reference_chunk.occupancy_revision:
		_mismatches.append("%s %s: occupancy revisions %d and %d" % [label, location, native_chunk.occupancy_revision, reference_chunk.occupancy_revision])
	if native_chunk.bounds_dirty != reference_chunk.bounds_dirty:
		_mismatches.append("%s %s: bounds flags %s and %s" % [label, location, native_chunk.bounds_dirty, reference_chunk.bounds_dirty])
	if native_chunk.occupied_bounds != reference_chunk.occupied_bounds:
		_mismatches.append("%s %s: stored bounds %s and %s" % [label, location, native_chunk.occupied_bounds, reference_chunk.occupied_bounds])
	if native_chunk.get_bounds() != reference_chunk.get_bounds():
		_mismatches.append("%s %s: live bounds %s and %s" % [label, location, native_chunk.get_bounds(), reference_chunk.get_bounds()])


func _cell(cell_position: Vector3i, material: PackedFloat32Array) -> Dictionary:
	var cells := {}
	cells[cell_position] = material
	return cells


func _box(from: Vector3i, to: Vector3i, material: PackedFloat32Array) -> Dictionary:
	var cells := {}
	for z in range(from.z, to.z + 1):
		for y in range(from.y, to.y + 1):
			for x in range(from.x, to.x + 1):
				cells[Vector3i(x, y, z)] = material
	return cells

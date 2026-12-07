extends "res://tests/test.gd"


const MESH_SAMPLES := preload("res://tests/helpers/mesh_samples.gd")
const STRIDE := VoxelFrame.MATERIAL_STRIDE
const RED := Color.RED
const BLUE := Color.BLUE
const GREEN := Color.GREEN
const YELLOW := Color.YELLOW

var frame: VoxelFrame


func _ready() -> void:
	test("face materials store, compact and copy without changing the cell material", _core_run, "face_core")
	test("face storage round trips in version four and loads version three", _storage_run, "face_storage")
	test("a face-only edit creates an undo entry and copies the shared chunk", _history_run, "face_history")
	test("the mesher applies one face material and merges equal neighbours", _mesh_run, "face_mesh")
	test("a sparse chunk meshes its faces like a dense chunk", _sparse_run, "face_sparse")
	test("the face content key and the renderer signature follow a face edit", _key_run, "face_key")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	State.clear_selection()
	State.symmetry_axes = 0


func _core_run() -> void:
	step("Given a red voxel with a blue plus X face", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		expect(chunk.material_id(Vector3i.ZERO) == 1, "the cell keeps its base material")
		expect(chunk.face_material_id(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == 2, "the face holds one override row")
		expect(chunk.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(BLUE), "the face returns the override material")
		expect(frame.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.LEFT)) == VoxelFrame.material(RED), "a face without an override returns the base material")
		expect(chunk.face_snapshot().size() == 4096 * 6, "the face snapshot holds every slot")
		expect(chunk.face_snapshot()[VoxelFrame.face_index(Vector3i.RIGHT)] == 2, "the face snapshot holds the override id")
	)
	step("Then the six face indices match the axis and sign order", func():
		expect(VoxelFrame.face_index(Vector3i.LEFT) == 0, "negative X is face zero")
		expect(VoxelFrame.face_index(Vector3i.RIGHT) == 1, "positive X is face one")
		expect(VoxelFrame.face_index(Vector3i.DOWN) == 2, "negative Y is face two")
		expect(VoxelFrame.face_index(Vector3i.UP) == 3, "positive Y is face three")
		expect(VoxelFrame.face_index(Vector3i.FORWARD) == 4, "negative Z is face four")
		expect(VoxelFrame.face_index(Vector3i.BACK) == 5, "positive Z is face five")
		expect(VoxelFrame.face_index(Vector3i(2, 1, 0)) == 1, "the largest axis and its sign select the face")
	)
	step("When the face material equals the base material", func():
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(RED))
		expect(not chunk.face_materials.has(chunk.face_key(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT))), "an equal face material leaves no override")
		expect(chunk.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(RED), "the face falls back to the base material")
	)
	step("Then compaction keeps a material used only by a face", func():
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		chunk._compact()
		expect(chunk.materials.size() / STRIDE == 2, "compaction keeps the base row and the face row")
		expect(chunk.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(BLUE), "compaction keeps the face material")
		expect(chunk.face_material_id(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) != chunk.material_id(Vector3i.ZERO), "compaction keeps a separate face row")
		expect(not chunk.shared_materials, "one base use and one face use share no row")
	)
	step("When two faces use one override material", func():
		frame.set_cell(Vector3i.RIGHT, VoxelFrame.material(RED))
		frame.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		chunk._compact()
		expect(chunk.shared_materials, "a material used by two faces counts as shared")
		expect(chunk.materials.size() / STRIDE == 2, "both faces reuse one row")
	)
	step("Then a transparent face material clears the override", func():
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		var revision := chunk.voxel_revision
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(Color.TRANSPARENT))
		expect(not chunk.face_materials.has(chunk.face_key(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT))), "a transparent face material removes the override")
		var cleared := chunk.voxel_revision
		expect(cleared > revision, "the clear changes the chunk revision")
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(Color.TRANSPARENT))
		expect(chunk.voxel_revision == cleared, "a repeated transparent face write keeps the revision")
	)
	step("Then an erase removes the six face keys of its cell", func():
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		var slot := VoxelFrame.Chunk.cell_slot(Vector3i.ZERO)
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.TRANSPARENT))
		var remainder := false
		for face in 6:
			if chunk.face_materials.has(slot * 6 + face):
				remainder = true
		expect(not remainder, "the erased cell leaves no face override")
	)
	step("Then a copy owns an independent face dictionary", func():
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		var copy := chunk.copy()
		copy.face_materials.clear()
		expect(not chunk.face_materials.is_empty(), "the source keeps its face overrides")
	)


func _storage_run() -> void:
	var faces_key := VoxelFrame.Chunk.cell_slot(Vector3i.ZERO) * 6 + VoxelFrame.face_index(Vector3i.RIGHT)
	var cell_key := VoxelFrame.Chunk.cell_slot(Vector3i(1, 0, 0)) * 6 + VoxelFrame.face_index(Vector3i.LEFT)
	step("Given a frame with two cells and two face overrides", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		frame.set_cell(Vector3i.RIGHT, VoxelFrame.material(BLUE))
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(GREEN))
		frame.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.LEFT), VoxelFrame.material(YELLOW))
		var data := frame.storage_data()
		expect(data[0] == 4, "the storage uses version four")
		var record: Array = data[1][0]
		expect(record.size() == 4, "the version four record holds a face list")
		var face_records: PackedInt32Array = record[3]
		expect(face_records.size() == 4, "the face list holds two pairs")
		expect(face_records[0] == faces_key and face_records[2] == cell_key, "the face keys are sorted")
		expect(VoxelFrame.validate_storage(data) == 2, "the version four storage is valid")
	)
	step("When the version four storage restores", func():
		var restored := VoxelFrame.new()
		restored.restore_storage(frame.storage_data())
		expect(restored.get_color(Vector3i.ZERO) == RED, "the first cell keeps its base color")
		expect(restored.get_color(Vector3i.RIGHT) == BLUE, "the second cell keeps its base color")
		expect(restored.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(GREEN), "the first face keeps its material")
		expect(restored.face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.LEFT)) == VoxelFrame.material(YELLOW), "the second face keeps its material")
		expect(restored.storage_data()[1][0][3] == frame.storage_data()[1][0][3], "the face list reserializes the same")
	)
	step("Given a version three record with a solid red chunk", func():
		var table := VoxelFrame.material(Color.TRANSPARENT)
		table.append_array(VoxelFrame.material(RED))
		var storage := [3, [[Vector3i.ZERO, table, PackedInt32Array([1])]]]
		expect(VoxelFrame.validate_storage(storage) == 4096, "the version three storage is valid")
		var restored := VoxelFrame.new()
		restored.restore_storage(storage)
		expect(restored.get_color(Vector3i.ZERO) == RED, "the version three cell keeps its color")
		expect(restored.chunks[Vector3i.ZERO].face_materials.is_empty(), "the version three chunk holds no face override")
		var upgraded := restored.storage_data()
		expect(upgraded[0] == 4 and upgraded[1][0].size() == 4, "the version three frame saves as version four")
	)
	step("Then invalid face records are rejected", func():
		var table := VoxelFrame.material(Color.TRANSPARENT)
		table.append_array(VoxelFrame.material(RED))
		var nodes := PackedInt32Array([1])
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, nodes, PackedInt32Array([faces_key, 1])]]]) == -1, "a face must not repeat the base material")
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, nodes, PackedInt32Array([faces_key, 1, faces_key, 1])]]]) == -1, "a face key must not repeat")
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, nodes, PackedInt32Array([4096 * 6, 1])]]]) == -1, "a face key must stay in range")
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, nodes, PackedInt32Array([faces_key, 0])]]]) == -1, "a face id must be positive")
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, PackedInt32Array([0]), PackedInt32Array([faces_key, 1])]]]) == -1, "a face must sit on an occupied cell")
		table.append_array(VoxelFrame.material(BLUE))
		expect(VoxelFrame.validate_storage([4, [[Vector3i.ZERO, table, nodes, PackedInt32Array([faces_key, 2])]]]) == 4096, "a distinct face material is valid")
	)


func _history_run() -> void:
	step("Given a captured shared chunk", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		var snapshot := frame.capture()
		expect(snapshot[Vector3i.ZERO] == frame.chunks[Vector3i.ZERO], "the capture shares the chunk")
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var frozen: VoxelFrame.Chunk = snapshot[Vector3i.ZERO]
		expect(frozen.face_materials.is_empty(), "the captured chunk keeps no face override")
		expect(frame.chunks[Vector3i.ZERO] != frozen, "the write replaces the shared chunk")
		expect(frame.face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(BLUE), "the live frame holds the face material")
	)
	step("When a face-only write opens an edit", func():
		State.document = VoxelDocument.new()
		frame = State.get_current_voxel_frame()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		var transaction := State.begin_edit()
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		State.finish_edit(transaction)
		expect(State.undo_redo.has_undo(), "the face-only write creates an undo action")
	)
	step("Then undo restores the base face and redo restores the override", func():
		State.undo_redo.undo()
		expect(State.get_current_voxel_frame().face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(RED), "undo drops the face override")
		State.undo_redo.redo()
		expect(State.get_current_voxel_frame().face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT)) == VoxelFrame.material(BLUE), "redo restores the face override")
	)


func _mesh_run() -> void:
	step("Given a red cube with a blue plus X face", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		var plain := _build(frame)
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var face := _build(frame)
		expect(plain.surface_arrays[Mesh.ARRAY_VERTEX].size() == 24, "the plain cube keeps four vertices on each face")
		expect(face.surface_arrays[Mesh.ARRAY_VERTEX].size() == 24, "the face override adds no vertex")
		var albedo := _albedo(face)
		var right_uv: Variant = MESH_SAMPLES.uv_at(face.surface_arrays, Vector3(0.5, 0.0, 0.0), Vector3.RIGHT)
		var left_uv: Variant = MESH_SAMPLES.uv_at(face.surface_arrays, Vector3(-0.5, 0.0, 0.0), Vector3.LEFT)
		expect(right_uv != null and albedo.get_pixelv(Vector2i(right_uv * Vector2(face.atlas_size))).is_equal_approx(BLUE), "the plus X face holds the override color")
		expect(left_uv != null and albedo.get_pixelv(Vector2i(left_uv * Vector2(face.atlas_size))).is_equal_approx(RED), "the minus X face keeps the base color")
	)
	step("Then a face override reuses its matching base row", func():
		var pair := VoxelFrame.new()
		pair.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		pair.set_cell(Vector3i.RIGHT, VoxelFrame.material(BLUE))
		pair.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.UP), VoxelFrame.material(RED))
		var builder := _build(pair)
		var uv: Variant = MESH_SAMPLES.uv_at(builder.surface_arrays, Vector3(1.0, 0.5, 0.0), Vector3.UP)
		expect(uv != null, "the blue cell emits its plus Y face")
		if uv != null:
			var albedo := _albedo(builder)
			expect(albedo.get_pixelv(Vector2i(uv * Vector2(builder.atlas_size))).is_equal_approx(RED), "the override reads the red base row, not the blue base row")
	)
	step("When two adjacent plus Z faces share one override material", func():
		var plain_two := VoxelFrame.new()
		plain_two.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		plain_two.set_cell(Vector3i.RIGHT, VoxelFrame.material(RED))
		var plain_two_vertices: int = _build(plain_two).surface_arrays[Mesh.ARRAY_VERTEX].size()
		var merged := VoxelFrame.new()
		merged.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		merged.set_cell(Vector3i.RIGHT, VoxelFrame.material(RED))
		merged.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.BACK), VoxelFrame.material(BLUE))
		merged.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.BACK), VoxelFrame.material(BLUE))
		var split := VoxelFrame.new()
		split.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		split.set_cell(Vector3i.RIGHT, VoxelFrame.material(RED))
		split.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.BACK), VoxelFrame.material(BLUE))
		split.set_face_material(Vector3i.RIGHT, VoxelFrame.face_index(Vector3i.BACK), VoxelFrame.material(GREEN))
		var merged_vertices: int = _build(merged).surface_arrays[Mesh.ARRAY_VERTEX].size()
		var split_vertices: int = _build(split).surface_arrays[Mesh.ARRAY_VERTEX].size()
		expect(merged_vertices == plain_two_vertices, "two equal neighbour faces merge like plain faces")
		expect(split_vertices > merged_vertices, "two different neighbour faces split into more vertices")
	)


func _sparse_run() -> void:
	var colors: Array[Color] = [RED, GREEN, BLUE]
	var cells := {}
	for index in 44:
		cells[Vector3i(index % 8, (index / 8) % 8, index / 64)] = VoxelFrame.material(colors[index % colors.size()])
	var dense := VoxelFrame.new()
	dense.set_cells(cells)
	var exposed := Vector3i(0, 0, 0)
	dense.set_face_material(exposed, VoxelFrame.face_index(Vector3i.LEFT), VoxelFrame.material(YELLOW))
	dense.set_face_material(exposed, VoxelFrame.face_index(Vector3i.BACK), VoxelFrame.material(BLUE))
	var sparse := VoxelFrame.new()
	sparse.restore_storage(dense.storage_data())
	step("Given a sparse chunk with the same face overrides", func():
		expect(sparse.chunks[Vector3i.ZERO].is_sparse(), "the restored chunk is sparse")
		expect(sparse.face_material(exposed, VoxelFrame.face_index(Vector3i.LEFT)) == VoxelFrame.material(YELLOW), "the sparse frame keeps the first face")
		expect(sparse.face_material(exposed, VoxelFrame.face_index(Vector3i.BACK)) == VoxelFrame.material(BLUE), "the sparse frame keeps the second face")
	)
	step("Then the sparse textured mesh matches the dense textured mesh", func():
		expect(_build(sparse).surface_arrays == _build(dense).surface_arrays, "the sparse face mesh matches the dense face mesh")
	)


func _key_run() -> void:
	step("Given a chunk with one base material", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(RED))
		var chunk: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		var before: PackedInt64Array = chunk.content_key()
		var signature := VoxelRenderer._signature(frame, Vector3i.ZERO, false)
		expect(before.size() == 4, "the content key holds four values")
		expect(before[2] == 0, "a chunk without face overrides reports a zero face hash")
		expect(signature.size() == 1 + 7 * 3, "the renderer key holds one mode and seven triples")
		frame.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(BLUE))
		var after: PackedInt64Array = chunk.content_key()
		expect(after.size() == 4 and after[2] != 0, "a face override changes the face hash")
		expect(after != before, "a face override changes the content key")
		expect(VoxelRenderer._signature(frame, Vector3i.ZERO, false) != signature, "a face override changes the renderer signature")
	)
	step("Then equals sees a face-only change", func():
		var other := frame.copy_frame()
		var first: VoxelFrame.Chunk = frame.chunks[Vector3i.ZERO]
		var second: VoxelFrame.Chunk = other.chunks[Vector3i.ZERO]
		expect(first.equals(second), "a copy equals its source")
		other.set_face_material(Vector3i.ZERO, VoxelFrame.face_index(Vector3i.RIGHT), VoxelFrame.material(RED))
		expect(not first.equals(other.chunks[Vector3i.ZERO]), "a face-only change breaks equality")
	)


func _build(source: VoxelFrame) -> VoxelMeshBuilder:
	var builder := VoxelMeshBuilder.new()
	builder.source_frame = source
	builder.chunk_location = Vector3i.ZERO
	builder.texture_materials = true
	builder.run()
	return builder


func _albedo(builder: VoxelMeshBuilder) -> Image:
	return Image.create_from_data(builder.atlas_size.x, builder.atlas_size.y, false, Image.FORMAT_RGBA8, builder.atlas_albedo)

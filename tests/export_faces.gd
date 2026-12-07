extends "res://tests/test.gd"

const EXPORT := preload("res://plugins/Export/GLTFExport.gd")
const MESH_SAMPLES := preload("res://tests/helpers/mesh_samples.gd")

var frame: VoxelFrame
var job: RefCounted


func _ready() -> void:
	test("the textured export samples the plus X face material", _textured_face, "export_faces_textured")
	test("the palette export keeps the face and base materials", _palette_face, "export_faces_palette")
	test("a face-only frame change reaches the second frame atlas", _animated_face, "export_faces_animated", {"timeout": 30.0})
	test("a face override in a second chunk samples its material", _second_chunk, "export_faces_second_chunk")
	test("the palette export splits a merged plane at a face material", _palette_split, "export_faces_palette_split")


func _base_material() -> PackedFloat32Array:
	return VoxelFrame.material(Color(0.8, 0.2, 0.2), Color(0.1, 0.0, 0.0), 0.1, 0.9)


func _override_material() -> PackedFloat32Array:
	return VoxelFrame.material(Color(0.2, 0.3, 0.9), Color(0.0, 0.5, 0.0), 0.8, 0.2)


func _other_material() -> PackedFloat32Array:
	return VoxelFrame.material(Color(0.2, 0.8, 0.3), Color(0.0, 0.0, 0.4), 0.4, 0.5)


func _far_material() -> PackedFloat32Array:
	return VoxelFrame.material(Color(0.9, 0.8, 0.1), Color(0.6, 0.6, 0.0), 0.0, 1.0)


func _paint(source: VoxelFrame, cell: Vector3i, base: PackedFloat32Array, face: PackedFloat32Array) -> void:
	source.set_cell(cell, base)
	if not face.is_empty():
		source.set_face_material(cell, VoxelFrame.face_index(Vector3i.RIGHT), face)


func _textured_face() -> void:
	step("Given a cube with a plus X face override", func():
		frame = VoxelFrame.new()
		_paint(frame, Vector3i.ZERO, _base_material(), _override_material())
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
	)
	step("When the frame exports with the chart atlas", func():
		job.run()
	)
	step("Then the plus X texel holds the override and the minus X texel the base", func():
		expect(job.error == OK, "the textured face export completes")
		_expect_face_material(job.frame_surfaces[0], Vector3(0.5, 0.0, 0.0), Vector3.RIGHT, _override_material(), "the plus X face")
		_expect_face_material(job.frame_surfaces[0], Vector3(-0.5, 0.0, 0.0), Vector3.LEFT, _base_material(), "the minus X face")
	)
	job = null


func _palette_face() -> void:
	step("Given the same cube without the chart atlas", func():
		frame = VoxelFrame.new()
		_paint(frame, Vector3i.ZERO, _base_material(), _override_material())
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.textured = false
		job.center_origin = false
	)
	step("When the frame exports with one palette texel per material", func():
		job.run()
	)
	step("Then the palette holds both materials and each face samples its own", func():
		expect(job.error == OK, "the palette face export completes")
		expect(job.shared_atlas.patches.size() == 2, "the palette holds the base and the face material")
		_expect_face_material(job.frame_surfaces[0], Vector3(0.5, 0.0, 0.0), Vector3.RIGHT, _override_material(), "the plus X face")
		_expect_face_material(job.frame_surfaces[0], Vector3(-0.5, 0.0, 0.0), Vector3.LEFT, _base_material(), "the minus X face")
	)
	job = null


func _animated_face() -> void:
	var first := VoxelFrame.new()
	var second := VoxelFrame.new()
	step("Given a cube that stays in place and gains a plus X face override", func():
		_paint(first, Vector3i.ZERO, _base_material(), PackedFloat32Array())
		_paint(second, Vector3i.ZERO, _base_material(), _override_material())
		job = EXPORT.ExportJob.new()
		job.frames.append(first)
		job.frames.append(second)
		job.center_origin = false
	)
	step("When the two frames export into one atlas", func():
		job.run()
	)
	step("Then the face change moves the cell into the dynamic surface", func():
		expect(job.error == OK, "the two-frame face export completes")
		expect(job.frame_diff != null, "the export compares the frames")
		expect(not job.frame_diff.is_cell_stable(Vector3i.ZERO), "a face-only change makes the cell dynamic")
	)
	step("Then frame one samples the base and frame two samples the override", func():
		expect(job.frame_surfaces.size() == 2, "the export builds two frames")
		_expect_face_material(job.frame_surfaces[0], Vector3(0.5, 0.0, 0.0), Vector3.RIGHT, _base_material(), "the first frame plus X face")
		_expect_face_material(job.frame_surfaces[1], Vector3(0.5, 0.0, 0.0), Vector3.RIGHT, _override_material(), "the second frame plus X face")
		_expect_face_material(job.frame_surfaces[1], Vector3(-0.5, 0.0, 0.0), Vector3.LEFT, _base_material(), "the second frame minus X face")
	)
	job = null


func _second_chunk() -> void:
	step("Given a cube in each of two chunks with a face override on the far cube", func():
		frame = VoxelFrame.new()
		_paint(frame, Vector3i.ZERO, _base_material(), PackedFloat32Array())
		_paint(frame, Vector3i(20, 0, 0), _other_material(), _far_material())
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.center_origin = false
	)
	step("When the frame exports", func():
		job.run()
	)
	step("Then the far plus X face keeps the override and its other faces keep the base", func():
		expect(job.error == OK, "the two-chunk face export completes")
		_expect_face_material(job.frame_surfaces[0], Vector3(20.5, 0.0, 0.0), Vector3.RIGHT, _far_material(), "the far cube plus X face")
		_expect_face_material(job.frame_surfaces[0], Vector3(19.5, 0.0, 0.0), Vector3.LEFT, _other_material(), "the far cube minus X face")
		_expect_face_material(job.frame_surfaces[0], Vector3(0.5, 0.0, 0.0), Vector3.RIGHT, _base_material(), "the near cube plus X face")
	)
	job = null


func _palette_split() -> void:
	step("Given two adjacent cells with the same base and different plus Z faces", func():
		frame = VoxelFrame.new()
		frame.set_cell(Vector3i(3, 3, 3), _base_material())
		frame.set_cell(Vector3i(4, 3, 3), _base_material())
		frame.set_face_material(Vector3i(3, 3, 3), VoxelFrame.face_index(Vector3i.BACK), _override_material())
		frame.set_face_material(Vector3i(4, 3, 3), VoxelFrame.face_index(Vector3i.BACK), _other_material())
		job = EXPORT.ExportJob.new()
		job.frames.append(frame)
		job.textured = false
		job.center_origin = false
	)
	step("When the frame exports with one palette texel per material", func():
		job.run()
	)
	step("Then each plus Z face keeps its own patch and color", func():
		expect(job.error == OK, "the palette split export completes")
		expect(job.shared_atlas.patches.size() == 3, "the palette holds the base and both face materials (%d)" % job.shared_atlas.patches.size())
		var first: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[0], Vector3(3, 3, 3.5), Vector3.BACK)
		var second: Variant = MESH_SAMPLES.uv_at(job.frame_surfaces[0], Vector3(4, 3, 3.5), Vector3.BACK)
		expect(first != null and second != null, "both plus Z faces have a UV")
		if first != null and second != null:
			expect(_patch_index(first as Vector2) != _patch_index(second as Vector2), "the two plus Z faces use different patches")
		_expect_face_material(job.frame_surfaces[0], Vector3(3, 3, 3.5), Vector3.BACK, _override_material(), "the first plus Z face")
		_expect_face_material(job.frame_surfaces[0], Vector3(4, 3, 3.5), Vector3.BACK, _other_material(), "the second plus Z face")
		_expect_face_material(job.frame_surfaces[0], Vector3(3, 3, 2.5), Vector3.FORWARD, _base_material(), "the minus Z face")
	)
	job = null


func _patch_index(uv: Vector2) -> int:
	var point := uv * Vector2(job.shared_atlas.size)
	for index in job.shared_atlas.patches.size():
		var patch: Dictionary = job.shared_atlas.patches[index]
		var position: Vector2i = patch.position
		var size: Vector2i = patch.size
		if point.x >= position.x and point.y >= position.y and point.x < position.x + size.x and point.y < position.y + size.y:
			return index
	return -1


func _expect_face_material(arrays: Array, point: Vector3, normal: Vector3, material: PackedFloat32Array, label: String) -> void:
	var uv: Variant = MESH_SAMPLES.uv_at(arrays, point, normal)
	expect(uv != null, "%s has a UV" % label)
	if uv == null:
		return
	var texel := Vector2i((uv as Vector2) * Vector2(job.shared_atlas.size))
	var albedo: Color = job.shared_atlas.albedo.get_pixelv(texel)
	var finish: Color = job.shared_atlas.orm.get_pixelv(texel)
	var emission: Color = job.shared_atlas.emission.get_pixelv(texel).srgb_to_linear() * job.shared_atlas.emission_energy
	var color := Color(material[0], material[1], material[2], material[3])
	expect(_near_color(albedo, color, 0.01), "%s keeps its albedo (%s)" % [label, albedo])
	expect(absf(finish.g - material[8]) < 0.01, "%s keeps its roughness (%f)" % [label, finish.g])
	expect(absf(finish.b - material[7]) < 0.01, "%s keeps its metallic (%f)" % [label, finish.b])
	expect(_near_color(emission, Color(material[4], material[5], material[6]), 0.03, false), "%s keeps its emission (%s)" % [label, emission])


func _near_color(actual: Color, expected: Color, tolerance: float, alpha := true) -> bool:
	return absf(actual.r - expected.r) < tolerance and absf(actual.g - expected.g) < tolerance and absf(actual.b - expected.b) < tolerance and (not alpha or absf(actual.a - expected.a) < tolerance)

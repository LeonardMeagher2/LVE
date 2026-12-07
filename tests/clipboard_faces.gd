extends "res://tests/test.gd"


const FACE_LEFT := 0
const FACE_RIGHT := 1
const FACE_DOWN := 2
const FACE_UP := 3
const FACE_FORWARD := 4
const FACE_BACK := 5


var clipboard: Node
var frame: VoxelFrame
var original_clipboard := ""
var base_color := Color.from_rgba8(200, 60, 60)
var other_base_color := Color.from_rgba8(40, 120, 40)
var face_color := Color.from_rgba8(60, 200, 60)
var other_face_color := Color.from_rgba8(60, 60, 200)
var face_emission := Color(0.15, 0.35, 0.55)
const FACE_METALLIC := 0.4
const FACE_ROUGHNESS := 0.35


func _ready() -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		original_clipboard = DisplayServer.clipboard_get()
	test("a copied face and base material reach another chunk", _copy_paste_chunk, "clipboard_faces_chunk")
	test("a paste replaces a destination face map instead of merging it", _paste_overwrites, "clipboard_faces_overwrite")
	test("cut removes the source cell and its face", _cut_source, "clipboard_faces_cut")
	test("a legacy payload without voxel_faces still pastes cells", _legacy_payload, "clipboard_faces_legacy")
	test("one undo removes the pasted cell and its face", _undo_paste, "clipboard_faces_undo")


func before_test() -> void:
	clipboard = plugin("ClipboardPlugin")
	clipboard.cancel_paste()
	if clipboard._paste_tool.is_inside_tree():
		clipboard.remove_editor_node(clipboard._paste_tool)
	clipboard._pattern = {}
	clipboard._selection_pattern = {}
	clipboard._material_pattern = {}
	clipboard._face_pattern = {}
	clipboard._clipboard_text = ""
	clipboard._has_clipboard_voxels = false
	clipboard._has_clipboard_image = false
	clipboard._rejected_clipboard_text = ""
	State.document = VoxelDocument.new()
	State.current_frame = 0
	State.undo_redo.clear_history()
	State.clear_selection()
	State.symmetry_axes = 0
	State.slice_layers = 0
	frame = State.get_current_voxel_frame()


func after_test() -> void:
	clipboard.cancel_paste()
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(original_clipboard)


func _base_material() -> PackedFloat32Array:
	return VoxelFrame.material(base_color)


func _other_base_material() -> PackedFloat32Array:
	return VoxelFrame.material(other_base_color)


func _face_material() -> PackedFloat32Array:
	return VoxelFrame.material(face_color, face_emission, FACE_METALLIC, FACE_ROUGHNESS)


func _other_face_material() -> PackedFloat32Array:
	return VoxelFrame.material(other_face_color, Color.BLACK, 0.0, 1.0)


func _paint_source() -> void:
	frame.set_cell(Vector3i.ZERO, _base_material())
	frame.set_face_material(Vector3i.ZERO, FACE_RIGHT, _face_material())
	State.selection.clear()
	State.selection.add(Vector3i.ZERO)
	State.selection_changed.emit()


func _new_document() -> void:
	State.document = VoxelDocument.new()
	State.current_frame = 0
	State.clear_selection()
	frame = State.get_current_voxel_frame()


func _copy() -> void:
	clipboard.copy_voxels()
	expect(not clipboard._pattern.is_empty(), "the copy installs a pattern")
	expect(not clipboard._face_pattern.is_empty(), "the copy installs a face pattern")


func _paste_at(center: Vector3i) -> void:
	clipboard.paste_voxels()
	expect(clipboard._paste_tool._active, "the paste placement starts")
	clipboard._paste_tool._update_endpoint(center)
	var event := InputEventKey.new()
	event.keycode = KEY_ENTER
	event.pressed = true
	clipboard._paste_tool.handle_input(event, Vector2.ZERO)


func _set_clipboard(text: String) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
		DisplayServer.clipboard_set(text)
	else:
		clipboard._clipboard_text = text


func _copy_paste_chunk() -> void:
	step("Given a painted cell at the origin", func():
		_paint_source()
		expect(frame.face_material(Vector3i.ZERO, FACE_RIGHT) == _face_material(), "the source holds the full nine-float face material")
	)
	step("When the user copies the cell", _copy)
	step("And pastes it into another document and chunk", func():
		_new_document()
		_paste_at(Vector3i(20, 0, 0))
	)
	step("Then the destination chunk holds the cell with its face", func():
		var destination := Vector3i(20, 0, 0)
		expect(VoxelFrame.chunk_position(destination) != VoxelFrame.chunk_position(Vector3i.ZERO), "the destination sits in another chunk")
		expect(frame.has(destination), "the paste writes the cell")
		expect(frame.get_material(destination) == _base_material(), "the paste writes the full nine-float base material")
		expect(frame.face_material(destination, FACE_RIGHT) == _face_material(), "the paste writes the full nine-float face material")
		expect(frame.face_overrides(destination).size() == 1, "the destination holds exactly one face override")
	)


func _paste_overwrites() -> void:
	step("Given a painted source cell and a destination with another face", func():
		_paint_source()
		_copy()
		_new_document()
		frame.set_cell(Vector3i(20, 0, 0), _other_base_material())
		frame.set_face_material(Vector3i(20, 0, 0), FACE_LEFT, _other_face_material())
		frame.set_face_material(Vector3i(20, 0, 0), FACE_UP, _other_face_material())
		expect(frame.face_overrides(Vector3i(20, 0, 0)).size() == 2, "the destination starts with two face overrides")
	)
	step("When the user pastes over the destination", func():
		_paste_at(Vector3i(20, 0, 0))
	)
	step("Then only the pasted face remains", func():
		var destination := Vector3i(20, 0, 0)
		expect(frame.face_overrides(destination).size() == 1, "the paste replaces the destination face map")
		expect(frame.face_material(destination, FACE_RIGHT) == _face_material(), "the pasted face arrives")
		expect(frame.face_material(destination, FACE_LEFT) == _base_material(), "the old minus X face is cleared")
		expect(frame.face_material(destination, FACE_UP) == _base_material(), "the old plus Y face is cleared")
		expect(frame.get_material(destination) == _base_material(), "the destination base material is the pasted one")
	)


func _cut_source() -> void:
	step("Given a selected painted cell", _paint_source)
	step("When the user cuts the selection", func():
		clipboard.cut_voxels()
	)
	step("Then the source cell and its face are gone", func():
		expect(not frame.has(Vector3i.ZERO), "the cut removes the source cell")
		expect(frame.face_overrides(Vector3i.ZERO).is_empty(), "the cut removes the source face")
		expect(not clipboard._pattern.is_empty(), "the cut keeps the copied pattern")
		expect(not clipboard._face_pattern.is_empty(), "the cut keeps the copied face pattern")
	)
	step("When the user undoes the cut", func():
		State.undo_redo.undo()
	)
	step("Then the cell and its face return", func():
		expect(frame.has(Vector3i.ZERO), "the undo restores the cell")
		expect(frame.face_material(Vector3i.ZERO, FACE_RIGHT) == _face_material(), "the undo restores the face")
		expect(frame.get_material(Vector3i.ZERO) == _base_material(), "the undo restores the base material")
	)


func _legacy_payload() -> void:
	var record := [20, 0, 0]
	for value in _base_material():
		record.append(value)
	var text := JSON.stringify({"voxel_voxels": [record], "voxel_selection": []}, "", false, true)
	step("Given a payload with no voxel_faces key", func():
		_set_clipboard(text)
		clipboard._pattern = {}
		clipboard._face_pattern = {}
		clipboard._clipboard_text = ""
	)
	step("When the user pastes the payload", func():
		clipboard.paste_voxels()
	)
	var deadline := Time.get_ticks_msec() + 8000
	while clipboard._import_job != null and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	step("Then the cells paste without face overrides", func():
		expect(clipboard._paste_tool._active, "the legacy payload starts a paste")
		expect(clipboard._face_pattern.is_empty(), "the legacy payload installs no face pattern")
		clipboard._paste_tool._update_endpoint(Vector3i.ZERO)
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = true
		clipboard._paste_tool.handle_input(event, Vector2.ZERO)
		expect(frame.has(Vector3i(20, 0, 0)), "the legacy payload writes its cell")
		expect(frame.get_material(Vector3i(20, 0, 0)) == _base_material(), "the legacy payload keeps the base material")
		expect(frame.face_overrides(Vector3i(20, 0, 0)).is_empty(), "the legacy payload writes no face override")
	)


func _undo_paste() -> void:
	step("Given a copied painted cell", func():
		_paint_source()
		_copy()
		_new_document()
	)
	step("When the user pastes into the empty frame", func():
		_paste_at(Vector3i(20, 0, 0))
	)
	step("Then one undo removes the cell and its face", func():
		var destination := Vector3i(20, 0, 0)
		expect(frame.has(destination), "the paste writes the cell")
		expect(frame.face_material(destination, FACE_RIGHT) == _face_material(), "the paste writes the face")
		expect(State.undo_redo.has_undo(), "the paste creates one history action")
		State.undo_redo.undo()
		expect(not frame.has(destination), "the undo removes the pasted cell")
		expect(frame.face_overrides(destination).is_empty(), "the undo removes the pasted face")
		expect(frame.count() == 0, "the undo leaves the destination frame empty")
		expect(not State.undo_redo.has_undo(), "the paste is one undo step")
	)

extends "res://tests/test.gd"

var exporter: Node
var _editor_color: Color
var tabs: TabContainer
var original_camera: Transform3D
var original_selection: Dictionary
var original_document: VoxelDocument
var extra_tab: Control
var error: Error
var saved_revision := 0
var saved_preview: Image
var complete_frames := true
const MODEL_PATH := "user://voxel_workspace_model.glb"
const SHEET_PATH := "user://voxel_workspace_sheet.png"


func _ready() -> void:
	timeout = 45.0
	test("Export shares plugin tabs and previews both formats without changing the editor", _run)
	test("Export preview shading follows the environment after a model swap", _shading_swap, "shading_swap")
	test("Export preview playback survives a frame rebuild", _preview_rebuild, "preview_rebuild")
	test("the tile fit clears transparent colors", _transparent_fit, "transparent_fit")
	test("one turntable view stops at two", _views_floor, "views_floor")
	test("the preview keeps the authored pixels per voxel", _preview_scale, "preview_scale")
	test("the dither value button saves and restores the strength", _dither_button, "dither_button")
	test("the export preview has the environment controls", _environment_controls_present, "environment_controls_present")
	test("the export preview uses the export light", _preview_export_light, "preview_export_light")
	test("the status text and the export guard use the written tile", _tile_report, "tile_report")


func _run() -> void:
	step("Given two colored frames and an editor selection", func():
		exporter = plugin("ExportPlugin")
		tabs = main.get_node("%TabContainer")
		State.document = VoxelDocument.new()
		State.document.set_cell(0, Vector3i(4, 2, 1), VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(5, 2, 1), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
		State.active_tag = State.document.add_tag("Second", 1, 1)
		State.selection.from_box(Vector3i(4, 2, 1), Vector3i(5, 2, 1))
		select_toolbar_item("Toolbar", "Eraser")
		original_document = State.document
		original_selection = State.selection.capture()
		original_camera = camera_rig().transform
	)
	step("When a plugin adds, opens, and removes another workspace", func():
		extra_tab = VBoxContainer.new()
		extra_tab.name = "Extra"
		exporter.add_tab(extra_tab)
		exporter.add_tab(extra_tab)
		expect(tabs.get_tab_count() == 3, "adding the same plugin tab keeps one workspace")
		exporter.show_tab(extra_tab)
		expect(tabs.get_current_tab_control() == extra_tab, "a plugin can open its tab")
	)
	step("Then removing the active plugin tab returns to the editor", func():
		exporter.remove_tab(extra_tab)
		expect(tabs.get_current_tab_control() == main.get_node("%Editor"), "removing the active tab restores the editor")
		expect(extra_tab.get_parent() == null, "the plugin retains ownership of the detached tab")
		extra_tab.free()
	)
	step("When the user opens Export", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then both export panels use a separate workspace", func():
		expect(tabs.get_current_tab_control() == exporter._workspace, "the export button opens its plugin tab")
		expect(not tabs.tabs_visible, "workspace navigation adds no tab header row")
		expect(not main.get_node("%Editor").can_process(), "the hidden editor stops processing input")
		expect(exporter._model_camera is EditorCameraRig, "the model preview uses the shared camera controls")
		expect(exporter._model_viewport.find_world_3d() != editor_viewport().find_world_3d(), "the preview has an independent 3D world")
		expect(not exporter._dialog.visible and not exporter._sheet_dialog.visible, "opening Export creates no save dialog")
		expect(exporter._menu_item.get_node("ExportBtn").button_pressed, "the export toggle shows the active workspace")
		expect(not exporter._workspace.has_node("Header"), "the previews use the space without a workspace heading")
		var panels: Control = exporter._workspace.get_node("Panels")
		expect(panels is BoxContainer, "the export panels share one container")
		expect(not (panels as BoxContainer).vertical, "the desktop keeps the panels side by side")
		expect(not exporter._model.has_node("Title") and not exporter._controls.has_node("Title"), "the previews start without redundant headings")
		expect(not exporter._workspace.has_node("Activity") and not exporter._model.has_node("Summary") and not exporter._controls.has_node("Summary"), "the workspace uses the shared bottom status bar")
	)
	step("When mouse input reaches the hidden editor viewport", func():
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = camera_rig().unproject_position(Vector3(4, 2.5, 1))
		event.pressed = true
		editor_viewport().push_input(event)
		event.pressed = false
		editor_viewport().push_input(event)
	)
	step("Then hidden editor tools leave the document unchanged", func():
		expect(State.get_voxel_frame(0).has(Vector3i(4, 2, 1)), "the hidden Eraser tool preserves the selected voxel")
		expect(not State.undo_redo.has_undo(), "export preview input adds no editor undo action")
	)
	step("When the user preserves the document origin", func():
		exporter._model.get_node("AnimationRow/Center").button_pressed = false
	)
	await get_tree().process_frame
	await get_tree().process_frame
	error = await exporter.export_gltf(MODEL_PATH)
	step("Then the preview and saved model preserve the same origin", func():
		expect(error == OK, "the model exports with its document origin")
		expect(exporter._model_renderer.transform == Transform3D.IDENTITY, "the preview preserves the document origin")
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		expect(document.append_from_file(MODEL_PATH, state) == OK, "the model imports successfully")
		var meshes := state.get_meshes()
		expect(meshes.size() == 2, "the model export contains both animation frames")
		if not meshes.is_empty():
			expect(meshes[0].mesh.get_mesh().get_aabb().is_equal_approx(AABB(Vector3(3.5, 1.5, 0.5), Vector3.ONE)), "the file preserves the voxel position and size")
		expect(state.get_animations().size() == State.document.tags.size(), "the export retains the named animation clips")
	)
	step("When the user centers the exported content", func():
		exporter._model.get_node("AnimationRow/Center").button_pressed = true
	)
	await get_tree().process_frame
	error = await exporter.export_gltf(MODEL_PATH)
	step("Then all exported frames share the same centered origin", func():
		expect(error == OK, "the centered model exports successfully")
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		document.append_from_file(MODEL_PATH, state)
		var meshes := state.get_meshes()
		var bounds: AABB = meshes[0].mesh.get_mesh().get_aabb().merge(meshes[1].mesh.get_mesh().get_aabb())
		expect(bounds.get_center().is_zero_approx(), "the complete animation is centered at the origin")
		expect(exporter._model_renderer.position == Vector3(-4.5, -2, -1), "the preview uses the same shared centering offset")
	)
	step("When the user plays the model preview", func():
		exporter._model_step = 0
		exporter._model.get_node("AnimationRow/Play").button_pressed = true
	)
	while exporter._model_step == 0:
		await get_tree().process_frame
	for _frame in 20:
		await get_tree().process_frame
		var visible_surface := false
		for chunk: MeshInstance3D in exporter._model_renderer._chunk_instances.values():
			visible_surface = visible_surface or (chunk.is_visible_in_tree() and chunk.mesh != null)
		complete_frames = complete_frames and visible_surface
	step("Then preview playback advances without changing the editor frame", func():
		expect(State.current_frame == 0, "preview playback leaves the editor frame in place")
		expect(complete_frames, "playback keeps a complete model visible while frames change")
		expect(exporter._model_playback.get_script() == State.playback.get_script(), "preview and editor use the same playback controller")
		exporter._model.get_node("AnimationRow/Play").button_pressed = false
	)
	step("When the user selects the Second tag", func():
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(2)
		selector.item_selected.emit(2)
	)
	await get_tree().process_frame
	error = await exporter.export_gltf(MODEL_PATH)
	step("Then the selected tag drives preview and glTF export", func():
		expect(error == OK and exporter._model_frames.size() == 1, "the selected tag limits the preview to its frame")
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		document.append_from_file(MODEL_PATH, state)
		expect(state.get_meshes().size() == 1 and state.get_animations().size() == 1, "the selected tag exports one frame and one clip")
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(0)
		selector.item_selected.emit(0)
	)
	await get_tree().process_frame
	step("When the user plays a finite reverse tag in the preview", func():
		State.document.add_tag("Reverse preview", 0, 1, AnimationTag.LoopMode.REVERSE, 1)
		State.tag_changed.emit()
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(3)
		selector.item_selected.emit(3)
	)
	await get_tree().process_frame
	step("Then reverse playback uses the editor tag boundaries and repeat rules", func():
		exporter._model.get_node("AnimationRow/Play").button_pressed = true
		expect(exporter._model_playback.current_frame == 1, "reverse playback starts at the tag end")
		exporter._model_playback.advance()
		expect(exporter._model_playback.current_frame == 0, "reverse playback moves to the tag start")
		exporter._model_playback.advance()
		expect(not exporter._model.get_node("AnimationRow/Play").button_pressed, "finite preview playback clears the Play toggle")
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(0)
		selector.item_selected.emit(0)
	)
	await get_tree().process_frame
	step("When a frame build is pending in the preview", func():
		exporter._model.get_node("AnimationRow/Play").button_pressed = false
		exporter._model_playback.current_frame = 0
		exporter._model.get_node("AnimationRow/Play").button_pressed = true
		exporter._model_pending_frame = 0
		exporter._model_back_renderer._pending_surface_keys[Vector3i.ZERO] = PackedInt64Array([1])
		expect(not exporter._model_back_renderer.is_settled(), "the test holds an unfinished frame build")
		var frames_seen := [0]
		exporter._model_playback.frame_changed.connect(func() -> void: frames_seen[0] += 1, CONNECT_ONE_SHOT)
		exporter._process(1.0)
		expect(frames_seen[0] > 0, "the preview clock runs while a frame build is pending")
		exporter._model_back_renderer._pending_surface_keys.clear()
		exporter._model.get_node("AnimationRow/Play").button_pressed = false
	)
	step("When the editor frame changes while the preview is paused", func():
		exporter._model_playback.is_playing = false
		exporter._model_playback.current_frame = 0
		State.current_frame = 1
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the editor frame leaves the preview position alone", func():
		expect(exporter._model_playback.current_frame == 0, "an editor frame change does not move the preview")
		State.current_frame = 0
	)
	step("When the editor and the preview play the same tags", func():
		State.document.frames[0].delay_ms = 50
		State.document.frames[1].delay_ms = 250
		State.document.add_tag("Parity forward", 0, 1, AnimationTag.LoopMode.FORWARD, 0)
		State.document.add_tag("Parity ping", 0, 1, AnimationTag.LoopMode.PING_PONG, 2)
		State.tag_changed.emit()
	)
	await get_tree().process_frame
	var parity_failure := ""
	for tag_index in [1, 2, 3, 4]:
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(tag_index + 1)
		selector.item_selected.emit(tag_index + 1)
		await get_tree().process_frame
		State.stop()
		exporter._model_playback.is_playing = false
		State.active_tag = tag_index
		var editor_steps := _clock_steps(State.playback, 0)
		var preview_steps := _clock_steps(exporter._model_playback, State.document.tags[tag_index].from)
		if editor_steps != preview_steps:
			parity_failure = "tag %d: %s vs %s" % [tag_index, editor_steps, preview_steps]
	step("Then both clocks play the same frames", func():
		expect(parity_failure.is_empty(), "editor and preview clocks play identical frames%s" % ("" if parity_failure.is_empty() else " (%s)" % parity_failure))
		State.stop()
		State.active_tag = 0
		State.current_frame = 0
	)
	await get_tree().process_frame
	if DisplayServer.get_name() != "headless":
		await _preview_behavior()
	step("When the user returns to the editor", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = false
	)
	await get_tree().process_frame
	step("Then the editor and export settings are preserved", func():
		expect(main.get_node("%Editor").can_process(), "the editor resumes input processing")
		expect(State.document == original_document and State.current_frame == 0, "preview preserves the editor document and frame")
		expect(State.selection.capture() == original_selection, "preview preserves the editor selection")
		expect(camera_rig().transform == original_camera, "preview controls preserve the editor camera")
		expect(exporter._model.get_node("AnimationRow/Center").button_pressed, "export settings survive workspace switching")
		expect(not exporter._menu_item.get_node("ExportBtn").button_pressed, "the export toggle clears when the editor is active")
	)
	step("When the user loads a model while Export is active", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(2)
		selector.item_selected.emit(2)
		var loaded := VoxelDocument.new()
		loaded.frames[0].set_cells({Vector3i.ZERO: VoxelFrame.material(Color.GREEN), Vector3i(17, 0, 0): VoxelFrame.material(Color.BLUE)})
		State.document = loaded
	)
	await get_tree().process_frame
	await get_tree().process_frame
	var editor_renderer: VoxelRenderer = editor_viewport().get_node("ViewportScene/VoxelRenderer")
	while not editor_renderer.is_settled() or not exporter._model_renderer.is_settled():
		await get_tree().process_frame
	while exporter._model_pending_frame >= 0:
		await get_tree().process_frame
	step("Then building surfaces finishes without switching back to the editor", func():
		expect(tabs.get_current_tab_control() == exporter._workspace, "Export stays active while the new model loads")
		expect(State.get_activity() == null, "surface building releases its progress activity")
		expect(exporter._model_renderer.source_frame.count() == 2, "the preview contains the newly loaded model")
		expect(exporter._model.get_node("AnimationRow/Tags").selected == 0, "loading a document clears the previous document's tag choice")
	)
	for path in [MODEL_PATH, SHEET_PATH]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _preview_behavior() -> void:
	step("When the user changes the sheet layout several times", func():
		exporter._sheet_settings.get_node("ViewRow/Turntable").button_pressed = false
		exporter._sheet_settings.get_node("SizeRow/Pixels").value = 4
		exporter._sheet_settings.get_node("SizeRow/Pixels").value = 8
		exporter._sheet_settings.get_node("SizeRow/Pixels").value = 4
		exporter._sheet_settings.get_node("ViewRow/View").select(2)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(2)
	)
	await _wait_preview()
	step("Then the live preview uses the latest settings", func():
		expect(exporter._preview_image != null and exporter._preview_image.get_size() == Vector2i(21, 6), "the live preview holds the two front tiles and their gap")
	)
	step("When the user changes only the model tag", func():
		saved_revision = exporter._preview_revision
		saved_preview = exporter._preview_image
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(2)
		selector.item_selected.emit(2)
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the independent sheet preview stays in place", func():
		expect(exporter._preview_revision == saved_revision and exporter._preview_image == saved_preview, "changing a model tag retains the preset sheet preview")
		var selector: OptionButton = exporter._model.get_node("AnimationRow/Tags")
		selector.select(0)
		selector.item_selected.emit(0)
	)
	await get_tree().process_frame
	step("When the user resets a manually changed sprite size", func():
		exporter._sheet_settings.get_node("SizeRow/Pixels").value = 16
		exporter._model_camera.is_orthogonal = true
		exporter._sheet_settings.get_node("SizeRow/Reset").pressed.emit()
		expect(exporter._sheet_settings.get_node("SizeRow/Pixels").value == 2, "Reset restores two pixels per voxel")
		exporter._sheet_settings.get_node("SizeRow/Pixels").value = 8
	)
	await _wait_preview()
	step("When the user changes the camera projection for a fixed view", func():
		saved_revision = exporter._preview_revision
		exporter._model_camera.is_orthogonal = not exporter._model_camera.is_orthogonal
	)
	step("Then the sheet preview schedules a render and keeps the manual size", func():
		expect(exporter._preview_revision > saved_revision, "the projection change schedules a new preview")
		expect(exporter._sheet_settings.get_node("SizeRow/Pixels").value == 8, "the projection change keeps the pixels per voxel")
		exporter._model_camera.is_orthogonal = not exporter._model_camera.is_orthogonal
	)
	step("When the user changes the export field of view", func():
		saved_revision = exporter._preview_revision
		exporter._model_camera.set_field_of_view(60.0)
	)
	step("Then the sheet preview schedules a render for the new lens", func():
		expect(exporter._preview_revision > saved_revision, "the field of view change schedules a new preview")
		exporter._model_camera.set_field_of_view(45.0)
		exporter._model_camera.is_orthogonal = true
	)
	await _wait_preview()
	step("When the user sets the sheet zoom to one-to-one and pans", func():
		exporter._controls.get_node("ControlBar/ZoomOne").pressed.emit()
		expect(exporter._controls.get_node("ControlBar/ZoomSlider").value == 100, "one-to-one zoom displays one hundred percent")
		expect(exporter._controls.get_node("ControlBar/PanToggle").button_pressed, "the sheet starts with left-drag panning enabled")
		var motion := InputEventMouseMotion.new()
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		motion.relative = Vector2(12, 8)
		exporter._controls.get_node("Preview")._gui_input(motion)
		expect(exporter._controls.get_node("Preview")._pan == Vector2(12, 8), "the sheet pan button enables left-drag panning")
		exporter._controls.get_node("ControlBar/ZoomSlider").value = 200
		expect(exporter._controls.get_node("Preview")._zoom == 200, "the zoom slider changes the sheet magnification")
		exporter._controls.get_node("ControlBar/CenterBtn").pressed.emit()
		expect(exporter._controls.get_node("Preview")._pan == Vector2.ZERO, "the center button restores the sheet position")
		exporter._controls.get_node("ControlBar/ZoomSlider").value = 200
		expect(exporter._controls.get_node("Preview")._zoom == 200, "the zoom slider changes the sheet magnification")
		exporter._controls.get_node("Preview")._gui_input(motion)
		var view: OptionButton = exporter._sheet_settings.get_node("ViewRow/View")
		view.select(2)
		view.item_selected.emit(2)
		expect(exporter._controls.get_node("Preview")._zoom == 200, "a property change keeps the sheet zoom")
		expect(exporter._controls.get_node("Preview")._pan == Vector2(12, 8), "a property change keeps the sheet pan")
	)
	var sheet_settings: Dictionary = exporter.current_export_settings().sprite
	error = await exporter.export_sprite_sheet_settings(SHEET_PATH, sheet_settings)
	exporter._preview_image = null
	await _wait_preview()
	for _frame in 120:
		if exporter._preview_image != null:
			break
		await get_tree().process_frame
	step("Then the saved PNG matches the sheet preview", func():
		var image := Image.new()
		image.load(SHEET_PATH)
		expect(exporter._preview_image != null, "the export leaves a preview image")
		if exporter._preview_image == null:
			return
		expect(error == OK and image.get_data() == exporter._preview_image.get_data(), "preview and export contain the same PNG pixels")
		expect(not FileAccess.file_exists(SHEET_PATH.get_basename() + ".json"), "PNG-only export creates no JSON sidecar")
	)
	var default_range_error: Error = await exporter.export_sprite_sheet(SHEET_PATH, 0, -1, 2, false)
	var bad_view_error: Error = await exporter.export_sprite_sheet(SHEET_PATH, 0, 1, 99, false)
	step("Then the export arguments keep their defaults and limits", func():
		expect(default_range_error == OK, "a negative last frame exports to the last frame")
		expect(bad_view_error == ERR_INVALID_PARAMETER, "an unknown view index is refused")
	)
	step("When the user selects the 3D preview view and moves its camera", func():
		var yaw: float = exporter._model_camera._yaw
		var motion := InputEventMouseMotion.new()
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		motion.relative = Vector2(20, 10)
		exporter._model_viewport.push_input(motion)
		expect(exporter._model_camera._yaw != yaw, "left-drag orbits the model preview by default")
		main.get_node("%Viewport").get_node("ControlBar/PanToggle").button_pressed = true
		exporter._model.get_node("Viewport/ControlBar/RotateToggle").button_pressed = true
		exporter._sheet_settings.get_node("ViewRow/View").select(0)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(0)
		exporter._model_camera.set_view("top")
		exporter._model_camera.zoom(0.5)
	)
	await _wait_preview()
	step("Then the sheet preview follows the shared camera controls", func():
		expect(exporter._preview_image != null, "the shared preview view renders a sheet")
		expect(exporter._sheet_settings.get_node("SizeRow/Pixels").value == 8, "camera changes retain the pixels per voxel")
		expect(camera_rig().transform == original_camera, "the preview camera controls leave the editor camera in place")
		expect(main.get_node("%Viewport").get_node("ControlBar/PanToggle").button_pressed, "preview camera modes preserve the editor camera mode")
	)
	step("When the user changes turntable settings during a preview render", func():
		exporter._sheet_settings.get_node("ViewRow/Views").value = 4
		exporter._sheet_settings.get_node("ViewRow/Turntable").button_pressed = true
	)
	while not exporter._preview_running:
		await get_tree().process_frame
	step("When the user changes the turntable to eight views", func():
		exporter._sheet_settings.get_node("ViewRow/Views").value = 8
	)
	await _wait_preview()
	for _frame in 120:
		if exporter._preview_image != null:
			break
		await get_tree().process_frame
	step("Then the live turntable uses only the latest view count", func():
		expect(exporter._preview_image != null and exporter._preview_image.get_size() == Vector2i(83, 83), "the preview arranges every view with one-pixel gaps")
		expect(exporter._preview_viewport == null, "the completed preview holds no temporary viewport")
	)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(_dir() + "/Workspace.png")


func _clock_steps(playback: AnimationPlayback, offset: int, ticks := 40) -> Array[int]:
	var steps: Array[int] = []
	playback.is_playing = false
	playback.is_playing = true
	for _tick in ticks:
		playback.update(0.1)
		steps.append(playback.current_frame + offset)
	playback.is_playing = false
	return steps


func _wait_preview() -> void:
	while exporter._preview_running or exporter._preview_due_ms >= 0:
		await get_tree().process_frame


func _shading_swap() -> void:
	step("Given an open export tab with two frames", func():
		exporter = plugin("ExportPlugin")
		State.document = VoxelDocument.new()
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
		State.document_changed.emit()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("When the export panel turns shading off and the model rebuilds", func():
		exporter._model_scene.get_node("%Shaded").button_pressed = false
		State.frames_changed.emit()
	)
	await _wait_model_swap()
	step("Then both preview renderers follow the shading option", func():
		expect(exporter._model_renderer.unshaded, "the visible preview renderer draws unshaded")
		expect(exporter._model_back_renderer.unshaded, "the hidden preview renderer draws unshaded")
	)
	step("When the export panel turns shading on and the model rebuilds", func():
		exporter._model_scene.get_node("%Shaded").button_pressed = true
		State.frames_changed.emit()
	)
	await _wait_model_swap()
	step("Then both preview renderers draw shaded again", func():
		expect(not exporter._model_renderer.unshaded and not exporter._model_back_renderer.unshaded, "both preview renderers draw shaded")
		exporter._menu_item.get_node("ExportBtn").button_pressed = false
	)
	await get_tree().process_frame


func _preview_rebuild() -> void:
	step("Given a playing export preview with two frames", func():
		exporter = plugin("ExportPlugin")
		State.document = VoxelDocument.new()
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.add_frame()
		State.document.set_cell(1, Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
		State.document_changed.emit()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("When the preview plays and its frames rebuild", func():
		exporter._model.get_node("AnimationRow/Play").button_pressed = true
		exporter._model_playback.current_frame = 1
		expect(exporter._model_playback.is_playing, "the preview plays")
		exporter._model_dirty = true
		exporter._refresh_model()
	)
	step("Then the preview keeps its frame and play state", func():
		expect(exporter._model_playback.is_playing, "the rebuilt preview still plays")
		expect(exporter._model_playback.current_frame == 1, "the rebuilt preview keeps its frame")
		expect(exporter._model.get_node("AnimationRow/Play").button_pressed, "the Play button stays pressed")
		exporter._model.get_node("AnimationRow/Play").button_pressed = false
		exporter._menu_item.get_node("ExportBtn").button_pressed = false
	)
	await get_tree().process_frame


func _wait_model_swap() -> void:
	while exporter._model_dirty or exporter._model_pending_frame >= 0:
		await get_tree().process_frame
	await get_tree().process_frame


func _transparent_fit() -> void:
	step("Given an empty frame and a front view", func():
		exporter = plugin("ExportPlugin")
		State.document = VoxelDocument.new()
		State.frames_changed.emit()
	)
	var path := "user://voxel_workspace_empty.png"
	var error: Error = await exporter.export_sprite_sheet(path, 0, 0, 2, false)
	step("Then an empty sprite keeps transparent black pixels", func():
		expect(error == OK, "the empty sheet exports")
		var image := Image.new()
		expect(image.load(path) == OK, "the empty sheet loads")
		var clean := true
		for y in image.get_height():
			for x in image.get_width():
				var pixel := image.get_pixel(x, y)
				clean = clean and pixel.a == 0.0 and pixel.r == 0.0 and pixel.g == 0.0 and pixel.b == 0.0
		expect(clean, "every empty pixel is transparent black")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	)


func _preview_scale() -> void:
	step("Given a large sparse model and an eight-pixel scale", func():
		exporter = plugin("ExportPlugin")
		State.document = VoxelDocument.new()
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document.set_cell(0, Vector3i(60, 100, 60), VoxelFrame.material(Color.BLUE))
		State.frames_changed.emit()
		State.document_changed.emit()
		exporter._sheet_settings.get_node("ViewRow/View").select(1)
		exporter._sheet_settings.get_node("ViewRow/View").item_selected.emit(1)
		exporter._sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(8)
		exporter._sheet_settings.get_node("ViewRow/Turntable").set_pressed_no_signal(false)
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
	)
	await _wait_preview()
	for _frame in 240:
		if exporter._preview_image != null:
			break
		await get_tree().process_frame
	step("Then the preview tile follows the export tile", func():
		var preview_tile: Vector2i = exporter._preview_layout.get("tile_size", Vector2i.ZERO)
		var export_plan: Dictionary = exporter._sprite_plan("isometric", 1, exporter._sprite_frames(), exporter._sprite_settings())
		var export_tile: Vector2i = export_plan.tile
		expect(maxi(export_tile.x, export_tile.y) > 384, "the export keeps the authored pixels per voxel")
		expect(preview_tile == export_tile, "the preview keeps the export tile")
	)
	var ceiling_path := "user://voxel_workspace_ceiling_%s.png" % Time.get_ticks_usec()
	var ceiling_error: Error = await exporter.export_sprite_sheet_settings(ceiling_path, {"pixels_per_voxel": 16, "view": "isometric", "views": 1})
	step("Then a tile above the ceiling is refused without a file", func():
		expect(ceiling_error == ERR_INVALID_PARAMETER, "a tile above 2048 pixels returns an invalid parameter")
		expect(not FileAccess.file_exists(ceiling_path), "the refused export writes no file")
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(ceiling_path))
	exporter._sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(16)
	exporter._sync()
	step("Then the tab refuses the tile that the ceiling refuses", func():
		expect(exporter._export_button.disabled, "the Export button disables above the 2048 pixel limit")
		expect(str(exporter._export_status().get("left", "")).contains("2048"), "the status line names the 2048 pixel limit")
	)
	exporter._sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(8)
	exporter._sync()
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _dither_button() -> void:
	exporter = plugin("ExportPlugin")
	step("Given a new document in the Export tab", func():
		State.document = VoxelDocument.new()
		exporter._restore_export_settings()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
	)
	var button: Node = exporter._sheet_settings.get_node("SizeRow/Dither")
	var toggle: Button = exporter._sheet_settings.get_node("SizeRow/DitherToggle")
	step("Then the dither toggle is on and stepped shading is the default", func():
		expect(toggle.button_pressed, "the dither toggle starts on")
		expect(button.editable, "the strength starts editable")
	)
	step("When the dither value changes", func():
		button.value = 0.35
	)
	step("Then the export settings read the strength", func():
		var sprite: Dictionary = exporter.current_export_settings().sprite
		expect(is_equal_approx(float(sprite.dither_strength), 0.35), "the export settings hold the strength")
		expect(bool(sprite.pixel_art), "the sheet keeps stepped shading")
		expect(is_equal_approx(float(State.document.export_settings.dither_strength), 0.35), "the document holds the strength")
	)
	step("When the user turns the dither toggle off", func():
		toggle.set_pressed_no_signal(false)
		toggle.toggled.emit(false)
	)
	step("Then smooth shading disables the strength without losing the value", func():
		var sprite: Dictionary = exporter.current_export_settings().sprite
		expect(not bool(sprite.pixel_art), "the export settings are smooth")
		expect(not button.editable, "the strength is disabled")
		expect(is_equal_approx(float(button.value), 0.35), "the strength stays")
	)
	step("When the saved settings restore", func():
		exporter._restore_export_settings()
	)
	step("Then the toggle and strength follow the saved choices", func():
		expect(not toggle.button_pressed, "the toggle returns to off")
		expect(not button.editable, "the strength stays disabled")
		expect(is_equal_approx(float(button.value), 0.35), "the strength returns")
	)
	step("When the user turns the dither toggle on", func():
		toggle.set_pressed_no_signal(true)
		toggle.toggled.emit(true)
	)
	step("Then stepped shading returns", func():
		expect(toggle.button_pressed, "the toggle is on")
		expect(button.editable, "the strength is editable")
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _environment_controls_present() -> void:
	exporter = plugin("ExportPlugin")
	step("Given a new document in the Export tab", func():
		exporter._restore_export_settings()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
	)
	step("Then the export tab holds the environment controls", func():
		var viewport: Node = exporter._model.get_node("Viewport")
		expect(viewport.get_node_or_null("EnvironmentLayer") != null, "the environment row is present")
		expect(viewport.get_node_or_null("ControlBar/EnvironmentMenu") != null, "the environment menu is present")
		viewport.get_node("ControlBar/EnvironmentMenu").button_pressed = true
		expect(viewport.get_node("%EnvironmentBar").visible, "the environment row opens")
		for name in ["LightToggle", "LightColor", "AmbientColor", "Shadows", "Shaded", "LockView", "Reset"]:
			expect(viewport.find_child(name, true, false) != null, "the %s control is present" % name)
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _preview_export_light() -> void:
	exporter = plugin("ExportPlugin")
	step("Given a document in the Export tab", func():
		State.document = VoxelDocument.new()
		State.document.set_cell(0, Vector3i.ZERO, VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		State.document_changed.emit()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
		_editor_color = viewport_scene().get_node("Light").light_color
	)
	step("When the export panel sets a red light", func():
		exporter._model_scene.get_node("%LightColor").color_changed.emit(Color(1.0, 0.0, 0.0))
	)
	await get_tree().process_frame
	step("Then the preview light holds the red export color", func():
		var settings: Dictionary = exporter._model_scene.get_lighting_settings()
		var color: Color = settings.get("color", Color.BLACK)
		expect(color.r > 0.9 and color.g < 0.1 and color.b < 0.1, "the preview light uses the red export color")
		var saved: Color = State.document.export_settings.lighting.color
		expect(Color(saved.r, saved.g, saved.b).is_equal_approx(Color(1.0, 0.0, 0.0)), "the export settings store the red light")
		expect(viewport_scene().get_node("Light").light_color.is_equal_approx(_editor_color), "the editor light stays unchanged")
		exporter._menu_item.get_node("ExportBtn").button_pressed = false
	)


func _views_floor() -> void:
	step("Given the export tab with the turntable on", func():
		exporter = plugin("ExportPlugin")
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sheet_settings.get_node("ViewRow/Turntable").set_pressed_no_signal(true)
		exporter._sync()
	)
	step("When the user sets one view", func():
		exporter._sheet_settings.get_node("ViewRow/Views").set_value_no_signal(1)
		exporter._sync()
	)
	step("Then the view count stops at two and stays editable", func():
		var views: SpinBox = exporter._sheet_settings.get_node("ViewRow/Views")
		expect(int(views.value) == 2, "one view becomes two")
		expect(views.editable, "the view count stays editable while the turntable is on")
		expect(exporter._view_count() == 2, "the sheet renders two views")
	)
	step("When the user turns the turntable off", func():
		exporter._sheet_settings.get_node("ViewRow/Turntable").set_pressed_no_signal(false)
		exporter._sync()
	)
	step("Then a plain sheet uses one view", func():
		var views: SpinBox = exporter._sheet_settings.get_node("ViewRow/Views")
		expect(not views.editable, "the view count disables without the turntable")
		expect(exporter._view_count() == 1, "a plain sheet uses one view")
	)


func _tile_report() -> void:
	var path := "user://tile_report_%s.png" % Time.get_ticks_usec()
	step("Given a long bar in an eight-view isometric sheet", func():
		exporter = plugin("ExportPlugin")
		State.document = VoxelDocument.new()
		for x in 20:
			State.document.set_cell(0, Vector3i(x, 0, 0), VoxelFrame.material(Color.WHITE))
		State.frames_changed.emit()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sheet_settings.get_node("ViewRow/View").select(1)
		exporter._sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(2)
		exporter._sheet_settings.get_node("ViewRow/Views").set_value_no_signal(8)
		exporter._sheet_settings.get_node("ViewRow/Turntable").set_pressed_no_signal(true)
		exporter._result_message = ""
		exporter._sync()
	)
	await _wait_preview()
	var settings: Dictionary = exporter.current_export_settings().sprite
	error = await exporter.export_sprite_sheet_settings(path, settings)
	step("Then the status line and the guard follow the written tile", func():
		expect(error == OK, "the sheet exports")
		var image := Image.load_from_file(path)
		expect(image != null, "the sheet loads")
		if image == null:
			return
		var tile: Vector2i = exporter._sprite_tile("isometric", 8)
		expect(tile.x > tile.y, "the bar gives a tile wider than it is tall")
		expect(exporter.sheet_layout_tiles(8, tile).size == image.get_size(), "the guard layout matches the written sheet")
		var left := str(exporter._export_status().get("left", ""))
		expect(left.begins_with("%d × %d pixels" % [image.get_width(), image.get_height()]), "the status carries the written width and height")
	)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	exporter._menu_item.get_node("ExportBtn").button_pressed = false

extends VoxelPlugin


const GLTF_EXPORT := preload("./GLTFExport.gd")
const GIF_ENCODER := preload("./GifEncoder.gd")
const EXPORT_PALETTE := preload("./ExportPalette.gd")
const PIXEL_SPRITES := preload("./PixelSprites.gd")
const VIEWS := ["3D preview", "Isometric", "Front", "Back", "Left", "Right", "Top", "Bottom"]
const VIEW_KEYS := ["current", "isometric", "front", "back", "left", "right", "top", "bottom"]
const PREVIEW_DELAY_MS := 400
const SPRITE_GAP := 1
const MIN_VIEWS := 2
const MAX_VIEWS := 64
const DEFAULT_PIXELS_PER_VOXEL := 2
const PREVIEW_MAX_TILE := 384
const MIN_PIXELS_PER_VOXEL := 1
const MAX_PIXELS_PER_VOXEL := 16
const SPRITE_OPTION_DEFAULTS := {
	"pixels_per_voxel": DEFAULT_PIXELS_PER_VOXEL,
	"pixel_art": true,
	"ramp_steps": 4,
	"dither": false,
	"outline": false,
	"outline_color": Color(0.0, 0.0, 0.0, 1.0),
	"palette": false,
	"palette_size": 32,
	"use_view_lighting": true,
}

@onready var _menu_item := preload("./MenuBarItem.tscn").instantiate()
@onready var _workspace := preload("./Workspace.tscn").instantiate()
@onready var _model: VBoxContainer = _workspace.get_node("%Model")
@onready var _controls: VBoxContainer = _workspace.get_node("%Sheet")
@onready var _sheet_settings: GridContainer = _controls.get_node("Settings")
@onready var _export_button: Button = _controls.get_node("ExportRow/Export")
@onready var _gif_button: Button = _controls.get_node("ExportRow/Gif")
@onready var _texture_button: Button = _model.get_node("ExportRow/Texture")
@onready var _light_button: Button = _controls.get_node("ControlBar/LightToggle")
@onready var _maps_button: Button = _controls.get_node("ControlBar/MapsToggle")
@onready var _specular_intensity = _controls.get_node("ControlBar/SpecularIntensity")
@onready var _dialog: FileDialog = _menu_item.get_node("ExportDialog")
@onready var _sheet_dialog: FileDialog = _menu_item.get_node("SpriteSheetDialog")
@onready var _gif_dialog: FileDialog = _menu_item.get_node("GifDialog")

var _gltf: RefCounted
var _exporting := false
var _cancel_requested := false
var _operation_id := 0
var _sprite_options: Dictionary = SPRITE_OPTION_DEFAULTS.duplicate()
var _preview_viewport: SubViewport
var _preview_revision := 0
var _preview_due_ms := -1
var _preview_running := false
var _preview_image: Image
var _preview_layout: Dictionary = {}
var _preview_texture: ImageTexture
var _preview_canvas_texture: CanvasTexture
var _preview_normal_image: Image
var _preview_normal_texture: ImageTexture
var _preview_specular_image: Image
var _preview_specular_texture: ImageTexture
var _preview_maps_texture: ImageTexture
var _preview_operation_id := 0
var _model_dirty := true
var _model_camera_needs_center := true
var _model_viewport: SubViewport
var _model_renderer: VoxelRenderer
var _model_back_renderer: VoxelRenderer
var _model_pending_frame := -1
var _model_playback := AnimationPlayback.new()
var _model_camera: EditorCameraRig
var _model_scene
var _default_lighting := {}
var _default_camera := {}
var _settings_document: VoxelDocument
var _sheet_projection := Camera3D.PROJECTION_PERSPECTIVE
var _sheet_fov := 45.0
var _restoring_export_settings := false
var _pending_export_camera := {}
var _selected_tag: AnimationTag
var _sheet_tag: AnimationTag
var _model_frames: Array[VoxelFrame] = []
var _model_step := 0
var _result_message := ""
var _applying_view_lighting := false


func _ready() -> void:
	name = "ExportPlugin"
	_gltf = GLTF_EXPORT.new(self)
	_model_viewport = _model.get_node("Viewport/PanelContainer/SubViewportContainer/Viewport")
	_model_viewport.own_world_3d = true
	_model_viewport.get_node("ViewportScene").document_lighting = false
	_model_viewport.get_node("ViewportScene").document_view = false
	_model_renderer = _model_viewport.get_node("ViewportScene/VoxelRenderer")
	_model_renderer.report_activity = false
	_model_renderer.source_frame = State.get_current_voxel_frame().copy_frame()
	_model_back_renderer = preload("res://ui/Viewport/VoxelRenderer.tscn").instantiate()
	_model_back_renderer.name = "VoxelRendererBack"
	_model_back_renderer.report_activity = false
	_model_back_renderer.source_frame = VoxelFrame.new()
	_model_back_renderer.visible = false
	_model_viewport.get_node("ViewportScene").add_child(_model_back_renderer)
	_model_playback.frame_changed.connect(_show_model_frame)
	_model_playback.is_playing_toggled.connect(_on_model_playing_changed)
	_model_camera = _model_viewport.get_node("ViewportScene/CameraRig")
	_model_camera.stores_document_pose = false
	_model_camera.bounds_provider = _model_bounds
	var view_group: ButtonGroup = _model.get_node("Viewport/ControlBar/PanToggle").button_group.duplicate()
	for button in ["PanToggle", "RotateToggle"]:
		_model.get_node("Viewport/ControlBar/" + button).button_group = view_group
	_model.get_node("Viewport/EnvironmentLayer/EnvironmentBar/Margin/Bar/LightToggle").button_group = view_group
	for view in VIEWS:
		_sheet_settings.get_node("ViewRow/View").add_item(view)
	_sheet_settings.get_node("ViewRow/View").select(1)
	add_menu_bar_item(_menu_item)
	add_tab(_workspace)
	var panels: BoxContainer = _workspace.get_node("%Panels")
	if OS.has_feature("mobile"):
		panels.vertical = true
	_model_scene = _model_viewport.get_node("ViewportScene")
	_default_lighting = _model_scene.get_lighting_settings()
	_default_camera = _capture_export_camera()
	_model_scene.lighting_changed.connect(_on_model_lighting_changed)
	_menu_item.get_node("ExportBtn").toggled.connect(_on_export_toggled)
	_workspace.visibility_changed.connect(_on_workspace_visibility_changed)
	_model.get_node("ExportRow/Export").pressed.connect(_choose_gltf_file)
	_texture_button.toggled.connect(_save_export_settings.unbind(1))
	_dialog.file_selected.connect(_on_gltf_file_selected)
	_sheet_dialog.file_selected.connect(_on_sheet_file_selected)
	_gif_dialog.file_selected.connect(_on_gif_file_selected)
	_export_button.pressed.connect(_choose_export_file)
	_gif_button.toggled.connect(_on_gif_toggled)
	var sheet_preview: Control = _controls.get_node("Preview")
	var sheet_bar: HBoxContainer = _controls.get_node("ControlBar")
	sheet_bar.get_node("PanToggle").toggled.connect(sheet_preview.set_pan_mode)
	sheet_bar.get_node("PanToggle").button_pressed = true
	sheet_bar.get_node("ZoomSlider").value_changed.connect(sheet_preview.set_zoom_percent)
	sheet_preview.zoom_changed.connect(sheet_bar.get_node("ZoomSlider").set_value_no_signal)
	sheet_bar.get_node("ZoomOne").pressed.connect(sheet_preview.set_zoom_percent.bind(100.0))
	sheet_bar.get_node("CenterBtn").pressed.connect(sheet_preview.fit)
	_light_button.toggled.connect(_on_light_toggled)
	_maps_button.toggled.connect(_on_maps_preview_toggled)
	_specular_intensity.value_changed.connect(_on_specular_intensity_changed)
	_sheet_settings.get_node("FrameRow/Frames").item_selected.connect(_on_sheet_tag_selected)
	_sheet_settings.get_node("ViewRow/View").item_selected.connect(_sheet_settings_changed.unbind(1))
	_sheet_settings.get_node("ViewRow/Center").toggled.connect(_sheet_settings_changed.unbind(1))
	_sheet_settings.get_node("ViewRow/Center").visible = false
	_sheet_settings.get_node("TurntableRow/Views").value_changed.connect(_sheet_settings_changed.unbind(1))
	_sheet_settings.get_node("SizeRow/Pixels").value_changed.connect(_sheet_settings_changed.unbind(1))
	_sheet_settings.get_node("SizeRow/Reset").pressed.connect(_reset_sprite_size)
	_sheet_settings.get_node("StyleRow/Outline").toggled.connect(_on_outline_toggled)
	_model.get_node("LightingRow/UseViewLighting").toggled.connect(_on_use_view_lighting_toggled)
	_sheet_settings.get_node("TurntableRow/Turntable").toggled.connect(_sheet_settings_changed.unbind(1))
	_controls.get_node("ExportRow/Metadata").toggled.connect(_save_export_settings.unbind(1))
	_model.get_node("AnimationRow/Center").toggled.connect(_model_settings_changed.unbind(1))
	_model.get_node("AnimationRow/Tags").item_selected.connect(_on_model_tag_selected)
	_model.get_node("AnimationRow/Play").toggled.connect(_on_play_toggled)
	_model_camera.view_changed.connect(_on_preview_camera_changed)
	State.document_changed.connect(_on_document_changed)
	State.frames_changed.connect(_source_changed)
	State.tag_changed.connect(_source_changed)
	State.cells_changed.connect(_source_changed.unbind(2))
	State.chunks_changed.connect(_source_changed.unbind(2))
	State.model_settings_changed.connect(_source_changed)
	State.activity_changed.connect(_sync)
	_model.get_node("Viewport/ControlBar/GridToggle").button_pressed = false
	_model.get_node("Viewport/ControlBar/RotateToggle").button_pressed = true
	_restore_export_settings()
	_sync()


func _capture_export_camera() -> Dictionary:
	return {"yaw": _model_camera._yaw, "pitch": _model_camera._pitch, "distance": _model_camera._dist, "initial_distance": _model_camera._init_dist, "target": _model_camera._target, "orthographic": _model_camera.is_orthogonal, "fov": _model_camera.fov}


func _save_export_settings() -> void:
	if _restoring_export_settings or State.document != _settings_document:
		return
	State.document.export_settings = {
		"view": _sheet_settings.get_node("ViewRow/View").selected,
		"sprite_center": _sheet_settings.get_node("ViewRow/Center").button_pressed,
		"pixels_per_voxel": int(_sheet_settings.get_node("SizeRow/Pixels").value),
		"pixel_art": bool(_sprite_options.pixel_art),
		"ramp_steps": int(_sprite_options.ramp_steps),
		"dither": bool(_sprite_options.dither),
		"outline": bool(_sprite_options.outline),
		"outline_color": _sprite_options.outline_color,
		"palette": bool(_sprite_options.palette),
		"palette_size": int(_sprite_options.palette_size),
		"use_view_lighting": bool(_sprite_options.use_view_lighting),
		"turntable": _sheet_settings.get_node("TurntableRow/Turntable").button_pressed,
		"views": _sheet_settings.get_node("TurntableRow/Views").value,
		"metadata": _controls.get_node("ExportRow/Metadata").button_pressed,
		"normal": _light_button.button_pressed,
		"specular": _light_button.button_pressed,
		"specular_intensity": float(_specular_intensity.value),
		"center": _model.get_node("AnimationRow/Center").button_pressed,
		"textured": _texture_button.button_pressed,
		"model_tag": State.document.tags.find(_selected_tag),
		"sheet_tag": State.document.tags.find(_sheet_tag),
		"lighting": _sheet_lighting(),
		"camera": _pending_export_camera.duplicate() if not _pending_export_camera.is_empty() else _capture_export_camera(),
	}


func _restore_export_settings() -> void:
	_restoring_export_settings = true
	_model_camera_needs_center = true
	_settings_document = State.document
	var saved := State.document.export_settings
	_selected_tag = State.document.get_tag(int(saved.get("model_tag", -1)))
	_sheet_tag = State.document.get_tag(int(saved.get("sheet_tag", -1)))
	_sync_tags()
	_sheet_settings.get_node("ViewRow/View").select(clampi(int(saved.get("view", 1)), 0, VIEWS.size() - 1))
	_sheet_settings.get_node("ViewRow/Center").set_pressed_no_signal(saved.get("sprite_center", false))
	_sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(clampi(int(saved.get("pixels_per_voxel", DEFAULT_PIXELS_PER_VOXEL)), MIN_PIXELS_PER_VOXEL, MAX_PIXELS_PER_VOXEL))
	_sprite_options = SPRITE_OPTION_DEFAULTS.duplicate()
	_sprite_options.pixels_per_voxel = int(_sheet_settings.get_node("SizeRow/Pixels").value)
	for key in ["pixel_art", "ramp_steps", "dither", "outline", "outline_color", "palette", "palette_size", "use_view_lighting"]:
		if saved.has(key):
			_sprite_options[key] = saved[key]
	_sheet_settings.get_node("StyleRow/Outline").set_pressed_no_signal(bool(_sprite_options.outline))
	_model.get_node("LightingRow/UseViewLighting").set_pressed_no_signal(bool(_sprite_options.use_view_lighting))
	_sheet_settings.get_node("TurntableRow/Turntable").set_pressed_no_signal(saved.get("turntable", true))
	_sheet_settings.get_node("TurntableRow/Views").set_value_no_signal(saved.get("views", 8))
	_controls.get_node("ExportRow/Metadata").set_pressed_no_signal(saved.get("metadata", false))
	_light_button.set_pressed_no_signal(bool(saved.get("normal", false)) or bool(saved.get("specular", false)))
	_maps_button.set_pressed_no_signal(false)
	_specular_intensity.set_value_no_signal(saved.get("specular_intensity", 1.0))
	_model.get_node("AnimationRow/Center").set_pressed_no_signal(saved.get("center", false))
	_texture_button.set_pressed_no_signal(saved.get("textured", false))
	var lighting: Dictionary = saved.get("lighting", _default_lighting)
	_model_scene.set_lighting_settings(lighting)
	_apply_model_lighting()
	_pending_export_camera = saved.get("camera", {}).duplicate()
	_model_camera._yaw = _pending_export_camera.get("yaw", _default_camera.yaw)
	_model_camera._pitch = _pending_export_camera.get("pitch", _default_camera.pitch)
	_model_camera.fov = clampf(float(_pending_export_camera.get("fov", _default_camera.fov)), EditorCameraRig.MIN_FOV, EditorCameraRig.MAX_FOV)
	_model_scene.set_orthographic(_pending_export_camera.get("orthographic", _default_camera.orthographic))
	_gif_button.set_pressed_no_signal(false)
	_controls.get_node("Preview").clear_animation()
	_controls.get_node("Preview").set_light_enabled(false)
	_controls.get_node("Preview").set_normal_map(null)
	_controls.get_node("Preview").set_specular_map(null)
	_preview_texture = null
	_preview_canvas_texture = null
	_preview_normal_image = null
	_preview_normal_texture = null
	_preview_specular_image = null
	_preview_specular_texture = null
	_preview_maps_texture = null
	_restoring_export_settings = false


func apply_document_export_settings() -> void:
	_restore_export_settings()
	_model_dirty = true
	_preview_revision += 1
	_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS


func current_export_settings() -> Dictionary:
	var view_index: int = _sheet_settings.get_node("ViewRow/View").selected
	var view_key: String = VIEW_KEYS[clampi(view_index, 0, VIEW_KEYS.size() - 1)]
	var sheet_range := _selected_frames()
	var model_range := _model_range()
	var sheet_tag_index := State.document.tags.find(_sheet_tag) if _sheet_tag else -1
	var model_tag_index := State.document.tags.find(_selected_tag) if _selected_tag else -1
	var options := _sprite_settings()
	var views := _view_count()
	var tile := _sprite_tile(view_key, views)
	return {
		"sprite": {
			"view": view_key,
			"orthographic": _model_camera.is_orthogonal,
			"center": false,
			"tile_size": tile,
			"pixels_per_voxel": int(options.pixels_per_voxel),
			"pixel_art": bool(options.pixel_art),
			"ramp_steps": int(options.ramp_steps),
			"dither": bool(options.dither),
			"outline": bool(options.outline),
			"outline_color": options.outline_color,
			"palette": bool(options.palette),
			"palette_size": int(options.palette_size),
			"use_view_lighting": bool(options.use_view_lighting),
			"views": views,
			"metadata": _controls.get_node("ExportRow/Metadata").button_pressed,
			"normal": _light_button.button_pressed,
			"specular": _light_button.button_pressed,
			"specular_intensity": float(_specular_intensity.value),
			"tag": sheet_tag_index,
			"tag_name": _sheet_tag.name if _sheet_tag else "",
			"first_frame": sheet_range.x,
			"last_frame": sheet_range.y,
		},
		"model": {
			"center": _model.get_node("AnimationRow/Center").button_pressed,
			"tag": model_tag_index,
			"smooth_normals": State.document.smooth_normals,
			"textured": _texture_button.button_pressed,
			"unlit": false,
			"first_frame": model_range.x,
			"last_frame": model_range.y,
		},
	}


func _enter_tree() -> void:
	if is_instance_valid(_workspace):
		add_menu_bar_item(_menu_item)
		add_tab(_workspace)


func _exit_tree() -> void:
	_cancel_requested = true
	_preview_revision += 1
	if _gltf:
		_gltf.abandon()
	_finish_export()
	if is_instance_valid(_preview_viewport):
		_preview_viewport.free()
	_preview_viewport = null
	State.finish_operation(_preview_operation_id)
	_preview_operation_id = 0
	if is_instance_valid(_workspace) and _workspace.get_parent():
		remove_tab(_workspace)
	if is_instance_valid(_menu_item) and _menu_item.get_parent():
		_menu_item.get_parent().remove_child(_menu_item)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if is_instance_valid(_workspace):
			_workspace.free()
		if is_instance_valid(_menu_item):
			_menu_item.free()


func _on_export_toggled(pressed: bool) -> void:
	if State.edit_busy():
		_menu_item.get_node("ExportBtn").set_pressed_no_signal(_workspace.is_visible_in_tree())
		return
	if pressed:
		show_tab(_workspace)
	else:
		show_editor_tab()


func _on_workspace_visibility_changed() -> void:
	_preview_revision += 1
	_menu_item.get_node("ExportBtn").set_pressed_no_signal(_workspace.is_visible_in_tree())
	if _workspace.is_visible_in_tree():
		_set_status_context(_export_status)
		_model_dirty = true
		_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS
	else:
		_set_status_context(Callable())
		_preview_due_ms = -1
		_model_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _source_changed() -> void:
	_sync_tags()
	_model_dirty = true
	_sheet_settings_changed()


func _on_document_changed() -> void:
	_model_frames.clear()
	_model_playback.is_playing = false
	_model_playback.document = VoxelDocument.new()
	_model_renderer.source_frame = VoxelFrame.new()
	_model_back_renderer.source_frame = VoxelFrame.new()
	_model_pending_frame = -1
	_restore_export_settings()
	_source_changed()


func _reset_sprite_size() -> void:
	_sheet_settings.get_node("SizeRow/Pixels").set_value_no_signal(DEFAULT_PIXELS_PER_VOXEL)
	_sheet_settings_changed()


func _on_outline_toggled(pressed: bool) -> void:
	_sprite_options.outline = pressed
	_sheet_settings_changed()


func _on_use_view_lighting_toggled(pressed: bool) -> void:
	_sprite_options.use_view_lighting = pressed
	if not pressed:
		_model_scene.set_lighting_settings(_normalized_lighting(_view_lighting_source()))
	_apply_model_lighting()
	_sheet_settings_changed()


func _view_lighting_source() -> Dictionary:
	var document := State.document
	if document != null and not document.lighting_settings.is_empty():
		return document.lighting_settings
	var scene: Node = context.viewport_scene if context != null else null
	if scene != null and scene.has_method("get_lighting_settings"):
		return scene.call("get_lighting_settings")
	return document.lighting_settings if document != null else {}


static func _normalized_lighting(source: Dictionary) -> Dictionary:
	var color: Color = source.get("color", Color.WHITE)
	var ambient: Color = source.get("ambient_color", Color.BLACK)
	var energy := float(source.get("energy", color.a))
	var ambient_energy := float(source.get("ambient_energy", ambient.a))
	var basis: Basis = source.get("basis", Basis.IDENTITY)
	var view_basis: Basis = source.get("view_basis", Basis.IDENTITY)
	return {
		"basis": basis,
		"color": Color(color.r, color.g, color.b, 1.0),
		"energy": energy,
		"ambient_color": Color(ambient.r, ambient.g, ambient.b, 1.0),
		"ambient_energy": ambient_energy,
		"shadows": bool(source.get("shadows", false)),
		"shaded": bool(source.get("shaded", true)),
		"view_locked": bool(source.get("view_locked", false)),
		"view_basis": view_basis,
	}


func _sprite_render_lighting(settings: Dictionary, document: VoxelDocument) -> Dictionary:
	if bool(settings.get("use_view_lighting", true)):
		var source_document: VoxelDocument = document if document != null else State.document
		if source_document == State.document:
			return _normalized_lighting(_view_lighting_source())
		return _normalized_lighting(source_document.lighting_settings if source_document != null else {})
	var tab_lighting: Dictionary = settings.get("lighting", {})
	if tab_lighting.is_empty():
		tab_lighting = _sheet_lighting()
	return _normalized_lighting(tab_lighting)


func _apply_model_lighting() -> void:
	if not is_instance_valid(_model_scene):
		return
	if bool(_sprite_options.use_view_lighting):
		_applying_view_lighting = true
		_model_scene.set_lighting_settings(_normalized_lighting(_view_lighting_source()))
		_applying_view_lighting = false
		_sync_model_shading()
	_sync_light_controls()


func _sync_light_controls() -> void:
	if not is_instance_valid(_model_scene):
		return
	var locked := bool(_sprite_options.use_view_lighting) or State.edit_busy()
	for path in ["%LightColor", "%AmbientColor", "%Shadows", "%Shaded", "%LockView", "%Reset"]:
		var control: Control = _model_scene.get_node_or_null(path)
		if control != null:
			control.disabled = locked


func _view_count() -> int:
	if not is_instance_valid(_sheet_settings):
		return 1
	if not _sheet_settings.get_node("TurntableRow/Turntable").button_pressed:
		return 1
	return clampi(int(_sheet_settings.get_node("TurntableRow/Views").value), MIN_VIEWS, MAX_VIEWS)


func _sprite_settings() -> Dictionary:
	var options := _sprite_options.duplicate()
	if is_instance_valid(_sheet_settings):
		options.pixels_per_voxel = int(_sheet_settings.get_node("SizeRow/Pixels").value)
	return options


func _sprite_frames() -> Array[VoxelFrame]:
	var frames: Array[VoxelFrame] = []
	var frame_range := _selected_frames()
	for index in range(frame_range.x, frame_range.y + 1):
		var frame := State.get_voxel_frame(index)
		if frame != null:
			frames.append(frame)
	return frames


func _export_camera() -> Dictionary:
	return {
		"transform": _model_camera.transform,
		"orthographic": _model_camera.is_orthogonal,
		"fov": _model_camera.fov,
	}


func _sync_tags() -> void:
	var selector: OptionButton = _model.get_node("AnimationRow/Tags")
	var index := State.document.tags.find(_selected_tag) if _selected_tag else -1
	_selected_tag = State.document.get_tag(index)
	var sheet_selector: OptionButton = _sheet_settings.get_node("FrameRow/Frames")
	var sheet_index := State.document.tags.find(_sheet_tag) if _sheet_tag else -1
	_sheet_tag = State.document.get_tag(sheet_index)
	for control in [selector, sheet_selector]:
		control.clear()
		control.add_item("All tags")
		for tag in State.document.tags:
			control.add_item(tag.name)
	selector.select(index + 1)
	sheet_selector.select(sheet_index + 1)


func _on_sheet_tag_selected(index: int) -> void:
	_sheet_tag = State.document.get_tag(index - 1)
	_sheet_settings_changed()


func _on_model_tag_selected(index: int) -> void:
	_selected_tag = State.document.get_tag(index - 1)
	_model_settings_changed()


func _model_settings_changed() -> void:
	_model_dirty = true
	_model_camera_needs_center = true
	_result_message = ""
	_save_export_settings()
	_sync()


func _model_range() -> Vector2i:
	return Vector2i(_selected_tag.from, _selected_tag.to) if _selected_tag and State.document.tags.has(_selected_tag) else Vector2i(0, State.get_frame_count() - 1)


func _sheet_settings_changed() -> void:
	if _restoring_export_settings:
		return
	_result_message = ""
	_preview_revision += 1
	_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS
	_preview_image = null
	_preview_texture = null
	_preview_canvas_texture = null
	_preview_normal_image = null
	_preview_normal_texture = null
	_preview_specular_image = null
	_preview_specular_texture = null
	_preview_maps_texture = null
	var preview: Control = _controls.get_node("Preview")
	preview.clear_animation()
	preview.set_light_enabled(false)
	preview.set_normal_map(null)
	preview.set_specular_map(null)
	preview.texture = null
	_save_export_settings()
	_sync()


func _sheet_lighting() -> Dictionary:
	return _model_scene.get_lighting_settings()


func _on_model_lighting_changed() -> void:
	if _applying_view_lighting:
		return
	_sync_model_shading()
	_sheet_settings_changed()


func _sync_model_shading() -> void:
	var unshaded: bool = not bool(_sheet_lighting().get("shaded", true))
	_model_renderer.unshaded = unshaded
	_model_back_renderer.unshaded = unshaded


func _on_preview_camera_changed() -> void:
	if _restoring_export_settings or State.document != _settings_document:
		return
	_save_export_settings()
	_refresh_export_status()
	var projection_changed := _model_camera.projection != _sheet_projection
	_sheet_projection = _model_camera.projection
	var fov_changed := not is_equal_approx(_model_camera.fov, _sheet_fov)
	_sheet_fov = _model_camera.fov
	if projection_changed or fov_changed or _sheet_settings.get_node("ViewRow/View").selected == 0:
		_sheet_settings_changed()


func _selected_frames() -> Vector2i:
	if _sheet_tag and State.document.tags.has(_sheet_tag):
		return Vector2i(_sheet_tag.from, _sheet_tag.to)
	return Vector2i(0, State.get_frame_count() - 1)


func _model_transform() -> Transform3D:
	var center := State.document.bounds().get_center() if _model.get_node("AnimationRow/Center").button_pressed else Vector3.ZERO
	return Transform3D(Basis.IDENTITY, -center)


func _model_bounds() -> AABB:
	return _model_transform() * State.document.bounds()


func _refresh_model() -> void:
	_model_dirty = false
	var frame_range := _model_range()
	_model_frames.clear()
	for index in range(frame_range.x, frame_range.y + 1):
		_model_frames.append(State.get_voxel_frame(index).copy_frame())
	_model_renderer.transform = _model_transform()
	_model_back_renderer.transform = _model_renderer.transform
	var was_playing := _model_playback.is_playing
	var was_frame := _model_playback.current_frame
	var preview_document := VoxelDocument.new()
	preview_document.frames.assign(_model_frames)
	preview_document.tags.clear()
	if _selected_tag:
		var tag: AnimationTag = _selected_tag.duplicate()
		tag.from -= frame_range.x
		tag.to -= frame_range.x
		preview_document.tags.append(tag)
	_model_playback.document = preview_document
	_model_playback.active_tag = 0 if _selected_tag else -1
	_model_playback.current_frame = clampi(
		was_frame if was_playing else State.current_frame - frame_range.x,
		0,
		maxi(0, _model_frames.size() - 1)
	)
	preview_document.edit_playing = was_playing
	_show_model_frame()
	_apply_export_camera()
	_apply_model_lighting()
	_on_preview_camera_changed()
	_model_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS


func _apply_export_camera() -> void:
	_restoring_export_settings = true
	if _model_camera_needs_center or not _pending_export_camera.is_empty():
		_model_camera.center_active()
	if not _pending_export_camera.is_empty():
		_model_camera._dist = maxf(0.01, float(_pending_export_camera.get("distance", _model_camera._dist)))
		_model_camera._init_dist = maxf(0.01, float(_pending_export_camera.get("initial_distance", _model_camera._init_dist)))
		_model_camera._target = _pending_export_camera.get("target", _model_camera._target)
		_model_camera._update()
		_model_camera.zoom_changed.emit(_model_camera.zoom_percent())
		_pending_export_camera = {}
	_model_camera_needs_center = false
	_restoring_export_settings = false


func _ensure_export_camera() -> void:
	if _model_dirty:
		_refresh_model()
	else:
		_apply_export_camera()


func _show_model_frame() -> void:
	if _model_frames.is_empty() or _model_dirty:
		return
	_model_step = _model_playback.current_frame
	_model_pending_frame = _model_step
	_model_back_renderer.source_frame = _model_frames[_model_step]
	_refresh_export_status()


func _present_model_frame() -> void:
	if _model_pending_frame < 0 or not _model_back_renderer.is_settled():
		return
	_sync_model_shading()
	_model_renderer.visible = false
	_model_back_renderer.visible = true
	var previous := _model_renderer
	_model_renderer = _model_back_renderer
	_model_back_renderer = previous
	_model_pending_frame = -1


func _on_play_toggled(pressed: bool) -> void:
	_model_playback.is_playing = pressed


func _on_model_playing_changed(playing: bool) -> void:
	_model.get_node("AnimationRow/Play").set_pressed_no_signal(playing)
	_model.get_node("AnimationRow/Play").icon = preload("res://icons/pause.svg") if playing else preload("res://icons/play.svg")


func _sync() -> void:
	if not is_instance_valid(_sheet_settings):
		return
	var busy := State.edit_busy()
	var frame_range := _selected_frames()
	var count := frame_range.y - frame_range.x + 1
	var views := _view_count()
	var view_key: String = VIEW_KEYS[clampi(_sheet_settings.get_node("ViewRow/View").selected, 0, VIEW_KEYS.size() - 1)]
	var tile := _sprite_tile(view_key, views)
	var pixels := int(_sheet_settings.get_node("SizeRow/Pixels").value)
	_sheet_settings.get_node("SizeRow/Pixels").tooltip_text = "Pixels per voxel: %d. The derived tile is %d × %d pixels." % [pixels, tile, tile]
	var layout := sheet_layout(count * views, tile)
	var gif := _gif_enabled()
	var normal_on := _light_button.button_pressed and not gif
	_menu_item.get_node("ExportBtn").disabled = busy
	_model.get_node("ExportRow/Export").disabled = busy
	_texture_button.disabled = busy
	_export_button.disabled = busy or (not gif and (layout.size.x > Image.MAX_WIDTH or layout.size.y > Image.MAX_HEIGHT))
	if gif:
		_export_button.tooltip_text = "Export the animation as a GIF"
	elif normal_on:
		_export_button.tooltip_text = "Export the sprite sheet, normal map, and specular map as PNG images"
	else:
		_export_button.tooltip_text = "Export the sprite sheet as a PNG image"
	_gif_button.disabled = busy
	_light_button.disabled = busy or gif
	_light_button.tooltip_text = "Turn off GIF mode to enable normal and specular maps." if gif else "Enable normal and specular maps. Move the pointer over the sheet to light it. The export writes both map sheets."
	_maps_button.disabled = busy or gif or not _light_button.button_pressed
	_specular_intensity.editable = not busy and not gif
	if _maps_button.disabled and _maps_button.button_pressed:
		_maps_button.set_pressed_no_signal(false)
		_show_sheet_preview()
	if not _light_button.button_pressed:
		_maps_button.tooltip_text = "Turn on Light to enable maps."
	elif gif:
		_maps_button.tooltip_text = "Turn off GIF mode to view the maps."
	else:
		_maps_button.tooltip_text = "Show both map sheets side by side. Press again to return to the lit sheet."
	_specular_intensity.tooltip_text = "Specular intensity: %.2f. Drag to change." % float(_specular_intensity.value)
	for path in ["FrameRow/Frames", "ViewRow/View", "ViewRow/Center"]:
		_sheet_settings.get_node(path).disabled = busy
	_sheet_settings.get_node("SizeRow/Pixels").editable = not busy
	_sheet_settings.get_node("StyleRow/Outline").disabled = busy
	_controls.get_node("ExportRow/Metadata").disabled = busy
	_sheet_settings.get_node("SizeRow/Reset").disabled = busy
	_sheet_settings.get_node("TurntableRow/Turntable").disabled = busy
	_sheet_settings.get_node("TurntableRow/Views").editable = not busy and _sheet_settings.get_node("TurntableRow/Turntable").button_pressed
	_model.get_node("AnimationRow/Center").disabled = busy
	_model.get_node("AnimationRow/Tags").disabled = busy
	_model.get_node("AnimationRow/Play").disabled = busy or _model_range().x == _model_range().y
	_model.get_node("LightingRow/UseViewLighting").disabled = busy
	_sync_light_controls()
	_refresh_export_status()


func _export_status() -> Dictionary:
	var frame_range := _selected_frames()
	var count := frame_range.y - frame_range.x + 1
	var views := _view_count()
	var view_key: String = VIEW_KEYS[clampi(_sheet_settings.get_node("ViewRow/View").selected, 0, VIEW_KEYS.size() - 1)]
	var tile_size := _sprite_tile(view_key, views)
	var message := _result_message
	if message.is_empty():
		if _gif_enabled():
			message = "%d × %d pixels · %d GIF frames" % [tile_size, tile_size, count * views]
		else:
			var layout := sheet_layout(count * views, tile_size)
			message = "%d × %d pixels · %d frames × %d views" % [layout.size.x, layout.size.y, count, views]
			if _light_button.button_pressed:
				message += " · normal + specular"
	return {
		"left": "%s   #%d/%d   %d%%" % [
			message,
			_model_step + 1,
			maxi(1, _model_frames.size()),
			roundi(_model_camera.zoom_percent()),
		],
		"right": "",
	}


func _refresh_export_status() -> void:
	if _workspace.is_visible_in_tree():
		_set_status_context(_export_status)


func _set_status_context(provider: Callable) -> void:
	var main: Node = context.main if context != null and is_instance_valid(context.main) else null
	if main:
		var status_bar: EditorStatusBar = main.get_node_or_null("%StatusBar")
		if status_bar:
			status_bar.set_context(provider)


func _process(delta: float) -> void:
	if not is_instance_valid(_workspace) or not _workspace.is_visible_in_tree():
		return
	_model_playback.update(delta)
	if State.edit_busy():
		return
	if _model_dirty:
		_refresh_model()
	_present_model_frame()
	if not _preview_running and _preview_due_ms >= 0 and Time.get_ticks_msec() >= _preview_due_ms:
		_update_sheet_preview()


func _choose_gltf_file() -> void:
	_dialog.current_file = State.document.get_file_name().get_basename() + ".glb"
	_dialog.popup_centered()


func _gif_enabled() -> bool:
	return _gif_button.button_pressed


func _choose_export_file() -> void:
	if _gif_enabled():
		_choose_gif_file()
	else:
		_choose_sheet_file()


func _choose_sheet_file() -> void:
	_sheet_dialog.title = "Export Sprite Sheet and Maps" if _light_button.button_pressed else "Export Sprite Sheet"
	_sheet_dialog.current_file = State.document.get_file_name().get_basename() + "_sheet.png"
	_sheet_dialog.popup_centered()


func _choose_gif_file() -> void:
	_gif_dialog.current_file = State.document.get_file_name().get_basename() + ".gif"
	_gif_dialog.popup_centered()


func _on_gif_toggled(_pressed: bool) -> void:
	_show_sheet_preview()
	_apply_preview_animation()
	if _light_button.button_pressed:
		_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS
	_sync()


func _on_light_toggled(pressed: bool) -> void:
	if not pressed:
		_maps_button.set_pressed_no_signal(false)
	_sheet_settings_changed()


func _on_maps_preview_toggled(pressed: bool) -> void:
	if pressed and (not _light_button.button_pressed or _preview_maps_texture == null):
		_maps_button.set_pressed_no_signal(false)
		return
	_show_sheet_preview()
	_apply_preview_animation()
	_sync()


func _on_specular_intensity_changed(value: float) -> void:
	var preview: Control = _controls.get_node("Preview")
	preview.set_specular_intensity(value)
	_save_export_settings()
	_sync()


func _on_gltf_file_selected(path: String) -> void:
	_report_result(await export_gltf(path), path)


func export_gltf(path: String) -> Error:
	return await export_gltf_settings(path, {
		"center": _model.get_node("AnimationRow/Center").button_pressed,
		"tag": State.document.tags.find(_selected_tag) if _selected_tag else -1,
		"textured": _texture_button.button_pressed,
	})


func export_gltf_settings(path: String, settings: Dictionary) -> Error:
	if _exporting or State.edit_busy():
		return ERR_BUSY
	var tag_value: Variant = settings.get("tag", -1)
	var tag_index := int(tag_value) if tag_value is int or tag_value is float else -1
	if tag_index < -1 or tag_index >= State.document.tags.size():
		return ERR_INVALID_PARAMETER
	var overrides := {}
	for key in ["smooth_normals", "unlit", "textured"]:
		if settings.has(key):
			overrides[key] = settings[key]
	var error: Error = OK
	_exporting = true
	error = await _gltf.export_gltf(path, bool(settings.get("center", false)), tag_index, overrides)
	_exporting = false
	_sync()
	_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS
	return error


func _on_sheet_file_selected(path: String) -> void:
	var settings: Dictionary = current_export_settings().sprite
	settings.erase("tile_size")
	_report_result(await export_sprite_sheet_settings(path, settings), path, bool(settings.get("normal", false)), bool(settings.get("specular", false)))


func _on_gif_file_selected(path: String) -> void:
	_report_result(await export_gif(path), path)


func _report_result(error: Error, path: String, normal := false, specular := false) -> void:
	if error == OK:
		_result_message = "Saved %s" % path.get_file()
		if normal:
			_result_message += " + normal"
		if specular:
			_result_message += " + specular"
	else:
		_result_message = "Export cancelled" if error == ERR_BUSY or error == ERR_UNAVAILABLE else "Export failed: %s" % error_string(error)
	_refresh_export_status()


static func sheet_layout(frame_count: int, tile_size: int) -> Dictionary:
	var dimensions := Vector2i.ONE * tile_size
	var actual_columns := maxi(1, ceili(sqrt(float(frame_count))))
	var rows := ceili(frame_count / float(actual_columns))
	var size := Vector2i(actual_columns * dimensions.x + (actual_columns - 1) * SPRITE_GAP, rows * dimensions.y + (rows - 1) * SPRITE_GAP)
	var stride := dimensions + Vector2i.ONE * SPRITE_GAP
	var rects: Array[Rect2i] = []
	for index in frame_count:
		var position := Vector2i(index % actual_columns, floori(index / float(actual_columns))) * stride
		rects.append(Rect2i(position, dimensions))
	return {"size": size, "tile_size": dimensions, "rects": rects}


static func normal_path(path: String) -> String:
	return path.get_basename() + "_normal.png"


static func specular_path(path: String) -> String:
	return path.get_basename() + "_specular.png"


static func sheet_layout_tiles(frame_count: int, tile: Vector2i) -> Dictionary:
	var actual_columns := maxi(1, ceili(sqrt(float(frame_count))))
	var rows := ceili(frame_count / float(actual_columns))
	var size := Vector2i(actual_columns * tile.x + (actual_columns - 1) * SPRITE_GAP, rows * tile.y + (rows - 1) * SPRITE_GAP)
	var stride := tile + Vector2i.ONE * SPRITE_GAP
	var rects: Array[Rect2i] = []
	for index in frame_count:
		var position := Vector2i(index % actual_columns, floori(index / float(actual_columns))) * stride
		rects.append(Rect2i(position, tile))
	return {"size": size, "tile_size": tile, "rects": rects}


func _sprite_tile(view_key: String, views: int) -> int:
	var settings := _sprite_settings()
	var bounds := State.document.bounds()
	var poses: Array[Dictionary] = PIXEL_SPRITES.poses(view_key, views, _export_camera(), bounds.get_center())
	var fixed := int(settings.get("tile_size", -1))
	var k := _sprite_scale(view_key, poses, bounds, settings, fixed)
	var tile := PIXEL_SPRITES.content_tile(poses, bounds, k, fixed)
	return maxi(tile.x, tile.y)


func _sprite_scale(view_key: String, poses: Array[Dictionary], bounds: AABB, settings: Dictionary, fixed: int) -> int:
	if fixed <= 0:
		return PIXEL_SPRITES.view_k(view_key, int(settings.get("pixels_per_voxel", DEFAULT_PIXELS_PER_VOXEL)))
	var units := Vector2.ZERO
	for pose in poses:
		var unit_box: Dictionary = PIXEL_SPRITES.content_box(pose, bounds, 1)
		var span: Vector2 = unit_box.maximum - unit_box.minimum
		units.x = maxf(units.x, span.x)
		units.y = maxf(units.y, span.y)
	var k := PIXEL_SPRITES.legacy_k(fixed, units)
	if view_key == "isometric" and k % 2 != 0:
		k = maxi(2, k - 1)
	return k


func _cap_preview_scale(k: int, poses: Array[Dictionary], bounds: AABB, view_key: String, max_tile: int) -> int:
	if max_tile <= 0:
		return k
	var padding := PIXEL_SPRITES.PIXEL_PADDING * 2
	var minimum := 2 if view_key == "isometric" else 1
	while k > minimum:
		var widest := 0
		for pose in poses:
			var box: Dictionary = PIXEL_SPRITES.content_box(pose, bounds, k)
			widest = maxi(widest, maxi(int(box.size.x), int(box.size.y)))
		if widest + padding <= max_tile:
			return k
		k -= 1
		if view_key == "isometric" and k % 2 != 0 and k > minimum:
			k -= 1
	return maxi(minimum, k)


func _sprite_plan(view_key: String, views: int, frames: Array[VoxelFrame], settings: Dictionary) -> Dictionary:
	var bounds := State.document.bounds()
	var pivot := bounds.get_center()
	var poses: Array[Dictionary] = PIXEL_SPRITES.poses(view_key, views, _export_camera(), pivot)
	var fixed := int(settings.get("tile_size", -1))
	var k := _sprite_scale(view_key, poses, bounds, settings, fixed)
	if fixed <= 0:
		k = _cap_preview_scale(k, poses, bounds, view_key, int(settings.get("max_tile", 0)))
	var contents: Array = []
	var tile := Vector2i(fixed, fixed) if fixed > 0 else Vector2i.ZERO
	for pose in poses:
		var box: Dictionary = PIXEL_SPRITES.content_box(pose, bounds, k)
		if fixed <= 0:
			tile.x = maxi(tile.x, int(box.size.x) + PIXEL_SPRITES.PIXEL_PADDING * 2)
			tile.y = maxi(tile.y, int(box.size.y) + PIXEL_SPRITES.PIXEL_PADDING * 2)
		var per_frame: Array = []
		while per_frame.size() < frames.size():
			per_frame.append(box)
		contents.append(per_frame)
	if tile.x <= 0 or tile.y <= 0:
		tile = Vector2i(PIXEL_SPRITES.PIXEL_PADDING * 2, PIXEL_SPRITES.PIXEL_PADDING * 2)
	var start_distance := bounds.size.length() + 2.0
	var perspective := not poses.is_empty() and str(poses[0].kind) == "perspective"
	var rays: Array = []
	for view_index in poses.size():
		if perspective:
			var per_frame: Array = []
			for frame_index in frames.size():
				var shift: Vector2 = PIXEL_SPRITES.content_shift(contents[view_index][frame_index], tile)
				per_frame.append(PIXEL_SPRITES.build_rays(poses[view_index], tile, k, start_distance, shift))
			rays.append(per_frame)
		else:
			rays.append(PIXEL_SPRITES.build_rays(poses[view_index], tile, k, start_distance))
	return {
		"poses": poses,
		"contents": contents,
		"rays": rays,
		"tile": tile,
		"k": k,
		"bounds": bounds,
		"distance": start_distance,
		"perspective": perspective,
		"layout": sheet_layout_tiles(poses.size() * frames.size(), tile),
	}


func _palette_colors(limit: int) -> PackedColorArray:
	var colors := PackedColorArray()
	for entry in State.document.palette:
		if colors.size() >= limit:
			break
		var color := VoxelFrame.material_color(entry)
		if color.a <= 0.5:
			continue
		colors.append(color)
	return colors


func _render_current(document: VoxelDocument, revision: int) -> bool:
	if not is_inside_tree() or State.document != document:
		return false
	if revision >= 0:
		return revision == _preview_revision and _workspace.is_visible_in_tree() and not State.edit_busy()
	return not _cancel_requested and State.has_operation(_operation_id)


func _blank_tile(tile_size: Vector2i) -> Image:
	var tile := Image.create(tile_size.x, tile_size.y, false, Image.FORMAT_RGBA8)
	tile.fill(Color(0.0, 0.0, 0.0, 0.0))
	return tile


func _render_sheet(frames: Array[VoxelFrame], plan: Dictionary, settings: Dictionary, document: VoxelDocument, revision := -1) -> Variant:
	var outputs: Array = settings.get("outputs", ["color"])
	var layout: Dictionary = plan.layout
	var tile: Vector2i = plan.tile
	var timings: Dictionary = settings.get("timings", {})
	var timing := settings.has("timings")
	var lighting := _sprite_render_lighting(settings, document)
	var light_color: Color = lighting.get("color", Color.WHITE)
	var light_rgb := Vector3(light_color.r, light_color.g, light_color.b) * float(lighting.get("energy", 1.0))
	var ambient: Color = lighting.get("ambient_color", Color.BLACK)
	var ambient_rgb := Vector3(ambient.r, ambient.g, ambient.b) * float(lighting.get("ambient_energy", 0.0))
	var view_locked := bool(lighting.get("view_locked", false))
	var view_basis: Basis = lighting.get("view_basis", Basis.IDENTITY)
	var base_basis: Basis = lighting.get("basis", Basis.IDENTITY)
	var sample_settings := {
		"light_color": light_rgb,
		"ambient_color": ambient_rgb,
		"ramp_steps": int(settings.get("ramp_steps", 4)) if bool(settings.get("pixel_art", true)) else 0,
		"dither": bool(settings.get("dither", false)) and bool(settings.get("pixel_art", true)),
		"shade": bool(lighting.get("shaded", true)),
		"smooth_normals": bool(settings.get("smooth_normals", document.smooth_normals if document != null else false)),
	}
	var palette: RefCounted = null
	if bool(settings.get("palette", false)):
		palette = EXPORT_PALETTE.new(_palette_colors(int(settings.get("palette_size", 32))), int(settings.get("palette_size", 32)))
	var sheets := {}
	for output in outputs:
		var sheet := Image.create(layout.size.x, layout.size.y, false, Image.FORMAT_RGBA8)
		sheet.fill(Color(0.0, 0.0, 0.0, 0.0))
		sheets[output] = sheet
	var pack_started := Time.get_ticks_usec()
	var packed_frames: Array = []
	for frame in frames:
		packed_frames.append(PIXEL_SPRITES.pack(frame))
	if timing:
		timings["pack"] = int(timings.get("pack", 0)) + Time.get_ticks_usec() - pack_started
	var tile_count: int = layout.rects.size()
	var capture_count := tile_count * outputs.size()
	var capture_index := 0
	var index := 0
	var complete := true
	for view_index in plan.poses.size():
		var pose: Dictionary = plan.poses[view_index]
		var pose_settings := sample_settings.duplicate()
		var direction: Vector3 = base_basis.z
		if view_locked:
			direction = (Basis(pose.right, pose.up, -pose.forward) * view_basis).z
		pose_settings.light_direction = direction.normalized() if direction.length() > 0.00001 else Vector3.UP
		for frame_index in frames.size():
			if not _render_current(document, revision):
				complete = false
				break
			var content: Dictionary = plan.contents[view_index][frame_index]
			var shift: Vector2 = PIXEL_SPRITES.content_shift(content, tile)
			var built: Dictionary
			if plan.perspective:
				built = PIXEL_SPRITES.build_rays(pose, tile, int(plan.k), float(plan.distance), shift)
			else:
				built = plan.rays[view_index]
			var origin_offset := Vector3.ZERO
			if not plan.perspective:
				origin_offset = built.offset + PIXEL_SPRITES.content_offset(pose, shift, int(plan.k))
			var sampled: Dictionary = PIXEL_SPRITES.sample(packed_frames[frame_index], pose, built.rays, origin_offset, tile, pose_settings, plan.bounds)
			if sampled.is_empty():
				complete = false
				break
			if timing:
				timings["kernel"] = int(timings.get("kernel", 0)) + int(sampled.get("kernel_us", 0))
			var pass_started := Time.get_ticks_usec()
			var rect: Rect2i = layout.rects[index]
			for output in outputs:
				var label := "Rendering sheet preview" if revision >= 0 else ("Rendering sprite %d" % (index + 1) if output == "color" else "Rendering %s %d" % [output, index + 1])
				State.update_operation(_preview_operation_id if revision >= 0 else _operation_id, capture_index, capture_count, label)
				var image: Image
				if output == "normal":
					image = PIXEL_SPRITES.normal_image(sampled.normals, sampled.faces, pose, tile)
				elif output == "specular":
					image = _specular_sheet_image(PIXEL_SPRITES.specular_image(sampled.materials, sampled.table, tile))
				else:
					var rgba: PackedByteArray = sampled.rgba
					if bool(settings.get("outline", true)):
						PIXEL_SPRITES.outline(rgba, sampled.faces, sampled.depths, tile, settings.get("outline_color", Color.BLACK), bool(settings.get("seam", false)))
					if palette != null:
						PIXEL_SPRITES.quantise(rgba, palette)
					image = PIXEL_SPRITES.to_image(rgba, tile)
				var sheet: Image = sheets[output]
				sheet.blit_rect(image, Rect2i(Vector2i.ZERO, tile), rect.position)
				capture_index += 1
			if timing:
				timings["passes"] = int(timings.get("passes", 0)) + Time.get_ticks_usec() - pass_started
			index += 1
			await get_tree().process_frame
			if not _render_current(document, revision):
				complete = false
				break
		if not complete:
			break
	return sheets if complete and index == tile_count else null


func _specular_sheet_image(image: Image) -> Image:
	var specular := Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	specular.fill(Color(0.0, 0.0, 0.0, 0.0))
	for y in image.get_height():
		for x in image.get_width():
			var source := image.get_pixel(x, y)
			if source.a == 0.0:
				continue
			var metallic := source.r8
			var shininess := source.g8
			specular.set_pixel(x, y, Color8(metallic, metallic, metallic, shininess))
	return specular


func _render_gif_frames(frames: Array[VoxelFrame], plan: Dictionary, settings: Dictionary, document: VoxelDocument) -> Array:
	var tile: Vector2i = plan.tile
	var color_settings := settings.duplicate()
	color_settings.outputs = ["color"]
	var sheets: Variant = await _render_sheet(frames, plan, color_settings, document, -1)
	var error := OK
	var encoder = null
	if not sheets is Dictionary:
		return [ERR_BUSY, null]
	var color: Image = sheets.get("color")
	if color == null:
		return [ERR_INVALID_DATA, null]
	var layout: Dictionary = plan.layout
	var tiles: Array[Image] = []
	var rects: Array = layout.get("rects", [])
	for rect: Rect2i in rects:
		tiles.append(color.get_region(rect))
	var colors: PackedColorArray = EXPORT_PALETTE.adaptive_colors(tiles)
	encoder = GIF_ENCODER.new(tile.x, tile.y, 0, colors)
	var count: int = frames.size() * plan.poses.size()
	for index in tiles.size():
		State.update_operation(_operation_id, index, count, "Encoded GIF frame %d" % (index + 1))
		var delay: int = int(frames[index % frames.size()].delay_ms)
		var add_error: Error = encoder.add_frame(tiles[index], delay)
		if add_error != OK:
			error = add_error
			break
	if error == OK and not _render_current(document, -1):
		error = ERR_BUSY
	return [error, encoder if error == OK else null]


func _update_sheet_preview() -> void:
	_preview_due_ms = -1
	var frame_range := _selected_frames()
	var count := frame_range.y - frame_range.x + 1
	var views := _view_count()
	var view_key: String = VIEW_KEYS[clampi(_sheet_settings.get_node("ViewRow/View").selected, 0, VIEW_KEYS.size() - 1)]
	_preview_running = true
	var revision := _preview_revision
	var frames: Array[VoxelFrame] = []
	for index in range(frame_range.x, frame_range.y + 1):
		frames.append(State.get_voxel_frame(index).copy_frame())
	var options := _sprite_settings()
	options.max_tile = PREVIEW_MAX_TILE
	var plan := _sprite_plan(view_key, views, frames, options)
	var layout: Dictionary = plan.layout
	if layout.size.x > Image.MAX_WIDTH or layout.size.y > Image.MAX_HEIGHT:
		_preview_running = false
		State.finish_operation(_preview_operation_id)
		_preview_operation_id = 0
		return
	var settings := options.duplicate()
	settings.layout = layout
	settings.lighting = _sheet_lighting()
	var normal_on: bool = _light_button.button_pressed and not _gif_enabled()
	var outputs: Array = ["color"]
	if normal_on:
		outputs.append("normal")
		outputs.append("specular")
	settings.outputs = outputs
	_preview_operation_id = State.begin_operation("Rendering preview", frames.size() * views * outputs.size(), false, self)
	var images: Variant = await _render_sheet(frames, plan, settings, State.document, revision)
	_preview_running = false
	State.finish_operation(_preview_operation_id)
	_preview_operation_id = 0
	if images and revision == _preview_revision:
		_preview_image = images.get("color")
		_preview_texture = ImageTexture.create_from_image(_preview_image)
		_preview_normal_image = images.get("normal")
		_preview_normal_texture = ImageTexture.create_from_image(_preview_normal_image) if _preview_normal_image else null
		_preview_specular_image = images.get("specular")
		_preview_specular_texture = ImageTexture.create_from_image(_preview_specular_image) if _preview_specular_image else null
		_preview_maps_texture = null
		if _preview_normal_image and _preview_specular_image and _preview_image:
			var normal_display := _preview_normal_image
			var specular_display := _specular_display_image(_preview_specular_image, _preview_image)
			var maps := Image.create(normal_display.get_width() + SPRITE_GAP + specular_display.get_width(), maxi(normal_display.get_height(), specular_display.get_height()), false, Image.FORMAT_RGBA8)
			maps.fill(Color.TRANSPARENT)
			maps.blit_rect(normal_display, Rect2i(Vector2i.ZERO, normal_display.get_size()), Vector2i.ZERO)
			maps.blit_rect(specular_display, Rect2i(Vector2i.ZERO, specular_display.get_size()), Vector2i(normal_display.get_width() + SPRITE_GAP, 0))
			_preview_maps_texture = ImageTexture.create_from_image(maps)
		_preview_canvas_texture = null
		if _preview_normal_texture or _preview_specular_texture:
			_preview_canvas_texture = CanvasTexture.new()
			_preview_canvas_texture.diffuse_texture = _preview_texture
			_preview_canvas_texture.normal_texture = _preview_normal_texture
			if _preview_specular_texture:
				_preview_canvas_texture.specular_texture = _preview_specular_texture
				_preview_canvas_texture.specular_shininess = 0.99
		_preview_layout = layout
		_show_sheet_preview()
		_apply_preview_animation()


func _specular_display_image(specular: Image, color: Image) -> Image:
	var display := Image.create(specular.get_width(), specular.get_height(), false, Image.FORMAT_RGBA8)
	display.fill(Color.TRANSPARENT)
	for y in specular.get_height():
		for x in specular.get_width():
			if color.get_pixel(x, y).a == 0.0:
				continue
			var value := specular.get_pixel(x, y)
			display.set_pixel(x, y, Color(value.r, value.g, value.b, 1.0))
	return display


func _show_sheet_preview() -> void:
	var preview: Control = _controls.get_node("Preview")
	if _gif_enabled():
		preview.texture = _preview_texture
		preview.set_light_enabled(false)
		return
	preview.set_normal_map(_preview_normal_texture)
	preview.set_specular_map(_preview_specular_texture)
	preview.set_specular_intensity(float(_specular_intensity.value))
	if _maps_button.button_pressed and _preview_maps_texture:
		preview.texture = _preview_maps_texture
		preview.set_light_enabled(false)
	else:
		preview.texture = _preview_canvas_texture if _preview_canvas_texture else _preview_texture
		preview.set_light_enabled(_light_button.button_pressed)


func _apply_preview_animation() -> void:
	var preview: Control = _controls.get_node("Preview")
	if not _gif_enabled() or _preview_image == null:
		preview.clear_animation()
		return
	var frame_range := _selected_frames()
	var count := frame_range.y - frame_range.x + 1
	var views := _view_count()
	var delays := PackedInt32Array()
	for index in count * views:
		var source_index := frame_range.x + index % count
		var frame := State.get_voxel_frame(source_index)
		delays.append(frame.delay_ms if frame else 100)
	preview.set_animation(_preview_layout.get("rects", []), delays)


func export_sprite_sheet(path: String, first_frame := 0, last_frame := -1, tile_size := -1, view := 1, include_json := false, views := 1, tag_name := "", normal := false, specular := false) -> Error:
	if view < 0 or view >= VIEW_KEYS.size():
		return ERR_INVALID_PARAMETER
	return await export_sprite_sheet_settings(path, {
		"first_frame": first_frame,
		"last_frame": last_frame,
		"tile_size": tile_size,
		"view": VIEW_KEYS[view],
		"metadata": include_json,
		"views": views,
		"tag_name": tag_name,
		"normal": normal,
		"specular": specular,
	})


func export_sprite_sheet_settings(path: String, settings: Dictionary) -> Error:
	if _exporting or State.edit_busy():
		return ERR_BUSY
	_ensure_export_camera()
	var tab: Dictionary = current_export_settings().sprite
	var frame_count := State.get_frame_count()
	var first_frame := int(settings.get("first_frame", 0))
	var last_frame := int(settings.get("last_frame", -1))
	if last_frame < 0:
		last_frame = frame_count - 1
	var tile_size := int(settings.get("tile_size", -1))
	if tile_size < 0:
		tile_size = tab.tile_size
	var view := VIEW_KEYS.find(str(settings.get("view", tab.view)))
	var views := int(settings.get("views", tab.views))
	var include_json := bool(settings.get("metadata", tab.metadata))
	var normal_value: Variant = settings.get("normal", tab.get("normal", false))
	if not normal_value is bool:
		return ERR_INVALID_PARAMETER
	var normal: bool = normal_value
	var specular_value: Variant = settings.get("specular", tab.get("specular", false))
	if not specular_value is bool:
		return ERR_INVALID_PARAMETER
	var specular: bool = specular_value
	var tag_name := str(settings.get("tag_name", ""))
	var lighting: Dictionary = settings.get("lighting", {})
	if lighting.is_empty():
		lighting = _sheet_lighting()
	if first_frame < 0 or last_frame < first_frame or last_frame >= frame_count or view < 0 or views < 1 or tile_size < 1:
		return ERR_INVALID_PARAMETER
	var options := _merged_sprite_options(settings, tab)
	var frames: Array[VoxelFrame] = []
	for index in range(first_frame, last_frame + 1):
		frames.append(State.get_voxel_frame(index).copy_frame())
	var plan := _sprite_plan(VIEW_KEYS[view], views, frames, options)
	var layout: Dictionary = plan.layout
	if layout.size.x > Image.MAX_WIDTH or layout.size.y > Image.MAX_HEIGHT:
		return ERR_INVALID_PARAMETER
	var outputs: Array = ["color"]
	if normal:
		outputs.append("normal")
	if specular:
		outputs.append("specular")
	var render_settings := options.duplicate()
	render_settings.lighting = lighting
	render_settings.outputs = outputs
	if path.get_extension().to_lower() != "png":
		path += ".png"
	var metadata := sheet_metadata(path, first_frame, last_frame, layout, views, tag_name, normal, specular)
	var source_document := State.document
	State.stop()
	_exporting = true
	_cancel_requested = false
	_preview_revision += 1
	_operation_id = State.begin_operation("Exporting", frames.size() * views * outputs.size(), true, self, _cancel_export)
	var images: Variant = await _render_sheet(frames, plan, render_settings, source_document)
	if not images is Dictionary:
		_finish_export()
		return ERR_BUSY
	var sheets: Dictionary = images
	var color_image: Image = sheets.get("color")
	if color_image == null:
		_finish_export()
		return ERR_INVALID_DATA
	var error := color_image.save_png(path)
	if error == OK and normal:
		var normal_image: Image = sheets.get("normal")
		if normal_image == null:
			error = ERR_INVALID_DATA
		else:
			error = normal_image.save_png(normal_path(path))
	if error == OK and specular:
		var specular_image: Image = sheets.get("specular")
		if specular_image == null:
			error = ERR_INVALID_DATA
		else:
			error = specular_image.save_png(specular_path(path))
	if error == OK and include_json:
		var file := FileAccess.open(path.get_basename() + ".json", FileAccess.WRITE)
		if file:
			file.store_string(JSON.stringify(metadata, "\t"))
			error = file.get_error()
		else:
			error = FileAccess.get_open_error()
	_finish_export()
	return error


func _merged_sprite_options(settings: Dictionary, tab: Dictionary) -> Dictionary:
	var options := _sprite_settings()
	for key in SPRITE_OPTION_DEFAULTS:
		if settings.has(key):
			options[key] = settings[key]
		elif tab.has(key):
			options[key] = tab[key]
	var requested := int(settings.get("tile_size", -1))
	if requested >= 1:
		options["tile_size"] = requested
	options.pixels_per_voxel = clampi(int(options.pixels_per_voxel), MIN_PIXELS_PER_VOXEL, MAX_PIXELS_PER_VOXEL)
	options.ramp_steps = clampi(int(options.ramp_steps), 1, 16)
	options.palette_size = clampi(int(options.palette_size), 2, EXPORT_PALETTE.MAX_COLORS)
	return options


func sprite_layout(settings: Dictionary) -> Dictionary:
	var tab: Dictionary = current_export_settings().sprite
	var options := _merged_sprite_options(settings, tab)
	var first := int(settings.get("first_frame", 0))
	var last := int(settings.get("last_frame", -1))
	if last < 0:
		last = State.get_frame_count() - 1
	var view: String = VIEW_KEYS[clampi(VIEW_KEYS.find(str(settings.get("view", tab.view))), 0, VIEW_KEYS.size() - 1)]
	var views := int(settings.get("views", tab.views))
	var frames: Array[VoxelFrame] = []
	for index in range(maxi(0, first), mini(last, State.get_frame_count() - 1) + 1):
		var frame := State.get_voxel_frame(index)
		if frame != null:
			frames.append(frame)
	return _sprite_plan(view, views, frames, options).layout


func export_gif(path: String) -> Error:
	var settings: Dictionary = current_export_settings().sprite
	settings.erase("tile_size")
	return await export_gif_settings(path, settings)


func export_gif_settings(path: String, settings: Dictionary) -> Error:
	if _exporting or State.edit_busy():
		return ERR_BUSY
	_ensure_export_camera()
	var tab: Dictionary = current_export_settings().sprite
	var frame_count := State.get_frame_count()
	var first := int(settings.get("first_frame", tab.first_frame))
	var last := int(settings.get("last_frame", tab.last_frame))
	if last < 0:
		last = frame_count - 1
	var tile_size := int(settings.get("tile_size", -1))
	if tile_size < 0:
		tile_size = tab.tile_size
	var view := VIEW_KEYS.find(str(settings.get("view", tab.view)))
	var views := int(settings.get("views", tab.views))
	var lighting: Dictionary = settings.get("lighting", {})
	if lighting.is_empty():
		lighting = _sheet_lighting()
	if first < 0 or last < first or last >= frame_count or view < 0 or views < 1 or tile_size < 1 or tile_size > 2048:
		return ERR_INVALID_PARAMETER
	var frames: Array[VoxelFrame] = []
	for index in range(first, last + 1):
		var frame := State.get_voxel_frame(index)
		if frame == null:
			return ERR_INVALID_PARAMETER
		frames.append(frame.copy_frame())
	var options := _merged_sprite_options(settings, tab)
	var plan := _sprite_plan(VIEW_KEYS[view], views, frames, options)
	var layout: Dictionary = plan.layout
	if layout.size.x > Image.MAX_WIDTH or layout.size.y > Image.MAX_HEIGHT:
		return ERR_INVALID_PARAMETER
	if path.get_extension().to_lower() != "gif":
		path += ".gif"
	var render_settings := options.duplicate()
	render_settings.lighting = lighting
	var source_document := State.document
	State.stop()
	_exporting = true
	_cancel_requested = false
	_preview_revision += 1
	_operation_id = State.begin_operation("Exporting GIF", frames.size() * plan.poses.size(), true, self, _cancel_export)
	var result: Array = await _render_gif_frames(frames, plan, render_settings, source_document)
	var error: Error = result[0]
	var encoder = result[1]
	if error == OK:
		var gif: PackedByteArray = encoder.finish()
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			error = FileAccess.get_open_error()
		else:
			file.store_buffer(gif)
			error = file.get_error()
			file.close()
	_finish_export()
	return error


func sheet_metadata(path: String, first: int, last: int, layout: Dictionary, views := 1, tag_name := "", normal := false, specular := false) -> Dictionary:
	var count := last - first + 1
	var dimensions: Vector2i = layout.tile_size
	var label: String = tag_name if not tag_name.is_empty() else path.get_file().get_basename()
	var frames := []
	for index in count * views:
		var source_index := first + index % count
		var filename := "%s_%d" % [label, source_index]
		if views > 1:
			filename += "_%d" % floori(index / float(count))
		var rect: Rect2i = layout.rects[index]
		frames.append({"filename": filename, "frame": {"x": rect.position.x, "y": rect.position.y, "w": rect.size.x, "h": rect.size.y}, "rotated": false, "trimmed": false, "spriteSourceSize": {"x": 0, "y": 0, "w": dimensions.x, "h": dimensions.y}, "sourceSize": {"w": dimensions.x, "h": dimensions.y}, "duration": maxi(1, State.get_voxel_frame(source_index).delay_ms)})
	var tags := []
	for view_index in views:
		for tag in State.document.tags:
			if tag.to < first or tag.from > last:
				continue
			var tag_label := tag.name if views == 1 else "%s_%d" % [tag.name, view_index]
			tags.append({"name": tag_label, "from": maxi(tag.from, first) - first + view_index * count, "to": mini(tag.to, last) - first + view_index * count, "direction": ["forward", "reverse", "pingpong", "pingpong_reverse"][tag.loop_mode], "repeat": str(tag.repeats)})
	var meta := {"app": VoxelDocument.APP_NAME, "image": path.get_file(), "format": "RGBA8888", "size": {"w": layout.size.x, "h": layout.size.y}, "scale": "1", "frameTags": tags}
	var lve := {}
	if normal:
		lve["normal"] = {"image": normal_path(path).get_file(), "space": "view", "convention": "+x, +y, +z"}
	if specular:
		lve["specular"] = {"image": specular_path(path).get_file(), "color": "metallic", "alpha": "shininess", "shininess": "1 - roughness"}
	if not lve.is_empty():
		meta["lve"] = lve
	return {"frames": frames, "meta": meta}


func _cancel_export() -> void:
	_cancel_requested = true
	_gltf.cancel()


func _finish_export() -> void:
	_exporting = false
	State.finish_operation(_operation_id)
	_operation_id = 0
	if is_instance_valid(_workspace):
		_sync()
		_preview_due_ms = Time.get_ticks_msec() + PREVIEW_DELAY_MS

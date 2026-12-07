extends Control


@export var light_controls := true

@onready var _panel: PanelContainer = $PanelContainer
@onready var _bar: HBoxContainer = %ControlBar
@onready var _environment_layer: MarginContainer = %EnvironmentLayer


func _ready() -> void:
	if not light_controls:
		_remove_light_controls()
	_bar.resized.connect(_sync_spacing)
	_sync_spacing()


func _remove_light_controls() -> void:
	var menu := get_node_or_null("%EnvironmentMenu")
	if menu != null:
		menu.get_parent().remove_child(menu)
		menu.free()
	if is_instance_valid(_environment_layer):
		_environment_layer.get_parent().remove_child(_environment_layer)
		_environment_layer.free()
	_environment_layer = null


func camera() -> EditorCameraRig:
	return %CameraRig


func set_rendering_active(active: bool) -> void:
	var viewport: SubViewport = %Viewport
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED


func _sync_spacing() -> void:
	var bar_height := _bar.get_combined_minimum_size().y
	_panel.offset_bottom = -bar_height - get_theme_constant("separation", "VBoxContainer")
	if _environment_layer != null:
		_environment_layer.offset_top = -bar_height
		_environment_layer.offset_bottom = -bar_height

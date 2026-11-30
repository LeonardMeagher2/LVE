class_name CelCell
extends Button


var layer_index := 0
var frame_index := 0
var _layer_name := ""
var _dirty := true
var _requested := false

@onready var _thumbnail: TextureRect = %Thumbnail
@onready var _scroll: ScrollContainer = get_parent().get_parent() as ScrollContainer


func _ready() -> void:
	toggled.connect(_on_toggled)
	VoxelImageRenderer.cel_rendered.connect(_on_cel_rendered)


func fit_row_height() -> void:
	var thumbnail := get_node("Margin/ThumbnailPanel/Thumbnail") as Control
	custom_minimum_size.y = thumbnail.get_combined_minimum_size().y


func setup(layer: int, frame: int, layer_name: String, group: ButtonGroup) -> void:
	layer_index = layer
	frame_index = frame
	_layer_name = layer_name
	button_group = group
	tooltip_text = "%s, frame %d" % [layer_name, frame + 1]
	_thumbnail.texture = null
	_dirty = true
	_requested = false


func mark_dirty() -> void:
	_dirty = true


func refresh_thumbnail() -> void:
	_dirty = true
	if is_visible_in_tree():
		request_thumbnail()


func request_if_visible() -> void:
	if not is_visible_in_tree() or _scroll == null:
		return
	if not get_global_rect().intersects(_scroll.get_global_rect()):
		return
	request_thumbnail()


func request_thumbnail() -> void:
	if _requested or (not _dirty and _thumbnail.texture != null):
		return
	_requested = true
	_dirty = false
	VoxelImageRenderer.request_cel_render(layer_index, frame_index)


func set_active(active: bool) -> void:
	set_pressed_no_signal(active)


func _on_cel_rendered(layer: int, frame: int, texture: ImageTexture) -> void:
	if layer != layer_index or frame != frame_index:
		return
	_requested = false
	if _dirty:
		request_if_visible()
		return
	_thumbnail.texture = texture


func _on_toggled(on: bool) -> void:
	if not on:
		return
	State.active_layer_index = layer_index
	State.current_frame = frame_index

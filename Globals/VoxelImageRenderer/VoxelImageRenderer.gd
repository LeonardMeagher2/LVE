extends Node


signal frame_rendered(frame_index: int, texture: ImageTexture)
signal cel_rendered(layer_index: int, frame_index: int, texture: ImageTexture)

const VIEWPORT_SCENE := preload("res://Globals/VoxelImageRenderer/RendererViewport.tscn")

var parked_transform := Transform3D.IDENTITY

var resolution := 64
var yaw_degrees := -45.0
var pitch_degrees := 45.0
var orthographic := true

var _thumbnail_viewport: SubViewport
var _thumbnail_renderer: VoxelRenderer
var _thumbnail_camera: Camera3D
var _pending: Array[Dictionary] = []
var _pending_keys := {}
var _processing_queue := false
var _render_due_ms: Dictionary = {}
var _queue_revision := 0
const RENDER_DELAY_MS := 200


func _ready() -> void:
	_thumbnail_viewport = VIEWPORT_SCENE.instantiate()
	add_child(_thumbnail_viewport)
	_thumbnail_viewport.size = Vector2i(resolution, resolution)
	_thumbnail_renderer = _thumbnail_viewport.get_node("%VoxelRenderer")
	_thumbnail_camera = _thumbnail_viewport.get_node("Node3D/Camera3D")
	parked_transform = _thumbnail_camera.transform
	_thumbnail_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	State.frames_changed.connect(_clear_queue)
	State.document_changed.connect(_clear_queue)


func request_frame_render(frame_index: int) -> void:
	_queue_request(-1, frame_index)


func request_cel_render(layer_index: int, frame_index: int) -> void:
	_queue_request(layer_index, frame_index)


func _queue_request(layer_index: int, frame_index: int) -> void:
	var key := "f:%d" % frame_index if layer_index < 0 else "c:%d:%d" % [layer_index, frame_index]
	_render_due_ms[key] = Time.get_ticks_msec() + RENDER_DELAY_MS
	if _pending_keys.has(key):
		return
	_pending.append({
		"kind": "frame" if layer_index < 0 else "cel",
		"layer": layer_index,
		"frame": frame_index,
		"key": key,
	})
	_pending_keys[key] = true
	if not _processing_queue:
		_processing_queue = true
		_process_queue.call_deferred()


func _clear_queue() -> void:
	_pending.clear()
	_pending_keys.clear()
	_render_due_ms.clear()
	_queue_revision += 1


func _process_queue() -> void:
	while not _pending.is_empty():
		var index := -1
		for queued_index in _pending.size():
			var key: String = _pending[queued_index].key
			if Time.get_ticks_msec() >= _render_due_ms.get(key, 0):
				index = queued_index
				break
		if index == -1:
			await get_tree().process_frame
			continue
		var request: Dictionary = _pending[index]
		_pending.remove_at(index)
		_pending_keys.erase(request.key)
		_render_due_ms.erase(request.key)
		var layer_index := int(request.layer)
		var frame_index := int(request.frame)
		var render_revision := _queue_revision
		var requested_document := State.document
		if frame_index < 0 or frame_index >= requested_document.frame_count():
			continue
		if layer_index < 0:
			var thumbnail_texture := await _render_frame(frame_index, render_revision)
			if thumbnail_texture != null and render_revision == _queue_revision and State.document == requested_document and frame_index < State.document.frame_count():
				frame_rendered.emit(frame_index, thumbnail_texture)
		elif layer_index < requested_document.layers.size():
			var cel_texture := await _render_cel(layer_index, frame_index, render_revision)
			if cel_texture != null and render_revision == _queue_revision and State.document == requested_document and layer_index < State.document.layers.size() and frame_index < State.document.frame_count():
				cel_rendered.emit(layer_index, frame_index, cel_texture)
	_processing_queue = false


func _render_frame(frame_index: int, render_revision: int) -> ImageTexture:
	if DisplayServer.get_name() == "headless":
		return ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	_thumbnail_renderer.source_frame = null
	if _thumbnail_renderer.frame == frame_index:
		_thumbnail_renderer.refresh()
	else:
		_thumbnail_renderer.frame = frame_index
	return await _capture(render_revision)


func _render_cel(layer_index: int, frame_index: int, render_revision: int) -> ImageTexture:
	if DisplayServer.get_name() == "headless":
		return ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	var cel := State.document.cel(layer_index, frame_index)
	if cel == null:
		return null
	_thumbnail_renderer.frame = -1
	_thumbnail_renderer.source_frame = cel.copy_frame()
	return await _capture(render_revision)


func _capture(render_revision: int) -> ImageTexture:
	while not _thumbnail_renderer.is_settled():
		if render_revision != _queue_revision:
			return null
		await get_tree().process_frame
	if render_revision != _queue_revision:
		return null
	_frame_camera(State.document.bounds())
	for draw in 2:
		if render_revision != _queue_revision:
			return null
		_thumbnail_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
	var thumbnail_image: Image = _thumbnail_viewport.get_texture().get_image()
	_thumbnail_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	return ImageTexture.create_from_image(thumbnail_image)


func _frame_camera(document_bounds: AABB) -> void:
	_thumbnail_camera.projection = Camera3D.PROJECTION_ORTHOGONAL if orthographic else Camera3D.PROJECTION_PERSPECTIVE
	if not document_bounds.has_volume():
		_thumbnail_camera.transform = parked_transform
		return
	frame_camera(_thumbnail_camera, document_bounds, yaw_degrees, pitch_degrees, orthographic)
	apply_directional_shadow(_thumbnail_viewport.get_node("Node3D/Light"), _thumbnail_camera)


func apply_directional_shadow(light: DirectionalLight3D, camera: Camera3D) -> void:
	light.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL if camera.projection == Camera3D.PROJECTION_ORTHOGONAL else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS


func frame_camera(camera: Camera3D, document_bounds: AABB, yaw: float, pitch: float, use_orthographic: bool) -> void:
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL if use_orthographic else Camera3D.PROJECTION_PERSPECTIVE
	if not document_bounds.has_volume():
		document_bounds = AABB(Vector3.ONE * -0.5, Vector3.ONE)
	var content_center: Vector3 = document_bounds.get_center()
	var camera_distance: float = document_bounds.size.length() * 1.25
	camera.far = maxf(2.0, camera_distance * 1.6) if use_orthographic else maxf(1000.0, camera_distance * 3.0)
	var camera_offset: Vector3 = Vector3(
		sin(deg_to_rad(yaw)) * cos(deg_to_rad(pitch)),
		sin(deg_to_rad(pitch)),
		cos(deg_to_rad(yaw)) * cos(deg_to_rad(pitch))
	) * camera_distance
	camera.position = content_center + camera_offset
	camera.look_at(content_center, Vector3.FORWARD if absf(pitch) >= 89.9 else Vector3.UP)
	if use_orthographic:
		camera.size = 2.0 * camera_distance * tan(deg_to_rad(camera.fov) / 2.0)


func apply_lighting(light: DirectionalLight3D, environment: Environment, settings: Dictionary) -> void:
	light.basis = settings.basis
	light.light_color = settings.color
	light.light_energy = settings.energy
	light.shadow_enabled = settings.shadows
	environment.ambient_light_color = settings.ambient_color
	environment.ambient_light_energy = settings.ambient_energy


func apply_saved_lighting(light: DirectionalLight3D, environment: Environment, settings: Dictionary) -> void:
	light.basis = settings.get("basis", light.basis)
	var color: Color = settings.get("color", light.light_color)
	light.light_energy = color.a
	color.a = 1.0
	light.light_color = color
	var ambient: Color = settings.get("ambient_color", environment.ambient_light_color)
	environment.ambient_light_energy = ambient.a
	ambient.a = 1.0
	environment.ambient_light_color = ambient


func render_document_preview(document: VoxelDocument) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	var viewport: SubViewport = VIEWPORT_SCENE.instantiate()
	viewport.size = Vector2i(256, 256)
	add_child(viewport)
	var renderer: VoxelRenderer = viewport.get_node("%VoxelRenderer")
	var preview_frame := document.composite_frame(0)
	renderer.source_frame = preview_frame.copy_frame() if preview_frame != null else VoxelFrame.new()
	var camera: Camera3D = viewport.get_node("Node3D/Camera3D")
	var light: DirectionalLight3D = viewport.get_node("Node3D/Light")
	var environment_node: WorldEnvironment = viewport.get_node("Node3D/WorldEnvironment")
	environment_node.environment = environment_node.environment.duplicate()
	var environment := environment_node.environment
	apply_saved_lighting(light, environment, document.lighting_settings)
	frame_camera(camera, renderer.source_frame.get_bounds(), yaw_degrees, pitch_degrees, true)
	apply_directional_shadow(light, camera)
	while not renderer.is_settled():
		await get_tree().process_frame
		if document != State.document:
			viewport.free()
			return null
	for draw in 2:
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		if document != State.document:
			viewport.free()
			return null
	var image := viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBA8)
	viewport.free()
	return image

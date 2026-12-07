extends "res://plugins/paint/PaintBrushTool.gd"


var _paint_settings: PaintToolSettings
var _stroke_density := 0.5
var _stroke_origin := VoxelPicking.NONE
var _stroke_origin_ready := false
var _preview_density := -1.0
var _preview_center := VoxelPicking.NONE
var _preview_frame: VoxelFrame
var _cursor_face := -1


func _init() -> void:
	_paint_settings = preload("./PaintSettings.tres")
	_settings = _paint_settings


func _paints_faces() -> bool:
	var paint_settings := _settings as PaintToolSettings
	return paint_settings != null and paint_settings.faces and paint_settings.tool == PaintToolSettings.Tools.DITHER


func open_stroke() -> VoxelEditTransaction:
	var tx := super.open_stroke()
	if tx != null:
		_stroke_density = _paint_settings.dither_density
		_stroke_origin = VoxelPicking.NONE
		_stroke_origin_ready = false
		_reset_preview_state()
	return tx


func _apply_pick(target: Vector3i, hit: Vector3i) -> void:
	if _edit != null and not _stroke_origin_ready and hit != VoxelPicking.NONE:
		_stroke_origin = hit
		_stroke_origin_ready = true
	super._apply_pick(target, hit)


func update_visual(pick: PickResult) -> void:
	var frame := _current_preview_frame()
	var density := _active_density()
	var face := VoxelFrame.face_index(pick.entry) if _paints_faces() and pick.hit != VoxelPicking.NONE else -1
	if not is_equal_approx(density, _preview_density) \
			or pick.target != _preview_center or frame != _preview_frame or face != _cursor_face:
		_preview_density = density
		_preview_center = pick.target
		_preview_frame = frame
		_cursor_face = face
		_cursor_axis = -1
	super.update_visual(pick)


func _cursor_pattern(pattern: Dictionary) -> Dictionary:
	var frame := _current_preview_frame()
	var origin := _current_origin()
	if pattern.is_empty() or frame == null or origin == VoxelPicking.NONE or _last_pick == null:
		return {}
	var face := _cursor_face if _paints_faces() else -1
	var filtered := DitherMask.filter_pattern(pattern, _last_pick.target, _active_density(), frame, origin, face)
	filtered.make_read_only()
	return filtered


func _cursor_cube_diameter() -> int:
	return 0


func _build_job() -> BrushJob:
	var job := super._build_job()


	job.surface_only = false
	job.dither_density = _stroke_density if _stroke_origin_ready else -1.0
	job.dither_origin = _stroke_origin if _stroke_origin_ready else Vector3i.ZERO
	return job


func _cursor_uses_world_cells() -> bool:
	return _paints_faces()


func _exit_tree() -> void:
	_stroke_origin = VoxelPicking.NONE
	_stroke_origin_ready = false
	_reset_preview_state()
	super._exit_tree()


func _reset_preview_state() -> void:
	_preview_density = -1.0
	_preview_center = VoxelPicking.NONE
	_preview_frame = null
	_cursor_face = -1


func _current_origin() -> Vector3i:
	if _edit != null:
		return _stroke_origin if _stroke_origin_ready else VoxelPicking.NONE
	return _last_pick.target if _last_pick != null else VoxelPicking.NONE


func _active_density() -> float:
	return _stroke_density if _edit != null else _paint_settings.dither_density

extends VoxelTool


const PUBLISH_BUDGET_US := 2000
const APPLY_SLICE_MIN := 64
const APPLY_SLICE_MAX := 512
const NOTIFY_MIN_FRAMES := 3
const NOTIFY_MIN_INTERVAL_US := 20000
const CELL_INLINE_LIMIT := 4096
const FACE_INLINE_LIMIT := 2048
const SurfaceMask := preload("res://Globals/State/Tools/SurfaceMask.gd")

var _settings := preload("./PaintSettings.tres")
var _source_document: VoxelDocument
var _source_frame: VoxelFrame
var _replacement_material := VoxelFrame.material(Color.TRANSPARENT)
var _stroke_connected := true
var _stroke_face := -1
var _queued_seed_face := -1
var _pending_seeds: Array = []
var _queued_seeds := {}
var _fill_running := false
var _release_pending := false
var _fill_revision := 0
var _operation_id := 0
var _search_jobs: Array[FillJob] = []
var _batch_cursor := VoxelRegionSearch.BatchCursor.new()
var _slice_cells := 128
var _changed_chunks := {}
var _last_emit_frame := -1
var _last_emit_us := 0

class FillJob extends VoxelFrame.EditJob:
	var source_frame: VoxelFrame
	var selection_mask: Dictionary = {}
	var seed_cell := Vector3i.ZERO
	var target_material := VoxelFrame.material(Color.TRANSPARENT)
	var connected := true
	var replacement_material := VoxelFrame.material(Color.TRANSPARENT)
	var face := -1
	var changed_chunks: Array[Vector3i] = []
	var apply_changes := true
	var matching_cells := {}
	var batch_queue: VoxelRegionSearch.BatchQueue
	var _face_links: Array = []
	var prepared_chunks := {}

	func run() -> void:
		if face >= 0:
			_run_faces()
			return
		stage("Finding connected voxels" if connected else "Finding matching voxels", -1 if connected else source_frame.count())
		var changes := {}
		var stream: Callable = Callable(self, "_stream_batch") if batch_queue != null else Callable()
		var slice_axis := edit_context.slice_axis if edit_context else -1
		var slice_index := edit_context.slice_index if edit_context else 0
		var slice_count := edit_context.slice_count if edit_context else 1
		if not VoxelRegionSearch.find(changes, source_frame, seed_cell, target_material, connected, replacement_material, selection_mask, self, stream, slice_axis, slice_index, slice_count):
			return
		matching_cells = changes
		if apply_changes:
			stage("Applying fill", changes.size())
			applied_uniform = replacement_material
			if _context_is_identity():
				var batch := VoxelChangeSet.new()
				batch.add_cells(changes)
				if not checkpoint(0):
					return
				changed_chunks = source_frame.set_change_set(batch, self, applied_uniform)
			else:
				changed_chunks = apply_cells(source_frame, changes, true, target_material)

	func _run_faces() -> void:
		stage("Finding connected faces" if connected else "Finding matching faces", -1 if connected else source_frame.count())
		var face_material := source_frame.face_material(seed_cell, face)
		var field := build_face_field(face_material)
		if field.is_empty():
			return
		stage("Searching faces", field.size())
		var changes := {}
		var stream: Callable = Callable(self, "_stream_face_batch") if batch_queue != null else Callable()
		if not search_faces(field, changes, stream):
			return
		if not apply_changes:
			return
		stage("Applying fill", changes.size())
		changed_chunks = write_faces(changes.keys(), source_frame)

	func build_face_field(face_material: PackedFloat32Array) -> Dictionary:
		var field := {}
		var slice_axis := edit_context.slice_axis if edit_context else -1
		var slice_index := edit_context.slice_index if edit_context else 0
		var slice_count := edit_context.slice_count if edit_context else 1
		var completed := 0
		for chunk: VoxelFrame.Chunk in source_frame.chunks.values():
			for cell_position: Vector3i in chunk.world_cells():
				completed += 1
				if completed % 1024 == 0 and not checkpoint(completed):
					return {}
				if edit_context != null and not edit_context.allows(cell_position):
					continue
				for face_index in VoxelFrame.FACE_SLOTS:
					if not SurfaceMask.is_face_exposed(source_frame, cell_position, face_index, slice_axis, slice_index, slice_count):
						continue
					if not chunk.id_matches_material(chunk.face_material_id(cell_position, face_index), face_material):
						continue
					field[Vector4i(cell_position.x, cell_position.y, cell_position.z, face_index)] = true
		return field

	func search_faces(field: Dictionary, result: Dictionary, stream: Callable) -> bool:
		var streaming := stream.is_valid()
		if not connected:
			var batch: Array = []
			for key in field.keys():
				if streaming:
					batch.append(key)
					if batch.size() >= VoxelRegionSearch.STREAM_BATCH:
						stream.call(batch)
						batch = []
				else:
					result[key] = true
			if streaming and not batch.is_empty():
				stream.call(batch)
			return true
		var start := Vector4i(seed_cell.x, seed_cell.y, seed_cell.z, face)
		if not field.has(start):
			return true
		var links := face_links()
		var queue: Array = [start]
		field.erase(start)
		var batch: Array = []
		var head := 0
		while head < queue.size():
			var key: Vector4i = queue[head]
			head += 1
			if streaming:
				batch.append(key)
				if batch.size() >= VoxelRegionSearch.STREAM_BATCH:
					stream.call(batch)
					batch = []
			else:
				result[key] = true
			if head % 2048 == 0 and not checkpoint(head):
				return false
			for link: Array in links[key.w]:
				var step: Vector3i = link[0]
				var next_key := Vector4i(key.x + step.x, key.y + step.y, key.z + step.z, link[1])
				if field.has(next_key):
					field.erase(next_key)
					queue.append(next_key)
		if streaming and not batch.is_empty():
			stream.call(batch)
		return true

	func face_links() -> Array:
		if not _face_links.is_empty():
			return _face_links
		for face_index in VoxelFrame.FACE_SLOTS:
			var axis := face_index >> 1
			var normal := Vector3i.ZERO
			normal[axis] = 1 if (face_index & 1) == 1 else -1
			var links: Array = []
			for edge_axis in 3:
				if edge_axis == axis:
					continue
				for direction in [-1, 1]:
					var step := Vector3i.ZERO
					step[edge_axis] = direction
					links.append([step, face_index])
					links.append([Vector3i.ZERO, edge_axis * 2 + (1 if direction > 0 else 0)])
					links.append([step + normal, edge_axis * 2 + (1 if direction < 0 else 0)])
			_face_links.append(links)
		return _face_links

	func write_faces(keys: Array, target: VoxelFrame) -> Array[Vector3i]:
		var targets := _face_targets(keys)
		var prepared := {}
		for pair: Array in targets:
			prepared[VoxelFrame.chunk_position(pair[0])] = true
		for location: Vector3i in prepared:
			if prepared_chunks.has(location):
				continue
			prepared_chunks[location] = true
			target.compact_materials(location)
		var touched := {}
		var completed := 0
		for pair: Array in targets:
			var cell_position: Vector3i = pair[0]
			var target_face: int = pair[1]
			if target.face_material(cell_position, target_face) == replacement_material:
				continue
			target.set_face_material(cell_position, target_face, replacement_material)
			touched[VoxelFrame.chunk_position(cell_position)] = true
			_applied_cells[cell_position] = true
			completed += 1
			if completed % 4096 == 0 and not checkpoint(completed):
				break
		var chunks: Array[Vector3i] = []
		chunks.assign(touched.keys())
		return chunks

	func _face_targets(keys: Array) -> Array:
		if edit_context == null or (edit_context.axes == 0 and edit_context.is_identity()):
			var pairs: Array = []
			for key in keys:
				var cell_position := Vector3i(key.x, key.y, key.z)
				if source_frame.has(cell_position):
					pairs.append([cell_position, key.w])
			return pairs
		var seen := {}
		var pairs: Array = []
		for key in keys:
			var cell_position := Vector3i(key.x, key.y, key.z)
			for pair: Array in edit_context.expand_faces({cell_position: true}, key.w, source_frame, self):
				var mirrored := Vector4i(pair[0].x, pair[0].y, pair[0].z, pair[1])
				if seen.has(mirrored):
					continue
				seen[mirrored] = true
				pairs.append([pair[0], pair[1]])
		return pairs

	func _stream_batch(cells: Array[Vector3i]) -> void:
		var expanded := {}
		for cell_position in cells:
			expanded[cell_position] = replacement_material
		expanded = _expand_fill_batch(expanded)
		if not batch_queue.push(expanded):
			cancel()

	func _stream_face_batch(keys: Array) -> void:
		var batch := {}
		for key in keys:
			batch[key] = true
		if batch.is_empty():
			return
		if not batch_queue.push(batch):
			cancel()

	func _context_is_identity() -> bool:
		return edit_context == null or (edit_context.axes == 0 and edit_context.selection.is_empty())

	func _expand_fill_batch(changes: Dictionary) -> Dictionary:
		if _context_is_identity():
			return changes
		return edit_context.expand(changes, source_frame, true, target_material, self)


func _enter_tree() -> void:
	if not State.edit_context_changing.is_connected(_interrupt_fill):
		State.edit_context_changing.connect(_interrupt_fill)


func _exit_tree() -> void:
	finish_on_switch()
	if not _fill_running and State.edit_context_changing.is_connected(_interrupt_fill):
		State.edit_context_changing.disconnect(_interrupt_fill)


func finish_on_switch() -> void:
	_release_pending = true
	if not _fill_running:
		_finish_fill_stroke()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		abort_stroke()
		var operation_id := _operation_id
		_operation_id = 0
		State.finish_operation(operation_id)
		for search_job in _search_jobs:
			search_job.cancel()
			if search_job.batch_queue != null:
				search_job.batch_queue.cancel()
			WorkerThreadPool.wait_for_task_completion(search_job.worker_task_id)
		if State.edit_context_changing.is_connected(_interrupt_fill):
			State.edit_context_changing.disconnect(_interrupt_fill)


func handle_input(event: InputEvent, pos: Vector2) -> bool:
	if event is InputEventKey and event.is_action_pressed("ui_cancel") and _stroke_active:
		_interrupt_fill()
		return true
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if _fill_running:
				return true
			var ray := _ray(pos)
			var pick := _pick_start(ray[0], ray[1])
			_plane = pick.plane
			_last_target = pick.target
			_release_pending = false
			_queue_seed(pick.hit, _pick_face(pick))
			update_visual(pick)
		else:
			_release_pending = true
			if not _fill_running:
				_finish_fill_stroke()
		return true
	if event is InputEventMouseMotion and _stroke_active and event.button_mask == 0:
		_release_pending = true
		if not _fill_running:
			_finish_fill_stroke()
		return true
	if event is InputEventMouseMotion and _stroke_active and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		var ray := _ray(pos)
		var pick := _pick_drag(ray[0], ray[1])
		if pick.target != VoxelPicking.NONE and pick.target != _last_target:
			for cell_position in StrokeLine.cells(_last_target, pick.target):
				if cell_position != _last_target:
					_enqueue_seed(cell_position, _stroke_face)
			_last_target = pick.target
			if not _fill_running:
				_process_seeds()
		update_visual(pick)
		return true
	return super.handle_input(event, pos) if not _stroke_active else false


func _enqueue_seed(seed_cell: Vector3i, face := -1) -> void:
	var key := Vector4i(seed_cell.x, seed_cell.y, seed_cell.z, face)
	if _queued_seeds.has(key):
		return
	_queued_seeds[key] = true
	_pending_seeds.append([seed_cell, face])
	_queued_seed_face = face


func _paints_faces() -> bool:
	return true


func pick_drag(request: PickRequest) -> PickResult:
	return VoxelPicking.start_pick(request.origin, request.direction, request.frame, request.forward, State.slice_enabled)


func _pick_drag(origin: Vector3, dir: Vector3) -> PickResult:
	var pick := super._pick_drag(origin, dir)
	if not _paints_faces() or pick.hit == VoxelPicking.NONE:
		return pick
	var new_face := _pick_face(pick)
	if new_face == _stroke_face:
		return pick
	_stroke_face = new_face
	if _stroke_active and pick.target == _last_target and new_face != _queued_seed_face:
		_enqueue_seed(pick.hit, new_face)
		if not _fill_running:
			_process_seeds()
	return pick


func _pick_face(pick: PickResult) -> int:
	if not _paints_faces() or pick.hit == VoxelPicking.NONE:
		return -1
	if pick.entry == Vector3i.ZERO:
		return VoxelFrame.face_index(Vector3i(VoxelPicking.slice_plane().normal))
	return VoxelFrame.face_index(pick.entry)


func _queue_seed(seed_cell: Vector3i, face := -1) -> void:
	if seed_cell == VoxelPicking.NONE or not State.can_edit(seed_cell) or not State.has_cell(seed_cell):
		return
	var frame := State.get_current_voxel_frame()
	var chunk: VoxelFrame.Chunk = frame.chunks.get(VoxelFrame.chunk_position(seed_cell))
	var replacement := _replacement_material if _stroke_active else State.current_material
	var slice_axis := State.floor_axis if State.slice_enabled else -1
	if face >= 0:
		if not SurfaceMask.is_face_exposed(frame, seed_cell, face, slice_axis, State.slice_first(), State.slice_count()) or frame.face_material(seed_cell, face) == replacement:
			return
	elif chunk.matches(seed_cell, replacement):
		return
	if not _stroke_active:
		if open_stroke() == null:
			return
		_stroke_active = true
		_source_document = State.document
		_source_frame = State.get_current_voxel_frame()
		_replacement_material = State.current_material.duplicate()
		_stroke_connected = _settings.connected
		_stroke_face = face
		_queued_seed_face = -1
		_queued_seeds.clear()
		_changed_chunks.clear()
		_last_emit_frame = -1
		_last_emit_us = 0
		_fill_revision += 1
	_enqueue_seed(seed_cell, face)
	if not _fill_running:
		_process_seeds()


func _process_seeds() -> void:
	_fill_running = true
	var fill_revision := _fill_revision
	var operation_id := State.begin_operation("Filling", -1, true, self, _interrupt_fill)
	_operation_id = operation_id
	var frame_deadline_us := Time.get_ticks_usec() + PUBLISH_BUDGET_US
	while not _pending_seeds.is_empty() and _fill_current(fill_revision):
		if Time.get_ticks_usec() >= frame_deadline_us:
			await State.get_tree().process_frame
			if not _fill_current(fill_revision):
				break
			frame_deadline_us = Time.get_ticks_usec() + PUBLISH_BUDGET_US
		var seed_entry: Array = _pending_seeds.pop_front()
		var seed_cell: Vector3i = seed_entry[0]
		var seed_face: int = seed_entry[1]
		if not _source_frame.has(seed_cell) or not State.can_edit(seed_cell):
			continue
		var chunk: VoxelFrame.Chunk = _source_frame.chunks.get(VoxelFrame.chunk_position(seed_cell))
		if seed_face >= 0:
			var seed_slice_axis := _edit.edit_context.slice_axis if _edit else -1
			var seed_slice_index := _edit.edit_context.slice_index if _edit else 0
			var seed_slice_count := _edit.edit_context.slice_count if _edit else 1
			if not SurfaceMask.is_face_exposed(_source_frame, seed_cell, seed_face, seed_slice_axis, seed_slice_index, seed_slice_count) or _source_frame.face_material(seed_cell, seed_face) == _replacement_material:
				continue
		elif chunk.matches(seed_cell, _replacement_material):
			continue
		var search_job := FillJob.new()
		search_job.source_frame = _source_frame.copy_frame()
		search_job.edit_context = _edit.edit_context
		search_job.selection_mask = State.selection.capture()
		search_job.seed_cell = seed_cell
		search_job.face = seed_face
		search_job.target_material = _source_frame.face_material(seed_cell, seed_face) if seed_face >= 0 else _source_frame.get_material(seed_cell)
		search_job.connected = _stroke_connected
		search_job.replacement_material = _replacement_material
		var inline_limit := FACE_INLINE_LIMIT if seed_face >= 0 else CELL_INLINE_LIMIT
		if search_job.estimate_work(search_job.source_frame.count()) <= inline_limit:
			search_job.run()
			if not _fill_current(fill_revision):
				break
			_source_frame.apply_published(search_job.changed_chunks, search_job.source_frame)
			_mark_changed(search_job.changed_chunks)
			_flush_chunk_notifications(fill_revision, false)
			if Time.get_ticks_usec() >= frame_deadline_us:
				await State.get_tree().process_frame
				if not _fill_current(fill_revision):
					break
				frame_deadline_us = Time.get_ticks_usec() + PUBLISH_BUDGET_US
		else:
			search_job.batch_queue = VoxelRegionSearch.BatchQueue.new()
			search_job.apply_changes = false
			_batch_cursor = VoxelRegionSearch.BatchCursor.new(search_job.batch_queue)
			search_job.worker_task_id = WorkerThreadPool.add_task(search_job.run, true, "Fill edit")
			_search_jobs.append(search_job)
			while true:
				if not _fill_current(fill_revision):
					break
				var done := WorkerThreadPool.is_task_completed(search_job.worker_task_id)
				_drain_fill_batches(search_job, fill_revision, frame_deadline_us)
				if not _fill_current(fill_revision):
					break
				if done and _batch_cursor.is_done():
					break
				var progress := search_job.progress()
				State.update_operation(operation_id, progress[1], -1, progress[0])
				await State.get_tree().process_frame
				frame_deadline_us = Time.get_ticks_usec() + PUBLISH_BUDGET_US
			search_job.batch_queue.cancel()
			WorkerThreadPool.wait_for_task_completion(search_job.worker_task_id)
			_search_jobs.erase(search_job)
			if fill_revision == _fill_revision:
				_batch_cursor = VoxelRegionSearch.BatchCursor.new()
	_flush_chunk_notifications(fill_revision, true)
	State.finish_operation(operation_id)
	if fill_revision == _fill_revision:
		_fill_running = false
		_operation_id = 0
		if _release_pending:
			_finish_fill_stroke()
	if not is_inside_tree() and not _fill_running and State.edit_context_changing.is_connected(_interrupt_fill):
		State.edit_context_changing.disconnect(_interrupt_fill)


func _drain_fill_batches(search_job: FillJob, fill_revision: int, deadline_us: int) -> void:
	var slice_apply: Callable = _apply_face_slice.bind(search_job, fill_revision) if search_job.face >= 0 else _apply_fill_slice.bind(search_job, fill_revision)
	while Time.get_ticks_usec() < deadline_us:
		if not _batch_cursor.apply_slice(_slice_cells, slice_apply):
			break
	_flush_chunk_notifications(fill_revision, false)


func _apply_fill_slice(keys: Array, start: int, end: int, search_job: FillJob, fill_revision: int) -> bool:
	if not _fill_current(fill_revision):
		return false
	var slice := VoxelChangeSet.new()
	for index in range(start, end):
		var cell_position: Vector3i = keys[index]
		slice.add(cell_position, search_job.replacement_material)
	var slice_started_us := Time.get_ticks_usec()
	_mark_changed(_source_frame.set_change_set(slice, search_job, search_job.replacement_material))
	_retune_slice(end - start, Time.get_ticks_usec() - slice_started_us)
	return true


func _apply_face_slice(keys: Array, start: int, end: int, search_job: FillJob, fill_revision: int) -> bool:
	if not _fill_current(fill_revision):
		return false
	var faces := keys.slice(start, end)
	var slice_started_us := Time.get_ticks_usec()
	_mark_changed(search_job.write_faces(faces, _source_frame))
	_retune_slice(end - start, Time.get_ticks_usec() - slice_started_us)
	return true


func _retune_slice(applied: int, slice_us: int) -> void:
	if applied <= 0 or slice_us <= 0:
		return
	var per_cell_us := float(slice_us) / float(applied)
	_slice_cells = clampi(int(float(PUBLISH_BUDGET_US) / per_cell_us), APPLY_SLICE_MIN, APPLY_SLICE_MAX)


func _mark_changed(chunks: Array[Vector3i]) -> void:
	if chunks.is_empty():
		return
	_source_document._bounds_dirty = true
	for chunk_location in chunks:
		_changed_chunks[chunk_location] = true


func _flush_chunk_notifications(fill_revision: int, force: bool) -> void:
	if fill_revision != _fill_revision:
		return
	if _changed_chunks.is_empty():
		return
	if _source_frame == null or _source_document == null:
		_changed_chunks.clear()
		return
	if not force and _last_emit_frame >= 0:
		var now := Time.get_ticks_usec()
		if Engine.get_process_frames() - _last_emit_frame < NOTIFY_MIN_FRAMES and now - _last_emit_us < NOTIFY_MIN_INTERVAL_US:
			return
	_emit_chunk_notifications()


func _emit_chunk_notifications() -> void:
	var changed: Array[Vector3i] = []
	changed.assign(_changed_chunks.keys())
	_changed_chunks.clear()
	_last_emit_us = Time.get_ticks_usec()
	_last_emit_frame = Engine.get_process_frames()
	State.chunks_changed.emit(_source_document.frames.find(_source_frame), changed)


func _fill_current(fill_revision: int) -> bool:
	return fill_revision == _fill_revision and _source_document == State.document and _source_frame != null and _source_frame == State.get_current_voxel_frame()


func _finish_fill_stroke() -> void:
	if not _stroke_active:
		return
	_source_document = null
	_source_frame = null
	_stroke_face = -1
	_queued_seed_face = -1
	_queued_seeds.clear()
	_changed_chunks.clear()
	_batch_cursor = VoxelRegionSearch.BatchCursor.new()
	_end()


func _interrupt_fill() -> void:
	_fill_revision += 1
	for search_job in _search_jobs:
		search_job.cancel()
		if search_job.batch_queue != null:
			search_job.batch_queue.cancel()
	_pending_seeds.clear()
	_queued_seeds.clear()
	_batch_cursor = VoxelRegionSearch.BatchCursor.new()
	_changed_chunks.clear()
	_fill_running = false
	_source_document = null
	_source_frame = null
	_stroke_active = false
	_stroke_face = -1
	_queued_seed_face = -1
	_plane = null
	_last_target = VoxelPicking.NONE
	var operation_id := _operation_id
	_operation_id = 0
	abort_stroke()
	State.finish_operation(operation_id)


func is_settled() -> bool:
	return not _fill_running


func driver_fill(seed_cell: Vector3i, face := -1) -> Error:
	if driver_is_busy():
		return ERR_BUSY
	if not State.has_cell(seed_cell):
		return ERR_INVALID_DATA
	_release_pending = true
	_queue_seed(seed_cell, face)
	if _edit == null and not _fill_running:
		_release_pending = false
	return OK


func driver_is_busy() -> bool:
	return _fill_running or _edit != null

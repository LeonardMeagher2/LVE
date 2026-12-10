extends "res://tests/test.gd"


const MCPServerScript := preload("res://Globals/MCP/MCPServer.gd")
const MCPGuideScript := preload("res://Globals/MCP/MCPGuide.gd")
const PrimitiveField := preload("res://Globals/State/Tools/PrimitiveField.gd")
const GifReader := preload("res://tests/gif_reader.gd")

var server: Node
var peer: StreamPeerTCP


func _ready() -> void:
	timeout = 30.0
	test("the server reports the current editor state", _state, "state")
	test("set_tool changes the real toolbar and settings", _set_tool, "set_tool")
	test("a driven brush stroke writes cells and one undo action", _stroke, "stroke")
	test("a driven fill uses the current material", _fill, "fill")
	test("a matching fill remaps every cell of a color", _fill_matching, "fill_matching")
	test("build_shape builds a box and reports its bounds", _build_shape, "build_shape")
	test("build_shape batches primitives into one action", _build_shape_batch, "build_shape_batch")
	test("build_shape subtracts and intersects", _build_shape_ops, "build_shape_ops")
	test("build_shape validates radii and warns on small features", _build_shape_validation, "build_shape_validation")
	test("build_shape applies a palette material", _build_shape_material, "build_shape_material")
	test("build_shape smooths into existing voxels", _build_shape_existing, "build_shape_existing")
	test("build_shape applies roundness", _build_shape_roundness, "build_shape_roundness")
	test("build_shape and the shared plugin path produce the same cells", _build_shape_parity, "build_shape_parity")
	test("build_shape rotates a primitive around its center", _build_shape_rotation, "build_shape_rotation")
	test("write_cells writes boxes and runs", _write, "write_cells")
	test("write_cells accepts per-cell materials", _write_materials, "write_materials")
	test("write_cells writes several frames as one undo", _write_frames, "write_frames")
	test("the shared selection can be read and set", _selection, "selection")
	test("get_cells returns compact runs", _read, "get_cells")
	test("materials can glow", _emission, "emission")
	test("documents save and open", _save_open, "save_open")
	test("new_document opens a new tab", _new_tab, "new_document")
	test("frames and tags can be driven", _frames, "frames")
	test("document settings set normals and size in one undo", _document_settings, "document_settings")
	test("frames can be inserted, moved, and removed", _edit_frames, "edit_frames")
	test("frame blocks add, move, and remove in one action", _batch_frames, "batch_frames")
	test("tags can be added, renamed, ranged, looped, and removed", _edit_tags, "edit_tags")
	test("a user edit makes an agent action busy", _busy, "busy")
	test("the loopback transport answers MCP requests", _tcp, "tcp")
	test("the HTTP transport answers a POST and opens an SSE stream", _http, "http")
	test("a screenshot saves a file and returns an image on request", _screenshot, "screenshot")
	test("a screenshot clip renders only the box", _screenshot_clip, "screenshot_clip")
	test("a model sheet renders the seven standard views", _model_sheet, "model_sheet")
	test("the compact state stays small", _budget, "budget")
	test("inspect_document summarizes frames and islands", _inspect, "inspect_document")
	test("inspect_document groups islands with box and material filters", _islands, "island_filters")
	test("inspect_document shares one scan budget across frames", _scan_budget, "scan_budget")
	test("an idle peer is removed after the deadline", _peer_idle, "peer_idle")
	test("get_slice reads labeled planes", _slice, "get_slice")
	test("get_map reads coarse blocks", _map, "get_map")
	test("get_map falls back to chunk blocks", _chunk_map_fallback, "chunk_map")
	test("get_changes returns the delta", _changes, "get_changes")
	test("get_cells resumes with a cursor", _cursor, "cursor")
	test("every tool declares an object output schema", _schemas, "schemas")
	test("a tool result carries structured content", _structured, "structured")
	test("a stroke reports the exact changed bounds", _stroke_bounds, "stroke_bounds")
	test("inspect_document returns the palette", _palette, "palette")
	test("the export settings are readable", _export_settings, "export_settings")
	test("a sprite sheet uses the requested settings", _export_sheet, "export_sheet", {"timeout": 30.0})
	test("a GIF export writes every frame and delay", _export_gif, "export_gif", {"timeout": 30.0})
	test("the sprite export tools refuse out-of-range options", _export_sprite_ranges, "export_sprite_ranges", {"timeout": 30.0})
	test("the current view honours the orthographic choice", _export_projection, "export_projection", {"timeout": 30.0})
	test("the workspace carries the saved editor setup", _workspace, "workspace")
	test("set_palette replaces the document palette", _set_palette, "set_palette")
	test("a model export uses the requested settings", _export_model, "export_model", {"timeout": 30.0})
	test("a save without a path saves the open document", _save_main, "save_main")
	test("a save creates a missing folder", _save_folder, "save_folder")
	test("an export without a path uses the document name", _export_default_path, "export_default")
	test("sprite_check refuses an image over the edge limit", _sprite_check_edge_limit, "sprite_check")
	test("move_frame without from moves the current frame", _move_current, "move_current")
	test("the tag tools default to the active tag", _tag_defaults, "tag_defaults")
	test("inspect_document puts one frame at the root", _inspect_root, "inspect_root")
	test("the instructions carry a tool index", _tool_index, "tool_index")
	test("the server publishes the guide and the format as resources", _resources, "resources")


func before_test() -> void:
	State.stop()
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	State.clear_selection()
	State.symmetry_axes = 0
	State.slice_enabled = false
	State.floor_axis = Vector3.Axis.AXIS_Y
	State.floor_index = 0
	State.set_material(VoxelFrame.material(Color.WHITE))
	State.undo_redo.clear_history()
	server = MCPServerScript.new()
	add_child(server)
	var error_value: Variant = server.call("start", 0)
	var error: Error = error_value if error_value is int else ERR_UNAVAILABLE
	expect(error == OK, "the MCP server starts on a free loopback port")


func after_test() -> void:
	if peer != null:
		peer.disconnect_from_host()
		peer = null
	if server != null:
		server.call("stop")
		server.queue_free()
		server = null
	if State.active_edit() != null:
		State.cancel_edit(State.active_edit())
	await get_tree().process_frame


func _peer_idle() -> void:
	var idle_peer := StreamPeerTCP.new()
	step("Given a peer that connects and sends nothing", func():
		var error := idle_peer.connect_to_host("127.0.0.1", int(server.call("local_port")))
		expect(error == OK, "the peer connects")
	)
	var deadline := Time.get_ticks_msec() + 2000
	while idle_peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		idle_peer.poll()
		await get_tree().process_frame
	await get_tree().process_frame
	step("Then the server accepts the peer", func():
		expect(idle_peer.get_status() == StreamPeerTCP.STATUS_CONNECTED, "the peer is connected")
		expect(server._transport._peers.size() == 1, "the server accepts the peer")
	)
	step("When a partial request passes the deadline", func():
		if not server._transport._peers.is_empty():
			server._transport._peers[0].buffer = PackedByteArray([123, 34])
			server._transport._peers[0].last_read_ms = Time.get_ticks_msec() - server._transport.PEER_IDLE_MS - 1
		server.call("_process", 0.0)
	)
	step("Then the peer is removed", func():
		expect(server._transport._peers.is_empty(), "the idle peer is removed")
		idle_peer.disconnect_from_host()
	)


func _call(tool_name: String, args: Dictionary) -> Dictionary:
	var response: Variant = await server.call("_call_tool", 1, {"name": tool_name, "arguments": args})
	if not (response is Dictionary):
		return {}
	return response


func _result_data(response: Dictionary) -> Dictionary:
	var result_value: Variant = response.get("result", {})
	if not (result_value is Dictionary):
		return {}
	var result: Dictionary = result_value
	var content_value: Variant = result.get("content", [])
	if not (content_value is Array):
		return {}
	var content: Array = content_value
	if content.is_empty():
		return {}
	var entry_value: Variant = content[0]
	if not (entry_value is Dictionary):
		return {}
	var entry: Dictionary = entry_value
	var text_value: Variant = entry.get("text", "")
	if not (text_value is String):
		return {}
	var text: String = text_value
	var data: Variant = JSON.parse_string(text)
	if data is Dictionary:
		return data
	return {}


func _island_count(data: Dictionary) -> int:
	var frames: Array = data.get("frames", [])
	if frames.is_empty() or not (frames[0] is Dictionary):
		return -1
	return int((frames[0] as Dictionary).get("island_count", -1))


func _islands_of(data: Dictionary) -> Array:
	var frames: Array = data.get("frames", [])
	if frames.is_empty() or not (frames[0] is Dictionary):
		return []
	var islands_value: Variant = (frames[0] as Dictionary).get("islands", [])
	return islands_value if islands_value is Array else []


func _is_error(response: Dictionary) -> bool:
	var result_value: Variant = response.get("result", {})
	if not (result_value is Dictionary):
		return false
	var result: Dictionary = result_value
	return bool(result.get("isError", false))


func _result_text(response: Dictionary) -> String:
	var result_value: Variant = response.get("result", {})
	if not (result_value is Dictionary):
		return ""
	var result: Dictionary = result_value
	var content_value: Variant = result.get("content", [])
	if not (content_value is Array):
		return ""
	var content: Array = content_value
	if content.is_empty():
		return ""
	var entry_value: Variant = content[0]
	if not (entry_value is Dictionary):
		return ""
	var entry: Dictionary = entry_value
	var text_value: Variant = entry.get("text", "")
	return str(text_value) if text_value is String else ""


func _state() -> void:
	step("Given a red material and an empty document", func():
		State.current_color = Color.RED
		State.undo_redo.clear_history()
	)
	step("When the agent reads the state", func():
		pass
	)
	var response := await _call("get_state", {})
	var data := _result_data(response)
	step("Then the state carries the document, material, and tool", func():
		expect(not _is_error(response), "get_state succeeds")
		var document: Dictionary = data.get("document", {})
		expect(int(document.get("frame", -1)) == 0, "the state names the current frame")
		var material: Dictionary = data.get("material", {})
		var color := Color.from_string(str(material.get("color", "")), Color.BLACK)
		expect(color.r == 1.0 and color.g == 0.0 and color.b == 0.0, "the state carries the current color")
		expect(data.has("active_tool"), "the state carries the active tool")
	)


func _set_tool() -> void:
	step("When the agent selects the brush with new options", func():
		pass
	)
	var brush_response := await _call("set_tool", {"tool": "brush", "diameter": 5, "shape": "sphere", "pixel_perfect": true})
	var brush_data := _result_data(brush_response)
	step("Then the real brush settings and toolbar change", func():
		expect(not _is_error(brush_response), "set_tool succeeds for the brush")
		expect(str(brush_data.get("tool", "")) == "brush", "the state reports the brush")
		var plugin := get_node_or_null("/root/BrushPlugin")
		expect(plugin != null, "the brush plugin exists")
		if plugin != null:
			var settings: BrushToolSettings = plugin.get("_settings")
			var toolbar: BaseButton = plugin.get("_toolbar")
			expect(settings.diameter == 5, "the brush diameter is the requested value")
			expect(settings.shape == StampToolSettings.BrushShape.SPHERE, "the brush shape is the requested value")
			expect(settings.pixel_perfect, "the pixel-perfect option is set")
			expect(toolbar.button_pressed, "the brush toolbar button is pressed")
	)
	step("When the agent selects the fill tool", func():
		pass
	)
	var fill_response := await _call("set_tool", {"tool": "fill", "connected": false})
	var fill_data := _result_data(fill_response)
	step("Then the paint plugin owns the active tool", func():
		expect(not _is_error(fill_response), "set_tool succeeds for fill")
		expect(str(fill_data.get("tool", "")) == "fill", "the state reports fill")
		var paint := get_node_or_null("/root/PaintPlugin")
		var brush := get_node_or_null("/root/BrushPlugin")
		expect(paint != null and brush != null, "both plugins exist")
		if paint != null and brush != null:
			var paint_settings: PaintToolSettings = paint.get("_settings")
			var paint_toolbar: BaseButton = paint.get("_toolbar")
			var brush_toolbar: BaseButton = brush.get("_toolbar")
			expect(paint_settings.tool == PaintToolSettings.Tools.FILL, "the paint settings select fill")
			expect(not paint_settings.connected, "the connected option is set")
			expect(paint_toolbar.button_pressed, "the paint toolbar button is pressed")
			expect(not brush_toolbar.button_pressed, "the brush toolbar button is released")
	)
	step("When the agent selects the eyedropper", func():
		pass
	)
	var eyedropper_response := await _call("set_tool", {"tool": "eyedropper"})
	var eyedropper_data := _result_data(eyedropper_response)
	step("Then the paint plugin owns the eyedropper", func():
		expect(not _is_error(eyedropper_response), "set_tool succeeds for the eyedropper")
		expect(str(eyedropper_data.get("tool", "")) == "eyedropper", "the state reports the eyedropper")
		var paint := get_node_or_null("/root/PaintPlugin")
		expect(paint != null, "the paint plugin exists")
		if paint != null:
			var paint_settings: PaintToolSettings = paint.get("_settings")
			expect(paint_settings.tool == PaintToolSettings.Tools.EYEDROPPER, "the paint settings select the eyedropper")
	)


func _stroke() -> void:
	step("Given a red brush with a one-cell footprint", func():
		State.current_color = Color.RED
		State.undo_redo.clear_history()
	)
	await _call("set_tool", {"tool": "brush", "diameter": 1, "shape": "cube", "pixel_perfect": false})
	step("When the agent draws a two-cell stroke", func():
		pass
	)
	var response := await _call("stroke", {"points": [[0, 0, 0], [0, 0, 2]]})
	var data := _result_data(response)
	step("Then the cells are painted and one undo action is recorded", func():
		expect(not _is_error(response), "stroke succeeds")
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(0, 0, 0)), "the first center is painted")
		expect(frame.has(Vector3i(0, 0, 1)), "the path is connected")
		expect(frame.has(Vector3i(0, 0, 2)), "the last center is painted")
		expect(frame.get_color(Vector3i(0, 0, 1)).r == 1.0 and frame.get_color(Vector3i(0, 0, 1)).g == 0.0, "the cells use the current material")
		expect(State.undo_redo.get_history_count() == 1, "the whole stroke is one history action")
		expect(int(data.get("revision", -1)) >= 0, "the stroke reports a revision")
		expect(int(data.get("changed_chunks", 0)) >= 1, "the stroke reports the changed chunks")
		expect(data.get("changed_bounds") != null, "the stroke reports changed bounds")
	)
	step("When the agent draws with the eyedropper", func():
		pass
	)
	await _call("set_tool", {"tool": "eyedropper"})
	var refused := await _call("stroke", {"points": [[0, 0, 0]]})
	step("Then the stroke refuses the eyedropper", func():
		expect(_is_error(refused), "the eyedropper stroke reports an error")
		expect(_result_text(refused).contains("writes no cells"), "the error explains that the eyedropper samples only")
	)


func _fill() -> void:
	step("Given a blue floor and a green material", func():
		var frame := State.get_current_voxel_frame()
		for x in range(-1, 2):
			for z in range(-1, 2):
				frame.set_cell(Vector3i(x, 0, z), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
		State.current_color = Color.GREEN
		State.undo_redo.clear_history()
	)
	await _call("set_tool", {"tool": "fill", "connected": true})
	var response := await _call("fill", {"seed": [0, 0, 0]})
	var data := _result_data(response)
	step("Then the connected region uses the green material", func():
		expect(not _is_error(response), "fill succeeds")
		var frame := State.get_current_voxel_frame()
		var green := 0
		for x in range(-1, 2):
			for z in range(-1, 2):
				var color := frame.get_color(Vector3i(x, 0, z))
				if color.g == 1.0 and color.r == 0.0:
					green += 1
		expect(green == 9, "the nine connected cells are green")
		expect(State.undo_redo.get_history_count() == 1, "the fill is one history action")
		expect(int(data.get("revision", -1)) >= 0, "the fill reports a revision")
		expect(int(data.get("changed_chunks", 0)) >= 1, "the fill reports the changed chunks")
		expect(data.get("changed_bounds") != null, "the fill reports changed bounds")
	)


func _fill_matching() -> void:
	step("Given two separate red cells and a blue material", func():
		State.set_material(VoxelFrame.material(Color.BLUE))
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		State.undo_redo.clear_history()
	)
	await _call("set_tool", {"tool": "fill", "connected": false})
	var response := await _call("fill", {"seed": [0, 0, 0]})
	step("Then every matching cell changes and the gap stays empty", func():
		expect(not _is_error(response), "the matching fill succeeds: %s" % _result_text(response))
		var frame := State.get_current_voxel_frame()
		expect(frame.get_color(Vector3i(0, 0, 0)).is_equal_approx(Color.BLUE), "the seed cell is blue")
		expect(frame.get_color(Vector3i(4, 0, 0)).is_equal_approx(Color.BLUE), "the separate red cell is blue")
		expect(not frame.has(Vector3i(2, 0, 0)), "the gap stays empty")
		expect(State.undo_redo.get_history_count() == 1, "the remap is one history action")
	)
	await _call("set_tool", {"tool": "fill", "connected": true})


func _build_shape() -> void:
	step("Given an empty frame", func():
		State.undo_redo.clear_history()
	)
	var before: int = int(server.get("_revision"))
	var response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [1.5, 1.5, 1.5]}],
	})
	var data := _result_data(response)
	step("Then the box is written and reported", func():
		expect(not _is_error(response), "build_shape succeeds: %s" % _result_text(response))
		expect(int(data.get("applied", 0)) == 27, "the box writes 27 cells")
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i.ZERO), "the center cell exists")
		expect(frame.has(Vector3i(1, 1, 1)), "the corner cell exists")
		var bounds: Dictionary = data.get("bounds", {})
		expect(bounds.has("min") and bounds.has("max"), "the result carries bounds")
		expect(int(data.get("revision", -1)) > before, "the revision advances")
		expect(State.undo_redo.get_history_count() == 1, "the build is one history action")
	)
	step("Then one undo restores the empty frame", func():
		State.undo_redo.undo()
		expect(State.get_current_voxel_frame().count() == 0, "one undo removes the box")
	)


func _build_shape_batch() -> void:
	var response := await _call("build_shape", {
		"primitives": [
			{"kind": "ellipsoid", "center": [-3, 0, 0], "radii": [1, 1, 1]},
			{"kind": "ellipsoid", "center": [3, 0, 0], "radii": [1, 1, 1]},
		],
		"smooth": 1,
	})
	var data := _result_data(response)
	step("Then both primitives are one history action", func():
		expect(not _is_error(response), "the batch succeeds: %s" % _result_text(response))
		expect(int(data.get("applied", 0)) == 14, "the batch writes both shapes")
		expect(State.undo_redo.get_history_count() == 1, "the batch is one history action")
		State.undo_redo.undo()
		expect(State.get_current_voxel_frame().count() == 0, "one undo removes the batch")
	)


func _build_shape_ops() -> void:
	step("Given a seven-cell block", func():
		pass
	)
	await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [3.5, 3.5, 3.5]}],
	})
	State.undo_redo.clear_history()
	var subtract_response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [0.5, 0.5, 0.5]}],
		"op": "subtract",
	})
	var subtract_data := _result_data(subtract_response)
	step("Then subtract removes the center cell", func():
		expect(not _is_error(subtract_response), "the subtract succeeds: %s" % _result_text(subtract_response))
		expect(int(subtract_data.get("applied", 0)) == 1, "the subtract reports one cell")
		expect(not State.get_current_voxel_frame().has(Vector3i.ZERO), "the center is empty")
		expect(State.get_current_voxel_frame().has(Vector3i(3, 0, 0)), "the outer cell stays")
		expect(State.undo_redo.get_history_count() == 1, "the subtract is one history action")
		State.undo_redo.undo()
	)
	State.undo_redo.clear_history()
	var intersect_response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [0.5, 0.5, 0.5]}],
		"op": "intersect",
	})
	var intersect_data := _result_data(intersect_response)
	step("Then intersect keeps only the inside cell", func():
		expect(not _is_error(intersect_response), "the intersect succeeds: %s" % _result_text(intersect_response))
		expect(int(intersect_data.get("applied", 0)) == 342, "the intersect erases the other cells")
		expect(State.get_current_voxel_frame().count() == 1, "one cell remains")
		expect(State.get_current_voxel_frame().has(Vector3i.ZERO), "the remaining cell is the center")
		State.undo_redo.undo()
		expect(State.get_current_voxel_frame().count() == 343, "one undo restores the block")
	)
	State.document = VoxelDocument.new()
	State.undo_redo.clear_history()
	var noop_response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [1, 1, 1]}],
		"op": "subtract",
	})
	var noop_data := _result_data(noop_response)
	step("Then a no-op subtract creates no history action", func():
		expect(not _is_error(noop_response), "the no-op subtract succeeds")
		expect(int(noop_data.get("applied", -1)) == 0, "the no-op reports zero cells")
		expect(not State.undo_redo.has_undo(), "the no-op creates no history")
	)


func _build_shape_validation() -> void:
	var negative := await _call("build_shape", {
		"primitives": [{"kind": "cone", "a": [0, 0, 0], "b": [0, 4, 0], "r1": -1, "r2": 1}],
	})
	step("Then a negative radius is refused", func():
		expect(_is_error(negative), "the negative radius reports an error")
	)
	var zero := await _call("build_shape", {
		"primitives": [{"kind": "cone", "a": [0, 0, 0], "b": [0, 4, 0], "r1": 0, "r2": 0}],
	})
	step("Then two zero radii are refused", func():
		expect(_is_error(zero), "the zero radii report an error")
	)
	var warning := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [0.75, 0.75, 0.75]}],
		"step": 2,
	})
	var warning_data := _result_data(warning)
	step("Then a small feature returns a warning", func():
		expect(not _is_error(warning), "the coarse build succeeds")
		var warnings: Array = warning_data.get("warnings", [])
		var found := false
		for value in warnings:
			if str(value).contains("below"):
				found = true
		expect(found, "the warning names the small radius")
	)


func _build_shape_material() -> void:
	await _call("set_palette", {"materials": [{"color": "#ff0000"}]})
	State.undo_redo.clear_history()
	var response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [0.5, 0.5, 0.5]}],
		"material": 0,
		"label": "Red Box",
	})
	step("Then the palette material is used and the label is saved", func():
		expect(not _is_error(response), "the material build succeeds: %s" % _result_text(response))
		expect(State.get_current_voxel_frame().get_color(Vector3i.ZERO).is_equal_approx(Color.RED), "the cell is red")
		expect(State.undo_redo.get_action_name(State.undo_redo.get_current_action()) == "Red Box", "the history action uses the label")
	)


func _build_shape_existing() -> void:
	step("Given a blue wall", func():
		State.set_material(VoxelFrame.material(Color.BLUE))
	)
	await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 2, 0], "half_size": [0.5, 2.5, 2.5]}],
	})
	step("When a red smooth box is placed one cell away", func():
		State.set_material(VoxelFrame.material(Color.RED))
		State.undo_redo.clear_history()
	)
	var response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [4, 2, 0], "half_size": [2.5, 2.5, 2.5]}],
		"smooth": 3,
	})
	step("Then the gap is filled and the wall keeps its material", func():
		expect(not _is_error(response), "the existing blend succeeds: %s" % _result_text(response))
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(1, 2, 0)), "the gap cell is filled")
		expect(frame.get_color(Vector3i(1, 2, 0)).is_equal_approx(Color.RED), "the gap uses the new material")
		expect(frame.get_color(Vector3i(0, 2, 0)).is_equal_approx(Color.BLUE), "the wall keeps its material")
		expect(State.undo_redo.get_history_count() == 1, "the blend is one history action")
		State.undo_redo.undo()
		expect(frame.count() == 25, "one undo restores the wall")
	)


func _build_shape_roundness() -> void:
	var response := await _call("build_shape", {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [2, 2, 2], "roundness": 1}],
	})
	step("Then the rounded box is a sphere", func():
		expect(not _is_error(response), "the round box succeeds: %s" % _result_text(response))
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(1, 1, 1)), "the sphere body exists")
		expect(not frame.has(Vector3i(2, 2, 2)), "the sharp box corner is gone")
	)


func _build_shape_rotation() -> void:
	step("Given an empty frame and a bar rotated a quarter turn around Y", func():
		State.undo_redo.clear_history()
	)
	var response := await _call("build_shape", {
		"primitives": [{
			"kind": "box",
			"center": [0, 0, 0],
			"half_size": [2.5, 0.5, 0.5],
			"rotation": [0, 90, 0],
		}],
	})
	var data := _result_data(response)
	step("Then the bar lies along Z", func():
		expect(not _is_error(response), "build_shape succeeds: %s" % _result_text(response))
		expect(int(data.get("applied", 0)) == 5, "the rotated bar writes 5 cells")
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(0, 0, 2)), "the far z cell exists")
		expect(not frame.has(Vector3i(2, 0, 0)), "the far x cell is gone")
		var bounds: Dictionary = data.get("bounds", {})
		expect(int(bounds.get("max", [0, 0, 0])[2]) == 2, "the z bound covers the bar")
	)
	step("Then a bad rotation is refused", func():
		var bad := await _call("build_shape", {
			"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [1, 1, 1], "rotation": [0, 90]}],
		})
		expect(_is_error(bad), "a short rotation reports an error")
	)
	State.undo_redo.undo()


func _build_shape_parity() -> void:
	var request := {
		"primitives": [{"kind": "box", "center": [0, 0, 0], "half_size": [1.5, 1.5, 1.5]}],
	}
	await _call("build_shape", request)
	var mcp_cells := State.get_current_voxel_frame().storage_data()
	State.undo_redo.undo()
	State.undo_redo.clear_history()
	var direct := _shape_request({"kind": PrimitiveField.KIND_BOX, "center": Vector3.ZERO, "half_size": Vector3(1.5, 1.5, 1.5)})
	var primitive_plugin: Node = get_node_or_null("/root/PrimitivePlugin")
	await primitive_plugin.build_shape(direct)
	step("Then the MCP path and the plugin path match exactly", func():
		expect(State.get_current_voxel_frame().storage_data() == mcp_cells, "both paths write the same cells")
		expect(State.undo_redo.get_history_count() == 1, "the direct path is one history action")
	)


func _shape_request(primitive: Dictionary, op := PrimitiveField.OP_ADD) -> Dictionary:
	return {
		"primitives": [primitive],
		"op": op,
		"smooth": 0.0,
		"shell": 0.0,
		"step": 1,
		"material": State.current_material.duplicate(),
	}


func _write() -> void:
	step("Given a blue material", func():
		State.current_color = Color.BLUE
		State.undo_redo.clear_history()
	)
	var box_response := await _call("write_cells", {"boxes": [[-1, 0, -1, 1, 0, 1]]})
	var box_data := _result_data(box_response)
	step("Then a box writes every cell as one action", func():
		expect(not _is_error(box_response), "the box write succeeds")
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(-1, 0, -1)), "the box start is written")
		expect(frame.has(Vector3i(0, 0, 0)), "the box center is written")
		expect(frame.has(Vector3i(1, 0, 1)), "the box end is written")
		expect(int(box_data.get("applied", 0)) == 9, "the box writes nine cells")
		expect(not box_data.has("ok"), "the result has no ok echo")
		expect(State.undo_redo.get_history_count() == 1, "the box is one history action")
	)
	var run_response := await _call("write_cells", {"runs": [[2, 4, 0, 0]]})
	step("Then a run writes its x span", func():
		expect(not _is_error(run_response), "the run write succeeds")
		var frame := State.get_current_voxel_frame()
		expect(frame.has(Vector3i(2, 0, 0)), "the run start is written")
		expect(frame.has(Vector3i(4, 0, 0)), "the run end is written")
	)
	var layer_response := await _call("write_cells", {"materials": [{"color": "#00ff00"}], "cells": [[0, 0, 0, 0]]})
	step("Then a later cell call layers over the box", func():
		expect(not _is_error(layer_response), "the layer write succeeds")
		var frame := State.get_current_voxel_frame()
		expect(frame.get_color(Vector3i.ZERO).is_equal_approx(Color("#00ff00")), "the later cell wins")
		expect(frame.get_color(Vector3i(1, 0, 1)).is_equal_approx(Color.BLUE), "the rest of the box stays blue")
	)
	var erase_response := await _call("write_cells", {"boxes": [[-1, 0, -1, -1, 0, -1]], "erase": true})
	step("Then a box can erase", func():
		expect(not _is_error(erase_response), "the erase write succeeds")
		var frame := State.get_current_voxel_frame()
		expect(not frame.has(Vector3i(-1, 0, -1)), "the erased cell is gone")
		expect(frame.has(Vector3i(0, 0, 0)), "the other box cells stay")
	)
	var invalid_response := await _call("write_cells", {"boxes": [[1, 0, 0, 0, 0, 0]]})
	step("Then an invalid box writes nothing", func():
		expect(_is_error(invalid_response), "the invalid box reports an error")
	)
	var mixed_response := await _call("write_cells", {"cells": [[5, 0, 0]], "boxes": [[5, 0, 0, 5, 0, 0]]})
	step("Then two shape forms in one call are refused", func():
		expect(_is_error(mixed_response), "the mixed write reports an error")
		expect(_result_text(mixed_response).contains("Provide one of"), "the error names the one-form rule")
		expect(not State.get_current_voxel_frame().has(Vector3i(5, 0, 0)), "the mixed write writes nothing")
	)
	var far_response := await _call("write_cells", {"boxes": [[1100000, 0, 0, 1100001, 0, 0]]})
	step("Then a box outside the cell range is refused", func():
		expect(_is_error(far_response), "the far box reports an error")
	)
	var wide_response := await _call("write_cells", {"boxes": [[0, 0, 0, 70000, 0, 0]]})
	step("Then a box above the cell cap is refused", func():
		expect(_is_error(wide_response), "the wide box reports an error")
	)
	var far_run := await _call("write_cells", {"runs": [[-7000000000000000000, 7000000000000000000, 0, 0]]})
	step("Then a run outside the cell range is refused", func():
		expect(_is_error(far_run), "the far run reports an error")
	)


func _write_materials() -> void:
	step("Given a black current material", func():
		State.set_material(VoxelFrame.material(Color.BLACK))
		State.undo_redo.clear_history()
	)
	var response := await _call("write_cells", {
		"materials": [{"color": "#ff0000"}, {"color": "#0000ff"}],
		"boxes": [[-1, 0, -1, 1, 0, 1, 0], [3, 0, -1, 5, 0, 1, 1]],
		"label": "Two colors",
	})
	var data := _result_data(response)
	step("Then each box uses its material in one action", func():
		expect(not _is_error(response), "the material write succeeds")
		var frame := State.get_current_voxel_frame()
		var red := frame.get_color(Vector3i(0, 0, 0))
		var blue := frame.get_color(Vector3i(4, 0, 0))
		expect(red.r == 1.0 and red.g == 0.0 and red.b == 0.0, "the first box is red")
		expect(blue.b == 1.0 and blue.r == 0.0 and blue.g == 0.0, "the second box is blue")
		expect(State.current_material == VoxelFrame.material(Color.BLACK), "the current material is unchanged")
		expect(State.undo_redo.get_history_count() == 1, "the write is one history action")
		expect(State.undo_redo.get_action_name(State.undo_redo.get_current_action()) == "Two colors", "the action uses the label")
		expect(int(data.get("applied", 0)) == 18, "the write reports 18 cells")
	)
	var invalid := await _call("write_cells", {"materials": [{"color": "#ff0000"}], "cells": [[0, 0, 0, 2]]})
	step("Then an unknown material index is refused", func():
		expect(_is_error(invalid), "the unknown index reports an error")
	)
	var missing := await _call("write_cells", {"cells": [[0, 0, 0, 0]]})
	step("Then a material index without a table is refused", func():
		expect(_is_error(missing), "the missing table reports an error")
	)
	await _call("set_palette", {"materials": [{"color": "#ff0000"}, {"color": "#0000ff"}]})
	var palette_write := await _call("write_cells", {"cells": [[0, 0, 0, 1]]})
	step("Then a shape index names the palette without a table", func():
		expect(not _is_error(palette_write), "the palette index write succeeds: %s" % _result_text(palette_write))
		var color := State.get_current_voxel_frame().get_color(Vector3i(0, 0, 0))
		expect(color.is_equal_approx(Color("#0000ff")), "the cell uses palette entry 1")
	)


func _write_frames() -> void:
	step("Given three empty frames", func():
		State.add_frame()
		State.add_frame()
		State.current_frame = 0
		State.undo_redo.clear_history()
	)
	var response := await _call("write_cells", {
		"frames": [0, 1, 2],
		"materials": [{"color": "#00ff00"}],
		"boxes": [[0, 0, 0, 1, 0, 1, 0]],
		"label": "Three frames",
	})
	var data := _result_data(response)
	step("Then every frame holds the cells in one action", func():
		expect(not _is_error(response), "the multi-frame write succeeds")
		for index in 3:
			var frame := State.get_voxel_frame(index)
			expect(frame.has(Vector3i(0, 0, 0)) and frame.has(Vector3i(1, 0, 1)), "frame %d holds the cells" % index)
			var color := frame.get_color(Vector3i(0, 0, 0))
			expect(color.g == 1.0 and color.r == 0.0, "frame %d uses the green material" % index)
		expect(State.current_frame == 0, "the current frame stays the same")
		expect(State.undo_redo.get_history_count() == 1, "three frames are one history action")
		expect(State.undo_redo.get_action_name(State.undo_redo.get_current_action()) == "Three frames", "the action uses the label")
		expect(int(data.get("applied", 0)) == 12, "the write reports 12 cells across frames")
		var frames: Array = data.get("frames", [])
		expect(frames.size() == 3, "the response lists three frames")
	)
	step("When the action is undone", func():
		State.undo()
	)
	step("Then every frame is empty", func():
		for index in 3:
			expect(State.get_voxel_frame(index).count() == 0, "frame %d is empty" % index)
	)


func _selection() -> void:
	step("Given an empty document with no selection", func():
		State.clear_selection()
		State.undo_redo.clear_history()
	)
	var empty_response := await _call("get_state", {})
	var empty_data := _result_data(empty_response)
	step("Then the state reports no selection", func():
		expect(not _is_error(empty_response), "get_state succeeds")
		expect(int(empty_data.get("selection", -1)) == 0, "the state reports no selected cells")
		expect(empty_data.get("selection_bounds", "missing") == null, "the selection bounds are null")
	)
	var box_response := await _call("set_selection", {"boxes": [[0, 0, 0, 2, 2, 2]]})
	var box_data := _result_data(box_response)
	step("When the agent selects a box", func():
		expect(not _is_error(box_response), "set_selection succeeds")
		expect(int(box_data.get("count", 0)) == 27, "the box selects twenty-seven cells")
		expect(State.selection.count() == 27, "the shared selection holds the box")
		var bounds: Dictionary = box_data.get("bounds", {})
		var min_cell: Array = bounds.get("min", [])
		var max_cell: Array = bounds.get("max", [])
		expect(min_cell.size() == 3 and int(min_cell[0]) == 0 and int(min_cell[1]) == 0 and int(min_cell[2]) == 0, "the bounds start at the first corner")
		expect(max_cell.size() == 3 and int(max_cell[0]) == 2 and int(max_cell[1]) == 2 and int(max_cell[2]) == 2, "the bounds end at the second corner")
		expect(State.undo_redo.get_history_count() == 1, "the selection is one history action")
	)
	var state_response := await _call("get_state", {})
	var state_data := _result_data(state_response)
	step("Then the state reports the same selection", func():
		expect(int(state_data.get("selection", 0)) == 27, "the state reports twenty-seven cells")
		var bounds: Dictionary = state_data.get("selection_bounds", {})
		var min_cell: Array = bounds.get("min", [])
		var max_cell: Array = bounds.get("max", [])
		expect(min_cell.size() == 3 and int(min_cell[0]) == 0 and int(min_cell[1]) == 0 and int(min_cell[2]) == 0, "the state reports the selection start")
		expect(max_cell.size() == 3 and int(max_cell[0]) == 2 and int(max_cell[1]) == 2 and int(max_cell[2]) == 2, "the state reports the selection end")
	)
	var add_response := await _call("set_selection", {"cells": [[5, 5, 5]], "mode": "add"})
	var add_data := _result_data(add_response)
	step("When the agent adds one cell", func():
		expect(not _is_error(add_response), "the add succeeds")
		expect(int(add_data.get("count", 0)) == 28, "the selection holds twenty-eight cells")
		expect(State.selection.contains(Vector3i(5, 5, 5)), "the added cell is selected")
	)
	var subtract_response := await _call("set_selection", {"boxes": [[0, 0, 0, 0, 0, 0]], "mode": "subtract"})
	var subtract_data := _result_data(subtract_response)
	step("When the agent subtracts the first corner", func():
		expect(not _is_error(subtract_response), "the subtract succeeds")
		expect(int(subtract_data.get("count", 0)) == 27, "one cell leaves the selection")
		expect(not State.selection.contains(Vector3i(0, 0, 0)), "the subtracted cell is gone")
	)
	step("When the user undoes the subtract", func():
		State.undo()
	)
	step("Then the cell returns", func():
		expect(State.selection.count() == 28, "undo restores twenty-eight cells")
		expect(State.selection.contains(Vector3i(0, 0, 0)), "undo restores the subtracted cell")
	)
	step("When the user redoes the subtract", func():
		State.redo()
	)
	step("Then the cell leaves again", func():
		expect(State.selection.count() == 27, "redo removes the cell again")
	)
	var clear_response := await _call("set_selection", {"mode": "clear"})
	var clear_data := _result_data(clear_response)
	step("When the agent clears the selection", func():
		expect(not _is_error(clear_response), "the clear succeeds")
		expect(int(clear_data.get("count", -1)) == 0, "the selection is empty")
		expect(clear_data.get("bounds", "missing") == null, "the empty selection has no bounds")
		expect(State.selection.is_empty(), "the shared selection is empty")
	)
	step("When the user undoes the clear", func():
		State.undo()
	)
	step("Then the selection returns", func():
		expect(State.selection.count() == 27, "undo restores twenty-seven cells")
	)
	var invalid_response := await _call("set_selection", {"mode": "intersect", "cells": [[0, 0, 0]]})
	var missing_response := await _call("set_selection", {})
	step("Then an unknown mode and an empty shape are refused", func():
		expect(_is_error(invalid_response), "the unknown mode reports an error")
		expect(_is_error(missing_response), "the missing shape reports an error")
		expect(State.selection.count() == 27, "a refused call leaves the selection unchanged")
	)


func _read() -> void:
	step("Given a solid three-cell box", func():
		State.current_color = Color.BLUE
		State.undo_redo.clear_history()
	)
	await _call("write_cells", {"boxes": [[-1, -1, -1, 1, 1, 1]]})
	var response := await _call("get_cells", {"min": [-1, -1, -1], "max": [1, 1, 1], "max_cells": 100})
	var data := _result_data(response)
	step("Then the read returns x-runs", func():
		expect(not _is_error(response), "get_cells succeeds")
		expect(int(data.get("count", 0)) == 27, "the read reports 27 cells")
		expect(data.has("runs"), "the read carries runs")
		expect(not data.has("cells"), "the read does not carry cells")
		var runs: Array = data.get("runs", [])
		var total := 0
		for value in runs:
			var run: Array = value
			total += int(run[1]) - int(run[0]) + 1
		expect(total == 27, "the runs cover every cell")
		var materials: Array = data.get("materials", [])
		expect(materials.size() == 1, "the read carries one material")
	)
	var truncated_response := await _call("get_cells", {"min": [-1, -1, -1], "max": [1, 1, 1], "max_cells": 5})
	var truncated_data := _result_data(truncated_response)
	step("Then a capped read returns the next cell", func():
		expect(bool(truncated_data.get("truncated", false)), "the read is truncated")
		expect(truncated_data.has("next"), "the read names the next cell")
	)
	var exact_response := await _call("get_cells", {"min": [-1, -1, -1], "max": [1, 1, 1], "max_cells": 27})
	var exact_data := _result_data(exact_response)
	step("Then an exact cap is not truncated", func():
		expect(not bool(exact_data.get("truncated", true)), "the exact read is complete")
		expect(not exact_data.has("next"), "the exact read has no next cell")
	)
	var short_response := await _call("get_cells", {"min": [-1, -1, -1], "max": [1, 1, 1], "max_cells": 26})
	var short_data := _result_data(short_response)
	step("Then a short cap names the first missing cell", func():
		expect(bool(short_data.get("truncated", false)), "the short read is truncated")
		var next: Array = short_data.get("next", [])
		var is_last := next.size() == 3 and int(next[0]) == 1 and int(next[1]) == 1 and int(next[2]) == 1
		expect(is_last, "the next cell is the last cell of the box")
	)


func _budget() -> void:
	var response := await _call("get_state", {})
	var text := _result_text(response)
	var data := _result_data(response)
	step("Then the state is compact", func():
		expect(not _is_error(response), "get_state succeeds")
		expect(text.length() < 800, "the state stays under 800 characters")
		expect(not data.has("camera"), "the state omits the camera")
		expect(not data.has("activity"), "the state omits the activity")
		expect(data.has("document"), "the state carries the document")
		expect(data.has("active_tool"), "the state carries the active tool")
	)


func _scan_budget() -> void:
	step("Given two frames with two cells each", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.RED))
		State.add_frame()
		var second := State.get_current_voxel_frame()
		second.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.BLUE))
		second.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
	)
	step("When the scan budget fits one frame", func():
		var result: Dictionary = server._inspect_document({"frames": [0, 1], "islands": true, "materials": true}, 2)
		var data: Dictionary = result.get("structuredContent", {})
		var frames: Array = data.get("frames", [])
		expect(frames.size() == 2, "both frames are summarized")
		if frames.size() == 2:
			expect(not frames[0].has("scan_truncated"), "the first frame fits the budget")
			expect(frames[0].has("materials"), "the first frame carries materials")
			expect(bool(frames[1].get("scan_truncated", false)), "the second frame is truncated")
			expect(not frames[1].has("materials"), "the truncated frame omits materials")
	)


func _inspect() -> void:
	step("Given two red cells, a blue cell, and a far red cell", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(0, 1, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		frame.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var response := await _call("inspect_document", {"islands": true, "materials": true, "palette": true})
	var data := _result_data(response)
	step("Then the summary reports the frame, materials, and islands", func():
		expect(not _is_error(response), "inspect_document succeeds")
		expect(int(data.get("revision", -1)) >= 0, "the summary carries a revision")
		expect(data.get("document", {}).has("palette"), "the palette is included on request")
		var frames: Array = data.get("frames", [])
		expect(frames.size() == 1, "the current frame is summarized")
		if frames.size() == 1:
			var frame: Dictionary = frames[0]
			expect(int(frame.get("occupied", 0)) == 4, "the frame reports four cells")
			var bounds: Dictionary = frame.get("bounds", {})
			var min_bound: Array = bounds.get("min", [])
			var max_bound: Array = bounds.get("max", [])
			expect(min_bound.size() == 3 and int(min_bound[0]) == 0 and int(min_bound[1]) == 0 and int(min_bound[2]) == 0, "the bounds start at the origin")
			expect(max_bound.size() == 3 and int(max_bound[0]) == 4 and int(max_bound[1]) == 1 and int(max_bound[2]) == 0, "the bounds cover the far cell")
			var materials: Array = frame.get("materials", [])
			expect(materials.size() == 2, "the summary lists two materials")
			if not materials.is_empty():
				expect(materials[0].has("key"), "a material entry carries the key")
				expect(not materials[0].has("material"), "a material entry omits the duplicated material object")
			var islands: Array = frame.get("islands", [])
			expect(int(frame.get("island_count", 0)) == 3, "the material scan finds three islands")
			expect(islands.size() == 3, "the island list holds three entries")
			if not islands.is_empty():
				expect(int(islands[0].get("cells", 0)) == 2, "the largest island is the two-cell red run")
	)
	var default_response := await _call("inspect_document", {"islands": false, "materials": false})
	var default_data := _result_data(default_response)
	step("Then the default summary omits the palette", func():
		expect(not default_data.get("document", {}).has("palette"), "the palette is opt-in")
	)
	step("Given a second frame with one blue cell", func():
		State.add_frame()
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(5, 0, 0), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
	)
	var transition_response := await _call("inspect_document", {"frames": [0, 1], "transitions": true, "islands": false, "materials": false})
	var transition_data := _result_data(transition_response)
	step("Then the transition reports the added and removed cells", func():
		expect(not _is_error(transition_response), "the transition summary succeeds")
		var frames: Array = transition_data.get("frames", [])
		expect(frames.size() == 2, "the summary covers both frames")
		var transitions: Array = transition_data.get("transitions", [])
		expect(transitions.size() == 1, "one transition is returned")
		if transitions.size() == 1:
			var transition: Dictionary = transitions[0]
			expect(int(transition.get("added", 0)) == 1, "the second frame adds one cell")
			expect(int(transition.get("removed", 0)) == 4, "the second frame removes four cells")
	)


func _islands() -> void:
	step("Given adjacent red and blue cells and a far red cell", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.BLUE))
		frame.set_cell(Vector3i(5, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var material_response := await _call("inspect_document", {"group": "material"})
	var frame_response := await _call("inspect_document", {"group": "frame"})
	step("Then material grouping separates the colors and frame grouping merges them", func():
		var material_data := _result_data(material_response)
		var frame_data := _result_data(frame_response)
		expect(not _is_error(material_response), "material islands succeed")
		expect(not _is_error(frame_response), "frame islands succeed")
		expect(_island_count(material_data) == 3, "material grouping keeps three islands")
		expect(_island_count(frame_data) == 2, "frame grouping merges the touching cells")
		var islands: Array = _islands_of(frame_data)
		expect(islands.size() == 2, "frame grouping lists two islands")
		if not islands.is_empty():
			expect(int(islands[0].get("cells", 0)) == 2, "the merged island has two cells")
	)
	var box_response := await _call("inspect_document", {"group": "frame", "box": [0, 0, 0, 1, 0, 0]})
	var color_response := await _call("inspect_document", {"material": "#ff0000"})
	step("Then a box and a color filter each limit the island list", func():
		var box_data := _result_data(box_response)
		var color_data := _result_data(color_response)
		expect(not _is_error(box_response), "the box filter succeeds")
		expect(not _is_error(color_response), "the color filter succeeds")
		expect(_island_count(box_data) == 1, "the box drops the far island")
		var islands: Array = _islands_of(box_data)
		if not islands.is_empty():
			expect(int(islands[0].get("cells", 0)) == 2, "the box keeps the touching pair")
		expect(_island_count(color_data) == 2, "the color filter keeps the red islands")
	)


func _slice() -> void:
	step("Given a red floor row and a blue cell", func():
		var frame := State.get_current_voxel_frame()
		for x in 3:
			frame.set_cell(Vector3i(x, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(0, 0, 1), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
	)
	var response := await _call("get_slice", {"axis": "y", "layers": [0], "mode": "materials", "scale": 1})
	var data := _result_data(response)
	step("Then the slice has labeled rows and a legend", func():
		expect(not _is_error(response), "get_slice succeeds")
		expect(str(data.get("columns", "")) == "x", "the columns are x")
		expect(str(data.get("rows", "")) == "z", "the rows are z")
		var slices: Array = data.get("slices", [])
		expect(slices.size() == 1, "one layer is returned")
		if slices.size() == 1:
			var lines: Array = slices[0].get("lines", [])
			expect(lines.size() == 2, "the slice has two rows")
			if lines.size() == 2:
				expect(str(lines[0]) == "###", "the first row is the red floor")
				expect(str(lines[1]) == "+..", "the second row starts with the blue cell")
		var legend: Array = data.get("legend", [])
		expect(legend.size() == 2, "the legend lists two materials")
		if not legend.is_empty():
			expect(legend[0].has("key"), "a legend entry carries the key")
			expect(not legend[0].has("material"), "a legend entry omits the duplicated material object")
	)
	var height_response := await _call("get_slice", {"axis": "y", "mode": "height", "scale": 1})
	var height_data := _result_data(height_response)
	step("Then the height projection reports the top cell", func():
		expect(not _is_error(height_response), "the height projection succeeds")
		var values: Array = height_data.get("values", [])
		expect(values.size() == 2, "the projection has two rows")
		if not values.is_empty():
			var first_row: Array = values[0]
			var second_row: Array = values[1]
			expect(first_row.size() == 3 and int(first_row[0]) == 0 and int(first_row[1]) == 0 and int(first_row[2]) == 0, "the first row is at height zero")
			expect(second_row.size() == 3 and int(second_row[0]) == 0 and int(second_row[1]) == -1 and int(second_row[2]) == -1, "the second row only holds the blue column")
	)


func _map() -> void:
	step("Given cells in two 16-cell blocks", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(15, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(16, 0, 0), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
	)
	var response := await _call("get_map", {"cell_size": 16})
	var data := _result_data(response)
	step("Then two blocks hold the cells", func():
		expect(not _is_error(response), "get_map succeeds")
		var blocks: Array = data.get("blocks", [])
		expect(int(data.get("block_count", 0)) == 2, "two blocks are non-empty")
		expect(blocks.size() == 2, "two blocks are listed")
		if blocks.size() == 2:
			expect(int(blocks[0][3]) == 2, "the first block holds two cells")
			expect(int(blocks[1][3]) == 1, "the second block holds one cell")
	)


func _chunk_map_fallback() -> void:
	step("Given two cells in different chunks", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(16, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var response: Variant = server.call("_chunk_map", State.get_current_voxel_frame(), 0, Vector3i(-1, -1, -1), Vector3i(20, 20, 20), 512)
	step("Then the fallback lists chunk blocks", func():
		expect(response is Dictionary, "the fallback returns a tool result")
		if response is Dictionary:
			var result: Dictionary = response
			var content: Array = result.get("content", [])
			var data: Variant = null
			if not content.is_empty():
				var entry: Dictionary = content[0]
				data = JSON.parse_string(str(entry.get("text", "")))
			expect(data is Dictionary, "the fallback returns JSON")
			if data is Dictionary:
				expect(bool(data.get("chunk_aligned", false)), "the map is chunk aligned")
				expect(int(data.get("cell_size", 0)) == 16, "the chunk size is 16")
				expect(int(data.get("block_count", 0)) == 2, "two chunks are listed")
				var blocks: Array = data.get("blocks", [])
				expect(blocks.size() == 2, "two blocks are returned")
				if blocks.size() == 2:
					expect(int(blocks[0][3]) == 1 and int(blocks[1][3]) == 1, "each chunk holds one cell")
	)


func _changes() -> void:
	var write_response := await _call("write_cells", {"cells": [[0, 0, 0], [1, 0, 0]]})
	var write_data := _result_data(write_response)
	var revision := int(write_data.get("revision", -1))
	step("When the agent writes two cells", func():
		expect(not _is_error(write_response), "write_cells succeeds")
		expect(revision >= 0, "the write reports a revision")
		var changed_bounds: Dictionary = write_data.get("changed_bounds", {})
		var min_bound: Array = changed_bounds.get("min", [])
		var max_bound: Array = changed_bounds.get("max", [])
		expect(min_bound.size() == 3 and int(min_bound[0]) == 0 and int(min_bound[1]) == 0 and int(min_bound[2]) == 0, "the write reports its start bounds")
		expect(max_bound.size() == 3 and int(max_bound[0]) == 1 and int(max_bound[1]) == 0 and int(max_bound[2]) == 0, "the write reports its end bounds")
	)
	var second_response := await _call("write_cells", {"cells": [[5, 0, 0]]})
	var second_data := _result_data(second_response)
	var changes_response := await _call("get_changes", {"since": revision})
	var changes_data := _result_data(changes_response)
	step("Then get_changes returns only the later cell", func():
		expect(not _is_error(changes_response), "get_changes succeeds")
		expect(not bool(changes_data.get("full_refresh", true)), "the delta is available")
		expect(int(changes_data.get("count", 0)) == 1, "one cell changed")
		var changed: Array = _run_cells(changes_data.get("cells", []))
		expect(changed == [Vector3i(5, 0, 0)], "the delta names the new cell")
	)
	var none_response := await _call("get_changes", {"since": int(second_data.get("revision", -1))})
	var none_data := _result_data(none_response)
	step("Then a current revision has no changes", func():
		expect(int(none_data.get("count", -1)) == 0, "no cells changed after the last revision")
		expect(not bool(none_data.get("full_refresh", true)), "the current revision is not stale")
	)
	var stale_response := await _call("get_changes", {"since": 999999})
	var stale_data := _result_data(stale_response)
	step("Then an impossible revision asks for a full read", func():
		expect(bool(stale_data.get("full_refresh", false)), "the stale revision reports full_refresh")
	)
	var undone := State.undo()
	var undo_response := await _call("get_changes", {"since": int(second_data.get("revision", -1))})
	var undo_data := _result_data(undo_response)
	step("Then an undo asks for a full read", func():
		expect(undone, "the undo succeeds")
		expect(bool(undo_data.get("full_refresh", false)), "the undo reports full_refresh")
	)


func _cursor() -> void:
	var cells := []
	for z in 3:
		for y in 3:
			for x in 3:
				cells.append([x, y, z])
	var write_response := await _call("write_cells", {"cells": cells})
	expect(not _is_error(write_response), "the nine cells are written")
	var all_response := await _call("get_cells", {})
	var all_data := _result_data(all_response)
	expect(int(all_data.get("count", 0)) == 27, "the default read covers the frame")
	var collected := {}
	var cursor: Variant = null
	var pages := 0
	while pages < 20:
		var args := {"min": [0, 0, 0], "max": [2, 2, 2], "max_cells": 2}
		if cursor != null:
			args["cursor"] = cursor
		var response := await _call("get_cells", args)
		var data := _result_data(response)
		expect(not _is_error(response), "a page succeeds")
		for cell in _run_cells(data.get("runs", [])):
			collected[cell] = true
		if not bool(data.get("truncated", false)):
			break
		cursor = data.get("next", null)
		expect(cursor is Array, "a truncated page returns a cursor")
		pages += 1
	step("Then the cursor pages cover every cell once", func():
		expect(pages > 0, "the read used more than one page")
		expect(collected.size() == 27, "all 27 cells are read")
	)


func _run_cells(runs: Array) -> Array:
	var cells := []
	for run in runs:
		var x0: int = run[0]
		var x1: int = run[1]
		var y: int = run[2]
		var z: int = run[3]
		for x in range(x0, x1 + 1):
			cells.append(Vector3i(x, y, z))
	return cells


func _emission() -> void:
	var response := await _call("set_material", {"color": "#ff7a1a", "emission": "#ff7a1a", "metallic": 0.0, "roughness": 0.4})
	var data := _result_data(response)
	step("Then the material carries a glow", func():
		expect(not _is_error(response), "set_material succeeds")
		var material: Dictionary = data.get("material", {})
		expect(str(material.get("emission", "")) == "#ff7a1a", "the material reports its emission")
	)
	var write_response := await _call("write_cells", {"cells": [[0, 0, 0]]})
	step("Then a written cell keeps the emission", func():
		expect(not _is_error(write_response), "write_cells succeeds")
		var frame := State.get_current_voxel_frame()
		var emission := frame.get_emission(Vector3i.ZERO)
		expect(emission.r > 0.9 and emission.g > 0.4, "the cell glows orange")
	)
	var clear_response := await _call("set_material", {"color": "#00ff00"})
	var clear_data := _result_data(clear_response)
	step("Then a new color clears the glow", func():
		expect(not _is_error(clear_response), "the color change succeeds")
		var material: Dictionary = clear_data.get("material", {})
		expect(not material.has("emission"), "the material has no emission")
	)
	var invalid_response := await _call("set_material", {"color": [2.0, 0.0, 0.0]})
	step("Then an out-of-range material is refused", func():
		expect(_is_error(invalid_response), "the invalid material reports an error")
	)


func _save_open() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_save_test.lve")
	var png_path := ProjectSettings.globalize_path("user://mcp_save_test.lve.png")
	step("Given a red cell and a save path", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(1, 2, 3), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		State.document.edit_dirty = true
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(png_path)
	)
	var save_response := await _call("save_document", {"path": path, "copy": false})
	var save_data := _result_data(save_response)
	step("Then the document is written and the tab is marked saved", func():
		expect(not _is_error(save_response), "save_document succeeds")
		expect(FileAccess.file_exists(path), "the saved file exists")
		expect(str(save_data.get("path", "")) != "", "the save reports a path")
		expect(State.document.edit_save_path == path, "the save records the save path")
		expect(State.document.file_path == path, "the document records the file path")
		expect(not State.document.edit_dirty, "the save clears the unsaved mark")
	)
	var copy_path := ProjectSettings.globalize_path("user://mcp_copy_test.lve")
	step("Given the saved document is edited again", func():
		State.document.edit_dirty = true
		DirAccess.remove_absolute(copy_path)
	)
	var copy_response := await _call("save_document", {"path": copy_path})
	var copy_data := _result_data(copy_response)
	step("Then a copy save keeps the main path and unsaved mark", func():
		expect(not _is_error(copy_response), "the copy save succeeds")
		expect(FileAccess.file_exists(copy_path), "the copy file exists")
		expect(bool(copy_data.get("copy", false)), "the result reports a copy")
		expect(State.document.edit_save_path == path, "the main save path is unchanged")
		expect(State.document.edit_dirty, "the unsaved mark stays")
		DirAccess.remove_absolute(copy_path)
	)
	var open_response := await _call("open_document", {"path": path})
	step("Then the document opens in a new tab", func():
		expect(not _is_error(open_response), "open_document succeeds")
		expect(int(_result_data(open_response).get("frames", 0)) == 1, "the loaded document has one frame")
		expect(State.get_current_voxel_frame().has(Vector3i(1, 2, 3)), "the loaded document keeps the cell")
		expect(State.document.edit_save_path == path, "the open document records the save path")
		DirAccess.remove_absolute(path)
	)
	var png_response := await _call("save_document", {"path": png_path})
	step("Then a PNG document saves with a preview", func():
		expect(not _is_error(png_response), "the PNG save succeeds")
		expect(FileAccess.file_exists(png_path), "the PNG file exists")
	)
	var png_open := await _call("open_document", {"path": png_path})
	step("Then the PNG document opens", func():
		expect(not _is_error(png_open), "the PNG open succeeds")
		expect(int(_result_data(png_open).get("frames", 0)) == 1, "the PNG document has one frame")
		DirAccess.remove_absolute(png_path)
	)


func _new_tab() -> void:
	var before := State.tabs.size()
	var previous := State.document
	var response := await _call("new_document", {})
	step("Then the new document is active in its own tab", func():
		expect(not _is_error(response), "new_document succeeds")
		expect(State.tabs.size() == before + 1, "the tab count grows")
		expect(State.document != previous, "the active document changes")
		expect(int(_result_data(response).get("frames", 0)) == 1, "the new document has one frame")
	)


func _frames() -> void:
	var add_response: Dictionary = await _call("add_frame", {})
	var add_data := _result_data(add_response)
	step("Then an empty frame follows the first frame", func():
		expect(not _is_error(add_response), "add_frame succeeds")
		expect(int(add_data.get("frames", 0)) == 2, "the document holds two frames")
		expect(int(add_data.get("frame", -1)) == 1, "the new frame is current")
	)
	step("Given one cell in the new frame", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var duplicate_response: Dictionary = await _call("duplicate_frame", {})
	var duplicate_data := _result_data(duplicate_response)
	step("Then the duplicate copies the cell", func():
		expect(not _is_error(duplicate_response), "duplicate_frame succeeds")
		expect(int(duplicate_data.get("frames", 0)) == 3, "the document holds three frames")
		expect(State.get_current_voxel_frame().has(Vector3i.ZERO), "the duplicate keeps the cell")
	)
	var delay_response: Dictionary = await _call("set_frame_delay", {"frame": 1, "ms": 120})
	step("Then the frame delay is set", func():
		expect(not _is_error(delay_response), "set_frame_delay succeeds")
		expect(State.document.frames[1].delay_ms == 120, "the frame delay is 120 ms")
	)
	var loop_response: Dictionary = await _call("set_tag_loop", {"mode": "ping_pong", "repeats": 0})
	step("Then the active tag loops both ways", func():
		expect(not _is_error(loop_response), "set_tag_loop succeeds")
		var tag := State.get_tag(State.active_tag)
		expect(tag.loop_mode == AnimationTag.LoopMode.PING_PONG, "the tag uses ping-pong")
	)


func _document_settings() -> void:
	step("Given a document with flat normals", func():
		State.document.smooth_normals = false
		State.document.size = Vector3i.ZERO
		State.undo_redo.clear_history()
	)
	var response: Dictionary = await _call("set_document_settings", {"smooth_normals": true, "size": [8, 6, 4]})
	step("Then one call sets every document setting", func():
		expect(not _is_error(response), "set_document_settings succeeds")
		expect(State.document.smooth_normals, "smooth normals are on")
		expect(State.document.size == Vector3i(8, 6, 4), "the document size is 8 by 6 by 4")
		expect(State.undo_redo.get_history_count() == 1, "the settings are one undo action")
	)
	step("When the settings are undone", func():
		State.undo_redo.undo()
	)
	step("Then the previous settings return", func():
		expect(not State.document.smooth_normals, "flat normals return")
		expect(State.document.size == Vector3i.ZERO, "the infinite size returns")
	)
	var empty: Dictionary = await _call("set_document_settings", {})
	step("Then an empty request is refused", func():
		expect(_is_error(empty), "set_document_settings requires one field")
	)


func _edit_frames() -> void:
	var insert_response := await _call("add_frame", {"index": 0})
	var insert_data := _result_data(insert_response)
	step("When an empty frame is inserted at the start", func():
		expect(not _is_error(insert_response), "add_frame accepts an index")
		expect(int(insert_data.get("frames", 0)) == 2, "the document holds two frames")
		expect(int(insert_data.get("frame", -1)) == 0, "the inserted frame is current")
	)
	var move_response := await _call("move_frame", {"from": 0, "to": 1})
	var move_data := _result_data(move_response)
	step("When the frame moves to the end", func():
		expect(not _is_error(move_response), "move_frame succeeds")
		expect(int(move_data.get("frame", -1)) == 1, "the moved frame is current")
	)
	var add_response := await _call("add_frame", {})
	step("When another empty frame is added", func():
		expect(not _is_error(add_response), "add_frame succeeds without an index")
		expect(State.document.frames.size() == 3, "the document holds three frames")
	)
	var remove_response := await _call("remove_frame", {"frame": 1})
	var remove_data := _result_data(remove_response)
	step("When a middle frame is removed", func():
		expect(not _is_error(remove_response), "remove_frame succeeds")
		expect(int(remove_data.get("frames", 0)) == 2, "one frame is gone")
	)
	var last_remove := await _call("remove_frame", {"frame": 0})
	step("When the second frame is removed", func():
		expect(not _is_error(last_remove), "the second removal succeeds")
		expect(State.document.frames.size() == 1, "one frame remains")
	)
	var refused := await _call("remove_frame", {"frame": 0})
	step("Then the last frame cannot be removed", func():
		expect(_is_error(refused), "remove_frame refuses the last frame")
		expect(State.document.frames.size() == 1, "the document keeps one frame")
	)


func _batch_frames() -> void:
	var add_response := await _call("add_frame", {"count": 5})
	step("Then one call adds five frames", func():
		expect(not _is_error(add_response), "add_frame accepts count")
		expect(State.document.frames.size() == 6, "six frames exist")
		expect(State.undo_redo.get_history_count() == 1, "the block add is one undo action")
	)
	var delay_response := await _call("set_frame_delay", {"frames": [0, 1, 2, 3, 4, 5], "ms": 150})
	step("Then one call sets every delay", func():
		expect(not _is_error(delay_response), "set_frame_delay accepts frames")
		for index in 6:
			expect(State.document.frames[index].delay_ms == 150, "frame %d has 150 ms" % index)
		expect(State.undo_redo.get_history_count() == 2, "the delay batch is one undo action")
	)
	step("Given distinct delays", func():
		for index in 6:
			State.set_frame_delays([index], 100 + index)
		State.undo_redo.clear_history()
	)
	var move_response := await _call("move_frame", {"from": 0, "to": 4, "count": 2})
	var move_data := _result_data(move_response)
	step("Then the block moves as one action", func():
		expect(not _is_error(move_response), "move_frame accepts count")
		var delays := []
		for frame in State.document.frames:
			delays.append(frame.delay_ms)
		expect(delays == [102, 103, 104, 105, 100, 101], "the block lands at the end")
		expect(int(move_data.get("frames", 0)) == 6, "the frame count stays")
		expect(State.undo_redo.get_history_count() == 1, "the block move is one undo action")
	)
	var remove_response := await _call("remove_frame", {"frames": [0, 2]})
	step("Then several frames are removed as one action", func():
		expect(not _is_error(remove_response), "remove_frame accepts frames")
		expect(State.document.frames.size() == 4, "two frames are gone")
		var delays := []
		for frame in State.document.frames:
			delays.append(frame.delay_ms)
		expect(delays == [103, 105, 100, 101], "the remaining order is stable")
		expect(State.document.frames[State.current_frame].delay_ms == 105, "the current frame stays current after the removal")
		expect(State.undo_redo.get_history_count() == 2, "the removal batch is one undo action")
	)
	var insert_response := await _call("add_frame", {"count": 2, "index": 1})
	step("Then an inserted block becomes current", func():
		expect(not _is_error(insert_response), "add_frame inserts a block")
		expect(State.document.frames.size() == 6, "two frames are added")
		expect(State.current_frame == 2, "the last inserted frame is current")
	)


func _edit_tags() -> void:
	for index in range(2):
		await _call("add_frame", {})
	var add_response := await _call("add_tag", {"name": "Laugh", "from": 1, "to": 2, "mode": "ping_pong", "repeats": 0})
	var add_data := _result_data(add_response)
	step("When a two-frame tag is added", func():
		expect(not _is_error(add_response), "add_tag succeeds")
		expect(State.document.tags.size() == 2, "the document holds two tags")
		expect(State.active_tag == 1, "the new tag is active")
		expect(str(add_data.get("name", "")) == "Laugh", "the tag keeps its name")
		expect(int(add_data.get("from", -1)) == 1 and int(add_data.get("to", -1)) == 2, "the tag keeps its range")
		expect(State.get_tag(1).loop_mode == AnimationTag.LoopMode.PING_PONG, "the tag loops ping-pong")
	)
	var rename_response := await _call("rename_tag", {"tag": 1, "name": "Joy"})
	step("When the tag is renamed", func():
		expect(not _is_error(rename_response), "rename_tag succeeds")
		expect(State.get_tag(1).name == "Joy", "the tag name changes")
	)
	var range_response := await _call("set_tag_range", {"tag": 1, "from": 0, "to": 2})
	step("When the tag range is widened", func():
		expect(not _is_error(range_response), "set_tag_range succeeds")
		expect(State.get_tag(1).from == 0 and State.get_tag(1).to == 2, "the tag covers all frames")
	)
	var loop_response := await _call("set_tag_loop", {"tag": 1, "mode": "forward", "repeats": 2})
	step("When the tag loop changes", func():
		expect(not _is_error(loop_response), "set_tag_loop accepts a tag")
		expect(State.get_tag(1).loop_mode == AnimationTag.LoopMode.FORWARD, "the tag loops forward")
		expect(State.get_tag(1).repeats == 2, "the tag repeats twice")
	)
	var select_response := await _call("set_active_tag", {"tag": 0})
	step("When the first tag is selected", func():
		expect(not _is_error(select_response), "set_active_tag succeeds")
		expect(State.active_tag == 0, "the first tag is active")
	)
	var state_response := await _call("get_state", {})
	var state_data := _result_data(state_response)
	var tags: Array = state_data.get("tags", [])
	var names := []
	for entry in tags:
		if entry is Dictionary:
			names.append(str(entry.get("name", "")))
	step("Then the state lists both tags", func():
		expect(int(state_data.get("active_tag", -1)) == 0, "the state names the active tag")
		expect(names.has("Joy"), "the state lists the renamed tag")
		expect(int(tags.size()) == 2, "the state lists two tags")
	)
	var clear_response := await _call("set_active_tag", {"tag": -1})
	step("When the tag selection is cleared", func():
		expect(not _is_error(clear_response), "set_active_tag accepts -1")
		expect(State.active_tag == -1, "no tag is active")
	)
	await _call("set_active_tag", {"tag": 1})
	var remove_response := await _call("remove_tag", {"tag": 1})
	step("When the second tag is removed", func():
		expect(not _is_error(remove_response), "remove_tag succeeds")
		expect(State.document.tags.size() == 1, "one tag remains")
	)
	var refused := await _call("remove_tag", {"tag": 0})
	step("Then the last tag cannot be removed", func():
		expect(_is_error(refused), "remove_tag refuses the last tag")
		expect(State.document.tags.size() == 1, "the document keeps one tag")
	)


func _busy() -> void:
	var edit := State.begin_edit()
	step("Given an open user edit", func():
		expect(edit != null, "the user edit is open")
	)
	var response := await _call("stroke", {"points": [[0, 0, 0]]})
	step("Then the agent stroke is refused", func():
		expect(_is_error(response), "the agent stroke reports an error")
	)
	var new_response := await _call("new_document", {})
	step("Then a new document is refused", func():
		expect(_is_error(new_response), "new_document reports busy")
	)
	var open_response := await _call("open_document", {"path": ProjectSettings.globalize_path("res://splash.lve")})
	step("Then opening a document is refused", func():
		expect(_is_error(open_response), "open_document reports busy")
	)
	var save_response := await _call("save_document", {"path": ProjectSettings.globalize_path("user://mcp_busy_save.lve")})
	step("Then a save is refused", func():
		expect(_is_error(save_response), "save_document reports busy")
		expect(not FileAccess.file_exists(ProjectSettings.globalize_path("user://mcp_busy_save.lve")), "the busy save writes no file")
	)
	step("Then the user edit is cancelled", func():
		State.cancel_edit(edit)
	)


func _tcp() -> void:
	var port_value: Variant = server.call("local_port")
	var port: int = int(port_value) if port_value is int else 0
	step("Given the loopback server and a TCP client", func():
		peer = StreamPeerTCP.new()
		var error := peer.connect_to_host("127.0.0.1", port)
		expect(error == OK, "the client connects")
	)
	await _wait_connected()
	step("When the client initializes", func():
		expect(peer.get_status() == StreamPeerTCP.STATUS_CONNECTED, "the client is connected")
		_send_request({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}}})
	)
	var initialize_line := await _read_line()
	var initialize: Variant = JSON.parse_string(initialize_line)
	step("Then the server identifies itself", func():
		expect(initialize is Dictionary, "the initialize response is JSON")
		if initialize is Dictionary:
			var response: Dictionary = initialize
			var result: Dictionary = response.get("result", {})
			var info: Dictionary = result.get("serverInfo", {})
			expect(str(info.get("name", "")) == "lve", "the server name is lve")
	)
	step("When the client lists the tools", func():
		_send_request({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})
	)
	var tools_line := await _read_line()
	var tools: Variant = JSON.parse_string(tools_line)
	step("Then the tool list holds the state and stroke tools", func():
		expect(tools is Dictionary, "the tools response is JSON")
		if tools is Dictionary:
			var response: Dictionary = tools
			var result: Dictionary = response.get("result", {})
			var entries: Array = result.get("tools", [])
			var names := []
			for entry in entries:
				if entry is Dictionary:
					names.append(str(entry.get("name", "")))
			expect(names.has("get_state"), "get_state is listed")
			expect(names.has("stroke"), "stroke is listed")
	)


func _http() -> void:
	server.call("stop")
	var start_value: Variant = server.call("start", 0, true)
	var start_error: Error = start_value if start_value is int else ERR_UNAVAILABLE
	expect(start_error == OK, "the HTTP server starts")
	var port_value: Variant = server.call("local_port")
	var port: int = int(port_value) if port_value is int else 0
	var body := '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}'
	var response := await _http_post(port, "Content-Type: application/json\r\n", body)
	expect(response.begins_with("HTTP/1.1 200"), "the HTTP initialize returns 200")
	expect(response.contains("\"name\":\"lve\""), "the HTTP body identifies the server")
	var origin_response := await _http_post(port, "Origin: http://evil.example\r\nContent-Type: application/json\r\n", body)
	expect(origin_response.begins_with("HTTP/1.1 403"), "a browser origin is refused")
	var plain_response := await _http_post(port, "Content-Type: text/plain\r\n", body)
	expect(plain_response.begins_with("HTTP/1.1 415"), "a non-JSON content type is refused")
	var sse := StreamPeerTCP.new()
	sse.connect_to_host("127.0.0.1", port)
	await _wait_client(sse)
	sse.put_data("GET /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nAccept: text/event-stream\r\n\r\n".to_utf8_buffer())
	var sse_response := await _read_http(sse, true)
	expect(sse_response.contains("text/event-stream"), "the GET opens an SSE stream")
	sse.disconnect_from_host()


func _http_post(port: int, headers: String, body: String) -> String:
	var client := StreamPeerTCP.new()
	var connect_error := client.connect_to_host("127.0.0.1", port)
	expect(connect_error == OK, "the HTTP client connects")
	await _wait_client(client)
	var request := "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n%sContent-Length: %d\r\nConnection: close\r\n\r\n%s" % [headers, body.to_utf8_buffer().size(), body]
	client.put_data(request.to_utf8_buffer())
	var response := await _read_http(client)
	client.disconnect_from_host()
	return response


func _screenshot() -> void:
	var test_path := ProjectSettings.globalize_path("user://mcp_test_shot.png")
	var default_path := ProjectSettings.globalize_path("user://mcp_screenshot.png")
	var had_default := FileAccess.file_exists(default_path)
	var default_bytes := FileAccess.get_file_as_bytes(default_path) if had_default else PackedByteArray()
	step("Given one red cell in the current frame", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var response := await _call("screenshot", {"size": 64, "view": "isometric"})
	var data := _result_data(response)
	step("Then the default result saves a file without an image", func():
		expect(not _is_error(response), "the screenshot succeeds")
		var result: Dictionary = response.get("result", {})
		var content: Array = result.get("content", [])
		expect(content.size() == 1, "the default result holds one text entry")
		if content.size() == 1:
			var entry: Dictionary = content[0]
			expect(str(entry.get("type", "")) == "text", "the entry is text")
		expect(FileAccess.file_exists(str(data.get("path", ""))), "the screenshot file exists")
		expect(bool(data.get("orthographic", false)), "the default view is orthographic")
		expect(bool(data.get("environment", false)), "the default view uses the document environment")
		expect(bool(data.get("shadows", false)), "the default view casts shadows")
		expect(bool(data.get("shaded", false)), "the default view is shaded")
		expect(not bool(data.get("wireframe", true)), "the default view is not wireframe")
	)
	if had_default:
		var file := FileAccess.open(default_path, FileAccess.WRITE)
		if file != null:
			file.store_buffer(default_bytes)
	elif FileAccess.file_exists(default_path):
		DirAccess.remove_absolute(default_path)
	var options_response := await _call("screenshot", {
		"size": 64,
		"path": test_path,
		"orthographic": false,
		"environment": false,
		"shadows": false,
		"shaded": false,
		"wireframe": true,
	})
	var options_data := _result_data(options_response)
	step("Then every view option applies and is reported", func():
		expect(not _is_error(options_response), "the view option screenshot succeeds")
		expect(not bool(options_data.get("orthographic", true)), "perspective is reported")
		expect(not bool(options_data.get("environment", true)), "the fixed environment is reported")
		expect(not bool(options_data.get("shadows", true)), "shadows off is reported")
		expect(not bool(options_data.get("shaded", true)), "unshaded is reported")
		expect(bool(options_data.get("wireframe", false)), "wireframe is reported")
	)
	var inline_response := await _call("screenshot", {"size": 64, "path": test_path, "inline": true})
	step("Then inline true returns the image", func():
		expect(not _is_error(inline_response), "the inline screenshot succeeds")
		var result: Dictionary = inline_response.get("result", {})
		var content: Array = result.get("content", [])
		expect(content.size() >= 2, "the inline result holds an image and text")
		if content.size() >= 1:
			var image_entry: Dictionary = content[0]
			expect(str(image_entry.get("type", "")) == "image", "the first entry is an image")
			expect(str(image_entry.get("mimeType", "")) == "image/png", "the image is a PNG")
			expect(not str(image_entry.get("data", "")).is_empty(), "the image has data")
	)
	var current_focus := await _call("screenshot", {"view": "current", "focus": [0, 0, 0, 0, 0, 0]})
	step("Then focus with the current view is refused", func():
		expect(_is_error(current_focus), "the current view rejects focus")
	)
	step("Given a second frame with a blue cell", func():
		State.add_frame()
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(4, 4, 4), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
	)
	var views_response := await _call("screenshot", {"views": ["isometric", "front", "right", "top"], "size": 64, "path": test_path})
	var views_data := _result_data(views_response)
	step("Then the contact sheet holds four tiles", func():
		expect(not _is_error(views_response), "the contact sheet succeeds")
		expect(int(views_data.get("columns", 0)) == 2, "the contact sheet uses two columns")
		expect(int(views_data.get("rows", 0)) == 2, "the contact sheet uses two rows")
		expect(int(views_data.get("width", 0)) == 132, "the contact sheet width includes the gap")
		var views: Array = views_data.get("views", [])
		expect(views.size() == 4, "the contact sheet names four views")
	)
	var story_response := await _call("screenshot", {"frames": [0, 1], "view": "isometric", "size": 64, "path": test_path})
	var story_data := _result_data(story_response)
	step("Then the storyboard holds both frames", func():
		expect(not _is_error(story_response), "the storyboard succeeds")
		var frames: Array = story_data.get("frames", [])
		expect(frames.size() == 2, "the storyboard names two frames")
		expect(int(story_data.get("columns", 0)) == 2, "the storyboard uses two columns")
		expect(int(story_data.get("rows", 0)) == 1, "the storyboard uses one row")
	)
	var custom_path := ProjectSettings.globalize_path("user://mcp_shot_folder/custom.png")
	var custom_response := await _call("screenshot", {"size": 64, "path": custom_path})
	var custom_data := _result_data(custom_response)
	step("Then a custom path is used and its folder is created", func():
		expect(not _is_error(custom_response), "the custom path screenshot succeeds: %s" % _result_text(custom_response))
		expect(str(custom_data.get("path", "")).replace("\\", "/").ends_with("mcp_shot_folder/custom.png"), "the result names the custom path")
		expect(FileAccess.file_exists(custom_path), "the custom file exists")
		DirAccess.remove_absolute(custom_path)
		DirAccess.remove_absolute(custom_path.get_base_dir())
	)
	DirAccess.remove_absolute(test_path)


func _model_sheet() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_model_sheet.png")
	step("Given one red cell in frame 0 and the current frame at 1", func():
		State.get_current_voxel_frame().set_cell(Vector3i.ZERO, VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		State.add_frame()
		State.get_current_voxel_frame().set_cell(Vector3i(4, 4, 4), VoxelFrame.material(Color.BLUE))
		State.current_frame = 1
		DirAccess.remove_absolute(path)
	)
	var response := await _call("model_sheet", {"size": 64, "columns": 4, "path": path})
	var data := _result_data(response)
	step("Then the standard seven views fill a four by two sheet", func():
		expect(not _is_error(response), "model_sheet succeeds: %s" % _result_text(response))
		expect(int(data.get("frame", -1)) == 0, "the sheet uses frame 0, not the current frame")
		var views: Array = data.get("views", [])
		expect(views.size() == 7, "the sheet holds seven views")
		expect(views == ["front", "back", "left", "right", "top", "bottom", "isometric"], "the sheet uses the standard order")
		expect(int(data.get("columns", 0)) == 4, "the sheet uses four columns")
		expect(int(data.get("rows", 0)) == 2, "the sheet uses two rows")
		expect(str(data.get("path", "")).replace("\\", "/").ends_with("mcp_model_sheet.png"), "the result names the custom path")
		expect(FileAccess.file_exists(path), "the sheet exists")
		var image := Image.load_from_file(path)
		expect(image != null, "the sheet is a readable PNG")
		if image != null:
			expect(image.get_width() == 4 * 64 + 3 * 4, "the width matches four tiles")
			expect(image.get_height() == 2 * 64 + 4, "the height matches two tiles")
		DirAccess.remove_absolute(path)
	)


func _screenshot_clip() -> void:
	var test_path := ProjectSettings.globalize_path("user://mcp_test_clip.png")
	step("Given two separated red cells", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var response := await _call("screenshot", {"size": 64, "view": "front", "path": test_path, "clip": [-1, -1, -1, 1, 1, 1]})
	var data := _result_data(response)
	step("Then only the cells inside the clip box set the bounds", func():
		expect(not _is_error(response), "the clipped screenshot succeeds: %s" % _result_text(response))
		var bounds: Dictionary = data.get("bounds", {})
		var min_bound: Array = bounds.get("min", [])
		var max_bound: Array = bounds.get("max", [])
		var is_one_cell := min_bound.size() == 3 and max_bound.size() == 3
		expect(is_one_cell and int(min_bound[0]) == 0 and int(min_bound[1]) == 0 and int(min_bound[2]) == 0, "the bounds cover the clipped cell only")
		expect(is_one_cell and int(max_bound[0]) == 0 and int(max_bound[1]) == 0 and int(max_bound[2]) == 0, "the clipped bounds end at the cell")
		var clip: Array = data.get("clip", [])
		var echo_ok := clip.size() == 6 and int(clip[0]) == -1 and int(clip[1]) == -1 and int(clip[2]) == -1 and int(clip[3]) == 1 and int(clip[4]) == 1 and int(clip[5]) == 1
		expect(echo_ok, "the result echoes the clip")
	)
	var empty_response := await _call("screenshot", {"size": 64, "view": "front", "path": test_path, "clip": [10, 10, 10, 12, 12, 12]})
	step("Then an empty clip is refused", func():
		expect(_is_error(empty_response), "an empty clip reports an error")
	)
	DirAccess.remove_absolute(test_path)


func _wait_client(client: StreamPeerTCP) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while client.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		client.poll()
		await get_tree().process_frame
	client.poll()


func _read_http(client: StreamPeerTCP, headers_only := false) -> String:
	var buffer := PackedByteArray()
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		var text := buffer.get_string_from_utf8()
		var header_end := text.find("\r\n\r\n")
		if header_end >= 0:
			var length := _http_content_length(text.substr(0, header_end))
			if headers_only or text.length() >= header_end + 4 + length:
				return text
		var available := client.get_available_bytes()
		if available > 0:
			var result := client.get_partial_data(available)
			if result[0] == OK:
				buffer.append_array(result[1])
		client.poll()
		await get_tree().process_frame
	return buffer.get_string_from_utf8()


func _http_content_length(headers: String) -> int:
	for line in headers.split("\r\n"):
		var separator := line.find(":")
		if separator < 0:
			continue
		if line.substr(0, separator).strip_edges().to_lower() == "content-length":
			return maxi(0, int(line.substr(separator + 1).strip_edges()))
	return 0


func _wait_connected() -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while peer.get_status() == StreamPeerTCP.STATUS_CONNECTING and Time.get_ticks_msec() < deadline:
		peer.poll()
		await get_tree().process_frame
	peer.poll()


func _send_request(request: Dictionary) -> void:
	peer.put_data((JSON.stringify(request) + "\n").to_utf8_buffer())


func _read_line() -> String:
	var buffer := PackedByteArray()
	var deadline := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < deadline:
		var index := buffer.find(10)
		if index >= 0:
			return buffer.slice(0, index).get_string_from_utf8().strip_edges()
		var available := peer.get_available_bytes()
		if available > 0:
			var result := peer.get_partial_data(available)
			if result[0] == OK:
				buffer.append_array(result[1])
		peer.poll()
		await get_tree().process_frame
	return ""


func _schemas() -> void:
	var response: Variant = await server.call("_dispatch_request", {"id": 1, "method": "tools/list", "params": {}})
	var tools: Array = []
	if response is Dictionary:
		var result: Dictionary = (response as Dictionary).get("result", {})
		var list: Variant = result.get("tools", [])
		if list is Array:
			tools = list
	step("Then the tools that take a path declare it", func():
		var declared := {}
		for value in tools:
			var tool: Dictionary = value
			var schema_value: Variant = tool.get("inputSchema", {})
			var schema: Dictionary = schema_value if schema_value is Dictionary else {}
			var properties_value: Variant = schema.get("properties", {})
			var properties: Dictionary = properties_value if properties_value is Dictionary else {}
			declared[str(tool.get("name", ""))] = properties.has("path")
		for name in ["screenshot", "model_sheet", "save_document", "open_document", "export_model", "export_sprite_sheet", "export_gif"]:
			expect(bool(declared.get(name, false)), "%s declares path" % name)
	)
	step("Then every tool declares a root object output schema", func():
		expect(tools.size() >= 31, "the server lists every tool")
		var missing: PackedStringArray = []
		for value in tools:
			var tool: Dictionary = value
			var name := str(tool.get("name", ""))
			var schema_value: Variant = tool.get("outputSchema", null)
			if not (schema_value is Dictionary):
				missing.append(name)
				continue
			var schema: Dictionary = schema_value
			expect(str(schema.get("type", "")) == "object", "%s returns an object" % name)
		expect(missing.is_empty(), "every tool has an output schema. Missing: " + ", ".join(missing))
	)


func _structured() -> void:
	var response := await _call("get_state", {})
	var result_value: Variant = response.get("result", {})
	var result: Dictionary = result_value if result_value is Dictionary else {}
	step("Then the structured result mirrors the text result", func():
		expect(result.has("structuredContent"), "the result carries structured content")
		var structured: Variant = result.get("structuredContent", null)
		expect(structured is Dictionary, "the structured content is an object")
		expect(_result_text(response) == JSON.stringify(structured), "the structured content matches the text")
	)


func _stroke_bounds() -> void:
	await _call("set_tool", {"tool": "brush", "diameter": 1, "shape": "cube", "pixel_perfect": false})
	State.current_color = Color.RED
	State.undo_redo.clear_history()
	var response := await _call("stroke", {"points": [[33, 0, 0], [34, 0, 0]]})
	var data := _result_data(response)
	step("Then the bounds cover only the touched cells", func():
		expect(not _is_error(response), "the stroke succeeds")
		var bounds_value: Variant = data.get("changed_bounds", null)
		expect(bounds_value is Dictionary, "the stroke reports bounds")
		if bounds_value is Dictionary:
			var bounds: Dictionary = bounds_value
			var min_bound: Array = bounds.get("min", [])
			var max_bound: Array = bounds.get("max", [])
			var starts := min_bound.size() == 3 and int(min_bound[0]) == 33 and int(min_bound[1]) == 0 and int(min_bound[2]) == 0
			var ends := max_bound.size() == 3 and int(max_bound[0]) == 34 and int(max_bound[1]) == 0 and int(max_bound[2]) == 0
			expect(starts, "the bounds start at the first touched cell")
			expect(ends, "the bounds end at the last touched cell")
	)


func _palette() -> void:
	var response := await _call("inspect_document", {"palette": true})
	var data := _result_data(response)
	step("Then the palette is inside the document summary", func():
		expect(not _is_error(response), "inspect_document succeeds")
		var document: Dictionary = data.get("document", {})
		expect(document.has("palette"), "the document summary carries the palette")
		var palette: Array = document.get("palette", [])
		for value in palette:
			expect((value as Dictionary).has("material"), "a palette entry carries a material")
	)


func _export_settings() -> void:
	var response := await _call("get_export_settings", {})
	var data := _result_data(response)
	step("Then the settings name the sprite and model sections", func():
		expect(not _is_error(response), "get_export_settings succeeds")
		var sprite: Dictionary = data.get("sprite", {})
		var model: Dictionary = data.get("model", {})
		expect(sprite.has("view") and sprite.has("tile") and sprite.has("views"), "the sprite section carries the sheet settings")
		var tile: Array = sprite.get("tile", [])
		expect(tile.size() == 2, "the sprite section reports the tile as a pair")
		expect(sprite.has("normal"), "the sprite section carries the normal sheet choice")
		expect(sprite.has("specular"), "the sprite section carries the specular sheet choice")
		expect(sprite.has("specular_intensity"), "the sprite section carries the specular intensity")
		expect(model.has("center") and model.has("smooth_normals") and model.has("unlit"), "the model section carries the model settings")
		expect(model.has("textured"), "the model section carries the texture choice")
	)


func _export_sheet() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_export_sheet.png")
	var json_path := ProjectSettings.globalize_path("user://mcp_export_sheet.json")
	step("Given two frames and a clean output", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.RED))
		State.add_frame()
		State.get_current_voxel_frame().set_cell(Vector3i(0, 1, 0), VoxelFrame.material(Color.BLUE))
		State.document._bounds_dirty = true
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(json_path)
	)
	var response := await _call("export_sprite_sheet", {"path": path, "first_frame": 0, "last_frame": 1, "pixels_per_voxel": 4, "view": "front", "views": 2, "orthographic": true, "center": true, "metadata": true, "normal": true, "specular": true})
	var data := _result_data(response)
	step("Then the sheet uses the requested settings", func():
		expect(not _is_error(response), "export_sprite_sheet succeeds: %s" % _result_text(response))
		expect(FileAccess.file_exists(path), "the sheet exists")
		expect(FileAccess.file_exists(json_path), "the sidecar exists")
		var tile: Array = data.get("tile", [])
		expect(tile.size() == 2 and int(tile[0]) == 10 and int(tile[1]) == 10, "the sheet uses the derived 10 by 10 tile")
		expect(int(data.get("views", 0)) == 2, "the sheet uses the requested turntable")
		expect(str(data.get("view", "")) == "front", "the sheet uses the requested view")
		expect(int(data.get("frames", 0)) == 2, "the sheet uses the requested frames")
		var image := Image.load_from_file(path)
		expect(image != null, "the sheet is a readable PNG")
		if image != null:
			expect(image.get_width() == int(data.get("width", -1)), "the image width matches the response")
			expect(image.get_height() == int(data.get("height", -1)), "the image height matches the response")
		expect(bool(data.get("normal", false)), "the response reports the normal sheet")
		var normal_path := str(data.get("normal_path", ""))
		expect(FileAccess.file_exists(normal_path), "the normal sheet exists")
		expect(Image.load_from_file(normal_path) != null, "the normal sheet is a readable PNG")
		expect(bool(data.get("specular", false)), "the response reports the specular sheet")
		var specular_path := str(data.get("specular_path", ""))
		expect(FileAccess.file_exists(specular_path), "the specular sheet exists")
		expect(Image.load_from_file(specular_path) != null, "the specular sheet is a readable PNG")
		var metadata: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(json_path))
		expect(metadata.meta.lve.normal.image == normal_path.get_file(), "the sidecar names the normal sheet")
		expect(metadata.meta.lve.specular.image == specular_path.get_file(), "the sidecar names the specular sheet")
		expect(not metadata.meta.lve.specular.has("intensity"), "the sidecar keeps the sheet neutral")
	)


func _export_gif() -> void:
	var folder := ProjectSettings.globalize_path("user://mcp_gif_folder/nested")
	var path := folder.path_join("anim.gif")
	step("Given two frames with different delays and a missing folder", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.delay_ms = 100
		State.add_frame()
		State.get_current_voxel_frame().set_cell(Vector3i(0, 1, 0), VoxelFrame.material(Color.BLUE))
		State.document.frames[1].delay_ms = 150
		State.document._bounds_dirty = true
		State.is_playing = true
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(folder)
		expect(not DirAccess.dir_exists_absolute(folder), "the folder is missing")
	)
	var response := await _call("export_gif", {"path": path, "first_frame": 0, "last_frame": 1, "pixels_per_voxel": 4, "view": "front", "views": 1, "orthographic": true, "center": true})
	var data := _result_data(response)
	step("Then the GIF holds every frame, delay, and the folder", func():
		expect(not _is_error(response), "export_gif succeeds: %s" % _result_text(response))
		expect(DirAccess.dir_exists_absolute(folder), "the export creates the folder")
		expect(FileAccess.file_exists(path), "the GIF exists")
		var reader = GifReader.new()
		var bytes := FileAccess.get_file_as_bytes(path)
		expect(reader.read(bytes), "the GIF parses")
		expect(reader.frames.size() == 2, "the GIF holds two frames")
		expect(reader.width == 6 and reader.height == 10, "the GIF uses the derived 6 by 10 tile")
		expect(int(reader.frames[0].delay) == 10, "the first frame lasts 100 ms")
		expect(int(reader.frames[1].delay) == 15, "the second frame lasts 150 ms")
		expect(reader.loop_count == 0, "the GIF loops forever")
		expect(int(data.get("frames", 0)) == 2, "the response names two frames")
		var tile: Array = data.get("tile", [])
		expect(tile.size() == 2 and int(tile[0]) == 6 and int(tile[1]) == 10, "the response names the derived 6 by 10 tile")
		expect(State.document.edit_playing, "the export keeps the playback state")
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(folder)
		DirAccess.remove_absolute(folder.get_base_dir())
	)
	State.stop()


func _export_sprite_ranges() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_range_sheet.png")
	step("Given one cell and a clean output", func():
		State.get_current_voxel_frame().set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		DirAccess.remove_absolute(path)
	)
	var far := await _call("export_sprite_sheet", {"path": path, "pixels_per_voxel": 99})
	var flat := await _call("export_sprite_sheet", {"path": path, "ramp_steps": 0})
	var small := await _call("export_sprite_sheet", {"path": path, "palette_size": 1})
	var fractional := await _call("export_sprite_sheet", {"path": path, "pixels_per_voxel": 4.9})
	var over_strength := await _call("export_sprite_sheet", {"path": path, "dither_strength": 1.5})
	var inside := await _call("export_sprite_sheet", {"path": path, "pixels_per_voxel": 4, "ramp_steps": 4, "palette_size": 8})
	var empty_layout: Dictionary = plugin("ExportPlugin").sprite_layout({"first_frame": 4, "last_frame": 3})
	var zero_layout: Dictionary = plugin("ExportPlugin").sheet_layout_tiles(0, Vector2i(4, 6))
	step("Then the range checks match the catalog", func():
		expect(_is_error(far), "an oversized pixels_per_voxel is refused")
		expect(_is_error(flat), "a zero ramp_steps is refused")
		expect(_is_error(small), "a palette_size below two is refused")
		expect(_is_error(fractional), "a fractional pixels_per_voxel is refused")
		expect(_is_error(over_strength), "a dither_strength above one is refused")
		expect(not _is_error(inside), "the in-range values export: %s" % _result_text(inside))
		expect(FileAccess.file_exists(path), "the in-range export writes the sheet")
		var size: Vector2i = empty_layout.get("size", Vector2i(-1, -1))
		expect(size.x >= 0 and size.y >= 0, "an empty frame range keeps a non-negative size")
		expect(zero_layout.get("size") == Vector2i(4, 6) and (zero_layout.get("rects", []) as Array).is_empty(), "zero tiles keep the tile size and no rects")
	)
	DirAccess.remove_absolute(path)


func _export_projection() -> void:
	var ortho_path := ProjectSettings.globalize_path("user://mcp_ortho.png")
	var perspective_path := ProjectSettings.globalize_path("user://mcp_perspective.png")
	step("Given a model and two output paths", func():
		var frame := State.get_current_voxel_frame()
		frame.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(3, 0, 0), VoxelFrame.material(Color.RED))
		frame.set_cell(Vector3i(0, 3, 0), VoxelFrame.material(Color.BLUE))
		frame.set_cell(Vector3i(0, 0, 3), VoxelFrame.material(Color.GREEN))
		State.document._bounds_dirty = true
		DirAccess.remove_absolute(ortho_path)
		DirAccess.remove_absolute(perspective_path)
	)
	var ortho := await _call("export_sprite_sheet", {"path": ortho_path, "first_frame": 0, "last_frame": 0, "pixels_per_voxel": 4, "view": "current", "views": 2, "orthographic": true, "center": true})
	var perspective := await _call("export_sprite_sheet", {"path": perspective_path, "first_frame": 0, "last_frame": 0, "pixels_per_voxel": 4, "view": "current", "views": 2, "orthographic": false, "center": true})
	var ortho_data := _result_data(ortho)
	var perspective_data := _result_data(perspective)
	step("Then the projection changes the sheet", func():
		expect(not _is_error(ortho), "the orthographic export succeeds: %s" % _result_text(ortho))
		expect(not _is_error(perspective), "the perspective export succeeds: %s" % _result_text(perspective))
		expect(FileAccess.file_exists(ortho_path), "the orthographic sheet exists")
		expect(FileAccess.file_exists(perspective_path), "the perspective sheet exists")
		var ortho_size := Vector2i(int(ortho_data.get("width", 0)), int(ortho_data.get("height", 0)))
		var perspective_size := Vector2i(int(perspective_data.get("width", 0)), int(perspective_data.get("height", 0)))
		var ortho_bytes := FileAccess.get_file_as_bytes(ortho_path)
		var perspective_bytes := FileAccess.get_file_as_bytes(perspective_path)
		expect(ortho_size != perspective_size or ortho_bytes != perspective_bytes, "the projection changes the sheet")
	)
	DirAccess.remove_absolute(ortho_path)
	DirAccess.remove_absolute(perspective_path)


func _workspace() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_workspace_test.lve")
	var rig := camera_rig()
	var basis := [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
	step("Given a different editor camera and export setup", func():
		DirAccess.remove_absolute(path)
		State.document.edit_camera = {}
		State.document.lighting_settings = {}
		State.document.view_settings = {}
		State.document.export_settings = {}
	)
	var view_response := await _call("set_workspace", {"view": {"grid": true, "wireframe": false, "orthographic": false, "view_mode": 0, "environment_open": false}})
	step("Then an omitted section keeps its value", func():
		expect(not _is_error(view_response), "set_workspace succeeds with one section")
		expect(State.document.edit_camera.is_empty(), "the camera stays empty")
		expect(State.document.lighting_settings.is_empty(), "the lighting stays empty")
		expect(State.document.export_settings.is_empty(), "the export stays empty")
		expect(not State.document.edit_dirty, "the workspace change does not mark the document edited")
	)
	var response := await _call("set_workspace", {
		"camera": {"yaw": -0.6, "pitch": 0.3, "distance": 30.0, "initial_distance": 20.0, "target": [1.0, 2.0, 3.0], "fov": 60.0},
		"lighting": {"basis": basis, "color": "#ffcc00", "energy": 2.0, "ambient_color": "#203040", "ambient_energy": 0.5, "shadows": true, "shaded": false, "view_locked": false, "view_basis": basis},
		"view": {"grid": false, "wireframe": false, "orthographic": true, "view_mode": 0.0, "environment_open": false},
		"export": {"view": 2.0, "pixels_per_voxel": 3.0, "pixel_art": true, "ramp_steps": 4.0, "dither": false, "outline": true, "palette": false, "palette_size": 16.0, "views": 1.0, "turntable": false, "metadata": false, "normal": true, "specular": true, "specular_intensity": 0.5, "center": true, "sprite_center": true, "textured": false, "model_tag": -1.0, "sheet_tag": -1.0},
		"playing": true,
	})
	step("Then the document, the viewport, and the export tab hold the workspace", func():
		expect(not _is_error(response), "set_workspace succeeds: %s" % _result_text(response))
		var target: Vector3 = State.document.edit_camera.get("target", Vector3.ZERO)
		expect(target.is_equal_approx(Vector3(1.0, 2.0, 3.0)), "the camera target is set")
		expect(is_equal_approx(float(State.document.edit_camera.get("yaw", 0.0)), -0.6), "the camera yaw is set")
		expect(is_equal_approx(rig._yaw, -0.6), "the viewport camera uses the yaw")
		expect(is_equal_approx(rig._dist, 30.0), "the viewport camera uses the distance")
		expect(is_equal_approx(rig.fov, 60.0), "the viewport camera uses the field of view")
		var light: Color = State.document.lighting_settings.get("color", Color.WHITE)
		expect(Color(light.r, light.g, light.b, 1.0).is_equal_approx(Color("#ffcc00")), "the light color is stored")
		expect(is_equal_approx(light.a, 2.0), "the light energy is stored in the alpha")
		expect(not bool(State.document.lighting_settings.get("shaded", true)), "the shaded flag is stored")
		expect(bool(State.document.view_settings.get("orthographic", false)), "the view state is stored")
		expect(int(State.document.export_settings.get("view", -1)) == 2, "the export view is stored")
		expect(int(State.document.export_settings.get("pixels_per_voxel", 0)) == 3, "the pixels per voxel is stored")
		expect(int(State.document.export_settings.get("ramp_steps", 0)) == 4, "the shade steps are stored")
		expect(int(State.document.export_settings.get("palette_size", 0)) == 16, "the palette size is stored")
		expect(is_equal_approx(float(State.document.export_settings.get("views", 0.0)), 1.0), "the export views stay 1")
		expect(bool(State.document.export_settings.get("normal", false)), "the normal sheet choice is stored")
		expect(bool(State.document.export_settings.get("specular", false)), "the specular sheet choice is stored")
		expect(is_equal_approx(float(State.document.export_settings.get("specular_intensity", 0.0)), 0.5), "the specular intensity is stored")
		expect(not bool(State.document.export_settings.get("textured", true)), "the texture choice is stored")
		expect(State.document.edit_playing, "the document plays on open")
	)
	var plugin := get_node_or_null("/root/ExportPlugin")
	step("Then the export tab shows the saved settings", func():
		if plugin != null:
			var settings: Dictionary = plugin.call("current_export_settings")
			var sprite: Dictionary = settings.get("sprite", {})
			var model: Dictionary = settings.get("model", {})
			expect(str(sprite.get("view", "")) == "front", "the export tab selects the saved view")
			expect(int(sprite.get("pixels_per_voxel", 0)) == 3, "the export tab uses the saved pixels per voxel")
			expect(int(sprite.get("ramp_steps", 0)) == 4, "the export tab uses the saved shade steps")
			var tile: Array = sprite.get("tile", [])
			expect(tile.size() == 2 and int(tile[0]) > 0 and int(tile[1]) > 0, "the export tab reports the derived tile")
			expect(bool(sprite.get("normal", false)), "the export tab uses the saved normal choice")
			expect(bool(sprite.get("specular", false)), "the export tab uses the saved specular choice")
			expect(is_equal_approx(float(sprite.get("specular_intensity", 0.0)), 0.5), "the export tab uses the saved specular intensity")
			expect(not bool(model.get("textured", true)), "the export tab uses the saved texture choice")
	)
	var read_response := await _call("get_workspace", {})
	var read_data := _result_data(read_response)
	step("Then get_workspace returns the same shapes", func():
		expect(not _is_error(read_response), "get_workspace succeeds")
		var camera: Dictionary = read_data.get("camera", {})
		var target: Array = camera.get("target", [])
		expect(target.size() == 3 and int(target[0]) == 1 and int(target[1]) == 2 and int(target[2]) == 3, "the camera target is a vector")
		expect(is_equal_approx(float(camera.get("fov", 0.0)), 60.0), "the camera fov is reported")
		var lighting: Dictionary = read_data.get("lighting", {})
		expect(is_equal_approx(float(lighting.get("energy", 0.0)), 2.0), "the light energy is a separate field")
		expect(str(lighting.get("color", "")) == "#ffcc00", "the light color has no alpha")
		expect(bool(read_data.get("playing", false)), "the workspace reports playback")
	)
	var invalid_response := await _call("set_workspace", {"camera": {"target": "middle"}})
	step("Then an invalid camera is refused without a change", func():
		expect(_is_error(invalid_response), "an invalid camera reports an error")
		var target: Vector3 = State.document.edit_camera.get("target", Vector3.ZERO)
		expect(target.is_equal_approx(Vector3(1.0, 2.0, 3.0)), "the camera stays")
	)
	var save_response := await _call("save_document", {"path": path, "copy": false})
	step("Then the workspace survives a save and a load", func():
		expect(not _is_error(save_response), "save_document succeeds")
		var loaded := VoxelDocument.load_file(path)
		expect(loaded != null, "the document loads")
		if loaded != null:
			var target: Vector3 = loaded.edit_camera.get("target", Vector3.ZERO)
			expect(target.is_equal_approx(Vector3(1.0, 2.0, 3.0)), "the loaded camera keeps the target")
			expect(is_equal_approx(float(loaded.edit_camera.get("fov", 0.0)), 60.0), "the loaded camera keeps the field of view")
			var light: Color = loaded.lighting_settings.get("color", Color.WHITE)
			expect(is_equal_approx(light.a, 2.0), "the loaded lighting keeps the energy")
			expect(bool(loaded.view_settings.get("orthographic", false)), "the loaded view keeps the projection")
			expect(int(loaded.export_settings.get("view", -1)) == 2, "the loaded export keeps the view")
			expect(bool(loaded.export_settings.get("normal", false)), "the loaded export keeps the normal choice")
			expect(bool(loaded.export_settings.get("specular", false)), "the loaded export keeps the specular choice")
			expect(is_equal_approx(float(loaded.export_settings.get("specular_intensity", 0.0)), 0.5), "the loaded export keeps the specular intensity")
			expect(loaded.edit_playing, "the loaded document plays on open")
		DirAccess.remove_absolute(path)
	)
	var locked_response := await _call("set_workspace", {
		"camera": {"yaw": -0.8, "pitch": 0.2, "distance": 25.0, "initial_distance": 20.0, "target": [0.0, 1.0, 0.0]},
		"lighting": {"basis": basis, "color": "#22ff88", "energy": 1.5, "ambient_color": "#101820", "ambient_energy": 0.4, "shadows": true, "shaded": true, "view_locked": true, "view_basis": basis},
	})
	step("Then a view-locked camera keeps the requested light", func():
		expect(not _is_error(locked_response), "the view-locked workspace succeeds")
		var light: Color = State.document.lighting_settings.get("color", Color.WHITE)
		expect(Color(light.r, light.g, light.b, 1.0).is_equal_approx(Color("#22ff88")), "the light keeps its color")
		expect(is_equal_approx(light.a, 1.5), "the light keeps its energy")
	)
	State.stop()


func _set_palette() -> void:
	step("Given a palette with one entry", func():
		State.set_palette([VoxelFrame.material(Color.WHITE)], "Test Palette")
		State.undo_redo.clear_history()
	)
	var response := await _call("set_palette", {"materials": [
		{"color": "#f07c9a", "roughness": 0.88},
		{"color": "#f2c14e", "roughness": 0.55, "metallic": 0.2},
		{"color": "#1a1618"},
	]})
	var data := _result_data(response)
	step("Then the palette holds the entries in order", func():
		expect(not _is_error(response), "set_palette succeeds: %s" % _result_text(response))
		expect(State.document.palette.size() == 3, "the palette holds three entries")
		var first := State.document.palette[0]
		expect(VoxelFrame.material_color(first).is_equal_approx(Color("#f07c9a")), "the first entry is the requested color")
		expect(is_equal_approx(first[VoxelFrame.MATERIAL_ROUGHNESS], 0.88), "the first entry keeps its roughness")
		expect(is_equal_approx(State.document.palette[1][VoxelFrame.MATERIAL_METALLIC], 0.2), "the second entry keeps its metallic")
		expect(is_equal_approx(State.document.palette[2][VoxelFrame.MATERIAL_ROUGHNESS], VoxelFrame.DEFAULT_ROUGHNESS), "a missing roughness uses the default")
		expect(int(data.get("count", 0)) == 3, "the result names the palette count")
		expect(State.document.edit_dirty, "the palette change marks the document edited")
	)
	var inspect_response := await _call("inspect_document", {"palette": true})
	var inspect_data := _result_data(inspect_response)
	step("Then the document summary reports the same palette", func():
		expect(not _is_error(inspect_response), "inspect_document succeeds")
		var document: Dictionary = inspect_data.get("document", {})
		var palette: Array = document.get("palette", [])
		expect(palette.size() == 3, "the summary carries three entries")
		if palette.size() == 3:
			var material: Dictionary = palette[2].get("material", {})
			expect(str(material.get("color", "")) == "#1a1618", "the last entry is the requested color")
	)
	var empty_response := await _call("set_palette", {"materials": []})
	step("Then an empty palette is refused", func():
		expect(_is_error(empty_response), "an empty palette reports an error")
		expect(State.document.palette.size() == 3, "the palette stays")
	)


func _export_model() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_export_model.glb")
	step("Given one red cell and a clean output", func():
		State.get_current_voxel_frame().set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		State.document.smooth_normals = false
		DirAccess.remove_absolute(path)
	)
	var response := await _call("export_model", {"path": path, "center": false, "smooth_normals": true, "unlit": true, "textured": false})
	var data := _result_data(response)
	step("Then the model uses the requested settings", func():
		expect(not _is_error(response), "export_model succeeds: %s" % _result_text(response))
		expect(FileAccess.file_exists(path), "the model exists")
		var file := FileAccess.open(path, FileAccess.READ)
		expect(file != null, "the model is readable")
		if file != null:
			var magic := file.get_buffer(4).get_string_from_ascii()
			expect(magic == "glTF", "the file is a binary glTF")
		expect(not State.document.smooth_normals, "the export keeps the document smooth normals")
		expect(int(data.get("frames", 0)) == 1, "the export names one frame")
		expect(str(data.get("format", "")) == "glb", "the export names the format")
	)


func _save_main() -> void:
	var path := ProjectSettings.globalize_path("user://mcp_main_test.lve")
	step("Given a document with a save path and an unsaved cell", func():
		State.get_current_voxel_frame().set_cell(Vector3i(1, 2, 3), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		State.document.edit_save_path = path
		State.document.edit_dirty = true
		DirAccess.remove_absolute(path)
	)
	var response := await _call("save_document", {})
	var data := _result_data(response)
	step("Then a save without a path writes the open document", func():
		expect(not _is_error(response), "save_document succeeds without a path: %s" % _result_text(response))
		expect(FileAccess.file_exists(path), "the main file exists")
		expect(not bool(data.get("copy", true)), "the save is not a copy")
		expect(not State.document.edit_dirty, "the save clears the unsaved mark")
		DirAccess.remove_absolute(path)
	)


func _save_folder() -> void:
	var folder := "user://mcp_folder_test/nested"
	var path := folder + "/tiles.lve"
	var absolute := ProjectSettings.globalize_path(path)
	step("Given a save path in a missing folder", func():
		DirAccess.remove_absolute(path)
		expect(not DirAccess.dir_exists_absolute(folder), "the folder is missing")
	)
	var relative_response := await _call("save_document", {"path": "mcp_folder_test/nested/tiles.lve"})
	var engine_response := await _call("save_document", {"path": "user://mcp_folder_test/nested/tiles.lve"})
	step("Then a relative path and an engine path are refused", func():
		expect(_is_error(relative_response), "save_document refuses a relative path")
		expect(_is_error(engine_response), "save_document refuses a user:// path")
		expect(not FileAccess.file_exists(path), "the refused save writes no file")
	)
	var response := await _call("save_document", {"path": absolute})
	step("Then the save creates the folder and writes the file", func():
		expect(not _is_error(response), "save_document succeeds: %s" % _result_text(response))
		expect(DirAccess.dir_exists_absolute(folder), "the folder exists")
		expect(FileAccess.file_exists(path), "the file exists")
		DirAccess.remove_absolute(path)
		DirAccess.remove_absolute(folder)
		DirAccess.remove_absolute(folder.get_base_dir())
	)


func _export_default_path() -> void:
	var path := "user://Untitled.glb"
	step("Given one red cell and no export path", func():
		State.get_current_voxel_frame().set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
		DirAccess.remove_absolute(path)
	)
	var settings_response := await _call("get_export_settings", {})
	var settings := _result_data(settings_response)
	var response := await _call("export_model", {})
	var data := _result_data(response)
	step("Then the export uses the document name", func():
		expect(not _is_error(settings_response), "get_export_settings succeeds")
		expect(str(settings.get("model_path", "")).ends_with("Untitled.glb"), "the settings name the default model path")
		expect(not _is_error(response), "export_model succeeds without a path: %s" % _result_text(response))
		expect(str(data.get("path", "")).ends_with("Untitled.glb"), "the export reports the document name")
		expect(FileAccess.file_exists(path), "the model exists")
		DirAccess.remove_absolute(path)
	)
	step("Given a document that was saved", func():
		State.document.file_path = ProjectSettings.globalize_path("user://mcp_beside/props.lve")
		State.document.edit_save_path = State.document.file_path
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://mcp_beside"))
	)
	var beside_response := await _call("export_model", {})
	var beside_data := _result_data(beside_response)
	step("Then a default export lands beside the document", func():
		expect(not _is_error(beside_response), "the export beside the document succeeds: %s" % _result_text(beside_response))
		var beside_path := str(beside_data.get("path", ""))
		expect(beside_path.ends_with("mcp_beside/props.glb") or beside_path.ends_with("mcp_beside\\props.glb"), "the export uses the document folder")
		DirAccess.remove_absolute(beside_path)
		DirAccess.remove_absolute(ProjectSettings.globalize_path("user://mcp_beside"))
	)


func _sprite_check_edge_limit() -> void:
	var large_path := ProjectSettings.globalize_path("user://mcp_sprite_large.png")
	var edge_path := ProjectSettings.globalize_path("user://mcp_sprite_edge.png")
	step("Given a 4097x1 opaque PNG", func():
		var image := Image.create(4097, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		expect(image.save_png(large_path) == OK, "the wide PNG is saved")
	)
	var large_response := await _call("sprite_check", {"path": large_path})
	step("Then the tool refuses the image", func():
		expect(_is_error(large_response), "sprite_check refuses an edge over the limit")
		DirAccess.remove_absolute(large_path)
	)
	step("Given a 4096x1 opaque PNG", func():
		var image := Image.create(4096, 1, false, Image.FORMAT_RGBA8)
		image.fill(Color.WHITE)
		expect(image.save_png(edge_path) == OK, "the boundary PNG is saved")
	)
	var edge_response := await _call("sprite_check", {"path": edge_path})
	var edge_data := _result_data(edge_response)
	step("Then the boundary image is measured", func():
		expect(not _is_error(edge_response), "sprite_check accepts the limit: %s" % _result_text(edge_response))
		expect(int(edge_data.get("opaque", 0)) == 4096, "every pixel of the boundary image is opaque")
		DirAccess.remove_absolute(edge_path)
	)


func _move_current() -> void:
	step("Given three frames", func():
		State.add_frame()
		State.add_frame()
		expect(State.document.frames.size() == 3, "the document holds three frames")
	)
	State.current_frame = 0
	var response := await _call("move_frame", {"to": 2})
	var data := _result_data(response)
	step("Then move_frame without from moves the current frame", func():
		expect(not _is_error(response), "move_frame succeeds without from: %s" % _result_text(response))
		expect(int(data.get("frame", -1)) == 2, "the moved frame is current")
		expect(State.current_frame == 2, "the editor shows the moved frame")
	)


func _tag_defaults() -> void:
	await _call("add_frame", {})
	await _call("add_tag", {"name": "Second", "from": 0, "to": 1})
	step("Given two tags", func():
		State.active_tag = 0
		expect(State.document.tags.size() == 2, "the document holds two tags")
	)
	var rename_response := await _call("rename_tag", {"name": "First"})
	step("Then rename_tag without a tag renames the active tag", func():
		expect(not _is_error(rename_response), "rename_tag succeeds without a tag: %s" % _result_text(rename_response))
		expect(State.get_tag(0).name == "First", "the active tag is renamed")
		expect(State.get_tag(1).name == "Second", "the other tag keeps its name")
	)
	var remove_response := await _call("remove_tag", {})
	step("Then remove_tag without a tag removes the active tag", func():
		expect(not _is_error(remove_response), "remove_tag succeeds without a tag: %s" % _result_text(remove_response))
		expect(State.document.tags.size() == 1, "one tag remains")
		expect(State.get_tag(0).name == "Second", "the other tag stays")
	)


func _inspect_root() -> void:
	step("Given one red cell", func():
		State.get_current_voxel_frame().set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		State.document._bounds_dirty = true
	)
	var response := await _call("inspect_document", {})
	var data := _result_data(response)
	step("Then a single frame is summarized at the root", func():
		expect(not _is_error(response), "inspect_document succeeds: %s" % _result_text(response))
		expect(int(data.get("index", -1)) == 0, "the root names the frame")
		expect(int(data.get("occupied", 0)) == 1, "the root counts the cells")
		var materials: Array = data.get("materials", [])
		expect(materials.size() == 1, "the root lists the materials")
		var frames: Array = data.get("frames", [])
		expect(frames.size() == 1, "the frame list stays")
	)


func _resources() -> void:
	var list_response: Variant = await server.call("_dispatch_request", {"id": 1, "method": "resources/list", "params": {}})
	var resources: Array = []
	if list_response is Dictionary:
		var result: Dictionary = (list_response as Dictionary).get("result", {})
		var values: Variant = result.get("resources", [])
		if values is Array:
			resources = values
	step("Then the guide index, topic guides, and format are listed", func():
		expect(resources.size() == 10, "the server lists the index, eight topics, and the format")
		var uris: Array = []
		for value in resources:
			var entry: Dictionary = value
			uris.append(str(entry.get("uri", "")))
			expect(int(entry.get("size", 0)) > 0, "%s reports a size" % str(entry.get("uri", "")))
		expect(uris.has("lve://guide"), "the guide index is listed")
		expect(uris.has("lve://guide/tools"), "the tools topic is listed")
		expect(uris.has("lve://guide/workspace"), "the workspace topic is listed")
		expect(uris.has("lve://document-format"), "the format is listed")
	)
	var read_response: Variant = await server.call("_dispatch_request", {"id": 2, "method": "resources/read", "params": {"uri": "lve://guide"}})
	var contents: Array = []
	if read_response is Dictionary:
		var result: Dictionary = (read_response as Dictionary).get("result", {})
		var values: Variant = result.get("contents", [])
		if values is Array:
			contents = values
	step("Then the guide index names the topic resources", func():
		expect(contents.size() == 1, "the read returns one content entry")
		if contents.size() == 1:
			var entry: Dictionary = contents[0]
			expect(str(entry.get("mimeType", "")) == "text/markdown", "the guide is Markdown")
			var text := str(entry.get("text", ""))
			expect(text.contains("# MCP server"), "the index keeps the guide intro")
			expect(text.contains("lve://guide/tools"), "the index names the tools topic")
	)
	var topic_response: Variant = await server.call("_dispatch_request", {"id": 3, "method": "resources/read", "params": {"uri": "lve://guide/workspace"}})
	var topic_contents: Array = []
	if topic_response is Dictionary:
		var result: Dictionary = (topic_response as Dictionary).get("result", {})
		var values: Variant = result.get("contents", [])
		if values is Array:
			topic_contents = values
	step("Then a topic returns only its sections", func():
		expect(topic_contents.size() == 1, "the topic read returns one content entry")
		if topic_contents.size() == 1:
			var text := str((topic_contents[0] as Dictionary).get("text", ""))
			expect(text.contains("## Workspace"), "the topic keeps its heading")
			expect(text.contains("set_workspace"), "the topic keeps its body")
			expect(not text.contains("## Export"), "the topic stops at the next section")
	)
	var missing_response: Variant = await server.call("_dispatch_request", {"id": 4, "method": "resources/read", "params": {"uri": "lve://guide/missing"}})
	step("Then an unknown resource is refused", func():
		var is_error := missing_response is Dictionary and (missing_response as Dictionary).has("error")
		expect(is_error, "the unknown resource reports an error")
	)


func _tool_index() -> void:
	var text := str(server.call("_instructions_text"))
	var init_response: Variant = await server.call("_dispatch_request", {"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-11-25"}})
	var init_result: Dictionary = {}
	if init_response is Dictionary:
		var result_value: Variant = (init_response as Dictionary).get("result", {})
		if result_value is Dictionary:
			init_result = result_value
	step("Then the instructions name every tool with its arguments", func():
		for value in MCPServerScript.TOOLS:
			var tool: Dictionary = value
			var name := str(tool.get("name", ""))
			expect(text.contains("- %s(" % name), "the index names %s" % name)
		expect(text.contains("save_document(path?"), "an optional argument carries a question mark")
		expect(text.contains("get_changes(since,"), "a required argument carries no mark")
	)
	step("Then each tool names a published guide topic", func():
		var topics := {}
		for value in MCPServerScript.TOOLS:
			var tool: Dictionary = value
			var name := str(tool.get("name", ""))
			var description := str(tool.get("description", ""))
			var prefix := "Guide: `lve://guide/"
			var start := description.find(prefix)
			expect(start >= 0, "%s names its guide topic" % name)
			if start >= 0:
				var uri_start := start + prefix.length()
				var uri_end := description.find("`", uri_start)
				expect(uri_end > uri_start, "%s closes its guide URI" % name)
				if uri_end > uri_start:
					topics[description.substr(uri_start, uri_end - uri_start)] = true
		for uri in topics:
			expect(not MCPGuideScript.read("lve://guide/" + uri).is_empty(), "%s is a published topic" % uri)
	)
	step("Then initialize carries the instructions and resources", func():
		expect(str(init_result.get("protocolVersion", "")) == "2025-06-18", "the server answers 2025-06-18")
		var capabilities: Dictionary = init_result.get("capabilities", {})
		expect(capabilities.has("tools"), "the server declares tools")
		expect(capabilities.has("resources"), "the server declares resources")
		expect(str(init_result.get("instructions", "")).contains("get_state("), "initialize carries the tool index")
		expect(str(init_result.get("instructions", "")).contains("lve://guide"), "initialize names the guide resource")
	)

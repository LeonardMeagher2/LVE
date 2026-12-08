extends Node


const DEFAULT_PORT := 17373
const SCREENSHOT_VIEWPORT := preload("res://Globals/VoxelImageRenderer/RendererViewport.tscn")
const EXPORT_PLUGIN_SCRIPT := preload("res://plugins/Export/ExportPlugin.gd")
const SPRITE_CHECK := preload("res://plugins/Export/SpriteCheck.gd")
const LOG_PATH := "user://mcp_server.log"
const MAX_BOX_CELLS := 262144
const MAX_GET_CELLS := 512
const MAX_WRITE_CELLS := 65536
const MAX_WRITE_TOTAL_CELLS := MAX_WRITE_CELLS * 4
const MAX_SCAN_CELLS := 262144
const MAX_INSPECT_ISLANDS := 256
const MAX_JOURNAL_ENTRIES := 512
const MAX_JOURNAL_CELLS := 262144
const REGION_NEIGHBORS := [
	Vector3i(1, 0, 0), Vector3i(-1, 0, 0),
	Vector3i(0, 1, 0), Vector3i(0, -1, 0),
	Vector3i(0, 0, 1), Vector3i(0, 0, -1),
]
const MODEL_SHEET_VIEWS := ["front", "back", "left", "right", "top", "bottom", "isometric"]
const MCPGuide := preload("res://Globals/MCP/MCPGuide.gd")
const MCPJson := preload("res://Globals/MCP/MCPJson.gd")
const PrimitiveField := preload("res://Globals/State/Tools/PrimitiveField.gd")
const MCPWorkspace := preload("res://Globals/MCP/MCPWorkspace.gd")
const MCPTransport := preload("res://Globals/MCP/MCPTransport.gd")

const SLICE_CHARS := [
	"#", "+", "*", "o", "x", "=", "%", "&", "a", "b", "c", "d", "e", "f",
	"g", "h", "i", "j", "k", "l", "m", "n", "p", "q", "r", "s", "t", "u",
	"v", "w", "y", "z",
]

const MCPToolCatalog := preload("res://Globals/MCP/MCPToolCatalog.gd")
const TOOLS := MCPToolCatalog.TOOLS
const OUTPUT_SCHEMAS := MCPToolCatalog.OUTPUT_SCHEMAS
const INSTRUCTIONS_BODY := MCPToolCatalog.INSTRUCTIONS_BODY


var _main: Node
var _transport := MCPTransport.new()
var _revision := 0
var _journal: Array[Dictionary] = []
var _journal_cells := 0
var _journal_floor := 0
var _last_content_revision := 0
var _content_since_history := false
var _cached_selection_bounds_revision := -1
var _cached_selection_bounds: Variant = null


class WriteJob extends VoxelFrame.EditJob:
	var edited_frame: VoxelFrame
	var changes: Dictionary
	var changed_chunks: Array[Vector3i] = []

	func run() -> void:
		stage("Writing cells", changes.size())
		changed_chunks = apply_cells(edited_frame, changes)


func _init() -> void:
	_transport.dispatch = _dispatch_request
	_transport.log_line = _log


func _ready() -> void:
	set_process(false)
	_connect_state()


func set_main(value: Node) -> void:
	_main = value


func _exit_tree() -> void:
	_disconnect_state()
	stop()


func _connect_state() -> void:
	if not State.cells_changed.is_connected(_on_cells_changed):
		State.cells_changed.connect(_on_cells_changed)
	if not State.chunks_changed.is_connected(_on_chunks_changed):
		State.chunks_changed.connect(_on_chunks_changed)
	if not State.history_changed.is_connected(_on_history_changed):
		State.history_changed.connect(_on_history_changed)
	if not State.document_changed.is_connected(_on_structure_changed):
		State.document_changed.connect(_on_structure_changed)
	if not State.frames_changed.is_connected(_on_structure_changed):
		State.frames_changed.connect(_on_structure_changed)
	if not State.frame_changed.is_connected(_on_structure_changed):
		State.frame_changed.connect(_on_structure_changed)
	if not State.palette_changed.is_connected(_on_structure_changed):
		State.palette_changed.connect(_on_structure_changed)
	if not State.tag_changed.is_connected(_on_structure_changed):
		State.tag_changed.connect(_on_structure_changed)


func _disconnect_state() -> void:
	if State.cells_changed.is_connected(_on_cells_changed):
		State.cells_changed.disconnect(_on_cells_changed)
	if State.chunks_changed.is_connected(_on_chunks_changed):
		State.chunks_changed.disconnect(_on_chunks_changed)
	if State.history_changed.is_connected(_on_history_changed):
		State.history_changed.disconnect(_on_history_changed)
	if State.document_changed.is_connected(_on_structure_changed):
		State.document_changed.disconnect(_on_structure_changed)
	if State.frames_changed.is_connected(_on_structure_changed):
		State.frames_changed.disconnect(_on_structure_changed)
	if State.frame_changed.is_connected(_on_structure_changed):
		State.frame_changed.disconnect(_on_structure_changed)
	if State.palette_changed.is_connected(_on_structure_changed):
		State.palette_changed.disconnect(_on_structure_changed)
	if State.tag_changed.is_connected(_on_structure_changed):
		State.tag_changed.disconnect(_on_structure_changed)


func _on_cells_changed(frame: int, affected: Array[Vector3i]) -> void:
	if affected.is_empty():
		_reset_journal()
		return
	_record_cells_change(frame, affected)


func _record_cells_change(frame: int, affected: Array) -> void:
	if affected.is_empty():
		return
	_revision += 1
	_last_content_revision = _revision
	_content_since_history = true
	var typed: Array[Vector3i] = []
	typed.assign(affected)
	_journal.append({"revision": _revision, "frame": frame, "cells": typed})
	_journal_cells += typed.size()
	_prune_journal()


func _on_chunks_changed(frame: int, affected: Array[Vector3i]) -> void:
	if affected.is_empty():
		return
	_revision += 1
	_last_content_revision = _revision
	_content_since_history = true
	var origins: Array[Vector3i] = []
	for location in affected:
		origins.append(location * VoxelFrame.CHUNK_SIZE)
	_journal.append({"revision": _revision, "frame": frame, "chunks": origins})
	_prune_journal()


func _on_history_changed() -> void:
	if _content_since_history:
		_content_since_history = false
		return
	_reset_journal()


func _on_structure_changed() -> void:
	_reset_journal()


func _reset_journal() -> void:
	_revision += 1
	_journal.clear()
	_journal_cells = 0
	_journal_floor = _revision
	_last_content_revision = _revision
	_content_since_history = false


func _prune_journal() -> void:
	while _journal.size() > MAX_JOURNAL_ENTRIES or _journal_cells > MAX_JOURNAL_CELLS:
		if _journal.is_empty():
			break
		var removed: Dictionary = _journal.pop_front()
		_journal_cells -= _entry_cell_count(removed)
		_journal_floor = int(removed.get("revision", _journal_floor))
	if _journal.is_empty():
		_journal_floor = _revision


func _entry_cell_count(entry: Dictionary) -> int:
	var cells_value: Variant = entry.get("cells", [])
	if cells_value is Array:
		return (cells_value as Array).size()
	return 0


func start(port: int = DEFAULT_PORT, http_mode := false) -> Error:
	var error := _transport.start(port, http_mode)
	if error == OK:
		set_process(true)
	return error


func stop() -> void:
	_transport.stop()
	set_process(false)


func local_port() -> int:
	return _transport.local_port()


func bind_address() -> String:
	return _transport.bind_address()


func _process(_delta: float) -> void:
	_transport.poll()


func _dispatch_request(request: Dictionary) -> Variant:
	var id: Variant = request.get("id", null)
	var method_value: Variant = request.get("method", "")
	if not (method_value is String):
		if id != null:
			return _error_response(id, -32600, "Invalid request.")
		return null
	var method: String = method_value
	if id == null:
		return null
	var params: Dictionary = {}
	var params_value: Variant = request.get("params", {})
	if params_value is Dictionary:
		params = params_value
	match method:
		"initialize":
			return _result_response(id, _initialize(params))
		"tools/list":
			var tool_list := _result_response(id, {"tools": _tools_json()})
			_log("tools/list %d bytes" % JSON.stringify(tool_list).length())
			return tool_list
		"resources/list":
			return _result_response(id, {"resources": _resources_json()})
		"resources/read":
			var resource_response := _read_resource(id, params)
			_log("resource %s %d bytes" % [str(params.get("uri", "")), JSON.stringify(resource_response).length()])
			return resource_response
		"tools/call":
			var response: Variant = await _call_tool(id, params)
			_log("tool %s %d bytes" % [str(params.get("name", "")), JSON.stringify(response).length()])
			return response
		"ping":
			return _result_response(id, {})
		_:
			return _error_response(id, -32601, "Unknown method: " + method)


func _initialize(_params: Dictionary) -> Dictionary:
	var version := "2025-06-18"
	var version_string := str(ProjectSettings.get_setting("application/config/version", "0"))
	if version_string.count(".") < 2:
		version_string += ".0"
	return {
		"protocolVersion": version,
		"capabilities": {
			"tools": {"listChanged": false},
			"resources": {},
		},
		"serverInfo": {"name": "lve", "title": "Leonard's Voxel Editor", "version": version_string},
		"instructions": _instructions_text(),
	}


func _instructions_text() -> String:
	return INSTRUCTIONS_BODY + _tool_index()


func _tool_index() -> String:
	var lines: PackedStringArray = []
	for value in TOOLS:
		var tool: Dictionary = value
		var properties: Dictionary = {}
		var required: Array = []
		var schema_value: Variant = tool.get("inputSchema", null)
		if schema_value is Dictionary:
			var schema: Dictionary = schema_value
			var properties_value: Variant = schema.get("properties", {})
			if properties_value is Dictionary:
				properties = properties_value
			var required_value: Variant = schema.get("required", [])
			if required_value is Array:
				required = required_value
		var names: PackedStringArray = []
		for key in properties:
			names.append(str(key) + ("" if required.has(key) else "?"))
		lines.append("- %s(%s)" % [str(tool.get("name", "")), ", ".join(names)])
	return "\n".join(lines)


func _output_schema(name: String) -> Variant:
	var schema_value: Variant = OUTPUT_SCHEMAS.get(name, null)
	if not (schema_value is Dictionary):
		return null
	var schema: Dictionary = schema_value.duplicate(true)
	if name != "inspect_document":
		return schema
	var properties_value: Variant = schema.get("properties", {})
	if not (properties_value is Dictionary):
		return schema
	var properties: Dictionary = properties_value
	var frames_value: Variant = properties.get("frames", {})
	if not (frames_value is Dictionary):
		return schema
	var items_value: Variant = frames_value.get("items", {})
	if not (items_value is Dictionary):
		return schema
	var item_properties: Variant = items_value.get("properties", {})
	if item_properties is Dictionary:
		for key in item_properties:
			properties[key] = item_properties[key]
	return schema


func _tools_json() -> Array:
	var tools: Array = []
	for value in TOOLS:
		var tool: Dictionary = value
		var entry: Dictionary = tool.duplicate()
		var schema: Variant = _output_schema(str(entry.get("name", "")))
		if schema is Dictionary:
			entry["outputSchema"] = schema
		tools.append(entry)
	return tools


func _resources_json() -> Array:
	return MCPGuide.resources()


func _read_resource(id: Variant, params: Dictionary) -> Dictionary:
	var uri_value: Variant = params.get("uri", "")
	if not (uri_value is String):
		return _error_response(id, -32602, "uri must be a string.")
	var uri: String = uri_value
	var text := MCPGuide.read(uri)
	if text.is_empty():
		return _error_response(id, -32002, "Resource not found: " + uri)
	return _result_response(id, {
		"contents": [{
			"uri": uri,
			"mimeType": "text/markdown",
			"text": text,
		}],
	})


func _call_tool(id: Variant, params: Dictionary) -> Dictionary:
	var name_value: Variant = params.get("name", "")
	if not (name_value is String):
		return _error_response(id, -32602, "Tool name must be a string.")
	var tool_name: String = name_value
	var args: Dictionary = {}
	var args_value: Variant = params.get("arguments", {})
	if args_value is Dictionary:
		args = args_value
	match tool_name:
		"get_state":
			return _result_response(id, _get_state())
		"inspect_document":
			return _result_response(id, _inspect_document(args))
		"get_slice":
			return _result_response(id, _get_slice(args))
		"get_map":
			return _result_response(id, _get_map(args))
		"get_changes":
			return _result_response(id, _get_changes(args))
		"get_cells":
			return _result_response(id, _get_cells(args))
		"get_faces":
			return _result_response(id, _get_faces(args))
		"screenshot":
			return _result_response(id, await _screenshot(args))
		"model_sheet":
			return _result_response(id, await _model_sheet(args))
		"sprite_check":
			return _result_response(id, _sprite_check(args))
		"new_document":
			return _result_response(id, _new_document())
		"save_document":
			return _result_response(id, await _save_document(args))
		"open_document":
			return _result_response(id, _open_document(args))
		"get_export_settings":
			return _result_response(id, _get_export_settings())
		"get_workspace":
			return _result_response(id, _get_workspace())
		"set_workspace":
			return _result_response(id, _set_workspace(args))
		"export_model":
			return _result_response(id, await _export_model(args))
		"export_sprite_sheet":
			return _result_response(id, await _export_sprite_sheet(args))
		"export_gif":
			return _result_response(id, await _export_gif(args))
		"add_frame":
			return _result_response(id, _add_frame(args))
		"remove_frame":
			return _result_response(id, _remove_frame(args))
		"move_frame":
			return _result_response(id, _move_frame(args))
		"duplicate_frame":
			return _result_response(id, _duplicate_frame())
		"set_frame":
			return _result_response(id, _set_frame(args))
		"set_frame_delay":
			return _result_response(id, _set_frame_delay(args))
		"set_tag_loop":
			return _result_response(id, _set_tag_loop(args))
		"add_tag":
			return _result_response(id, _add_tag(args))
		"remove_tag":
			return _result_response(id, _remove_tag(args))
		"rename_tag":
			return _result_response(id, _rename_tag(args))
		"set_tag_range":
			return _result_response(id, _set_tag_range(args))
		"set_active_tag":
			return _result_response(id, _set_active_tag(args))
		"set_document_settings":
			return _result_response(id, _set_document_settings(args))
		"set_tool":
			return _result_response(id, _set_tool(args))
		"set_material":
			return _result_response(id, _set_material(args))
		"paint_face":
			return _result_response(id, _paint_face(args))
		"set_palette":
			return _result_response(id, _set_palette(args))
		"stroke":
			return _result_response(id, await _stroke(args))
		"fill":
			return _result_response(id, await _fill(args))
		"build_shape":
			return _result_response(id, await _build_shape(args))
		"write_cells":
			return _result_response(id, await _write_cells(args))
		"set_selection":
			return _result_response(id, _set_selection(args))
		_:
			return _error_response(id, -32602, "Unknown tool: " + tool_name)


func _result_response(id: Variant, result: Dictionary) -> Dictionary:
	return {"jsonrpc": "2.0", "id": _response_id(id), "result": result}


func _error_response(id: Variant, code: int, message: String) -> Dictionary:
	return {"jsonrpc": "2.0", "id": _response_id(id), "error": {"code": code, "message": message}}


func _response_id(id: Variant) -> Variant:
	if id is float and is_equal_approx(id, roundf(id)):
		id = int(id)
	return id


func _tool_ok(data: Variant) -> Dictionary:
	var result := {"content": [{"type": "text", "text": JSON.stringify(data)}]}
	if data is Dictionary:
		result["structuredContent"] = data
	return result


func _tool_error(message: String) -> Dictionary:
	return {"content": [{"type": "text", "text": message}], "isError": true}


func _get_state() -> Dictionary:
	var document := State.document
	var frame := State.get_current_voxel_frame()
	var info := _active_tool_info()
	var slice: Variant = false
	if State.slice_enabled:
		slice = {
			"axis": MCPJson.axis_name(State.floor_axis),
			"first": State.slice_first(),
			"count": State.slice_count(),
		}
	return _tool_ok({
		"revision": _revision,
		"document": {
			"name": document.get_file_name(),
			"frames": document.frames.size(),
			"frame": State.current_frame,
			"delay_ms": frame.delay_ms if frame != null else 0,
			"palette": document.palette.size(),
			"bounds": MCPJson.aabb_json(document.bounds()),
			"frame_bounds": _frame_bounds_array(frame),
		},
		"tags": _tags_json(),
		"active_tag": State.active_tag,
		"active_tool": {"id": str(info.get("id", "")), "params": info.get("params", {})},
		"material": MCPJson.material_json(State.current_material),
		"selection": State.selection.count(),
		"selection_bounds": _selection_bounds(),
		"symmetry": State.symmetry_axes,
		"slice": slice,
		"busy": State.edit_busy() or State.active_edit() != null,
		"undo": {"undo": State.undo_redo.has_undo(), "redo": State.undo_redo.has_redo()},
	})


func _get_cells(args: Dictionary) -> Dictionary:
	var frame_index := State.current_frame
	var frame_value: Variant = args.get("frame", null)
	if frame_value is int or frame_value is float:
		frame_index = int(frame_value)
	var frame: VoxelFrame = State.get_voxel_frame(frame_index)
	if frame == null:
		return _tool_error(_frame_error(frame_index))
	var frame_bounds := _frame_cell_bounds(frame)
	var min_value: Variant = MCPJson.parse_cell(args.get("min", null))
	var max_value: Variant = MCPJson.parse_cell(args.get("max", null))
	if args.has("min") and min_value == null:
		return _tool_error("min must be [x, y, z].")
	if args.has("max") and max_value == null:
		return _tool_error("max must be [x, y, z].")
	var min_cell: Vector3i
	var max_cell: Vector3i
	if min_value == null and max_value == null:
		if frame_bounds.is_empty():
			return _tool_ok({
				"revision": _revision,
				"frame": frame_index,
				"count": 0,
				"truncated": false,
				"runs": [],
				"materials": [],
				"scanned_bounds": null,
				"returned_bounds": null,
			})
		min_cell = frame_bounds[0]
		max_cell = frame_bounds[1]
	elif min_value == null:
		if frame_bounds.is_empty():
			return _tool_error("min is required for an empty frame.")
		min_cell = frame_bounds[0]
		max_cell = max_value
	elif max_value == null:
		if frame_bounds.is_empty():
			return _tool_error("max is required for an empty frame.")
		min_cell = min_value
		max_cell = frame_bounds[1]
	else:
		min_cell = min_value
		max_cell = max_value
	if min_cell.x > max_cell.x or min_cell.y > max_cell.y or min_cell.z > max_cell.z:
		return _tool_error("min must not exceed max on any axis.")
	var extent := max_cell - min_cell + Vector3i.ONE
	if extent.x > MAX_BOX_CELLS or extent.y > MAX_BOX_CELLS or extent.z > MAX_BOX_CELLS:
		return _tool_error("The box is too large. Scan at most %d cells. Use get_map to locate content." % MAX_BOX_CELLS)
	var volume := extent.x * extent.y * extent.z
	if volume > MAX_BOX_CELLS:
		return _tool_error("The box is too large. Scan at most %d cells. Use get_map to locate content." % MAX_BOX_CELLS)
	var limit := MAX_GET_CELLS
	var limit_value: Variant = args.get("max_cells", MAX_GET_CELLS)
	if limit_value is int or limit_value is float:
		limit = clampi(int(limit_value), 1, 4096)
	var cursor_value: Variant = MCPJson.parse_cell(args.get("cursor", null))
	if args.has("cursor") and cursor_value == null:
		return _tool_error("cursor must be [x, y, z].")
	var has_cursor := cursor_value is Vector3i
	var cursor: Vector3i = cursor_value if has_cursor else min_cell
	var material_filter := ""
	var material_value: Variant = args.get("material", null)
	if material_value != null:
		var material_color: Variant = MCPJson.parse_color(material_value)
		if material_color == null:
			return _tool_error("material must be a color, for example #ff0000.")
		material_filter = MCPJson.hex_color(material_color)
	var cells: Array = []
	var materials: Array = []
	var material_keys := {}
	var truncated := false
	var full := false
	var done := false
	var next_cell := Vector3i.ZERO
	var returned_min := Vector3i.MAX
	var returned_max := Vector3i.MIN
	for z in range(min_cell.z, max_cell.z + 1):
		if done:
			break
		for y in range(min_cell.y, max_cell.y + 1):
			if done:
				break
			for x in range(min_cell.x, max_cell.x + 1):
				var cell := Vector3i(x, y, z)
				if has_cursor and _cell_before_cursor(cell, cursor):
					continue
				if not frame.has(cell):
					continue
				var material := frame.get_material(cell)
				var material_key := MCPJson.material_key(material)
				if not material_filter.is_empty() and not MCPJson.material_key_matches(material_key, material_filter):
					continue
				if full:
					truncated = true
					next_cell = cell
					done = true
					break
				var material_index := -1
				if material_keys.has(material_key):
					material_index = int(material_keys[material_key])
				else:
					material_index = materials.size()
					material_keys[material_key] = material_index
					var material_data := MCPJson.material_json(material)
					material_data["key"] = material_key
					materials.append(material_data)
				cells.append([x, y, z, material_index])
				returned_min = Vector3i(mini(returned_min.x, x), mini(returned_min.y, y), mini(returned_min.z, z))
				returned_max = Vector3i(maxi(returned_max.x, x), maxi(returned_max.y, y), maxi(returned_max.z, z))
				if cells.size() >= limit:
					full = true
	var runs: Array = []
	for value in cells:
		var cell: Array = value
		var x: int = cell[0]
		var y: int = cell[1]
		var z: int = cell[2]
		var material_index: int = cell[3]
		if not runs.is_empty():
			var last: Array = runs[-1]
			if last[1] + 1 == x and last[2] == y and last[3] == z and last[4] == material_index:
				last[1] = x
				continue
		runs.append([x, x, y, z, material_index])
	var data := {
		"revision": _revision,
		"frame": frame_index,
		"count": cells.size(),
		"truncated": truncated,
		"runs": runs,
		"materials": materials,
		"scanned_bounds": {"min": MCPJson.json_cell(min_cell), "max": MCPJson.json_cell(max_cell)},
		"returned_bounds": null,
	}
	if not cells.is_empty():
		data["returned_bounds"] = {"min": MCPJson.json_cell(returned_min), "max": MCPJson.json_cell(returned_max)}
	if truncated:
		data["next"] = MCPJson.json_cell(next_cell)
	if not material_filter.is_empty():
		data["material"] = material_filter
	return _tool_ok(data)


func _get_faces(args: Dictionary) -> Dictionary:
	var frame_index := State.current_frame
	var frame_value: Variant = args.get("frame", null)
	if frame_value is int or frame_value is float:
		frame_index = int(frame_value)
	var frame: VoxelFrame = State.get_voxel_frame(frame_index)
	if frame == null:
		return _tool_error(_frame_error(frame_index))
	var frame_bounds := _frame_cell_bounds(frame)
	var min_value: Variant = MCPJson.parse_cell(args.get("min", null))
	var max_value: Variant = MCPJson.parse_cell(args.get("max", null))
	if args.has("min") and min_value == null:
		return _tool_error("min must be [x, y, z].")
	if args.has("max") and max_value == null:
		return _tool_error("max must be [x, y, z].")
	var min_cell: Vector3i
	var max_cell: Vector3i
	if min_value == null and max_value == null:
		if frame_bounds.is_empty():
			return _tool_ok({
				"revision": _revision,
				"frame": frame_index,
				"count": 0,
				"truncated": false,
				"faces": [],
				"materials": [],
				"scanned_bounds": null,
				"returned_bounds": null,
			})
		min_cell = frame_bounds[0]
		max_cell = frame_bounds[1]
	elif min_value == null:
		if frame_bounds.is_empty():
			return _tool_error("min is required for an empty frame.")
		min_cell = frame_bounds[0]
		max_cell = max_value
	elif max_value == null:
		if frame_bounds.is_empty():
			return _tool_error("max is required for an empty frame.")
		min_cell = min_value
		max_cell = frame_bounds[1]
	else:
		min_cell = min_value
		max_cell = max_value
	if min_cell.x > max_cell.x or min_cell.y > max_cell.y or min_cell.z > max_cell.z:
		return _tool_error("min must not exceed max on any axis.")
	var extent := max_cell - min_cell + Vector3i.ONE
	if extent.x > MAX_BOX_CELLS or extent.y > MAX_BOX_CELLS or extent.z > MAX_BOX_CELLS:
		return _tool_error("The box is too large. Scan at most %d cells. Use get_map to locate content." % MAX_BOX_CELLS)
	var volume := extent.x * extent.y * extent.z
	if volume > MAX_BOX_CELLS:
		return _tool_error("The box is too large. Scan at most %d cells. Use get_map to locate content." % MAX_BOX_CELLS)
	var limit := MAX_GET_CELLS
	var limit_value: Variant = args.get("max_cells", MAX_GET_CELLS)
	if limit_value is int or limit_value is float:
		limit = clampi(int(limit_value), 1, 4096)
	var candidates: Array = []
	for location: Vector3i in frame.chunks:
		var chunk: VoxelFrame.Chunk = frame.chunks[location]
		if chunk.face_materials.is_empty():
			continue
		var chunk_origin := location * VoxelFrame.CHUNK_SIZE
		for key: int in chunk.face_materials:
			var slot := key / VoxelFrame.FACE_SLOTS
			var face := key % VoxelFrame.FACE_SLOTS
			var cell_position := chunk_origin + Vector3i(
				slot % VoxelFrame.CHUNK_SIZE,
				(slot / VoxelFrame.CHUNK_SIZE) % VoxelFrame.CHUNK_SIZE,
				slot / (VoxelFrame.CHUNK_SIZE * VoxelFrame.CHUNK_SIZE)
			)
			if cell_position.x < min_cell.x or cell_position.x > max_cell.x:
				continue
			if cell_position.y < min_cell.y or cell_position.y > max_cell.y:
				continue
			if cell_position.z < min_cell.z or cell_position.z > max_cell.z:
				continue
			candidates.append([cell_position, face, chunk.face_material(cell_position, face)])
	candidates.sort_custom(func(a: Array, b: Array) -> bool:
		var first: Vector3i = a[0]
		var second: Vector3i = b[0]
		if first.z != second.z:
			return first.z < second.z
		if first.y != second.y:
			return first.y < second.y
		if first.x != second.x:
			return first.x < second.x
		return int(a[1]) < int(b[1])
	)
	var truncated := candidates.size() > limit
	var faces: Array = []
	var materials: Array = []
	var material_keys := {}
	var returned_min := Vector3i.MAX
	var returned_max := Vector3i.MIN
	for index in mini(candidates.size(), limit):
		var candidate: Array = candidates[index]
		var cell_position: Vector3i = candidate[0]
		var face: int = candidate[1]
		var face_material: PackedFloat32Array = candidate[2]
		var material_key := MCPJson.material_key(face_material)
		var material_index := -1
		if material_keys.has(material_key):
			material_index = int(material_keys[material_key])
		else:
			material_index = materials.size()
			material_keys[material_key] = material_index
			var material_data := MCPJson.material_json(face_material)
			material_data["key"] = material_key
			materials.append(material_data)
		faces.append([cell_position.x, cell_position.y, cell_position.z, face, material_index])
		returned_min = Vector3i(mini(returned_min.x, cell_position.x), mini(returned_min.y, cell_position.y), mini(returned_min.z, cell_position.z))
		returned_max = Vector3i(maxi(returned_max.x, cell_position.x), maxi(returned_max.y, cell_position.y), maxi(returned_max.z, cell_position.z))
	var data := {
		"revision": _revision,
		"frame": frame_index,
		"count": faces.size(),
		"truncated": truncated,
		"faces": faces,
		"materials": materials,
		"scanned_bounds": {"min": MCPJson.json_cell(min_cell), "max": MCPJson.json_cell(max_cell)},
		"returned_bounds": null,
	}
	if not faces.is_empty():
		data["returned_bounds"] = {"min": MCPJson.json_cell(returned_min), "max": MCPJson.json_cell(returned_max)}
	return _tool_ok(data)


func _inspect_document(args: Dictionary, scan_budget := MAX_SCAN_CELLS) -> Dictionary:
	var document := State.document
	if document == null:
		return _tool_error("No document is open.")
	var indices := _frame_indices_arg(args)
	if indices.is_empty():
		return _tool_error(_frame_error())
	var include_materials := _bool_arg(args, "materials", true)
	var include_islands := _bool_arg(args, "islands", true)
	var include_transitions := _bool_arg(args, "transitions", false)
	var include_palette := _bool_arg(args, "palette", false)
	var max_islands := clampi(_int_arg(args, "max_islands", 32), 1, MAX_INSPECT_ISLANDS)
	var min_island_cells := maxi(1, _int_arg(args, "min_island_cells", 1))
	var group := str(args.get("group", "material"))
	if group != "material" and group != "frame":
		return _tool_error("group must be material or frame.")
	var box: Variant = null
	var box_value: Variant = args.get("box", null)
	if box_value != null:
		box = MCPJson.parse_box(box_value)
		if box == null:
			return _tool_error("box must be [x0, y0, z0, x1, y1, z1] with min <= max.")
	var material_filter := ""
	var material_value: Variant = args.get("material", null)
	if material_value != null:
		var material_color: Variant = MCPJson.parse_color(material_value)
		if material_color == null:
			return _tool_error("material must be a color, for example #ff0000.")
		material_filter = MCPJson.hex_color(material_color)
	var scans := {}
	var frames: Array = []
	var remaining_scan := scan_budget
	for index in indices:
		var frame: VoxelFrame = State.get_voxel_frame(index)
		if frame == null:
			return _tool_error(_frame_error(index))
		var occupied := frame.count()
		var frame_data := {
			"index": index,
			"delay_ms": frame.delay_ms,
			"occupied": occupied,
			"bounds": MCPJson.cell_bounds_json(frame.get_bounds()),
			"empty": occupied == 0,
		}
		if (include_materials or include_islands or include_transitions) and occupied > 0:
			if occupied > remaining_scan:
				scans[index] = {"cells": {}, "materials": {}, "truncated": true, "occupied": occupied}
				frame_data["scan_truncated"] = true
				frames.append(frame_data)
				continue
			var scan := _scan_frame(frame)
			remaining_scan -= occupied
			scans[index] = scan
			if scan.truncated:
				frame_data["scan_truncated"] = true
			if include_materials and not scan.truncated:
				frame_data["materials"] = _materials_json(scan.materials)
			if include_islands and not scan.truncated:
				var island_cells: Dictionary = scan.cells
				if box != null:
					island_cells = _cells_in_box(scan.cells, box[0], box[1])
				var region_result := _build_regions(island_cells, group, min_island_cells, max_islands, material_filter)
				frame_data["islands"] = region_result.regions
				frame_data["island_count"] = region_result.total
				if region_result.truncated:
					frame_data["islands_truncated"] = true
				if region_result.small_count > 0:
					frame_data["small_islands"] = region_result.small_count
		frames.append(frame_data)
	var transitions: Array = []
	if include_transitions:
		for transition_index in range(1, indices.size()):
			transitions.append(_transition_json(indices[transition_index - 1], indices[transition_index], scans))
	var document_data := {
		"name": document.get_file_name(),
		"frames": document.frames.size(),
		"current_frame": State.current_frame,
	}
	if include_palette:
		document_data["palette"] = _palette_json()
	var data := {
		"revision": _revision,
		"document": document_data,
		"frames": frames,
		"tags": _tags_json(),
	}
	if frames.size() == 1:
		var only: Dictionary = frames[0]
		for key in only:
			data[key] = only[key]
	if include_transitions:
		data["transitions"] = transitions
	return _tool_ok(data)


func _get_slice(args: Dictionary) -> Dictionary:
	var frame_index := _int_arg(args, "frame", State.current_frame)
	var frame: VoxelFrame = State.get_voxel_frame(frame_index)
	if frame == null:
		return _tool_error(_frame_error(frame_index))
	var axis := str(args.get("axis", "y"))
	if not ["x", "y", "z"].has(axis):
		return _tool_error("axis must be x, y, or z.")
	var mode := str(args.get("mode", "materials"))
	if not ["occupancy", "materials", "height", "depth"].has(mode):
		return _tool_error("mode must be occupancy, materials, height, or depth.")
	var bounds := _frame_cell_bounds(frame)
	if bounds.is_empty():
		return _tool_ok({"revision": _revision, "frame": frame_index, "axis": axis, "mode": mode, "empty": true, "slices": []})
	var min_cell: Vector3i = bounds[0]
	var max_cell: Vector3i = bounds[1]
	var box_value: Variant = args.get("box", null)
	if box_value != null:
		var box: Variant = MCPJson.parse_box(box_value)
		if box == null:
			return _tool_error("box must be [x0, y0, z0, x1, y1, z1] with min <= max.")
		min_cell = box[0]
		max_cell = box[1]
	var scan := _scan_frame(frame)
	if scan.truncated:
		return _tool_error("The frame is too large to scan. Use a box or get_map.")
	var cells: Dictionary = _cells_in_box(scan.cells, min_cell, max_cell)
	if cells.is_empty():
		return _tool_ok({"revision": _revision, "frame": frame_index, "axis": axis, "mode": mode, "empty": true, "slices": []})
	var fixed_index := 1
	var column_axis := 0
	var row_axis := 2
	match axis:
		"x":
			fixed_index = 0
			column_axis = 2
			row_axis = 1
		"z":
			fixed_index = 2
			column_axis = 0
			row_axis = 1
	var col_start := min_cell[column_axis]
	var col_end := max_cell[column_axis]
	var row_start := min_cell[row_axis]
	var row_end := max_cell[row_axis]
	var fixed_start := min_cell[fixed_index]
	var fixed_end := max_cell[fixed_index]
	var width := col_end - col_start + 1
	var height := row_end - row_start + 1
	var max_size := clampi(_int_arg(args, "max_size", 64), 8, 256)
	var scale_arg := _int_arg(args, "scale", 0)
	var scale := scale_arg
	if scale <= 0:
		scale = maxi(1, ceili(float(maxi(width, height)) / float(max_size)))
	scale = clampi(scale, 1, 16)
	var grid_width := ceili(float(width) / float(scale))
	var grid_height := ceili(float(height) / float(scale))
	if grid_width * grid_height > 65536:
		return _tool_error("The slice is too large. Use a box or a larger scale.")
	var is_projection := mode == "height" or mode == "depth"
	var layer_values: Array = []
	if not is_projection:
		var layers_value: Variant = args.get("layers", null)
		if layers_value is Array:
			var source: Array = layers_value
			if source.is_empty() or source.size() > 32:
				return _tool_error("layers must hold 1 to 32 layer indices.")
			for value in source:
				if not (value is int or value is float):
					return _tool_error("layers must hold integers.")
				layer_values.append(int(value))
		else:
			layer_values.append(fixed_start + (fixed_end - fixed_start) / 2)
	var material_counts := {}
	if mode == "materials":
		for cell in cells:
			if layer_values.has(cell[fixed_index]):
				var key: String = cells[cell]
				material_counts[key] = int(material_counts.get(key, 0)) + 1
	var material_list: Array = []
	for key in material_counts:
		material_list.append({"key": key, "cells": material_counts[key]})
	material_list.sort_custom(_region_more_cells)
	var char_by_key := {}
	var legend: Array = []
	for index in range(material_list.size()):
		var entry: Dictionary = material_list[index]
		var key: String = entry["key"]
		var slice_char: String = SLICE_CHARS[index] if index < SLICE_CHARS.size() else "?"
		char_by_key[key] = slice_char
		legend.append({"char": slice_char, "key": key})
	var slices: Array = []
	var values: Array = []
	if is_projection:
		var cell_values := {}
		for cell in cells:
			var key := Vector2i(
				floori(float(cell[column_axis] - col_start) / float(scale)),
				floori(float(cell[row_axis] - row_start) / float(scale))
			)
			if mode == "height":
				if cell_values.has(key):
					cell_values[key] = maxi(int(cell_values[key]), int(cell[fixed_index]))
				else:
					cell_values[key] = int(cell[fixed_index])
			else:
				cell_values[key] = int(cell_values.get(key, 0)) + 1
		var empty_height := fixed_start - 1
		for gy in range(grid_height):
			var row: Array = []
			for gx in range(grid_width):
				var key := Vector2i(gx, gy)
				if mode == "height":
					row.append(int(cell_values[key]) if cell_values.has(key) else empty_height)
				else:
					row.append(int(cell_values.get(key, 0)))
			values.append(row)
	else:
		var layer_blocks := _slice_blocks(cells, layer_values, fixed_index, column_axis, row_axis, col_start, row_start, scale, mode)
		for layer in layer_values:
			var blocks: Dictionary = layer_blocks.get(layer, {})
			var lines: Array = []
			for gy in range(grid_height):
				var line := ""
				for gx in range(grid_width):
					var chosen := ""
					var block: Variant = blocks.get(Vector2i(gx, gy), null)
					if mode == "occupancy":
						line += "." if block == null else "#"
					elif block != null:
						var block_materials: Dictionary = block
						var chosen_count := 0
						for key in block_materials:
							if int(block_materials[key]) > chosen_count:
								chosen_count = int(block_materials[key])
								chosen = key
						line += "." if chosen.is_empty() else str(char_by_key.get(chosen, "?"))
					else:
						line += "."
				lines.append(line)
			var origin := _cell_with_axes(fixed_index, layer, column_axis, col_start, row_axis, row_start)
			slices.append({"layer": layer, "origin": MCPJson.json_cell(origin), "lines": lines})
	var data := {
		"revision": _revision,
		"frame": frame_index,
		"axis": axis,
		"mode": mode,
		"scale": scale,
		"columns": MCPJson.axis_name(column_axis),
		"rows": MCPJson.axis_name(row_axis),
		"column_start": col_start,
		"row_start": row_start,
	}
	if is_projection:
		data["values"] = values
		data["empty_value"] = fixed_start - 1 if mode == "height" else 0
	else:
		data["slices"] = slices
	if mode == "materials":
		data["legend"] = legend
	return _tool_ok(data)


func _get_map(args: Dictionary) -> Dictionary:
	var frame_index := _int_arg(args, "frame", State.current_frame)
	var frame: VoxelFrame = State.get_voxel_frame(frame_index)
	if frame == null:
		return _tool_error(_frame_error(frame_index))
	var bounds := _frame_cell_bounds(frame)
	if bounds.is_empty():
		return _tool_ok({"revision": _revision, "frame": frame_index, "blocks": [], "empty": true})
	var min_cell: Vector3i = bounds[0]
	var max_cell: Vector3i = bounds[1]
	var box_value: Variant = args.get("box", null)
	if box_value != null:
		var box: Variant = MCPJson.parse_box(box_value)
		if box == null:
			return _tool_error("box must be [x0, y0, z0, x1, y1, z1] with min <= max.")
		min_cell = box[0]
		max_cell = box[1]
	var cell_size := clampi(_int_arg(args, "cell_size", 16), 1, 128)
	var max_blocks := clampi(_int_arg(args, "max_blocks", 512), 1, 4096)
	var scan := _scan_frame(frame)
	if scan.truncated:
		return _chunk_map(frame, frame_index, min_cell, max_cell, max_blocks)
	var cells := _cells_in_box(scan.cells, min_cell, max_cell)
	var block_counts := {}
	var block_materials := {}
	for cell in cells:
		var block := Vector3i(
			floori(float(cell.x - min_cell.x) / float(cell_size)),
			floori(float(cell.y - min_cell.y) / float(cell_size)),
			floori(float(cell.z - min_cell.z) / float(cell_size))
		)
		block_counts[block] = int(block_counts.get(block, 0)) + 1
		var counts: Dictionary
		if block_materials.has(block):
			counts = block_materials[block]
		else:
			counts = {}
			block_materials[block] = counts
		var key: String = cells[cell]
		counts[key] = int(counts.get(key, 0)) + 1
	var block_keys: Array = block_counts.keys()
	block_keys.sort_custom(_cell_less)
	var blocks: Array = []
	for block in block_keys:
		if blocks.size() >= max_blocks:
			break
		var counts: Dictionary = block_materials[block]
		var best_key := ""
		var best_count := -1
		for key in counts:
			if int(counts[key]) > best_count:
				best_count = int(counts[key])
				best_key = key
		var material_json: Variant = {}
		if scan.materials.has(best_key):
			material_json = scan.materials[best_key].get("material", {})
		blocks.append([block.x, block.y, block.z, block_counts[block], material_json])
	var size := Vector3i(
		ceili(float(max_cell.x - min_cell.x + 1) / float(cell_size)),
		ceili(float(max_cell.y - min_cell.y + 1) / float(cell_size)),
		ceili(float(max_cell.z - min_cell.z + 1) / float(cell_size))
	)
	return _tool_ok({
		"revision": _revision,
		"frame": frame_index,
		"cell_size": cell_size,
		"origin": MCPJson.json_cell(min_cell),
		"size": MCPJson.json_cell(size),
		"blocks": blocks,
		"block_count": block_counts.size(),
		"truncated": block_keys.size() > blocks.size(),
		"occupied": cells.size(),
	})


func _chunk_map(frame: VoxelFrame, frame_index: int, min_cell: Vector3i, max_cell: Vector3i, max_blocks: int) -> Dictionary:
	var block_counts := {}
	for chunk_value in frame.chunks.values():
		var chunk: VoxelFrame.Chunk = chunk_value
		if chunk.occupied_count <= 0:
			continue
		var chunk_bounds := chunk.get_bounds()
		if not chunk_bounds.has_volume():
			continue
		var chunk_min := Vector3i(
			roundi(chunk_bounds.position.x + 0.5),
			roundi(chunk_bounds.position.y + 0.5),
			roundi(chunk_bounds.position.z + 0.5)
		)
		var chunk_max := Vector3i(
			roundi(chunk_bounds.end.x - 0.5),
			roundi(chunk_bounds.end.y - 0.5),
			roundi(chunk_bounds.end.z - 0.5)
		)
		if chunk_max.x < min_cell.x or chunk_min.x > max_cell.x:
			continue
		if chunk_max.y < min_cell.y or chunk_min.y > max_cell.y:
			continue
		if chunk_max.z < min_cell.z or chunk_min.z > max_cell.z:
			continue
		var block := VoxelFrame.chunk_position(chunk.origin())
		block_counts[block] = int(block_counts.get(block, 0)) + chunk.occupied_count
	var block_keys: Array = block_counts.keys()
	block_keys.sort_custom(_cell_less)
	var blocks: Array = []
	var occupied := 0
	for count in block_counts.values():
		occupied += int(count)
	for block in block_keys:
		if blocks.size() >= max_blocks:
			break
		blocks.append([block.x, block.y, block.z, block_counts[block], {}])
	return _tool_ok({
		"revision": _revision,
		"frame": frame_index,
		"cell_size": VoxelFrame.CHUNK_SIZE,
		"origin": [0, 0, 0],
		"chunk_aligned": true,
		"blocks": blocks,
		"block_count": block_counts.size(),
		"truncated": block_keys.size() > blocks.size(),
		"occupied": occupied,
		"approximate": true,
	})


func _get_changes(args: Dictionary) -> Dictionary:
	var since_value: Variant = args.get("since", null)
	if not (since_value is int or since_value is float):
		return _tool_error("since is required.")
	var since := int(since_value)
	var frame_index := _int_arg(args, "frame", State.current_frame)
	if frame_index < 0 or frame_index >= State.document.frames.size():
		return _tool_error(_frame_error(frame_index))
	if since == _revision:
		return _tool_ok({
			"revision": _revision,
			"frame": frame_index,
			"full_refresh": false,
			"cells": [],
			"count": 0,
			"chunk_origins": [],
		})
	if since < _journal_floor or since > _revision:
		return _tool_ok({"revision": _revision, "frame": frame_index, "full_refresh": true})
	var cells := {}
	var chunks := {}
	var other_frames := {}
	for entry in _journal:
		if int(entry.get("revision", 0)) <= since:
			continue
		var entry_frame := int(entry.get("frame", -1))
		if entry_frame != frame_index:
			other_frames[entry_frame] = true
			continue
		var entry_cells: Variant = entry.get("cells", null)
		if entry_cells is Array:
			for cell in entry_cells:
				cells[cell] = true
		var entry_chunks: Variant = entry.get("chunks", null)
		if entry_chunks is Array:
			for cell in entry_chunks:
				chunks[cell] = true
	var box_value: Variant = args.get("box", null)
	if box_value != null:
		var box: Variant = MCPJson.parse_box(box_value)
		if box == null:
			return _tool_error("box must be [x0, y0, z0, x1, y1, z1] with min <= max.")
		var filtered := {}
		for cell in cells:
			if _cell_in_box(cell, box[0], box[1]):
				filtered[cell] = true
		cells = filtered
	var max_cells := clampi(_int_arg(args, "max_cells", 4096), 1, 65536)
	var sorted := _sorted_cell_keys(cells)
	var truncated := sorted.size() > max_cells
	if truncated:
		sorted.resize(max_cells)
	var data := {
		"revision": _revision,
		"frame": frame_index,
		"from": since,
		"full_refresh": false,
		"cells": _runs_from_sorted_cells(sorted),
		"count": sorted.size(),
		"truncated": truncated,
		"chunk_origins": MCPJson.json_cells(chunks.keys(), max_cells),
		"bounds": MCPJson.bounds_of_cell_array(sorted),
	}
	if not other_frames.is_empty():
		data["other_frames"] = other_frames.keys()
	return _tool_ok(data)


func _changed_counts_since(since: int, frame_index: int) -> Dictionary:
	var cells := {}
	var chunks := {}
	for entry in _journal:
		if int(entry.get("revision", 0)) <= since:
			continue
		if int(entry.get("frame", -1)) != frame_index:
			continue
		var entry_cells: Variant = entry.get("cells", null)
		if entry_cells is Array:
			for cell in entry_cells:
				cells[cell] = true
		var entry_chunks: Variant = entry.get("chunks", null)
		if entry_chunks is Array:
			for cell in entry_chunks:
				chunks[cell] = true
	return {"cells": cells.size(), "chunks": chunks.size()}


func _changed_bounds_since(since: int, frame_index: int) -> Variant:
	var cells := {}
	var chunks := {}
	for entry in _journal:
		if int(entry.get("revision", 0)) <= since:
			continue
		if int(entry.get("frame", -1)) != frame_index:
			continue
		var entry_cells: Variant = entry.get("cells", null)
		if entry_cells is Array:
			for cell in entry_cells:
				cells[cell] = true
		var entry_chunks: Variant = entry.get("chunks", null)
		if entry_chunks is Array:
			for cell in entry_chunks:
				chunks[cell] = true
	if not cells.is_empty():
		return MCPJson.bounds_of_dictionaries([cells])
	if chunks.is_empty():
		return null
	var min_cell := Vector3i.MAX
	var max_cell := Vector3i.MIN
	for origin in chunks:
		var start: Vector3i = origin
		var stop: Vector3i = origin + Vector3i.ONE * (VoxelFrame.CHUNK_SIZE - 1)
		min_cell = Vector3i(mini(min_cell.x, start.x), mini(min_cell.y, start.y), mini(min_cell.z, start.z))
		max_cell = Vector3i(maxi(max_cell.x, stop.x), maxi(max_cell.y, stop.y), maxi(max_cell.z, stop.z))
	return MCPJson.cell_bounds_json_from_cells(min_cell, max_cell)


func _frame_cell_bounds(frame: VoxelFrame) -> Array:
	if frame == null:
		return []
	var box := frame.get_bounds()
	if not box.has_volume():
		return []
	var min_cell := Vector3i(
		roundi(box.position.x + 0.5),
		roundi(box.position.y + 0.5),
		roundi(box.position.z + 0.5)
	)
	var max_cell := Vector3i(
		roundi(box.end.x - 0.5),
		roundi(box.end.y - 0.5),
		roundi(box.end.z - 0.5)
	)
	return [min_cell, max_cell]


func _frame_bounds_array(frame: VoxelFrame) -> Variant:
	var bounds := _frame_cell_bounds(frame)
	if bounds.is_empty():
		return null
	var min_cell: Vector3i = bounds[0]
	var max_cell: Vector3i = bounds[1]
	return [min_cell.x, min_cell.y, min_cell.z, max_cell.x, max_cell.y, max_cell.z]


func _selection_bounds() -> Variant:
	var selection := State.selection
	if selection.revision == _cached_selection_bounds_revision:
		return _cached_selection_bounds
	_cached_selection_bounds_revision = selection.revision
	var min_cell := Vector3i.MAX
	var max_cell := Vector3i.MIN
	for cell_position: Vector3i in selection.all_cells():
		min_cell = Vector3i(mini(min_cell.x, cell_position.x), mini(min_cell.y, cell_position.y), mini(min_cell.z, cell_position.z))
		max_cell = Vector3i(maxi(max_cell.x, cell_position.x), maxi(max_cell.y, cell_position.y), maxi(max_cell.z, cell_position.z))
	if min_cell == Vector3i.MAX:
		_cached_selection_bounds = null
	else:
		_cached_selection_bounds = MCPJson.cell_bounds_json_from_cells(min_cell, max_cell)
	return _cached_selection_bounds


func _cell_before_cursor(cell: Vector3i, cursor: Vector3i) -> bool:
	if cell.z != cursor.z:
		return cell.z < cursor.z
	if cell.y != cursor.y:
		return cell.y < cursor.y
	return cell.x < cursor.x


func _cell_in_box(cell: Vector3i, start: Vector3i, end: Vector3i) -> bool:
	return (
		cell.x >= start.x and cell.x <= end.x
		and cell.y >= start.y and cell.y <= end.y
		and cell.z >= start.z and cell.z <= end.z
	)


func _cells_in_box(cells: Dictionary, start: Vector3i, end: Vector3i) -> Dictionary:
	var filtered := {}
	for cell in cells:
		if _cell_in_box(cell, start, end):
			filtered[cell] = cells[cell]
	return filtered


func _cell_with_axes(fixed_axis: int, fixed_value: int, column_axis: int, column_value: int, row_axis: int, row_value: int) -> Vector3i:
	var cell := Vector3i.ZERO
	for axis in 3:
		var value := 0
		if axis == fixed_axis:
			value = fixed_value
		elif axis == column_axis:
			value = column_value
		else:
			value = row_value
		if axis == 0:
			cell.x = value
		elif axis == 1:
			cell.y = value
		else:
			cell.z = value
	return cell


func _slice_blocks(cells: Dictionary, layer_values: Array, fixed_index: int, column_axis: int, row_axis: int, col_start: int, row_start: int, scale: int, mode: String) -> Dictionary:
	var blocks := {}
	for cell in cells:
		var layer: int = cell[fixed_index]
		if not layer_values.has(layer):
			continue
		var block_key := Vector2i((cell[column_axis] - col_start) / scale, (cell[row_axis] - row_start) / scale)
		var layer_map: Dictionary = blocks.get(layer, {})
		if mode == "occupancy":
			layer_map[block_key] = true
		else:
			var block_materials: Dictionary = layer_map.get(block_key, {})
			var material_key: String = cells[cell]
			block_materials[material_key] = int(block_materials.get(material_key, 0)) + 1
			layer_map[block_key] = block_materials
		blocks[layer] = layer_map
	return blocks


func _cell_less(a: Vector3i, b: Vector3i) -> bool:
	if a.z != b.z:
		return a.z < b.z
	if a.y != b.y:
		return a.y < b.y
	return a.x < b.x


func _region_more_cells(a: Dictionary, b: Dictionary) -> bool:
	return int(a.get("cells", 0)) > int(b.get("cells", 0))


func _sorted_cell_keys(cells: Dictionary) -> Array:
	var keys: Array = cells.keys()
	keys.sort_custom(_cell_less)
	return keys


func _runs_from_sorted_cells(cells: Array) -> Array:
	var runs: Array = []
	for cell in cells:
		if not runs.is_empty():
			var last: Array = runs[-1]
			if last[1] + 1 == cell.x and last[2] == cell.y and last[3] == cell.z:
				last[1] = cell.x
				continue
		runs.append([cell.x, cell.x, cell.y, cell.z])
	return runs


func _bool_arg(args: Dictionary, key: String, fallback: bool) -> bool:
	var value: Variant = args.get(key, null)
	if value is bool:
		return value
	return fallback


func _apply_sprite_options(args: Dictionary, settings: Dictionary) -> bool:
	for key in ["pixel_art", "dither", "palette"]:
		if args.has(key):
			var flag: Variant = args[key]
			if not flag is bool:
				return false
			settings[key] = flag
			if key == "dither":
				settings["dither_strength"] = 1.0 if flag else 0.0
	for key in ["pixels_per_voxel", "ramp_steps", "palette_size"]:
		if args.has(key):
			var number: Variant = args[key]
			if not (number is int or number is float):
				return false
			settings[key] = int(number)
	if args.has("dither_strength"):
		var strength: Variant = args["dither_strength"]
		if not (strength is int or strength is float):
			return false
		var amount := clampf(float(strength), 0.0, 1.0)
		settings["dither_strength"] = amount
		settings["dither"] = amount > 0.0
	return true


func _frame_indices_arg(args: Dictionary, limit := 64) -> Array:
	var document := State.document
	if document == null:
		return []
	var frames_value: Variant = args.get("frames", null)
	if frames_value != null and not frames_value is Array:
		return []
	if args.has("frame") and not (args["frame"] is int or args["frame"] is float):
		return []
	if frames_value is Array:
		var source: Array = frames_value
		if source.is_empty() or source.size() > limit:
			return []
		var indices: Array = []
		for value in source:
			if not (value is int or value is float):
				return []
			var index := int(value)
			if index < 0 or index >= document.frames.size():
				return []
			indices.append(index)
		return indices
	var index := _int_arg(args, "frame", State.current_frame)
	if index < 0 or index >= document.frames.size():
		return []
	return [index]


func _frame_error(index := -1) -> String:
	var document := State.document
	if document == null:
		return "No document is open."
	var count := document.frames.size()
	if index < 0 or count == 0:
		return "The open document is %s with %d frames. Pass frame indices from 0 to %d." % [
			document.get_file_name(), count, count - 1,
		]
	return "The open document is %s with %d frames. Frame %d does not exist." % [
		document.get_file_name(), count, index,
	]


func _tags_json() -> Array:
	var tags: Array = []
	for index in range(State.document.tags.size()):
		var tag := State.document.tags[index]
		tags.append({
			"tag": index,
			"name": tag.name,
			"from": tag.from,
			"to": tag.to,
			"mode": tag.loop_mode,
			"mode_name": _tag_loop_name(tag.loop_mode),
			"repeats": tag.repeats,
		})
	return tags


func _palette_json() -> Array:
	var entries: Array = []
	for index in range(State.document.palette.size()):
		entries.append({"index": index, "material": MCPJson.material_json(State.document.palette[index])})
	return entries


func _scan_frame(frame: VoxelFrame) -> Dictionary:
	var result := {"cells": {}, "materials": {}, "truncated": false, "occupied": 0}
	if frame == null:
		return result
	var total := frame.count()
	result["occupied"] = total
	if total > MAX_SCAN_CELLS:
		result["truncated"] = true
		return result
	var cells: Dictionary = result["cells"]
	var materials: Dictionary = result["materials"]
	for chunk_value in frame.chunks.values():
		var chunk: VoxelFrame.Chunk = chunk_value
		var entries := {}
		var material_count: int = chunk.materials.size() / VoxelFrame.MATERIAL_STRIDE
		for id in range(1, material_count + 1):
			var material: PackedFloat32Array = chunk.materials.slice((id - 1) * VoxelFrame.MATERIAL_STRIDE, id * VoxelFrame.MATERIAL_STRIDE)
			var key := MCPJson.material_key(material)
			entries[id] = {"key": key, "json": MCPJson.material_json(material)}
		for cell in chunk.world_cells():
			var id: int = chunk.material_id(cell)
			var entry: Dictionary = entries.get(id, {})
			if entry.is_empty():
				continue
			var key: String = entry["key"]
			cells[cell] = key
			var histogram: Dictionary
			if materials.has(key):
				histogram = materials[key]
			else:
				histogram = {"key": key, "material": entry["json"], "cells": 0, "min": cell, "max": cell}
				materials[key] = histogram
			histogram["cells"] = int(histogram["cells"]) + 1
			var old_min: Vector3i = histogram["min"]
			var old_max: Vector3i = histogram["max"]
			histogram["min"] = Vector3i(mini(old_min.x, cell.x), mini(old_min.y, cell.y), mini(old_min.z, cell.z))
			histogram["max"] = Vector3i(maxi(old_max.x, cell.x), maxi(old_max.y, cell.y), maxi(old_max.z, cell.z))
	return result


func _materials_json(materials: Dictionary) -> Array:
	var list: Array = []
	for histogram in materials.values():
		list.append({
			"cells": histogram.get("cells", 0),
			"bounds": MCPJson.cell_bounds_json_from_cells(histogram.get("min", Vector3i.ZERO), histogram.get("max", Vector3i.ZERO)),
			"key": histogram.get("key", ""),
		})
	list.sort_custom(_region_more_cells)
	return list


func _build_regions(cells: Dictionary, group: String, min_cells: int, max_regions: int, material_filter: String) -> Dictionary:
	var visited := {}
	var regions: Array = []
	var total_found := 0
	var small_count := 0
	for start_value in cells.keys():
		var start: Vector3i = start_value
		if visited.has(start):
			continue
		var start_key: String = cells[start]
		if not MCPJson.material_key_matches(start_key, material_filter):
			continue
		var stack: Array[Vector3i] = [start]
		visited[start] = true
		var count := 0
		var min_cell: Vector3i = start
		var max_cell: Vector3i = start
		var sum := Vector3i.ZERO
		var sum_x := 0
		var sum_y := 0
		var sum_z := 0
		var island_materials := {}
		while not stack.is_empty():
			var cell: Vector3i = stack.pop_back()
			count += 1
			sum_x += cell.x
			sum_y += cell.y
			sum_z += cell.z
			min_cell = Vector3i(mini(min_cell.x, cell.x), mini(min_cell.y, cell.y), mini(min_cell.z, cell.z))
			max_cell = Vector3i(maxi(max_cell.x, cell.x), maxi(max_cell.y, cell.y), maxi(max_cell.z, cell.z))
			var key: String = cells[cell]
			island_materials[key] = int(island_materials.get(key, 0)) + 1
			for offset in REGION_NEIGHBORS:
				var next: Vector3i = cell + offset
				if visited.has(next) or not cells.has(next):
					continue
				if group == "material" and cells[next] != key:
					continue
				if not MCPJson.material_key_matches(cells[next], material_filter):
					continue
				visited[next] = true
				stack.append(next)
		total_found += 1
		if count < min_cells:
			small_count += 1
			continue
		regions.append({
			"cells": count,
			"min": min_cell,
			"max": max_cell,
			"sum": Vector3(sum_x, sum_y, sum_z),
			"materials": island_materials,
		})
	regions.sort_custom(_region_more_cells)
	var truncated := regions.size() > max_regions
	if truncated:
		regions.resize(max_regions)
	var output: Array = []
	for index in range(regions.size()):
		var region: Dictionary = regions[index]
		var count := int(region["cells"])
		var sum: Vector3 = region["sum"]
		var center := Vector3i(floori(sum.x / count), floori(sum.y / count), floori(sum.z / count))
		var region_data := {
			"id": index,
			"cells": count,
			"bounds": MCPJson.cell_bounds_json_from_cells(region["min"], region["max"]),
			"center": MCPJson.json_cell(center),
		}
		var island_materials: Dictionary = region["materials"]
		var material_list: Array = []
		for key in island_materials:
			material_list.append({
				"cells": island_materials[key],
				"key": key,
			})
		material_list.sort_custom(_region_more_cells)
		if group == "material":
			if not material_list.is_empty():
				region_data["key"] = material_list[0]["key"]
		else:
			if material_list.size() > 4:
				material_list.resize(4)
			region_data["materials"] = material_list
		output.append(region_data)
	return {
		"regions": output,
		"total": total_found,
		"truncated": truncated,
		"small_count": small_count,
	}


func _transition_json(from_index: int, to_index: int, scans: Dictionary) -> Dictionary:
	var from_scan: Dictionary = scans[from_index] if scans.has(from_index) else _scan_frame(State.get_voxel_frame(from_index))
	var to_scan: Dictionary = scans[to_index] if scans.has(to_index) else _scan_frame(State.get_voxel_frame(to_index))
	if bool(from_scan.get("truncated", false)) or bool(to_scan.get("truncated", false)):
		return {"from": from_index, "to": to_index, "truncated": true}
	var from_cells: Dictionary = from_scan.get("cells", {})
	var to_cells: Dictionary = to_scan.get("cells", {})
	var added := {}
	var removed := {}
	var changed := {}
	for cell in to_cells:
		if not from_cells.has(cell):
			added[cell] = true
		elif from_cells[cell] != to_cells[cell]:
			changed[cell] = true
	for cell in from_cells:
		if not to_cells.has(cell):
			removed[cell] = true
	return {
		"from": from_index,
		"to": to_index,
		"added": added.size(),
		"removed": removed.size(),
		"changed": changed.size(),
		"added_bounds": MCPJson.bounds_of_dictionaries([added]),
		"removed_bounds": MCPJson.bounds_of_dictionaries([removed]),
		"bounds": MCPJson.bounds_of_dictionaries([added, removed, changed]),
	}


func _model_sheet(args: Dictionary) -> Dictionary:
	var forwarded := args.duplicate()
	forwarded["views"] = MODEL_SHEET_VIEWS
	if not forwarded.has("frame"):
		forwarded["frame"] = 0
	if not forwarded.has("columns"):
		forwarded["columns"] = 4
	return await _screenshot(forwarded)


func _sprite_check(args: Dictionary) -> Dictionary:
	var path := _image_path(args.get("path", null))
	if path.is_empty():
		return _tool_error("path must be an absolute path or a res:// path.")
	if not FileAccess.file_exists(path):
		return _tool_error("The file does not exist.")
	var image: Image = null
	if path.begins_with("res://"):
		image = Image.new()
		if image.load(path) != OK:
			return _tool_error("The image could not be read.")
	else:
		image = Image.load_from_file(path)
		if image == null:
			return _tool_error("The image could not be read.")
	if image.is_compressed():
		if image.decompress() != OK:
			return _tool_error("The image could not be read.")
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)
	var measured := SPRITE_CHECK.measure(image)
	if measured.is_empty():
		return _tool_error("The image has no opaque pixels.")
	return _tool_ok({
		"file": path.get_file(),
		"size": "%dx%d" % [image.get_width(), image.get_height()],
		"opaque": int(measured.get("opaque", 0)),
		"unique": int(measured.get("unique", 0)),
		"isolated": _percent(measured.get("isolated", 0.0)),
		"largest": _percent(measured.get("largest", 0.0)),
		"flat": _percent(measured.get("flat", 0.0)),
		"dark": _percent(measured.get("dark", 0.0)),
	})


func _screenshot_frame(source: VoxelFrame, clip_box: Variant) -> VoxelFrame:
	if source == null or clip_box == null:
		return source
	var box: Array = clip_box
	var start: Vector3i = box[0]
	var end: Vector3i = box[1]
	var clipped := VoxelFrame.new()
	clipped.delay_ms = source.delay_ms
	for position in source.positions():
		if position.x < start.x or position.x > end.x:
			continue
		if position.y < start.y or position.y > end.y:
			continue
		if position.z < start.z or position.z > end.z:
			continue
		clipped.set_cell(position, source.get_material(position))
	return clipped


func _screenshot(args: Dictionary) -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return _tool_error("The screenshot needs a visible editor window.")
	var size := 256
	var size_value: Variant = args.get("size", 256)
	if size_value is int or size_value is float:
		size = clampi(int(size_value), 64, 1024)
	var inline := false
	var inline_value: Variant = args.get("inline", false)
	if inline_value is bool:
		inline = inline_value
	var path := "user://mcp_screenshot.png"
	var path_value: Variant = args.get("path", null)
	if path_value is String and not String(path_value).strip_edges().is_empty():
		var requested := _document_path(path_value)
		if requested.is_empty() or requested.get_extension().to_lower() != "png":
			return _tool_error("path must be an absolute path ending in .png.")
		path = requested
		_ensure_output_folder(path)
	var orthographic := true
	var ortho_value: Variant = args.get("orthographic", true)
	if ortho_value is bool:
		orthographic = ortho_value
	var environment := true
	var environment_value: Variant = args.get("environment", true)
	if environment_value is bool:
		environment = environment_value
	var shadows := true
	var shadows_value: Variant = args.get("shadows", true)
	if shadows_value is bool:
		shadows = shadows_value
	var shaded := true
	var shaded_value: Variant = args.get("shaded", true)
	if shaded_value is bool:
		shaded = shaded_value
	var wireframe := false
	var wireframe_value: Variant = args.get("wireframe", false)
	if wireframe_value is bool:
		wireframe = wireframe_value
	var focus_value: Variant = args.get("focus", null)
	var focus_bounds: Variant = null
	if focus_value != null:
		var focus_box: Variant = MCPJson.parse_box(focus_value)
		if focus_box == null:
			return _tool_error("focus must be [x0, y0, z0, x1, y1, z1] with min <= max.")
		var focus_array: Array = focus_box
		var focus_start: Vector3i = focus_array[0]
		var focus_end: Vector3i = focus_array[1]
		focus_bounds = AABB(Vector3(focus_start) - Vector3(0.5, 0.5, 0.5), Vector3(focus_end - focus_start + Vector3i.ONE))
	var clip_value: Variant = args.get("clip", null)
	var clip_box: Variant = null
	if clip_value != null:
		clip_box = MCPJson.parse_box(clip_value)
		if clip_box == null:
			return _tool_error("clip must be [x0, y0, z0, x1, y1, z1] with min <= max.")
	var views: Array = []
	var views_value: Variant = args.get("views", null)
	if views_value is Array:
		var view_source: Array = views_value
		if view_source.is_empty() or view_source.size() > 8:
			return _tool_error("views must hold 1 to 8 view names.")
		for value in view_source:
			if not (value is String) or not _named_view(str(value)):
				return _tool_error("views must name isometric, low, front, back, left, right, top, or bottom.")
			views.append(str(value))
	var frames: Array = []
	var frames_value: Variant = args.get("frames", null)
	if frames_value is Array:
		var frame_source: Array = frames_value
		if frame_source.is_empty() or frame_source.size() > 16:
			return _tool_error("frames must hold 1 to 16 frame indices.")
		for value in frame_source:
			if not (value is int or value is float):
				return _tool_error("frames must hold integers.")
			var index := int(value)
			if State.get_voxel_frame(index) == null:
				return _tool_error(_frame_error(index))
			frames.append(index)
	var frame_index := _int_arg(args, "frame", State.current_frame)
	if State.get_voxel_frame(frame_index) == null:
		return _tool_error(_frame_error(frame_index))
	var view := "isometric"
	var view_value: Variant = args.get("view", "isometric")
	if view_value is String:
		view = str(view_value)
	if not _named_view(view) and view != "current":
		return _tool_error("view must name isometric, low, front, back, left, right, top, bottom, or current.")
	if frames.is_empty():
		frames = [frame_index]
	if views.is_empty():
		views = [view]
	var is_contact := views.size() > 1
	var is_storyboard := frames.size() > 1
	if is_contact and is_storyboard:
		return _tool_error("Use views or frames, not both.")
	if (is_contact or is_storyboard) and (views.has("current") or view == "current"):
		return _tool_error("The current view is not supported with views or frames.")
	if view == "current" and focus_value != null:
		return _tool_error("focus is not supported with the current view.")
	var frame_cache := {}
	for index in frames:
		frame_cache[index] = _screenshot_frame(State.get_voxel_frame(index), clip_box)
	var bounds := AABB()
	if focus_bounds != null:
		bounds = focus_bounds
	elif is_storyboard:
		for index in frames:
			var frame: VoxelFrame = frame_cache[index]
			var box := frame.get_bounds()
			if box.has_volume():
				bounds = bounds.merge(box) if bounds.has_volume() else box
	else:
		bounds = frame_cache[frames[0]].get_bounds()
	if not bounds.has_volume():
		if clip_box != null:
			return _tool_error("The clipped region is empty.")
		return _tool_error("The selected frames are empty.")
	var count := maxi(frames.size(), views.size())
	var columns := _int_arg(args, "columns", 0)
	if columns <= 0:
		columns = ceili(sqrt(float(count)))
	columns = clampi(columns, 1, 8)
	var rows := ceili(float(count) / float(columns))
	var gap := 4
	var max_edge := 4096
	var max_tile := maxi(64, (max_edge - (maxi(columns, rows) - 1) * gap) / maxi(columns, rows))
	size = mini(size, max_tile)
	var composite_width := columns * size + (columns - 1) * gap
	var composite_height := rows * size + (rows - 1) * gap
	var composite := Image.create(composite_width, composite_height, false, Image.FORMAT_RGBA8)
	composite.fill(Color(0.118, 0.122, 0.133, 1.0))
	var document := State.document
	var viewport: SubViewport = SCREENSHOT_VIEWPORT.instantiate()
	viewport.size = Vector2i(size, size)
	VoxelImageRenderer.add_child(viewport)
	var renderer: VoxelRenderer = viewport.get_node("%VoxelRenderer")
	var camera: Camera3D = viewport.get_node("Node3D/Camera3D")
	var light: DirectionalLight3D = viewport.get_node("Node3D/Light")
	camera.current = true
	renderer.unshaded = not shaded
	viewport.debug_draw = Viewport.DEBUG_DRAW_WIREFRAME if wireframe else Viewport.DEBUG_DRAW_DISABLED
	if environment:
		var environment_node: WorldEnvironment = viewport.get_node("Node3D/WorldEnvironment")
		environment_node.environment = environment_node.environment.duplicate()
		VoxelImageRenderer.apply_saved_lighting(light, environment_node.environment, document.lighting_settings)
	light.shadow_enabled = shadows
	var tile_index := 0
	var reported_orthographic := orthographic
	for row in range(rows):
		for column in range(columns):
			if tile_index >= count:
				break
			var tile_frame: int = int(frames[tile_index] if is_storyboard else frames[0])
			var tile_view: String = str(views[tile_index] if is_contact else views[0])
			var frame: VoxelFrame = frame_cache[tile_frame]
			if frame == null:
				viewport.free()
				return _tool_error(_frame_error(tile_frame))
			renderer.source_frame = frame.copy_frame()
			if tile_view == "current":
				if not _apply_editor_camera(camera):
					viewport.free()
					return _tool_error("The editor camera is not available.")
				reported_orthographic = camera.projection == Camera3D.PROJECTION_ORTHOGONAL
			else:
				var angles := _view_angles(tile_view)
				VoxelImageRenderer.frame_camera(camera, bounds, angles.x, angles.y, orthographic)
			VoxelImageRenderer.apply_directional_shadow(light, camera, bounds)
			await get_tree().process_frame
			var deadline := Time.get_ticks_msec() + 10000
			while not renderer.is_settled() and Time.get_ticks_msec() < deadline:
				await get_tree().process_frame
				if State.document != document:
					viewport.free()
					return _tool_error("The document changed before the screenshot finished.")
			for draw in 2:
				viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
				await RenderingServer.frame_post_draw
			var image := viewport.get_texture().get_image()
			image.convert(Image.FORMAT_RGBA8)
			var target := Vector2i(column * (size + gap), row * (size + gap))
			composite.blend_rect(image, Rect2i(Vector2i.ZERO, image.get_size()), target)
			tile_index += 1
	viewport.free()
	var error := composite.save_png(path)
	if error != OK:
		return _tool_error("The screenshot could not be saved: " + error_string(error))
	var info := {
		"path": ProjectSettings.globalize_path(path),
		"width": composite_width,
		"height": composite_height,
		"tile_size": size,
		"columns": columns,
		"rows": rows,
		"revision": _revision,
		"bounds": MCPJson.cell_bounds_json(bounds),
		"orthographic": reported_orthographic,
		"environment": environment,
		"shadows": shadows,
		"shaded": shaded,
		"wireframe": wireframe,
	}
	if clip_box != null:
		var clip_array: Array = clip_box
		var clip_start: Vector3i = clip_array[0]
		var clip_end: Vector3i = clip_array[1]
		info["clip"] = [clip_start.x, clip_start.y, clip_start.z, clip_end.x, clip_end.y, clip_end.z]
	if is_storyboard:
		info["frames"] = frames
		info["view"] = views[0]
	elif is_contact:
		info["views"] = views
		info["frame"] = frames[0]
	else:
		info["frame"] = frames[0]
		info["view"] = views[0]
	if not inline:
		return _tool_ok(info)
	var png := composite.save_png_to_buffer()
	return {
		"content": [
			{"type": "image", "data": Marshalls.raw_to_base64(png), "mimeType": "image/png"},
			{"type": "text", "text": JSON.stringify(info)},
		],
		"structuredContent": info,
	}


func _named_view(view: String) -> bool:
	return ["isometric", "low", "front", "back", "left", "right", "top", "bottom"].has(view)


func _view_angles(view: String) -> Vector2:
	match view:
		"front":
			return Vector2(0.0, 0.0)
		"back":
			return Vector2(180.0, 0.0)
		"left":
			return Vector2(90.0, 0.0)
		"right":
			return Vector2(-90.0, 0.0)
		"top":
			return Vector2(0.0, 89.9)
		"bottom":
			return Vector2(0.0, -89.9)
		"low":
			return Vector2(-35.0, 18.0)
	return Vector2(-45.0, 45.0)


func _apply_editor_camera(camera: Camera3D) -> bool:
	var main: Node = _main if is_instance_valid(_main) else null
	if main == null and State.context != null and is_instance_valid(State.context.main):
		main = State.context.main
	var editor_viewport: Node = null
	if main != null:
		editor_viewport = main.get_node_or_null("%Viewport")
	var editor_camera: Camera3D = null
	if editor_viewport != null:
		editor_camera = editor_viewport.get_node_or_null("%CameraRig") as Camera3D
	if editor_camera == null:
		return false
	camera.transform = editor_camera.global_transform
	camera.projection = editor_camera.projection
	camera.fov = editor_camera.fov
	camera.size = editor_camera.size
	camera.near = editor_camera.near
	camera.far = editor_camera.far
	return true


func _new_document() -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var index := State.open_tab(State.new_document())
	if State.active_tab != index:
		return _tool_error("The document opened but could not become current.")
	return _tool_ok({"tab": index, "frames": 1})


func _save_document(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var path := _save_path(args)
	if path.is_empty():
		return _tool_error("path must be an absolute path ending in .lve or .lve.png.")
	var copy := false
	if args.has("path"):
		var copy_value: Variant = args.get("copy", true)
		if copy_value is bool:
			copy = copy_value
	var extension := path.get_extension().to_lower()
	var document := State.document
	var encoded := document.encode_document()
	if encoded.is_empty():
		return _tool_error("The document exceeds the format limits or contains invalid data.")
	var preview: Image = null
	if extension == "png":
		if DisplayServer.get_name() == "headless":
			return _tool_error("The PNG preview needs a visible editor window.")
		var operation := State.begin_operation("Rendering preview", -1, true, self)
		preview = await VoxelImageRenderer.render_document_preview(document)
		State.finish_operation(operation)
		if State.document != document:
			return _tool_error("The document changed before the save finished.")
		if preview == null:
			return _tool_error("The preview could not be rendered.")
	var folder := path.get_base_dir()
	if not folder.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	var error := document.save_file(path, preview, encoded)
	if error != OK:
		return _tool_error("The document could not be saved to %s: %s" % [
			ProjectSettings.globalize_path(path), error_string(error),
		])
	if not copy:
		State.record_saved(document, path)
	return _tool_ok({
		"path": ProjectSettings.globalize_path(path),
		"copy": copy,
		"main_path": ProjectSettings.globalize_path(document.edit_save_path) if not document.edit_save_path.is_empty() else "",
		"dirty": document.edit_dirty,
	})


func _open_document(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var path := _document_path(args.get("path", ""))
	if path.is_empty():
		return _tool_error("path must be an absolute path to a .lve or .lve.png file.")
	var document := VoxelDocument.load_file(path)
	if document == null:
		return _tool_error("The document could not be opened.")
	var index := State.open_tab(document)
	if State.active_tab != index:
		return _tool_error("The document opened but could not become current.")
	State.record_opened(document, path)
	return _tool_ok({
		"tab": index,
		"frames": document.frames.size(),
		"path": ProjectSettings.globalize_path(path),
	})


func _document_path(value: Variant) -> String:
	if not (value is String):
		return ""
	var path: String = String(value).strip_edges()
	if path.is_empty():
		return ""
	if path.begins_with("user://") or path.begins_with("res://"):
		return ""
	return path if path.is_absolute_path() else ""


func _image_path(value: Variant) -> String:
	if not (value is String):
		return ""
	var path: String = String(value).strip_edges()
	if path.is_empty():
		return ""
	if path.begins_with("res://"):
		return path
	return path if path.is_absolute_path() else ""


func _percent(value: Variant) -> String:
	return "%.1f%%" % (float(value) * 100.0)


func _save_path(args: Dictionary) -> String:
	var value: Variant = args.get("path", null)
	if value is String and not String(value).strip_edges().is_empty():
		var path := _document_path(value)
		if path.is_empty():
			return ""
		var extension := path.get_extension().to_lower()
		if extension.is_empty():
			return path + ".lve"
		return path if extension == "lve" or extension == "png" else ""
	var document := State.document
	if document == null:
		return ""
	if not document.edit_save_path.is_empty():
		return document.edit_save_path
	var name := document.get_file_name()
	if name.is_empty():
		name = "Untitled"
	if name.get_extension().is_empty():
		name += ".lve"
	return ProjectSettings.globalize_path("user://" + name)


func _export_path(value: Variant, extensions: Array) -> String:
	var path := _document_path(value)
	if path.is_empty():
		return ""
	var extension := path.get_extension().to_lower()
	if extension.is_empty():
		return path + "." + str(extensions[0])
	return path if extensions.has(extension) else ""


func _export_output_path(args: Dictionary, extensions: Array) -> String:
	var value: Variant = args.get("path", null)
	if value is String and not String(value).strip_edges().is_empty():
		return _export_path(value, extensions)
	var document := State.document
	var name := document.get_file_name() if document != null else ""
	if name.is_empty():
		name = "Untitled"
	var base := name.get_basename()
	if document != null and not document.edit_save_path.is_empty():
		var folder := ProjectSettings.globalize_path(document.edit_save_path).get_base_dir()
		if not folder.is_empty():
			return _export_path(folder.path_join(base), extensions)
	return _export_path(ProjectSettings.globalize_path("user://" + base), extensions)


func _export_error(error: Error) -> String:
	match error:
		ERR_BUSY:
			return "The editor is busy with another export or edit. Retry."
		ERR_UNAVAILABLE:
			return "The export needs a visible editor window."
		ERR_INVALID_PARAMETER:
			return "The export settings are invalid."
	return "The export failed: " + error_string(error)


func _ensure_output_folder(path: String) -> void:
	var folder := path.get_base_dir()
	if not folder.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))


func _restore_export_playback(was_playing: bool, was_frame: int) -> void:
	if not was_playing or State.is_playing:
		return
	State.is_playing = true
	State.current_frame = was_frame


func _get_export_settings() -> Dictionary:
	var plugin := _plugin("ExportPlugin")
	if plugin == null:
		return _tool_error("The export plugin is not available.")
	var settings_value: Variant = plugin.call("current_export_settings")
	if not (settings_value is Dictionary):
		return _tool_error("The export settings are not available.")
	var settings: Dictionary = settings_value
	var sprite: Dictionary = settings.get("sprite", {}).duplicate()
	var document := State.document
	var document_path := ""
	if document != null and not document.edit_save_path.is_empty():
		document_path = ProjectSettings.globalize_path(document.edit_save_path)
	return _tool_ok({
		"revision": _revision,
		"document_path": document_path,
		"model_path": ProjectSettings.globalize_path(_export_output_path({}, ["glb", "gltf"])),
		"sprite_path": ProjectSettings.globalize_path(_export_output_path({}, ["png"])),
		"sprite": sprite,
		"model": settings.get("model", {}),
	})


func _get_workspace() -> Dictionary:
	var document := State.document
	if document == null:
		return _tool_error("No document is open.")
	return _tool_ok(MCPWorkspace.data(document, _revision))


func _set_workspace(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var document := State.document
	if document == null:
		return _tool_error("No document is open.")
	if not (args.has("camera") or args.has("lighting") or args.has("view") or args.has("export") or args.has("playing")):
		return _tool_error("Pass camera, lighting, view, export, or playing.")
	var camera := {}
	var lighting := {}
	var view := {}
	var export := {}
	if args.has("camera"):
		var camera_value: Variant = MCPWorkspace.camera(args["camera"])
		if camera_value == null:
			return _tool_error("camera must hold a [x, y, z] target and finite angles and distances.")
		camera = camera_value
	if args.has("lighting"):
		var lighting_value: Variant = MCPWorkspace.lighting(args["lighting"], false)
		if lighting_value == null:
			return _tool_error("lighting must hold valid basis vectors, colors, strengths, and flags.")
		lighting = lighting_value
	if args.has("view"):
		var view_value: Variant = args["view"]
		if not (view_value is Dictionary):
			return _tool_error("view must hold valid grid, wireframe, orthographic, and view_mode values.")
		var view_data: Dictionary = view_value
		MCPWorkspace.coerce_whole_ints(view_data, ["view_mode"])
		if not VoxelDocument.valid_view_settings(view_data):
			return _tool_error("view must hold valid grid, wireframe, orthographic, and view_mode values.")
		view_data.erase("environment_open")
		view = view_data
	if args.has("export"):
		var export_value: Variant = MCPWorkspace.export(args["export"], document.tags.size())
		if export_value == null:
			return _tool_error("export must hold valid export settings, with a complete lighting entry when it is present.")
		export = export_value
	var playing := false
	if args.has("playing"):
		var playing_value: Variant = args["playing"]
		if not (playing_value is bool):
			return _tool_error("playing must be a boolean.")
		playing = playing_value
	if args.has("camera"):
		document.edit_camera = camera
	if args.has("lighting"):
		document.lighting_settings = lighting
	if args.has("view"):
		document.view_settings = view
	if args.has("export"):
		document.export_settings = export
	if args.has("playing"):
		State.is_playing = playing
	_apply_workspace(args, lighting)
	return _tool_ok(MCPWorkspace.data(document, _revision))


func _apply_workspace(args: Dictionary, lighting: Dictionary = {}) -> void:
	var viewport: Node = State.context.viewport_scene if State.context != null else null
	if viewport != null:
		if args.has("camera"):
			var rig := viewport.get_node_or_null("%CameraRig")
			if rig != null and rig.has_method("configure"):
				rig.call("configure")
		if args.has("view") and viewport.has_method("apply_document_view"):
			viewport.call("apply_document_view")
		if args.has("lighting"):
			if State.document != null:
				State.document.lighting_settings = lighting
			if viewport.has_method("apply_document_lighting"):
				viewport.call("apply_document_lighting")
	if args.has("export"):
		var plugin := _plugin("ExportPlugin")
		if plugin != null and plugin.has_method("apply_document_export_settings"):
			plugin.call("apply_document_export_settings")


func _export_model(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var plugin := _plugin("ExportPlugin")
	if plugin == null:
		return _tool_error("The export plugin is not available.")
	var path := _export_output_path(args, ["glb", "gltf"])
	if path.is_empty():
		return _tool_error("path must be an absolute path ending in .glb or .gltf.")
	var tag := _int_arg(args, "tag", -1)
	if tag < -1 or tag >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var frames := State.get_frame_count()
	var names: Array = []
	if tag >= 0:
		var tag_data := State.document.tags[tag]
		frames = tag_data.to - tag_data.from + 1
		names.append(tag_data.name)
	else:
		for tag_data in State.document.tags:
			names.append(tag_data.name)
	var settings := {"tag": tag}
	for key in ["center", "smooth_normals", "unlit", "textured"]:
		if args.has(key):
			settings[key] = _bool_arg(args, key, false)
	_ensure_output_folder(path)
	var error_value: Variant = await plugin.call("export_gltf_settings", path, settings)
	var error: Error = error_value if error_value is int else ERR_UNAVAILABLE
	if error != OK:
		return _tool_error(_export_error(error))
	return _tool_ok({
		"path": ProjectSettings.globalize_path(path),
		"format": path.get_extension().to_lower(),
		"frames": frames,
		"tags": names,
		"revision": _revision,
	})


func _export_sprite_sheet(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var plugin := _plugin("ExportPlugin")
	if plugin == null:
		return _tool_error("The export plugin is not available.")
	var path := _export_output_path(args, ["png"])
	if path.is_empty():
		return _tool_error("path must be an absolute path ending in .png.")
	var tag := _int_arg(args, "tag", -1)
	if tag < -1 or tag >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var first := _int_arg(args, "first_frame", 0)
	var last := _int_arg(args, "last_frame", State.get_frame_count() - 1)
	var current_value: Variant = plugin.call("current_export_settings")
	var settings: Dictionary = current_value.get("sprite", {}).duplicate() if current_value is Dictionary else {}
	settings.erase("tile_size")
	settings["tag_name"] = ""
	if tag >= 0:
		var tag_data := State.document.tags[tag]
		first = tag_data.from
		last = tag_data.to
		settings["tag_name"] = tag_data.name
	if first < 0 or last < first or last >= State.get_frame_count():
		return _tool_error("first_frame and last_frame must name frames in order.")
	settings["first_frame"] = first
	settings["last_frame"] = last
	for key in ["orthographic", "center", "metadata", "normal", "specular"]:
		if args.has(key):
			settings[key] = _bool_arg(args, key, false)
	if not _apply_sprite_options(args, settings):
		return _tool_error("pixels_per_voxel, ramp_steps, and palette_size must be whole numbers in range. The flags must be booleans, and dither_strength must be a number from zero to one.")
	if args.has("tile_size"):
		var tile_arg := _int_arg(args, "tile_size", 0)
		if tile_arg < 1 or tile_arg > 1024:
			return _tool_error("tile_size must be a whole number between 1 and 1024.")
		settings["tile_size"] = tile_arg
	if args.has("view"):
		var view_arg := str(args["view"])
		if not EXPORT_PLUGIN_SCRIPT.VIEW_KEYS.has(view_arg):
			return _tool_error("view must be current, isometric, front, back, left, right, top, or bottom.")
		settings["view"] = view_arg
	if args.has("views"):
		var views_arg: Variant = args["views"]
		if not (views_arg is int or views_arg is float):
			return _tool_error("views must be a whole number.")
		settings["views"] = clampi(int(views_arg), 1, 16)
	var tile_size := int(settings.get("tile_size", 64))
	var views := int(settings.get("views", 1))
	var view := str(settings.get("view", "isometric"))
	var metadata := bool(settings.get("metadata", true))
	var normal := bool(settings.get("normal", false))
	var specular := bool(settings.get("specular", false))
	_ensure_output_folder(path)
	var was_playing := State.is_playing
	var was_frame := State.current_frame
	var error_value: Variant = await plugin.call("export_sprite_sheet_settings", path, settings)
	_restore_export_playback(was_playing, was_frame)
	var error: Error = error_value if error_value is int else ERR_UNAVAILABLE
	if error != OK:
		return _tool_error(_export_error(error))
	var frames := last - first + 1
	var layout_value: Variant = plugin.call("sprite_layout", settings)
	var layout: Dictionary = layout_value if layout_value is Dictionary else {}
	var size: Vector2i = layout.get("size", Vector2i(tile_size, tile_size))
	var tile: Vector2i = layout.get("tile_size", Vector2i(tile_size, tile_size))
	var dither_strength := clampf(float(settings.get("dither_strength", 1.0 if bool(settings.get("dither", false)) else 0.0)), 0.0, 1.0)
	return _tool_ok({
		"path": ProjectSettings.globalize_path(path),
		"metadata_path": ProjectSettings.globalize_path(path.get_basename() + ".json") if metadata else "",
		"normal": normal,
		"normal_path": ProjectSettings.globalize_path(EXPORT_PLUGIN_SCRIPT.normal_path(path)) if normal else "",
		"specular": specular,
		"specular_path": ProjectSettings.globalize_path(EXPORT_PLUGIN_SCRIPT.specular_path(path)) if specular else "",
		"width": size.x,
		"height": size.y,
		"tile_size": maxi(tile.x, tile.y),
		"pixels_per_voxel": int(settings.get("pixels_per_voxel", 1)),
		"pixel_art": bool(settings.get("pixel_art", true)),
		"ramp_steps": int(settings.get("ramp_steps", 4)),
		"dither": dither_strength > 0.0,
		"dither_strength": dither_strength,
		"palette": bool(settings.get("palette", false)),
		"palette_size": int(settings.get("palette_size", 32)),
		"frames": frames,
		"views": views,
		"view": view,
		"revision": _revision,
	})


func _export_gif(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var plugin := _plugin("ExportPlugin")
	if plugin == null:
		return _tool_error("The export plugin is not available.")
	var path := _export_output_path(args, ["gif"])
	if path.is_empty():
		return _tool_error("path must be an absolute path ending in .gif.")
	var tag := _int_arg(args, "tag", -1)
	if tag < -1 or tag >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var first := _int_arg(args, "first_frame", 0)
	var last := _int_arg(args, "last_frame", State.get_frame_count() - 1)
	var current_value: Variant = plugin.call("current_export_settings")
	var settings: Dictionary = current_value.get("sprite", {}).duplicate() if current_value is Dictionary else {}
	settings.erase("tile_size")
	settings.erase("normal")
	settings.erase("specular")
	settings.erase("specular_intensity")
	if tag >= 0:
		var tag_data := State.document.tags[tag]
		first = tag_data.from
		last = tag_data.to
	if first < 0 or last < first or last >= State.get_frame_count():
		return _tool_error("first_frame and last_frame must name frames in order.")
	settings["first_frame"] = first
	settings["last_frame"] = last
	for key in ["orthographic", "center"]:
		if args.has(key):
			settings[key] = _bool_arg(args, key, false)
	if not _apply_sprite_options(args, settings):
		return _tool_error("pixels_per_voxel, ramp_steps, and palette_size must be whole numbers in range. The flags must be booleans, and dither_strength must be a number from zero to one.")
	if args.has("tile_size"):
		var tile_arg := _int_arg(args, "tile_size", 0)
		if tile_arg < 1 or tile_arg > 2048:
			return _tool_error("tile_size must be a whole number between 1 and 2048.")
		settings["tile_size"] = tile_arg
	if args.has("view"):
		var view_arg := str(args["view"])
		if not EXPORT_PLUGIN_SCRIPT.VIEW_KEYS.has(view_arg):
			return _tool_error("view must be current, isometric, front, back, left, right, top, or bottom.")
		settings["view"] = view_arg
	if args.has("views"):
		var views_arg: Variant = args["views"]
		if not (views_arg is int or views_arg is float):
			return _tool_error("views must be a whole number.")
		settings["views"] = clampi(int(views_arg), 1, 16)
	var tile_size := int(settings.get("tile_size", 64))
	var views := int(settings.get("views", 1))
	var view := str(settings.get("view", "isometric"))
	_ensure_output_folder(path)
	var was_playing := State.is_playing
	var was_frame := State.current_frame
	var error_value: Variant = await plugin.call("export_gif_settings", path, settings)
	_restore_export_playback(was_playing, was_frame)
	var error: Error = error_value if error_value is int else ERR_UNAVAILABLE
	if error != OK:
		return _tool_error(_export_error(error))
	var layout_value: Variant = plugin.call("sprite_layout", settings)
	var layout: Dictionary = layout_value if layout_value is Dictionary else {}
	var size: Vector2i = layout.get("size", Vector2i(tile_size, tile_size))
	var tile: Vector2i = layout.get("tile_size", Vector2i(tile_size, tile_size))
	var dither_strength := clampf(float(settings.get("dither_strength", 1.0 if bool(settings.get("dither", false)) else 0.0)), 0.0, 1.0)
	return _tool_ok({
		"path": ProjectSettings.globalize_path(path),
		"width": tile.x,
		"height": tile.y,
		"tile_size": maxi(tile.x, tile.y),
		"pixels_per_voxel": int(settings.get("pixels_per_voxel", 1)),
		"pixel_art": bool(settings.get("pixel_art", true)),
		"ramp_steps": int(settings.get("ramp_steps", 4)),
		"dither": dither_strength > 0.0,
		"dither_strength": dither_strength,
		"palette": bool(settings.get("palette", false)),
		"palette_size": int(settings.get("palette_size", 32)),
		"frames": last - first + 1,
		"views": views,
		"view": view,
		"revision": _revision,
	})


func _add_frame(args: Dictionary) -> Dictionary:
	var count := State.document.frames.size()
	var index := _int_arg(args, "index", count)
	if index < 0 or index > count:
		return _tool_error("index must be between 0 and the frame count.")
	var amount := clampi(_int_arg(args, "count", 1), 1, 256)
	State.add_frames(amount, index)
	return _tool_ok({"frame": State.current_frame, "frames": State.document.frames.size()})


func _remove_frame(args: Dictionary) -> Dictionary:
	if not args.has("frame") and not args.has("frames"):
		return _tool_error("frame or frames is required.")
	var indices := _frame_indices_arg(args, 256)
	if indices.is_empty():
		return _tool_error("frame or frames must name 1 to 256 existing frames.")
	var unique := {}
	for index in indices:
		unique[index] = true
	if unique.size() >= State.document.frames.size():
		return _tool_error("The document must keep one frame.")
	State.remove_frames(unique.keys())
	return _tool_ok({"frame": State.current_frame, "frames": State.document.frames.size()})


func _move_frame(args: Dictionary) -> Dictionary:
	var size := State.document.frames.size()
	var from := _int_arg(args, "from", State.current_frame)
	var to := _int_arg(args, "to", -1)
	var count := clampi(_int_arg(args, "count", 1), 1, 256)
	if from < 0 or from >= size or count > size - from:
		return _tool_error("from and count must name frames in the document.")
	if to < 0 or to > size - count:
		return _tool_error("to must leave room for the moved block.")
	State.move_frames(from, count, to)
	return _tool_ok({"frame": State.current_frame, "frames": size})


func _duplicate_frame() -> Dictionary:
	State.duplicate_frame()
	return _tool_ok({"frame": State.current_frame, "frames": State.document.frames.size()})


func _set_frame(args: Dictionary) -> Dictionary:
	var index := _int_arg(args, "frame", State.current_frame)
	if index < 0 or index >= State.document.frames.size():
		return _tool_error(_frame_error(index))
	State.current_frame = index
	return _tool_ok({"frame": index, "delay_ms": State.document.frames[index].delay_ms})


func _set_frame_delay(args: Dictionary) -> Dictionary:
	var ms := _int_arg(args, "ms", -1)
	if ms < 1 or ms > 10000:
		return _tool_error("ms must be between 1 and 10000.")
	var indices := _frame_indices_arg(args, 256)
	if indices.is_empty():
		return _tool_error("frame or frames must name 1 to 256 existing frames.")
	State.set_frame_delays(indices, ms)
	return _tool_ok({"frame": int(indices[0]), "frames": indices, "delay_ms": ms})


func _set_tag_loop(args: Dictionary) -> Dictionary:
	var mode := _tag_loop_mode(args.get("mode", "forward"))
	if mode < 0:
		return _tool_error("mode must be forward, reverse, ping_pong, or ping_pong_reverse.")
	var index := _int_arg(args, "tag", State.active_tag)
	if index < 0 and not State.document.tags.is_empty():
		index = 0
	if index < 0 or index >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var repeats_value: Variant = args.get("repeats", null)
	var set_repeats := repeats_value is int or repeats_value is float
	State.set_tag_loop(index, mode, clampi(int(repeats_value), 0, 1000) if set_repeats else 0, set_repeats)
	return _tool_ok(_tag_json(index, State.get_tag(index)))


func _add_tag(args: Dictionary) -> Dictionary:
	var name_value: Variant = args.get("name", "")
	if not (name_value is String):
		return _tool_error("name must be a string.")
	var tag_name: String = String(name_value).strip_edges()
	if tag_name.is_empty():
		return _tool_error("name is required.")
	var last := State.document.frames.size() - 1
	var from := _int_arg(args, "from", 0)
	var to := _int_arg(args, "to", last)
	if from < 0 or from > last or to < from or to > last:
		return _tool_error("The tag range must be inside the frames and from must not exceed to.")
	var mode := _tag_loop_mode(args.get("mode", "forward"))
	if mode < 0:
		return _tool_error("mode must be forward, reverse, ping_pong, or ping_pong_reverse.")
	State.add_tag(tag_name, from, to, mode, clampi(_int_arg(args, "repeats", 0), 0, 1000))
	var index := State.document.tags.size() - 1
	if index < 0:
		return _tool_error("The tag could not be added.")
	return _tool_ok(_tag_json(index, State.get_tag(index)))


func _remove_tag(args: Dictionary) -> Dictionary:
	var index := _int_arg(args, "tag", State.active_tag)
	if index < 0 or index >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	if State.document.tags.size() <= 1:
		return _tool_error("The document must keep one tag.")
	State.active_tag = index
	State.remove_tag()
	return _tool_ok({"tag": State.active_tag, "tags": State.document.tags.size()})


func _rename_tag(args: Dictionary) -> Dictionary:
	var index := _int_arg(args, "tag", State.active_tag)
	if index < 0 or index >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var name_value: Variant = args.get("name", "")
	if not (name_value is String) or String(name_value).strip_edges().is_empty():
		return _tool_error("name is required.")
	State.set_tag_name(index, String(name_value).strip_edges())
	return _tool_ok(_tag_json(index, State.get_tag(index)))


func _set_tag_range(args: Dictionary) -> Dictionary:
	var index := _int_arg(args, "tag", State.active_tag)
	if index < 0 or index >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	var last := State.document.frames.size() - 1
	var from := _int_arg(args, "from", -1)
	var to := _int_arg(args, "to", -1)
	if from < 0 or from > last or to < from or to > last:
		return _tool_error("The tag range must be inside the frames and from must not exceed to.")
	State.active_tag = index
	State.set_tag_range(from, to)
	return _tool_ok(_tag_json(index, State.get_tag(index)))


func _set_active_tag(args: Dictionary) -> Dictionary:
	var index := _int_arg(args, "tag", -1)
	if index < -1 or index >= State.document.tags.size():
		return _tool_error("The tag does not exist.")
	State.active_tag = index
	var tag := State.get_tag(index)
	var data := {"tag": index, "tags": State.document.tags.size()}
	if tag != null:
		data["name"] = tag.name
		data["from"] = tag.from
		data["to"] = tag.to
		data["mode"] = tag.loop_mode
		data["repeats"] = tag.repeats
	return _tool_ok(data)


func _tag_loop_mode(value: Variant) -> int:
	match str(value):
		"forward":
			return AnimationTag.LoopMode.FORWARD
		"reverse":
			return AnimationTag.LoopMode.REVERSE
		"ping_pong":
			return AnimationTag.LoopMode.PING_PONG
		"ping_pong_reverse":
			return AnimationTag.LoopMode.PING_PONG_REVERSE
		_:
			return -1


func _tag_loop_name(mode: int) -> String:
	match mode:
		AnimationTag.LoopMode.REVERSE:
			return "reverse"
		AnimationTag.LoopMode.PING_PONG:
			return "ping_pong"
		AnimationTag.LoopMode.PING_PONG_REVERSE:
			return "ping_pong_reverse"
		_:
			return "forward"


func _tag_json(index: int, tag: AnimationTag) -> Dictionary:
	if tag == null:
		return {"tag": index}
	return {
		"tag": index,
		"name": tag.name,
		"from": tag.from,
		"to": tag.to,
		"mode": tag.loop_mode,
		"mode_name": _tag_loop_name(tag.loop_mode),
		"repeats": tag.repeats,
	}


func _set_document_settings(args: Dictionary) -> Dictionary:
	if not (args.has("smooth_normals") or args.has("size")):
		return _tool_error("Pass smooth_normals or size.")
	if State.edit_busy():
		return _tool_error("The editor is busy.")
	var before_smooth := State.document.smooth_normals
	var before_size := State.document.size
	var smooth := before_smooth
	var size := before_size
	if args.has("smooth_normals"):
		var smooth_value: Variant = args["smooth_normals"]
		if not (smooth_value is bool):
			return _tool_error("smooth_normals must be a boolean.")
		smooth = smooth_value
	if args.has("size"):
		var size_value: Variant = args["size"]
		if not (size_value is Array) or size_value.size() != 3:
			return _tool_error("size must hold three integers.")
		var values: Array = size_value
		var parsed := Vector3i.ZERO
		for axis in 3:
			var value: Variant = values[axis]
			if not (value is int or value is float):
				return _tool_error("size must hold three integers.")
			var number := int(value)
			if number < 0 or number > VoxelDocument.MAX_DOCUMENT_SIZE:
				return _tool_error("size values must be from 0 to %d." % VoxelDocument.MAX_DOCUMENT_SIZE)
			parsed[axis] = number
		size = parsed
	if smooth == before_smooth and size == before_size:
		return _tool_ok({"size": [size.x, size.y, size.z], "smooth_normals": smooth, "revision": _revision})
	State.set_document_properties(smooth, size, false)
	State.commit_document_properties(before_smooth, before_size)
	return _tool_ok({
		"size": [State.document.size.x, State.document.size.y, State.document.size.z],
		"smooth_normals": State.document.smooth_normals,
		"revision": _revision,
	})


func _int_arg(args: Dictionary, key: String, fallback: int) -> int:
	var value: Variant = args.get(key, null)
	if value is int or value is float:
		return int(value)
	return fallback


func _set_tool(args: Dictionary) -> Dictionary:
	if State.active_edit() != null:
		return _tool_error("The editor has an open edit. Finish it before switching tools.")
	var tool_value: Variant = args.get("tool", "")
	if not (tool_value is String):
		return _tool_error("tool must be a string.")
	var tool_id: String = tool_value
	if not ["brush", "eraser", "paint", "fill", "eyedropper"].has(tool_id):
		return _tool_error("tool must be brush, eraser, paint, fill, or eyedropper.")
	var diameter := -1
	var diameter_value: Variant = args.get("diameter", null)
	if diameter_value is int or diameter_value is float:
		diameter = clampi(int(diameter_value), 1, 64)
	var shape := -1
	var shape_value: Variant = args.get("shape", null)
	if shape_value is String:
		match str(shape_value):
			"cube":
				shape = StampToolSettings.BrushShape.CUBE
			"sphere":
				shape = StampToolSettings.BrushShape.SPHERE
			_:
				return _tool_error("shape must be cube or sphere.")
	var pixel_perfect: Variant = args.get("pixel_perfect", null)
	var connected: Variant = args.get("connected", null)
	if tool_id == "brush" or tool_id == "eraser":
		var plugin: Node = _plugin("BrushPlugin")
		if plugin == null:
			return _tool_error("The brush plugin is not ready.")
		var settings: BrushToolSettings = plugin.get("_settings")
		if settings == null:
			return _tool_error("The brush settings are not ready.")
		settings.mode = BrushToolSettings.BrushMode.ERASER if tool_id == "eraser" else BrushToolSettings.BrushMode.PENCIL
		if diameter > 0:
			settings.diameter = diameter
		if shape >= 0:
			settings.shape = shape
		if pixel_perfect is bool:
			settings.pixel_perfect = pixel_perfect
		_activate_plugin("BrushPlugin")
	else:
		var plugin: Node = _plugin("PaintPlugin")
		if plugin == null:
			return _tool_error("The paint plugin is not ready.")
		var settings: PaintToolSettings = plugin.get("_settings")
		if settings == null:
			return _tool_error("The paint settings are not ready.")
		match tool_id:
			"fill":
				settings.tool = PaintToolSettings.Tools.FILL
			"eyedropper":
				settings.tool = PaintToolSettings.Tools.EYEDROPPER
			_:
				settings.tool = PaintToolSettings.Tools.PAINTBRUSH
		if diameter > 0:
			settings.diameter = diameter
		if shape >= 0:
			settings.shape = shape
		if pixel_perfect is bool:
			settings.pixel_perfect = pixel_perfect
		if connected is bool:
			settings.connected = connected
		_activate_plugin("PaintPlugin")
	var info := _active_tool_info()
	return _tool_ok({"tool": info.get("id", ""), "params": info.get("params", {})})


func _set_material(args: Dictionary) -> Dictionary:
	if State.active_edit() != null:
		return _tool_error("The editor has an open edit. Finish it before changing the material.")
	var material_value: Variant = _parse_material(args)
	if not (material_value is PackedFloat32Array):
		return _tool_error("Provide a valid color, palette_index, metallic, or roughness.")
	var material: PackedFloat32Array = material_value
	if not VoxelDocument.valid_material(material):
		return _tool_error("The material values must be between 0 and 1.")
	State.set_material(material)
	return _tool_ok({"material": MCPJson.material_json(material)})


func _paint_face(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var frame_index := State.current_frame
	var frame_value: Variant = args.get("frame", null)
	if frame_value is int or frame_value is float:
		frame_index = int(frame_value)
	var frame: VoxelFrame = State.get_voxel_frame(frame_index)
	if frame == null:
		return _tool_error(_frame_error(frame_index))
	var position_value: Variant = MCPJson.parse_cell(args.get("position", null))
	if position_value == null:
		return _tool_error("position must be [x, y, z].")
	var position: Vector3i = position_value
	if not frame.has(position):
		return _tool_error("The cell is empty. paint_face needs an occupied cell.")
	var face := _face_index_arg(args.get("face", null))
	if face < 0:
		return _tool_error("face must be left, right, down, up, forward, back, or a direction array such as [-1, 0, 0].")
	var clear := _bool_arg(args, "clear", false)
	var material: PackedFloat32Array = VoxelFrame.material(Color.TRANSPARENT)
	if not clear:
		var material_value: Variant = args.get("material", null)
		if material_value == null:
			return _tool_error("Provide material as a color or a material object.")
		if material_value is String:
			var color_value: Variant = MCPJson.parse_color(material_value)
			if not (color_value is Color):
				return _tool_error("material must be a color, for example #ff0000.")
			material = VoxelFrame.material(color_value)
		elif material_value is Dictionary:
			var material_args: Dictionary = material_value
			if not material_args.has("color"):
				return _tool_error("material must hold a color.")
			var parsed: Variant = _parse_material(material_args, State.current_material)
			if not (parsed is PackedFloat32Array):
				return _tool_error("material must hold a valid color, emission, metallic, or roughness.")
			material = parsed
		else:
			return _tool_error("material must be a color string or an object.")
		if not VoxelDocument.valid_material(material):
			return _tool_error("The material values must be between 0 and 1.")
	var tx := State.begin_edit(frame_index)
	if tx == null:
		return _tool_error("The editor is busy with another edit. Retry.")
	var targets: Array = State.drawing_context().expand_faces({position: true}, face, frame)
	var touched: Array[Vector3i] = []
	var seen_chunks := {}
	var changed_cells := 0
	var changed_seen := {}
	var seen_faces := {}
	for target in targets:
		var cell_position: Vector3i = target[0]
		var target_face: int = target[1]
		var face_mask: int = int(seen_faces.get(cell_position, 0))
		var face_bit := 1 << target_face
		if face_mask & face_bit:
			continue
		seen_faces[cell_position] = face_mask | face_bit
		var changed := false
		if clear:
			changed = frame.face_overrides(cell_position).has(target_face)
		else:
			changed = frame.face_material(cell_position, target_face) != material
		if clear:
			frame.clear_face_material(cell_position, target_face)
		else:
			frame.set_face_material(cell_position, target_face, material)
		if not changed:
			continue
		if not changed_seen.has(cell_position):
			changed_seen[cell_position] = true
			changed_cells += 1
		var chunk_location := VoxelFrame.chunk_position(cell_position)
		if not seen_chunks.has(chunk_location):
			seen_chunks[chunk_location] = true
			touched.append(chunk_location)
	if not touched.is_empty():
		State.chunks_changed.emit(frame_index, touched)
	if not changed_seen.is_empty():
		var affected: Array[Vector3i] = []
		for cell_position: Vector3i in changed_seen:
			affected.append(cell_position)
		State.cells_changed.emit(frame_index, affected)
	State.finish_edit(tx, "Paint face")
	return _tool_ok({
		"frame": frame_index,
		"face": face,
		"changed_cells": changed_cells,
		"chunks": touched.size(),
		"cleared": clear,
		"revision": _revision,
		"action": "Paint face",
	})


func _face_index_arg(value: Variant) -> int:
	if value is String:
		var text: String = value
		match text.to_lower():
			"left":
				return 0
			"right":
				return 1
			"down":
				return 2
			"up":
				return 3
			"forward":
				return 4
			"back":
				return 5
		return -1
	if not (value is Array):
		return -1
	var components: Array = value
	if components.size() != 3:
		return -1
	var direction: Variant = MCPJson.parse_vector(value)
	if direction == null:
		return -1
	var vector: Vector3 = direction
	var x := roundi(vector.x)
	var y := roundi(vector.y)
	var z := roundi(vector.z)
	if not is_equal_approx(vector.x, x) or not is_equal_approx(vector.y, y) or not is_equal_approx(vector.z, z):
		return -1
	if absi(x) + absi(y) + absi(z) != 1:
		return -1
	return VoxelFrame.face_index(Vector3i(x, y, z))


func _set_palette(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var value: Variant = args.get("materials", null)
	if not (value is Array):
		return _tool_error("materials must be a list of material objects.")
	var entries: Array = value
	if entries.is_empty():
		return _tool_error("materials must hold at least one entry.")
	if entries.size() > VoxelDocument.MAX_PALETTE_COLORS:
		return _tool_error("materials must hold at most %d entries." % VoxelDocument.MAX_PALETTE_COLORS)
	var base := VoxelFrame.material(Color.BLACK)
	var materials: Array[PackedFloat32Array] = []
	for index in entries.size():
		var entry_value: Variant = entries[index]
		if not (entry_value is Dictionary):
			return _tool_error("materials[%d] must be an object." % index)
		var material_value: Variant = _parse_material(entry_value, base)
		if not (material_value is PackedFloat32Array):
			return _tool_error("materials[%d] is not a valid material." % index)
		var material: PackedFloat32Array = material_value
		if not VoxelDocument.valid_material(material):
			return _tool_error("materials[%d] is not a valid material." % index)
		materials.append(material)
	if not VoxelDocument.valid_palette(materials):
		return _tool_error("materials must hold 1 to %d valid entries." % VoxelDocument.MAX_PALETTE_COLORS)
	State.set_palette(materials, "Set Palette")
	return _tool_ok({
		"palette": _palette_json(),
		"count": State.document.palette.size(),
		"revision": _revision,
	})


func _stroke(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var before_revision := _revision
	var points_value: Variant = MCPJson.parse_cells(args.get("points", null), 4096)
	if not (points_value is Array):
		return _tool_error("points must be an array of [x, y, z] cells.")
	var points: Array = points_value
	if points.is_empty():
		return _tool_error("points must hold at least one cell.")
	var info := _active_tool_info()
	var tool_id := str(info.get("id", ""))
	if tool_id == "eyedropper":
		return _tool_error("The eyedropper samples a material and writes no cells. Use set_material or select another tool.")
	var node_value: Variant = info.get("node")
	if not (node_value is VoxelTool):
		return _tool_error("Select a tool first.")
	var tool: VoxelTool = node_value
	if tool_id != "brush" and tool_id != "paint" and tool_id != "eraser":
		return _tool_error("Select brush, paint, or eraser first.")
	var first: Vector3i = points[0]
	var hit := first if tool_id == "paint" else VoxelPicking.NONE
	if not tool.driver_begin_stroke(first, hit):
		return _tool_error("The tool could not start a stroke. The editor is busy.")
	for index in range(1, points.size()):
		var point: Vector3i = points[index]
		tool.driver_stroke_to(point)
	tool.driver_end_stroke()
	var completed := await _wait_tool_idle(tool, 30000)
	if not completed:
		return _tool_error("The stroke did not complete within 30 seconds.")
	for wait_frame in 2:
		await get_tree().process_frame
	var counts := _changed_counts_since(before_revision, State.current_frame)
	return _tool_ok({
		"tool": tool_id,
		"points": points.size(),
		"revision": _revision,
		"occupied": State.get_current_voxel_frame().count() if State.get_current_voxel_frame() != null else 0,
		"changed_cells": counts["cells"],
		"changed_chunks": counts["chunks"],
		"changed_bounds": _changed_bounds_since(before_revision, State.current_frame),
	})


func _fill(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var before_revision := _revision
	var seed_value: Variant = MCPJson.parse_cell(args.get("seed", null))
	if seed_value == null:
		return _tool_error("seed must be [x, y, z].")
	var seed: Vector3i = seed_value
	var info := _active_tool_info()
	var tool_id := str(info.get("id", ""))
	var node_value: Variant = info.get("node")
	if tool_id != "fill" or not (node_value is VoxelTool):
		return _tool_error("Select the fill tool first.")
	var tool: VoxelTool = node_value
	var face := _face_index_arg(args.get("face", null))
	var error_value: Variant = tool.call("driver_fill", seed, face)
	if not (error_value is int):
		return _tool_error("The fill tool is not available.")
	var error: Error = error_value
	if error == ERR_BUSY:
		return _tool_error("The fill tool is busy.")
	if error != OK:
		return _tool_error("The seed cell is empty or invalid.")
	var completed := await _wait_tool_idle(tool, 60000)
	if not completed:
		return _tool_error("The fill did not complete within 60 seconds.")
	for wait_frame in 2:
		await get_tree().process_frame
	var counts := _changed_counts_since(before_revision, State.current_frame)
	return _tool_ok({
		"seed": MCPJson.json_cell(seed),
		"revision": _revision,
		"occupied": State.get_current_voxel_frame().count() if State.get_current_voxel_frame() != null else 0,
		"changed_cells": counts["cells"],
		"changed_chunks": counts["chunks"],
		"changed_bounds": _changed_bounds_since(before_revision, State.current_frame),
	})


func _build_shape(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var primitives_value: Variant = args.get("primitives", null)
	if not (primitives_value is Array):
		return _tool_error("primitives must be an array.")
	var entries: Array = primitives_value
	if entries.is_empty() or entries.size() > PrimitiveField.MAX_PRIMITIVES:
		return _tool_error("primitives must hold 1 to %d entries." % PrimitiveField.MAX_PRIMITIVES)
	var primitives: Array = []
	for index in range(entries.size()):
		var parsed := _parse_shape_primitive(entries[index], index)
		if parsed.has("error"):
			return _tool_error(str(parsed["error"]))
		primitives.append(parsed["primitive"])
	var op := PrimitiveField.OP_ADD
	var op_value: Variant = args.get("op", "add")
	if not (op_value is String):
		return _tool_error("op must be add, subtract, or intersect.")
	match str(op_value):
		"add":
			op = PrimitiveField.OP_ADD
		"subtract":
			op = PrimitiveField.OP_SUBTRACT
		"intersect":
			op = PrimitiveField.OP_INTERSECT
		_:
			return _tool_error("op must be add, subtract, or intersect.")
	var smooth := 0.0
	var smooth_value: Variant = args.get("smooth", null)
	if smooth_value != null:
		if not (smooth_value is int or smooth_value is float):
			return _tool_error("smooth must be a number.")
		smooth = float(smooth_value)
		if not is_finite(smooth) or smooth < 0.0:
			return _tool_error("smooth must be zero or above.")
	var shell := 0.0
	var shell_value: Variant = args.get("shell", null)
	if shell_value != null:
		if not (shell_value is int or shell_value is float):
			return _tool_error("shell must be a number.")
		shell = float(shell_value)
		if not is_finite(shell) or shell < 0.0:
			return _tool_error("shell must be zero or above.")
	var step := 1
	var step_value: Variant = args.get("step", null)
	if step_value != null:
		if not (step_value is int or step_value is float):
			return _tool_error("step must be an integer from 1 to 4.")
		step = int(step_value)
		if step < 1 or step > 4:
			return _tool_error("step must be an integer from 1 to 4.")
	var material: PackedFloat32Array = State.current_material.duplicate()
	var material_value: Variant = args.get("material", null)
	if material_value != null:
		if not (material_value is int or material_value is float):
			return _tool_error("material must be a palette index.")
		var index := int(material_value)
		var palette := State.get_palette()
		if index < 0 or index >= palette.size():
			return _tool_error("material must be a palette index from 0 to %d." % (palette.size() - 1))
		material = palette[index].duplicate()
	var label := "Build Shape"
	var label_value: Variant = args.get("label", null)
	if label_value != null:
		if not (label_value is String):
			return _tool_error("label must be a string.")
		label = str(label_value)
		if label.is_empty():
			label = "Build Shape"
	var request := {
		"primitives": primitives,
		"op": op,
		"smooth": smooth,
		"shell": shell,
		"step": step,
		"material": material,
		"label": label,
	}
	var validation := PrimitiveField.validate_request(request)
	if not validation.is_empty():
		return _tool_error(validation)
	var plugin := _plugin("PrimitivePlugin")
	if plugin == null or not plugin.has_method("build_shape"):
		return _tool_error("The primitive plugin is not ready.")
	var result_value: Variant = await plugin.call("build_shape", request)
	if not (result_value is Dictionary):
		return _tool_error("The primitive build did not return a result.")
	var result: Dictionary = result_value
	if result.has("error"):
		return _tool_error(str(result["error"]))
	var bounds_min: Vector3i = result.get("bounds_min", Vector3i.ZERO)
	var bounds_max: Vector3i = result.get("bounds_max", Vector3i.ZERO)
	var changed_min: Vector3i = result.get("changed_min", Vector3i.MAX)
	var changed_max: Vector3i = result.get("changed_max", Vector3i.MIN)
	var changed_bounds: Variant = null
	if changed_min != Vector3i.MAX and changed_max != Vector3i.MIN:
		changed_bounds = MCPJson.cell_bounds_json_from_cells(changed_min, changed_max)
	return _tool_ok({
		"applied": int(result.get("applied", 0)),
		"bounds": MCPJson.cell_bounds_json_from_cells(bounds_min, bounds_max),
		"changed_bounds": changed_bounds,
		"chunks": int(result.get("chunks", 0)),
		"revision": _revision,
		"warnings": result.get("warnings", []),
		"action": str(result.get("action", label)),
	})


func _parse_shape_primitive_rotation(data: Dictionary, index: int) -> Dictionary:
	var value: Variant = data.get("rotation", null)
	if value == null:
		return {"rotation": Quaternion.IDENTITY}
	var entries_value: Variant = value
	if not (entries_value is Array):
		return {"error": "primitives[%d] rotation must be three degree numbers." % index}
	var entries: Array = entries_value
	if entries.size() != 3:
		return {"error": "primitives[%d] rotation must be three degree numbers." % index}
	var angles := Vector3.ZERO
	for axis in 3:
		var entry: Variant = entries[axis]
		if not (entry is int or entry is float):
			return {"error": "primitives[%d] rotation must be three degree numbers." % index}
		var angle := float(entry)
		if not is_finite(angle):
			return {"error": "primitives[%d] rotation must be three degree numbers." % index}
		angles[axis] = angle
	var basis := Basis.from_euler(angles * (PI / 180.0), EULER_ORDER_XYZ)
	return {"rotation": basis.get_rotation_quaternion()}


func _parse_shape_primitive(value: Variant, index: int) -> Dictionary:
	if not (value is Dictionary):
		return {"error": "primitives[%d] must be an object." % index}
	var data: Dictionary = value
	var kind_value: Variant = data.get("kind", "")
	if not (kind_value is String):
		return {"error": "primitives[%d] kind must be box, ellipsoid, or cone." % index}
	var rotation_value := _parse_shape_primitive_rotation(data, index)
	if rotation_value.has("error"):
		return rotation_value
	var rotation: Quaternion = rotation_value["rotation"]
	match str(kind_value):
		"box":
			var center_value: Variant = MCPJson.parse_vector(data.get("center", null))
			var half_value: Variant = MCPJson.parse_vector(data.get("half_size", null))
			if center_value == null or half_value == null:
				return {"error": "primitives[%d] needs center and half_size as three numbers." % index}
			var center: Vector3 = center_value
			var half_size: Vector3 = half_value
			if half_size.x <= 0.0 or half_size.y <= 0.0 or half_size.z <= 0.0:
				return {"error": "primitives[%d] half_size values must be above zero." % index}
			var box_roundness := 0.0
			var box_roundness_value: Variant = data.get("roundness", null)
			if box_roundness_value != null:
				if not (box_roundness_value is int or box_roundness_value is float):
					return {"error": "primitives[%d] roundness must be a number from 0 to 1." % index}
				box_roundness = float(box_roundness_value)
				if not is_finite(box_roundness) or box_roundness < 0.0 or box_roundness > 1.0:
					return {"error": "primitives[%d] roundness must be a number from 0 to 1." % index}
			return {"primitive": {"kind": PrimitiveField.KIND_BOX, "center": center, "half_size": half_size, "roundness": box_roundness, "rotation": rotation}}
		"ellipsoid":
			var center_value: Variant = MCPJson.parse_vector(data.get("center", null))
			var radii_value: Variant = MCPJson.parse_vector(data.get("radii", null))
			if center_value == null or radii_value == null:
				return {"error": "primitives[%d] needs center and radii as three numbers." % index}
			var center: Vector3 = center_value
			var radii: Vector3 = radii_value
			if radii.x <= 0.0 or radii.y <= 0.0 or radii.z <= 0.0:
				return {"error": "primitives[%d] radii must be above zero." % index}
			return {"primitive": {"kind": PrimitiveField.KIND_ELLIPSOID, "center": center, "radii": radii, "rotation": rotation}}
		"cone":
			var a_value: Variant = MCPJson.parse_vector(data.get("a", null))
			var b_value: Variant = MCPJson.parse_vector(data.get("b", null))
			var r1_value: Variant = data.get("r1", null)
			var r2_value: Variant = data.get("r2", null)
			if a_value == null or b_value == null or not (r1_value is int or r1_value is float) or not (r2_value is int or r2_value is float):
				return {"error": "primitives[%d] needs a, b, r1, and r2." % index}
			var r1 := float(r1_value)
			var r2 := float(r2_value)
			if not is_finite(r1) or not is_finite(r2) or r1 < 0.0 or r2 < 0.0:
				return {"error": "primitives[%d] radii must be zero or above." % index}
			var roundness := 0.0
			var roundness_value: Variant = data.get("roundness", null)
			if roundness_value != null:
				if not (roundness_value is int or roundness_value is float):
					return {"error": "primitives[%d] roundness must be a number from 0 to 1." % index}
				roundness = float(roundness_value)
				if not is_finite(roundness) or roundness < 0.0 or roundness > 1.0:
					return {"error": "primitives[%d] roundness must be a number from 0 to 1." % index}
			else:
				var round_value: Variant = data.get("round", null)
				if round_value != null:
					if not (round_value is bool):
						return {"error": "primitives[%d] round must be a boolean." % index}
					roundness = 1.0 if bool(round_value) else 0.0
			var a: Vector3 = a_value
			var b: Vector3 = b_value
			return {"primitive": {"kind": PrimitiveField.KIND_CONE, "a": a, "b": b, "r1": r1, "r2": r2, "roundness": roundness, "rotation": rotation}}
		_:
			return {"error": "primitives[%d] kind must be box, ellipsoid, or cone." % index}


func _write_cells(args: Dictionary) -> Dictionary:
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var materials: Array = []
	var materials_value: Variant = args.get("materials", null)
	if materials_value != null:
		if not (materials_value is Array):
			return _tool_error("materials must be an array of material objects.")
		var entries: Array = materials_value
		if entries.is_empty() or entries.size() > 256:
			return _tool_error("materials must hold 1 to 256 entries.")
		for index in range(entries.size()):
			var entry: Variant = entries[index]
			if not (entry is Dictionary):
				return _tool_error("materials[%d] must be a material object." % index)
			var material_value: Variant = _parse_material(entry)
			if not (material_value is PackedFloat32Array):
				return _tool_error("materials[%d] has invalid values." % index)
			var material: PackedFloat32Array = material_value
			if not VoxelDocument.valid_material(material):
				return _tool_error("materials[%d] values must be between 0 and 1." % index)
			materials.append(material)
	var erase := false
	var erase_value: Variant = args.get("erase", false)
	if erase_value is bool:
		erase = erase_value
	var current_material := VoxelFrame.material(Color.TRANSPARENT) if erase else State.current_material
	var forms := 0
	for key in ["cells", "boxes", "runs"]:
		if args.get(key, null) != null:
			forms += 1
	if forms > 1:
		return _tool_error("Provide one of cells, boxes, or runs. Call the tool again to layer shapes.")
	var changes := {}
	var cell_count := 0
	var cells_value: Variant = args.get("cells", null)
	if cells_value != null:
		if not (cells_value is Array):
			return _tool_error("cells must be an array of [x, y, z] or [x, y, z, material_index].")
		var cell_list: Array = cells_value
		if cell_list.is_empty() or cell_list.size() > MAX_WRITE_CELLS:
			return _tool_error("cells must hold 1 to %d entries." % MAX_WRITE_CELLS)
		for index in range(cell_list.size()):
			var parsed: Variant = MCPJson.parse_write_cell(cell_list[index])
			if parsed == null:
				return _tool_error("cells[%d] must be [x, y, z] or [x, y, z, material_index]." % index)
			var shape: Array = parsed
			var material: Variant = _write_material(shape[1], materials, current_material, erase)
			if material == null:
				return _tool_error("cells[%d] names a material index that does not exist." % index)
			changes[shape[0]] = material
			cell_count += 1
	var boxes_value: Variant = args.get("boxes", null)
	if boxes_value != null:
		if not (boxes_value is Array):
			return _tool_error("boxes must be an array of [x0, y0, z0, x1, y1, z1] with an optional material index.")
		var box_list: Array = boxes_value
		if box_list.is_empty() or box_list.size() > 1024:
			return _tool_error("boxes must hold 1 to 1024 entries.")
		for index in range(box_list.size()):
			var parsed: Variant = MCPJson.parse_write_box(box_list[index])
			if parsed == null:
				return _tool_error("boxes[%d] must be [x0, y0, z0, x1, y1, z1] with min <= max and an optional material index." % index)
			var shape: Array = parsed
			var start: Vector3i = shape[0]
			var end: Vector3i = shape[1]
			var material: Variant = _write_material(shape[2], materials, current_material, erase)
			if material == null:
				return _tool_error("boxes[%d] names a material index that does not exist." % index)
			var extent := end - start + Vector3i.ONE
			if extent.x > MAX_WRITE_CELLS or extent.y > MAX_WRITE_CELLS or extent.z > MAX_WRITE_CELLS:
				return _tool_error("The write exceeds %d cells." % MAX_WRITE_CELLS)
			var volume := extent.x * extent.y * extent.z
			if cell_count + volume > MAX_WRITE_CELLS:
				return _tool_error("The write exceeds %d cells." % MAX_WRITE_CELLS)
			for x in range(start.x, end.x + 1):
				for y in range(start.y, end.y + 1):
					for z in range(start.z, end.z + 1):
						changes[Vector3i(x, y, z)] = material
			cell_count += volume
	var runs_value: Variant = args.get("runs", null)
	if runs_value != null:
		if not (runs_value is Array):
			return _tool_error("runs must be an array of [x0, x1, y, z] with an optional material index.")
		var run_list: Array = runs_value
		if run_list.is_empty() or run_list.size() > MAX_WRITE_CELLS:
			return _tool_error("runs must hold 1 to %d entries." % MAX_WRITE_CELLS)
		for index in range(run_list.size()):
			var parsed: Variant = MCPJson.parse_write_run(run_list[index])
			if parsed == null:
				return _tool_error("runs[%d] must be [x0, x1, y, z] with x0 <= x1 and an optional material index." % index)
			var shape: Array = parsed
			var first: int = shape[0]
			var last: int = shape[1]
			var y: int = shape[2]
			var z: int = shape[3]
			var material: Variant = _write_material(shape[4], materials, current_material, erase)
			if material == null:
				return _tool_error("runs[%d] names a material index that does not exist." % index)
			var length := last - first + 1
			if length > MAX_WRITE_CELLS:
				return _tool_error("The write exceeds %d cells." % MAX_WRITE_CELLS)
			if cell_count + length > MAX_WRITE_CELLS:
				return _tool_error("The write exceeds %d cells." % MAX_WRITE_CELLS)
			for x in range(first, last + 1):
				changes[Vector3i(x, y, z)] = material
			cell_count += length
	if changes.is_empty():
		return _tool_error("Provide cells, boxes, or runs.")
	var frames := _write_frames(args)
	if frames.is_empty():
		return _tool_error("frames must hold 1 to 16 existing frame indices.")
	var writes_other_frame := false
	for frame_index in frames:
		if int(frame_index) != State.current_frame:
			writes_other_frame = true
			break
	if writes_other_frame and State.selection.count() > 0:
		return _tool_error("Clear the selection before writing to other frames.")
	if changes.size() * frames.size() > MAX_WRITE_TOTAL_CELLS:
		return _tool_error("The write exceeds %d cells across frames." % MAX_WRITE_TOTAL_CELLS)
	var uniform_material: Variant = null
	var first_material := true
	for material in changes.values():
		if first_material:
			uniform_material = material
			first_material = false
		elif material != uniform_material:
			uniform_material = null
			break
	var label := "Write Cells"
	var label_value: Variant = args.get("label", null)
	if label_value is String and not String(label_value).strip_edges().is_empty():
		label = String(label_value).strip_edges().left(80)
	var document := State.document
	var collected: Array = []
	var frame_results: Array = []
	var total_applied := 0
	var total_chunks := 0
	var total_bounds_min := Vector3i.MAX
	var total_bounds_max := Vector3i.MIN
	var has_bounds := false
	for frame_index in frames:
		if State.document != document:
			State.cancel_changes(collected)
			return _tool_error("The document changed before the write finished.")
		var frame: VoxelFrame = State.get_voxel_frame(int(frame_index))
		if frame == null:
			State.cancel_changes(collected)
			return _tool_error(_frame_error(int(frame_index)))
		var tx := State.begin_edit(int(frame_index))
		if tx == null:
			State.cancel_changes(collected)
			return _tool_error("The editor is busy with another edit. Retry.")
		var job := WriteJob.new()
		job.edit_context = tx.edit_context
		job.edited_frame = VoxelFrame.job_frame(frame)
		job.changes = changes
		job.applied_uniform = uniform_material
		if changes.size() <= 4096:
			job.run()
		else:
			var operation := State.begin_operation("Writing cells", changes.size(), true, self, job.cancel)
			await State.run_edit_job(job, operation, "MCP write")
			State.finish_operation(operation)
		if State.active_edit() != tx:
			State.cancel_changes(collected)
			return _tool_error("The edit was cancelled or the document changed.")
		if not job.checkpoint(0):
			State.cancel_edit(tx)
			State.cancel_changes(collected)
			return _tool_error("The write was cancelled.")
		frame.apply_published(job.changed_chunks, job.edited_frame)
		State.document._bounds_dirty = true
		if not job.changed_chunks.is_empty():
			State.chunks_changed.emit(int(frame_index), job.changed_chunks)
		var applied_keys: Array = job.applied_cells.keys()
		_record_cells_change(int(frame_index), applied_keys)
		var change := State.finish_edit_collect(tx)
		if change != null:
			collected.append(change)
		var bounds: Variant = MCPJson.bounds_of_cell_array(applied_keys)
		if bounds != null:
			var bounds_data: Dictionary = bounds
			var bounds_min: Array = bounds_data["min"]
			var bounds_max: Array = bounds_data["max"]
			var min_cell := Vector3i(int(bounds_min[0]), int(bounds_min[1]), int(bounds_min[2]))
			var max_cell := Vector3i(int(bounds_max[0]), int(bounds_max[1]), int(bounds_max[2]))
			total_bounds_min = Vector3i(mini(total_bounds_min.x, min_cell.x), mini(total_bounds_min.y, min_cell.y), mini(total_bounds_min.z, min_cell.z))
			total_bounds_max = Vector3i(maxi(total_bounds_max.x, max_cell.x), maxi(total_bounds_max.y, max_cell.y), maxi(total_bounds_max.z, max_cell.z))
			has_bounds = true
		frame_results.append({
			"frame": int(frame_index),
			"applied": job.applied_cells.size(),
			"chunks": job.changed_chunks.size(),
			"occupied": frame.count(),
			"changed_bounds": bounds,
		})
		total_applied += job.applied_cells.size()
		total_chunks += job.changed_chunks.size()
	State.commit_changes(collected, label)
	var current_frame := State.get_current_voxel_frame()
	return _tool_ok({
		"applied": total_applied,
		"chunks": total_chunks,
		"frames": frame_results,
		"action": label,
		"revision": _revision,
		"occupied": current_frame.count() if current_frame != null else 0,
		"changed_bounds": MCPJson.cell_bounds_json_from_cells(total_bounds_min, total_bounds_max) if has_bounds else null,
	})


func _set_selection(args: Dictionary) -> Dictionary:
	if State.document == null:
		return _tool_error("There is no open document.")
	if State.active_edit() != null or State.edit_busy():
		return _tool_error("The editor is busy with another edit. Retry.")
	var mode := "replace"
	var mode_value: Variant = args.get("mode", null)
	if mode_value is String:
		mode = mode_value
	if not ["replace", "add", "subtract", "clear"].has(mode):
		return _tool_error("mode must be replace, add, subtract, or clear.")
	var shape_cells := {}
	if mode != "clear":
		var boxes_value: Variant = args.get("boxes", null)
		if boxes_value != null:
			if not (boxes_value is Array):
				return _tool_error("boxes must be an array of [x0, y0, z0, x1, y1, z1] boxes.")
			var boxes: Array = boxes_value
			if boxes.is_empty() or boxes.size() > 1024:
				return _tool_error("boxes must hold 1 to 1024 entries.")
			var volume_total := 0
			for index in range(boxes.size()):
				var box_value: Variant = MCPJson.parse_box(boxes[index])
				if box_value == null:
					return _tool_error("boxes[%d] must be [x0, y0, z0, x1, y1, z1]." % index)
				var corners: Array = box_value
				var first: Vector3i = corners[0]
				var last: Vector3i = corners[1]
				var extent := last - first + Vector3i.ONE
				var volume := extent.x * extent.y * extent.z
				volume_total += volume
				if volume_total > MAX_BOX_CELLS:
					return _tool_error("The shape covers more than %d cells. Use smaller boxes." % MAX_BOX_CELLS)
				for x in range(first.x, last.x + 1):
					for y in range(first.y, last.y + 1):
						for z in range(first.z, last.z + 1):
							shape_cells[Vector3i(x, y, z)] = true
		var cells_value: Variant = args.get("cells", null)
		if cells_value != null:
			if not (cells_value is Array):
				return _tool_error("cells must be an array of [x, y, z] cells.")
			var cells: Array = cells_value
			if cells.is_empty() or cells.size() > 65536:
				return _tool_error("cells must hold 1 to 65536 entries.")
			for index in range(cells.size()):
				var cell_value: Variant = MCPJson.parse_cell(cells[index])
				if cell_value == null:
					return _tool_error("cells[%d] must be [x, y, z]." % index)
				shape_cells[cell_value] = true
				if shape_cells.size() > MAX_BOX_CELLS:
					return _tool_error("The shape covers more than %d cells. Use smaller boxes." % MAX_BOX_CELLS)
		if shape_cells.is_empty():
			return _tool_error("Provide cells or boxes, or use mode clear.")
	var label := "Selection"
	var label_value: Variant = args.get("label", null)
	if label_value is String and not String(label_value).strip_edges().is_empty():
		label = String(label_value).strip_edges().left(80)
	var tx := State.begin_edit()
	if tx == null:
		return _tool_error("The editor is busy with another edit. Retry.")
	if mode == "clear":
		State.selection.clear()
	elif mode == "replace":
		State.selection.cells = shape_cells
	else:
		var shape := VoxelSelection.new()
		shape.cells = shape_cells
		if mode == "add":
			State.selection.union(shape)
		else:
			State.selection.subtract(shape)
	State.finish_edit(tx, label)
	State.selection_changed.emit()
	return _tool_ok({
		"revision": _revision,
		"count": State.selection.count(),
		"bounds": _selection_bounds(),
		"action": label,
	})


func _write_material(index: int, materials: Array, current_material: PackedFloat32Array, erase: bool) -> Variant:
	if erase:
		return VoxelFrame.material(Color.TRANSPARENT)
	if index < 0:
		return current_material
	if materials.is_empty():
		var palette := State.get_palette()
		if index >= palette.size():
			return null
		return palette[index]
	if index >= materials.size():
		return null
	return materials[index]


func _write_frames(args: Dictionary) -> Array:
	var frames: Array = []
	var frames_value: Variant = args.get("frames", null)
	if frames_value == null:
		frames.append(State.current_frame)
		return frames
	if not (frames_value is Array):
		return []
	var source: Array = frames_value
	if source.is_empty() or source.size() > 16:
		return []
	var seen := {}
	for value in source:
		if not (value is int or value is float):
			return []
		var index := int(value)
		if index < 0 or index >= State.document.frames.size():
			return []
		if seen.has(index):
			continue
		seen[index] = true
		frames.append(index)
	return frames


func _wait_tool_idle(tool: VoxelTool, timeout_ms: int) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while is_instance_valid(tool) and tool.driver_is_busy():
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	return is_instance_valid(tool)


func _active_tool_info() -> Dictionary:
	var brush: Node = _plugin("BrushPlugin")
	if brush != null and _toolbar_pressed(brush):
		var settings: BrushToolSettings = brush.get("_settings")
		var tool_node: Node3D = brush.get("_tool")
		if settings != null and tool_node != null:
			var tool_id := "brush"
			if settings.mode == BrushToolSettings.BrushMode.ERASER:
				tool_id = "eraser"
			elif settings.mode == BrushToolSettings.BrushMode.LINE:
				tool_id = "line"
			return {
				"id": tool_id,
				"node": tool_node,
				"params": {
					"diameter": settings.diameter,
					"shape": "sphere" if settings.shape == StampToolSettings.BrushShape.SPHERE else "cube",
					"pixel_perfect": settings.pixel_perfect,
				},
			}
	var paint: Node = _plugin("PaintPlugin")
	if paint != null and _toolbar_pressed(paint):
		var settings: PaintToolSettings = paint.get("_settings")
		var tool_node: Node3D = paint.get("_tool")
		if settings != null and tool_node != null:
			if settings.tool == PaintToolSettings.Tools.EYEDROPPER:
				return {"id": "eyedropper", "node": tool_node, "params": {}}
			var tool_id := "paint"
			if settings.tool == PaintToolSettings.Tools.FILL:
				tool_id = "fill"
			elif settings.tool == PaintToolSettings.Tools.SPRAY:
				tool_id = "spray"
			return {
				"id": tool_id,
				"node": tool_node,
				"params": {
					"diameter": settings.diameter,
					"shape": "sphere" if settings.shape == StampToolSettings.BrushShape.SPHERE else "cube",
					"pixel_perfect": settings.pixel_perfect,
					"connected": settings.connected,
					"spot_diameter": settings.spot_diameter,
					"spray_size": settings.spray_size,
					"speed": settings.speed,
				},
			}
	var primitive: Node = _plugin("PrimitivePlugin")
	if primitive != null and _toolbar_pressed(primitive):
		var settings: PrimitiveToolSettings = primitive.get("_settings")
		var tool_node: Node3D = primitive.get("_active_tool")
		if settings != null and tool_node != null:
			var shape_name := "box"
			if settings.tool == PrimitiveToolSettings.Tools.ELLIPSOID:
				shape_name = "ellipsoid"
			elif settings.tool == PrimitiveToolSettings.Tools.CYLINDER:
				shape_name = "cylinder"
			var op_name := "add"
			if settings.op == PrimitiveToolSettings.Op.SUBTRACT:
				op_name = "subtract"
			elif settings.op == PrimitiveToolSettings.Op.INTERSECT:
				op_name = "intersect"
			return {
				"id": "primitive",
				"node": tool_node,
				"params": {
					"shape": shape_name,
					"op": op_name,
					"smooth": settings.smooth,
					"shell": settings.shell,
					"second_radius": settings.second_radius,
					"roundness": settings.roundness,
				},
			}
	var terrain: Node = _plugin("TerrainPlugin")
	if terrain != null and _toolbar_pressed(terrain):
		return {"id": "terrain", "node": terrain.get("_tool"), "params": {}}
	var deform: Node = _plugin("DeformPlugin")
	if deform != null and _toolbar_pressed(deform):
		return {"id": "deform", "node": deform.get("_current_tool"), "params": {}}
	var selection: Node = _plugin("SelectionPlugin")
	if selection != null and _toolbar_pressed(selection):
		return {"id": "select", "node": selection.get("_current_tool"), "params": {}}
	var transform: Node = _plugin("TransformPlugin")
	if transform != null and _toolbar_pressed(transform):
		return {"id": "transform", "node": transform.get("_current_tool"), "params": {}}
	return {"id": "", "node": null, "params": {}}


func _activate_plugin(name: String) -> void:
	var target: Node = _plugin(name)
	if target == null or not target.has_method("activate_tool"):
		return
	target.call("activate_tool")


func _plugin(plugin_name: String) -> Node:
	return get_node_or_null("/root/" + plugin_name)


func _toolbar_pressed(plugin: Node) -> bool:
	var toolbar: BaseButton = plugin.get("_toolbar")
	return toolbar != null and toolbar.button_pressed


func _parse_material(args: Dictionary, base := PackedFloat32Array()) -> Variant:
	var material: PackedFloat32Array = (State.current_material if base.is_empty() else base).duplicate()
	var color_changed := false
	var palette_value: Variant = args.get("palette_index", null)
	if palette_value != null:
		if not (palette_value is int or palette_value is float):
			return null
		var index := int(palette_value)
		var palette := State.get_palette()
		if index < 0 or index >= palette.size():
			return null
		material = palette[index]
	var color_value: Variant = args.get("color", null)
	if color_value != null:
		var color_value_parsed: Variant = MCPJson.parse_color(color_value)
		if not (color_value_parsed is Color):
			return null
		var color: Color = color_value_parsed
		material[0] = color.r
		material[1] = color.g
		material[2] = color.b
		material[3] = color.a
		color_changed = true
	var metallic_value: Variant = args.get("metallic", null)
	if metallic_value != null:
		if not (metallic_value is int or metallic_value is float):
			return null
		material[VoxelFrame.MATERIAL_METALLIC] = clampf(float(metallic_value), 0.0, 1.0)
	var roughness_value: Variant = args.get("roughness", null)
	if roughness_value != null:
		if not (roughness_value is int or roughness_value is float):
			return null
		material[VoxelFrame.MATERIAL_ROUGHNESS] = clampf(float(roughness_value), 0.0, 1.0)
	var emission_value: Variant = args.get("emission", null)
	if emission_value != null:
		var emission_parsed: Variant = MCPJson.parse_color(emission_value)
		if not (emission_parsed is Color):
			return null
		var emission: Color = emission_parsed
		material[VoxelFrame.MATERIAL_EMISSION] = emission.r
		material[VoxelFrame.MATERIAL_EMISSION + 1] = emission.g
		material[VoxelFrame.MATERIAL_EMISSION + 2] = emission.b
	elif color_changed:
		material[VoxelFrame.MATERIAL_EMISSION] = 0.0
		material[VoxelFrame.MATERIAL_EMISSION + 1] = 0.0
		material[VoxelFrame.MATERIAL_EMISSION + 2] = 0.0
	return material


func _log(message: String) -> void:
	var file := FileAccess.open(LOG_PATH, FileAccess.READ_WRITE)
	if file == null:
		file = FileAccess.open(LOG_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.seek_end()
	file.store_line("%s %s" % [Time.get_datetime_string_from_system(), message])

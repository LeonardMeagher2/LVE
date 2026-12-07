extends ToolMenuButton


const PAINTBRUSH_ID := 0
const FILL_ID := 1
const SPRAY_ID := 2
const DITHER_ID := 3
const EYEDROPPER_ID := 4

var _settings := preload("./PaintSettings.tres")

func _ready() -> void:
	get_popup().index_pressed.connect(_on_index_pressed)
	_settings.tool_changed.connect(_sync_icon)
	_sync_icon(_settings.tool)


func _on_index_pressed(index: int) -> void:
	_select_id(get_popup().get_item_id(index))


func _sync_icon(tool: int) -> void:
	var item_index := get_popup().get_item_index(tool)
	if item_index >= 0:
		icon = get_popup().get_item_icon(item_index)


func _select_id(id: int) -> void:
	var item_index := get_popup().get_item_index(id)
	if item_index < 0:
		return
	_settings.tool = _tool_for_id(id)
	icon = get_popup().get_item_icon(item_index)
	button_pressed = true


func _tool_for_id(id: int) -> int:
	match id:
		FILL_ID:
			return _settings.Tools.FILL
		SPRAY_ID:
			return _settings.Tools.SPRAY
		DITHER_ID:
			return _settings.Tools.DITHER
		EYEDROPPER_ID:
			return _settings.Tools.EYEDROPPER
	return _settings.Tools.PAINTBRUSH


func _shortcut_input(event: InputEvent) -> void:
	if disabled or not is_visible_in_tree() or event.is_echo():
		return
	for binding in [
		[&"tool_paint", PAINTBRUSH_ID],
		[&"tool_fill", FILL_ID],
		[&"tool_spray", SPRAY_ID],
		[&"tool_dither", DITHER_ID],
		[&"tool_eyedropper", EYEDROPPER_ID],
	]:
		if event.is_action_pressed(binding[0], false, true):
			_select_id(binding[1])
			accept_event()
			return
	super._shortcut_input(event)

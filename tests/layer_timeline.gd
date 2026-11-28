extends "res://tests/test.gd"


var _dock_height := 0.0


func _ready() -> void:
	test("the timeline shows one layer row", _default_grid, "layer_grid_default")
	test("adding a layer adds a row and selects it", _add_layer, "layer_grid_add")
	test("duplicating a layer copies its cels", _duplicate_layer, "layer_grid_duplicate")
	test("deleting a layer removes its row", _delete_layer, "layer_grid_delete")
	test("clicking a cel selects the layer and frame", _select_cel, "layer_grid_cel")
	test("clicking a frame keeps the active layer", _select_frame, "layer_grid_frame")
	test("visibility and lock follow the header buttons", _visibility_and_lock, "layer_grid_state")
	test("the layer toolbar adds and deletes rows", _toolbar_actions, "layer_grid_toolbar")
	test("the layer menu renames the active layer", _rename_from_menu, "layer_grid_rename")
	test("dragging a header reorders the layers", _drag_reorder, "layer_grid_reorder")
	test("the layer menu follows lock, order, and visibility", _more_menu, "layer_grid_menu")
	test("the timeline keeps its height and scrolls its rows", _scrolls_rows, "layer_grid_scroll")
	test("the timeline button hides and shows the dock", _toggle_timeline, "timeline_toggle")
	test("the layer toolbar sits above the cels", _toolbar_layout, "timeline_toolbar_layout")
	test("the cel thumbnails follow the layer content", _cel_thumbnails, "cel_thumbnails")


func after_test() -> void:
	var dialog: ConfirmationDialog = main.find_child("LayerRenameDialog", true, false)
	if dialog != null and dialog.visible:
		dialog.hide()


func _frame_grid() -> Control:
	return main.find_child("FrameGrid", true, false)


func _cel_grid() -> Control:
	return main.find_child("CelGrid", true, false)


func _layer_column() -> Control:
	return main.find_child("LayerColumn", true, false)


func _headers() -> Array[LayerHeaderCell]:
	var out: Array[LayerHeaderCell] = []
	for child in _layer_column().get_children():
		if child is LayerHeaderCell:
			out.append(child)
	return out


func _cells() -> Array[CelCell]:
	var out: Array[CelCell] = []
	for child in _cel_grid().get_children():
		if child is CelCell:
			out.append(child)
	return out


func _frame_headers() -> Array[AnimationFrame]:
	var out: Array[AnimationFrame] = []
	for child in _frame_grid().get_children():
		if child is AnimationFrame:
			out.append(child)
	return out


func _toolbar() -> LayerToolbarCell:
	return main.find_child("LayerToolbar", true, false) as LayerToolbarCell


func _cel(layer: int, frame: int) -> CelCell:
	for cell in _cells():
		if cell.layer_index == layer and cell.frame_index == frame:
			return cell
	return null


func _default_grid() -> void:
	step("Then one layer row and one frame header show", func():
		expect(_headers().size() == 1, "the grid holds one layer header")
		expect(_cells().size() == 1, "the grid holds one cel")
		expect(_frame_headers().size() == 1, "the grid holds one frame header")
		expect(_headers()[0].get_node("%Name").text == "Layer 1", "the header names the layer")
		expect(_headers()[0] is HBoxContainer, "the layer row is a plain box")
		expect(_cells()[0].has_node("%Thumbnail"), "the cel holds a thumbnail")
	)


func _add_layer() -> void:
	step("When the user adds a layer", func():
		State.add_layer()
	)
	step("Then a new top row is selected", func():
		expect(State.document.layers.size() == 2, "the document holds two layers")
		expect(_headers().size() == 2, "the grid holds two layer headers")
		expect(_cells().size() == 2, "the grid holds one cel for each layer")
		expect(State.active_layer_index == 1, "the new layer is active")
		expect(_headers()[0].get_node("%Name").text == "Layer 2", "the new layer is the top row")
		expect(_headers()[1].get_node("%Name").text == "Layer 1", "the old layer is below")
		expect(_headers()[0].get_node("%Name").button_pressed, "the active header is pressed")
	)
	step("Then undo removes the row", func():
		State.undo_redo.undo()
		expect(State.document.layers.size() == 1, "one layer remains")
		expect(_headers().size() == 1, "one header remains")
		expect(State.active_layer_index == 0, "the first layer is active")
	)
	step("Then redo restores the row", func():
		State.undo_redo.redo()
		expect(State.document.layers.size() == 2, "two layers return")
		expect(State.active_layer_index == 1, "the new layer is active again")
	)


func _duplicate_layer() -> void:
	step("Given a painted first layer", func():
		State.paint(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	)
	step("When the user duplicates the layer", func():
		State.duplicate_layer(0)
	)
	step("Then the copy is selected and keeps the cel", func():
		expect(State.document.layers.size() == 2, "the document holds two layers")
		expect(State.document.layers[1].name == "Layer 1 copy", "the copy is named after the source")
		expect(State.active_layer_index == 1, "the copy is active")
		var cell := _cel(1, 0)
		expect(cell != null and State.document.cel(1, 0).count() > 0, "the copied cel holds its cells")
	)
	step("Then undo removes the copy", func():
		State.undo_redo.undo()
		expect(State.document.layers.size() == 1, "one layer remains")
	)


func _delete_layer() -> void:
	step("Given two layers", func():
		State.add_layer()
		expect(State.document.layers.size() == 2, "two layers exist")
	)
	step("When the user deletes the active layer", func():
		State.delete_layer(1)
	)
	step("Then the layer below is selected", func():
		expect(State.document.layers.size() == 1, "one layer remains")
		expect(State.active_layer_index == 0, "the first layer is active")
		expect(_headers().size() == 1, "one header remains")
	)
	step("Then the last layer cannot be deleted", func():
		State.delete_layer(0)
		expect(State.document.layers.size() == 1, "the last layer stays")
	)
	step("Then undo restores the deleted layer", func():
		State.undo_redo.undo()
		expect(State.document.layers.size() == 2, "the deleted layer returns")
		expect(State.active_layer_index == 1, "the deleted layer is active again")
	)


func _select_cel() -> void:
	step("Given two layers and two frames", func():
		State.add_frame()
		State.add_layer()
		expect(_cells().size() == 4, "the grid holds four cels")
	)
	step("When the user clicks the second layer and frame", func():
		var cell := _cel(1, 1)
		expect(cell != null, "the cel exists")
		cell.button_pressed = true
	)
	step("Then the layer and frame follow the cel", func():
		expect(State.active_layer_index == 1, "the second layer is active")
		expect(State.current_frame == 1, "the second frame is current")
		expect(_cel(1, 1).button_pressed, "the clicked cel is pressed")
		expect(_headers()[0].get_node("%Name").button_pressed, "the layer header is pressed")
	)


func _select_frame() -> void:
	step("Given a second active layer", func():
		State.add_frame()
		State.add_layer()
		expect(State.active_layer_index == 1, "the second layer is active")
	)
	step("When the user clicks the first frame header", func():
		_frame_headers()[0].get_node("%Button").button_pressed = true
	)
	step("Then the frame changes and the layer stays", func():
		expect(State.current_frame == 0, "the first frame is current")
		expect(State.active_layer_index == 1, "the second layer stays active")
		expect(_cel(1, 0).button_pressed, "the active cel follows the frame")
	)


func _cel_thumbnails() -> void:
	var cell := _cel(0, 0)
	var thumbnail := cell.get_node("%Thumbnail") as TextureRect
	step("Given an empty cel", func():
		expect(cell != null, "the cel exists")
		expect(thumbnail != null, "the cel holds a thumbnail")
		expect(State.document.cel(0, 0).count() == 0, "the cel starts empty")
	)
	var deadline := Time.get_ticks_msec() + 6000
	while thumbnail.texture == null and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	var empty_texture := thumbnail.texture
	step("Then the empty cel shows a thumbnail", func():
		expect(empty_texture != null, "the empty cel renders a thumbnail")
	)
	step("When the user paints the cel", func():
		State.paint(Vector3i.ZERO, VoxelFrame.material(Color.RED))
	)
	deadline = Time.get_ticks_msec() + 6000
	while thumbnail.texture == empty_texture and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	step("Then the thumbnail follows the new cells", func():
		expect(thumbnail.texture != null, "the filled cel has a thumbnail")
		expect(thumbnail.texture != empty_texture, "the thumbnail refreshes")
	)


func _visibility_and_lock() -> void:
	step("Then the eye and lock are normal toggle buttons", func():
		expect(_headers()[0].get_node("%Eye").button_pressed, "the visible eye is pressed")
		expect(not _headers()[0].get_node("%Eye").flat, "the visible eye uses the button background")
		expect(not _headers()[0].get_node("%Lock").button_pressed, "the unlocked lock is not pressed")
		expect(not _headers()[0].get_node("%Lock").flat, "the unlocked lock uses the button background")
	)
	step("When the user hides the layer", func():
		_headers()[0].get_node("%Eye").button_pressed = false
	)
	step("Then the layer and row follow", func():
		expect(not State.document.layers[0].visible, "the layer is hidden")
		expect(_headers()[0].modulate.a < 1.0, "the hidden row is dimmed")
		expect(not _headers()[0].get_node("%Eye").button_pressed, "the eye shows the hidden state")
	)
	step("When the user undoes the hide", func():
		State.undo_redo.undo()
		expect(State.document.layers[0].visible, "the layer is visible again")
	)
	step("When the user locks the layer", func():
		_headers()[0].get_node("%Lock").button_pressed = true
	)
	step("Then the layer is locked", func():
		expect(State.document.layers[0].locked, "the layer is locked")
		expect(_headers()[0].get_node("%Lock").button_pressed, "the lock shows the locked state")
		expect(not _headers()[0].get_node("%Lock").flat, "the locked button shows its background")
	)
	step("When the user unlocks it", func():
		State.set_layer_locked(0, false)
		expect(not State.document.layers[0].locked, "the layer is unlocked")
	)


func _toolbar_actions() -> void:
	step("Then delete is disabled with one layer", func():
		var toolbar := _toolbar()
		expect(toolbar != null, "the layer toolbar exists")
		expect(toolbar.get_node("%Delete").disabled, "delete is disabled with one layer")
	)
	step("When the user presses add", func():
		_toolbar().get_node("%Add").pressed.emit()
	)
	step("Then a layer is added and delete enables", func():
		expect(State.document.layers.size() == 2, "the new layer is added")
		expect(not _toolbar().get_node("%Delete").disabled, "delete is enabled with two layers")
	)
	step("When the user presses delete", func():
		_toolbar().get_node("%Delete").pressed.emit()
	)
	step("Then the layer is removed and delete disables", func():
		expect(State.document.layers.size() == 1, "the layer is removed")
		expect(_toolbar().get_node("%Delete").disabled, "delete is disabled again")
	)


func _more_popup() -> PopupMenu:
	return _toolbar().get_node("%More").get_popup()


func _rename_dialog() -> ConfirmationDialog:
	return main.find_child("LayerRenameDialog", true, false)


func _rename_from_menu() -> void:
	step("When the user picks rename from the layer menu", func():
		var popup := _more_popup()
		popup.about_to_popup.emit()
		popup.id_pressed.emit(LayerToolbarCell.ACTION_RENAME)
	)
	step("Then the dialog shows the active layer name", func():
		expect(_rename_dialog().visible, "the rename dialog opens")
		expect(_rename_dialog().get_node("%LayerRenameInput").text == "Layer 1", "the dialog shows the layer name")
	)
	step("When the user types a name and confirms", func():
		_rename_dialog().get_node("%LayerRenameInput").text = "Ground"
		_rename_dialog().confirmed.emit()
		_rename_dialog().hide()
	)
	step("Then the header and model take the new name", func():
		expect(_headers()[0].get_node("%Name").text == "Ground", "the header follows the rename")
		expect(State.document.layers[0].name == "Ground", "the layer takes the new name")
	)
	step("When the user undoes the rename", func():
		State.undo_redo.undo()
	)
	step("Then the header returns to the old name", func():
		expect(_headers()[0].get_node("%Name").text == "Layer 1", "undo restores the header name")
	)


func _drag_reorder() -> void:
	step("Given a second layer above the first", func():
		State.add_layer()
		expect(_headers()[0].get_node("%Name").text == "Layer 2", "the second layer is the top row")
	)
	step("When the user drags the top header onto the bottom header", func():
		var data := {"type": LayerHeaderCell.DRAG_TYPE, "from": 1}
		expect(_headers()[1]._can_drop_data(Vector2.ZERO, data), "the header accepts the layer")
		_headers()[1]._drop_data(Vector2.ZERO, data)
	)
	step("Then the layer rows swap", func():
		expect(_headers()[0].get_node("%Name").text == "Layer 1", "the first layer is the top row")
		expect(_headers()[1].get_node("%Name").text == "Layer 2", "the second layer is below")
		expect(State.document.layers[0].name == "Layer 2", "the model order follows the rows")
	)
	step("When the user undoes the reorder", func():
		State.undo_redo.undo()
	)
	step("Then the original order returns", func():
		expect(_headers()[0].get_node("%Name").text == "Layer 2", "the second layer is on top again")
		expect(State.document.layers[0].name == "Layer 1", "the model order returns")
	)


func _more_menu() -> void:
	step("Given a second layer above the first", func():
		State.add_layer()
	)
	step("Then the menu lists rename, merge, and the other layer", func():
		var popup := _more_popup()
		popup.about_to_popup.emit()
		expect(popup.get_item_text(0) == "Rename Layer", "the menu offers rename")
		expect(popup.get_item_text(1) == "Merge Down", "the menu offers merge")
		expect(popup.get_item_text(3) == "Move Selection to Layer 1", "the menu offers the other layer")
		expect(not popup.is_item_disabled(1), "merge is enabled above the bottom layer")
		expect(not popup.is_item_disabled(3), "the move target is enabled")
	)
	step("When the active layer is locked", func():
		State.set_layer_locked(1, true)
	)
	step("Then merge and delete are disabled", func():
		var popup := _more_popup()
		popup.about_to_popup.emit()
		expect(popup.is_item_disabled(1), "merge is disabled on a locked layer")
		expect(_toolbar().get_node("%Delete").disabled, "delete is disabled on a locked layer")
	)
	step("When the active layer is the bottom layer", func():
		State.set_layer_locked(1, false)
		State.active_layer_index = 0
	)
	step("Then merge is disabled", func():
		var popup := _more_popup()
		popup.about_to_popup.emit()
		expect(popup.is_item_disabled(1), "merge is disabled on the bottom layer")
	)
	step("When the other layer is hidden", func():
		State.active_layer_index = 1
		State.set_layer_visible(0, false)
	)
	step("Then the hidden layer is not a move target", func():
		var popup := _more_popup()
		popup.about_to_popup.emit()
		expect(popup.get_item_text(3) == "No other layer", "a hidden layer is not offered")
		expect(popup.is_item_disabled(3), "the empty move item is disabled")
	)


func _scrolls_rows() -> void:
	step("Given a timeline with two layer rows", func():
		State.add_layer()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the dock fits both rows", func():
		_dock_height = main.find_child("BottomDock", true, false).size.y
	)
	step("When the user adds ten layers", func():
		for index in 10:
			State.add_layer()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the dock keeps its height and scrolls the layers", func():
		expect(is_equal_approx(main.find_child("BottomDock", true, false).size.y, _dock_height), "the dock height does not change")
		expect(_cel_scroll().get_v_scroll_bar().visible, "the layer scroll bar shows")
		expect(_cel_scroll().get_v_scroll_bar().max_value > _cel_scroll().size.y, "the layers exceed the view")
		expect(_headers().size() == 12, "every layer row exists")
	)
	step("When the user scrolls the layers down", func():
		_cel_scroll().scroll_vertical = int(_cel_scroll().get_v_scroll_bar().max_value)
	)
	await get_tree().process_frame
	step("Then the layer names follow the cels", func():
		expect(_cel_scroll().scroll_vertical > 0, "the layer grid scrolls")
		expect(_layer_scroll().scroll_vertical == _cel_scroll().scroll_vertical, "the layer names follow the cels")
	)
	step("When the user adds ten frames", func():
		for index in 10:
			State.add_frame()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the thumbnails sit at the bottom", func():
		var header := main.find_child("HeaderRow", true, false) as Control
		var dock := main.find_child("BottomDock", true, false) as Control
		expect(is_equal_approx(header.get_global_rect().end.y, dock.get_global_rect().end.y), "the thumbnails sit at the bottom")
		expect(_header_scroll().get_h_scroll_bar().max_value > _header_scroll().size.x, "the frames exceed the view")
	)
	step("When the user scrolls the cels right", func():
		_cel_scroll().scroll_horizontal = int(_cel_scroll().get_h_scroll_bar().max_value)
	)
	await get_tree().process_frame
	step("Then the thumbnails follow and the layer names stay", func():
		expect(absf(_header_scroll().scroll_horizontal - _cel_scroll().scroll_horizontal) <= 20.0, "the thumbnails follow the cels")
		expect(absf(_tag_scroll().scroll_horizontal - _cel_scroll().scroll_horizontal) <= 20.0, "the tag row follows the cels")
		expect(is_equal_approx(_header_scroll().get_h_scroll_bar().max_value, _cel_scroll().get_h_scroll_bar().max_value), "the header scroll range matches the cels")
		expect(is_equal_approx(_tag_scroll().get_h_scroll_bar().max_value, _cel_scroll().get_h_scroll_bar().max_value), "the tag scroll range matches the cels")
		expect(is_equal_approx(_headers()[0].get_global_rect().position.x, _layer_column().get_global_rect().position.x), "the layer names stay on the left")
	)


func _toggle_timeline() -> void:
	var panel := main.find_child("TimelinePanel", true, false) as Control
	var button := main.find_child("Timeline", true, false) as Button
	var view := main.get_node("%Editor").get_node("Body") as Control
	step("Given an open timeline", func():
		expect(panel != null and panel.visible, "the timeline is open")
		expect(button != null, "the timeline button exists")
	)
	if panel == null or button == null or view == null:
		return
	var open_view := view.size.y
	step("When the user presses the timeline button", func():
		button.pressed.emit()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the timeline hides and the view grows", func():
		expect(not panel.visible, "the timeline is hidden")
		expect(view.size.y > open_view, "the main view grows")
	)
	step("When the user presses the button again", func():
		button.pressed.emit()
	)
	await get_tree().process_frame
	await get_tree().process_frame
	step("Then the timeline returns", func():
		expect(panel.visible, "the timeline is visible")
		expect(panel.size.y > 0.0, "the timeline keeps a height")
	)


func _toolbar_layout() -> void:
	var columns := main.find_child("Columns", true, false) as Control
	var layer_controls := main.find_child("LayerControls", true, false) as Control
	var divider := main.find_child("ColumnDivider", true, false) as Control
	var spacer := main.find_child("LayerTagSpacer", true, false) as Control
	var tag_row := main.find_child("TagRangeRow", true, false) as Control
	var tag_scroll := main.find_child("TagScroll", true, false) as Control
	var toolbar := _toolbar()
	var body := main.find_child("TimelineBody", true, false) as Control
	step("Then the layer toolbar sits in the layer column", func():
		expect(toolbar != null and layer_controls != null, "the layer column exists")
		expect(toolbar.get_parent() == layer_controls, "the toolbar sits in the layer column")
		expect(divider != null and columns != null, "the column separator exists")
		expect(not toolbar.has_node("Label"), "the toolbar has no label")
		expect(main.find_child("LayerToolbarRow", true, false) == null, "the separate toolbar row is gone")
	)
	step("Then the separator spans the timeline", func():
		if divider != null and columns != null:
			expect(is_equal_approx(divider.size.y, columns.size.y), "the separator spans the columns")
	)
	step("Then the layer gap matches the tag row", func():
		if spacer != null and tag_row != null:
			expect(is_equal_approx(spacer.size.y, tag_row.size.y), "the layer gap matches the tag row")
	)
	step("Then the playback buttons sit over the cells", func():
		var playback := main.find_child("Playback", true, false) as Control
		expect(playback != null, "the playback controls exist")
		if playback != null:
			expect(playback.get_global_rect().position.x >= _cel_grid().get_global_rect().position.x - 2.0, "the playback buttons start at the cel column")
		expect(tag_scroll != null and tag_scroll.get_global_rect().position.x >= _cel_grid().get_global_rect().position.x - 2.0, "the tag row starts at the cels")
	)
	step("Then the layer names and cels start on the same row", func():
		var header_y := _headers()[0].get_global_rect().position.y
		var cel_y := _cel_grid().get_global_rect().position.y
		expect(absf(header_y - cel_y) <= 2.0, "the layer names align with the cels (%f vs %f)" % [header_y, cel_y])
	)
	step("Then the timeline has no drag handles", func():
		expect(main.find_child("TimelineHandle", true, false) == null, "the timeline handle is gone")
		expect(main.find_child("HeaderHandle", true, false) == null, "the thumbnail handle is gone")
	)
	await get_tree().process_frame
	step("Then the timeline fits its content", func():
		expect(body != null, "the body exists")
		expect(body.size.y <= 50.0, "one layer row does not expand")
	)


func _cel_scroll() -> ScrollContainer:
	return _cel_grid().get_parent() as ScrollContainer


func _layer_scroll() -> ScrollContainer:
	return _layer_column().get_parent() as ScrollContainer


func _header_scroll() -> ScrollContainer:
	return _frame_grid().get_parent() as ScrollContainer


func _tag_scroll() -> ScrollContainer:
	return main.find_child("TagGrid", true, false).get_parent() as ScrollContainer

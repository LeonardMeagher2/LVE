extends HBoxContainer


var _settings := preload("./PaintSettings.tres")


func _ready() -> void:
	_settings.changed.connect(_sync)
	_sync()


func _sync() -> void:
	var tool: int = _settings.tool
	var uses_brush := tool == _settings.Tools.PAINTBRUSH or tool == _settings.Tools.DITHER
	$Brush.visible = uses_brush
	$Fill.visible = tool == _settings.Tools.FILL
	$Spray.visible = tool == _settings.Tools.SPRAY
	$Brush/Diameter.set_value_no_signal(_settings.diameter)
	var shape_buttons := [$Brush/Shape/Cube, $Brush/Shape/Sphere]
	var shape: int = _settings.shape
	if shape < 0 or shape >= shape_buttons.size():
		shape = _settings.BrushShape.CUBE
	shape_buttons[shape].button_pressed = true
	$Brush/PixelPerfect.set_pressed_no_signal(_settings.pixel_perfect)
	var shows_faces := tool == _settings.Tools.PAINTBRUSH or tool == _settings.Tools.SPRAY or tool == _settings.Tools.DITHER or tool == _settings.Tools.FILL
	var clears_faces := tool == _settings.Tools.PAINTBRUSH or tool == _settings.Tools.SPRAY or tool == _settings.Tools.DITHER
	$FaceOptions.visible = shows_faces
	$FaceOptions/Faces.set_pressed_no_signal(_settings.faces)
	$FaceOptions/Clear.visible = clears_faces and _settings.faces
	$FaceOptions/Clear.set_pressed_no_signal(_settings.clear_faces)
	var dither := tool == _settings.Tools.DITHER
	$Brush/DitherSeparator.visible = dither
	$Brush/DitherDensity.visible = dither
	$Brush/DitherDensity.set_value_no_signal(_settings.dither_density)
	$Fill/Connected.set_pressed_no_signal(_settings.connected)
	$Spray/SpotSize.set_value_no_signal(_settings.spot_diameter)
	$Spray/SpraySize.set_value_no_signal(_settings.spray_size)
	$Spray/Speed.set_value_no_signal(_settings.speed)


func _on_diameter_changed(value: float) -> void:
	_settings.diameter = int(value)


func _on_cube_pressed() -> void:
	_settings.shape = _settings.BrushShape.CUBE


func _on_sphere_pressed() -> void:
	_settings.shape = _settings.BrushShape.SPHERE


func _on_pixel_perfect_toggled(toggled_on: bool) -> void:
	_settings.pixel_perfect = toggled_on


func _on_faces_toggled(toggled_on: bool) -> void:
	_settings.faces = toggled_on


func _on_clear_faces_toggled(toggled_on: bool) -> void:
	_settings.clear_faces = toggled_on


func _on_dither_density_changed(value: float) -> void:
	_settings.dither_density = value


func _on_connected_toggled(toggled_on: bool) -> void:
	_settings.connected = toggled_on


func _on_spot_size_changed(value: float) -> void:
	_settings.spot_diameter = int(value)


func _on_spray_size_changed(value: float) -> void:
	_settings.spray_size = int(value)


func _on_speed_changed(value: float) -> void:
	_settings.speed = int(value)

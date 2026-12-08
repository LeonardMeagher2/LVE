extends "res://tests/test.gd"

var scene: Node
var light: DirectionalLight3D
var environment: Environment
var _relative := Basis.IDENTITY
var _unlocked := Basis.IDENTITY
var _drag_start := Vector2.ZERO
var _drag_basis := Basis.IDENTITY
var _lock_relative := Basis.IDENTITY
var _export_relative := Basis.IDENTITY
var _export_basis := Basis.IDENTITY


func _ready() -> void:
	test("the viewport light and ambient controls update the scene and the document", _color_run)
	test("the saved document lighting applies to a light and environment", _saved_lighting, "saved_lighting")
	test("the light lock follows the camera and stores the relative direction", _lock_run)
	test("a document load restores the locked light", _lock_load, "lock_load")
	test("the export preview lock follows the preview camera", _export_lock, "export_lock")
	test("the light handle drags the light across many motions", _light_drag, "light_drag")
	test("the shadow range covers the document bounds", _shadow_range, "shadow_range")
	test("the export preview gets the shadow range", _export_shadow_range, "export_shadow_range")
	test("the environment row owns the light widget and shading controls", _environment_run)
	test("the editor light and the export light stay independent", _independent_lights, "independent_lights")


func _prepare() -> void:
	scene = viewport_scene()
	light = scene.get_node("Light")
	environment = scene.get_node("WorldEnvironment").environment


func _color_run() -> void:
	step("Given the editor viewport", func():
		_prepare()
	)
	step("When the user changes the light color", func():
		scene.get_node("%LightColor").color_changed.emit(Color(0.2, 0.4, 0.8))
	)
	step("Then the light and the document use the color", func():
		expect(light.light_color.is_equal_approx(Color(0.2, 0.4, 0.8)), "the light uses the new color")
		var saved: Color = State.document.lighting_settings.color
		expect(saved.is_equal_approx(Color(0.2, 0.4, 0.8, 1.0)), "the document stores the new color")
	)
	step("When the user changes the ambient color", func():
		scene.get_node("%AmbientColor").color_changed.emit(Color(0.1, 0.3, 0.2))
	)
	step("Then the environment and the document use the ambient color", func():
		expect(environment.ambient_light_color.is_equal_approx(Color(0.1, 0.3, 0.2)), "the environment uses the new ambient color")
		var saved: Color = State.document.lighting_settings.ambient_color
		expect(saved.is_equal_approx(Color(0.1, 0.3, 0.2, 1.0)), "the document stores the new ambient color")
	)
	step("When a lighting dictionary is applied", func():
		var settings: Dictionary = scene.get_lighting_settings()
		settings.color = Color(0.9, 0.5, 0.1)
		settings.ambient_color = Color(0.2, 0.6, 0.9)
		scene.set_lighting_settings(settings)
	)
	step("Then both color controls follow the applied settings", func():
		expect(scene.get_node("%LightColor").color.is_equal_approx(Color(0.9, 0.5, 0.1)), "the light swatch follows the light color")
		expect(scene.get_node("%AmbientColor").color.is_equal_approx(Color(0.2, 0.6, 0.9)), "the ambient swatch follows the ambient color")
	)


func _lock_run() -> void:
	step("Given the editor viewport with a known light direction", func():
		_prepare()
		light.basis = Basis(Vector3.UP, 0.4)
		_relative = camera_rig().basis.inverse() * light.basis
	)
	step("When the user locks the light and orbits the view", func():
		scene.get_node("%LockView").button_pressed = true
		camera_rig().orbit(Vector2(40, 15))
	)
	step("Then the light keeps its angle to the camera", func():
		expect(light.basis.is_equal_approx(camera_rig().basis * _relative), "the locked light follows the camera")
		expect(scene.get_lighting_settings().view_locked, "the viewport reports the lock")
		expect(scene.get_lighting_settings().view_basis.is_equal_approx(_relative), "the viewport stores the relative light direction")
		expect(State.document.lighting_settings.view_locked, "the document lighting stores the lock")
		expect(State.document.lighting_settings.view_basis.is_equal_approx(_relative), "the document stores the relative light direction")
	)
	step("When the user unlocks and orbits", func():
		scene.get_node("%LockView").button_pressed = false
		_unlocked = light.basis
		camera_rig().orbit(Vector2(-30, 10))
	)
	step("Then the light does not move", func():
		expect(light.basis.is_equal_approx(_unlocked), "the unlocked light keeps its world direction")
	)
	step("When the user locks again and switches documents", func():
		scene.get_node("%LockView").button_pressed = true
		State.set_tabs([State.new_document()], 0)
	)
	step("Then the lock turns off", func():
		expect(not scene.get_node("%LockView").button_pressed, "the lock button turns off")
		expect(not scene.get_lighting_settings().view_locked, "the viewport lock turns off")
	)


func _lock_load() -> void:
	var light_basis := Basis(Vector3.UP, 0.3)
	var view_basis := Basis(Vector3.FORWARD, 0.2)
	step("Given a document that stores a locked light", func():
		_prepare()
		State.document.lighting_settings = {
			"basis": light_basis,
			"color": Color(1, 1, 1, 1),
			"ambient_color": Color(0, 0, 0, 1),
			"shadows": false,
			"shaded": true,
			"view_locked": true,
			"view_basis": view_basis,
		}
		scene.apply_document_lighting()
	)
	step("Then the box is checked and the light keeps its direction", func():
		expect(scene.get_node("%LockView").button_pressed, "the lock box is checked")
		expect(light.basis.is_equal_approx(light_basis), "the light keeps the stored direction")
		expect(scene.get_lighting_settings().view_basis.is_equal_approx(view_basis), "the lock keeps the stored relative direction")
		_lock_relative = view_basis
	)
	step("When the editor camera rotates", func():
		camera_rig().orbit(Vector2(30, 12))
	)
	step("Then the light keeps its angle to the camera", func():
		expect(light.basis.is_equal_approx(camera_rig().basis * _lock_relative), "the locked light follows the camera")
		expect(State.document.lighting_settings.basis.is_equal_approx(light.basis), "the document stores the moved light")
	)
	step("When the user unlocks", func():
		scene.get_node("%LockView").button_pressed = false
		_unlocked = light.basis
		camera_rig().orbit(Vector2(-25, 9))
	)
	step("Then the document is unlocked and the light stays free", func():
		expect(not State.document.lighting_settings.view_locked, "the document stores the unlocked state")
		expect(light.basis.is_equal_approx(_unlocked), "the unlocked light keeps its direction")
	)


func _export_lock() -> void:
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	var export_light: DirectionalLight3D = export_scene.get_node("Light")
	step("Given the export tab with a free preview light", func():
		_prepare()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
		export_scene.get_node("%LockView").button_pressed = false
	)
	step("When the user locks the preview light", func():
		export_scene.get_node("%LockView").button_pressed = true
		_export_relative = exporter._model_camera.basis.inverse() * export_light.basis
	)
	step("Then the export settings store the lock and the relative direction", func():
		expect(State.document.export_settings.lighting.view_locked, "the export settings store the lock")
		expect(State.document.export_settings.lighting.view_basis.is_equal_approx(_export_relative), "the export settings store the relative direction")
		expect(not State.document.lighting_settings.get("view_locked", false), "the editor lock stays off")
	)
	step("When the preview camera orbits", func():
		exporter._model_camera.orbit(Vector2(50, 20))
	)
	step("Then the preview light follows its own camera and saves the turn", func():
		expect(export_light.basis.is_equal_approx(exporter._model_camera.basis * _export_relative), "the preview light follows the preview camera")
		expect(State.document.export_settings.lighting.basis.is_equal_approx(export_light.basis), "the export settings store the turned light")
		expect(State.document.export_settings.lighting.view_basis.is_equal_approx(_export_relative), "the relative direction stays")
	)
	step("When the user unlocks the preview light and orbits", func():
		var free: Basis = export_light.basis
		export_scene.get_node("%LockView").button_pressed = false
		exporter._model_camera.orbit(Vector2(-40, 10))
		_export_relative = free
	)
	step("Then the preview light keeps its world direction", func():
		expect(export_light.basis.is_equal_approx(_export_relative), "the unlocked preview light keeps its direction")
		expect(not State.document.export_settings.lighting.view_locked, "the export settings store the unlocked state")
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _light_drag() -> void:
	step("Given the light widget on a known light", func():
		_prepare()
		scene.get_node("%LightToggle").button_pressed = true
		light.basis = Basis(Vector3.UP, 0.3)
		scene._update_light_handle()
		var camera := camera_rig()
		_drag_start = camera.unproject_position(scene.to_global(scene._light_center + light.basis.z * scene._light_orbit_radius))
		scene._begin_light_drag(_drag_start, camera)
	)
	step("When the user moves the pointer once", func():
		var motion := InputEventMouseMotion.new()
		motion.position = _drag_start + Vector2(40.0, 0.0)
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		scene._handle_light_input(motion)
		_drag_basis = light.basis
	)
	step("Then the drag keeps the pointer for the next motion", func():
		expect(scene._light_dragging, "the drag keeps the pointer")
		expect(not light.basis.is_equal_approx(Basis(Vector3.UP, 0.3)), "the first motion turns the light")
		var motion := InputEventMouseMotion.new()
		motion.position = _drag_start + Vector2(80.0, 0.0)
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		scene._handle_light_input(motion)
		expect(not light.basis.is_equal_approx(_drag_basis), "the second motion turns the light")
		expect(State.document.lighting_settings.basis.is_equal_approx(light.basis), "the document stores the drag")
	)


func _shadow_range() -> void:
	var camera := Camera3D.new()
	var shadow_light := DirectionalLight3D.new()
	add_child(camera)
	add_child(shadow_light)
	var large := AABB(Vector3(-400, -200, -400), Vector3(800, 400, 800))
	var small := AABB(Vector3(-1, -1, -1), Vector3(2, 2, 2))
	step("Given a far camera on a large bounds", func():
		camera.position = Vector3(0, 0, 500)
		VoxelImageRenderer.apply_directional_shadow(shadow_light, camera, large)
	)
	step("Then the range reaches the far side of the bounds", func():
		expect(shadow_light.directional_shadow_max_distance >= 900.0, "the far side is inside the shadow range")
		expect(shadow_light.directional_shadow_max_distance <= VoxelImageRenderer.SHADOW_MAX_DISTANCE, "the range stops at the maximum")
	)
	step("When the camera is near a small bounds", func():
		camera.position = Vector3(0, 0, 10)
		VoxelImageRenderer.apply_directional_shadow(shadow_light, camera, small)
	)
	step("Then the range keeps the default minimum", func():
		expect(shadow_light.directional_shadow_max_distance == VoxelImageRenderer.SHADOW_MIN_DISTANCE, "the range keeps the default minimum")
	)
	step("When the camera is orthographic at two zooms", func():
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.size = 4.0
		VoxelImageRenderer.apply_directional_shadow(shadow_light, camera, large)
		var small_mode: int = shadow_light.directional_shadow_mode
		camera.size = 400.0
		VoxelImageRenderer.apply_directional_shadow(shadow_light, camera, large)
		expect(small_mode == DirectionalLight3D.SHADOW_ORTHOGONAL, "the orthographic mode holds at a small size")
		expect(shadow_light.directional_shadow_mode == DirectionalLight3D.SHADOW_ORTHOGONAL, "the orthographic mode holds at a large size")
	)
	step("When the camera is perspective", func():
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		VoxelImageRenderer.apply_directional_shadow(shadow_light, camera, large)
		expect(shadow_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "the perspective mode uses four splits")
	)
	camera.free()
	shadow_light.free()


func _export_shadow_range() -> void:
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	var rig := export_scene.get_node("%CameraRig")
	var export_light := export_scene.get_node("Light")
	step("Given the export preview with a large bounds and a far camera", func():
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
		rig.bounds_provider = func(): return AABB(Vector3(-400, -200, -400), Vector3(800, 400, 800))
		rig._target = Vector3.ZERO
		rig._yaw = 0.0
		rig._pitch = 0.0
		rig._dist = 900.0
		rig._update()
	)
	step("Then the export light covers the same range", func():
		expect(export_light.directional_shadow_max_distance >= 900.0, "the export light covers the far side")
	)
	rig.bounds_provider = Callable()
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _environment_run() -> void:
	step("Given the editor viewport", func():
		_prepare()
	)
	step("When the user opens the environment row", func():
		scene.get_node("%EnvironmentMenu").button_pressed = true
	)
	step("Then the row shows", func():
		expect(scene.get_node("%EnvironmentBar").visible, "the environment row shows")
	)
	step("When the user enables the light direction tool", func():
		scene.get_node("%LightToggle").button_pressed = true
	)
	step("Then the light handle shows", func():
		expect(scene.get_node("%LightHandle").visible, "the light handle shows")
		expect(scene.get_node("%LightDirection").visible, "the light direction marker shows")
	)
	step("When the user closes the environment row", func():
		scene.get_node("%EnvironmentMenu").button_pressed = false
	)
	step("Then the light widget turns off", func():
		expect(not scene.get_node("%EnvironmentBar").visible, "the environment row hides")
		expect(not scene.get_node("%LightToggle").button_pressed, "the light direction button turns off")
		expect(not scene.get_node("%LightHandle").visible, "the light handle hides")
	)
	step("When the user reopens the row, enables the light, and turns the light off", func():
		scene.get_node("%EnvironmentMenu").button_pressed = true
		scene.get_node("%LightToggle").button_pressed = true
		scene.get_node("%LightToggle").button_pressed = false
	)
	step("Then the row stays open", func():
		expect(scene.get_node("%EnvironmentBar").visible, "the environment row stays open")
		expect(not scene.get_node("%LightHandle").visible, "the light handle hides")
	)
	step("When the user turns shadows off", func():
		scene.get_node("%Shadows").button_pressed = false
	)
	step("Then the light and the settings report no shadows", func():
		expect(not light.shadow_enabled, "the light stops casting shadows")
		expect(not scene.get_lighting_settings().shadows, "the settings report no shadows")
		scene.get_node("%Shadows").button_pressed = true
	)
	step("When the user enables the light direction and disables shading", func():
		scene.get_node("%LightToggle").button_pressed = true
		scene.get_node("%Shaded").button_pressed = false
	)
	step("Then the viewport renders unshaded and the other controls disable", func():
		expect(scene.get_node("VoxelRenderer").unshaded, "the voxel meshes draw unshaded")
		expect((editor_viewport() as SubViewport).debug_draw == Viewport.DEBUG_DRAW_DISABLED, "the debug mode stays off")
		expect(not scene.get_node("%Shaded").button_pressed, "the Shaded button shows unpressed")
		expect(not scene.get_node("%LightToggle").button_pressed, "the light direction turns off")
		expect(not scene.get_node("%LightHandle").visible, "the light handle hides")
		expect(State.document.view_settings.get("view_mode", 0) == 0, "shading off clears the light drag mode")
		for name in ["LightToggle", "LockView", "LightColor", "AmbientColor", "Shadows", "Reset"]:
			expect(scene.get_node("%" + name).disabled, "%s disables while lighting is off" % name)
	)
	step("When the user restores shaded lighting", func():
		scene.get_node("%Shaded").button_pressed = true
	)
	step("Then the other controls enable", func():
		for name in ["LightToggle", "LockView", "LightColor", "AmbientColor", "Shadows", "Reset"]:
			expect(not scene.get_node("%" + name).disabled, "%s enables while lighting is on" % name)
	)
	step("When the user changes the lighting and resets", func():
		scene.get_node("%LightColor").color_changed.emit(Color(0, 1, 0))
		scene.get_node("%LockView").button_pressed = true
		scene.get_node("%Shadows").button_pressed = false
		scene.get_node("%Reset").pressed.emit()
	)
	step("Then the default lighting returns", func():
		var defaults: Dictionary = scene._default_lighting
		expect(light.light_color.is_equal_approx(defaults.color), "the light color returns to the default")
		expect(light.shadow_enabled == defaults.shadows, "the shadows return to the default")
		expect(not scene.get_node("%LockView").button_pressed, "the lock turns off")
		expect(scene.get_node("%Shaded").button_pressed, "shading turns on")
	)


func _saved_lighting() -> void:
	var test_light := DirectionalLight3D.new()
	var test_environment := Environment.new()
	add_child(test_light)
	step("Given saved light and ambient energies", func():
		VoxelImageRenderer.apply_saved_lighting(test_light, test_environment, {
			"basis": Basis(Vector3.UP, 0.5),
			"color": Color(1.0, 0.5, 0.25, 0.75),
			"ambient_color": Color(0.2, 0.3, 0.4, 0.5),
		})
	)
	step("Then the saved values apply", func():
		expect(test_light.basis.is_equal_approx(Basis(Vector3.UP, 0.5)), "the light direction is applied")
		expect(test_light.light_color.is_equal_approx(Color(1.0, 0.5, 0.25)), "the light color is opaque")
		expect(is_equal_approx(test_light.light_energy, 0.75), "the color alpha sets the light energy")
		expect(test_environment.ambient_light_color.is_equal_approx(Color(0.2, 0.3, 0.4)), "the ambient color is opaque")
		expect(is_equal_approx(test_environment.ambient_light_energy, 0.5), "the ambient alpha sets the ambient energy")
	)
	test_light.free()


func _independent_lights() -> void:
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	var export_light: DirectionalLight3D = export_scene.get_node("Light")
	step("Given the export tab with a known export light", func():
		_prepare()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
		export_light.basis = Basis(Vector3.RIGHT, 0.5)
		export_scene.get_node("%LightColor").color_changed.emit(Color(0.0, 0.0, 1.0))
		_export_basis = export_light.basis
	)
	step("When the editor changes its light", func():
		var settings: Dictionary = scene.get_lighting_settings()
		settings.basis = Basis(Vector3.UP, 0.9)
		settings.color = Color(0.0, 1.0, 0.0)
		scene.set_lighting_settings(settings)
	)
	step("Then the export light keeps its color and direction", func():
		expect(export_light.light_color.is_equal_approx(Color(0.0, 0.0, 1.0)), "the export light keeps its color")
		expect(export_light.basis.is_equal_approx(_export_basis), "the export light keeps its direction")
		expect(State.document.export_settings.lighting.color.is_equal_approx(Color(0.0, 0.0, 1.0)), "the export settings keep their color")
		expect(State.document.lighting_settings.color.is_equal_approx(Color(0.0, 1.0, 0.0)), "the editor document stores its own color")
	)
	step("When the export panel changes its light", func():
		export_scene.get_node("%LightColor").color_changed.emit(Color(1.0, 0.0, 0.0))
		var export_settings: Dictionary = export_scene.get_lighting_settings()
		export_settings.basis = Basis(Vector3.FORWARD, 0.4)
		export_scene.set_lighting_settings(export_settings)
	)
	step("Then the editor light keeps its color and direction", func():
		expect(light.light_color.is_equal_approx(Color(0.0, 1.0, 0.0)), "the editor light keeps its color")
		expect(light.basis.is_equal_approx(Basis(Vector3.UP, 0.9)), "the editor light keeps its direction")
		expect(State.document.lighting_settings.color.is_equal_approx(Color(0.0, 1.0, 0.0)), "the editor document keeps its color")
		expect(State.document.export_settings.lighting.color.is_equal_approx(Color(1.0, 0.0, 0.0)), "the export settings store their edit")
		expect(State.document.export_settings.lighting.basis.is_equal_approx(Basis(Vector3.FORWARD, 0.4)), "the export settings store their direction")
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false

extends "res://tests/test.gd"

var scene: Node
var light: DirectionalLight3D
var environment: Environment
var _relative := Basis.IDENTITY
var _unlocked := Basis.IDENTITY
var _lighting_events := 0
var _main_restores := 0


func _ready() -> void:
	test("the viewport light and ambient controls update the scene and the document", _color_run)
	test("the saved document lighting applies to a light and environment", _saved_lighting, "saved_lighting")
	test("the light lock follows the camera and resets with the document", _lock_run)
	test("a document load restores the locked light", _lock_load, "lock_load")
	test("the export panel cannot change the shared lock basis", _export_lock, "export_lock")
	test("the shadow range covers the document bounds", _shadow_range, "shadow_range")
	test("the export preview gets the shadow range", _export_shadow_range, "export_shadow_range")
	test("the environment row owns the light widget and shading controls", _environment_run)
	test("the export panel and the editor share one document light", _shared_light, "shared_light")
	test("one light edit saves once and restores once", _light_loop, "light_loop")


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
	step("When the editor light changes", func():
		scene.get_node("%LightColor").color_changed.emit(Color(0.1, 0.8, 0.3))
	)
	step("Then the export lighting follows the editor light", func():
		var exporter: Node = plugin("ExportPlugin")
		var export_lighting: Dictionary = exporter._normalized_lighting(exporter._view_lighting_source())
		expect(export_lighting.color.is_equal_approx(Color(0.1, 0.8, 0.3)), "the export uses the editor light color")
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
		expect(State.document.lighting_settings.view_locked, "the document lighting stores the lock")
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
	var view_basis := Basis(Vector3.UP, 0.6)
	step("Given a document that stores a locked light", func():
		_prepare()
		State.document.lighting_settings = {
			"basis": Basis(Vector3.UP, 0.3),
			"color": Color(1, 1, 1, 1),
			"ambient_color": Color(0, 0, 0, 1),
			"shadows": false,
			"shaded": true,
			"view_locked": true,
			"view_basis": view_basis,
		}
		State.lighting_changed.emit()
	)
	step("Then the box is checked and the basis is stored", func():
		expect(scene.get_node("%LockView").button_pressed, "the lock box is checked")
		expect(scene._view_light_basis.is_equal_approx(view_basis), "the view basis matches the document")
	)
	step("When the editor camera rotates", func():
		camera_rig().orbit(Vector2(30, 12))
	)
	step("Then the light follows the camera and the basis", func():
		expect(light.basis.is_equal_approx(camera_rig().basis * view_basis), "the locked light follows the camera")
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
	var view_basis := Basis(Vector3.UP, 0.5)
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	step("Given a document that stores a locked light", func():
		_prepare()
		State.document.lighting_settings = {
			"basis": Basis(Vector3.UP, 0.2),
			"color": Color(1, 1, 1, 1),
			"ambient_color": Color(0, 0, 0, 1),
			"shadows": false,
			"shaded": true,
			"view_locked": true,
			"view_basis": view_basis,
		}
		State.lighting_changed.emit()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
	)
	step("Then the export panel shows the lock and the stored basis", func():
		expect(export_scene.get_node("%LockView").button_pressed, "the export lock box is checked")
		expect(export_scene._view_light_basis.is_equal_approx(view_basis), "the export view basis matches the document")
	)
	step("When the export camera rotates and the export panel changes the light color", func():
		exporter._model_camera._yaw += 0.4
		exporter._model_camera._update()
		export_scene.get_node("%LightColor").color_changed.emit(Color(0.4, 0.5, 1.0))
	)
	step("Then the editor keeps its lock and basis", func():
		expect(scene.get_node("%LockView").button_pressed, "the editor lock stays checked")
		expect(scene._view_light_basis.is_equal_approx(view_basis), "the editor view basis stays")
		expect(State.document.lighting_settings.view_basis.is_equal_approx(view_basis), "the document view basis stays")
	)
	step("When the export panel unlocks", func():
		export_scene.get_node("%LockView").button_pressed = false
	)
	step("Then the document keeps the view basis", func():
		expect(not State.document.lighting_settings.view_locked, "the document stores the unlocked state")
		expect(State.document.lighting_settings.view_basis.is_equal_approx(view_basis), "the export lock keeps the stored basis")
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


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


func _shared_light() -> void:
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	step("Given the editor and the export panel", func():
		_prepare()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
	)
	step("When the export panel changes the light color", func():
		export_scene.get_node("%LightColor").color_changed.emit(Color(1.0, 0.0, 0.0))
	)
	step("Then the document and the editor light use the color", func():
		var saved: Color = State.document.lighting_settings.color
		expect(Color(saved.r, saved.g, saved.b).is_equal_approx(Color(1.0, 0.0, 0.0)), "the document stores the export edit")
		expect(light.light_color.is_equal_approx(Color(1.0, 0.0, 0.0)), "the editor light uses the export edit")
	)
	step("When the editor changes the light color", func():
		scene.get_node("%LightColor").color_changed.emit(Color(0.0, 1.0, 0.0))
	)
	step("Then the export panel follows the editor light", func():
		expect(export_scene.get_node("%LightColor").color.is_equal_approx(Color(0.0, 1.0, 0.0)), "the export panel follows the editor light")
		expect(State.document.lighting_settings.color.is_equal_approx(Color(0.0, 1.0, 0.0, 1.0)), "the document stores the editor edit")
	)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _light_loop() -> void:
	_lighting_events = 0
	_main_restores = 0
	var exporter: Node = plugin("ExportPlugin")
	var export_scene: Node = exporter._model_scene
	step("Given the export tab with counters on the shared lighting signal", func():
		_prepare()
		exporter._menu_item.get_node("ExportBtn").button_pressed = true
		exporter._sync()
		State.lighting_changed.connect(_count_lighting_event)
		scene.lighting_changed.connect(_count_main_restore)
	)
	step("When the export panel changes the light color once", func():
		export_scene.get_node("%LightColor").color_changed.emit(Color(0.3, 0.6, 0.9))
	)
	step("Then one save and one restore happen", func():
		expect(_lighting_events == 1, "one edit emits one shared notification")
		expect(_main_restores == 1, "the editor restores once")
		expect(State.document.lighting_settings.color.is_equal_approx(Color(0.3, 0.6, 0.9, 1.0)), "the document holds the edit")
	)
	State.lighting_changed.disconnect(_count_lighting_event)
	scene.lighting_changed.disconnect(_count_main_restore)
	exporter._menu_item.get_node("ExportBtn").button_pressed = false


func _count_lighting_event() -> void:
	_lighting_events += 1


func _count_main_restore() -> void:
	_main_restores += 1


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

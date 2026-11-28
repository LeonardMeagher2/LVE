extends RefCounted


const MAX_SIZE := 4096
var patches: Array[Dictionary] = []
var patch_ids := {}
var size := Vector2i.ZERO
var padding := 1
var compress_uniform := true
var albedo: Image
var orm: Image
var emission: Image
var emission_energy := 1.0
var has_transparency := false
var profile := false


func add_patch(materials: PackedFloat32Array, dimensions: Vector2i, checkpoint := Callable()) -> int:
	var uniform := compress_uniform
	if uniform:
		for base in range(VoxelFrame.MATERIAL_STRIDE, materials.size(), VoxelFrame.MATERIAL_STRIDE):
			if base % (VoxelFrame.MATERIAL_STRIDE * 4096) == 0 and checkpoint.is_valid() and not checkpoint.call(0):
				return -1
			for component in VoxelFrame.MATERIAL_STRIDE:
				if materials[base + component] != materials[component]:
					uniform = false
					break
			if not uniform:
				break
	if uniform:
		materials = materials.slice(0, VoxelFrame.MATERIAL_STRIDE)
		dimensions = Vector2i.ONE
	var key := [dimensions, materials]
	if patch_ids.has(key):
		return patch_ids[key]
	var id := patches.size()
	patch_ids[key] = id
	var patch := {"size": dimensions, "materials": materials, "position": Vector2i.ZERO}
	patches.append(patch)
	for base in range(0, materials.size(), VoxelFrame.MATERIAL_STRIDE):
		if base % (VoxelFrame.MATERIAL_STRIDE * 4096) == 0 and checkpoint.is_valid() and not checkpoint.call(0):
			return -1
		has_transparency = has_transparency or materials[base + 3] < 1.0
		for component in 3:
			emission_energy = maxf(emission_energy, materials[base + VoxelFrame.MATERIAL_EMISSION + component])
	return id


func _shelf_pack(width: int, order: Array) -> Vector2i:
	var border := padding * 2
	var x := 0
	var y := 0
	var row_height := 0
	var used_x := 0
	for patch in order:
		var padded: Vector2i = patch.size + Vector2i.ONE * border
		if x + padded.x > width:
			used_x = maxi(used_x, x)
			y += row_height
			x = 0
			row_height = 0
		patch.position = Vector2i(x, y) + Vector2i.ONE * padding
		x += padded.x
		row_height = maxi(row_height, padded.y)
	used_x = maxi(used_x, x)
	return Vector2i(used_x, y + row_height)


func _shelf_height(width: int, order: Array) -> int:
	var border := padding * 2
	var x := 0
	var y := 0
	var row_height := 0
	for patch in order:
		var padded: Vector2i = patch.size + Vector2i.ONE * border
		if padded.x > width:
			return -1
		if x + padded.x > width:
			y += row_height
			x = 0
			row_height = 0
		x += padded.x
		row_height = maxi(row_height, padded.y)
	return y + row_height


func bake(checkpoint: Callable) -> Error:
	if patches.is_empty():
		return OK
	var order_started := Time.get_ticks_usec()
	var order := patches.duplicate()
	order.sort_custom(func(a, b):
		if a.size.y != b.size.y:
			return a.size.y > b.size.y
		return a.size.x > b.size.x
	)
	var widest := 0
	var total_width := 0
	for patch in order:
		var padded_width: int = patch.size.x + padding * 2
		widest = maxi(widest, padded_width)
		total_width += padded_width
	if widest > MAX_SIZE:
		return ERR_OUT_OF_MEMORY
	var width_limit := mini(MAX_SIZE, total_width)
	var step := maxi(8, ceili(widest * 0.02))
	var best_width := -1
	var best_height := 0
	var best_area := 1 << 60
	var width := widest
	while width <= width_limit:
		var height := _shelf_height(width, order)
		if height > 0 and height <= MAX_SIZE:
			var packed_area := width * height
			if packed_area < best_area:
				best_area = packed_area
				best_width = width
				best_height = height
		if width == width_limit:
			break
		width = mini(width_limit, width + step)
	if best_width < 0:
		return ERR_OUT_OF_MEMORY
	var pack_started := Time.get_ticks_usec()
	var packed := _shelf_pack(best_width, order)
	if packed.x <= 0 or packed.y <= 0:
		return ERR_OUT_OF_MEMORY
	size = packed
	var pack_us := Time.get_ticks_usec() - pack_started
	var order_us := pack_started - order_started
	if profile:
		print("MEASURE atlas_layout: width=%d shelf_height=%d packed=%s layout_ms=%d pack_ms=%d" % [best_width, best_height, packed, order_us / 1000, pack_us / 1000])
	var alloc_started := Time.get_ticks_usec()
	albedo = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	orm = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	emission = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	var albedo_bytes := PackedByteArray()
	albedo_bytes.resize(size.x * size.y * 4)
	var finish_bytes := PackedByteArray()
	finish_bytes.resize(size.x * size.y * 3)
	var emission_bytes := PackedByteArray()
	emission_bytes.resize(size.x * size.y * 3)
	var fill_started := Time.get_ticks_usec()
	var alloc_us := fill_started - alloc_started
	for patch_index in patches.size():
		var patch := patches[patch_index]
		var materials: PackedFloat32Array = patch.materials
		var patch_size: Vector2i = patch.size
		var position: Vector2i = patch.position
		var content := patch_size.x * patch_size.y
		var albedo_texels := PackedInt32Array()
		albedo_texels.resize(content)
		var finish_texels := PackedInt32Array()
		finish_texels.resize(content)
		var emission_texels := PackedInt32Array()
		emission_texels.resize(content)
		for index in content:
			var base := index * VoxelFrame.MATERIAL_STRIDE
			var red := roundi(clampf(materials[base] * 255.0, 0.0, 255.0))
			var green := roundi(clampf(materials[base + 1] * 255.0, 0.0, 255.0))
			var blue := roundi(clampf(materials[base + 2] * 255.0, 0.0, 255.0))
			var alpha := roundi(clampf(materials[base + 3] * 255.0, 0.0, 255.0))
			albedo_texels[index] = red | (green << 8) | (blue << 16) | (alpha << 24)
			finish_texels[index] = 255 | (roundi(clampf(materials[base + VoxelFrame.MATERIAL_ROUGHNESS] * 255.0, 0.0, 255.0)) << 8) | (roundi(clampf(materials[base + VoxelFrame.MATERIAL_METALLIC] * 255.0, 0.0, 255.0)) << 16)
			var glow := (Color(materials[base + 4], materials[base + 5], materials[base + 6]) / emission_energy).linear_to_srgb()
			emission_texels[index] = roundi(clampf(glow.r * 255.0, 0.0, 255.0)) | (roundi(clampf(glow.g * 255.0, 0.0, 255.0)) << 8) | (roundi(clampf(glow.b * 255.0, 0.0, 255.0)) << 16)
		for y in range(-padding, patch_size.y + padding):
			if not checkpoint.call(patch_index):
				return ERR_UNAVAILABLE
			var content_row := clampi(y, 0, patch_size.y - 1) * patch_size.x
			var row_start := (position.y + y) * size.x + position.x
			for x in range(-padding, patch_size.x + padding):
				var source := content_row + clampi(x, 0, patch_size.x - 1)
				var texel := row_start + x
				albedo_bytes.encode_u32(texel * 4, albedo_texels[source])
				var offset := texel * 3
				var finish_texel := finish_texels[source]
				var emission_texel := emission_texels[source]
				finish_bytes[offset] = finish_texel & 0xFF
				finish_bytes[offset + 1] = (finish_texel >> 8) & 0xFF
				finish_bytes[offset + 2] = (finish_texel >> 16) & 0xFF
				emission_bytes[offset] = emission_texel & 0xFF
				emission_bytes[offset + 1] = (emission_texel >> 8) & 0xFF
				emission_bytes[offset + 2] = (emission_texel >> 16) & 0xFF
	albedo.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, albedo_bytes)
	orm.set_data(size.x, size.y, false, Image.FORMAT_RGB8, finish_bytes)
	emission.set_data(size.x, size.y, false, Image.FORMAT_RGB8, emission_bytes)
	var fill_us := Time.get_ticks_usec() - fill_started
	albedo.flip_y()
	orm.flip_y()
	emission.flip_y()
	var flip_us := Time.get_ticks_usec() - fill_started - fill_us
	if profile:
		print("MEASURE atlas_bake: size=%s patches=%d order_ms=%d alloc_ms=%d fill_ms=%d flip_ms=%d" % [size, patches.size(), order_us / 1000, alloc_us / 1000, fill_us / 1000, flip_us / 1000])
	patch_ids.clear()
	for patch in patches:
		patch.materials = PackedFloat32Array()
	return OK


func patch_uvs(patch_id: int) -> PackedVector2Array:
	var patch := patches[patch_id]
	var start := Vector2(patch.position) / Vector2(size)
	var end := Vector2(patch.position + patch.size) / Vector2(size)
	return PackedVector2Array([start, Vector2(end.x, start.y), end, Vector2(start.x, end.y)])


func create_material(template: StandardMaterial3D = null, filter := BaseMaterial3D.TEXTURE_FILTER_NEAREST) -> StandardMaterial3D:
	var material: StandardMaterial3D = template.duplicate() if template else StandardMaterial3D.new()
	material.resource_name = "VoxelAtlas"
	material.texture_filter = filter
	material.texture_repeat = false
	material.vertex_color_use_as_albedo = false
	if albedo == null:
		return material
	material.albedo_texture = ImageTexture.create_from_image(albedo)
	var finish := ImageTexture.create_from_image(orm)
	material.metallic = 1.0
	material.metallic_texture = finish
	material.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	material.roughness_texture = finish
	material.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	material.emission_enabled = true
	material.emission = Color.WHITE
	material.emission_operator = BaseMaterial3D.EMISSION_OP_MULTIPLY
	material.emission_energy_multiplier = emission_energy
	material.emission_texture = ImageTexture.create_from_image(emission)
	if has_transparency:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material

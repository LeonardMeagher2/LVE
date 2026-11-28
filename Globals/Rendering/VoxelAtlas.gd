extends RefCounted


const MAX_SIZE := 4096
var patches: Array[Dictionary] = []
var patch_ids := {}
var size := Vector2i.ZERO
var padding := 1
var albedo: Image
var orm: Image
var emission: Image
var normal: Image
var emission_energy := 1.0
var has_transparency := false


func add_patch(materials: PackedFloat32Array, dimensions: Vector2i, checkpoint := Callable(), normal_texels := PackedByteArray()) -> int:
	var uniform := normal_texels.is_empty()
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
	var key := [dimensions, materials, normal_texels]
	if patch_ids.has(key):
		return patch_ids[key]
	var id := patches.size()
	patch_ids[key] = id
	var patch := {"size": dimensions, "materials": materials, "position": Vector2i.ZERO}
	if not normal_texels.is_empty():
		patch.normals = normal_texels
	patches.append(patch)
	for base in range(0, materials.size(), VoxelFrame.MATERIAL_STRIDE):
		if base % (VoxelFrame.MATERIAL_STRIDE * 4096) == 0 and checkpoint.is_valid() and not checkpoint.call(0):
			return -1
		has_transparency = has_transparency or materials[base + 3] < 1.0
		for component in 3:
			emission_energy = maxf(emission_energy, materials[base + VoxelFrame.MATERIAL_EMISSION + component])
	return id


func _tree_pack(width: int, order: Array) -> int:
	var root := {"x": 0, "y": 0, "w": width, "h": MAX_SIZE, "used": false}
	var used_height := 0
	var border := padding * 2
	for patch in order:
		var padded: Vector2i = patch.size + Vector2i.ONE * border
		var node := _find_free_node(root, padded)
		if node.is_empty():
			return -1
		node.used = true
		if node.w > padded.x:
			node.right = {"x": node.x + padded.x, "y": node.y, "w": node.w - padded.x, "h": padded.y, "used": false}
		if node.h > padded.y:
			node.bottom = {"x": node.x, "y": node.y + padded.y, "w": node.w, "h": node.h - padded.y, "used": false}
		patch.position = Vector2i(node.x, node.y) + Vector2i.ONE * padding
		used_height = maxi(used_height, node.y + padded.y)
	return used_height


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


func _find_free_node(node: Dictionary, padded: Vector2i) -> Dictionary:
	if node.is_empty():
		return {}
	if node.get("used", false):
		var right := _find_free_node(node.get("right", {}), padded)
		var bottom := _find_free_node(node.get("bottom", {}), padded)
		if right.is_empty():
			return bottom
		if bottom.is_empty():
			return right
		var right_area: int = right.w * right.h
		var bottom_area: int = bottom.w * bottom.h
		return right if right_area <= bottom_area else bottom
	if node.w >= padded.x and node.h >= padded.y:
		return node
	return {}


func bake(checkpoint: Callable) -> Error:
	if patches.is_empty():
		return OK
	var order := patches.duplicate()
	order.sort_custom(func(a, b):
		if a.size.y != b.size.y:
			return a.size.y > b.size.y
		return a.size.x > b.size.x
	)
	var area := 0
	var widest := 0
	for patch in order:
		area += (patch.size.x + padding * 2) * (patch.size.y + padding * 2)
		widest = maxi(widest, patch.size.x + padding * 2)
	if widest > MAX_SIZE:
		return ERR_OUT_OF_MEMORY
	var start_width := maxi(widest, ceili(sqrt(area)))
	var candidates: Array[int] = []
	if widest < start_width:
		candidates.append(widest)
	var candidate := start_width
	while candidate <= MAX_SIZE:
		if not candidates.has(candidate):
			candidates.append(candidate)
		if candidate == MAX_SIZE:
			break
		candidate = mini(MAX_SIZE, ceili(candidate * 1.25))
	var best_width := -1
	var best_height := 0
	var best_area := 1 << 60
	for width in candidates:
		var height := _shelf_height(width, order)
		if height > 0 and height <= MAX_SIZE:
			var packed_area := width * height
			if packed_area < best_area:
				best_area = packed_area
				best_width = width
				best_height = height
	if best_width < 0:
		return ERR_OUT_OF_MEMORY
	var packed_height := _tree_pack(best_width, order)
	if packed_height <= 0:
		return ERR_OUT_OF_MEMORY
	size = Vector2i(best_width, packed_height)
	albedo = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	orm = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	emission = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	var has_normals := false
	for patch in patches:
		if patch.has("normals"):
			has_normals = true
			break
	if has_normals:
		normal = Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
	var albedo_bytes := PackedByteArray()
	albedo_bytes.resize(size.x * size.y * 4)
	var finish_bytes := PackedByteArray()
	finish_bytes.resize(size.x * size.y * 3)
	var emission_bytes := PackedByteArray()
	emission_bytes.resize(size.x * size.y * 3)
	var normal_bytes := PackedByteArray()
	if has_normals:
		normal_bytes.resize(size.x * size.y * 4)
		for texel in size.x * size.y:
			normal_bytes.encode_u32(texel * 4, 0xFFFF8080)
	for patch_index in patches.size():
		var patch := patches[patch_index]
		var materials: PackedFloat32Array = patch.materials
		var patch_size: Vector2i = patch.size
		var position: Vector2i = patch.position
		var patch_normals: PackedByteArray = patch.get("normals", PackedByteArray())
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
				if has_normals and not patch_normals.is_empty():
					normal_bytes[texel * 4] = patch_normals[source * 4]
					normal_bytes[texel * 4 + 1] = patch_normals[source * 4 + 1]
					normal_bytes[texel * 4 + 2] = patch_normals[source * 4 + 2]
					normal_bytes[texel * 4 + 3] = patch_normals[source * 4 + 3]
	albedo.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, albedo_bytes)
	orm.set_data(size.x, size.y, false, Image.FORMAT_RGB8, finish_bytes)
	emission.set_data(size.x, size.y, false, Image.FORMAT_RGB8, emission_bytes)
	if has_normals:
		var first_normal := normal_bytes.decode_u32(0)
		var uniform_normal := true
		for texel in size.x * size.y:
			if normal_bytes.decode_u32(texel * 4) != first_normal:
				uniform_normal = false
				break
		if uniform_normal:
			var flat := PackedByteArray()
			flat.resize(4)
			flat.encode_u32(0, first_normal)
			normal = Image.create_empty(1, 1, false, Image.FORMAT_RGBA8)
			normal.set_data(1, 1, false, Image.FORMAT_RGBA8, flat)
		else:
			normal.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, normal_bytes)
	albedo.flip_y()
	orm.flip_y()
	emission.flip_y()
	if normal != null:
		normal.flip_y()
	patch_ids.clear()
	for patch in patches:
		patch.materials = PackedFloat32Array()
		if patch.has("normals"):
			patch.normals = PackedByteArray()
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
	if normal != null:
		material.normal_enabled = true
		material.normal_texture = ImageTexture.create_from_image(normal)
		material.normal_scale = 1.0
	if has_transparency:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return material

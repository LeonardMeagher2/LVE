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


func _skyline_pack(width: int, order: Array, commit: bool) -> Vector2i:
	var border := padding * 2
	var segments: Array[Vector3i] = [Vector3i(0, 0, width)]
	var used := Vector2i.ZERO
	for patch in order:
		var rect: Vector2i = patch.size + Vector2i.ONE * border
		if rect.x > width:
			return Vector2i.ZERO
		var best_x := -1
		var best_y := 0
		var best_top := 1 << 30
		for segment in segments:
			if segment.x + rect.x > width:
				continue
			var top := segment.y
			for other in segments:
				if other.x >= segment.x + rect.x:
					break
				if other.x >= segment.x:
					top = maxi(top, other.y)
			var candidate := top + rect.y
			if candidate < best_top or (candidate == best_top and segment.x < best_x):
				best_top = candidate
				best_x = segment.x
				best_y = top
		if best_x < 0 or best_top > MAX_SIZE:
			return Vector2i.ZERO
		if commit:
			patch.position = Vector2i(best_x, best_y) + Vector2i.ONE * padding
		_skyline_raise(segments, best_x, rect.x, best_top)
		used.x = maxi(used.x, best_x + rect.x)
		used.y = maxi(used.y, best_top)
	return used


func _skyline_raise(segments: Array[Vector3i], x: int, rect_width: int, top: int) -> void:
	var end := x + rect_width
	var updated: Array[Vector3i] = []
	var raised := false
	for segment in segments:
		var segment_end := segment.x + segment.z
		if segment_end <= x or segment.x >= end:
			updated.append(segment)
			continue
		if segment.x < x:
			updated.append(Vector3i(segment.x, segment.y, x - segment.x))
		if not raised:
			updated.append(Vector3i(x, top, rect_width))
			raised = true
		if segment_end > end:
			updated.append(Vector3i(end, segment.y, segment_end - end))
	var merged: Array[Vector3i] = []
	for segment in updated:
		if not merged.is_empty():
			var previous: Vector3i = merged[merged.size() - 1]
			if previous.y == segment.y and previous.x + previous.z == segment.x:
				merged[merged.size() - 1] = Vector3i(previous.x, previous.y, previous.z + segment.z)
				continue
		merged.append(segment)
	segments.assign(merged)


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
	var padded_area := 0
	for patch in order:
		var padded_width: int = patch.size.x + padding * 2
		widest = maxi(widest, padded_width)
		total_width += padded_width
		padded_area += padded_width * (patch.size.y + padding * 2)
	if widest > MAX_SIZE:
		return ERR_OUT_OF_MEMORY
	var width_limit := mini(MAX_SIZE, total_width)
	var lower := mini(maxi(widest, ceili(sqrt(float(padded_area)))), width_limit)
	var coarse_step := maxi(4, ceili(float(width_limit - lower) / 12.0))
	var best_width := lower
	var best_size := Vector2i.ZERO
	var best_area := 1 << 60
	var width := lower
	while true:
		var candidate := _skyline_pack(width, order, false)
		if candidate.x > 0:
			var candidate_area := candidate.x * candidate.y
			if candidate_area < best_area:
				best_area = candidate_area
				best_width = width
				best_size = candidate
		if width == width_limit:
			break
		width = mini(width_limit, width + coarse_step)
	var refine_step := maxi(1, coarse_step / 8)
	var refine_from := maxi(lower, best_width - coarse_step)
	var refine_to := mini(width_limit, best_width + coarse_step)
	width = refine_from
	while width <= refine_to:
		if width != best_width:
			var candidate := _skyline_pack(width, order, false)
			if candidate.x > 0:
				var candidate_area := candidate.x * candidate.y
				if candidate_area < best_area:
					best_area = candidate_area
					best_width = width
					best_size = candidate
		if width == refine_to:
			break
		width = mini(refine_to, width + refine_step)
	if best_size.x <= 0:
		return ERR_OUT_OF_MEMORY
	var pack_started := Time.get_ticks_usec()
	var packed := _skyline_pack(best_width, order, true)
	if packed.x <= 0 or packed.y <= 0:
		return ERR_OUT_OF_MEMORY
	size = packed
	var pack_us := Time.get_ticks_usec() - pack_started
	var order_us := pack_started - order_started
	if profile:
		print("MEASURE atlas_layout: width=%d scan_height=%d packed=%s layout_ms=%d pack_ms=%d" % [best_width, best_size.y, packed, order_us / 1000, pack_us / 1000])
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

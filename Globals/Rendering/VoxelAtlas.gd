extends RefCounted


const MAX_SIZE := 4096
const WORD_BITS := 62
const WORD_MASK := (1 << 62) - 1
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
var thread_budget := 0
var pack_side_us := 0
var pack_side_max_us := 0


func add_patch(materials: PackedFloat32Array, dimensions: Vector2i, checkpoint := Callable(), mask := PackedByteArray()) -> int:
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
	if mask.size() != dimensions.x * dimensions.y:
		mask = PackedByteArray()
	else:
		var full := true
		for value in mask:
			if value == 0:
				full = false
				break
		if full:
			mask = PackedByteArray()
	var key := [dimensions, materials]
	if patch_ids.has(key):
		var existing_id: int = patch_ids[key]
		var existing: Dictionary = patches[existing_id]
		var current: PackedByteArray = existing.mask
		if mask.is_empty():
			existing.mask = PackedByteArray()
		elif not current.is_empty():
			var full := true
			for index in mask.size():
				if mask[index] != 0:
					current[index] = 1
			for value in current:
				if value == 0:
					full = false
					break
			existing.mask = PackedByteArray() if full else current
		return existing_id
	var id := patches.size()
	patch_ids[key] = id
	var patch := {"size": dimensions, "materials": materials, "position": Vector2i.ZERO, "mask": mask}
	patches.append(patch)
	for base in range(0, materials.size(), VoxelFrame.MATERIAL_STRIDE):
		if base % (VoxelFrame.MATERIAL_STRIDE * 4096) == 0 and checkpoint.is_valid() and not checkpoint.call(0):
			return -1
		has_transparency = has_transparency or materials[base + 3] < 1.0
		for component in 3:
			emission_energy = maxf(emission_energy, materials[base + VoxelFrame.MATERIAL_EMISSION + component])
	return id


func _pack_item(patch: Dictionary) -> Dictionary:
	var size: Vector2i = patch.size
	var border := padding * 2
	var width := size.x + border
	var height := size.y + border
	var words := ceili(float(width) / float(WORD_BITS))
	var item := {"patch": patch, "width": width, "height": height, "words": words, "bits": PackedInt64Array(), "mask": PackedByteArray(), "bottom": PackedInt32Array(), "top": PackedInt32Array(), "mask_texels": 0, "dilated_texels": 0, "profile_texels": 0, "area": width * height}
	var bits := PackedInt64Array()
	bits.resize(words * height)
	var mask: PackedByteArray = patch.mask
	if mask.is_empty():
		for y in height:
			var base := y * words
			var remaining := width
			for k in words:
				var count := mini(remaining, WORD_BITS)
				bits[base + k] = (1 << count) - 1
				remaining -= count
		var full_bottom := PackedInt32Array()
		full_bottom.resize(width)
		full_bottom.fill(0)
		var full_top := PackedInt32Array()
		full_top.resize(width)
		full_top.fill(height - 1)
		item.bits = bits
		item.bottom = full_bottom
		item.top = full_top
		return item
	var dilated := _dilate_mask(mask, size, padding)
	var bottom := PackedInt32Array()
	bottom.resize(width)
	bottom.fill(-1)
	var top := PackedInt32Array()
	top.resize(width)
	top.fill(-1)
	var dilated_texels := 0
	for y in height:
		var row := y * width
		var base := y * words
		for x in width:
			if dilated[row + x] == 0:
				continue
			dilated_texels += 1
			bits[base + x / WORD_BITS] |= 1 << (x % WORD_BITS)
			if bottom[x] < 0:
				bottom[x] = y
			top[x] = y
	var profile_texels := 0
	for x in width:
		if bottom[x] >= 0:
			profile_texels += top[x] - bottom[x] + 1
	var mask_texels := 0
	for value in mask:
		mask_texels += value
	item.bits = bits
	item.mask = dilated
	item.bottom = bottom
	item.top = top
	item.area = dilated_texels
	item.mask_texels = mask_texels
	item.dilated_texels = dilated_texels
	item.profile_texels = profile_texels
	return item


func _dilate_mask(mask: PackedByteArray, dimensions: Vector2i, border: int) -> PackedByteArray:
	var width := dimensions.x + border * 2
	var height := dimensions.y + border * 2
	var radius := border * 2
	var horizontal := PackedByteArray()
	horizontal.resize(width * dimensions.y)
	for y in dimensions.y:
		var source_row := y * dimensions.x
		var target_row := y * width
		var count := 0
		for x in width:
			if x < dimensions.x and mask[source_row + x] != 0:
				count += 1
			var leave := x - radius - 1
			if leave >= 0 and leave < dimensions.x and mask[source_row + leave] != 0:
				count -= 1
			if count > 0:
				horizontal[target_row + x] = 1
	var dilated := PackedByteArray()
	dilated.resize(width * height)
	for x in width:
		var count := 0
		for y in height:
			if y < dimensions.y and horizontal[y * width + x] != 0:
				count += 1
			var leave := y - radius - 1
			if leave >= 0 and leave < dimensions.y and horizontal[leave * width + x] != 0:
				count -= 1
			if count > 0:
				dilated[y * width + x] = 1
	return dilated


func _pack_side_task(index: int, context: Dictionary) -> void:
	var positions := []
	positions.resize(context["order"].size())
	var started := Time.get_ticks_usec() if profile else 0
	var used := _bitmap_pack(context["sides"][index], context["order"], positions)
	var elapsed := Time.get_ticks_usec() - started if profile else 0
	context["lock"].lock()
	context["results"][index] = used
	context["position_results"][index] = positions
	if profile:
		pack_side_us += elapsed
		pack_side_max_us = maxi(pack_side_max_us, elapsed)
	context["lock"].unlock()


func _bitmap_pack(side: int, order: Array, positions: Array) -> Vector2i:
	var occupancy_words := ceili(float(side) / float(WORD_BITS)) + 1
	var grid := PackedInt64Array()
	grid.resize(side * occupancy_words)
	var current_row := 0
	var used := Vector2i.ZERO
	for item_index in order.size():
		var item: Dictionary = order[item_index]
		var width: int = item.width
		var height: int = item.height
		var item_words: int = item.words
		var item_bits: PackedInt64Array = item.bits
		if width > side:
			return Vector2i.ZERO
		var compact_offsets := PackedInt32Array()
		var compact_values := PackedInt64Array()
		for r in height:
			var item_base := r * item_words
			for k in item_words:
				var packed_value := item_bits[item_base + k]
				if packed_value != 0:
					compact_offsets.append(r * occupancy_words + k)
					compact_values.append(packed_value)
		var compact_count := compact_values.size()
		var placed := false
		while current_row + height <= side:
			var x := 0
			while x + width <= side:
				var word_index := x / WORD_BITS
				var shift := x % WORD_BITS
				var fits := true
				var base := current_row * occupancy_words + word_index
				if shift == 0:
					for packed_index in compact_count:
						if grid[base + compact_offsets[packed_index]] & compact_values[packed_index] != 0:
							fits = false
							break
				else:
					for packed_index in compact_count:
						var value := compact_values[packed_index]
						var at := base + compact_offsets[packed_index]
						if grid[at] & ((value << shift) & WORD_MASK) != 0:
							fits = false
							break
						var high := value >> (WORD_BITS - shift)
						if high != 0 and grid[at + 1] & high != 0:
							fits = false
							break
				if fits:
					positions[item_index] = Vector2i(x, current_row) + Vector2i.ONE * padding
					_bitmap_mark(grid, occupancy_words, x, current_row, item)
					used.x = maxi(used.x, x + width)
					used.y = maxi(used.y, current_row + height)
					placed = true
					break
				x += 1
			if placed:
				break
			current_row += 1
		if not placed:
			return Vector2i.ZERO
	return used


func _bitmap_mark(grid: PackedInt64Array, words_per_row: int, x: int, y: int, item: Dictionary) -> void:
	var words: int = item.words
	var bits: PackedInt64Array = item.bits
	var height: int = item.height
	var word_index := x / WORD_BITS
	var shift := x % WORD_BITS
	for r in height:
		var base := (y + r) * words_per_row + word_index
		var item_base := r * words
		for k in words:
			var value := bits[item_base + k]
			if value == 0:
				continue
			if shift == 0:
				grid[base + k] |= value
			else:
				grid[base + k] |= (value << shift) & WORD_MASK
				grid[base + k + 1] |= value >> (WORD_BITS - shift)


func _pack_items_task(index: int, step: int, context: Dictionary) -> void:
	var patches: Array = context["patches"]
	var items: Array = context["items"]
	var start := index * step
	var end := mini(start + step, patches.size())
	var widest := 0
	var padded_area := 0
	var masked_patches := 0
	var masked_area := 0
	var mask_texels := 0
	var masked_dilated := 0
	var masked_profile := 0
	var full_floor := 0
	for item_index in range(start, end):
		var item := _pack_item(patches[item_index])
		items[item_index] = item
		var item_width: int = item.width
		widest = maxi(widest, item_width)
		var box_area: int = item_width * item.height
		padded_area += box_area
		if item.mask.is_empty():
			full_floor += box_area
		else:
			masked_patches += 1
			masked_area += box_area
			mask_texels += item.mask_texels
			masked_dilated += item.dilated_texels
			masked_profile += item.profile_texels
	context["lock"].lock()
	context["widest"] = maxi(int(context["widest"]), widest)
	context["padded_area"] = int(context["padded_area"]) + padded_area
	context["masked_patches"] = int(context["masked_patches"]) + masked_patches
	context["masked_area"] = int(context["masked_area"]) + masked_area
	context["mask_texels"] = int(context["mask_texels"]) + mask_texels
	context["masked_dilated"] = int(context["masked_dilated"]) + masked_dilated
	context["masked_profile"] = int(context["masked_profile"]) + masked_profile
	context["full_floor"] = int(context["full_floor"]) + full_floor
	context["lock"].unlock()


func _fill_items_task(index: int, step: int, context: Dictionary) -> void:
	var items: Array = context["items"]
	var albedo: PackedByteArray = context["albedo"]
	var finish: PackedByteArray = context["finish"]
	var emission: PackedByteArray = context["emission"]
	var start := index * step
	var end := mini(start + step, items.size())
	var convert_us := 0
	var blit_us := 0
	for item_index in range(start, end):
		var item: Dictionary = items[item_index]
		var patch: Dictionary = item.patch
		var materials: PackedFloat32Array = patch.materials
		var patch_size: Vector2i = patch.size
		var position: Vector2i = patch.position
		var dilated: PackedByteArray = item.mask
		var padded_width: int = item.width
		var content := patch_size.x * patch_size.y
		var albedo_texels := PackedInt32Array()
		albedo_texels.resize(content)
		var finish_texels := PackedInt32Array()
		finish_texels.resize(content)
		var emission_texels := PackedInt32Array()
		emission_texels.resize(content)
		var convert_started := Time.get_ticks_usec() if profile else 0
		for texel_index in content:
			var base := texel_index * VoxelFrame.MATERIAL_STRIDE
			var red := roundi(clampf(materials[base] * 255.0, 0.0, 255.0))
			var green := roundi(clampf(materials[base + 1] * 255.0, 0.0, 255.0))
			var blue := roundi(clampf(materials[base + 2] * 255.0, 0.0, 255.0))
			var alpha := roundi(clampf(materials[base + 3] * 255.0, 0.0, 255.0))
			albedo_texels[texel_index] = red | (green << 8) | (blue << 16) | (alpha << 24)
			finish_texels[texel_index] = 255 | (roundi(clampf(materials[base + VoxelFrame.MATERIAL_ROUGHNESS] * 255.0, 0.0, 255.0)) << 8) | (roundi(clampf(materials[base + VoxelFrame.MATERIAL_METALLIC] * 255.0, 0.0, 255.0)) << 16)
			var glow := (Color(materials[base + 4], materials[base + 5], materials[base + 6]) / emission_energy).linear_to_srgb()
			emission_texels[texel_index] = roundi(clampf(glow.r * 255.0, 0.0, 255.0)) | (roundi(clampf(glow.g * 255.0, 0.0, 255.0)) << 8) | (roundi(clampf(glow.b * 255.0, 0.0, 255.0)) << 16)
		var blit_started := Time.get_ticks_usec() if profile else 0
		if profile:
			convert_us += blit_started - convert_started
		for y in range(-padding, patch_size.y + padding):
			var py := y + padding
			var mask_row := py * padded_width
			var content_row := clampi(y, 0, patch_size.y - 1) * patch_size.x
			var row_start := (position.y + y) * size.x + position.x
			for x in range(-padding, patch_size.x + padding):
				var px := x + padding
				if not dilated.is_empty() and dilated[mask_row + px] == 0:
					continue
				var source := content_row + clampi(x, 0, patch_size.x - 1)
				var texel := row_start + x
				albedo.encode_u32(texel * 4, albedo_texels[source])
				var offset := texel * 3
				var finish_texel := finish_texels[source]
				var emission_texel := emission_texels[source]
				finish[offset] = finish_texel & 0xFF
				finish[offset + 1] = (finish_texel >> 8) & 0xFF
				finish[offset + 2] = (finish_texel >> 16) & 0xFF
				emission[offset] = emission_texel & 0xFF
				emission[offset + 1] = (emission_texel >> 8) & 0xFF
				emission[offset + 2] = (emission_texel >> 16) & 0xFF
		if profile:
			blit_us += Time.get_ticks_usec() - blit_started
	if profile:
		context["lock"].lock()
		context["convert_us"] = int(context["convert_us"]) + convert_us
		context["blit_us"] = int(context["blit_us"]) + blit_us
		context["lock"].unlock()


func _task_count(elements: int) -> int:
	if thread_budget <= 0:
		return -1
	return clampi(elements, 1, thread_budget)


func bake(checkpoint: Callable) -> Error:
	if patches.is_empty():
		return OK
	var order_started := Time.get_ticks_usec()
	var items: Array = []
	items.resize(patches.size())
	var pack_context := {
		"patches": patches,
		"items": items,
		"lock": Mutex.new(),
		"widest": 0,
		"padded_area": 0,
		"masked_patches": 0,
		"masked_area": 0,
		"mask_texels": 0,
		"masked_dilated": 0,
		"masked_profile": 0,
		"full_floor": 0,
	}
	var pack_step := maxi(1, ceili(float(patches.size()) / 8.0))
	var item_tasks := ceili(float(patches.size()) / float(pack_step))
	var item_group := WorkerThreadPool.add_group_task(_pack_items_task.bind(pack_step, pack_context), item_tasks, _task_count(item_tasks), true, "atlas pack items")
	WorkerThreadPool.wait_for_group_task_completion(item_group)
	var widest: int = pack_context["widest"]
	var padded_area: int = pack_context["padded_area"]
	var masked_patches: int = pack_context["masked_patches"]
	var masked_area: int = pack_context["masked_area"]
	var mask_texels: int = pack_context["mask_texels"]
	var masked_dilated: int = pack_context["masked_dilated"]
	var masked_profile: int = pack_context["masked_profile"]
	var full_floor: int = pack_context["full_floor"]
	var item_us := Time.get_ticks_usec() - order_started
	var search_started := Time.get_ticks_usec()
	var order := items.duplicate()
	var use_area := items.size() > 256
	order.sort_custom(func(a, b):
		if use_area and a.area != b.area:
			return a.area > b.area
		if a.height != b.height:
			return a.height > b.height
		return a.width > b.width
	)
	if widest > MAX_SIZE:
		return ERR_OUT_OF_MEMORY
	var floor := full_floor + masked_dilated
	var side := mini(maxi(widest, ceili(sqrt(float(floor)))), MAX_SIZE)
	var best_side := -1
	var best_used := Vector2i.ZERO
	var attempts := 0
	var sides: Array[int] = []
	var next_side := side
	while next_side <= MAX_SIZE:
		sides.append(next_side)
		next_side += maxi(4, ceili(float(next_side) * 0.0625))
	var window := 3
	var first := 0
	var best_positions: Array = []
	var speculative := {}
	var lower_bound := maxi(widest, ceili(sqrt(float(floor))))
	while first < sides.size() and best_side < 0:
		var count := mini(window, sides.size() - first)
		var batch: Array[int] = []
		var grow_positions: Array[int] = []
		for offset in count:
			var grow_side: int = sides[first + offset]
			grow_positions.append(batch.size())
			batch.append(grow_side)
			var shrink_side: int = grow_side - maxi(2, grow_side / 32)
			if shrink_side >= lower_bound and not batch.has(shrink_side):
				batch.append(shrink_side)
		var results := []
		results.resize(batch.size())
		var position_results := []
		position_results.resize(batch.size())
		var context := {
			"sides": batch,
			"order": order,
			"results": results,
			"position_results": position_results,
			"lock": Mutex.new(),
		}
		var group := WorkerThreadPool.add_group_task(_pack_side_task.bind(context), batch.size(), _task_count(batch.size()), true, "atlas pack")
		WorkerThreadPool.wait_for_group_task_completion(group)
		attempts += batch.size()
		for offset in count:
			var position: int = grow_positions[offset]
			var used: Vector2i = context["results"][position]
			if used.x > 0:
				best_side = sides[first + offset]
				best_used = used
				best_positions = context["position_results"][position]
				break
		for position in batch.size():
			if grow_positions.has(position):
				continue
			speculative[batch[position]] = [context["results"][position], context["position_results"][position]]
		first += count
	if best_side < 0:
		return ERR_OUT_OF_MEMORY
	var smaller := maxi(widest, maxi(best_used.x, best_used.y))
	if smaller < best_side:
		var smaller_positions := []
		smaller_positions.resize(order.size())
		var candidate := _bitmap_pack(smaller, order, smaller_positions)
		if candidate.x > 0:
			best_side = smaller
			best_used = candidate
			best_positions = smaller_positions
	var step := maxi(2, best_side / 32)
	var candidate_side := best_side - step
	while candidate_side >= lower_bound:
		var candidate_pack: Vector2i
		var shrink_positions: Array
		if speculative.has(candidate_side):
			var known: Array = speculative[candidate_side]
			candidate_pack = known[0]
			shrink_positions = known[1]
		else:
			shrink_positions = []
			shrink_positions.resize(order.size())
			candidate_pack = _bitmap_pack(candidate_side, order, shrink_positions)
		if candidate_pack.x <= 0:
			break
		best_side = candidate_side
		best_used = candidate_pack
		best_positions = shrink_positions
		candidate_side -= step
	var pack_started := Time.get_ticks_usec()
	for item_index in order.size():
		var item: Dictionary = order[item_index]
		item.patch.position = best_positions[item_index]
	size = Vector2i(best_side, best_side)
	var pack_us := Time.get_ticks_usec() - pack_started
	var search_us := pack_started - search_started
	if profile:
		print("MEASURE atlas_layout: side=%d used=%s attempts=%d item_ms=%d search_ms=%d apply_ms=%d packs=%d pack_sum_ms=%d pack_max_ms=%d" % [best_side, best_used, attempts, item_us / 1000, search_us / 1000, pack_us / 1000, attempts, pack_side_us / 1000, pack_side_max_us / 1000])
		print("MEASURE atlas_masks: masked=%d mask_fill=%.3f dilate_fill=%.3f profile_fill=%.3f floor_fill=%.3f floor=%d" % [masked_patches, float(mask_texels) / float(maxi(1, masked_area)), float(masked_dilated) / float(maxi(1, masked_area)), float(masked_profile) / float(maxi(1, masked_dilated)), float(floor) / float(maxi(1, padded_area)), floor])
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
	if not checkpoint.call(0):
		return ERR_UNAVAILABLE
	var fill_context := {
		"items": items,
		"albedo": albedo_bytes,
		"finish": finish_bytes,
		"emission": emission_bytes,
		"lock": Mutex.new(),
		"convert_us": 0,
		"blit_us": 0,
	}
	var fill_step := maxi(1, ceili(float(items.size()) / 8.0))
	var fill_tasks := ceili(float(items.size()) / float(fill_step))
	var fill_group := WorkerThreadPool.add_group_task(_fill_items_task.bind(fill_step, fill_context), fill_tasks, _task_count(fill_tasks), true, "atlas fill")
	WorkerThreadPool.wait_for_group_task_completion(fill_group)
	if not checkpoint.call(items.size()):
		return ERR_UNAVAILABLE
	var convert_us: int = fill_context["convert_us"]
	var blit_us: int = fill_context["blit_us"]
	albedo.set_data(size.x, size.y, false, Image.FORMAT_RGBA8, albedo_bytes)
	orm.set_data(size.x, size.y, false, Image.FORMAT_RGB8, finish_bytes)
	emission.set_data(size.x, size.y, false, Image.FORMAT_RGB8, emission_bytes)
	var fill_us := Time.get_ticks_usec() - fill_started
	albedo.flip_y()
	orm.flip_y()
	emission.flip_y()
	var flip_us := Time.get_ticks_usec() - fill_started - fill_us
	if profile:
		print("MEASURE atlas_bake: size=%s patches=%d item_ms=%d search_ms=%d alloc_ms=%d fill_ms=%d convert_ms=%d blit_ms=%d flip_ms=%d" % [size, patches.size(), item_us / 1000, search_us / 1000, alloc_us / 1000, fill_us / 1000, convert_us / 1000, blit_us / 1000, flip_us / 1000])
	patch_ids.clear()
	for patch in patches:
		patch.materials = PackedFloat32Array()
		patch.mask = PackedByteArray()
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

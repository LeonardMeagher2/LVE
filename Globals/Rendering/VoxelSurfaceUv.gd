extends RefCounted


static func finish_shared_uvs(target: Array, bake: RefCounted, checkpoint: Callable) -> bool:
	return _finish_uvs(target, bake, checkpoint)


static func _native_uvs(patch_ids: PackedInt32Array, bake: RefCounted) -> PackedVector2Array:
	if bake == null or not LVENativeKernels.available():
		return PackedVector2Array()
	var patches: Variant = bake.get(&"patches")
	var atlas_size: Variant = bake.get(&"size")
	if not (patches is Array) or not (atlas_size is Vector2i):
		return PackedVector2Array()
	var size_value: Vector2i = atlas_size
	if size_value.x <= 0 or size_value.y <= 0:
		return PackedVector2Array()
	var patch_list: Array = patches
	var patch_data := PackedInt32Array()
	patch_data.resize(patch_list.size() * 4)
	var cursor := 0
	for patch: Dictionary in patch_list:
		var position: Vector2i = patch.position
		var patch_size: Vector2i = patch.size
		patch_data[cursor] = position.x
		patch_data[cursor + 1] = position.y
		patch_data[cursor + 2] = patch_size.x
		patch_data[cursor + 3] = patch_size.y
		cursor += 4
	return LVENativeKernels.assign_uvs(patch_ids, patch_data, size_value.x, size_value.y)


static func _finish_uvs(target: Array, bake: RefCounted, checkpoint: Callable) -> bool:
	var patch_ids: PackedInt32Array = target[Mesh.ARRAY_TEX_UV]
	var local_uvs := PackedVector2Array()
	var candidate: Variant = target[Mesh.ARRAY_TEX_UV2]
	if candidate is PackedVector2Array and candidate.size() == patch_ids.size():
		local_uvs = candidate
	var uses_local := not local_uvs.is_empty()
	if not uses_local:
		var native: PackedVector2Array = _native_uvs(patch_ids, bake)
		if native.size() == patch_ids.size():
			target[Mesh.ARRAY_TEX_UV] = native
			target[Mesh.ARRAY_TEX_UV2] = null
			return true
	var uvs := PackedVector2Array()
	var samples := {}
	for index in patch_ids.size():
		if uvs.size() % 4096 == 0 and not checkpoint.call(uvs.size()):
			return false
		var patch: int = patch_ids[index]
		if not samples.has(patch):
			samples[patch] = bake.patch_uvs(patch)
		if uses_local:
			var corners: PackedVector2Array = samples[patch]
			var origin := corners[0]
			var extent := corners[2] - corners[0]
			var uv := origin + local_uvs[index] * extent
			uvs.append(Vector2(uv.x, 1.0 - uv.y))
		else:
			var centre: PackedVector2Array = samples[patch]
			var uv := (centre[0] + centre[2]) * 0.5
			uvs.append(Vector2(uv.x, 1.0 - uv.y))
	target[Mesh.ARRAY_TEX_UV] = uvs
	target[Mesh.ARRAY_TEX_UV2] = null
	return true

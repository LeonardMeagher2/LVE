extends RefCounted


const EXPORT_PALETTE := preload("./ExportPalette.gd")

const MATERIAL_STRIDE := 9
const MATERIAL_METALLIC := 7
const MATERIAL_ROUGHNESS := 8
const PIXEL_PADDING := 1

const AXIS_VIEWS := {
	"front": [Vector3(0.0, 0.0, -1.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0)],
	"back": [Vector3(0.0, 0.0, 1.0), Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0)],
	"left": [Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 1.0, 0.0)],
	"right": [Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0)],
	"top": [Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0)],
	"bottom": [Vector3(0.0, 1.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0)],
}


static func poses(view_key: String, views: int, camera: Dictionary, pivot: Vector3, bounds := AABB()) -> Array[Dictionary]:
	var count := maxi(1, views)
	var result: Array[Dictionary] = []
	var turn_axis := Vector3.UP
	for index in count:
		var angle := TAU * float(index) / float(count)
		var turn := Basis(turn_axis, angle)
		result.append(_pose(view_key, camera, pivot, turn, bounds))
	return result


static func _pose(view_key: String, camera: Dictionary, pivot: Vector3, turn: Basis, bounds := AABB()) -> Dictionary:
	if view_key == "isometric":
		var forward := Vector3(1.0, -1.0, -1.0).normalized()
		var right := Vector3(1.0, 0.0, 1.0).normalized()
		var up := (-forward).cross(right).normalized()
		return {
			"kind": "isometric",
			"forward": turn * forward,
			"right": turn * right,
			"up": turn * up,
			"origin": pivot,
			"pivot": pivot,
			"turn": turn,
		}
	if AXIS_VIEWS.has(view_key):
		var axes: Array = AXIS_VIEWS[view_key]
		return {
			"kind": "orthographic",
			"forward": turn * axes[0],
			"right": turn * axes[1],
			"up": turn * axes[2],
			"origin": pivot,
			"pivot": pivot,
			"turn": turn,
		}
	var transform: Transform3D = camera.get("transform", Transform3D.IDENTITY)
	var basis := transform.basis.orthonormalized()
	var rotated: Basis = turn * basis
	var forward := -rotated.z
	var kind := "orthographic" if bool(camera.get("orthographic", false)) else "perspective"
	var origin := pivot + turn * (transform.origin - pivot)
	if kind == "perspective":
		var fov := float(camera.get("fov", EditorCameraRig.DEFAULT_FOV))
		origin = pivot - forward * EditorCameraRig.fit_bounds(bounds, fov)
	return {
		"kind": kind,
		"forward": forward,
		"right": rotated.x,
		"up": rotated.y,
		"origin": origin,
		"pivot": pivot,
		"turn": turn,
	}


static func view_k(view_key: String, pixels_per_voxel: int) -> int:
	var k := clampi(pixels_per_voxel, 1, 16)
	if view_key == "isometric" and k % 2 != 0:
		k += 1
	return k


static func content_box(pose: Dictionary, bounds: AABB, k: int) -> Dictionary:
	if not bounds.has_volume():
		return {"anchor": Vector2i.ZERO, "size": Vector2i.ZERO, "minimum": Vector2.ZERO, "maximum": Vector2.ZERO}
	var minimum := Vector2(INF, INF)
	var maximum := Vector2(-INF, -INF)
	for index in 8:
		var point: Vector2 = _project(pose, bounds.get_endpoint(index), 1.0)
		minimum.x = minf(minimum.x, point.x)
		minimum.y = minf(minimum.y, point.y)
		maximum.x = maxf(maximum.x, point.x)
		maximum.y = maxf(maximum.y, point.y)
	if minimum.x == INF or maximum.x == -INF:
		return {"anchor": Vector2i.ZERO, "size": Vector2i.ZERO, "minimum": Vector2.ZERO, "maximum": Vector2.ZERO}
	var scaled_min := minimum * float(k)
	var scaled_max := maximum * float(k)
	var anchor := Vector2i(floori(scaled_min.x), floori(scaled_min.y))
	var end := Vector2i(ceili(scaled_max.x), ceili(scaled_max.y))
	var size := Vector2i(maxi(0, end.x - anchor.x), maxi(0, end.y - anchor.y))
	return {"anchor": anchor, "size": size, "minimum": minimum, "maximum": maximum}


static func content_boxes(poses: Array, bounds: AABB, k: int, centered := false) -> Array:
	var boxes: Array = []
	var merged := {}
	for pose in poses:
		var box: Dictionary = content_box(pose, bounds, k)
		boxes.append(box)
		if merged.is_empty():
			merged = box
			continue
		var anchor: Vector2i = merged.anchor
		var size: Vector2i = merged.size
		var start := Vector2i(mini(anchor.x, int(box.anchor.x)), mini(anchor.y, int(box.anchor.y)))
		var end := Vector2i(maxi(anchor.x + size.x, int(box.anchor.x) + int(box.size.x)), maxi(anchor.y + size.y, int(box.anchor.y) + int(box.size.y)))
		merged = {"anchor": start, "size": end - start, "minimum": Vector2(start) / float(k), "maximum": Vector2(end) / float(k)}
	if not centered or merged.is_empty():
		return boxes
	var shared: Array = []
	for index in boxes.size():
		shared.append(merged)
	return shared


static func _project(pose: Dictionary, point: Vector3, k: float) -> Vector2:
	var pivot: Vector3 = pose.pivot
	var delta := point - pivot
	match pose.kind:
		"isometric":
			return Vector2((delta.x + delta.z) * k, (delta.z - delta.x - 2.0 * delta.y) * 0.5 * k)
		"perspective":
			var origin: Vector3 = pose.origin
			var camera_delta := point - origin
			var forward: Vector3 = pose.forward
			var depth := (pivot - origin).dot(forward)
			var along := camera_delta.dot(forward)
			if along <= 0.0001:
				return Vector2.ZERO
			var scale := k * depth / along
			return Vector2(camera_delta.dot(pose.right) * scale, -camera_delta.dot(pose.up) * scale)
		_:
			return Vector2(delta.dot(pose.right) * k, -delta.dot(pose.up) * k)


static func content_tile(boxes: Array, fixed: int) -> Vector2i:
	var tile := Vector2i(fixed, fixed) if fixed > 0 else Vector2i.ZERO
	for value in boxes:
		var box: Dictionary = value
		if fixed <= 0:
			tile.x = maxi(tile.x, int(box.size.x) + PIXEL_PADDING * 2)
			tile.y = maxi(tile.y, int(box.size.y) + PIXEL_PADDING * 2)
	if tile.x <= 0 or tile.y <= 0:
		tile = Vector2i(PIXEL_PADDING * 2, PIXEL_PADDING * 2)
	return tile


static func legacy_k(tile_size: int, units: Vector2) -> int:
	if units.x <= 0.0 or units.y <= 0.0:
		return 1
	return maxi(1, floori(float(tile_size) / maxf(units.x, units.y)))


static func content_shift(content: Dictionary, tile: Vector2i) -> Vector2:
	var size: Vector2i = content.size
	var anchor: Vector2i = content.anchor
	var offset_pixels := Vector2i(maxi(0, (tile.x - size.x) >> 1), maxi(0, (tile.y - size.y) >> 1))
	return Vector2(anchor) - Vector2(offset_pixels)


static func _iso_offset(k: int, shift: Vector2) -> Vector3:
	return Vector3((shift.x * 0.5 - shift.y) / float(k), 0.0, (shift.x * 0.5 + shift.y) / float(k))


static func content_offset(pose: Dictionary, shift: Vector2, k: int) -> Vector3:
	if pose.kind == "isometric":
		var turn: Basis = pose.turn
		return turn * _iso_offset(k, shift)
	if pose.kind == "perspective":
		return Vector3.ZERO
	var step := 1.0 / float(k)
	return pose.right * (shift.x * step) + pose.up * (-shift.y * step)


static func build_rays(pose: Dictionary, tile: Vector2i, k: int, start_distance: float, shift := Vector2.ZERO) -> Dictionary:
	var rays := PackedFloat32Array()
	rays.resize(tile.x * tile.y * 6)
	var forward: Vector3 = pose.forward
	var right: Vector3 = pose.right
	var up: Vector3 = pose.up
	var pivot: Vector3 = pose.pivot
	var turn: Basis = pose.turn
	var origin_offset := Vector3.ZERO
	var cursor := 0
	if pose.kind == "isometric":
		var a := _iso_offset(k, Vector2.RIGHT)
		var b := _iso_offset(k, Vector2.DOWN)
		origin_offset = turn * _iso_offset(k, shift) + pivot - forward * start_distance
		for y in tile.y:
			var sy := float(y) + 0.5
			for x in tile.x:
				var sx := float(x) + 0.5
				var origin: Vector3 = turn * (a * sx + b * sy)
				rays[cursor] = origin.x
				rays[cursor + 1] = origin.y
				rays[cursor + 2] = origin.z
				rays[cursor + 3] = forward.x
				rays[cursor + 4] = forward.y
				rays[cursor + 5] = forward.z
				cursor += 6
	elif pose.kind == "perspective":
		var origin: Vector3 = pose.origin
		var depth := (pivot - origin).dot(forward)
		if depth <= 0.001:
			depth = 0.001
		var scale := 1.0 / (float(k) * depth)
		for y in tile.y:
			var sy := float(y) + 0.5 + shift.y
			for x in tile.x:
				var sx := float(x) + 0.5 + shift.x
				var direction: Vector3 = (forward + right * (sx * scale) + up * (-sy * scale)).normalized()
				rays[cursor] = origin.x
				rays[cursor + 1] = origin.y
				rays[cursor + 2] = origin.z
				rays[cursor + 3] = direction.x
				rays[cursor + 4] = direction.y
				rays[cursor + 5] = direction.z
				cursor += 6
	else:
		var step := 1.0 / float(k)
		origin_offset = right * (shift.x * step) + up * (-shift.y * step) + pivot - forward * start_distance
		for y in tile.y:
			var sy := (float(y) + 0.5) * step
			for x in tile.x:
				var sx := (float(x) + 0.5) * step
				var origin: Vector3 = right * sx + up * (-sy)
				rays[cursor] = origin.x
				rays[cursor + 1] = origin.y
				rays[cursor + 2] = origin.z
				rays[cursor + 3] = forward.x
				rays[cursor + 4] = forward.y
				rays[cursor + 5] = forward.z
				cursor += 6
	return {"rays": rays, "offset": origin_offset}


static func pack(frame: VoxelFrame) -> Dictionary:
	if frame == null:
		return {"locations": PackedInt32Array(), "grids": [], "slots": [], "values": [], "materials": [], "face_keys": [], "face_rows": [], "bounds": AABB()}
	var locations: Array = frame.chunks.keys()
	var chunks: Array = frame.chunks.values()
	var packed := VoxelFrame.pack_chunks(locations, chunks)
	var materials: Array = []
	var face_keys: Array = []
	var face_rows: Array = []
	for index in chunks.size():
		var chunk: VoxelFrame.Chunk = chunks[index]
		materials.append(chunk.materials)
		var keys := PackedInt32Array()
		var rows := PackedInt32Array()
		var overrides: Array = chunk.face_materials.keys()
		overrides.sort()
		for key: int in overrides:
			var row: int = chunk.face_materials[key]
			if row <= 0 or row * MATERIAL_STRIDE > chunk.materials.size():
				continue
			keys.append(key)
			rows.append(row)
		face_keys.append(keys)
		face_rows.append(rows)
	return {
		"locations": packed[0],
		"grids": packed[1],
		"slots": packed[2],
		"values": packed[3],
		"materials": materials,
		"face_keys": face_keys,
		"face_rows": face_rows,
		"bounds": frame.get_bounds(),
	}


static func sample(packed: Dictionary, pose: Dictionary, rays: PackedFloat32Array, origin_offset: Vector3, tile: Vector2i, settings: Dictionary, bounds_override := AABB()) -> Dictionary:
	var bounds: AABB = bounds_override if bounds_override.has_volume() else packed.get("bounds", AABB())
	if not LVENativeKernels.available():
		return {}
	var light_direction: Vector3 = settings.get("light_direction", Vector3(0.0, 1.0, 0.0))
	var light_color: Vector3 = settings.get("light_color", Vector3.ONE)
	var ambient_color: Vector3 = settings.get("ambient_color", Vector3.ZERO)
	var started := Time.get_ticks_usec()
	var result: Array = LVENativeKernels.sprite_sample(
		packed.locations, packed.grids, packed.slots, packed.values, packed.materials, packed.face_keys, packed.face_rows,
		bounds.position, bounds.size, rays, origin_offset, tile.x, tile.y,
		light_direction,
		light_color,
		ambient_color,
		int(settings.get("ramp_steps", 4)),
		float(settings.get("dither_strength", 0.0)),
		maxf(float(settings.get("pixels_per_voxel", 1)), 1.0),
		bool(settings.get("shade", true)),
		bool(settings.get("smooth_normals", false)),
		bool(settings.get("shadows", false))
	)
	var kernel_us := Time.get_ticks_usec() - started
	if result.size() != 6:
		push_error("The native sprite kernel returned no buffers")
		return {}
	return {
		"rgba": result[0],
		"faces": result[1],
		"depths": result[2],
		"materials": result[3],
		"table": result[4],
		"normals": result[5],
		"kernel_us": kernel_us,
	}


static func quantise(rgba: PackedByteArray, palette: RefCounted, width: int) -> Dictionary:
	if palette == null or palette.is_empty() or width <= 0:
		return {}
	var distances := PackedFloat32Array()
	var total := 0.0
	var over := 0
	var offset := 0
	while offset + 3 < rgba.size():
		if rgba[offset + 3] < 128:
			offset += 4
			continue
		var pixel := offset / 4
		var pair: Array = palette.nearest_pair(rgba[offset] | (rgba[offset + 1] << 8) | (rgba[offset + 2] << 16))
		var chosen := int(pair[0])
		if int(pair[1]) != chosen and EXPORT_PALETTE.bayer(pixel % width, pixel / width) < float(pair[2]):
			chosen = int(pair[1])
		var entry: int = palette.packed_at(chosen)
		var distance: float = EXPORT_PALETTE.oklab_distance(
			EXPORT_PALETTE.oklab_of_bytes(rgba[offset], rgba[offset + 1], rgba[offset + 2]),
			EXPORT_PALETTE.oklab_of_bytes(entry & 255, (entry >> 8) & 255, (entry >> 16) & 255)
		)
		rgba[offset] = entry & 255
		rgba[offset + 1] = (entry >> 8) & 255
		rgba[offset + 2] = (entry >> 16) & 255
		distances.append(distance)
		total += distance
		if distance > 0.05:
			over += 1
		offset += 4
	var count := distances.size()
	if count <= 0:
		return {}
	distances.sort()
	var rank := clampi(ceili(float(count) * 0.95) - 1, 0, count - 1)
	return {"mean": total / float(count), "p95": distances[rank], "over": float(over) / float(count)}


static func to_image(rgba: PackedByteArray, tile: Vector2i) -> Image:
	var image := Image.create(tile.x, tile.y, false, Image.FORMAT_RGBA8)
	if rgba.size() == tile.x * tile.y * 4:
		image.set_data(tile.x, tile.y, false, Image.FORMAT_RGBA8, rgba)
	return image


static func normal_image(normals: PackedFloat32Array, faces: PackedInt32Array, pose: Dictionary, tile: Vector2i) -> Image:
	var data := PackedByteArray()
	data.resize(tile.x * tile.y * 4)
	var right: Vector3 = pose.right
	var up: Vector3 = pose.up
	var forward: Vector3 = pose.forward
	for index in tile.x * tile.y:
		var face := faces[index] if index < faces.size() else -1
		if face < 0:
			continue
		var normal := Vector3.ZERO
		if (index + 1) * 3 <= normals.size():
			normal = Vector3(normals[index * 3], normals[index * 3 + 1], normals[index * 3 + 2])
		if normal == Vector3.ZERO:
			normal[face / 2] = -1.0 if face % 2 == 0 else 1.0
		var encoded := Vector3(
			clampf(normal.dot(right) * 0.5 + 0.5, 0.0, 1.0),
			clampf(normal.dot(up) * 0.5 + 0.5, 0.0, 1.0),
			clampf(normal.dot(-forward) * 0.5 + 0.5, 0.0, 1.0)
		)
		data[index * 4] = roundi(encoded.x * 255.0)
		data[index * 4 + 1] = roundi(encoded.y * 255.0)
		data[index * 4 + 2] = roundi(encoded.z * 255.0)
		data[index * 4 + 3] = 255
	return to_image(data, tile)


static func specular_image(materials: PackedInt32Array, table: PackedFloat32Array, tile: Vector2i) -> Image:
	var data := PackedByteArray()
	data.resize(tile.x * tile.y * 4)
	for index in tile.x * tile.y:
		var row := materials[index]
		if row < 0:
			continue
		var base := row * MATERIAL_STRIDE
		if base + MATERIAL_STRIDE > table.size():
			continue
		data[index * 4] = roundi(clampf(table[base + MATERIAL_METALLIC], 0.0, 1.0) * 255.0)
		data[index * 4 + 1] = roundi(clampf(1.0 - table[base + MATERIAL_ROUGHNESS], 0.0, 1.0) * 255.0)
		data[index * 4 + 3] = 255
	return to_image(data, tile)

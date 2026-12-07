extends RefCounted


const EXPORT_PALETTE := preload("./ExportPalette.gd")

const MATERIAL_STRIDE := 9
const MATERIAL_METALLIC := 7
const MATERIAL_ROUGHNESS := 8
const PIXEL_PADDING := 1
const SEAM_DEPTH_STEP := 0.5
const SEAM_DARKEN := 0.55

const AXIS_VIEWS := {
	"front": [Vector3(0.0, 0.0, -1.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0)],
	"back": [Vector3(0.0, 0.0, 1.0), Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0)],
	"left": [Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0), Vector3(0.0, 1.0, 0.0)],
	"right": [Vector3(-1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0), Vector3(0.0, 1.0, 0.0)],
	"top": [Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, -1.0)],
	"bottom": [Vector3(0.0, 1.0, 0.0), Vector3(1.0, 0.0, 0.0), Vector3(0.0, 0.0, 1.0)],
}


static func poses(view_key: String, views: int, camera: Dictionary, pivot: Vector3) -> Array[Dictionary]:
	var count := maxi(1, views)
	var result: Array[Dictionary] = []
	var turn_axis := Vector3.UP
	for index in count:
		var angle := TAU * float(index) / float(count)
		var turn := Basis(turn_axis, angle)
		result.append(_pose(view_key, camera, pivot, turn))
	return result


static func _pose(view_key: String, camera: Dictionary, pivot: Vector3, turn: Basis) -> Dictionary:
	if view_key == "isometric":
		var forward := -Vector3(1.0, 1.0, 1.0).normalized()
		var right := Vector3(1.0, 0.0, -1.0).normalized()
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
	var origin := pivot + turn * (transform.origin - pivot)
	var rotated: Basis = turn * basis
	var kind := "orthographic" if bool(camera.get("orthographic", false)) else "perspective"
	return {
		"kind": kind,
		"forward": -rotated.z,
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


static func _project(pose: Dictionary, point: Vector3, k: float) -> Vector2:
	var pivot: Vector3 = pose.pivot
	var delta := point - pivot
	match pose.kind:
		"isometric":
			return Vector2((delta.x - delta.z) * k, ((delta.x + delta.z) * 0.5 - delta.y) * k)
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


static func content_tile(poses: Array, bounds: AABB, k: int, fixed: int) -> Vector2i:
	var tile := Vector2i(fixed, fixed) if fixed > 0 else Vector2i.ZERO
	for pose in poses:
		var box: Dictionary = content_box(pose, bounds, k)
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


static func content_offset(pose: Dictionary, shift: Vector2, k: int) -> Vector3:
	if pose.kind == "isometric":
		var a := Vector3(1.0 / (2.0 * k), 0.0, -1.0 / (2.0 * k))
		var b := Vector3(1.0 / k, 0.0, 1.0 / k)
		var turn: Basis = pose.turn
		return turn * (a * shift.x + b * shift.y)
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
		var a := Vector3(1.0 / (2.0 * k), 0.0, -1.0 / (2.0 * k))
		var b := Vector3(1.0 / k, 0.0, 1.0 / k)
		origin_offset = turn * (a * shift.x + b * shift.y) + pivot - forward * start_distance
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
		bool(settings.get("dither", false)),
		bool(settings.get("shade", true)),
		bool(settings.get("smooth_normals", false))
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


static func outline(rgba: PackedByteArray, faces: PackedInt32Array, depths: PackedFloat32Array, tile: Vector2i, color: Color, seam: bool) -> void:
	if faces.size() != tile.x * tile.y:
		return
	var filled := PackedByteArray()
	filled.resize(faces.size())
	for index in faces.size():
		filled[index] = 1 if faces[index] >= 0 else 0
	var edges := PackedByteArray()
	edges.resize(faces.size())
	var outline := PackedByteArray([color.r8, color.g8, color.b8, 255])
	for y in tile.y:
		for x in tile.x:
			var index := y * tile.x + x
			if filled[index] == 1:
				if seam:
					_darken_seam(rgba, faces, depths, filled, tile, x, y, index)
				continue
			var touching := false
			if x > 0 and filled[index - 1] == 1:
				touching = true
			elif x + 1 < tile.x and filled[index + 1] == 1:
				touching = true
			elif y > 0 and filled[index - tile.x] == 1:
				touching = true
			elif y + 1 < tile.y and filled[index + tile.x] == 1:
				touching = true
			if touching:
				edges[index] = 1
	for index in tile.x * tile.y:
		if edges[index] != 1:
			continue
		rgba[index * 4] = outline[0]
		rgba[index * 4 + 1] = outline[1]
		rgba[index * 4 + 2] = outline[2]
		rgba[index * 4 + 3] = outline[3]


static func _darken_seam(rgba: PackedByteArray, faces: PackedInt32Array, depths: PackedFloat32Array, filled: PackedByteArray, tile: Vector2i, x: int, y: int, index: int) -> void:
	var face := faces[index]
	var depth := depths[index]
	var neighbours: Array[int] = []
	if x > 0:
		neighbours.append(index - 1)
	if x + 1 < tile.x:
		neighbours.append(index + 1)
	if y > 0:
		neighbours.append(index - tile.x)
	if y + 1 < tile.y:
		neighbours.append(index + tile.x)
	for neighbour in neighbours:
		if filled[neighbour] != 1 or faces[neighbour] == face:
			continue
		if absf(depths[neighbour] - depth) < SEAM_DEPTH_STEP:
			continue
		for channel in 3:
			rgba[index * 4 + channel] = int(roundf(float(rgba[index * 4 + channel]) * SEAM_DARKEN))
		return


static func quantise(rgba: PackedByteArray, palette: RefCounted) -> void:
	if palette == null or palette.is_empty():
		return
	var offset := 0
	while offset < rgba.size():
		if rgba[offset + 3] == 0:
			offset += 4
			continue
		var packed := rgba[offset] | (rgba[offset + 1] << 8) | (rgba[offset + 2] << 16)
		var entry: int = palette.packed_at(palette.nearest(packed))
		rgba[offset] = entry & 255
		rgba[offset + 1] = (entry >> 8) & 255
		rgba[offset + 2] = (entry >> 16) & 255
		offset += 4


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

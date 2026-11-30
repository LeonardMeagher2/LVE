extends RefCounted


static func uv_at(arrays: Array, point: Vector3, face_normal: Vector3) -> Variant:
	var sample: Variant = sample_at(arrays, point, face_normal)
	return sample.uv if sample != null else null


static func sample_at(arrays: Array, point: Vector3, face_normal: Vector3) -> Variant:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var tangents := PackedFloat32Array()
	var tangent_data: Variant = arrays[Mesh.ARRAY_TANGENT]
	if tangent_data is PackedFloat32Array:
		tangents = tangent_data
	for offset in range(0, indices.size(), 3):
		var a := positions[indices[offset]]
		var ab := positions[indices[offset + 1]] - a
		var ac := positions[indices[offset + 2]] - a
		var normal := -ab.cross(ac).normalized()
		if normal.dot(face_normal) < 0.99 or absf(normal.dot(point - a)) > 0.001:
			continue
		var denominator := ab.dot(ab) * ac.dot(ac) - ab.dot(ac) * ab.dot(ac)
		if denominator <= 0.000001:
			continue
		var v := (ac.dot(ac) * (point - a).dot(ab) - ab.dot(ac) * (point - a).dot(ac)) / denominator
		var w := (ab.dot(ab) * (point - a).dot(ac) - ab.dot(ac) * (point - a).dot(ab)) / denominator
		if v < -0.00001 or w < -0.00001 or v + w > 1.00001:
			continue
		var weights := Vector3(1.0 - v - w, v, w)
		var result := {"uv": _mix_vector2(uvs, indices, offset, weights), "normal": _mix_vector3(normals, indices, offset, weights)}
		if not tangents.is_empty():
			result.tangent = _mix_tangents(tangents, indices, offset, weights)
		return result
	return null


static func normal_at(arrays: Array, normal_image: Image, point: Vector3, face_normal: Vector3) -> Variant:
	var sample: Variant = sample_at(arrays, point, face_normal)
	if sample == null or normal_image == null or not sample.has("tangent"):
		return null
	var normal: Vector3 = sample.normal
	normal = normal.normalized()
	var tangent_data: Vector4 = sample.tangent
	var tangent := Vector3(tangent_data.x, tangent_data.y, tangent_data.z)
	tangent -= normal * normal.dot(tangent)
	if tangent.length_squared() <= 0.000000000001:
		return null
	tangent = tangent.normalized()
	var bitangent := normal.cross(tangent) * tangent_data.w
	var size := Vector2(normal_image.get_size())
	var uv: Vector2 = sample.uv
	var texel := Vector2i(clampi(floori(uv.x * size.x), 0, int(size.x) - 1), clampi(floori(uv.y * size.y), 0, int(size.y) - 1))
	var encoded: Color = normal_image.get_pixelv(texel) * 2.0 - Color(1, 1, 1, 1)
	var unit := Vector3(encoded.r, encoded.g, encoded.b).normalized()
	return (tangent * unit.x + bitangent * unit.y + normal * unit.z).normalized()


static func uv_vertex_count(arrays: Array) -> int:
	return arrays[Mesh.ARRAY_VERTEX].size()


static func geometry_vertex_count(arrays: Array) -> int:
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var unique := {}
	for position: Vector3 in positions:
		unique[Vector3i(roundi(position.x * 1024.0), roundi(position.y * 1024.0), roundi(position.z * 1024.0))] = true
	return unique.size()


static func facet_mismatches(arrays: Array, normal_image: Image, area_size := Vector2i.ZERO, minimum_texels := 1.0) -> Array:
	var mismatches := 0
	var samples := 0
	var positions: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var texture_size := Vector2(normal_image.get_size())
	if area_size.x <= 0:
		area_size = normal_image.get_size()
	var area_extent := Vector2(area_size)
	for offset in range(0, indices.size(), 3):
		var first := positions[indices[offset]]
		var second := positions[indices[offset + 1]]
		var third := positions[indices[offset + 2]]
		var winding := (second - first).cross(third - first)
		if winding.length_squared() <= 0.000000000001:
			continue
		var uv_first := uvs[indices[offset]] * area_extent
		var uv_second := uvs[indices[offset + 1]] * area_extent
		var uv_third := uvs[indices[offset + 2]] * area_extent
		var uv_area := absf((uv_second - uv_first).cross(uv_third - uv_first)) * 0.5
		if uv_area < minimum_texels:
			continue
		samples += 1
		var face_normal := -winding.normalized()
		var centroid := (first + second + third) / 3.0
		var decoded: Variant = normal_at(arrays, normal_image, centroid, face_normal)
		if decoded == null or decoded.dot(face_normal) < 0.98:
			mismatches += 1
	return [mismatches, samples]


static func _mix_vector2(values: PackedVector2Array, indices: PackedInt32Array, offset: int, weights: Vector3) -> Vector2:
	return values[indices[offset]] * weights.x + values[indices[offset + 1]] * weights.y + values[indices[offset + 2]] * weights.z


static func _mix_vector3(values: PackedVector3Array, indices: PackedInt32Array, offset: int, weights: Vector3) -> Vector3:
	return values[indices[offset]] * weights.x + values[indices[offset + 1]] * weights.y + values[indices[offset + 2]] * weights.z


static func _mix_tangents(values: PackedFloat32Array, indices: PackedInt32Array, offset: int, weights: Vector3) -> Vector4:
	var result := Vector4.ZERO
	for corner in 3:
		var base := indices[offset + corner] * 4
		var weight: float = weights[corner]
		result += Vector4(values[base], values[base + 1], values[base + 2], values[base + 3]) * weight
	return result

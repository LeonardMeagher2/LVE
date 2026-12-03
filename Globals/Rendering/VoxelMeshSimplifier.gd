extends RefCounted


const DISSOLVE_LINK_LIMIT := 9
const DISSOLVE_CREASE_COSINE := 0.9063077870366499
const DISSOLVE_NORMAL_COSINE := 0.9902680687415704

var dissolve_link_limit := DISSOLVE_LINK_LIMIT
var dissolve_crease_degrees := 25.0
var dissolve_normal_degrees := 8.0
var _dissolve_crease_cosine := DISSOLVE_CREASE_COSINE
var _dissolve_normal_cosine := DISSOLVE_NORMAL_COSINE


func dissolve_surface(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array) -> Array:
	_dissolve_crease_cosine = cos(deg_to_rad(clampf(dissolve_crease_degrees, 0.0, 89.0)))
	_dissolve_normal_cosine = cos(deg_to_rad(clampf(dissolve_normal_degrees, 0.0, 89.0)))
	var native := LVENativeKernels.dissolve_surface(positions, normals, colors, materials, indices, dissolve_link_limit, _dissolve_crease_cosine, _dissolve_normal_cosine)
	if native.size() != 5:
		push_error("The native dissolve kernel returned no arrays")
	return native


func merge_planar_regions(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, angle_degrees := 5.0, plane_limit := 0.2) -> Array:
	var cosine := cos(deg_to_rad(clampf(angle_degrees, 0.0, 89.0)))
	var native := LVENativeKernels.merge_planar_regions(positions, normals, colors, materials, indices, cosine, plane_limit)
	if native.size() != 5:
		push_error("The native planar merge kernel returned no arrays")
	return native


func dissolve_collinear(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, iterations := 4) -> Array:
	var native := LVENativeKernels.dissolve_collinear(positions, normals, colors, materials, indices, iterations, _dissolve_crease_cosine)
	if native.size() != 5:
		push_error("The native collinear kernel returned no arrays")
	return native


func dissolve_coplanar(positions: PackedVector3Array, normals: PackedVector3Array, colors: PackedColorArray, materials: PackedInt32Array, indices: PackedInt32Array, angle_degrees := 1.0, iterations := 4) -> Array:
	var cosine := cos(deg_to_rad(clampf(angle_degrees, 0.0, 89.0)))
	var native := LVENativeKernels.dissolve_coplanar(positions, normals, colors, materials, indices, cosine, iterations)
	if native.size() != 5:
		push_error("The native coplanar kernel returned no arrays")
	return native

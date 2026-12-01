extends RefCounted


const MATERIAL := Color.WHITE
const MARCHING := preload("res://tests/helpers/marching_fixture.gd")
const SIMPLIFIER := preload("res://Globals/Rendering/VoxelMeshSimplifier.gd")
const GIF_ENCODER := preload("res://plugins/Export/GifEncoder.gd")


static func hash_bytes(values: PackedByteArray) -> int:
	var hash := 1469598103934665603
	for byte: int in values:
		hash = (hash ^ byte) * 1099511628211
		hash = hash & 0x7fffffffffffffff
	return hash


static func marching_flags() -> Array:
	return [
		{},
		{"smooth_normals": true},
		{"smooth_normals": true, "skip_atlas": true},
		{"smooth_normals": true, "dissolve_limited": false, "skip_atlas": true},
		{"merge_coplanar": false, "skip_atlas": true},
		{"ignore_materials": true, "skip_atlas": true},
		{"skip_normals": true, "smooth_normals": true, "dissolve_limited": false, "skip_atlas": true},
	]


static func marching_frames() -> Array:
	var adjacent := {
		Vector3i.ZERO: VoxelFrame.material(Color.RED),
		Vector3i(1, 0, 0): VoxelFrame.material(Color.BLUE),
	}
	var face := {
		Vector3i(-3, 0, 0): VoxelFrame.material(Color(1.0, 1.0, 0.0)),
		Vector3i(-3, 0, 1): VoxelFrame.material(Color(1.0, 0.0, 0.0)),
		Vector3i(-3, 1, 0): VoxelFrame.material(Color(1.0, 0.0, 1.0)),
		Vector3i(-3, 1, 1): VoxelFrame.material(Color(0.0, 0.0, 1.0)),
	}
	var shell := {}
	for z in range(-1, 2):
		for y in range(-1, 2):
			for x in range(-1, 2):
				if x != 0 or y != 0 or z != 0:
					shell[Vector3i(x, y, z)] = VoxelFrame.material(Color.WHITE)
	var cases: Array = [
		{"name": "single", "cells": {Vector3i.ZERO: VoxelFrame.material(Color(0.8, 0.2, 0.1))}},
		{"name": "adjacent", "cells": adjacent},
		{"name": "four_material_face", "cells": face},
		{"name": "random", "cells": _random_marching_cells()},
		{"name": "shell", "cells": shell},
		{"name": "sphere", "frame": MARCHING.sphere_frame(5, 4)},
	]
	var frames: Array = []
	for entry: Dictionary in cases:
		var frame: VoxelFrame = entry.get("frame")
		if frame == null:
			frame = VoxelFrame.new()
			frame.set_cells(entry["cells"])
		frames.append({"name": entry["name"], "frame": frame})
	return frames


static func marching_entry(frame: VoxelFrame, name: String, location: Vector3i, flag_index: int, options: Dictionary) -> Dictionary:
	var builder := VoxelMarchingMeshBuilder.new()
	builder.source_frame = frame
	builder.chunk_location = location
	for key: String in options:
		builder.set(key, options[key])
	builder.run()
	var arrays: Array = builder.surface_arrays
	return {
		"name": name,
		"location": [str(location.x), str(location.y), str(location.z)],
		"flags": str(flag_index),
		"vertices": str(arrays[Mesh.ARRAY_VERTEX].size()),
		"triangles": str(arrays[Mesh.ARRAY_INDEX].size() / 3),
		"vertex_hash": str(hash_bytes(arrays[Mesh.ARRAY_VERTEX].to_byte_array())),
		"normal_hash": str(hash_bytes(arrays[Mesh.ARRAY_NORMAL].to_byte_array())),
		"color_hash": str(hash_bytes(arrays[Mesh.ARRAY_COLOR].to_byte_array())),
		"index_hash": str(hash_bytes(arrays[Mesh.ARRAY_INDEX].to_byte_array())),
		"uv_hash": str(hash_bytes(arrays[Mesh.ARRAY_TEX_UV].to_byte_array())),
		"materials_hash": str(hash_bytes(builder.vertex_materials.to_byte_array())),
		"table_hash": str(hash_bytes(builder.material_table.to_byte_array())),
		"atlas_size": [str(builder.atlas_size.x), str(builder.atlas_size.y)],
		"atlas_hash": str(hash_bytes(builder.atlas_albedo)),
		"atlas_orm_hash": str(hash_bytes(builder.atlas_orm)),
		"atlas_emission_hash": str(hash_bytes(builder.atlas_emission)),
	}


static func simplify_fixtures() -> Array:
	return [
		_simplify_grid(5, false, false, false),
		_simplify_grid(5, false, false, true),
		_simplify_grid(5, true, false, false),
		_simplify_grid(4, true, true, false),
	]


static func simplify_operations() -> Array:
	return [
		["dissolve", [64, 5.0]],
		["dissolve", [9, 25.0]],
		["merge", []],
		["straight", []],
		["coplanar", []],
	]


static func simplify_entry(fixture_index: int, operation: String, setup: Array) -> Dictionary:
	var fixture: Array = simplify_fixtures()[fixture_index]
	var positions: PackedVector3Array = fixture[0]
	var normals: PackedVector3Array = fixture[1]
	var colors: PackedColorArray = fixture[2]
	var materials: PackedInt32Array = fixture[3]
	var indices: PackedInt32Array = fixture[4]
	var simplifier := SIMPLIFIER.new()
	var result: Array
	match operation:
		"dissolve":
			simplifier.dissolve_link_limit = setup[0]
			simplifier.dissolve_crease_degrees = setup[1]
			simplifier.dissolve_normal_degrees = setup[1]
			result = simplifier.dissolve_surface(positions, normals, colors, materials, indices)
		"merge":
			result = simplifier.merge_planar_regions(positions, normals, colors, materials, indices, 5.0, 0.2)
		"straight":
			result = simplifier.dissolve_collinear(positions, normals, colors, materials, indices, 12)
		_:
			result = simplifier.dissolve_coplanar(positions, normals, colors, materials, indices, 1.0, 8)
	var setup_text: Array = []
	for value in setup:
		setup_text.append(str(value))
	return {
		"fixture": str(fixture_index),
		"operation": operation,
		"setup": setup_text,
		"positions": str(result[0].size()),
		"normals": str(result[1].size()),
		"colors": str(result[2].size()),
		"materials": str(result[3].size()),
		"indices": str(result[4].size()),
		"position_hash": str(hash_bytes(result[0].to_byte_array())),
		"normal_hash": str(hash_bytes(result[1].to_byte_array())),
		"color_hash": str(hash_bytes(result[2].to_byte_array())),
		"material_hash": str(hash_bytes(result[3].to_byte_array())),
		"index_hash": str(hash_bytes(result[4].to_byte_array())),
	}


static func _simplify_grid(size: int, bumpy: bool, split_seams: bool, gradient: bool) -> Array:
	var positions := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var materials := PackedInt32Array()
	for y in size:
		for x in size:
			var height := 0.0
			if bumpy:
				height = float((x * 7 + y * 13) % 3) * 0.08
			positions.append(Vector3(x * 0.5, y * 0.5, height))
			normals.append(Vector3(0.0, 0.0, -1.0))
			if gradient:
				colors.append(Color(float(x) / size, float(y) / size, 0.25, 1.0))
			else:
				colors.append(Color(0.5, 0.5, 0.5, 1.0))
			materials.append(0)
	var indices := PackedInt32Array()
	for y in size - 1:
		for x in size - 1:
			var first := y * size + x
			var second := first + 1
			var third := first + size
			var fourth := third + 1
			indices.append_array([first, second, fourth, first, fourth, third])
	if split_seams:
		positions.append_array(positions.duplicate())
		normals.append_array(normals.duplicate())
		colors.append_array(colors.duplicate())
		materials.append_array(materials.duplicate())
	return [positions, normals, colors, materials, indices]


static func gif_entry() -> Dictionary:
	var base_colors := PackedColorArray([Color.RED, Color.GREEN, Color.BLUE, Color.YELLOW, Color.MAGENTA, Color.CYAN])
	var image := Image.create(9, 7, false, Image.FORMAT_RGBA8)
	for x in 9:
		for y in 7:
			if (x * 3 + y) % 4 == 0:
				image.set_pixel(x, y, base_colors[1 + (x + y) % (base_colors.size() - 1)])
			else:
				var value := (x * 37 + y * 53 + x * y * 11) % 256
				image.set_pixel(x, y, Color8(value, 255 - value, (value * 3) % 256))
	var indices := PackedByteArray()
	for index in 5000:
		indices.append((index * 17 + index / 7) % 256)
	var encoder := GIF_ENCODER.new(9, 7, 0, base_colors)
	var indexed: PackedByteArray = encoder._index_image(image)
	var stream: PackedByteArray = GIF_ENCODER.lzw_encode(indices, 8)
	var gif_encoder := GIF_ENCODER.new(9, 7, 3, base_colors)
	gif_encoder.add_frame(image, 120)
	var gif: PackedByteArray = gif_encoder.finish()
	return {
		"indexed": str(indexed.size()),
		"indexed_hash": str(hash_bytes(indexed)),
		"lzw": str(stream.size()),
		"lzw_hash": str(hash_bytes(stream)),
		"gif": str(gif.size()),
		"gif_hash": str(hash_bytes(gif)),
	}


static func _random_marching_cells() -> Dictionary:
	var seed := 104729
	var cells := {}
	for z in range(-2, 3):
		for y in range(-2, 3):
			for x in range(-2, 3):
				seed = (seed * 1103515245 + 12345) & 0x7fffffff
				if seed % 100 < 45:
					cells[Vector3i(x, y, z)] = VoxelFrame.material(Color.WHITE)
	return cells


static func outline_names() -> Array[String]:
	return ["single", "unit", "chunk", "two_chunks", "negative", "shell", "scattered", "random", "wide"]


static func outline_shapes() -> Array:
	var shapes: Array = []
	shapes.append(_box(Vector3i(2, 3, 4), Vector3i(2, 3, 4)))
	shapes.append(_box(Vector3i.ZERO, Vector3i.ONE))
	shapes.append(_box(Vector3i.ZERO, Vector3i(15, 15, 15)))
	shapes.append(_box(Vector3i.ZERO, Vector3i(31, 15, 15)))
	shapes.append(_box(Vector3i(-14, -7, -5), Vector3i(3, 4, 6)))
	shapes.append(_shell(Vector3i(0, 0, 0), Vector3i(19, 19, 19)))
	shapes.append(_scattered(20, 2))
	shapes.append(_random(8, 71))
	shapes.append(_box(Vector3i.ZERO, Vector3i(63, 31, 31)))
	return shapes


static func picking_names() -> Array[String]:
	return ["box", "single", "sparse", "negative"]


static func picking_frames() -> Array[VoxelFrame]:
	var frames: Array[VoxelFrame] = []
	var box := VoxelFrame.new()
	_fill_box(box, Vector3i(-2, -2, -2), Vector3i(6, 5, 4))
	frames.append(box)
	var single := VoxelFrame.new()
	single.set_cell(Vector3i(3, 1, 4), VoxelFrame.material(MATERIAL))
	frames.append(single)
	var sparse := VoxelFrame.new()
	for index in 40:
		sparse.set_cell(Vector3i((index * 3) % 20, (index * 7) % 12, (index * 11) % 20), VoxelFrame.material(MATERIAL))
	for location: Vector3i in sparse.chunks:
		var chunk: VoxelFrame.Chunk = sparse.chunks[location]
		chunk.compress_if_sparse()
	frames.append(sparse)
	var negative := VoxelFrame.new()
	_fill_box(negative, Vector3i(-20, -6, -18), Vector3i(-9, -2, -8))
	frames.append(negative)
	return frames


static func hash_floats(values: PackedFloat32Array) -> int:
	var hash := 1469598103934665603
	for byte: int in values.to_byte_array():
		hash = (hash ^ byte) * 1099511628211
		hash = hash & 0x7fffffffffffffff
	return hash


static func picking_rays(bounds: AABB) -> Array:
	var rays: Array = []
	var center := bounds.get_center()
	for index in 28:
		var angle := index * 0.7337 + 0.17
		var lift := 0.3 + (index % 6) * 0.19
		var target := center + Vector3(
			((index * 5) % 7) * 0.37 - 1.1,
			((index * 3) % 5) * 0.41 - 0.8,
			((index * 2) % 6) * 0.43 - 1.2
		)
		var origin := target + Vector3(cos(angle) * 43.25, lift * 37.5, sin(angle) * 39.75)
		rays.append([origin, (target - origin).normalized(), -1, 0, 0])
	for axis in 3:
		rays.append([Vector3(40.25, 22.75, 30.25), Vector3(-1.0, -0.6, -0.8).normalized(), axis, -4, 3])
	return rays


static func _box(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	selection.from_box(min_corner, max_corner)
	return selection


static func _shell(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				var inside := x > min_corner.x and x < max_corner.x and y > min_corner.y and y < max_corner.y and z > min_corner.z and z < max_corner.z
				if not inside:
					selection.add(Vector3i(x, y, z))
	return selection


static func _scattered(side: int, step: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(0, side, step):
		for y in range(0, side, step):
			for x in range(0, side, step):
				selection.add(Vector3i(x, y, z))
	return selection


static func _random(side: int, seed: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in side:
		for y in side:
			for x in side:
				seed = (seed * 1103515245 + 12345) & 0x7fffffff
				if seed % 100 < 40:
					selection.add(Vector3i(x, y, z))
	return selection


static func _fill_box(frame: VoxelFrame, min_cell: Vector3i, max_cell: Vector3i) -> void:
	var material := VoxelFrame.material(MATERIAL)
	var cells := {}
	for z in range(min_cell.z, max_cell.z + 1):
		for y in range(min_cell.y, max_cell.y + 1):
			for x in range(min_cell.x, max_cell.x + 1):
				cells[Vector3i(x, y, z)] = material
	frame.set_cells(cells)

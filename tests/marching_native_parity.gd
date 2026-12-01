extends "res://tests/test.gd"


const FIXTURE := preload("res://tests/helpers/marching_fixture.gd")

var _cases: Array = []
var _flags: Array = []
var _comparisons := 0


func _ready() -> void:
	timeout = 180.0
	test("the native marching surface matches the GDScript reference", _parity, "march_native_parity")


func _parity() -> void:
	step("Given the marching fixtures and option sets", func():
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
		_cases = [
			{"name": "single", "cells": {Vector3i.ZERO: VoxelFrame.material(Color(0.8, 0.2, 0.1))}},
			{"name": "adjacent", "cells": adjacent},
			{"name": "four_material_face", "cells": face},
			{"name": "random", "cells": _random_cells()},
			{"name": "shell", "cells": shell},
			{"name": "sphere", "frame": FIXTURE.sphere_frame(5, 4)},
		]
		_flags = [
			{},
			{"smooth_normals": true},
			{"smooth_normals": true, "skip_atlas": true},
			{"smooth_normals": true, "dissolve_limited": false, "skip_atlas": true},
			{"merge_coplanar": false, "skip_atlas": true},
			{"ignore_materials": true, "skip_atlas": true},
			{"skip_normals": true, "smooth_normals": true, "dissolve_limited": false, "skip_atlas": true},
		]
		expect(not _cases.is_empty(), "the parity fixtures exist")
		expect(LVENativeKernels.available(), "the native library is loaded")
		expect(LVENativeKernels.probe() >= LVENativeKernels.REQUIRED_VERSION, "the native library includes the marching kernel")
	)
	var mismatches: Array[String] = []
	_comparisons = 0
	step("When each fixture builds through both paths", func():
		for entry: Dictionary in _cases:
			var frame: VoxelFrame = entry.get("frame")
			if frame == null:
				frame = VoxelFrame.new()
				frame.set_cells(entry["cells"])
			var locations: Array[Vector3i] = FIXTURE.requested_locations(frame)
			for location: Vector3i in locations:
				for options: Dictionary in _flags:
					_comparisons += 1
					var use_kernel := _make_builder(frame, location, options, true)
					var reference := _make_builder(frame, location, options, false)
					for message: String in _compare(use_kernel, reference):
						mismatches.append("%s %s %s %s" % [entry["name"], location, options, message])
			if mismatches.size() > 8:
				break
	)
	step("Then the native arrays match the reference arrays", func():
		expect(_comparisons > 0, "the parity run compares surfaces")
		if not mismatches.is_empty():
			print("MARCHING PARITY MISMATCH: %s" % mismatches.slice(0, 8))
		expect(mismatches.is_empty(), "the native marching surface is identical to the GDScript reference")
	)


func _make_builder(frame: VoxelFrame, location: Vector3i, options: Dictionary, use_kernel: bool) -> VoxelMarchingMeshBuilder:
	var builder := VoxelMarchingMeshBuilder.new()
	builder.use_native = use_kernel
	builder.source_frame = frame
	builder.chunk_location = location
	for key: String in options:
		builder.set(key, options[key])
	builder.run()
	return builder


func _compare(use_kernel: VoxelMarchingMeshBuilder, reference: VoxelMarchingMeshBuilder) -> Array[String]:
	var messages: Array[String] = []
	var names: Array[String] = ["vertex", "normal", "color", "index", "uv"]
	var slots: Array[int] = [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_INDEX, Mesh.ARRAY_TEX_UV]
	for index in slots.size():
		var first: Variant = use_kernel.surface_arrays[slots[index]]
		var second: Variant = reference.surface_arrays[slots[index]]
		if first != second:
			messages.append("%s arrays differ (%d vs %d)" % [names[index], first.size(), second.size()])
	if use_kernel.vertex_materials != reference.vertex_materials:
		messages.append("vertex materials differ (%d vs %d)" % [use_kernel.vertex_materials.size(), reference.vertex_materials.size()])
	if use_kernel.material_table != reference.material_table:
		messages.append("material tables differ")
	if use_kernel.atlas_size != reference.atlas_size:
		messages.append("atlas sizes differ")
	if use_kernel.atlas_albedo != reference.atlas_albedo:
		messages.append("atlas albedo differs")
	if use_kernel.atlas_orm != reference.atlas_orm:
		messages.append("atlas orm differs")
	if use_kernel.atlas_emission != reference.atlas_emission:
		messages.append("atlas emission differs")
	return messages


func _random_cells() -> Dictionary:
	var seed := 104729
	var cells := {}
	for z in range(-2, 3):
		for y in range(-2, 3):
			for x in range(-2, 3):
				seed = (seed * 1103515245 + 12345) & 0x7fffffff
				if seed % 100 < 45:
					cells[Vector3i(x, y, z)] = VoxelFrame.material(Color.WHITE)
	return cells

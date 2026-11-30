extends "res://tests/test.gd"

const DIFF := preload("res://Globals/State/Document/VoxelFrameDiff.gd")

var first: VoxelFrame
var second: VoxelFrame
var diff: VoxelFrameDiff


func _ready() -> void:
	test("the diff reports only cells that change", _changed_cells, "frame_diff_changed")
	test("the diff skips equal chunks", _equal_chunks, "frame_diff_equal_chunks")
	test("the diff handles a chunk missing from one frame", _missing_chunk, "frame_diff_missing_chunk")
	test("the diff respects the stability margin", _stability_margin, "frame_diff_margin")
	test("the diff marks only chunks inside the surface reach", _chunk_reach, "frame_diff_chunk_reach")
	test("the diff stops on cancellation", _cancellation, "frame_diff_cancel")


func _changed_cells() -> void:
	step("Given two frames with added, removed, and repainted cells", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		second.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		first.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.RED))
		second.set_cell(Vector3i(2, 0, 0), VoxelFrame.material(Color.RED))
		first.set_cell(Vector3i(3, 0, 0), VoxelFrame.material(Color.RED))
		second.set_cell(Vector3i(3, 0, 0), VoxelFrame.material(Color.BLUE))
		first.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.GREEN))
		second.set_cell(Vector3i(4, 0, 0), VoxelFrame.material(Color.GREEN))
		diff = DIFF.new()
	)
	step("When the frames are compared", func():
		expect(diff.compare([first, second]), "the comparison completes")
	)
	step("Then only the added, removed, and repainted cells change", func():
		expect(diff.changed_count() == 3, "three cells change")
		expect(diff.is_cell_stable(Vector3i(0, 0, 0)), "an unchanged cell stays stable")
		expect(diff.is_cell_stable(Vector3i(4, 0, 0)), "another unchanged cell stays stable")
		expect(not diff.is_cell_stable(Vector3i(1, 0, 0)), "the removed cell changes")
		expect(not diff.is_cell_stable(Vector3i(2, 0, 0)), "the added cell changes")
		expect(not diff.is_cell_stable(Vector3i(3, 0, 0)), "the repainted cell changes")
		expect(diff.changed_minimum == Vector3i(1, 0, 0), "the bounds start at the first change")
		expect(diff.changed_maximum == Vector3i(3, 0, 0), "the bounds end at the last change")
		expect(not diff.is_chunk_stable(Vector3i(0, 0, 0)), "the changed chunk is unstable")
		expect(not diff.is_chunk_stable(Vector3i(-1, 0, 0)), "the previous chunk stays inside the sample reach")
		expect(diff.is_chunk_stable(Vector3i(1, 0, 0)), "the next chunk stays stable")
		expect(diff.is_chunk_stable(Vector3i(3, 0, 0)), "a distant chunk stays stable")
	)


func _equal_chunks() -> void:
	step("Given two frames with one identical chunk", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		for z in 4:
			for y in 4:
				for x in 4:
					first.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
					second.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
	)
	step("When the frames are compared", func():
		expect(diff.compare([first, second]), "the comparison completes")
	)
	step("Then the equal chunk skips the cell comparison", func():
		expect(not diff.has_changes(), "the frames have no changed cells")
		expect(diff.skipped_chunks == 1, "the equal chunk takes the fast path")
		expect(diff.compared_chunks == 0, "no chunk needs a cell comparison")
		expect(diff.compared_cells == 0, "no cell needs a material comparison")
	)


func _missing_chunk() -> void:
	step("Given one frame with a chunk that the other frame lacks", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		second.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		first.set_cell(Vector3i(20, 0, 0), VoxelFrame.material(Color.RED))
		first.set_cell(Vector3i(21, 0, 0), VoxelFrame.material(Color.BLUE))
		diff = DIFF.new()
	)
	step("When the frames are compared", func():
		expect(diff.compare([first, second]), "the comparison completes")
	)
	step("Then every cell in the present chunk changes", func():
		expect(diff.changed_count() == 2, "both cells in the missing chunk change")
		expect(not diff.is_cell_stable(Vector3i(20, 0, 0)), "the first chunk cell changes")
		expect(not diff.is_cell_stable(Vector3i(21, 0, 0)), "the second chunk cell changes")
		expect(diff.is_cell_stable(Vector3i(0, 0, 0)), "the shared cell stays stable")
	)


func _stability_margin() -> void:
	step("Given a cell that changes next to another cell", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		first.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.RED))
		second.set_cell(Vector3i(1, 0, 0), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
		diff.compare([first, second])
	)
	step("Then the margin decides whether the neighbour is stable", func():
		expect(diff.is_cell_stable(Vector3i(1, 0, 0)), "the unchanged neighbour cell is stable")
		expect(diff.is_point_stable(Vector3(1.5, 0.5, 0.5), 0), "the neighbour point is stable without a margin")
		expect(not diff.is_point_stable(Vector3(1.5, 0.5, 0.5), 1), "the neighbour point is unstable with one cell of margin")
		expect(diff.is_point_stable(Vector3(12.5, 12.5, 12.5), 1), "a distant point stays stable")
	)


func _chunk_reach() -> void:
	step("Given a changed cell on a chunk boundary", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(0, 0, 0), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
		diff.compare([first, second])
	)
	step("Then only the chunks whose sample reach covers the cell change", func():
		expect(not diff.is_chunk_stable(Vector3i(0, 0, 0)), "the cell's chunk changes")
		expect(not diff.is_chunk_stable(Vector3i(-1, 0, 0)), "the chunk across the boundary changes")
		expect(diff.is_chunk_stable(Vector3i(1, 0, 0)), "the far chunk stays stable")
	)
	step("Given a changed cell in the middle of a chunk", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(8, 8, 8), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
		diff.compare([first, second])
	)
	step("Then only the owning chunk changes", func():
		expect(not diff.is_chunk_stable(Vector3i(0, 0, 0)), "the owning chunk changes")
		expect(diff.is_chunk_stable(Vector3i(-1, 0, 0)), "the neighbour chunk stays stable")
	)
	step("Given a changed cell three voxels inside a chunk boundary", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		first.set_cell(Vector3i(3, 0, 0), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
		diff.compare([first, second])
	)
	step("Then the overlap still reaches the previous chunk", func():
		expect(not diff.is_chunk_stable(Vector3i(0, 0, 0)), "the cell's chunk changes")
		expect(not diff.is_chunk_stable(Vector3i(-1, 0, 0)), "the previous chunk stays inside the overlap")
		expect(diff.is_chunk_stable(Vector3i(1, 0, 0)), "the next chunk stays stable")
	)


func _cancellation() -> void:
	step("Given a full changed chunk and a canceling checkpoint", func():
		first = VoxelFrame.new()
		second = VoxelFrame.new()
		for z in VoxelFrame.CHUNK_SIZE:
			for y in VoxelFrame.CHUNK_SIZE:
				for x in VoxelFrame.CHUNK_SIZE:
					first.set_cell(Vector3i(x, y, z), VoxelFrame.material(Color.RED))
		diff = DIFF.new()
	)
	step("When the comparison is canceled", func():
		var completed := diff.compare([first, second], func(_progress: int) -> bool: return false)
		expect(not completed, "the comparison reports cancellation")
		expect(diff.compared_cells >= 4096, "the checkpoint runs during the cell comparison")
	)

extends "res://tests/test.gd"


const PREVIEW_SCRIPT := preload("res://Globals/Rendering/VoxelPreview.gd")
const SELECTION_PREVIEW := preload("res://plugins/selection/SelectionPreview.tscn")

const RANDOM_SHAPES := 24
const RANDOM_SEED := 20261018
const MASK_ORIGINS := [Vector3i.ZERO, Vector3i(-1, -1, -1), Vector3i(15, 15, 15)]

class CancelAfterJob extends VoxelFrame.EditJob:
	var checks := 0
	var cancel_after := 1

	func checkpoint(completed: int) -> bool:
		checks += 1
		if checks > cancel_after:
			cancel()
		return super.checkpoint(completed)


var preview: MeshInstance3D
var leaving: MeshInstance3D
var _determinism_mismatches := 0
var _lattice_mismatches := 0
var _alignment_mismatches := 0
var _pair_mismatches := 0
var _missing_mismatches := 0
var _first_problem := ""
var _inline_selection: VoxelSelection
var _mid_selection: VoxelSelection
var _large_selection: VoxelSelection
var _leaving_selection: VoxelSelection
var _mask_selection: VoxelSelection
var _large_mesh: Mesh
var _large_revision := 0


func _ready() -> void:
	timeout = 60.0
	test("the outline follows the selection boundary on a half-integer lattice", _run, "outline_parity")
	test("the selection masks follow add, erase, and a restore", _mask_cache_run, "outline_masks")


func _mask_cache_run() -> void:
	step("Given a selection with one built chunk mask", func():
		_mask_selection = VoxelSelection.new()
		_mask_selection.add(Vector3i(0, 0, 0))
		var chunk: Array = _mask_selection.mask_chunks()[Vector3i.ZERO]
		var x_grid: PackedInt32Array = chunk[0]
		var y_grid: PackedInt32Array = chunk[1]
		var z_grid: PackedInt32Array = chunk[2]
		expect(x_grid[0] & 1, "the x row holds the cell")
		expect(y_grid[0] & 1, "the y row holds the cell")
		expect(z_grid[0] & 1, "the z row holds the cell")
	)
	step("When a cell is added and another is erased", func():
		_mask_selection.add(Vector3i(1, 0, 0))
		var chunk: Array = _mask_selection.mask_chunks()[Vector3i.ZERO]
		var x_grid: PackedInt32Array = chunk[0]
		expect(x_grid[0] & 2, "the x row holds the new bit")
		_mask_selection.erase(Vector3i(0, 0, 0))
		expect(not (x_grid[0] & 1), "the erased bit is clear")
	)
	step("When the selection is replaced from a box", func():
		_mask_selection.from_box(Vector3i(2, 2, 2), Vector3i(3, 3, 3))
		var chunk: Array = _mask_selection.mask_chunks()[Vector3i.ZERO]
		var x_grid: PackedInt32Array = chunk[0]
		expect(x_grid[2 * 16 + 2] & 0b1100, "the box bits replace the old selection")
		expect(not (x_grid[0] & 1), "the old bit is gone")
	)
	step("When a captured selection is restored", func():
		var snapshot := _mask_selection.capture()
		var masks := _mask_selection.mask_snapshot()
		_mask_selection.clear()
		expect(_mask_selection.mask_chunks().is_empty(), "a clear leaves no masks")
		_mask_selection.restore(snapshot)
		var chunk: Array = _mask_selection.mask_chunks()[Vector3i.ZERO]
		var x_grid: PackedInt32Array = chunk[0]
		expect(x_grid[2 * 16 + 2] & 0b1100, "the restored selection rebuilds its masks")
		_mask_selection.clear()
		_mask_selection.restore(snapshot, masks)
		var adopted: Array = _mask_selection.mask_chunks()[Vector3i.ZERO]
		expect(adopted[0] == chunk[0] and adopted[1] == chunk[1] and adopted[2] == chunk[2], "the adopted masks equal the rebuilt masks")
	)
	step("Then a one-bit mask difference is detected", func():
		var reference := VoxelSelection.new()
		reference.from_box(Vector3i(2, 2, 2), Vector3i(3, 3, 3))
		var changed := VoxelSelection.new()
		changed.from_box(Vector3i(2, 2, 2), Vector3i(3, 3, 3))
		changed.add(Vector3i(4, 2, 2))
		expect(VoxelEditTransaction._masks_equal(reference.mask_chunks(), reference.mask_chunks()), "equal masks compare equal")
		expect(not VoxelEditTransaction._masks_equal(reference.mask_chunks(), changed.mask_chunks()), "a one-bit difference compares different")
	)
	expect(_mask_selection.count() == 8, "the box holds eight cells")


func _run() -> void:
	step("When every nonempty two-by-two-by-two mask is built twice", func():
		var built := _check_all(_mask_selections())
		expect(built == 255 * MASK_ORIGINS.size(), "the exhaustive set holds every nonempty mask at every origin")
	)
	step("Then every mask outline covers its selection on the lattice", func():
		_expect_outline_properties("the exhaustive masks")
	)
	step("Then a solid cell, slab, and box each draw twelve segments", func():
		_expect_solid_counts()
	)
	step("When representative and random shapes are built twice", func():
		var representative := _check_all(_representative_selections())
		var random := _check_all(_random_selections())
		expect(representative > 0 and random == RANDOM_SHAPES, "the representative and random fixtures build every shape")
	)
	step("Then the representative and random outlines keep the properties", func():
		_expect_outline_properties("the representative and random shapes")
	)
	step("When a cancelled job stops the outline build", func():
		_expect_cancellation()
	)
	step("Given a selection preview", func():
		_build_preview()
	)
	step("When the user requests a large outline", func():
		preview.show_selection(_large_selection)
	)
	await _settle(preview)
	step("Then the large outline completes", func():
		_large_mesh = preview.mesh
		expect(preview.visible, "the large outline is visible")
		expect(_large_mesh.surface_get_array_len(0) == 24, "the box outline holds twelve merged segments")
	)
	step("When the user requests the same outline again", func():
		_large_revision = preview._request_revision
		preview.show_selection(_large_selection)
	)
	step("Then the cache returns the outline at once", func():
		expect(preview.mesh == _large_mesh and preview.is_settled(), "the repeated outline returns from the cache")
		expect(preview._request_revision == _large_revision, "the cache hit starts no new request")
	)
	step("When the user replaces the outline twice and clears it", func():
		preview.show_selection(_mid_selection)
		preview.show_selection(_inline_selection)
		preview.show_selection(VoxelSelection.new())
	)
	await _settle(preview)
	step("Then the cleared outline stays hidden", func():
		expect(not preview.visible, "the cleared outline stays hidden")
		expect(State.get_activity() == null, "the cleared outline releases its activity")
	)
	step("Then the single-cell cursor is immediate", func():
		preview.show_cell(Vector3i(3, 0, 5))
		expect(preview.is_settled() and preview.visible, "the single-cell cursor shows at once")
		expect(preview.mesh.surface_get_array_len(0) == 24, "the single-cell cursor holds twelve segments")
		expect(preview.position == Vector3(3, 0, 5), "the cursor sits on its cell")
	)
	step("Then a small outline completes inside the request", func():
		var small := _box_selection(Vector3i(100, 0, 0), Vector3i(105, 5, 5))
		preview.show_selection(small)
		expect(preview.is_settled(), "a small outline completes inline")
		expect(preview.visible, "the small outline is visible")
	)
	step("Then a mid-size outline leaves a pending request", func():
		preview.show_selection(_mid_selection)
		expect(not preview.is_settled(), "a mid-size outline leaves the request pending")
	)
	await _settle(preview)
	step("Then the mid-size outline completes asynchronously", func():
		expect(preview.is_settled() and preview.visible, "the mid-size outline completes asynchronously")
	)
	step("When a preview leaves the tree with a running job", func():
		leaving = SELECTION_PREVIEW.instantiate()
		main.add_child(leaving)
		leaving.show_selection(_leaving_selection)
	)
	await get_tree().create_timer(0.12).timeout
	step("When the preview is freed mid-build", func():
		leaving.free()
		expect(not is_instance_valid(leaving), "the preview frees while its job runs")
	)
	step("Then the outline builder still returns geometry", func():
		expect(PREVIEW_SCRIPT._outline_vertices(_inline_selection).size() > 0, "the outline builder still works")
		expect(not State.edit_busy(), "the freed preview leaves no foreground work")
	)


func _check_all(selections: Array) -> int:
	for selection: VoxelSelection in selections:
		_check(selection)
	return selections.size()


func _check(selection: VoxelSelection) -> PackedVector3Array:
	var vertices := PREVIEW_SCRIPT._outline_vertices(selection)
	var repeated := PREVIEW_SCRIPT._outline_vertices(selection)
	if vertices != repeated:
		_determinism_mismatches += 1
		_note("a repeated build gives other vertices")
	if vertices.size() % 2 != 0:
		_pair_mismatches += 1
		_note("a segment has no second endpoint")
	if not _on_lattice(vertices):
		_lattice_mismatches += 1
		_note("a vertex leaves the half-integer lattice")
	if not _axis_aligned(vertices):
		_alignment_mismatches += 1
		_note("a segment spans more than one axis")
	if vertices.is_empty() and not selection.is_empty():
		_missing_mismatches += 1
		_note("a nonempty selection draws no outline")
	return vertices


func _note(problem: String) -> void:
	if _first_problem == "":
		_first_problem = problem


func _detail() -> String:
	return "" if _first_problem == "" else " (first: %s)" % _first_problem


func _expect_outline_properties(label: String) -> void:
	expect(_determinism_mismatches == 0, "%s give the same vertices on both builds%s" % [label, _detail()])
	expect(_missing_mismatches == 0, "%s draw an outline for every nonempty selection%s" % [label, _detail()])
	expect(_pair_mismatches == 0, "%s keep every segment as a vertex pair%s" % [label, _detail()])
	expect(_lattice_mismatches == 0, "%s keep every vertex on the half-integer lattice%s" % [label, _detail()])
	expect(_alignment_mismatches == 0, "%s keep every segment along one axis%s" % [label, _detail()])


func _on_lattice(vertices: PackedVector3Array) -> bool:
	for vertex in vertices:
		if not _is_half_integer(vertex.x) or not _is_half_integer(vertex.y) or not _is_half_integer(vertex.z):
			return false
	return true


func _is_half_integer(value: float) -> bool:
	return absf(value - floorf(value) - 0.5) < 0.0001


func _axis_aligned(vertices: PackedVector3Array) -> bool:
	for index in range(0, vertices.size() - 1, 2):
		var first := vertices[index]
		var second := vertices[index + 1]
		var changed := 0
		for axis in 3:
			if not is_equal_approx(first[axis], second[axis]):
				changed += 1
		if changed != 1:
			return false
	return true


func _expect_solid_counts() -> void:
	var single := VoxelSelection.new()
	single.add(Vector3i(3, 4, 5))
	expect(_check(single).size() == 24, "one selected cell draws twelve segments")
	var slab := _box_selection(Vector3i(2, 0, 1), Vector3i(7, 0, 6))
	expect(_check(slab).size() == 24, "a solid six-by-six-by-one box draws twelve segments")
	var cube := _box_selection(Vector3i(-2, -2, -2), Vector3i(2, 2, 2))
	expect(_check(cube).size() == 24, "a solid five-cube box draws twelve segments")
	var notched := _box_with_gap(Vector3i.ZERO, Vector3i(4, 4, 4), Vector3i(2, 2, 2), Vector3i(2, 2, 2))
	expect(_check(notched).size() > 24, "a box with one cell removed draws the cavity as more than twelve segments")


func _mask_selections() -> Array:
	var out := []
	for origin: Vector3i in MASK_ORIGINS:
		for mask in range(1, 256):
			var selection := VoxelSelection.new()
			for bit in 8:
				if mask & (1 << bit):
					selection.add(origin + Vector3i(bit & 1, (bit >> 1) & 1, (bit >> 2) & 1))
			out.append(selection)
	return out


func _representative_selections() -> Array:
	var out := []
	out.append(_shell_selection(Vector3i.ZERO, Vector3i(7, 7, 7)))
	out.append(_box_with_gap(Vector3i.ZERO, Vector3i(7, 7, 7), Vector3i(3, 3, 3), Vector3i(5, 5, 5)))
	out.append(_pair_selection(_box_selection(Vector3i.ZERO, Vector3i(2, 2, 2)), _box_selection(Vector3i(3, 3, 3), Vector3i(5, 5, 5))))
	out.append(_pair_selection(_box_selection(Vector3i.ZERO, Vector3i(2, 2, 2)), _box_selection(Vector3i(3, 3, 0), Vector3i(5, 5, 2))))
	out.append(_pair_selection(_box_selection(Vector3i.ZERO, Vector3i(2, 2, 2)), _box_selection(Vector3i(3, 0, 0), Vector3i(5, 2, 2))))
	out.append(_scattered_selection(20, 4))
	out.append(_box_selection(Vector3i(-5, -5, -5), Vector3i(2, 2, 2)))
	out.append(_box_selection(Vector3i(-1, -1, -1), Vector3i(1, 1, 1)))
	out.append(_box_selection(Vector3i(14, 14, 14), Vector3i(17, 17, 17)))
	out.append(_box_selection(Vector3i(0, 0, 0), Vector3i(19, 19, 19)))
	out.append(_shell_selection(Vector3i(-2, -2, -2), Vector3i(19, 19, 19)))
	out.append(_box_with_gap(Vector3i(0, 0, 0), Vector3i(19, 19, 19), Vector3i(7, 7, 7), Vector3i(12, 12, 12)))
	out.append(_stair_selection())
	out.append(_box_selection(Vector3i.ZERO, Vector3i(15, 15, 15)))
	out.append(_box_with_gap(Vector3i.ZERO, Vector3i(15, 15, 15), Vector3i(7, 7, 7), Vector3i(8, 8, 8)))
	return out


func _random_selections() -> Array:
	var out := []
	var rng := RandomNumberGenerator.new()
	rng.seed = RANDOM_SEED
	for shape in RANDOM_SHAPES:
		var side := 3 + rng.randi_range(0, 4)
		var density := 0.15 + rng.randf() * 0.7
		var origin := Vector3i(rng.randi_range(-2, 2), rng.randi_range(-2, 2), rng.randi_range(-2, 2))
		var selection := VoxelSelection.new()
		for z in side:
			for y in side:
				for x in side:
					if rng.randf() < density:
						selection.add(origin + Vector3i(x, y, z))
		if selection.is_empty():
			selection.add(origin)
		out.append(selection)
	return out


func _box_selection(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	selection.from_box(min_corner, max_corner)
	return selection


func _shell_selection(min_corner: Vector3i, max_corner: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				var inside := x > min_corner.x and x < max_corner.x and y > min_corner.y and y < max_corner.y and z > min_corner.z and z < max_corner.z
				if not inside:
					selection.add(Vector3i(x, y, z))
	return selection


func _box_with_gap(min_corner: Vector3i, max_corner: Vector3i, gap_min: Vector3i, gap_max: Vector3i) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(min_corner.z, max_corner.z + 1):
		for y in range(min_corner.y, max_corner.y + 1):
			for x in range(min_corner.x, max_corner.x + 1):
				var cell := Vector3i(x, y, z)
				var in_gap := cell.x >= gap_min.x and cell.x <= gap_max.x and cell.y >= gap_min.y and cell.y <= gap_max.y and cell.z >= gap_min.z and cell.z <= gap_max.z
				if not in_gap:
					selection.add(cell)
	return selection


func _pair_selection(first: VoxelSelection, second: VoxelSelection) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for cell_position in first.all_cells():
		selection.add(cell_position)
	for cell_position in second.all_cells():
		selection.add(cell_position)
	return selection


func _scattered_selection(side: int, step: int) -> VoxelSelection:
	var selection := VoxelSelection.new()
	for z in range(0, side, step):
		for y in range(0, side, step):
			for x in range(0, side, step):
				selection.add(Vector3i(x, y, z))
	return selection


func _stair_selection() -> VoxelSelection:
	var selection := VoxelSelection.new()
	for index in 12:
		selection.add(Vector3i(index, index, index))
		selection.add(Vector3i(index + 1, index, index))
	return selection


func _expect_cancellation() -> void:
	var selection := _box_selection(Vector3i.ZERO, Vector3i(20, 20, 20))
	expect(selection.count() > 8192, "the cancellation fixture crosses two checkpoints")
	var entry_job := VoxelFrame.EditJob.new()
	entry_job.cancel()
	expect(PREVIEW_SCRIPT._outline_vertices(selection, entry_job).is_empty(), "the live builder stops at the first checkpoint")
	var live_job := CancelAfterJob.new()
	live_job.cancel_after = 1
	expect(PREVIEW_SCRIPT._outline_vertices(selection, live_job).is_empty(), "the live builder discards a mid-scan result")
	expect(not PREVIEW_SCRIPT._outline_vertices(selection).is_empty(), "an uncancelled build returns geometry")


func _build_preview() -> void:
	preview = SELECTION_PREVIEW.instantiate()
	main.add_child(preview)
	_inline_selection = _box_selection(Vector3i.ZERO, Vector3i(5, 5, 5))
	_mid_selection = _box_selection(Vector3i.ZERO, Vector3i(15, 15, 15))
	_large_selection = _box_selection(Vector3i.ZERO, Vector3i(31, 15, 15))
	_leaving_selection = _box_selection(Vector3i.ZERO, Vector3i(39, 15, 15))
	expect(_inline_selection.count() <= PREVIEW_SCRIPT.INLINE_OUTLINE_LIMIT, "the inline fixture fits the inline limit")
	expect(_mid_selection.count() > PREVIEW_SCRIPT.INLINE_OUTLINE_LIMIT, "the mid fixture crosses the inline limit")
	expect(_mid_selection.count() <= PREVIEW_SCRIPT.OUTLINE_DELAY_LIMIT, "the mid fixture stays below the delay limit")
	expect(_large_selection.count() > PREVIEW_SCRIPT.OUTLINE_DELAY_LIMIT, "the large fixture crosses the delay limit")


func _settle(instance: MeshInstance3D) -> void:
	while not instance.is_settled():
		await get_tree().process_frame

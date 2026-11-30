#include "change_set.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace lve {

namespace {

bool material_is_empty(const float *p_material) {
	return p_material[0] == 1.0f && p_material[1] == 1.0f && p_material[2] == 1.0f && p_material[3] == 0.0f;
}

bool material_equal(const float *p_first, const float *p_second) {
	for (int32_t offset = 0; offset < CHANGESET_MATERIAL_STRIDE; offset++) {
		if (p_first[offset] != p_second[offset]) {
			return false;
		}
	}
	return true;
}

bool id_matches(const std::vector<float> &p_materials, int32_t p_id, const float *p_material) {
	if (p_id <= 0) {
		return false;
	}
	const int64_t row_count = (int64_t)p_materials.size() / CHANGESET_MATERIAL_STRIDE;
	if ((int64_t)p_id > row_count) {
		return false;
	}
	return material_equal(p_materials.data() + (int64_t)(p_id - 1) * CHANGESET_MATERIAL_STRIDE, p_material);
}

int32_t local_axis(int32_t p_slot, int32_t p_axis) {
	switch (p_axis) {
		case 0:
			return p_slot % CHANGESET_CHUNK;
		case 1:
			return (p_slot / CHANGESET_CHUNK) % CHANGESET_CHUNK;
		default:
			return p_slot / (CHANGESET_CHUNK * CHANGESET_CHUNK);
	}
}

int32_t face_bits(int32_t p_slot) {
	int32_t bits = 0;
	for (int32_t axis = 0; axis < 3; axis++) {
		const int32_t value = local_axis(p_slot, axis);
		if (value <= 0) {
			bits |= 1 << (axis * 2);
		}
		if (value >= CHANGESET_CHUNK - 1) {
			bits |= 1 << (axis * 2 + 1);
		}
	}
	return bits;
}

bool on_bounds(int32_t p_slot, const int32_t p_min[3], const int32_t p_max[3]) {
	for (int32_t axis = 0; axis < 3; axis++) {
		const int32_t value = local_axis(p_slot, axis);
		if (value == p_min[axis] || value == p_max[axis]) {
			return true;
		}
	}
	return false;
}

int32_t extent_bits(const int32_t p_min[3], const int32_t p_max[3]) {
	int32_t bits = 0;
	if (p_max[0] < p_min[0] || p_max[1] < p_min[1] || p_max[2] < p_min[2]) {
		return 0;
	}
	for (int32_t axis = 0; axis < 3; axis++) {
		if (p_min[axis] == 0) {
			bits |= 1 << (axis * 2);
		}
		if (p_max[axis] == CHANGESET_CHUNK - 1) {
			bits |= 1 << (axis * 2 + 1);
		}
	}
	return bits;
}

void include_extent(int32_t p_slot, int32_t p_min[3], int32_t p_max[3]) {
	for (int32_t axis = 0; axis < 3; axis++) {
		const int32_t value = local_axis(p_slot, axis);
		if (value < p_min[axis]) {
			p_min[axis] = value;
		}
		if (value > p_max[axis]) {
			p_max[axis] = value;
		}
	}
}

} // namespace

bool apply_change_set(const ChangeSetChunk &p_chunk, ChangeSetResult &r_result) {
	if (p_chunk.grid_size != 0 && p_chunk.grid_size != CHANGESET_CELLS) {
		return false;
	}
	if (p_chunk.grid_size == CHANGESET_CELLS && p_chunk.grid == nullptr) {
		return false;
	}
	if (p_chunk.sparse_size < 0 || p_chunk.incoming_count < 0) {
		return false;
	}
	if (p_chunk.grid_size == 0 && p_chunk.sparse_size > 0 &&
			(p_chunk.sparse_slots == nullptr || p_chunk.sparse_values == nullptr)) {
		return false;
	}
	if (p_chunk.materials_size < 0 || p_chunk.materials_size % CHANGESET_MATERIAL_STRIDE != 0) {
		return false;
	}
	if (p_chunk.materials_size > 0 && p_chunk.materials == nullptr) {
		return false;
	}
	if (p_chunk.set_materials_size < CHANGESET_MATERIAL_STRIDE ||
			p_chunk.set_materials_size % CHANGESET_MATERIAL_STRIDE != 0 ||
			p_chunk.set_materials == nullptr) {
		return false;
	}
	if (p_chunk.incoming_count > 0 && (p_chunk.incoming_slots == nullptr || p_chunk.incoming_ids == nullptr)) {
		return false;
	}
	if (p_chunk.uniform_size != 0 && p_chunk.uniform_size != CHANGESET_MATERIAL_STRIDE) {
		return false;
	}
	if (p_chunk.uniform_size > 0 && p_chunk.uniform_material == nullptr) {
		return false;
	}
	if (!p_chunk.bounds_dirty && (p_chunk.bounds_min == nullptr || p_chunk.bounds_max == nullptr)) {
		return false;
	}
	if (p_chunk.occupied < 0 || p_chunk.occupied > CHANGESET_CELLS) {
		return false;
	}

	const int64_t material_rows = p_chunk.materials_size / CHANGESET_MATERIAL_STRIDE;
	const int64_t set_rows = p_chunk.set_materials_size / CHANGESET_MATERIAL_STRIDE;

	std::vector<int32_t> grid(CHANGESET_CELLS, 0);
	if (p_chunk.grid_size == CHANGESET_CELLS) {
		std::memcpy(grid.data(), p_chunk.grid, CHANGESET_CELLS * sizeof(int32_t));
		for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
			if (grid[slot] < 0 || (int64_t)grid[slot] > material_rows) {
				return false;
			}
		}
	} else {
		for (int64_t index = 0; index < p_chunk.sparse_size; index++) {
			const int32_t slot = p_chunk.sparse_slots[index];
			const int32_t value = p_chunk.sparse_values[index];
			if (slot < 0 || slot >= CHANGESET_CELLS || value < 0 || (int64_t)value > material_rows) {
				return false;
			}
			grid[slot] = value;
		}
	}

	std::vector<int32_t> incoming_id(CHANGESET_CELLS, -1);
	int32_t unique_count = 0;
	for (int64_t index = 0; index < p_chunk.incoming_count; index++) {
		const int32_t slot = p_chunk.incoming_slots[index];
		const int32_t id = p_chunk.incoming_ids[index];
		if (slot < 0 || slot >= CHANGESET_CELLS || id < 0 || (int64_t)id >= set_rows) {
			return false;
		}
		if (incoming_id[slot] < 0) {
			unique_count++;
		}
		incoming_id[slot] = id;
	}

	int32_t first_id = -1;
	bool single_material = true;
	for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
		const int32_t id = incoming_id[slot];
		if (id < 0) {
			continue;
		}
		if (first_id < 0) {
			first_id = id;
		} else if (id != first_id) {
			single_material = false;
			break;
		}
	}

	bool filled = false;
	float fill[CHANGESET_MATERIAL_STRIDE] = { 0.0f };
	if (unique_count == CHANGESET_CELLS) {
		if (p_chunk.uniform_size == CHANGESET_MATERIAL_STRIDE) {
			std::memcpy(fill, p_chunk.uniform_material, CHANGESET_MATERIAL_STRIDE * sizeof(float));
			filled = true;
		} else if (single_material && first_id >= 0) {
			std::memcpy(fill, p_chunk.set_materials + (int64_t)first_id * CHANGESET_MATERIAL_STRIDE, CHANGESET_MATERIAL_STRIDE * sizeof(float));
			filled = true;
		}
	}

	if (filled) {
		r_result.bulk = true;
		if (material_is_empty(fill)) {
			if (p_chunk.occupied <= 0) {
				r_result.occupied = 0;
				r_result.changed = 0;
				return true;
			}
			int32_t min_cell[3] = { CHANGESET_CHUNK, CHANGESET_CHUNK, CHANGESET_CHUNK };
			int32_t max_cell[3] = { -1, -1, -1 };
			if (p_chunk.grid_size == 0) {
				for (int64_t index = 0; index < p_chunk.sparse_size; index++) {
					const int32_t slot = p_chunk.sparse_slots[index];
					include_extent(slot, min_cell, max_cell);
				}
			} else {
				for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
					if (grid[slot] > 0) {
						include_extent(slot, min_cell, max_cell);
					}
				}
			}
			r_result.occupied = 0;
			r_result.changed = p_chunk.occupied;
			r_result.face_bits = extent_bits(min_cell, max_cell);
			r_result.occupancy_increments = 0;
			return true;
		}

		if (p_chunk.occupied == CHANGESET_CELLS && p_chunk.materials_size == CHANGESET_MATERIAL_STRIDE &&
				material_equal(p_chunk.materials, fill)) {
			r_result.occupied = p_chunk.occupied;
			r_result.changed = 0;
			return true;
		}

		int32_t changed = 0;
		int32_t min_cell[3] = { CHANGESET_CHUNK, CHANGESET_CHUNK, CHANGESET_CHUNK };
		int32_t max_cell[3] = { -1, -1, -1 };
		if (p_chunk.occupied == 0) {
			changed = CHANGESET_CELLS;
			min_cell[0] = min_cell[1] = min_cell[2] = 0;
			max_cell[0] = max_cell[1] = max_cell[2] = CHANGESET_CHUNK - 1;
		} else if (p_chunk.grid_size == 0) {
			int32_t matching = 0;
			for (int64_t index = 0; index < p_chunk.sparse_size; index++) {
				const int32_t id = p_chunk.sparse_values[index];
				if (id > 0 && (int64_t)id <= material_rows &&
						material_equal(p_chunk.materials + (int64_t)(id - 1) * CHANGESET_MATERIAL_STRIDE, fill)) {
					matching++;
				}
			}
			changed = CHANGESET_CELLS - matching;
			if (changed > 0) {
				min_cell[0] = min_cell[1] = min_cell[2] = 0;
				max_cell[0] = max_cell[1] = max_cell[2] = CHANGESET_CHUNK - 1;
			}
		} else {
			for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
				const int32_t id = grid[slot];
				const bool same = id > 0 && (int64_t)id <= material_rows &&
						material_equal(p_chunk.materials + (int64_t)(id - 1) * CHANGESET_MATERIAL_STRIDE, fill);
				if (same) {
					continue;
				}
				changed++;
				include_extent(slot, min_cell, max_cell);
			}
		}
		if (changed == 0) {
			r_result.occupied = p_chunk.occupied;
			r_result.changed = 0;
			return true;
		}
		r_result.grid.assign(CHANGESET_CELLS, 1);
		r_result.materials.assign(fill, fill + CHANGESET_MATERIAL_STRIDE);
		r_result.occupied = CHANGESET_CELLS;
		r_result.changed = changed;
		r_result.face_bits = extent_bits(min_cell, max_cell);
		r_result.occupancy_increments = p_chunk.occupied == CHANGESET_CELLS ? 0 : 1;
		r_result.shared = true;
		r_result.dense = true;
		return true;
	}

	const bool uniform_partial = p_chunk.shared && p_chunk.uniform_size == CHANGESET_MATERIAL_STRIDE &&
			unique_count < CHANGESET_CELLS && !material_is_empty(p_chunk.uniform_material);

	std::vector<float> out_materials;
	if (p_chunk.materials_size > 0) {
		out_materials.assign(p_chunk.materials, p_chunk.materials + p_chunk.materials_size);
	}
	int32_t occupied = p_chunk.occupied;
	int32_t changed = 0;
	int32_t bits = 0;
	int32_t increments = 0;
	bool bounds_hit = false;
	bool has_extent = false;
	int32_t min_cell[3] = { CHANGESET_CHUNK, CHANGESET_CHUNK, CHANGESET_CHUNK };
	int32_t max_cell[3] = { -1, -1, -1 };

	if (uniform_partial) {
		bool appended = false;
		int32_t new_id = 0;
		for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
			if (incoming_id[slot] < 0) {
				continue;
			}
			const int32_t current = grid[slot];
			if (id_matches(out_materials, current, p_chunk.uniform_material)) {
				continue;
			}
			if (!appended) {
				out_materials.insert(out_materials.end(), p_chunk.uniform_material,
						p_chunk.uniform_material + CHANGESET_MATERIAL_STRIDE);
				new_id = (int32_t)(out_materials.size() / CHANGESET_MATERIAL_STRIDE);
				appended = true;
			}
			if (current == 0) {
				occupied++;
				increments++;
			}
			grid[slot] = new_id;
			bits |= face_bits(slot);
			changed++;
			if (!p_chunk.bounds_dirty && !bounds_hit) {
				include_extent(slot, min_cell, max_cell);
				has_extent = true;
			}
		}
	} else {
		for (int32_t slot = 0; slot < CHANGESET_CELLS; slot++) {
			const int32_t id = incoming_id[slot];
			if (id < 0) {
				continue;
			}
			const float *material = p_chunk.set_materials + (int64_t)id * CHANGESET_MATERIAL_STRIDE;
			const int32_t current = grid[slot];
			if (material_is_empty(material)) {
				if (current == 0) {
					continue;
				}
				grid[slot] = 0;
				occupied--;
				increments++;
				if (!p_chunk.bounds_dirty && on_bounds(slot, p_chunk.bounds_min, p_chunk.bounds_max)) {
					bounds_hit = true;
				}
				bits |= face_bits(slot);
				changed++;
				continue;
			}
			if (id_matches(out_materials, current, material)) {
				continue;
			}
			if (p_chunk.shared) {
				out_materials.insert(out_materials.end(), material, material + CHANGESET_MATERIAL_STRIDE);
				grid[slot] = (int32_t)(out_materials.size() / CHANGESET_MATERIAL_STRIDE);
				if (current == 0) {
					occupied++;
					increments++;
				}
			} else if (current > 0) {
				float *row = out_materials.data() + (int64_t)(current - 1) * CHANGESET_MATERIAL_STRIDE;
				for (int32_t offset = 0; offset < CHANGESET_MATERIAL_STRIDE; offset++) {
					row[offset] = material[offset];
				}
			} else {
				out_materials.insert(out_materials.end(), material, material + CHANGESET_MATERIAL_STRIDE);
				grid[slot] = (int32_t)(out_materials.size() / CHANGESET_MATERIAL_STRIDE);
				occupied++;
				increments++;
			}
			if (!p_chunk.bounds_dirty && !bounds_hit) {
				include_extent(slot, min_cell, max_cell);
				has_extent = true;
			}
			bits |= face_bits(slot);
			changed++;
		}
	}

	if (changed == 0) {
		r_result.occupied = p_chunk.occupied;
		r_result.changed = 0;
		return true;
	}

	r_result.occupied = occupied;
	r_result.changed = changed;
	r_result.face_bits = bits;
	r_result.occupancy_increments = increments;
	r_result.bounds_hit = bounds_hit && !p_chunk.bounds_dirty;
	r_result.has_extent = has_extent && !bounds_hit && !p_chunk.bounds_dirty;
	if (r_result.has_extent) {
		for (int32_t axis = 0; axis < 3; axis++) {
			r_result.changed_min[axis] = min_cell[axis];
			r_result.changed_max[axis] = max_cell[axis];
		}
	}
	r_result.shared = p_chunk.shared || uniform_partial;
	r_result.dense = true;
	r_result.grid = std::move(grid);
	r_result.materials = std::move(out_materials);
	return true;
}

} // namespace lve

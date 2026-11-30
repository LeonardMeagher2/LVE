#include "region.h"

#include <cstddef>
#include <cstdint>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace lve {

namespace {

constexpr int32_t CHUNK_SHIFT = 4;
constexpr int64_t CHECKPOINT_CELLS = 4096;

struct CellKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const CellKey &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct CellKeyHash {
	size_t operator()(const CellKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

// Matches the arithmetic shift that GDScript applies to a negative cell.
inline int32_t chunk_coordinate(int32_t p_cell) {
	if (p_cell >= 0) {
		return p_cell >> CHUNK_SHIFT;
	}
	return -(((-p_cell) + (REGION_CHUNK - 1)) >> CHUNK_SHIFT);
}

inline bool in_slice(const int32_t p_cell[3], int p_axis, int p_first, int p_count) {
	if (p_axis < 0) {
		return true;
	}
	const int32_t layer = p_cell[p_axis];
	return layer >= p_first && layer < p_first + p_count;
}

inline int32_t id_at_slot(const RegionChunk &p_chunk, int32_t p_slot) {
	if (p_chunk.grid != nullptr) {
		return p_chunk.grid[p_slot];
	}
	int64_t low = 0;
	int64_t high = p_chunk.sparse_size - 1;
	while (low <= high) {
		const int64_t middle = (low + high) >> 1;
		const int32_t value = p_chunk.sparse_slots[middle];
		if (value == p_slot) {
			return p_chunk.sparse_values[middle];
		}
		if (value < p_slot) {
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	return 0;
}

inline bool matches_id(const RegionChunk &p_chunk, int32_t p_id, const float *p_target) {
	if (p_id <= 0) {
		return false;
	}
	const int64_t base = (int64_t)(p_id - 1) * REGION_MATERIAL_STRIDE;
	if (base + REGION_MATERIAL_STRIDE > p_chunk.materials_size) {
		return false;
	}
	for (int32_t offset = 0; offset < REGION_MATERIAL_STRIDE; offset++) {
		if (p_chunk.materials[base + offset] != p_target[offset]) {
			return false;
		}
	}
	return true;
}

struct RegionState {
	const RegionChunk *chunks = nullptr;
	std::unordered_map<CellKey, int, CellKeyHash> chunk_index;
	std::vector<int32_t> *cells = nullptr;
	RegionCancelFn cancel = nullptr;
	void *cancel_user = nullptr;
};

int find_chunk(const RegionState &p_state, const int32_t p_location[3]) {
	const CellKey key = { p_location[0], p_location[1], p_location[2] };
	const auto found = p_state.chunk_index.find(key);
	return found == p_state.chunk_index.end() ? -1 : found->second;
}

inline void emit(RegionState &p_state, const CellKey &p_cell) {
	p_state.cells->push_back(p_cell.x);
	p_state.cells->push_back(p_cell.y);
	p_state.cells->push_back(p_cell.z);
}

bool check_cancel(RegionState &p_state, int64_t p_completed) {
	if (p_state.cancel == nullptr) {
		return true;
	}
	return p_state.cancel(p_state.cancel_user, p_completed);
}

bool search_connected(RegionState &p_state, const int32_t p_seed[3], const float *p_target,
		int p_slice_axis, int p_slice_first, int p_slice_count, const std::unordered_set<CellKey, CellKeyHash> &p_mask, bool p_mask_active) {
	int32_t seed_location[3];
	for (int axis = 0; axis < 3; axis++) {
		seed_location[axis] = chunk_coordinate(p_seed[axis]);
	}
	const int seed_index = find_chunk(p_state, seed_location);
	if (seed_index < 0) {
		return true;
	}
	const RegionChunk *seed_chunk = &p_state.chunks[seed_index];
	const int32_t seed_local[3] = {
		p_seed[0] - seed_location[0] * REGION_CHUNK,
		p_seed[1] - seed_location[1] * REGION_CHUNK,
		p_seed[2] - seed_location[2] * REGION_CHUNK,
	};
	const int32_t seed_slot = seed_local[0] + REGION_CHUNK * (seed_local[1] + REGION_CHUNK * seed_local[2]);
	if (!matches_id(*seed_chunk, id_at_slot(*seed_chunk, seed_slot), p_target)) {
		return true;
	}

	static const int32_t DIRECTIONS[6][3] = {
		{ 1, 0, 0 },
		{ -1, 0, 0 },
		{ 0, 1, 0 },
		{ 0, -1, 0 },
		{ 0, 0, 1 },
		{ 0, 0, -1 },
	};

	std::unordered_set<CellKey, CellKeyHash> visited;
	visited.reserve(1024);
	std::vector<CellKey> pending;
	pending.reserve(1024);
	const CellKey seed = { p_seed[0], p_seed[1], p_seed[2] };
	visited.insert(seed);
	pending.push_back(seed);
	emit(p_state, seed);

	int32_t current_location[3] = { 0, 0, 0 };
	bool have_location = false;
	const RegionChunk *current_chunk = nullptr;
	int32_t current_origin[3] = { 0, 0, 0 };
	int32_t last_id = 0;
	bool last_match = false;
	int64_t examined = 0;

	while (!pending.empty()) {
		const CellKey cell = pending.back();
		pending.pop_back();
		int32_t location[3] = {
			chunk_coordinate(cell.x),
			chunk_coordinate(cell.y),
			chunk_coordinate(cell.z),
		};
		if (!have_location || location[0] != current_location[0] || location[1] != current_location[1] || location[2] != current_location[2]) {
			current_location[0] = location[0];
			current_location[1] = location[1];
			current_location[2] = location[2];
			have_location = true;
			const int chunk_index = find_chunk(p_state, location);
			current_chunk = chunk_index >= 0 ? &p_state.chunks[chunk_index] : nullptr;
			current_origin[0] = location[0] * REGION_CHUNK;
			current_origin[1] = location[1] * REGION_CHUNK;
			current_origin[2] = location[2] * REGION_CHUNK;
			last_id = 0;
			last_match = false;
		}
		for (int direction = 0; direction < 6; direction++) {
			const CellKey neighbor = {
				cell.x + DIRECTIONS[direction][0],
				cell.y + DIRECTIONS[direction][1],
				cell.z + DIRECTIONS[direction][2],
			};
			if (visited.find(neighbor) != visited.end()) {
				continue;
			}
			const int32_t neighbor_cell[3] = { neighbor.x, neighbor.y, neighbor.z };
			if (!in_slice(neighbor_cell, p_slice_axis, p_slice_first, p_slice_count)) {
				continue;
			}
			if (p_mask_active && p_mask.find(neighbor) == p_mask.end()) {
				continue;
			}
			const int32_t local_x = neighbor.x - current_origin[0];
			const int32_t local_y = neighbor.y - current_origin[1];
			const int32_t local_z = neighbor.z - current_origin[2];
			bool hit = false;
			if (local_x >= 0 && local_y >= 0 && local_z >= 0 &&
					local_x < REGION_CHUNK && local_y < REGION_CHUNK && local_z < REGION_CHUNK) {
				if (current_chunk == nullptr) {
					continue;
				}
				const int32_t slot = local_x + REGION_CHUNK * (local_y + REGION_CHUNK * local_z);
				const int32_t id = id_at_slot(*current_chunk, slot);
				if (id == last_id && last_id != 0) {
					hit = last_match;
				} else {
					hit = matches_id(*current_chunk, id, p_target);
					last_id = id;
					last_match = hit;
				}
			} else {
				const int32_t neighbor_location[3] = {
					chunk_coordinate(neighbor.x),
					chunk_coordinate(neighbor.y),
					chunk_coordinate(neighbor.z),
				};
				const int neighbor_index = find_chunk(p_state, neighbor_location);
				if (neighbor_index < 0) {
					continue;
				}
				const RegionChunk &neighbor_chunk = p_state.chunks[neighbor_index];
				const int32_t owner_local_x = neighbor.x - neighbor_location[0] * REGION_CHUNK;
				const int32_t owner_local_y = neighbor.y - neighbor_location[1] * REGION_CHUNK;
				const int32_t owner_local_z = neighbor.z - neighbor_location[2] * REGION_CHUNK;
				const int32_t owner_slot = owner_local_x + REGION_CHUNK * (owner_local_y + REGION_CHUNK * owner_local_z);
				hit = matches_id(neighbor_chunk, id_at_slot(neighbor_chunk, owner_slot), p_target);
			}
			if (!hit) {
				continue;
			}
			visited.insert(neighbor);
			pending.push_back(neighbor);
			emit(p_state, neighbor);
		}
		examined += 1;
		if (examined % CHECKPOINT_CELLS == 0 && !check_cancel(p_state, (int64_t)p_state.cells->size() / 3)) {
			return false;
		}
	}
	return true;
}

bool search_occupied(RegionState &p_state, int p_chunk_count, const float *p_target,
		int p_slice_axis, int p_slice_first, int p_slice_count, const std::unordered_set<CellKey, CellKeyHash> &p_mask, bool p_mask_active) {
	int64_t examined = 0;
	for (int chunk_index = 0; chunk_index < p_chunk_count; chunk_index++) {
		const RegionChunk &chunk = p_state.chunks[chunk_index];
		if (!check_cancel(p_state, examined)) {
			return false;
		}
		const int32_t origin[3] = {
			chunk.location[0] * REGION_CHUNK,
			chunk.location[1] * REGION_CHUNK,
			chunk.location[2] * REGION_CHUNK,
		};
		const int64_t slot_count = chunk.grid != nullptr ? REGION_CHUNK_CELLS : chunk.sparse_size;
		int32_t last_id = 0;
		bool last_match = false;
		for (int64_t index = 0; index < slot_count; index++) {
			int32_t slot = 0;
			int32_t id = 0;
			if (chunk.grid != nullptr) {
				slot = (int32_t)index;
				id = chunk.grid[slot];
				if (id <= 0) {
					continue;
				}
			} else {
				slot = chunk.sparse_slots[index];
				id = chunk.sparse_values[index];
			}
			bool hit = false;
			if (id > 0) {
				if (id == last_id) {
					hit = last_match;
				} else {
					hit = matches_id(chunk, id, p_target);
					last_id = id;
					last_match = hit;
				}
			}
			if (hit) {
				const int32_t cell[3] = {
					origin[0] + slot % REGION_CHUNK,
					origin[1] + (slot / REGION_CHUNK) % REGION_CHUNK,
					origin[2] + slot / (REGION_CHUNK * REGION_CHUNK),
				};
				if (in_slice(cell, p_slice_axis, p_slice_first, p_slice_count) &&
						(!p_mask_active || p_mask.find(CellKey{ cell[0], cell[1], cell[2] }) != p_mask.end())) {
					emit(p_state, CellKey{ cell[0], cell[1], cell[2] });
				}
			}
			examined += 1;
			if (examined % CHECKPOINT_CELLS == 0 && !check_cancel(p_state, examined)) {
				return false;
			}
		}
	}
	return true;
}

} // namespace

bool search_region(
		const RegionChunk *p_chunks,
		int p_chunk_count,
		const int32_t p_seed[3],
		const float *p_target,
		bool p_connected,
		int p_slice_axis,
		int p_slice_first,
		int p_slice_count,
		const int32_t *p_mask_cells,
		int64_t p_mask_count,
		RegionCancelFn p_cancel,
		void *p_cancel_user,
		std::vector<int32_t> &r_cells,
		bool &r_done) {
	r_cells.clear();
	r_done = false;
	if (p_target == nullptr || p_seed == nullptr || p_chunk_count < 0) {
		return false;
	}

	RegionState state;
	state.chunks = p_chunks;
	state.cells = &r_cells;
	state.cancel = p_cancel;
	state.cancel_user = p_cancel_user;
	state.chunk_index.reserve((size_t)p_chunk_count);
	for (int index = 0; index < p_chunk_count; index++) {
		const CellKey key = { p_chunks[index].location[0], p_chunks[index].location[1], p_chunks[index].location[2] };
		state.chunk_index.emplace(key, index);
	}

	std::unordered_set<CellKey, CellKeyHash> mask;
	const bool mask_active = p_mask_count > 0;
	if (mask_active) {
		if (p_mask_cells == nullptr || p_mask_count % 3 != 0) {
			return false;
		}
		mask.reserve((size_t)p_mask_count / 3);
		for (int64_t index = 0; index < p_mask_count; index += 3) {
			mask.insert(CellKey{ p_mask_cells[index], p_mask_cells[index + 1], p_mask_cells[index + 2] });
		}
	}

	bool completed = false;
	if (p_connected) {
		completed = search_connected(state, p_seed, p_target, p_slice_axis, p_slice_first, p_slice_count, mask, mask_active);
	} else {
		completed = search_occupied(state, p_chunk_count, p_target, p_slice_axis, p_slice_first, p_slice_count, mask, mask_active);
	}
	r_done = completed;
	return true;
}

} // namespace lve

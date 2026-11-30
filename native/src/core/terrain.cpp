#include "terrain.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <unordered_map>

namespace lve {

namespace {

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
		return p_cell >> 4;
	}
	return -(((-p_cell) + (TERRAIN_CHUNK - 1)) >> 4);
}

struct TerrainState {
	const TerrainChunk *chunks = nullptr;
	int chunk_count = 0;
	std::unordered_map<CellKey, int, CellKeyHash> index;
};

bool occupied_at(const TerrainState &p_state, const int32_t p_cell[3]) {
	const CellKey key = { chunk_coordinate(p_cell[0]), chunk_coordinate(p_cell[1]), chunk_coordinate(p_cell[2]) };
	const auto found = p_state.index.find(key);
	if (found == p_state.index.end()) {
		return false;
	}
	const TerrainChunk &chunk = p_state.chunks[found->second];
	const int32_t local[3] = {
		p_cell[0] - key.x * TERRAIN_CHUNK,
		p_cell[1] - key.y * TERRAIN_CHUNK,
		p_cell[2] - key.z * TERRAIN_CHUNK,
	};
	if (local[0] < 0 || local[1] < 0 || local[2] < 0 ||
			local[0] >= TERRAIN_CHUNK || local[1] >= TERRAIN_CHUNK || local[2] >= TERRAIN_CHUNK) {
		return false;
	}
	const int32_t slot = local[0] + TERRAIN_CHUNK * (local[1] + TERRAIN_CHUNK * local[2]);
	if (chunk.grid != nullptr) {
		return chunk.grid[slot] > 0;
	}
	int64_t low = 0;
	int64_t high = chunk.sparse_size - 1;
	while (low <= high) {
		const int64_t middle = (low + high) >> 1;
		const int32_t value = chunk.sparse_slots[middle];
		if (value == slot) {
			return chunk.sparse_values[middle] > 0;
		}
		if (value < slot) {
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	return false;
}

struct Walk {
	int32_t cell[3] = { 0, 0, 0 };
	int32_t step[3] = { 0, 0, 0 };
	float t_max[3] = { 0.0f, 0.0f, 0.0f };
	float t_delta[3] = { 0.0f, 0.0f, 0.0f };

	void init(const float p_point[3], const float p_direction[3]) {
		float g[3];
		for (int axis = 0; axis < 3; axis++) {
			g[axis] = p_point[axis] + 0.5f;
			cell[axis] = (int32_t)std::floor((double)g[axis]);
			step[axis] = p_direction[axis] > 0.0f ? 1 : -1;
			t_max[axis] = std::numeric_limits<float>::infinity();
			t_delta[axis] = std::numeric_limits<float>::infinity();
		}
		for (int axis = 0; axis < 3; axis++) {
			if (p_direction[axis] == 0.0f) {
				continue;
			}
			t_delta[axis] = (float)std::fabs(1.0 / (double)p_direction[axis]);
			const double base = (double)cell[axis] + (step[axis] > 0 ? 1.0 : 0.0);
			t_max[axis] = (float)((base - (double)g[axis]) / (double)p_direction[axis]);
		}
	}

	void advance() {
		if (t_max[0] < t_max[1] && t_max[0] < t_max[2]) {
			cell[0] += step[0];
			t_max[0] = t_max[0] + t_delta[0];
		} else if (t_max[1] < t_max[2]) {
			cell[1] += step[1];
			t_max[1] = t_max[1] + t_delta[1];
		} else {
			cell[2] += step[2];
			t_max[2] = t_max[2] + t_delta[2];
		}
	}
};

void next_cell(const int32_t p_cell[3], const float p_direction[3], const float p_origin[3], int32_t r_cell[3]) {
	float crossing[3] = {
		std::numeric_limits<float>::infinity(),
		std::numeric_limits<float>::infinity(),
		std::numeric_limits<float>::infinity(),
	};
	int32_t step[3] = { 0, 0, 0 };
	for (int axis = 0; axis < 3; axis++) {
		if (p_direction[axis] == 0.0f) {
			continue;
		}
		step[axis] = p_direction[axis] > 0.0f ? 1 : -1;
		const double boundary = (double)p_cell[axis] + 0.5 * (double)step[axis];
		crossing[axis] = (float)((boundary - (double)p_origin[axis]) / (double)p_direction[axis]);
	}
	int exit_axis = 2;
	if (crossing[0] < crossing[1] && crossing[0] < crossing[2]) {
		exit_axis = 0;
	} else if (crossing[1] < crossing[2]) {
		exit_axis = 1;
	}
	for (int axis = 0; axis < 3; axis++) {
		r_cell[axis] = p_cell[axis];
	}
	r_cell[exit_axis] += step[exit_axis];
}

bool walk_one(const TerrainState &p_state, const float p_point[3], const float p_normal[3], const float p_direction[3], int p_depth, int32_t r_cell[3]) {
	if (p_normal[0] == 0.0f && p_normal[1] == 0.0f && p_normal[2] == 0.0f) {
		return false;
	}
	const int use_depth = p_depth > 0 ? p_depth : 0;
	float g[3];
	int32_t origin_cell[3];
	for (int axis = 0; axis < 3; axis++) {
		g[axis] = p_point[axis] + 0.5f;
		origin_cell[axis] = (int32_t)std::floor((double)g[axis]);
	}

	int32_t nearest[3] = { 0, 0, 0 };
	bool has_nearest = false;
	int first_distance = 1;
	if (occupied_at(p_state, origin_cell)) {
		nearest[0] = origin_cell[0];
		nearest[1] = origin_cell[1];
		nearest[2] = origin_cell[2];
		has_nearest = true;
	} else if (use_depth >= 1) {
		int32_t outward[3];
		next_cell(origin_cell, p_normal, p_point, outward);
		bool found = occupied_at(p_state, outward);
		if (!found) {
			const float inward_direction[3] = { -p_normal[0], -p_normal[1], -p_normal[2] };
			int32_t inward[3];
			next_cell(origin_cell, inward_direction, p_point, inward);
			found = occupied_at(p_state, inward);
			if (found) {
				outward[0] = inward[0];
				outward[1] = inward[1];
				outward[2] = inward[2];
			}
		}
		if (found) {
			nearest[0] = outward[0];
			nearest[1] = outward[1];
			nearest[2] = outward[2];
			has_nearest = true;
		}
		first_distance = 2;
	}

	if (!has_nearest) {
		if (use_depth < first_distance) {
			return false;
		}
		Walk outward_walk;
		outward_walk.init(p_point, p_direction);
		Walk inward_walk;
		bool has_inward = false;
		for (int index = 0; index < first_distance; index++) {
			outward_walk.advance();
		}
		for (int distance = first_distance; distance <= use_depth; distance++) {
			if (occupied_at(p_state, outward_walk.cell)) {
				nearest[0] = outward_walk.cell[0];
				nearest[1] = outward_walk.cell[1];
				nearest[2] = outward_walk.cell[2];
				has_nearest = true;
				break;
			}
			if (!has_inward) {
				const float inward_direction[3] = { -p_direction[0], -p_direction[1], -p_direction[2] };
				inward_walk.init(p_point, inward_direction);
				for (int index = 0; index < first_distance; index++) {
					inward_walk.advance();
				}
				has_inward = true;
			}
			if (occupied_at(p_state, inward_walk.cell)) {
				nearest[0] = inward_walk.cell[0];
				nearest[1] = inward_walk.cell[1];
				nearest[2] = inward_walk.cell[2];
				has_nearest = true;
				break;
			}
			outward_walk.advance();
			inward_walk.advance();
		}
	}

	if (!has_nearest) {
		return false;
	}

	int32_t current[3] = { nearest[0], nearest[1], nearest[2] };
	int walked = 0;
	int32_t next[3];
	while (walked < use_depth + 1) {
		next_cell(current, p_normal, p_point, next);
		if (!occupied_at(p_state, next)) {
			break;
		}
		current[0] = next[0];
		current[1] = next[1];
		current[2] = next[2];
		walked += 1;
	}
	int32_t beyond[3];
	next_cell(current, p_normal, p_point, beyond);
	if (occupied_at(p_state, beyond)) {
		return false;
	}
	r_cell[0] = current[0];
	r_cell[1] = current[1];
	r_cell[2] = current[2];
	return true;
}

bool build_state(const TerrainChunk *p_chunks, int p_chunk_count, TerrainState &r_state) {
	if (p_chunks == nullptr || p_chunk_count < 0) {
		return false;
	}
	r_state.chunks = p_chunks;
	r_state.chunk_count = p_chunk_count;
	r_state.index.reserve((size_t)p_chunk_count);
	for (int index = 0; index < p_chunk_count; index++) {
		const CellKey key = { p_chunks[index].location[0], p_chunks[index].location[1], p_chunks[index].location[2] };
		r_state.index.emplace(key, index);
	}
	return true;
}

} // namespace

bool terrain_surface_along(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const float p_point[3],
		const float p_normal[3],
		const float p_direction[3],
		int p_depth,
		int32_t r_cell[3],
		bool &r_found) {
	r_found = false;
	r_cell[0] = 0;
	r_cell[1] = 0;
	r_cell[2] = 0;
	if (p_point == nullptr || p_normal == nullptr || p_direction == nullptr) {
		return false;
	}
	TerrainState state;
	if (!build_state(p_chunks, p_chunk_count, state)) {
		return false;
	}
	r_found = walk_one(state, p_point, p_normal, p_direction, p_depth, r_cell);
	return true;
}

bool terrain_surface_along_batch(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const float *p_points,
		int p_point_count,
		const float p_normal[3],
		const float p_direction[3],
		int p_depth,
		uint8_t *r_found,
		int32_t *r_cells) {
	if (p_points == nullptr || p_normal == nullptr || p_direction == nullptr || r_found == nullptr || r_cells == nullptr || p_point_count < 0) {
		return false;
	}
	TerrainState state;
	if (!build_state(p_chunks, p_chunk_count, state)) {
		return false;
	}
	for (int index = 0; index < p_point_count; index++) {
		const float point[3] = {
			p_points[index * 3],
			p_points[index * 3 + 1],
			p_points[index * 3 + 2],
		};
		int32_t cell[3] = { 0, 0, 0 };
		const bool found = walk_one(state, point, p_normal, p_direction, p_depth, cell);
		r_found[index] = found ? 1 : 0;
		r_cells[index * 3] = cell[0];
		r_cells[index * 3 + 1] = cell[1];
		r_cells[index * 3 + 2] = cell[2];
	}
	return true;
}

bool terrain_smooth_fields(
		const int32_t *p_offsets,
		int64_t p_offset_count,
		const double *p_weights,
		const int32_t *p_bases,
		int p_field_count,
		const int32_t *p_selection,
		int64_t p_selection_count,
		int p_slice_axis,
		int p_slice_index,
		int p_slice_count,
		int p_bounded_axes,
		const int32_t p_bounds_min[3],
		const int32_t p_bounds_max[3],
		TerrainCheckpointFn p_cancel,
		void *p_cancel_user,
		std::vector<int32_t> &r_cells,
		std::vector<double> &r_weights,
		std::vector<int32_t> &r_starts,
		std::vector<int32_t> &r_counts,
		bool &r_done) {
	r_cells.clear();
	r_weights.clear();
	r_starts.clear();
	r_counts.clear();
	r_done = false;
	if (p_offsets == nullptr || p_weights == nullptr || p_bases == nullptr || p_field_count < 0 || p_offset_count < 0) {
		return false;
	}
	if (p_selection_count > 0 && p_selection == nullptr) {
		return false;
	}
	if (p_bounded_axes != 0 && (p_bounds_min == nullptr || p_bounds_max == nullptr)) {
		return false;
	}

	std::unordered_map<CellKey, uint8_t, CellKeyHash> selection;
	const bool filtered = p_selection_count > 0;
	if (filtered) {
		selection.reserve((size_t)p_selection_count / 3);
		for (int64_t index = 0; index < p_selection_count; index += 3) {
			selection.emplace(CellKey{ p_selection[index], p_selection[index + 1], p_selection[index + 2] }, 1);
		}
	}

	int64_t completed = 0;
	for (int field = 0; field < p_field_count; field++) {
		const int32_t base[3] = {
			p_bases[field * 3],
			p_bases[field * 3 + 1],
			p_bases[field * 3 + 2],
		};
		const int32_t start = (int32_t)(r_cells.size() / 3);
		for (int64_t index = 0; index < p_offset_count; index++) {
			const double weight = p_weights[index];
			if (!(weight > 0.0)) {
				continue;
			}
			const int32_t cell[3] = {
				base[0] + p_offsets[index * 3],
				base[1] + p_offsets[index * 3 + 1],
				base[2] + p_offsets[index * 3 + 2],
			};
			completed += 1;
			if (completed % 16 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
				return true;
			}
			if (filtered) {
				const CellKey key = { cell[0], cell[1], cell[2] };
				if (selection.find(key) == selection.end()) {
					continue;
				}
			}
			if (p_slice_axis >= 0 && (cell[p_slice_axis] < p_slice_index || cell[p_slice_axis] >= p_slice_index + p_slice_count)) {
				continue;
			}
			bool bounded = false;
			if (p_bounded_axes != 0) {
				for (int axis = 0; axis < 3; axis++) {
					if ((p_bounded_axes & (1 << axis)) != 0 && (cell[axis] < p_bounds_min[axis] || cell[axis] >= p_bounds_max[axis])) {
						bounded = true;
						break;
					}
				}
			}
			if (bounded) {
				continue;
			}
			r_cells.push_back(cell[0]);
			r_cells.push_back(cell[1]);
			r_cells.push_back(cell[2]);
			r_weights.push_back(weight);
		}
		r_starts.push_back(start);
		r_counts.push_back((int32_t)(r_cells.size() / 3) - start);
	}
	r_done = true;
	return true;
}

} // namespace lve

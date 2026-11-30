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

inline int32_t roundi_float(float p_value) {
	return (int32_t)std::round((double)p_value);
}

inline int32_t dominant_axis_float(const float p_vector[3]) {
	int32_t axis = 0;
	double best = std::fabs((double)p_vector[0]);
	if (std::fabs((double)p_vector[1]) > best + 1e-3) {
		axis = 1;
		best = std::fabs((double)p_vector[1]);
	}
	if (std::fabs((double)p_vector[2]) > best + 1e-3) {
		axis = 2;
	}
	return axis;
}

inline void column_key_float(const int32_t p_cell[3], const float p_normal[3], int32_t r_key[3]) {
	const int32_t axis = dominant_axis_float(p_normal);
	const int32_t sign_bit = p_normal[axis] >= 0.0f ? 1 : 0;
	r_key[0] = axis * 2 + sign_bit;
	r_key[1] = p_cell[(axis + 1) % 3];
	r_key[2] = p_cell[(axis + 2) % 3];
}

inline void reflect_cell(const int32_t p_cell[3], int32_t p_mask, const int32_t p_origin_twice[3], int32_t r_cell[3]) {
	for (int axis = 0; axis < 3; axis++) {
		r_cell[axis] = p_cell[axis];
		if ((p_mask & (1 << axis)) != 0) {
			r_cell[axis] = p_origin_twice[axis] - p_cell[axis];
		}
	}
}

struct SampleBuiltRow {
	TerrainSampleRow row;
	bool valid = false;
};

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

bool terrain_sample_map(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const float p_center_point[3],
		const float p_base_tangent_u[3],
		const float p_base_tangent_v[3],
		const float *p_field_centers,
		const float *p_field_origins,
		const float *p_field_normals,
		const float *p_field_tangent_u,
		const float *p_field_tangent_v,
		const float *p_field_directions,
		const int32_t *p_field_masks,
		int p_field_count,
		const int32_t *p_disk_u,
		const int32_t *p_disk_v,
		const double *p_disk_weights,
		int64_t p_disk_count,
		const int32_t *p_known_anchors,
		const int32_t *p_known_surfaces,
		int64_t p_known_count,
		const int32_t *p_known_keys,
		const int32_t *p_known_key_surfaces,
		int64_t p_known_key_count,
		const int32_t *p_base_keys,
		const int32_t *p_base_values,
		int64_t p_base_count,
		const int32_t p_none[3],
		const int32_t p_origin_twice[3],
		int p_floor_axis,
		int p_floor_cell,
		int p_depth,
		TerrainCheckpointFn p_cancel,
		void *p_cancel_user,
		std::vector<TerrainSampleRow> &r_rows,
		std::vector<int32_t> &r_new_bases,
		bool &r_done) {
	r_rows.clear();
	r_new_bases.clear();
	r_done = false;
	if (p_center_point == nullptr || p_base_tangent_u == nullptr || p_base_tangent_v == nullptr ||
			p_field_centers == nullptr || p_field_origins == nullptr || p_field_normals == nullptr ||
			p_field_tangent_u == nullptr || p_field_tangent_v == nullptr || p_field_directions == nullptr ||
			p_field_masks == nullptr || p_disk_u == nullptr || p_disk_v == nullptr || p_disk_weights == nullptr ||
			p_none == nullptr || p_origin_twice == nullptr) {
		return false;
	}
	if (p_field_count < 0 || p_field_count > 64 || p_disk_count < 0 || p_known_count < 0 || p_known_key_count < 0 || p_base_count < 0) {
		return false;
	}

	TerrainState state;
	if (!build_state(p_chunks, p_chunk_count, state)) {
		return false;
	}

	std::unordered_map<CellKey, CellKey, CellKeyHash> known;
	known.reserve((size_t)p_known_count);
	for (int64_t index = 0; index < p_known_count; index++) {
		known.emplace(
				CellKey{ p_known_anchors[index * 3], p_known_anchors[index * 3 + 1], p_known_anchors[index * 3 + 2] },
				CellKey{ p_known_surfaces[index * 3], p_known_surfaces[index * 3 + 1], p_known_surfaces[index * 3 + 2] });
	}
	std::unordered_map<CellKey, CellKey, CellKeyHash> known_keys;
	known_keys.reserve((size_t)p_known_key_count);
	for (int64_t index = 0; index < p_known_key_count; index++) {
		known_keys.emplace(
				CellKey{ p_known_keys[index * 3], p_known_keys[index * 3 + 1], p_known_keys[index * 3 + 2] },
				CellKey{ p_known_key_surfaces[index * 3], p_known_key_surfaces[index * 3 + 1], p_known_key_surfaces[index * 3 + 2] });
	}
	std::unordered_map<CellKey, CellKey, CellKeyHash> bases;
	bases.reserve((size_t)p_base_count);
	for (int64_t index = 0; index < p_base_count; index++) {
		bases.emplace(
				CellKey{ p_base_keys[index * 3], p_base_keys[index * 3 + 1], p_base_keys[index * 3 + 2] },
				CellKey{ p_base_values[index * 3], p_base_values[index * 3 + 1], p_base_values[index * 3 + 2] });
	}

	std::vector<SampleBuiltRow> built;
	std::unordered_map<CellKey, int, CellKeyHash> by_anchor;
	std::unordered_map<CellKey, int, CellKeyHash> claim_owner;
	int64_t completed = 0;

	for (int field = 0; field < p_field_count; field++) {
		const float *center = p_field_centers + field * 3;
		const float *origin = p_field_origins + field * 3;
		const float *normal = p_field_normals + field * 3;
		const float *tangent_u = p_field_tangent_u + field * 3;
		const float *tangent_v = p_field_tangent_v + field * 3;
		const float *direction = p_field_directions + field * 3;
		const int32_t mask = p_field_masks[field];
		for (int64_t index = 0; index < p_disk_count; index++) {
			const double weight = p_disk_weights[index];
			if (!(weight > 0.0)) {
				continue;
			}
			const int32_t u = p_disk_u[index];
			const int32_t v = p_disk_v[index];
			float point[3];
			float base_point[3];
			for (int axis = 0; axis < 3; axis++) {
				point[axis] = (center[axis] + (float)u * tangent_u[axis]) + (float)v * tangent_v[axis];
				base_point[axis] = (p_center_point[axis] + (float)u * p_base_tangent_u[axis]) + (float)v * p_base_tangent_v[axis];
			}
			const int32_t base_cell[3] = {
				roundi_float(base_point[0]),
				roundi_float(base_point[1]),
				roundi_float(base_point[2]),
			};
			int32_t anchor[3];
			reflect_cell(base_cell, mask, p_origin_twice, anchor);
			int32_t seed_base[3] = { base_cell[0], base_cell[1], base_cell[2] };
			if (p_floor_axis >= 0 && p_floor_axis < 3) {
				seed_base[p_floor_axis] = p_floor_cell;
			}
			int32_t seed[3];
			reflect_cell(seed_base, mask, p_origin_twice, seed);
			int32_t base_key[3];
			column_key_float(anchor, normal, base_key);

			const CellKey anchor_key = { anchor[0], anchor[1], anchor[2] };
			const CellKey base_key_key = { base_key[0], base_key[1], base_key[2] };
			bool tracked = known.find(anchor_key) != known.end() || known_keys.find(base_key_key) != known_keys.end();

			int32_t surface[3] = { p_none[0], p_none[1], p_none[2] };
			const auto known_anchor = known.find(anchor_key);
			if (known_anchor != known.end()) {
				surface[0] = known_anchor->second.x;
				surface[1] = known_anchor->second.y;
				surface[2] = known_anchor->second.z;
			} else {
				const auto known_key = known_keys.find(base_key_key);
				if (known_key != known_keys.end()) {
					surface[0] = known_key->second.x;
					surface[1] = known_key->second.y;
					surface[2] = known_key->second.z;
				} else {
					int32_t walked[3] = { 0, 0, 0 };
					if (walk_one(state, point, normal, direction, p_depth, walked)) {
						surface[0] = walked[0];
						surface[1] = walked[1];
						surface[2] = walked[2];
					}
				}
			}
			completed += 1;
			if (completed % 16 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
				return true;
			}

			bool has_surface = !(surface[0] == p_none[0] && surface[1] == p_none[1] && surface[2] == p_none[2]);
			if (has_surface && !tracked) {
				int32_t next[3];
				next_cell(surface, normal, point, next);
				if (occupied_at(state, next)) {
					has_surface = false;
					surface[0] = p_none[0];
					surface[1] = p_none[1];
					surface[2] = p_none[2];
				}
			}

			int32_t base_value[3];
			const auto base_found = bases.find(base_key_key);
			if (base_found != bases.end()) {
				base_value[0] = base_found->second.x;
				base_value[1] = base_found->second.y;
				base_value[2] = base_found->second.z;
			} else {
				base_value[0] = surface[0];
				base_value[1] = surface[1];
				base_value[2] = surface[2];
				bases.emplace(base_key_key, CellKey{ base_value[0], base_value[1], base_value[2] });
				r_new_bases.push_back(base_key[0]);
				r_new_bases.push_back(base_key[1]);
				r_new_bases.push_back(base_key[2]);
				r_new_bases.push_back(base_value[0]);
				r_new_bases.push_back(base_value[1]);
				r_new_bases.push_back(base_value[2]);
			}

			TerrainSampleRow row;
			row.anchor[0] = anchor[0];
			row.anchor[1] = anchor[1];
			row.anchor[2] = anchor[2];
			row.surface[0] = surface[0];
			row.surface[1] = surface[1];
			row.surface[2] = surface[2];
			row.base_surface[0] = base_value[0];
			row.base_surface[1] = base_value[1];
			row.base_surface[2] = base_value[2];
			row.seed[0] = seed[0];
			row.seed[1] = seed[1];
			row.seed[2] = seed[2];
			row.base_key[0] = base_key[0];
			row.base_key[1] = base_key[1];
			row.base_key[2] = base_key[2];
			row.claim[0] = has_surface ? surface[0] : anchor[0];
			row.claim[1] = has_surface ? surface[1] : anchor[1];
			row.claim[2] = has_surface ? surface[2] : anchor[2];
			row.point[0] = point[0];
			row.point[1] = point[1];
			row.point[2] = point[2];
			row.normal[0] = normal[0];
			row.normal[1] = normal[1];
			row.normal[2] = normal[2];
			row.plane_origin[0] = origin[0];
			row.plane_origin[1] = origin[1];
			row.plane_origin[2] = origin[2];
			row.weight = weight;
			row.tracked = tracked;

			const CellKey claim_key = { row.claim[0], row.claim[1], row.claim[2] };
			const auto claim_found = claim_owner.find(claim_key);
			if (claim_found != claim_owner.end()) {
				const int owner = claim_found->second;
				if (built[(size_t)owner].row.weight >= weight) {
					continue;
				}
				const CellKey owner_anchor = {
					built[(size_t)owner].row.anchor[0],
					built[(size_t)owner].row.anchor[1],
					built[(size_t)owner].row.anchor[2],
				};
				claim_owner.erase(claim_key);
				built[(size_t)owner].valid = false;
				by_anchor.erase(owner_anchor);
			}
			const auto anchor_found = by_anchor.find(anchor_key);
			int target = 0;
			if (anchor_found != by_anchor.end()) {
				target = anchor_found->second;
				const CellKey previous_claim = {
					built[(size_t)target].row.claim[0],
					built[(size_t)target].row.claim[1],
					built[(size_t)target].row.claim[2],
				};
				claim_owner.erase(previous_claim);
				built[(size_t)target].row = row;
				built[(size_t)target].valid = true;
			} else {
				target = (int)built.size();
				SampleBuiltRow entry;
				entry.row = row;
				entry.valid = true;
				built.push_back(entry);
				by_anchor.emplace(anchor_key, target);
			}
			claim_owner[claim_key] = target;
		}
	}

	for (size_t index = 0; index < built.size(); index++) {
		if (built[index].valid) {
			r_rows.push_back(built[index].row);
		}
	}
	r_done = true;
	return true;
}

bool terrain_collect_steps(
		const int32_t *p_anchors,
		const int32_t *p_surfaces,
		const float *p_points,
		const float *p_normals,
		const float *p_planes,
		const int32_t *p_seeds,
		const double *p_weights,
		int64_t p_count,
		bool p_group_by_column,
		int p_strength,
		const int32_t p_none[3],
		std::vector<TerrainStepRow> &r_rows) {
	r_rows.clear();
	if (p_count < 0) {
		return false;
	}
	if (p_count == 0) {
		return true;
	}
	if (p_anchors == nullptr || p_surfaces == nullptr || p_points == nullptr || p_normals == nullptr ||
			p_planes == nullptr || p_seeds == nullptr || p_weights == nullptr || p_none == nullptr) {
		return false;
	}

	std::vector<TerrainStepRow> rows;
	std::vector<double> best;
	std::unordered_map<CellKey, int, CellKeyHash> by_key;
	rows.reserve((size_t)p_count);
	best.reserve((size_t)p_count);
	by_key.reserve((size_t)p_count);

	for (int64_t index = 0; index < p_count; index++) {
		TerrainStepRow row;
		for (int axis = 0; axis < 3; axis++) {
			row.anchor[axis] = p_anchors[index * 3 + axis];
			row.surface[axis] = p_surfaces[index * 3 + axis];
			row.seed[axis] = p_seeds[index * 3 + axis];
			row.point[axis] = p_points[index * 3 + axis];
			row.normal[axis] = p_normals[index * 3 + axis];
			row.plane_origin[axis] = p_planes[index * 3 + axis];
		}
		if (p_group_by_column) {
			int32_t cell[3] = { row.surface[0], row.surface[1], row.surface[2] };
			if (cell[0] == p_none[0] && cell[1] == p_none[1] && cell[2] == p_none[2]) {
				for (int axis = 0; axis < 3; axis++) {
					cell[axis] = roundi_float(row.point[axis] - row.normal[axis] * 0.5f);
				}
			}
			column_key_float(cell, row.normal, row.key);
		} else {
			row.key[0] = row.anchor[0];
			row.key[1] = row.anchor[1];
			row.key[2] = row.anchor[2];
		}
		const CellKey key = { row.key[0], row.key[1], row.key[2] };
		const double weight = p_weights[index];
		const auto found = by_key.find(key);
		if (found == by_key.end()) {
			by_key.emplace(key, (int)rows.size());
			rows.push_back(row);
			best.push_back(weight);
		} else if (weight > best[(size_t)found->second]) {
			best[(size_t)found->second] = weight;
		}
	}

	r_rows.reserve(rows.size());
	for (size_t index = 0; index < rows.size(); index++) {
		const int32_t steps = (int32_t)std::round((double)p_strength * best[index]);
		if (steps <= 0) {
			continue;
		}
		rows[index].steps = steps;
		r_rows.push_back(rows[index]);
	}
	return true;
}

bool terrain_build_steps(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const int32_t *p_anchors,
		const int32_t *p_surfaces,
		const int32_t *p_seeds,
		const float *p_normals,
		const int32_t *p_steps,
		int p_count,
		const int32_t *p_selection,
		int64_t p_selection_count,
		int p_slice_axis,
		int p_slice_index,
		int p_slice_count,
		int p_bounded_axes,
		const int32_t p_bounds_min[3],
		const int32_t p_bounds_max[3],
		bool p_add,
		const int32_t p_none[3],
		TerrainCheckpointFn p_cancel,
		void *p_cancel_user,
		std::vector<TerrainBuildWrite> &r_writes,
		std::vector<TerrainBuildResult> &r_results,
		bool &r_done) {
	r_writes.clear();
	r_results.clear();
	r_done = false;
	if (p_count < 0) {
		return false;
	}
	if (p_count == 0) {
		r_done = true;
		return true;
	}
	if (p_anchors == nullptr || p_surfaces == nullptr || p_seeds == nullptr || p_normals == nullptr || p_steps == nullptr || p_none == nullptr) {
		return false;
	}
	if (p_selection_count > 0 && p_selection == nullptr) {
		return false;
	}
	if (p_bounded_axes != 0 && (p_bounds_min == nullptr || p_bounds_max == nullptr)) {
		return false;
	}

	TerrainState state;
	if (!build_state(p_chunks, p_chunk_count, state)) {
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
	std::unordered_map<CellKey, uint8_t, CellKeyHash> overlay;
	overlay.reserve((size_t)p_count);

	const auto allows_selection = [&](const int32_t p_cell[3]) -> bool {
		if (!filtered) {
			return true;
		}
		return selection.find(CellKey{ p_cell[0], p_cell[1], p_cell[2] }) != selection.end();
	};
	const auto allows_context = [&](const int32_t p_cell[3]) -> bool {
		if (p_slice_axis >= 0 && (p_cell[p_slice_axis] < p_slice_index || p_cell[p_slice_axis] >= p_slice_index + p_slice_count)) {
			return false;
		}
		if (p_bounded_axes != 0) {
			for (int axis = 0; axis < 3; axis++) {
				if ((p_bounded_axes & (1 << axis)) != 0 && (p_cell[axis] < p_bounds_min[axis] || p_cell[axis] >= p_bounds_max[axis])) {
					return false;
				}
			}
		}
		return allows_selection(p_cell);
	};
	const auto occupied = [&](const int32_t p_cell[3]) -> bool {
		const CellKey key = { p_cell[0], p_cell[1], p_cell[2] };
		const auto found = overlay.find(key);
		if (found != overlay.end()) {
			return found->second != 0;
		}
		return occupied_at(state, p_cell);
	};
	const auto is_none = [&](const int32_t p_cell[3]) -> bool {
		return p_cell[0] == p_none[0] && p_cell[1] == p_none[1] && p_cell[2] == p_none[2];
	};
	const auto dominant_step_cell = [&](const int32_t p_surface[3], const float p_normal[3], int p_direction, int32_t r_cell[3]) {
		const int32_t axis = dominant_axis_float(p_normal);
		int32_t sign = p_normal[axis] >= 0.0f ? 1 : -1;
		if (p_direction < 0) {
			sign = -sign;
		}
		for (int index = 0; index < 3; index++) {
			r_cell[index] = p_surface[index];
		}
		r_cell[axis] += sign;
	};

	int64_t completed = 0;
	r_results.reserve((size_t)p_count);
	for (int index = 0; index < p_count; index++) {
		int32_t surface[3] = {
			p_surfaces[index * 3],
			p_surfaces[index * 3 + 1],
			p_surfaces[index * 3 + 2],
		};
		const int32_t seed[3] = {
			p_seeds[index * 3],
			p_seeds[index * 3 + 1],
			p_seeds[index * 3 + 2],
		};
		const float normal[3] = {
			p_normals[index * 3],
			p_normals[index * 3 + 1],
			p_normals[index * 3 + 2],
		};
		const int32_t step_count = p_steps[index];
		for (int32_t step_index = 0; step_index < step_count; step_index++) {
			int32_t cell[3] = { 0, 0, 0 };
			bool add = true;
			bool wrote = false;
			bool stop = false;
			if (is_none(surface)) {
				if (!p_add || occupied(seed) || !allows_selection(seed) || !allows_context(seed)) {
					stop = true;
				} else {
					cell[0] = seed[0];
					cell[1] = seed[1];
					cell[2] = seed[2];
					wrote = true;
					surface[0] = seed[0];
					surface[1] = seed[1];
					surface[2] = seed[2];
				}
			} else if (p_add) {
				int32_t destination[3];
				dominant_step_cell(surface, normal, 1, destination);
				if (occupied(destination) || !allows_selection(destination) || !allows_context(destination)) {
					stop = true;
				} else {
					cell[0] = destination[0];
					cell[1] = destination[1];
					cell[2] = destination[2];
					wrote = true;
					surface[0] = destination[0];
					surface[1] = destination[1];
					surface[2] = destination[2];
				}
			} else if (!allows_selection(surface) || !allows_context(surface)) {
				stop = true;
			} else {
				int32_t inward[3];
				dominant_step_cell(surface, normal, -1, inward);
				const bool inward_occupied = occupied(inward);
				if (inward_occupied && !allows_context(inward)) {
					surface[0] = p_none[0];
					surface[1] = p_none[1];
					surface[2] = p_none[2];
				} else {
					cell[0] = surface[0];
					cell[1] = surface[1];
					cell[2] = surface[2];
					add = false;
					wrote = true;
					if (inward_occupied) {
						surface[0] = inward[0];
						surface[1] = inward[1];
						surface[2] = inward[2];
					} else {
						surface[0] = p_none[0];
						surface[1] = p_none[1];
						surface[2] = p_none[2];
					}
				}
			}
			if (stop) {
				break;
			}
			if (wrote) {
				const CellKey key = { cell[0], cell[1], cell[2] };
				overlay[key] = add ? 1 : 0;
				TerrainBuildWrite write;
				write.cell[0] = cell[0];
				write.cell[1] = cell[1];
				write.cell[2] = cell[2];
				write.add = add;
				r_writes.push_back(write);
			}
			completed += 1;
			if (completed % 512 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
				return true;
			}
		}
		TerrainBuildResult row;
		for (int axis = 0; axis < 3; axis++) {
			row.surface[axis] = surface[axis];
		}
		int32_t key[3];
		column_key_float(p_anchors + index * 3, normal, key);
		for (int axis = 0; axis < 3; axis++) {
			row.key[axis] = key[axis];
		}
		r_results.push_back(row);
	}
	r_done = true;
	return true;
}

} // namespace lve

#include "pick.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <unordered_map>

namespace lve {

namespace {

constexpr int32_t PICK_CHUNK = 16;
constexpr int32_t PICK_CHUNK_SHIFT = 4;

struct LocationKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const LocationKey &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct LocationKeyHash {
	size_t operator()(const LocationKey &p_key) const {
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
		return p_cell >> PICK_CHUNK_SHIFT;
	}
	return -(((-p_cell) + (PICK_CHUNK - 1)) >> PICK_CHUNK_SHIFT);
}

bool grid_has(const std::unordered_map<LocationKey, int, LocationKeyHash> &p_chunk_index, const PickChunk *p_chunks,
		const int32_t p_cell[3]) {
	const int32_t chunk_x = chunk_coordinate(p_cell[0]);
	const int32_t chunk_y = chunk_coordinate(p_cell[1]);
	const int32_t chunk_z = chunk_coordinate(p_cell[2]);
	const LocationKey key = { chunk_x, chunk_y, chunk_z };
	const auto found = p_chunk_index.find(key);
	if (found == p_chunk_index.end()) {
		return false;
	}
	const PickChunk &chunk = p_chunks[found->second];
	const int32_t local_x = p_cell[0] - chunk_x * PICK_CHUNK;
	const int32_t local_y = p_cell[1] - chunk_y * PICK_CHUNK;
	const int32_t local_z = p_cell[2] - chunk_z * PICK_CHUNK;
	const int32_t slot = local_x + PICK_CHUNK * (local_y + PICK_CHUNK * local_z);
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

} // namespace

bool ray_voxel(
		const float p_origin[3],
		const float p_direction[3],
		const float p_bounds_position[3],
		const float p_bounds_end[3],
		const PickChunk *p_chunks,
		int p_chunk_count,
		int p_slice_axis,
		int p_slice_first,
		int p_slice_count,
		PickHit &r_out) {
	r_out = PickHit();
	if (p_origin == nullptr || p_direction == nullptr || p_bounds_position == nullptr || p_bounds_end == nullptr) {
		return false;
	}

	const double infinity = std::numeric_limits<double>::infinity();

	float shifted_origin[3];
	float lo[3];
	float hi[3];
	for (int axis = 0; axis < 3; axis++) {
		shifted_origin[axis] = p_origin[axis] + 0.5f;
		lo[axis] = p_bounds_position[axis] + 0.5f;
		hi[axis] = p_bounds_end[axis] + 0.5f;
	}

	double t_enter = -infinity;
	double t_exit = infinity;
	for (int axis = 0; axis < 3; axis++) {
		const double direction = (double)p_direction[axis];
		if (direction == 0.0) {
			if ((double)shifted_origin[axis] < (double)lo[axis] || (double)shifted_origin[axis] > (double)hi[axis]) {
				return false;
			}
			continue;
		}
		double near_t = ((double)lo[axis] - (double)shifted_origin[axis]) / direction;
		double far_t = ((double)hi[axis] - (double)shifted_origin[axis]) / direction;
		if (near_t > far_t) {
			const double swap = near_t;
			near_t = far_t;
			far_t = swap;
		}
		t_enter = std::max(t_enter, near_t);
		t_exit = std::min(t_exit, far_t);
	}
	if (t_enter > t_exit || t_exit <= 0.0) {
		return false;
	}

	int32_t step[3];
	for (int axis = 0; axis < 3; axis++) {
		step[axis] = p_direction[axis] > 0.0f ? 1 : -1;
	}
	int32_t cell_min[3];
	int32_t cell_max[3];
	int32_t cell[3];
	for (int axis = 0; axis < 3; axis++) {
		cell_min[axis] = (int32_t)std::floor((double)lo[axis]);
		cell_max[axis] = (int32_t)std::floor((double)hi[axis]) - 1;
		cell[axis] = (int32_t)std::floor((double)shifted_origin[axis]);
	}
	double t = 0.0;
	int32_t entry[3] = { 0, 0, 0 };
	if (t_enter > 0.0) {
		t = t_enter;
		float point[3];
		for (int axis = 0; axis < 3; axis++) {
			point[axis] = shifted_origin[axis] + p_direction[axis] * (float)t_enter;
			if (p_direction[axis] < 0.0f) {
				cell[axis] = (int32_t)std::ceil((double)point[axis]) - 1;
			} else {
				cell[axis] = (int32_t)std::floor((double)point[axis]);
			}
			if (cell[axis] < cell_min[axis]) {
				cell[axis] = cell_min[axis];
			} else if (cell[axis] > cell_max[axis]) {
				cell[axis] = cell_max[axis];
			}
		}
		int entry_axis = -1;
		double nearest = -infinity;
		for (int axis = 0; axis < 3; axis++) {
			const double direction = (double)p_direction[axis];
			if (direction == 0.0) {
				continue;
			}
			const double near_t = direction > 0.0
					? ((double)lo[axis] - (double)shifted_origin[axis]) / direction
					: ((double)hi[axis] - (double)shifted_origin[axis]) / direction;
			if (near_t > nearest) {
				nearest = near_t;
				entry_axis = axis;
			}
		}
		if (entry_axis >= 0) {
			entry[entry_axis] = -step[entry_axis];
		}
	}

	double t_max[3] = { infinity, infinity, infinity };
	double t_delta[3] = { infinity, infinity, infinity };
	for (int axis = 0; axis < 3; axis++) {
		const double direction = (double)p_direction[axis];
		if (direction == 0.0) {
			continue;
		}
		t_delta[axis] = std::fabs(1.0 / direction);
		const double base = (double)cell[axis] + (step[axis] > 0 ? 1.0 : 0.0);
		t_max[axis] = (base - (double)shifted_origin[axis]) / direction;
	}

	const int32_t extent_x = cell_max[0] - cell_min[0] + 1;
	const int32_t extent_y = cell_max[1] - cell_min[1] + 1;
	const int32_t extent_z = cell_max[2] - cell_min[2] + 1;
	const int32_t max_steps = extent_x + extent_y + extent_z + 2;

	std::unordered_map<LocationKey, int, LocationKeyHash> chunk_index;
	chunk_index.reserve((size_t)p_chunk_count);
	for (int index = 0; index < p_chunk_count; index++) {
		const LocationKey key = { p_chunks[index].location[0], p_chunks[index].location[1], p_chunks[index].location[2] };
		chunk_index.emplace(key, index);
	}

	for (int32_t index = 0; index < max_steps; index++) {
		const bool in_slice = p_slice_axis < 0 ||
				(p_slice_axis < 3 && cell[p_slice_axis] >= p_slice_first && cell[p_slice_axis] < p_slice_first + p_slice_count);
		if (in_slice && grid_has(chunk_index, p_chunks, cell)) {
			r_out.hit = true;
			for (int axis = 0; axis < 3; axis++) {
				r_out.cell[axis] = cell[axis];
				r_out.entry[axis] = entry[axis];
			}
			return true;
		}
		if (t_max[0] < t_max[1] && t_max[0] < t_max[2]) {
			cell[0] += step[0];
			entry[0] = -step[0];
			entry[1] = 0;
			entry[2] = 0;
			t = t_max[0];
			t_max[0] += t_delta[0];
		} else if (t_max[1] < t_max[2]) {
			cell[1] += step[1];
			entry[0] = 0;
			entry[1] = -step[1];
			entry[2] = 0;
			t = t_max[1];
			t_max[1] += t_delta[1];
		} else {
			cell[2] += step[2];
			entry[0] = 0;
			entry[1] = 0;
			entry[2] = -step[2];
			t = t_max[2];
			t_max[2] += t_delta[2];
		}
		if (t > t_exit) {
			break;
		}
	}
	return false;
}

} // namespace lve

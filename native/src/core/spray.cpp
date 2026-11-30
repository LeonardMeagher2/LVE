#include "spray.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace lve {

namespace {

inline int32_t first_offset(int32_t p_size) {
	return -(p_size >> 1);
}

// Matches the arithmetic shift that GDScript applies to a negative cell.
inline int32_t chunk_coordinate(int32_t p_cell) {
	if (p_cell >= 0) {
		return p_cell >> 4;
	}
	return -(((-p_cell) + (SPRAY_CHUNK - 1)) >> 4);
}

inline int32_t clamp_int(int32_t p_value, int32_t p_low, int32_t p_high) {
	if (p_value < p_low) {
		return p_low;
	}
	if (p_value > p_high) {
		return p_high;
	}
	return p_value;
}

inline int32_t isqrt_exact(int32_t p_value) {
	int32_t limit = (int32_t)std::sqrt((double)p_value);
	while ((int64_t)(limit + 1) * (limit + 1) <= p_value) {
		limit += 1;
	}
	while ((int64_t)limit * limit > p_value) {
		limit -= 1;
	}
	return limit;
}

bool sphere_x_span_relative(int32_t p_size, int32_t p_dy, int32_t p_dz, int32_t &r_low, int32_t &r_high) {
	const int32_t even = (p_size % 2 == 0) ? 1 : 0;
	const int32_t u = 2 * p_dy + even;
	const int32_t v = 2 * p_dz + even;
	const int32_t rest = p_size * p_size - u * u - v * v;
	if (rest < 0) {
		return false;
	}
	const int32_t limit = isqrt_exact(rest);
	int32_t low = 0;
	int32_t high = 0;
	if (even == 0) {
		low = -2 * (limit / 2);
		high = 2 * (limit / 2);
	} else {
		if (limit < 1) {
			return false;
		}
		const int32_t odd = 2 * ((limit - 1) / 2) + 1;
		low = -odd;
		high = odd;
	}
	r_low = (low - even) / 2;
	r_high = (high - even) / 2;
	return true;
}

bool chunk_intersects(const int32_t p_center[3], int32_t p_size, const int32_t p_origin[3]) {
	const int32_t high[3] = { p_origin[0] + SPRAY_CHUNK - 1, p_origin[1] + SPRAY_CHUNK - 1, p_origin[2] + SPRAY_CHUNK - 1 };
	const int32_t even = (p_size % 2 == 0) ? 1 : 0;
	const int32_t u = 2 * (clamp_int(p_center[0], p_origin[0], high[0]) - p_center[0]) + even;
	const int32_t v = 2 * (clamp_int(p_center[1], p_origin[1], high[1]) - p_center[1]) + even;
	const int32_t w = 2 * (clamp_int(p_center[2], p_origin[2], high[2]) - p_center[2]) + even;
	return u * u + v * v + w * w <= p_size * p_size;
}

inline uint32_t span_mask(int32_t p_low, int32_t p_high) {
	const int32_t width = p_high - p_low + 1;
	return (uint32_t)((1u << width) - 1u) << p_low;
}

inline const int32_t *row_masks_at(const int32_t *const *p_masks, const int64_t *p_sizes, int64_t p_index) {
	if (p_sizes[p_index] != SPRAY_ROW_COUNT) {
		return nullptr;
	}
	return p_masks[p_index];
}

inline uint32_t read_row(const int32_t *p_masks, int32_t p_row) {
	return p_masks == nullptr ? 0u : (uint32_t)p_masks[p_row];
}

} // namespace

bool spray_candidates(
		const int32_t p_center[3],
		int p_size,
		const int32_t p_min_chunk[3],
		const int32_t p_max_chunk[3],
		const int32_t *const *p_row_masks,
		const int64_t *p_row_sizes,
		const int32_t *const *p_selection_masks,
		const int64_t *p_selection_sizes,
		bool p_use_selection,
		SprayCancelFn p_cancel,
		void *p_cancel_user,
		std::vector<int32_t> &r_cells,
		SprayStats &r_stats,
		bool &r_done) {
	r_cells.clear();
	r_stats = SprayStats();
	r_done = false;
	if (p_size < 1 || p_size > 64 || p_center == nullptr || p_min_chunk == nullptr || p_max_chunk == nullptr) {
		return false;
	}
	for (int axis = 0; axis < 3; axis++) {
		if (p_max_chunk[axis] < p_min_chunk[axis]) {
			return false;
		}
	}

	const int32_t nx = p_max_chunk[0] - p_min_chunk[0] + 1;
	const int32_t ny = p_max_chunk[1] - p_min_chunk[1] + 1;
	const int32_t nz = p_max_chunk[2] - p_min_chunk[2] + 1;
	const int64_t chunk_count = (int64_t)nx * ny * nz;

	const int32_t first = first_offset(p_size);
	const int32_t last = first + p_size - 1;
	int32_t bounds_min[3];
	int32_t bounds_max[3];
	for (int axis = 0; axis < 3; axis++) {
		bounds_min[axis] = chunk_coordinate(p_center[axis] + first);
		bounds_max[axis] = chunk_coordinate(p_center[axis] + last);
	}

	const auto index_of = [&](int32_t p_x, int32_t p_y, int32_t p_z) -> int64_t {
		return ((int64_t)(p_x - p_min_chunk[0]) * ny + (p_y - p_min_chunk[1])) * nz + (p_z - p_min_chunk[2]);
	};
	const auto neighbour_row_masks = [&](int32_t p_x, int32_t p_y, int32_t p_z) -> const int32_t * {
		const int64_t index = index_of(p_x, p_y, p_z);
		if (index < 0 || index >= chunk_count) {
			return nullptr;
		}
		return row_masks_at(p_row_masks, p_row_sizes, index);
	};

	int64_t completed = 0;
	for (int32_t cx = bounds_min[0]; cx <= bounds_max[0]; cx++) {
		for (int32_t cy = bounds_min[1]; cy <= bounds_max[1]; cy++) {
			for (int32_t cz = bounds_min[2]; cz <= bounds_max[2]; cz++) {
				r_stats.chunks_scanned += 1;
				const int64_t chunk_index = index_of(cx, cy, cz);
				if (chunk_index < 0 || chunk_index >= chunk_count) {
					completed += 1;
					if (completed % 8 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
						return true;
					}
					continue;
				}
				const int32_t *own = row_masks_at(p_row_masks, p_row_sizes, chunk_index);
				const int32_t *selection = nullptr;
				if (p_use_selection) {
					if (p_selection_sizes[chunk_index] != SPRAY_ROW_COUNT) {
						completed += 1;
						if (completed % 8 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
							return true;
						}
						continue;
					}
					selection = p_selection_masks[chunk_index];
				}
				const int32_t origin[3] = { cx * SPRAY_CHUNK, cy * SPRAY_CHUNK, cz * SPRAY_CHUNK };
				if (own == nullptr || !chunk_intersects(p_center, p_size, origin)) {
					completed += 1;
					if (completed % 8 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
						return true;
					}
					continue;
				}

				const int32_t *east = neighbour_row_masks(cx + 1, cy, cz);
				const int32_t *west = neighbour_row_masks(cx - 1, cy, cz);
				const int32_t *north = neighbour_row_masks(cx, cy + 1, cz);
				const int32_t *south = neighbour_row_masks(cx, cy - 1, cz);
				const int32_t *above = neighbour_row_masks(cx, cy, cz + 1);
				const int32_t *below = neighbour_row_masks(cx, cy, cz - 1);

				r_stats.rows_scanned += SPRAY_ROW_COUNT;
				for (int32_t row = 0; row < SPRAY_ROW_COUNT; row++) {
					const uint32_t occupied = (uint32_t)own[row];
					if (occupied == 0) {
						continue;
					}
					const int32_t local_y = row & (SPRAY_CHUNK - 1);
					const int32_t local_z = row >> 4;
					const int32_t world_y = origin[1] + local_y;
					const int32_t world_z = origin[2] + local_z;
					int32_t rel_low = 0;
					int32_t rel_high = -1;
					if (!sphere_x_span_relative(p_size, world_y - p_center[1], world_z - p_center[2], rel_low, rel_high)) {
						continue;
					}
					const int32_t low = (p_center[0] + rel_low > origin[0] ? p_center[0] + rel_low : origin[0]) - origin[0];
					const int32_t high = (p_center[0] + rel_high < origin[0] + SPRAY_CHUNK - 1 ? p_center[0] + rel_high : origin[0] + SPRAY_CHUNK - 1) - origin[0];
					if (low > high) {
						continue;
					}

					uint32_t neighbour_east = occupied >> 1;
					if (east != nullptr) {
						neighbour_east |= ((uint32_t)east[row] & 1u) << (SPRAY_CHUNK - 1);
					}
					uint32_t neighbour_west = (occupied << 1) & 0xFFFFu;
					if (west != nullptr) {
						neighbour_west |= ((uint32_t)west[row] >> (SPRAY_CHUNK - 1)) & 1u;
					}
					uint32_t neighbour_north = 0;
					if (local_y < SPRAY_CHUNK - 1) {
						neighbour_north = (uint32_t)own[row + 1];
					} else if (north != nullptr) {
						neighbour_north = (uint32_t)north[row - (SPRAY_CHUNK - 1)];
					}
					uint32_t neighbour_south = 0;
					if (local_y > 0) {
						neighbour_south = (uint32_t)own[row - 1];
					} else if (south != nullptr) {
						neighbour_south = (uint32_t)south[row + (SPRAY_CHUNK - 1)];
					}
					uint32_t neighbour_above = 0;
					if (local_z < SPRAY_CHUNK - 1) {
						neighbour_above = (uint32_t)own[row + SPRAY_CHUNK];
					} else if (above != nullptr) {
						neighbour_above = (uint32_t)above[row - SPRAY_CHUNK * (SPRAY_CHUNK - 1)];
					}
					uint32_t neighbour_below = 0;
					if (local_z > 0) {
						neighbour_below = (uint32_t)own[row - SPRAY_CHUNK];
					} else if (below != nullptr) {
						neighbour_below = (uint32_t)below[row + SPRAY_CHUNK * (SPRAY_CHUNK - 1)];
					}

					uint32_t bits = occupied & ~(neighbour_east & neighbour_west & neighbour_north & neighbour_south & neighbour_above & neighbour_below);
					if (selection != nullptr) {
						bits &= (uint32_t)selection[row];
					}
					bits &= span_mask(low, high);
					for (int32_t bit = low; bit <= high; bit++) {
						if ((bits & (1u << bit)) == 0) {
							continue;
						}
						r_cells.push_back(origin[0] + bit);
						r_cells.push_back(world_y);
						r_cells.push_back(world_z);
					}
				}

				completed += 1;
				if (completed % 8 == 0 && p_cancel != nullptr && !p_cancel(p_cancel_user, completed)) {
					return true;
				}
			}
		}
	}

	r_stats.total = (int32_t)(r_cells.size() / 3);
	r_done = true;
	return true;
}

} // namespace lve

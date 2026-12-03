#pragma once

#include <cstdint>

namespace lve {

struct PickChunk {
	int32_t location[3] = { 0, 0, 0 };
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	int64_t sparse_size = 0;
	const int32_t *sparse_values = nullptr;
};

struct PickHit {
	bool hit = false;
	int32_t cell[3] = { 0, 0, 0 };
	int32_t entry[3] = { 0, 0, 0 };
};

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
		PickHit &r_out);

} // namespace lve

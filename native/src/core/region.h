#pragma once

#include <cstdint>
#include <vector>

#include "mesh_data.h"

namespace lve {

constexpr int32_t REGION_CHUNK = VOXEL_CHUNK_SIZE;
constexpr int32_t REGION_CHUNK_CELLS = REGION_CHUNK * REGION_CHUNK * REGION_CHUNK;
constexpr int32_t REGION_MATERIAL_STRIDE = VOXEL_MATERIAL_STRIDE;

struct RegionChunk {
	int32_t location[3] = { 0, 0, 0 };
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	const int32_t *sparse_values = nullptr;
	int64_t sparse_size = 0;
	const float *materials = nullptr;
	int64_t materials_size = 0;
};

typedef bool (*RegionCancelFn)(void *p_user, int64_t p_completed);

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
		bool &r_done);

} // namespace lve

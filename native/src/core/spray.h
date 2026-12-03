#pragma once

#include <cstdint>
#include <vector>

#include "mesh_data.h"

namespace lve {

constexpr int32_t SPRAY_CHUNK = VOXEL_CHUNK_SIZE;
constexpr int32_t SPRAY_ROW_COUNT = SPRAY_CHUNK * SPRAY_CHUNK;

struct SprayStats {
	int32_t total = 0;
	int32_t chunks_scanned = 0;
	int32_t rows_scanned = 0;
	int32_t selection_checked = 0;
};

typedef bool (*SprayCancelFn)(void *p_user, int64_t p_completed);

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
		bool &r_done);

} // namespace lve

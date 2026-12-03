#pragma once

#include <cstdint>
#include <vector>

namespace lve {

struct OutlineChunk {
	int32_t location[3] = { 0, 0, 0 };
	const int32_t *grids[3] = { nullptr, nullptr, nullptr };
};

typedef bool (*OutlineCancelFn)(void *p_user, int64_t p_completed);

bool build_outline(
		const OutlineChunk *p_chunks,
		int p_chunk_count,
		OutlineCancelFn p_cancel,
		void *p_cancel_user,
		std::vector<float> &r_positions);

} // namespace lve

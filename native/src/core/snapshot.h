#pragma once

#include <cstdint>
#include <vector>

namespace lve {

struct ChunkView {
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	int64_t sparse_size = 0;
	const int32_t *sparse_values = nullptr;
	const float *materials = nullptr;
	int64_t materials_size = 0;
	bool present = false;
};

struct SnapshotResult {
	std::vector<float> colors;
	std::vector<int32_t> ids;
	std::vector<float> materials;
	int32_t occupied_planes[3] = { 0, 0, 0 };
	int64_t chunks_read = 0;
	int64_t cells_read = 0;
	int64_t decodes = 0;
};

void build_snapshot(
		const int32_t *p_offsets,
		int p_neighbor_count,
		const ChunkView *p_chunks,
		const int32_t p_origin_chunk[3],
		int p_slice_axis,
		int p_slice_index,
		int p_slice_count,
		SnapshotResult &r_out);

} // namespace lve

#pragma once

#include <cstdint>
#include <vector>

namespace lve {

constexpr int32_t TERRAIN_CHUNK = 16;
constexpr int32_t TERRAIN_CHUNK_CELLS = TERRAIN_CHUNK * TERRAIN_CHUNK * TERRAIN_CHUNK;

struct TerrainChunk {
	int32_t location[3] = { 0, 0, 0 };
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	const int32_t *sparse_values = nullptr;
	int64_t sparse_size = 0;
};

typedef bool (*TerrainCheckpointFn)(void *p_user, int64_t p_completed);

bool terrain_surface_along(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const float p_point[3],
		const float p_normal[3],
		const float p_direction[3],
		int p_depth,
		int32_t r_cell[3],
		bool &r_found);

bool terrain_surface_along_batch(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const float *p_points,
		int p_point_count,
		const float p_normal[3],
		const float p_direction[3],
		int p_depth,
		uint8_t *r_found,
		int32_t *r_cells);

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
		bool &r_done);

} // namespace lve

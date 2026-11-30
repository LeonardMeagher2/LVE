#pragma once

#include <cstdint>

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

} // namespace lve

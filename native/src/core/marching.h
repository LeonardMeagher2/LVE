#pragma once

#include "mesh_data.h"

#include <cstdint>
#include <vector>

namespace lve {

constexpr int MARCH_SAMPLE_PADDING = 3;
constexpr int MARCH_SAMPLE_SIZE = VOXEL_CHUNK_SIZE + MARCH_SAMPLE_PADDING * 2;
constexpr int MARCH_SAMPLE_CELLS = MARCH_SAMPLE_SIZE * MARCH_SAMPLE_SIZE * MARCH_SAMPLE_SIZE;
constexpr int MARCH_PRESENT_COUNT = 27;

struct MarchingOutput {
	std::vector<float> positions;
	std::vector<float> normals;
	std::vector<float> colors;
	std::vector<int32_t> indices;
	std::vector<int32_t> vertex_materials;
	std::vector<float> material_table;
	std::vector<int64_t> dissolve_edges;
};

void build_marching(
		const uint8_t *p_occupancy,
		const int32_t *p_material_ids,
		const float *p_materials,
		int p_material_stride,
		int p_material_count,
		const uint8_t *p_present,
		bool p_smooth_normals,
		bool p_merge_coplanar,
		bool p_dissolve_limited,
		int p_dissolve_link_limit,
		bool p_skip_normals,
		bool p_collect_dissolve_edges,
		MarchingOutput &r_out);

} // namespace lve

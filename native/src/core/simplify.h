#pragma once

#include <cstdint>
#include <vector>

namespace lve {

struct SimplifyMesh {
	std::vector<float> positions;
	std::vector<float> normals;
	std::vector<float> colors;
	std::vector<int32_t> materials;
	std::vector<int32_t> indices;
};

bool dissolve_collinear(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		int p_iterations,
		double p_crease_cosine,
		SimplifyMesh &r_out);

bool dissolve_coplanar(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		double p_cosine,
		int p_iterations,
		SimplifyMesh &r_out);

bool merge_planar_regions(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		double p_cosine,
		double p_plane_limit,
		SimplifyMesh &r_out);

bool dissolve_surface(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		int p_link_limit,
		double p_crease_cosine,
		double p_normal_cosine,
		SimplifyMesh &r_out);

} // namespace lve

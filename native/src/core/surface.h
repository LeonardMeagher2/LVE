#pragma once

#include <cstdint>
#include <vector>

#include "planar.h"

namespace lve {

struct SurfaceGroupRecord {
	int32_t axis = 0;
	int32_t sign = 1;
	int32_t depth2 = 0;
	int32_t patch = 0;
};

struct SurfacePolygonRecord {
	int32_t group = 0;
	int32_t point_offset = 0;
	int32_t point_count = 0;
	int32_t index_offset = 0;
	int32_t index_count = 0;
};

struct SurfacePlan {
	std::vector<SurfaceGroupRecord> groups;
	std::vector<SurfacePolygonRecord> polygons;
	std::vector<float> points;
	std::vector<int32_t> indices;
	std::vector<float> patch_materials;
};

bool build_surface_plan(
		const float *p_padded_colors,
		const int32_t *p_padded_ids,
		const float *p_materials,
		int64_t p_material_count,
		const int32_t *p_occupied_planes,
		const int32_t *p_face_ids,
		TriangulateFn p_triangulate,
		SurfacePlan &r_out);

} // namespace lve

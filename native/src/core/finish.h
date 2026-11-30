#pragma once

#include "mesh_data.h"

namespace lve {

struct FinishGroup {
	int axis = 0;
	int sign = 1;
	int depth2 = 0;
	int patch = 0;
};

struct FinishPolygon {
	int group = 0;
	int point_offset = 0;
	int point_count = 0;
	int index_offset = 0;
	int index_count = 0;
};

void finish_surface(
		const FinishGroup *p_groups,
		int p_group_count,
		const FinishPolygon *p_polygons,
		int p_polygon_count,
		const float *p_points,
		const int32_t *p_indices,
		int p_index_count,
		const int32_t *p_corner_ids,
		bool p_corner_mode,
		MeshData &r_out);

void assign_uvs(
		const int32_t *p_patch_ids,
		int64_t p_count,
		const int32_t *p_patch_data,
		int p_patch_count,
		float p_atlas_width,
		float p_atlas_height,
		float *r_out);

} // namespace lve

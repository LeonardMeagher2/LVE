#pragma once

#include "mesh_data.h"

namespace lve {

void build_greedy(
		const float *padded_colors,
		const int32_t *padded_ids,
		const int32_t *occupied_planes,
		const int32_t *face_ids,
		const float *materials,
		const float *transparent_color,
		int material_stride,
		int material_count,
		bool smooth_normals,
		MeshData &out);

} // namespace lve

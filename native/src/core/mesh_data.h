#pragma once

#include <cstdint>
#include <vector>

namespace lve {

constexpr int VOXEL_CHUNK_SIZE = 16;
constexpr int VOXEL_MATERIAL_STRIDE = 9;

struct MeshData {
	std::vector<float> positions;
	std::vector<float> normals;
	std::vector<float> colors;
	std::vector<int32_t> indices;
	std::vector<int32_t> patch_ids;

	void clear() {
		positions.clear();
		normals.clear();
		colors.clear();
		indices.clear();
		patch_ids.clear();
	}
};

} // namespace lve

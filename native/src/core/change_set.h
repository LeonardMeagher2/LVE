#pragma once

#include <cstdint>
#include <vector>

#include "mesh_data.h"

namespace lve {

constexpr int32_t CHANGESET_CHUNK = VOXEL_CHUNK_SIZE;
constexpr int32_t CHANGESET_CELLS = CHANGESET_CHUNK * CHANGESET_CHUNK * CHANGESET_CHUNK;
constexpr int32_t CHANGESET_MATERIAL_STRIDE = VOXEL_MATERIAL_STRIDE;

struct ChangeSetChunk {
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	const int32_t *sparse_values = nullptr;
	int64_t sparse_size = 0;
	const float *materials = nullptr;
	int64_t materials_size = 0;
	int32_t occupied = 0;
	bool shared = false;
	const int32_t *bounds_min = nullptr;
	const int32_t *bounds_max = nullptr;
	bool bounds_dirty = false;
	const int32_t *incoming_slots = nullptr;
	int64_t incoming_count = 0;
	const int32_t *incoming_ids = nullptr;
	const float *set_materials = nullptr;
	int64_t set_materials_size = 0;
	const float *uniform_material = nullptr;
	int64_t uniform_size = 0;
};

struct ChangeSetResult {
	bool bulk = false;
	int32_t occupied = 0;
	int32_t changed = 0;
	int32_t face_bits = 0;
	int32_t occupancy_increments = 0;
	bool bounds_hit = false;
	bool has_extent = false;
	int32_t changed_min[3] = { 0, 0, 0 };
	int32_t changed_max[3] = { 0, 0, 0 };
	bool shared = false;
	bool dense = false;
	std::vector<int32_t> grid;
	std::vector<int32_t> sparse_slots;
	std::vector<int32_t> sparse_values;
	std::vector<float> materials;
};

bool apply_change_set(const ChangeSetChunk &p_chunk, ChangeSetResult &r_result);

} // namespace lve

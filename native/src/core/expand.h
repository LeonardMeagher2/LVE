#pragma once

#include <cstdint>
#include <vector>

#include "mesh_data.h"

namespace lve {

constexpr int32_t EXPAND_CHUNK = VOXEL_CHUNK_SIZE;
constexpr int32_t EXPAND_CHUNK_CELLS = EXPAND_CHUNK * EXPAND_CHUNK * EXPAND_CHUNK;

struct ExpandChunk {
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	const int32_t *sparse_values = nullptr;
	int64_t sparse_size = 0;
};

struct ExpandInput {
	const int32_t *offsets = nullptr;
	int64_t offset_count = 0;
	const int32_t *centers = nullptr;
	int64_t center_count = 0;
	const int32_t *offset_ids = nullptr;
	int32_t uniform_id = 0;
	bool existing_only = false;
	const int32_t *locations = nullptr;
	int64_t chunk_count = 0;
	const ExpandChunk *chunks = nullptr;
	bool (*cancel)(void *, int64_t) = nullptr;
	void *cancel_user = nullptr;
};

struct ExpandOutput {
	bool canceled = false;
	int64_t cell_count = 0;
	std::vector<int32_t> locations;
	std::vector<std::vector<int32_t>> slots;
	std::vector<std::vector<int32_t>> ids;
};

bool expand_offsets(const ExpandInput &p_input, ExpandOutput &r_output);

} // namespace lve

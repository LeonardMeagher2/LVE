#pragma once

#include <cstdint>
#include <vector>

#include "mesh_data.h"

namespace lve {

constexpr int32_t TERRAIN_CHUNK = VOXEL_CHUNK_SIZE;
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

struct TerrainSampleRow {
	int32_t anchor[3] = { 0, 0, 0 };
	int32_t surface[3] = { 0, 0, 0 };
	int32_t base_surface[3] = { 0, 0, 0 };
	int32_t seed[3] = { 0, 0, 0 };
	int32_t claim[3] = { 0, 0, 0 };
	int32_t base_key[3] = { 0, 0, 0 };
	float point[3] = { 0.0f, 0.0f, 0.0f };
	float normal[3] = { 0.0f, 0.0f, 0.0f };
	float plane_origin[3] = { 0.0f, 0.0f, 0.0f };
	double weight = 0.0;
	bool tracked = false;
};

constexpr int64_t TERRAIN_FIELD_STRIDE = 18;
constexpr int64_t TERRAIN_SAMPLE_GROUP_STRIDE = 6;

struct TerrainSampleArgs {
	const TerrainChunk *chunks = nullptr;
	int chunk_count = 0;
	const float *center_point = nullptr;
	const float *base_tangent_u = nullptr;
	const float *base_tangent_v = nullptr;
	const float *fields = nullptr;
	const int32_t *field_masks = nullptr;
	int field_count = 0;
	const int32_t *disk_u = nullptr;
	const int32_t *disk_v = nullptr;
	const double *disk_weights = nullptr;
	int64_t disk_count = 0;
	const int32_t *known = nullptr;
	int64_t known_count = 0;
	const int32_t *known_keys = nullptr;
	int64_t known_key_count = 0;
	const int32_t *bases = nullptr;
	int64_t base_count = 0;
	const int32_t *none_cell = nullptr;
	const int32_t *origin_twice = nullptr;
	int floor_axis = -1;
	int floor_cell = 0;
	int depth = 0;
	TerrainCheckpointFn cancel = nullptr;
	void *cancel_user = nullptr;
	std::vector<TerrainSampleRow> *rows = nullptr;
	std::vector<int32_t> *new_bases = nullptr;
	bool *done = nullptr;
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

bool terrain_sample_map(const TerrainSampleArgs &p_args);

struct TerrainStepRow {
	int32_t anchor[3] = { 0, 0, 0 };
	int32_t key[3] = { 0, 0, 0 };
	int32_t surface[3] = { 0, 0, 0 };
	int32_t seed[3] = { 0, 0, 0 };
	float point[3] = { 0.0f, 0.0f, 0.0f };
	float normal[3] = { 0.0f, 0.0f, 0.0f };
	float plane_origin[3] = { 0.0f, 0.0f, 0.0f };
	int32_t steps = 0;
};

struct TerrainBuildWrite {
	int32_t cell[3] = { 0, 0, 0 };
	bool add = true;
};

struct TerrainBuildResult {
	int32_t surface[3] = { 0, 0, 0 };
	int32_t key[3] = { 0, 0, 0 };
};

bool terrain_build_steps(
		const TerrainChunk *p_chunks,
		int p_chunk_count,
		const int32_t *p_anchors,
		const int32_t *p_surfaces,
		const int32_t *p_seeds,
		const float *p_normals,
		const int32_t *p_steps,
		int p_count,
		const int32_t *p_selection,
		int64_t p_selection_count,
		int p_slice_axis,
		int p_slice_index,
		int p_slice_count,
		int p_bounded_axes,
		const int32_t p_bounds_min[3],
		const int32_t p_bounds_max[3],
		bool p_add,
		const int32_t p_none[3],
		TerrainCheckpointFn p_cancel,
		void *p_cancel_user,
		std::vector<TerrainBuildWrite> &r_writes,
		std::vector<TerrainBuildResult> &r_results,
		bool &r_done);

bool terrain_collect_steps(
		const int32_t *p_anchors,
		const int32_t *p_surfaces,
		const float *p_points,
		const float *p_normals,
		const float *p_planes,
		const int32_t *p_seeds,
		const double *p_weights,
		int64_t p_count,
		bool p_group_by_column,
		int p_strength,
		const int32_t p_none[3],
		std::vector<TerrainStepRow> &r_rows);

} // namespace lve

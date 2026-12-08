#pragma once

#include <cstdint>
#include <vector>

namespace lve {

constexpr int SPRITE_MATERIAL_STRIDE = 9;
constexpr int SPRITE_FACE_SLOTS = 6;

struct SpriteChunk {
	int32_t location[3] = { 0, 0, 0 };
	const int32_t *grid = nullptr;
	int64_t grid_size = 0;
	const int32_t *sparse_slots = nullptr;
	const int32_t *sparse_values = nullptr;
	int64_t sparse_size = 0;
	const float *materials = nullptr;
	int64_t materials_size = 0;
	const int32_t *face_keys = nullptr;
	const int32_t *face_rows = nullptr;
	int64_t face_size = 0;
};

struct SpriteResult {
	std::vector<uint8_t> rgba;
	std::vector<int32_t> faces;
	std::vector<float> depths;
	std::vector<int32_t> material_ids;
	std::vector<float> materials;
	std::vector<float> normals;
};

void sprite_sample(
		const SpriteChunk *p_chunks,
		int p_chunk_count,
		const float p_bounds_position[3],
		const float p_bounds_size[3],
		const float *p_rays,
		int64_t p_ray_count,
		const float p_origin_offset[3],
		int p_width,
		int p_height,
		const float p_light_direction[3],
		const float p_light_color[3],
		const float p_ambient_color[3],
		int p_ramp_steps,
		float p_dither,
		float p_art_scale,
		bool p_shade,
		bool p_smooth_normals,
		bool p_shadows,
		SpriteResult &r_out);

} // namespace lve

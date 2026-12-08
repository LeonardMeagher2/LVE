#include "sprite.h"

#include "chunk_coords.h"

#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <limits>
#include <unordered_map>

namespace lve {

namespace {

constexpr int CHUNK = 16;

constexpr float SPRITE_PI = 3.14159265358979323846f;

struct LocationKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const LocationKey &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct LocationKeyHash {
	size_t operator()(const LocationKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct CornerKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const CornerKey &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct CornerKeyHash {
	size_t operator()(const CornerKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct CornerNormal {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
};

struct MaterialKey {
	float values[SPRITE_MATERIAL_STRIDE];

	bool operator==(const MaterialKey &p_other) const {
		for (int index = 0; index < SPRITE_MATERIAL_STRIDE; index++) {
			if (values[index] != p_other.values[index]) {
				return false;
			}
		}
		return true;
	}
};

struct MaterialKeyHash {
	size_t operator()(const MaterialKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		for (int index = 0; index < SPRITE_MATERIAL_STRIDE; index++) {
			uint32_t bits = 0;
			std::memcpy(&bits, &p_key.values[index], sizeof(bits));
			if ((bits & 0x7fffffffu) == 0) {
				bits = 0;
			}
			hash = (hash ^ bits) * 1099511628211ull;
		}
		return (size_t)hash;
	}
};

const int BAYER_4[4][4] = {
	{ 0, 8, 2, 10 },
	{ 12, 4, 14, 6 },
	{ 3, 11, 1, 9 },
	{ 15, 7, 13, 5 },
};

int32_t cell_row(const SpriteChunk &p_chunk, int32_t p_slot) {
	if (p_chunk.grid != nullptr && p_chunk.grid_size > 0) {
		if (p_slot < 0 || p_slot >= (int32_t)p_chunk.grid_size) {
			return 0;
		}
		return p_chunk.grid[p_slot];
	}
	int64_t low = 0;
	int64_t high = p_chunk.sparse_size - 1;
	while (low <= high) {
		const int64_t middle = (low + high) >> 1;
		const int32_t value = p_chunk.sparse_slots[middle];
		if (value == p_slot) {
			return p_chunk.sparse_values[middle];
		}
		if (value < p_slot) {
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	return 0;
}

const float *material_row(const SpriteChunk &p_chunk, int32_t p_row) {
	if (p_row <= 0) {
		return nullptr;
	}
	const int64_t base = (int64_t)(p_row - 1) * SPRITE_MATERIAL_STRIDE;
	if (base < 0 || base + SPRITE_MATERIAL_STRIDE > p_chunk.materials_size) {
		return nullptr;
	}
	return p_chunk.materials + base;
}

float srgb_to_linear(float p_value) {
	if (p_value <= 0.04045f) {
		return p_value / 12.92f;
	}
	return std::pow((p_value + 0.055f) / 1.055f, 2.4f);
}

float linear_to_srgb(float p_value) {
	if (p_value <= 0.0031308f) {
		return p_value * 12.92f;
	}
	return 1.055f * std::pow(p_value, 1.0f / 2.4f) - 0.055f;
}

uint8_t to_byte(float p_value) {
	const float scaled = linear_to_srgb(p_value) * 255.0f + 0.5f;
	if (!(scaled > 0.0f)) {
		return 0;
	}
	if (scaled > 255.0f) {
		return 255;
	}
	return (uint8_t)scaled;
}

} // namespace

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
		SpriteResult &r_out) {
	const int64_t pixel_count = (int64_t)p_width * (int64_t)p_height;
	r_out.rgba.assign((size_t)(pixel_count * 4), 0);
	r_out.faces.assign((size_t)pixel_count, -1);
	r_out.depths.assign((size_t)pixel_count, 0.0f);
	r_out.material_ids.assign((size_t)pixel_count, -1);
	r_out.materials.clear();
	r_out.normals.assign((size_t)(pixel_count * 3), 0.0f);
	if (p_chunks == nullptr || p_rays == nullptr || p_chunk_count <= 0 ||
			p_width <= 0 || p_height <= 0 || p_ray_count != pixel_count) {
		return;
	}

	const double infinity = std::numeric_limits<double>::infinity();
	float lo[3];
	float hi[3];
	for (int axis = 0; axis < 3; axis++) {
		lo[axis] = p_bounds_position[axis] + 0.5f;
		hi[axis] = p_bounds_position[axis] + p_bounds_size[axis] + 0.5f;
	}

	std::unordered_map<LocationKey, int, LocationKeyHash> chunk_index;
	chunk_index.reserve((size_t)p_chunk_count);
	std::vector<std::unordered_map<int32_t, int32_t> > faces((size_t)p_chunk_count);
	for (int index = 0; index < p_chunk_count; index++) {
		const LocationKey key = { p_chunks[index].location[0], p_chunks[index].location[1], p_chunks[index].location[2] };
		chunk_index.emplace(key, index);
		for (int64_t entry = 0; entry < p_chunks[index].face_size; entry++) {
			faces[(size_t)index][p_chunks[index].face_keys[entry]] = p_chunks[index].face_rows[entry];
		}
	}

	std::unordered_map<MaterialKey, int, MaterialKeyHash> material_ids;
	std::unordered_map<CornerKey, CornerNormal, CornerKeyHash> corner_cache;
	const int steps = p_ramp_steps;
	float light_direction[3] = { p_light_direction[0], p_light_direction[1], p_light_direction[2] };
	const float light_length = std::sqrt(light_direction[0] * light_direction[0] + light_direction[1] * light_direction[1] + light_direction[2] * light_direction[2]);
	if (light_length > 0.00001f) {
		for (int axis = 0; axis < 3; axis++) {
			light_direction[axis] /= light_length;
		}
	}

	auto occupied_cell = [&](int32_t p_x, int32_t p_y, int32_t p_z) -> bool {
		const LocationKey key = { chunk_coordinate(p_x), chunk_coordinate(p_y), chunk_coordinate(p_z) };
		const auto found = chunk_index.find(key);
		if (found == chunk_index.end()) {
			return false;
		}
		const SpriteChunk &chunk = p_chunks[found->second];
		const int32_t local_x = p_x - chunk.location[0] * CHUNK;
		const int32_t local_y = p_y - chunk.location[1] * CHUNK;
		const int32_t local_z = p_z - chunk.location[2] * CHUNK;
		if (local_x < 0 || local_y < 0 || local_z < 0 || local_x >= CHUNK || local_y >= CHUNK || local_z >= CHUNK) {
			return false;
		}
		return cell_row(chunk, local_x + CHUNK * (local_y + CHUNK * local_z)) > 0;
	};
	auto corner_normal = [&](const int32_t p_base[3], float p_out[3]) {
		const CornerKey key = { p_base[0], p_base[1], p_base[2] };
		const auto cached = corner_cache.find(key);
		if (cached != corner_cache.end()) {
			p_out[0] = cached->second.x;
			p_out[1] = cached->second.y;
			p_out[2] = cached->second.z;
			return;
		}
		float nx = 0.0f;
		float ny = 0.0f;
		float nz = 0.0f;
		for (int z = 0; z < 2; z++) {
			for (int y = 0; y < 2; y++) {
				for (int x = 0; x < 2; x++) {
					if (occupied_cell(p_base[0] + x, p_base[1] + y, p_base[2] + z)) {
						nx += 0.5f - (float)x;
						ny += 0.5f - (float)y;
						nz += 0.5f - (float)z;
					}
				}
			}
		}
		const float length = std::sqrt(nx * nx + ny * ny + nz * nz);
		if (length > 0.00001f) {
			nx /= length;
			ny /= length;
			nz /= length;
		} else {
			nx = 0.0f;
			ny = 0.0f;
			nz = 0.0f;
		}
		CornerNormal value;
		value.x = nx;
		value.y = ny;
		value.z = nz;
		corner_cache.emplace(key, value);
		p_out[0] = nx;
		p_out[1] = ny;
		p_out[2] = nz;
	};

	auto cell_opaque = [&](int32_t p_x, int32_t p_y, int32_t p_z, int32_t p_face) -> bool {
		const LocationKey key = { chunk_coordinate(p_x), chunk_coordinate(p_y), chunk_coordinate(p_z) };
		const auto found = chunk_index.find(key);
		if (found == chunk_index.end()) {
			return false;
		}
		const SpriteChunk &chunk = p_chunks[found->second];
		const int32_t local_x = p_x - chunk.location[0] * CHUNK;
		const int32_t local_y = p_y - chunk.location[1] * CHUNK;
		const int32_t local_z = p_z - chunk.location[2] * CHUNK;
		if (local_x < 0 || local_y < 0 || local_z < 0 || local_x >= CHUNK || local_y >= CHUNK || local_z >= CHUNK) {
			return false;
		}
		const int32_t slot = local_x + CHUNK * (local_y + CHUNK * local_z);
		const int32_t row = cell_row(chunk, slot);
		if (row <= 0) {
			return false;
		}
		int32_t used_row = row;
		if (p_face >= 0) {
			const auto override_row = faces[(size_t)found->second].find(slot * SPRITE_FACE_SLOTS + p_face);
			if (override_row != faces[(size_t)found->second].end() && override_row->second > 0) {
				used_row = override_row->second;
			}
		}
		const float *material = material_row(chunk, used_row);
		return material != nullptr && material[3] >= 0.999f;
	};

	auto shadow_hit = [&](const float p_origin[3], const float p_direction[3], const int32_t p_hit_cell[3]) -> bool {
		double enter = -infinity;
		double exit = infinity;
		bool inside = true;
		for (int axis = 0; axis < 3; axis++) {
			const double direction = (double)p_direction[axis];
			if (direction == 0.0) {
				if ((double)p_origin[axis] < (double)lo[axis] || (double)p_origin[axis] > (double)hi[axis]) {
					inside = false;
				}
				continue;
			}
			double near_t = ((double)lo[axis] - (double)p_origin[axis]) / direction;
			double far_t = ((double)hi[axis] - (double)p_origin[axis]) / direction;
			if (near_t > far_t) {
				const double swap = near_t;
				near_t = far_t;
				far_t = swap;
			}
			if (near_t > enter) {
				enter = near_t;
			}
			if (far_t < exit) {
				exit = far_t;
			}
		}
		if (!inside || enter > exit || exit <= 0.0) {
			return false;
		}
		int32_t step[3];
		int32_t cell_min[3];
		int32_t cell_max[3];
		int32_t cell[3];
		for (int axis = 0; axis < 3; axis++) {
			step[axis] = p_direction[axis] > 0.0f ? 1 : -1;
			cell_min[axis] = (int32_t)std::floor((double)lo[axis]);
			cell_max[axis] = (int32_t)std::floor((double)hi[axis]) - 1;
			cell[axis] = (int32_t)std::floor((double)p_origin[axis]);
		}
		double t = 0.0;
		int entry_axis = -1;
		if (enter > 0.0) {
			t = enter;
			float point[3];
			for (int axis = 0; axis < 3; axis++) {
				point[axis] = p_origin[axis] + p_direction[axis] * (float)enter;
				if (p_direction[axis] < 0.0f) {
					cell[axis] = (int32_t)std::ceil((double)point[axis]) - 1;
				} else {
					cell[axis] = (int32_t)std::floor((double)point[axis]);
				}
				if (cell[axis] < cell_min[axis]) {
					cell[axis] = cell_min[axis];
				} else if (cell[axis] > cell_max[axis]) {
					cell[axis] = cell_max[axis];
				}
			}
			double nearest = -infinity;
			for (int axis = 0; axis < 3; axis++) {
				const double direction = (double)p_direction[axis];
				if (direction == 0.0) {
					continue;
				}
				const double near_t = direction > 0.0
						? ((double)lo[axis] - (double)p_origin[axis]) / direction
						: ((double)hi[axis] - (double)p_origin[axis]) / direction;
				if (near_t > nearest) {
					nearest = near_t;
					entry_axis = axis;
				}
			}
		} else {
			for (int axis = 0; axis < 3; axis++) {
				if (cell[axis] < cell_min[axis]) {
					cell[axis] = cell_min[axis];
				} else if (cell[axis] > cell_max[axis]) {
					cell[axis] = cell_max[axis];
				}
			}
		}
		double t_max[3] = { infinity, infinity, infinity };
		double t_delta[3] = { infinity, infinity, infinity };
		for (int axis = 0; axis < 3; axis++) {
			const double direction = (double)p_direction[axis];
			if (direction == 0.0) {
				continue;
			}
			t_delta[axis] = std::fabs(1.0 / direction);
			const double base = (double)cell[axis] + (step[axis] > 0 ? 1.0 : 0.0);
			t_max[axis] = (base - (double)p_origin[axis]) / direction;
		}
		const int32_t max_steps = (cell_max[0] - cell_min[0]) + (cell_max[1] - cell_min[1]) + (cell_max[2] - cell_min[2]) + 2;
		int32_t face = entry_axis >= 0 ? entry_axis * 2 + (step[entry_axis] > 0 ? 0 : 1) : -1;
		for (int32_t index = 0; index < max_steps; index++) {
			const bool is_hit_cell = cell[0] == p_hit_cell[0] && cell[1] == p_hit_cell[1] && cell[2] == p_hit_cell[2];
			if (!is_hit_cell && cell_opaque(cell[0], cell[1], cell[2], face)) {
				return true;
			}
			if (t_max[0] < t_max[1] && t_max[0] < t_max[2]) {
				cell[0] += step[0];
				face = 0 * 2 + (step[0] > 0 ? 0 : 1);
				t = t_max[0];
				t_max[0] += t_delta[0];
			} else if (t_max[1] < t_max[2]) {
				cell[1] += step[1];
				face = 1 * 2 + (step[1] > 0 ? 0 : 1);
				t = t_max[1];
				t_max[1] += t_delta[1];
			} else {
				cell[2] += step[2];
				face = 2 * 2 + (step[2] > 0 ? 0 : 1);
				t = t_max[2];
				t_max[2] += t_delta[2];
			}
			if (t > exit) {
				break;
			}
		}
		return false;
	};

	for (int64_t pixel = 0; pixel < pixel_count; pixel++) {
		const float *ray = p_rays + pixel * 6;
		float shifted_origin[3];
		for (int axis = 0; axis < 3; axis++) {
			shifted_origin[axis] = ray[axis] + p_origin_offset[axis] + 0.5f;
		}
		const float *p_direction = ray + 3;

		double t_enter = -infinity;
		double t_exit = infinity;
		bool inside = true;
		for (int axis = 0; axis < 3; axis++) {
			const double direction = (double)p_direction[axis];
			if (direction == 0.0) {
				if ((double)shifted_origin[axis] < (double)lo[axis] || (double)shifted_origin[axis] > (double)hi[axis]) {
					inside = false;
				}
				continue;
			}
			double near_t = ((double)lo[axis] - (double)shifted_origin[axis]) / direction;
			double far_t = ((double)hi[axis] - (double)shifted_origin[axis]) / direction;
			if (near_t > far_t) {
				const double swap = near_t;
				near_t = far_t;
				far_t = swap;
			}
			if (near_t > t_enter) {
				t_enter = near_t;
			}
			if (far_t < t_exit) {
				t_exit = far_t;
			}
		}
		if (!inside || t_enter > t_exit || t_exit <= 0.0) {
			continue;
		}

		int32_t step[3];
		int32_t cell_min[3];
		int32_t cell_max[3];
		int32_t cell[3];
		for (int axis = 0; axis < 3; axis++) {
			step[axis] = p_direction[axis] > 0.0f ? 1 : -1;
			cell_min[axis] = (int32_t)std::floor((double)lo[axis]);
			cell_max[axis] = (int32_t)std::floor((double)hi[axis]) - 1;
			cell[axis] = (int32_t)std::floor((double)shifted_origin[axis]);
		}

		double t = 0.0;
		int entry_axis = -1;
		if (t_enter > 0.0) {
			t = t_enter;
			float point[3];
			for (int axis = 0; axis < 3; axis++) {
				point[axis] = shifted_origin[axis] + p_direction[axis] * (float)t_enter;
				if (p_direction[axis] < 0.0f) {
					cell[axis] = (int32_t)std::ceil((double)point[axis]) - 1;
				} else {
					cell[axis] = (int32_t)std::floor((double)point[axis]);
				}
				if (cell[axis] < cell_min[axis]) {
					cell[axis] = cell_min[axis];
				} else if (cell[axis] > cell_max[axis]) {
					cell[axis] = cell_max[axis];
				}
			}
			double nearest = -infinity;
			for (int axis = 0; axis < 3; axis++) {
				const double direction = (double)p_direction[axis];
				if (direction == 0.0) {
					continue;
				}
				const double near_t = direction > 0.0
						? ((double)lo[axis] - (double)shifted_origin[axis]) / direction
						: ((double)hi[axis] - (double)shifted_origin[axis]) / direction;
				if (near_t > nearest) {
					nearest = near_t;
					entry_axis = axis;
				}
			}
		}

		double t_max[3] = { infinity, infinity, infinity };
		double t_delta[3] = { infinity, infinity, infinity };
		for (int axis = 0; axis < 3; axis++) {
			const double direction = (double)p_direction[axis];
			if (direction == 0.0) {
				continue;
			}
			t_delta[axis] = std::fabs(1.0 / direction);
			const double base = (double)cell[axis] + (step[axis] > 0 ? 1.0 : 0.0);
			t_max[axis] = (base - (double)shifted_origin[axis]) / direction;
		}

		const int32_t max_steps = (cell_max[0] - cell_min[0]) + (cell_max[1] - cell_min[1]) + (cell_max[2] - cell_min[2]) + 2;
		int32_t face = -1;
		if (entry_axis >= 0) {
			face = entry_axis * 2 + (step[entry_axis] > 0 ? 0 : 1);
		}

		for (int32_t index = 0; index < max_steps; index++) {
			const LocationKey key = { chunk_coordinate(cell[0]), chunk_coordinate(cell[1]), chunk_coordinate(cell[2]) };
			const auto found = chunk_index.find(key);
			if (found != chunk_index.end()) {
				const int chunk_slot = found->second;
				const SpriteChunk &chunk = p_chunks[chunk_slot];
				const int32_t local_x = cell[0] - chunk.location[0] * CHUNK;
				const int32_t local_y = cell[1] - chunk.location[1] * CHUNK;
				const int32_t local_z = cell[2] - chunk.location[2] * CHUNK;
				if (local_x >= 0 && local_y >= 0 && local_z >= 0 && local_x < CHUNK && local_y < CHUNK && local_z < CHUNK) {
					const int32_t slot = local_x + CHUNK * (local_y + CHUNK * local_z);
					const int32_t row = cell_row(chunk, slot);
					if (row > 0) {
						int32_t used_row = row;
						if (face >= 0) {
							const auto override_row = faces[(size_t)chunk_slot].find(slot * SPRITE_FACE_SLOTS + face);
							if (override_row != faces[(size_t)chunk_slot].end() && override_row->second > 0) {
								used_row = override_row->second;
							}
						}
						const float *material = material_row(chunk, used_row);
						if (material != nullptr && material[3] >= 0.999f) {
							int32_t global_id = -1;
							MaterialKey material_key;
							for (int component = 0; component < SPRITE_MATERIAL_STRIDE; component++) {
								material_key.values[component] = material[component];
							}
							const auto existing = material_ids.find(material_key);
							if (existing == material_ids.end()) {
								global_id = (int32_t)(r_out.materials.size() / SPRITE_MATERIAL_STRIDE);
								material_ids.emplace(material_key, global_id);
								for (int component = 0; component < SPRITE_MATERIAL_STRIDE; component++) {
									r_out.materials.push_back(material[component]);
								}
							} else {
								global_id = existing->second;
							}

							float normal[3] = { 0.0f, 0.0f, 0.0f };
							if (face >= 0) {
								normal[face / 2] = (face % 2 == 0) ? -1.0f : 1.0f;
							}
							if (p_smooth_normals && face >= 0) {
								const int axis = face / 2;
								const int u = (axis + 1) % 3;
								const int v = (axis + 2) % 3;
								const bool positive = step[axis] > 0;
								int32_t plane_corner[3] = { cell[0], cell[1], cell[2] };
								plane_corner[axis] = positive ? cell[axis] : cell[axis] + 1;
								float fu = (float)((double)shifted_origin[u] + (double)p_direction[u] * t) - (float)cell[u];
								float fv = (float)((double)shifted_origin[v] + (double)p_direction[v] * t) - (float)cell[v];
								fu = fu < 0.0f ? 0.0f : (fu > 1.0f ? 1.0f : fu);
								fv = fv < 0.0f ? 0.0f : (fv > 1.0f ? 1.0f : fv);
								const float weights[4] = {
									(1.0f - fu) * (1.0f - fv),
									fu * (1.0f - fv),
									(1.0f - fu) * fv,
									fu * fv,
								};
								const int32_t offsets_u[4] = { 0, 1, 0, 1 };
								const int32_t offsets_v[4] = { 0, 0, 1, 1 };
								float nx = 0.0f;
								float ny = 0.0f;
								float nz = 0.0f;
								for (int corner = 0; corner < 4; corner++) {
									int32_t point[3] = { plane_corner[0], plane_corner[1], plane_corner[2] };
									point[u] = cell[u] + offsets_u[corner];
									point[v] = cell[v] + offsets_v[corner];
									const int32_t base[3] = { point[0] - 1, point[1] - 1, point[2] - 1 };
									float corner_value[3];
									corner_normal(base, corner_value);
									if (corner_value[0] == 0.0f && corner_value[1] == 0.0f && corner_value[2] == 0.0f) {
										corner_value[0] = normal[0];
										corner_value[1] = normal[1];
										corner_value[2] = normal[2];
									}
									nx += corner_value[0] * weights[corner];
									ny += corner_value[1] * weights[corner];
									nz += corner_value[2] * weights[corner];
								}
								const float length = std::sqrt(nx * nx + ny * ny + nz * nz);
								if (length > 0.00001f) {
									normal[0] = nx / length;
									normal[1] = ny / length;
									normal[2] = nz / length;
								}
							}
							float level = 0.0f;
							float metallic = 0.0f;
							float specular[3] = { 0.0f, 0.0f, 0.0f };
							float albedo[3];
							for (int channel = 0; channel < 3; channel++) {
								albedo[channel] = srgb_to_linear(material[channel]);
							}
							metallic = material[7] < 0.0f ? 0.0f : (material[7] > 1.0f ? 1.0f : material[7]);
							const bool fold = steps >= 2 && metallic < 0.5f;
							if (p_shade) {
								float ndl = normal[0] * p_light_direction[0] + normal[1] * p_light_direction[1] + normal[2] * p_light_direction[2];
								if (ndl < 0.0f) {
									ndl = 0.0f;
								} else if (ndl > 1.0f) {
									ndl = 1.0f;
								}
								bool shadowed = false;
								if (p_shadows && ndl > 0.0f && face >= 0) {
									float face_normal[3] = { 0.0f, 0.0f, 0.0f };
									face_normal[face / 2] = (face % 2 == 0) ? -1.0f : 1.0f;
									float shadow_origin[3];
									for (int axis = 0; axis < 3; axis++) {
										shadow_origin[axis] = shifted_origin[axis] + p_direction[axis] * (float)t + face_normal[axis] * 0.001f;
									}
									shadowed = shadow_hit(shadow_origin, light_direction, cell);
								}
								const float roughness = material[8] < 0.0f ? 0.0f : (material[8] > 1.0f ? 1.0f : material[8]);
								const float alpha = std::fmax(roughness * roughness, 0.01f);
								const float view[3] = { -p_direction[0], -p_direction[1], -p_direction[2] };
								const float ndv = std::fmax(normal[0] * view[0] + normal[1] * view[1] + normal[2] * view[2], 0.001f);
								float half[3] = {
									light_direction[0] + view[0],
									light_direction[1] + view[1],
									light_direction[2] + view[2],
								};
								const float half_length = std::sqrt(half[0] * half[0] + half[1] * half[1] + half[2] * half[2]);
								if (half_length > 0.00001f) {
									for (int axis = 0; axis < 3; axis++) {
										half[axis] /= half_length;
									}
									float ndh = normal[0] * half[0] + normal[1] * half[1] + normal[2] * half[2];
									ndh = ndh < 0.0f ? 0.0f : (ndh > 1.0f ? 1.0f : ndh);
									const float ldh = std::fmax(light_direction[0] * half[0] + light_direction[1] * half[1] + light_direction[2] * half[2], 0.0f);
									const float a = ndh * alpha;
									const float kd = alpha / std::fmax(1.0f - ndh * ndh + a * a, 0.000000000001f);
									const float distribution = kd * kd / SPRITE_PI;
									const float geometry = 0.5f / ((2.0f * ndl * ndv) * (1.0f - alpha) + (ndl + ndv) * alpha);
									const float specular_scale = shadowed ? 0.0f : ndl * distribution * geometry;
									const float fresnel_power = std::pow(1.0f - ldh, 5.0f);
									for (int channel = 0; channel < 3; channel++) {
										const float f0 = 0.04f + (albedo[channel] - 0.04f) * metallic;
										const float f90 = std::fmin(std::fmax(f0 * 16.5f, metallic), 1.0f);
										const float fresnel = f0 + (f90 - f0) * fresnel_power;
										const float light = p_light_color[channel] * SPRITE_PI;
										specular[channel] = fresnel * light * specular_scale;
									}
								}
								const float specular_luma = 0.2126f * specular[0] + 0.7152f * specular[1] + 0.0722f * specular[2];
								if (shadowed) {
									level = 0.0f;
								} else if (steps <= 0) {
									level = ndl;
								} else if (steps <= 1) {
									level = 1.0f;
								} else {
									float lifted = ndl + specular_luma;
									if (lifted > 1.0f) {
										lifted = 1.0f;
									} else if (lifted < 0.0f) {
										lifted = 0.0f;
									}
									const float position = (fold ? lifted : ndl) * (float)(steps - 1);
									int32_t step_index = (int32_t)std::floor((double)position);
									const float fraction = position - (float)step_index;
									float threshold = 0.5f;
									if (p_dither > 0.0f) {
										float hit[3];
										for (int axis = 0; axis < 3; axis++) {
											hit[axis] = shifted_origin[axis] + p_direction[axis] * (float)t;
										}
										int dominant = 0;
										if (face >= 0) {
											dominant = face / 2;
										} else {
											for (int axis = 1; axis < 3; axis++) {
												if (std::fabs(normal[axis]) > std::fabs(normal[dominant])) {
													dominant = axis;
												}
											}
										}
										const int u = dominant == 0 ? 1 : 0;
										const int v = dominant == 2 ? 1 : 2;
										const int32_t u_cell = ((int32_t)std::floor((double)hit[u] * (double)p_art_scale)) & 3;
										const int32_t v_cell = ((int32_t)std::floor((double)hit[v] * (double)p_art_scale)) & 3;
										const float amount = p_dither > 1.0f ? 1.0f : p_dither;
										const float pattern = ((float)BAYER_4[v_cell][u_cell] + 0.5f) / 16.0f;
										threshold = 0.5f + (pattern - 0.5f) * amount;
									}
									if (fraction > threshold) {
										step_index += 1;
									}
									if (step_index > steps - 1) {
										step_index = steps - 1;
									}
									if (step_index < 0) {
										step_index = 0;
									}
									level = (float)step_index / (float)(steps - 1);
								}
							}
							uint8_t *target = r_out.rgba.data() + pixel * 4;
							for (int channel = 0; channel < 3; channel++) {
								float value = albedo[channel];
								if (p_shade) {
									value = albedo[channel] * (1.0f - metallic) * (p_ambient_color[channel] + p_light_color[channel] * level);
									if (!fold) {
										value += specular[channel];
									}
								}
								value += srgb_to_linear(material[4 + channel]);
								if (value < 0.0f) {
									value = 0.0f;
								} else if (value > 1.0f) {
									value = 1.0f;
								}
								target[channel] = to_byte(value);
							}
							target[3] = 255;
							r_out.faces[(size_t)pixel] = face;
							r_out.depths[(size_t)pixel] = (float)t;
							r_out.material_ids[(size_t)pixel] = global_id;
							r_out.normals[(size_t)pixel * 3] = normal[0];
							r_out.normals[(size_t)pixel * 3 + 1] = normal[1];
							r_out.normals[(size_t)pixel * 3 + 2] = normal[2];
							break;
						}
					}
				}
			}

			if (t_max[0] < t_max[1] && t_max[0] < t_max[2]) {
				cell[0] += step[0];
				face = 0 * 2 + (step[0] > 0 ? 0 : 1);
				t = t_max[0];
				t_max[0] += t_delta[0];
			} else if (t_max[1] < t_max[2]) {
				cell[1] += step[1];
				face = 1 * 2 + (step[1] > 0 ? 0 : 1);
				t = t_max[1];
				t_max[1] += t_delta[1];
			} else {
				cell[2] += step[2];
				face = 2 * 2 + (step[2] > 0 ? 0 : 1);
				t = t_max[2];
				t_max[2] += t_delta[2];
			}
			if (t > t_exit) {
				break;
			}
		}
	}
}

} // namespace lve

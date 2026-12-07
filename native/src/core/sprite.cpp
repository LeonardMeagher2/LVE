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

uint8_t to_byte(float p_value) {
	const float scaled = p_value * 255.0f;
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
		const float p_light[3],
		int p_ramp_steps,
		float p_ambient,
		bool p_dither,
		bool p_shade,
		SpriteResult &r_out) {
	const int64_t pixel_count = (int64_t)p_width * (int64_t)p_height;
	r_out.rgba.assign((size_t)(pixel_count * 4), 0);
	r_out.faces.assign((size_t)pixel_count, -1);
	r_out.depths.assign((size_t)pixel_count, 0.0f);
	r_out.material_ids.assign((size_t)pixel_count, -1);
	r_out.materials.clear();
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
	const int steps = p_ramp_steps;
	const float ambient = p_ambient < 0.0f ? 0.0f : (p_ambient > 1.0f ? 1.0f : p_ambient);
	float light[3] = { p_light[0], p_light[1], p_light[2] };
	const float light_length = std::sqrt(light[0] * light[0] + light[1] * light[1] + light[2] * light[2]);
	if (light_length > 0.00001f) {
		for (int axis = 0; axis < 3; axis++) {
			light[axis] /= light_length;
		}
	}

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
							float factor = 1.0f;
							const bool emissive = material[4] > 0.0f || material[5] > 0.0f || material[6] > 0.0f;
							if (p_shade && !emissive) {
								float lit = 0.5f * (normal[0] * light[0] + normal[1] * light[1] + normal[2] * light[2]) + 0.5f;
								if (lit < 0.0f) {
									lit = 0.0f;
								} else if (lit > 1.0f) {
									lit = 1.0f;
								}
								if (steps <= 0) {
									factor = ambient + (1.0f - ambient) * lit;
								} else if (steps <= 1) {
									factor = 1.0f;
								} else {
									const float position = lit * (float)(steps - 1);
									int32_t level = (int32_t)std::floor((double)position);
									const float fraction = position - (float)level;
									float threshold = 0.5f;
									if (p_dither) {
										const int32_t pixel_x = (int32_t)(pixel % p_width);
										const int32_t pixel_y = (int32_t)(pixel / p_width);
										threshold = ((float)BAYER_4[pixel_y & 3][pixel_x & 3] + 0.5f) / 16.0f;
									}
									if (fraction > threshold) {
										level += 1;
									}
									if (level > steps - 1) {
										level = steps - 1;
									}
									if (level < 0) {
										level = 0;
									}
									factor = ambient + (1.0f - ambient) * ((float)level / (float)(steps - 1));
								}
							}
							uint8_t *target = r_out.rgba.data() + pixel * 4;
							target[0] = to_byte(material[0] * factor);
							target[1] = to_byte(material[1] * factor);
							target[2] = to_byte(material[2] * factor);
							target[3] = 255;
							r_out.faces[(size_t)pixel] = face;
							r_out.depths[(size_t)pixel] = (float)t;
							r_out.material_ids[(size_t)pixel] = global_id;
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

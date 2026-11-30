#include "finish.h"

#include <cmath>
#include <cstring>
#include <unordered_map>
#include <vector>

namespace lve {

namespace {

constexpr int CHUNK = VOXEL_CHUNK_SIZE;
constexpr int PADDED = CHUNK + 2;
constexpr int CORNER_RANGE = CHUNK + 1;
constexpr int CORNER_SIDE = CORNER_RANGE;

struct VertexKey {
	int32_t dbl[3];
	float normal[3];
	int32_t patch;

	bool operator==(const VertexKey &p_other) const {
		if (dbl[0] != p_other.dbl[0] || dbl[1] != p_other.dbl[1] || dbl[2] != p_other.dbl[2]) {
			return false;
		}
		if (normal[0] != p_other.normal[0] || normal[1] != p_other.normal[1] || normal[2] != p_other.normal[2]) {
			return false;
		}
		return patch == p_other.patch;
	}
};

struct VertexKeyHash {
	size_t operator()(const VertexKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		for (int index = 0; index < 3; index++) {
			hash = (hash ^ (uint32_t)p_key.dbl[index]) * 1099511628211ull;
		}
		hash = (hash ^ (uint32_t)p_key.patch) * 1099511628211ull;
		return (size_t)(hash ^ (hash >> 32));
	}
};

struct VertexTable {
	std::vector<int32_t> slots;
	std::vector<VertexKey> keys;
	std::vector<int32_t> values;

	void reset() {
		slots.assign(256, -1);
		keys.clear();
		values.clear();
	}

	void clear() {
		std::fill(slots.begin(), slots.end(), -1);
		keys.clear();
		values.clear();
	}

	int32_t find(const VertexKey &p_key) const {
		const size_t mask = slots.size() - 1;
		size_t slot = VertexKeyHash()(p_key) & mask;
		for (;;) {
			const int32_t entry = slots[slot];
			if (entry < 0) {
				return -1;
			}
			if (keys[(size_t)entry] == p_key) {
				return values[(size_t)entry];
			}
			slot = (slot + 1) & mask;
		}
	}

	void insert(const VertexKey &p_key, int32_t p_value) {
		if ((keys.size() + 1) * 2 > slots.size()) {
			grow();
		}
		place(p_key, p_value);
	}

	void place(const VertexKey &p_key, int32_t p_value) {
		const size_t mask = slots.size() - 1;
		size_t slot = VertexKeyHash()(p_key) & mask;
		while (slots[slot] >= 0) {
			slot = (slot + 1) & mask;
		}
		slots[slot] = (int32_t)keys.size();
		keys.push_back(p_key);
		values.push_back(p_value);
	}

	void grow() {
		std::vector<int32_t> previous = std::move(slots);
		slots.assign(previous.size() * 2, -1);
		const size_t mask = slots.size() - 1;
		for (size_t index = 0; index < keys.size(); index++) {
			size_t slot = VertexKeyHash()(keys[index]) & mask;
			while (slots[slot] >= 0) {
				slot = (slot + 1) & mask;
			}
			slots[slot] = (int32_t)index;
		}
	}
};

inline float normalized_length(float p_x, float p_y, float p_z) {
	return std::sqrt(p_x * p_x + p_y * p_y + p_z * p_z);
}

inline int round_half_away(double p_value) {
	const int truncated = (int)p_value;
	const double fraction = p_value - (double)truncated;
	if (fraction >= 0.5) {
		return truncated + 1;
	}
	if (fraction <= -0.5) {
		return truncated - 1;
	}
	return truncated;
}

} // namespace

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
		MeshData &r_out) {
	r_out.clear();

	std::vector<float> corner_table;
	std::vector<unsigned char> corner_seen;
	if (p_corner_mode) {
		const int corner_count = CORNER_SIDE * CORNER_SIDE * CORNER_SIDE;
		corner_table.assign((size_t)corner_count * 3, 0.0f);
		corner_seen.assign((size_t)corner_count, 0);
	}

	VertexTable vertices_table;
	vertices_table.reset();
	for (int index = 0; index < p_polygon_count; index++) {
		const int group = p_polygons[index].group;
		if (group < 0 || group >= p_group_count) {
			return;
		}
	}

	std::vector<int32_t> vertex_map;
	int polygon_cursor = 0;
	for (int group_index = 0; group_index < p_group_count; group_index++) {
		const FinishGroup &group = p_groups[group_index];
		const bool flat = !p_corner_mode;
		if (flat) {
			vertices_table.clear();
		}
		const float plane_z = (float)group.depth2 * 0.5f;
		const int plane_slot = (int)std::floor((double)group.depth2 * 0.5) + 1;
		float fallback_normal[3] = { 0.0f, 0.0f, 0.0f };
		fallback_normal[group.axis] = (float)group.sign;
		const int second = group.sign > 0 ? 2 : 1;
		const int third = group.sign > 0 ? 1 : 2;

		while (polygon_cursor < p_polygon_count && p_polygons[polygon_cursor].group == group_index) {
			const FinishPolygon &polygon = p_polygons[polygon_cursor];
			polygon_cursor++;
			if (polygon.point_count <= 0) {
				continue;
			}
			vertex_map.resize((size_t)polygon.point_count);
			for (int point_index = 0; point_index < polygon.point_count; point_index++) {
				const float point_x = p_points[(size_t)(polygon.point_offset + point_index) * 2];
				const float point_y = p_points[(size_t)(polygon.point_offset + point_index) * 2 + 1];

				VertexKey key;
				key.patch = group.patch;
				float position[3] = { 0.0f, 0.0f, 0.0f };
				position[group.axis] = plane_z;
				if (group.axis == 0) {
					key.dbl[0] = group.depth2;
					key.dbl[1] = round_half_away(2.0 * (double)point_x - 1.0);
					key.dbl[2] = round_half_away(2.0 * (double)point_y - 1.0);
					position[1] = point_x - 0.5f;
					position[2] = point_y - 0.5f;
				} else if (group.axis == 1) {
					key.dbl[1] = group.depth2;
					key.dbl[0] = round_half_away(2.0 * (double)point_y - 1.0);
					key.dbl[2] = round_half_away(2.0 * (double)point_x - 1.0);
					position[0] = point_y - 0.5f;
					position[2] = point_x - 0.5f;
				} else {
					key.dbl[2] = group.depth2;
					key.dbl[0] = round_half_away(2.0 * (double)point_x - 1.0);
					key.dbl[1] = round_half_away(2.0 * (double)point_y - 1.0);
					position[0] = point_x - 0.5f;
					position[1] = point_y - 0.5f;
				}

				float normal[3] = { fallback_normal[0], fallback_normal[1], fallback_normal[2] };
				if (p_corner_mode) {
					int cx = 0;
					int cy = 0;
					int cz = 0;
					if (group.axis == 0) {
						cx = plane_slot;
						cy = (int)std::floor((double)point_x - 0.5) + 1;
						cz = (int)std::floor((double)point_y - 0.5) + 1;
					} else if (group.axis == 1) {
						cx = (int)std::floor((double)point_y - 0.5) + 1;
						cy = plane_slot;
						cz = (int)std::floor((double)point_x - 0.5) + 1;
					} else {
						cx = (int)std::floor((double)point_x - 0.5) + 1;
						cy = (int)std::floor((double)point_y - 0.5) + 1;
						cz = plane_slot;
					}
					if (cx < 0 || cx >= CORNER_SIDE || cy < 0 || cy >= CORNER_SIDE || cz < 0 || cz >= CORNER_SIDE) {
						normal[0] = fallback_normal[0];
						normal[1] = fallback_normal[1];
						normal[2] = fallback_normal[2];
					} else {
						const int base = (cz * CORNER_SIDE + cy) * CORNER_SIDE + cx;
						if (corner_seen[base] == 0) {
							float corner_x = 0.0f;
							float corner_y = 0.0f;
							float corner_z = 0.0f;
							const int sample_base = cx + PADDED * (cy + PADDED * cz);
							for (int z = 0; z < 2; z++) {
								for (int y = 0; y < 2; y++) {
									for (int x = 0; x < 2; x++) {
										if (p_corner_ids[sample_base + x + PADDED * y + PADDED * PADDED * z] != 0) {
											corner_x += 0.5f - (float)x;
											corner_y += 0.5f - (float)y;
											corner_z += 0.5f - (float)z;
										}
									}
								}
							}
							const float length = normalized_length(corner_x, corner_y, corner_z);
							if (length > 0.0f) {
								corner_table[base * 3] = corner_x / length;
								corner_table[base * 3 + 1] = corner_y / length;
								corner_table[base * 3 + 2] = corner_z / length;
								corner_seen[base] = 2;
							} else {
								corner_table[base * 3] = 0.0f;
								corner_table[base * 3 + 1] = 0.0f;
								corner_table[base * 3 + 2] = 0.0f;
								corner_seen[base] = 1;
							}
						}
						if (corner_seen[base] == 2) {
							normal[0] = corner_table[base * 3];
							normal[1] = corner_table[base * 3 + 1];
							normal[2] = corner_table[base * 3 + 2];
						}
					}
				}

				key.normal[0] = normal[0];
				key.normal[1] = normal[1];
				key.normal[2] = normal[2];
				int32_t vertex_index = vertices_table.find(key);
				if (vertex_index < 0) {
					vertex_index = (int32_t)(r_out.positions.size() / 3);
					vertices_table.insert(key, vertex_index);
					r_out.positions.push_back(position[0]);
					r_out.positions.push_back(position[1]);
					r_out.positions.push_back(position[2]);
					r_out.normals.push_back(normal[0]);
					r_out.normals.push_back(normal[1]);
					r_out.normals.push_back(normal[2]);
					r_out.patch_ids.push_back(group.patch);
				}
				vertex_map[point_index] = vertex_index;
			}

			for (int index = 0; index + 2 < polygon.index_count; index += 3) {
				const int first = p_indices[polygon.index_offset + index];
				const int middle = p_indices[polygon.index_offset + index + second];
				const int last = p_indices[polygon.index_offset + index + third];
				if (first < 0 || first >= polygon.point_count ||
						middle < 0 || middle >= polygon.point_count ||
						last < 0 || last >= polygon.point_count) {
					continue;
				}
				r_out.indices.push_back(vertex_map[first]);
				r_out.indices.push_back(vertex_map[middle]);
				r_out.indices.push_back(vertex_map[last]);
			}
		}
	}
}

void assign_uvs(
		const int32_t *p_patch_ids,
		int64_t p_count,
		const int32_t *p_patch_data,
		int p_patch_count,
		float p_atlas_width,
		float p_atlas_height,
		float *r_out) {
	for (int64_t index = 0; index < p_count; index++) {
		const int32_t patch = p_patch_ids[index];
		if (patch < 0 || patch >= p_patch_count || p_atlas_width <= 0.0f || p_atlas_height <= 0.0f) {
			r_out[index * 2] = 0.0f;
			r_out[index * 2 + 1] = 0.0f;
			continue;
		}
		const int32_t *data = p_patch_data + (size_t)patch * 4;
		const float start_x = (float)data[0] / p_atlas_width;
		const float start_y = (float)data[1] / p_atlas_height;
		const float end_x = (float)(data[0] + data[2]) / p_atlas_width;
		const float end_y = (float)(data[1] + data[3]) / p_atlas_height;
		const float centre_x = (start_x + end_x) * 0.5f;
		const float centre_y = (start_y + end_y) * 0.5f;
		r_out[index * 2] = centre_x;
		r_out[index * 2 + 1] = 1.0f - centre_y;
	}
}

} // namespace lve


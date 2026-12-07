#include "greedy.h"

#include <cmath>
#include <cstring>

namespace lve {

namespace {

constexpr int CHUNK = VOXEL_CHUNK_SIZE;
constexpr int PADDED = CHUNK + 2;
constexpr int AXIS_STRIDE[3] = { 1, PADDED, PADDED * PADDED };
constexpr int PADDED_ORIGIN = 1 + PADDED * (1 + PADDED);
constexpr int CORNER_SIDE = PADDED;
constexpr int CORNER_COUNT = CORNER_SIDE * CORNER_SIDE * CORNER_SIDE;

inline bool colors_equal(const float *p_first, const float *p_second) {
	return p_first[0] == p_second[0] && p_first[1] == p_second[1] &&
			p_first[2] == p_second[2] && p_first[3] == p_second[3];
}

struct Emitter {
	const float *padded_colors = nullptr;
	const float *transparent_color = nullptr;
	const float *materials = nullptr;
	int material_stride = VOXEL_MATERIAL_STRIDE;
	int material_count = 0;
	bool smooth_normals = false;
	MeshData *mesh = nullptr;
	float face_normal[3] = { 0.0f, 0.0f, 0.0f };
	float corner_normals[CORNER_COUNT * 3];
	unsigned char corner_seen[CORNER_COUNT];

	void reset() {
		std::memset(corner_seen, 0, sizeof(corner_seen));
	}
};

const float *corner_normal(Emitter &p_emitter, int p_x, int p_y, int p_z) {
	const int index = (p_x + 1) + CORNER_SIDE * ((p_y + 1) + CORNER_SIDE * (p_z + 1));
	if (!p_emitter.corner_seen[index]) {
		float normal_x = 0.0f;
		float normal_y = 0.0f;
		float normal_z = 0.0f;
		for (int z = 0; z < 2; z++) {
			for (int y = 0; y < 2; y++) {
				for (int x = 0; x < 2; x++) {
					const int sample_x = p_x + 1 + x;
					const int sample_y = p_y + 1 + y;
					const int sample_z = p_z + 1 + z;
					if (sample_x < 0 || sample_x >= PADDED || sample_y < 0 || sample_y >= PADDED || sample_z < 0 || sample_z >= PADDED) {
						continue;
					}
					const float *color = p_emitter.padded_colors + 4 * (sample_x + PADDED * (sample_y + PADDED * sample_z));
					if (!colors_equal(color, p_emitter.transparent_color)) {
						normal_x += 0.5f - (float)x;
						normal_y += 0.5f - (float)y;
						normal_z += 0.5f - (float)z;
					}
				}
			}
		}
		const float length_squared = normal_x * normal_x + normal_y * normal_y + normal_z * normal_z;
		if (length_squared > 0.0f) {
			const float length = std::sqrt(length_squared);
			normal_x /= length;
			normal_y /= length;
			normal_z /= length;
		}
		p_emitter.corner_normals[index * 3 + 0] = normal_x;
		p_emitter.corner_normals[index * 3 + 1] = normal_y;
		p_emitter.corner_normals[index * 3 + 2] = normal_z;
		p_emitter.corner_seen[index] = 1;
	}
	return &p_emitter.corner_normals[index * 3];
}

void emit_quad(Emitter &p_emitter, int p_face_axis, int p_face_sign, int p_layer_index,
		int p_column_axis, int p_row_axis, int p_column, int p_row,
		int p_quad_width, int p_quad_height, int p_material_id) {
	if (p_material_id <= 0 || p_material_id >= p_emitter.material_count) {
		return;
	}
	float origin[3];
	origin[p_face_axis] = (float)p_layer_index + (float)p_face_sign * 0.5f;
	origin[p_column_axis] = (float)p_column - 0.5f;
	origin[p_row_axis] = (float)p_row - 0.5f;
	float column_edge[3] = { 0.0f, 0.0f, 0.0f };
	column_edge[p_column_axis] = (float)p_quad_width;
	float row_edge[3] = { 0.0f, 0.0f, 0.0f };
	row_edge[p_row_axis] = (float)p_quad_height;

	const int first_vertex = (int)(p_emitter.mesh->positions.size() / 3);
	const float *material = p_emitter.materials + p_material_id * p_emitter.material_stride;

	for (int corner = 0; corner < 4; corner++) {
		const float column_scale = (corner == 1 || corner == 2) ? 1.0f : 0.0f;
		const float row_scale = (corner == 2 || corner == 3) ? 1.0f : 0.0f;
		const float position[3] = {
			origin[0] + column_edge[0] * column_scale + row_edge[0] * row_scale,
			origin[1] + column_edge[1] * column_scale + row_edge[1] * row_scale,
			origin[2] + column_edge[2] * column_scale + row_edge[2] * row_scale,
		};

		float normal[3] = { p_emitter.face_normal[0], p_emitter.face_normal[1], p_emitter.face_normal[2] };
		if (p_emitter.smooth_normals) {
			const float *corner_value = corner_normal(p_emitter, (int)std::floor(position[0]), (int)std::floor(position[1]), (int)std::floor(position[2]));
			if (corner_value[0] != 0.0f || corner_value[1] != 0.0f || corner_value[2] != 0.0f) {
				normal[0] = corner_value[0];
				normal[1] = corner_value[1];
				normal[2] = corner_value[2];
			}
		}

		p_emitter.mesh->positions.push_back(position[0]);
		p_emitter.mesh->positions.push_back(position[1]);
		p_emitter.mesh->positions.push_back(position[2]);
		p_emitter.mesh->normals.push_back(normal[0]);
		p_emitter.mesh->normals.push_back(normal[1]);
		p_emitter.mesh->normals.push_back(normal[2]);
		p_emitter.mesh->colors.push_back(material[0]);
		p_emitter.mesh->colors.push_back(material[1]);
		p_emitter.mesh->colors.push_back(material[2]);
		p_emitter.mesh->colors.push_back(material[3]);
	}

	if (p_face_sign > 0) {
		p_emitter.mesh->indices.push_back(first_vertex);
		p_emitter.mesh->indices.push_back(first_vertex + 2);
		p_emitter.mesh->indices.push_back(first_vertex + 1);
		p_emitter.mesh->indices.push_back(first_vertex);
		p_emitter.mesh->indices.push_back(first_vertex + 3);
		p_emitter.mesh->indices.push_back(first_vertex + 2);
	} else {
		p_emitter.mesh->indices.push_back(first_vertex);
		p_emitter.mesh->indices.push_back(first_vertex + 1);
		p_emitter.mesh->indices.push_back(first_vertex + 2);
		p_emitter.mesh->indices.push_back(first_vertex);
		p_emitter.mesh->indices.push_back(first_vertex + 2);
		p_emitter.mesh->indices.push_back(first_vertex + 3);
	}
}

} // namespace

void build_greedy(
		const float *p_padded_colors,
		const int32_t *p_padded_ids,
		const int32_t *p_occupied_planes,
		const int32_t *p_face_ids,
		const float *p_materials,
		const float *p_transparent_color,
		int p_material_stride,
		int p_material_count,
		bool p_smooth_normals,
		MeshData &r_out) {
	r_out.clear();

	Emitter emitter;
	emitter.padded_colors = p_padded_colors;
	emitter.transparent_color = p_transparent_color;
	emitter.materials = p_materials;
	emitter.material_stride = p_material_stride;
	emitter.material_count = p_material_count;
	emitter.smooth_normals = p_smooth_normals;
	emitter.mesh = &r_out;
	emitter.reset();

	int32_t face_materials[CHUNK * CHUNK];

	for (int face_axis = 0; face_axis < 3; face_axis++) {
		const int column_axis = (face_axis + 1) % 3;
		const int row_axis = (face_axis + 2) % 3;
		const int column_stride = AXIS_STRIDE[column_axis];
		const int row_stride = AXIS_STRIDE[row_axis];
		const int face_stride = AXIS_STRIDE[face_axis];
		const int32_t occupied_plane = p_occupied_planes[face_axis];

		for (int sign_index = 0; sign_index < 2; sign_index++) {
			const int face_sign = sign_index == 0 ? -1 : 1;
			const int neighbor_step = face_sign * face_stride;
			emitter.face_normal[0] = 0.0f;
			emitter.face_normal[1] = 0.0f;
			emitter.face_normal[2] = 0.0f;
			emitter.face_normal[face_axis] = (float)face_sign;

			for (int layer_index = 0; layer_index < CHUNK; layer_index++) {
				if ((occupied_plane & (1 << (layer_index + 1))) == 0) {
					continue;
				}
				const int layer_base = PADDED_ORIGIN + layer_index * face_stride;
				for (int row = 0; row < CHUNK; row++) {
					const int row_base = layer_base + row * row_stride;
					for (int column = 0; column < CHUNK; column++) {
						const int sample_index = row_base + column * column_stride;
						const float *voxel_color = p_padded_colors + 4 * sample_index;
						const float *neighbor_color = p_padded_colors + 4 * (sample_index + neighbor_step);
						const bool visible = !colors_equal(voxel_color, p_transparent_color) &&
								neighbor_color[3] < 1.0f &&
								!colors_equal(neighbor_color, voxel_color);
						int32_t face_material_id = visible ? p_padded_ids[sample_index] : 0;
						if (face_material_id > 0 && p_face_ids != nullptr) {
							int coord[3];
							coord[face_axis] = layer_index;
							coord[column_axis] = column;
							coord[row_axis] = row;
							const int local_slot = coord[0] + CHUNK * (coord[1] + CHUNK * coord[2]);
							const int32_t override = p_face_ids[local_slot * 6 + (face_axis * 2 + sign_index)];
							if (override > 0) {
								face_material_id = override;
							}
						}
						face_materials[column + CHUNK * row] = face_material_id;
					}
				}

				int row = 0;
				while (row < CHUNK) {
					int column = 0;
					while (column < CHUNK) {
						const int material_id = face_materials[column + CHUNK * row];
						if (material_id == 0) {
							column++;
							continue;
						}
						int quad_width = 1;
						while (column + quad_width < CHUNK &&
								face_materials[column + quad_width + CHUNK * row] == material_id) {
							quad_width++;
						}
						int quad_height = 1;
						bool row_matches = true;
						while (row + quad_height < CHUNK && row_matches) {
							for (int column_offset = 0; column_offset < quad_width; column_offset++) {
								if (face_materials[column + column_offset + CHUNK * (row + quad_height)] != material_id) {
									row_matches = false;
									break;
								}
							}
							if (row_matches) {
								quad_height++;
							}
						}
						emit_quad(emitter, face_axis, face_sign, layer_index, column_axis, row_axis,
								column, row, quad_width, quad_height, material_id);
						for (int row_offset = 0; row_offset < quad_height; row_offset++) {
							for (int column_offset = 0; column_offset < quad_width; column_offset++) {
								face_materials[column + column_offset + CHUNK * (row + row_offset)] = 0;
							}
						}
						column += quad_width;
					}
					row++;
				}
			}
		}
	}
}

} // namespace lve

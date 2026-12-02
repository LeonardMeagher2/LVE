#include "snapshot.h"

#include "mesh_data.h"

#include <cstring>
#include <unordered_map>

namespace lve {

namespace {

constexpr int CHUNK = VOXEL_CHUNK_SIZE;
constexpr int PADDED = CHUNK + 2;
constexpr int PADDED_CELLS = PADDED * PADDED * PADDED;
constexpr int STRIDE = VOXEL_MATERIAL_STRIDE;

struct MaterialKey {
	float values[STRIDE];

	bool operator==(const MaterialKey &p_other) const {
		for (int index = 0; index < STRIDE; index++) {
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
		for (int index = 0; index < STRIDE; index++) {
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

} // namespace

void build_snapshot(
		const int32_t *p_offsets,
		int p_neighbor_count,
		const ChunkView *p_chunks,
		const int32_t p_origin_chunk[3],
		int p_slice_axis,
		int p_slice_index,
		int p_slice_count,
		SnapshotResult &r_out) {
	r_out.colors.assign(PADDED_CELLS * 4, 0.0f);
	for (int cell = 0; cell < PADDED_CELLS; cell++) {
		r_out.colors[cell * 4 + 0] = 1.0f;
		r_out.colors[cell * 4 + 1] = 1.0f;
		r_out.colors[cell * 4 + 2] = 1.0f;
		r_out.colors[cell * 4 + 3] = 0.0f;
	}
	r_out.ids.assign(PADDED_CELLS, 0);
	r_out.materials.clear();
	r_out.materials.push_back(1.0f);
	r_out.materials.push_back(1.0f);
	r_out.materials.push_back(1.0f);
	r_out.materials.push_back(0.0f);
	r_out.materials.push_back(0.0f);
	r_out.materials.push_back(0.0f);
	r_out.materials.push_back(0.0f);
	r_out.materials.push_back(0.0f);
	r_out.materials.push_back(1.0f);
	r_out.occupied_planes[0] = 0;
	r_out.occupied_planes[1] = 0;
	r_out.occupied_planes[2] = 0;
	r_out.chunks_read = 0;
	r_out.cells_read = 0;
	r_out.decodes = 0;

	std::unordered_map<MaterialKey, int, MaterialKeyHash> material_ids;

	for (int neighbor_index = 0; neighbor_index < p_neighbor_count; neighbor_index++) {
		const ChunkView &chunk = p_chunks[neighbor_index];
		if (!chunk.present) {
			continue;
		}
		const int32_t offset_x = p_offsets[neighbor_index * 3 + 0];
		const int32_t offset_y = p_offsets[neighbor_index * 3 + 1];
		const int32_t offset_z = p_offsets[neighbor_index * 3 + 2];
		const int origin_x = offset_x * CHUNK + 1;
		const int origin_y = offset_y * CHUNK + 1;
		const int origin_z = offset_z * CHUNK + 1;
		const bool is_own_chunk = offset_x == 0 && offset_y == 0 && offset_z == 0;

		int x_first = 0 > -origin_x ? 0 : -origin_x;
		int x_last = CHUNK < PADDED - origin_x ? CHUNK : PADDED - origin_x;
		int y_first = 0 > -origin_y ? 0 : -origin_y;
		int y_last = CHUNK < PADDED - origin_y ? CHUNK : PADDED - origin_y;
		int z_first = 0 > -origin_z ? 0 : -origin_z;
		int z_last = CHUNK < PADDED - origin_z ? CHUNK : PADDED - origin_z;

		if (p_slice_axis >= 0 && p_slice_axis < 3) {
			const int chunk_base = (p_origin_chunk[p_slice_axis] + p_offsets[neighbor_index * 3 + p_slice_axis]) * CHUNK;
			const int local_first = p_slice_index - chunk_base;
			const int local_last = local_first + p_slice_count;
			if (p_slice_axis == 0) {
				if (local_first > x_first) {
					x_first = local_first;
				}
				if (local_last < x_last) {
					x_last = local_last;
				}
				if (x_first >= x_last) {
					continue;
				}
			} else if (p_slice_axis == 1) {
				if (local_first > y_first) {
					y_first = local_first;
				}
				if (local_last < y_last) {
					y_last = local_last;
				}
				if (y_first >= y_last) {
					continue;
				}
			} else {
				if (local_first > z_first) {
					z_first = local_first;
				}
				if (local_last < z_last) {
					z_last = local_last;
				}
				if (z_first >= z_last) {
					continue;
				}
			}
		}

		r_out.chunks_read++;

		const int64_t material_count = chunk.materials_size / STRIDE;
		std::vector<int32_t> row_ids;
		if (material_count > 0) {
			row_ids.assign((size_t)material_count + 1, -1);
		}

		if (chunk.grid_size == 0) {
			for (int64_t entry = 0; entry < chunk.sparse_size; entry++) {
				const int32_t slot = chunk.sparse_slots[entry];
				const int32_t id = chunk.sparse_values[entry];
				const int local_x = slot % CHUNK;
				const int row = slot / CHUNK;
				const int local_y = row % CHUNK;
				const int local_z = row / CHUNK;
				if (local_x < x_first || local_x >= x_last ||
						local_y < y_first || local_y >= y_last ||
						local_z < z_first || local_z >= z_last) {
					continue;
				}
				const int sample_x = origin_x + local_x;
				const int sample_y = origin_y + local_y;
				const int sample_z = origin_z + local_z;
				const int sample_index = sample_x + PADDED * (sample_y + PADDED * sample_z);
				const int base = (id - 1) * STRIDE;
				if (base < 0 || base + STRIDE > chunk.materials_size) {
					continue;
				}
				r_out.cells_read++;
				r_out.decodes++;
				r_out.colors[sample_index * 4 + 0] = chunk.materials[base];
				r_out.colors[sample_index * 4 + 1] = chunk.materials[base + 1];
				r_out.colors[sample_index * 4 + 2] = chunk.materials[base + 2];
				r_out.colors[sample_index * 4 + 3] = chunk.materials[base + 3];
				if (!is_own_chunk) {
					r_out.ids[sample_index] = 1;
					continue;
				}
				r_out.occupied_planes[0] |= 1 << sample_x;
				r_out.occupied_planes[1] |= 1 << sample_y;
				r_out.occupied_planes[2] |= 1 << sample_z;
				int material_id = -1;
				if ((size_t)id < row_ids.size()) {
					material_id = row_ids[id];
				}
				if (material_id < 0) {
					MaterialKey key;
					for (int component = 0; component < STRIDE; component++) {
						key.values[component] = chunk.materials[base + component];
					}
					auto found = material_ids.find(key);
					if (found == material_ids.end()) {
						material_id = (int)(r_out.materials.size() / STRIDE);
						material_ids.emplace(key, material_id);
						for (int component = 0; component < STRIDE; component++) {
							r_out.materials.push_back(key.values[component]);
						}
					} else {
						material_id = found->second;
					}
					if ((size_t)id < row_ids.size()) {
						row_ids[id] = material_id;
					}
				}
				r_out.ids[sample_index] = material_id;
			}
			continue;
		}

		r_out.cells_read += (int64_t)(x_last - x_first) * (y_last - y_first) * (z_last - z_first);
		for (int z = z_first; z < z_last; z++) {
			const int sample_z = origin_z + z;
			for (int y = y_first; y < y_last; y++) {
				const int sample_y = origin_y + y;
				const int grid_row = y * CHUNK + z * CHUNK * CHUNK;
				for (int x = x_first; x < x_last; x++) {
					const int32_t id = chunk.grid[grid_row + x];
					if (id == 0) {
						continue;
					}
					const int sample_x = origin_x + x;
					const int sample_index = sample_x + PADDED * (sample_y + PADDED * sample_z);
					const int base = (id - 1) * STRIDE;
					if (base < 0 || base + STRIDE > chunk.materials_size) {
						continue;
					}
					r_out.decodes++;
					r_out.colors[sample_index * 4 + 0] = chunk.materials[base];
					r_out.colors[sample_index * 4 + 1] = chunk.materials[base + 1];
					r_out.colors[sample_index * 4 + 2] = chunk.materials[base + 2];
					r_out.colors[sample_index * 4 + 3] = chunk.materials[base + 3];
					if (!is_own_chunk) {
						r_out.ids[sample_index] = 1;
						continue;
					}
					r_out.occupied_planes[0] |= 1 << sample_x;
					r_out.occupied_planes[1] |= 1 << sample_y;
					r_out.occupied_planes[2] |= 1 << sample_z;
					int material_id = -1;
					if ((size_t)id < row_ids.size()) {
						material_id = row_ids[id];
					}
					if (material_id < 0) {
						MaterialKey key;
						for (int component = 0; component < STRIDE; component++) {
							key.values[component] = chunk.materials[base + component];
						}
						auto found = material_ids.find(key);
						if (found == material_ids.end()) {
							material_id = (int)(r_out.materials.size() / STRIDE);
							material_ids.emplace(key, material_id);
							for (int component = 0; component < STRIDE; component++) {
								r_out.materials.push_back(key.values[component]);
							}
						} else {
							material_id = found->second;
						}
						if ((size_t)id < row_ids.size()) {
							row_ids[id] = material_id;
						}
					}
					r_out.ids[sample_index] = material_id;
				}
			}
		}
	}
}

} // namespace lve

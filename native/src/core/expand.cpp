#include "expand.h"

#include <array>
#include <map>

namespace lve {

namespace {

int32_t floor_chunk(int32_t p_cell) {
	if (p_cell >= 0) {
		return p_cell / EXPAND_CHUNK;
	}
	return (int32_t)(-((-(int64_t)p_cell + EXPAND_CHUNK - 1) / EXPAND_CHUNK));
}

bool chunk_has_cell(const ExpandChunk &p_chunk, int32_t p_slot) {
	if (p_chunk.grid != nullptr && p_chunk.grid_size > 0) {
		return p_chunk.grid[p_slot] > 0;
	}
	int64_t low = 0;
	int64_t high = p_chunk.sparse_size - 1;
	while (low <= high) {
		const int64_t middle = (low + high) >> 1;
		const int32_t slot = p_chunk.sparse_slots[middle];
		if (slot == p_slot) {
			return p_chunk.sparse_values[middle] > 0;
		}
		if (slot < p_slot) {
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	return false;
}

} // namespace

bool expand_offsets(const ExpandInput &p_input, ExpandOutput &r_output) {
	std::map<std::array<int32_t, 3>, ExpandChunk> existing;
	if (p_input.existing_only) {
		for (int64_t index = 0; index < p_input.chunk_count; index++) {
			const std::array<int32_t, 3> key = {
				p_input.locations[index * 3],
				p_input.locations[index * 3 + 1],
				p_input.locations[index * 3 + 2],
			};
			existing[key] = p_input.chunks[index];
		}
	}

	std::map<std::array<int32_t, 3>, int32_t> chunk_index;
	std::vector<std::array<int32_t, 3>> chunk_order;

	for (int64_t center_index = 0; center_index < p_input.center_count; center_index++) {
		const int32_t center_x = p_input.centers[center_index * 3];
		const int32_t center_y = p_input.centers[center_index * 3 + 1];
		const int32_t center_z = p_input.centers[center_index * 3 + 2];
		for (int64_t offset_index = 0; offset_index < p_input.offset_count; offset_index++) {
			const int64_t cell_x = (int64_t)center_x + p_input.offsets[offset_index * 3];
			const int64_t cell_y = (int64_t)center_y + p_input.offsets[offset_index * 3 + 1];
			const int64_t cell_z = (int64_t)center_z + p_input.offsets[offset_index * 3 + 2];
			if (cell_x < INT32_MIN || cell_x > INT32_MAX ||
					cell_y < INT32_MIN || cell_y > INT32_MAX ||
					cell_z < INT32_MIN || cell_z > INT32_MAX) {
				return false;
			}
			const int32_t x = (int32_t)cell_x;
			const int32_t y = (int32_t)cell_y;
			const int32_t z = (int32_t)cell_z;
			const int32_t chunk_x = floor_chunk(x);
			const int32_t chunk_y = floor_chunk(y);
			const int32_t chunk_z = floor_chunk(z);
			const int32_t local_x = x - chunk_x * EXPAND_CHUNK;
			const int32_t local_y = y - chunk_y * EXPAND_CHUNK;
			const int32_t local_z = z - chunk_z * EXPAND_CHUNK;
			const int32_t slot = local_x + (local_y << 4) + (local_z << 8);
			const std::array<int32_t, 3> key = { chunk_x, chunk_y, chunk_z };
			if (p_input.existing_only) {
				const auto found = existing.find(key);
				if (found == existing.end() || !chunk_has_cell(found->second, slot)) {
					continue;
				}
			}
			const int32_t id = p_input.offset_ids != nullptr ? p_input.offset_ids[offset_index] : p_input.uniform_id;
			int32_t index;
			const auto inserted = chunk_index.find(key);
			if (inserted == chunk_index.end()) {
				index = (int32_t)r_output.slots.size();
				chunk_index[key] = index;
				chunk_order.push_back(key);
				r_output.slots.emplace_back();
				r_output.ids.emplace_back();
			} else {
				index = inserted->second;
			}
			r_output.slots[index].push_back(slot);
			r_output.ids[index].push_back(id);
			r_output.cell_count++;
			if (p_input.cancel != nullptr && (r_output.cell_count & 0xFFFF) == 0) {
				if (!p_input.cancel(p_input.cancel_user, r_output.cell_count)) {
					r_output.canceled = true;
					return false;
				}
			}
		}
	}

	r_output.locations.reserve(chunk_order.size() * 3);
	for (const std::array<int32_t, 3> &key : chunk_order) {
		r_output.locations.push_back(key[0]);
		r_output.locations.push_back(key[1]);
		r_output.locations.push_back(key[2]);
	}
	return true;
}

} // namespace lve

#pragma once

#include "mesh_data.h"

#include <cstdint>

namespace lve {

constexpr int32_t CHUNK_SIZE = VOXEL_CHUNK_SIZE;

constexpr int32_t chunk_shift_of(int32_t p_size) {
	return p_size <= 1 ? 0 : 1 + chunk_shift_of(p_size / 2);
}

constexpr int32_t CHUNK_SHIFT = chunk_shift_of(CHUNK_SIZE);

// Matches the arithmetic shift that GDScript applies to a negative cell.
inline int32_t chunk_coordinate(int32_t p_cell) {
	if (p_cell >= 0) {
		return p_cell >> CHUNK_SHIFT;
	}
	return -(((-p_cell) + (CHUNK_SIZE - 1)) >> CHUNK_SHIFT);
}

} // namespace lve

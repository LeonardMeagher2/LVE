#pragma once

#include <cstdint>
#include <vector>

namespace lve {

inline void append_unit_square_order(std::vector<int32_t> &r_indices) {
	const int32_t order[6] = { 3, 0, 1, 1, 2, 3 };
	r_indices.insert(r_indices.end(), order, order + 6);
}

} // namespace lve

#pragma once

#include <cstdint>
#include <vector>

namespace lve {

struct PlanarLoops {
	std::vector<int32_t> points;
	std::vector<int32_t> counts;
};

bool planar_loops(const int32_t *p_cells, int64_t p_count, PlanarLoops &r_out);

} // namespace lve

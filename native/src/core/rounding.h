#pragma once

#include <cmath>
#include <cstdint>

namespace lve {

inline int32_t round_half_away(double p_value) {
	return (int32_t)std::llround(p_value);
}

}  // namespace lve

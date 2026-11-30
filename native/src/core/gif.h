#pragma once

#include <cstdint>
#include <vector>

namespace lve {

bool gif_lzw_encode(const uint8_t *p_indices, int64_t p_count, int p_min_code_size, std::vector<uint8_t> &r_out);

bool gif_index_image(const uint8_t *p_rgba, int64_t p_pixel_count, const int32_t *p_palette, int64_t p_palette_count, int p_alpha_threshold, std::vector<uint8_t> &r_out);

} // namespace lve

#include "gif.h"

#include <algorithm>

namespace lve {

namespace {

constexpr int MAX_CODE = 4096;
constexpr int MAX_CODE_BITS = 12;
constexpr int TABLE_BITS = 20;

class BitWriter {
public:
	explicit BitWriter(std::vector<uint8_t> &r_bytes) :
			bytes(r_bytes) {}

	void put(int p_code, int p_width) {
		bits |= (uint32_t)p_code << count;
		count += p_width;
		while (count >= 8) {
			bytes.push_back((uint8_t)(bits & 255));
			bits >>= 8;
			count -= 8;
		}
	}

	void flush() {
		if (count > 0) {
			bytes.push_back((uint8_t)(bits & 255));
			bits = 0;
			count = 0;
		}
	}

private:
	std::vector<uint8_t> &bytes;
	uint32_t bits = 0;
	int count = 0;
};

} // namespace

bool gif_lzw_encode(const uint8_t *p_indices, int64_t p_count, int p_min_code_size, std::vector<uint8_t> &r_out) {
	r_out.clear();
	if (p_min_code_size < 2 || p_min_code_size > 8) {
		return false;
	}
	if (p_count < 0 || (p_count > 0 && p_indices == nullptr)) {
		return false;
	}
	std::vector<int16_t> table((size_t)1 << TABLE_BITS, -1);
	BitWriter writer(r_out);
	const int clear = 1 << p_min_code_size;
	const int end = clear + 1;
	int code_size = p_min_code_size + 1;
	int next_code = end + 1;
	writer.put(clear, code_size);
	if (p_count == 0) {
		writer.put(end, code_size);
		writer.flush();
		return true;
	}
	int prefix = p_indices[0];
	for (int64_t index = 1; index < p_count; index++) {
		const int value = p_indices[index];
		const int key = (prefix << 8) | value;
		const int16_t stored = table[(size_t)key];
		if (stored >= 0) {
			prefix = stored;
			continue;
		}
		writer.put(prefix, code_size);
		if (next_code < MAX_CODE) {
			if (next_code == (1 << code_size) && code_size < MAX_CODE_BITS) {
				code_size += 1;
			}
			table[(size_t)key] = (int16_t)next_code;
			next_code += 1;
		} else {
			writer.put(clear, code_size);
			std::fill(table.begin(), table.end(), (int16_t)-1);
			code_size = p_min_code_size + 1;
			next_code = end + 1;
		}
		prefix = value;
	}
	writer.put(prefix, code_size);
	writer.put(end, code_size);
	writer.flush();
	return true;
}

bool gif_index_image(const uint8_t *p_rgba, int64_t p_pixel_count, const int32_t *p_palette, int64_t p_palette_count, int p_alpha_threshold, std::vector<uint8_t> &r_out) {
	r_out.clear();
	if (p_pixel_count < 0 || (p_pixel_count > 0 && p_rgba == nullptr)) {
		return false;
	}
	if (p_palette_count < 1 || p_palette == nullptr) {
		return false;
	}
	r_out.resize((size_t)p_pixel_count);
	for (int64_t pixel = 0; pixel < p_pixel_count; pixel++) {
		const uint8_t *rgba = p_rgba + pixel * 4;
		if ((int)rgba[3] < p_alpha_threshold) {
			r_out[(size_t)pixel] = 0;
			continue;
		}
		const int red = rgba[0];
		const int green = rgba[1];
		const int blue = rgba[2];
		int best = 0;
		int best_distance = 1 << 30;
		for (int64_t index = 1; index < p_palette_count; index++) {
			const int32_t entry = p_palette[index];
			const int dr = red - (entry & 255);
			const int dg = green - ((entry >> 8) & 255);
			const int db = blue - ((entry >> 16) & 255);
			const int distance = dr * dr + dg * dg + db * db;
			if (distance < best_distance) {
				best_distance = distance;
				best = (int)index;
			}
		}
		r_out[(size_t)pixel] = (uint8_t)best;
	}
	return true;
}

} // namespace lve

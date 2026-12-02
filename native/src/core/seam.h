#pragma once

#include "dissolve_rule.h"
#include "vec_math.h"

#include <cstdint>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace lve {

inline std::vector<uint8_t> seam_vertices(
		const std::vector<Vec3> &p_positions,
		const std::vector<int32_t> &p_indices,
		const std::vector<Vec3> &p_triangle_normals,
		double p_crease_cosine,
		std::unordered_set<int64_t> &r_edges) {
	const size_t count = p_positions.size();
	std::vector<uint8_t> seam(count, 0);
	std::unordered_map<int64_t, int64_t> edges;
	const size_t triangle_count = p_indices.size() / 3;
	for (size_t triangle = 0; triangle < triangle_count; triangle++) {
		const size_t base = triangle * 3;
		for (int corner = 0; corner < 3; corner++) {
			const int32_t first = p_indices[base + (size_t)corner];
			const int32_t second = p_indices[base + (size_t)((corner + 1) % 3)];
			if (first == second) {
				continue;
			}
			const int32_t low = first < second ? first : second;
			const int32_t high = first < second ? second : first;
			const int64_t key = ((int64_t)low << 32) | (uint32_t)high;
			auto found = edges.find(key);
			if (found == edges.end()) {
				edges.emplace(key, (int64_t)triangle);
				continue;
			}
			if (found->second < 0) {
				seam[(size_t)low] = 1;
				seam[(size_t)high] = 1;
				continue;
			}
			const int64_t other = found->second;
			if (!dissolve::cosine_allows(dot(p_triangle_normals[(size_t)other], p_triangle_normals[triangle]), p_crease_cosine)) {
				seam[(size_t)low] = 1;
				seam[(size_t)high] = 1;
			}
			found->second = -1;
		}
	}
	for (auto &entry : edges) {
		if (entry.second < 0) {
			continue;
		}
		seam[(size_t)(entry.first >> 32)] = 1;
		seam[(size_t)(entry.first & 0xFFFFFFFF)] = 1;
	}
	std::unordered_map<Vec3i, int32_t, Vec3iHash, Vec3iEqual> known;
	for (size_t index = 0; index < p_positions.size(); index++) {
		const Vec3i key = position_key(p_positions[index]);
		auto found = known.find(key);
		if (found != known.end()) {
			seam[index] = 1;
			seam[(size_t)found->second] = 1;
		} else {
			known.emplace(key, (int32_t)index);
		}
	}
	r_edges.clear();
	for (auto &entry : edges) {
		r_edges.insert(entry.first);
	}
	return seam;
}

} // namespace lve

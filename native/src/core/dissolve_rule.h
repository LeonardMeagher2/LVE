#pragma once

#include "vec_math.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace lve {

namespace dissolve {

constexpr int LINK_MINIMUM = 3;
constexpr double CREASE_COSINE = 0.9063077870366499;
constexpr double NORMAL_COSINE = 0.9902680687415704;
constexpr double COLOUR_LIMIT = 0.02;
constexpr double PLANAR_LIMIT = 0.2;
constexpr double QUALITY_LIMIT = 0.022;
constexpr double AREA_LIMIT = 0.000001;
constexpr double FAN_AREA_LIMIT = AREA_LIMIT * 4.0;
constexpr double SEPARATION_COSINE = -0.999;
constexpr float ZERO_LENGTH = 0.0000000001f;
constexpr double ZERO_WINDING = 0.0000000000000001;
constexpr double COVER_MARGIN = -0.001;
constexpr double SPREAD_TIE = 0.0000001;

inline bool links_allow(int p_count, int p_link_limit) {
	return p_count >= LINK_MINIMUM && p_count <= p_link_limit;
}

inline bool links_reach_minimum(int p_count) {
	return p_count >= LINK_MINIMUM;
}

inline bool length_allows(float p_length_squared) {
	return p_length_squared >= ZERO_LENGTH;
}

inline bool winding_allows(double p_length_squared) {
	return p_length_squared >= ZERO_WINDING;
}

inline bool cosine_allows(float p_dot, double p_cosine) {
	return (double)p_dot >= p_cosine;
}

inline bool opposite_allows(float p_dot) {
	return (double)p_dot <= SEPARATION_COSINE;
}

inline double colour_error(Col p_colour, Col p_removed) {
	const double red = std::fabs((double)p_colour.r - (double)p_removed.r);
	const double green = std::fabs((double)p_colour.g - (double)p_removed.g);
	const double blue = std::fabs((double)p_colour.b - (double)p_removed.b);
	return std::max(std::max(red, green), blue);
}

inline bool colour_allows(Col p_colour, Col p_removed, double p_limit) {
	return colour_error(p_colour, p_removed) <= p_limit;
}

inline bool normal_allows(Vec3 p_blended, Vec3 p_removed, double p_cosine) {
	if (!length_allows(length_squared(p_blended))) {
		return false;
	}
	return cosine_allows(dot(normalized(p_blended), p_removed), p_cosine);
}

inline bool planar_allows(double p_offset, double p_limit) {
	return p_offset <= p_limit;
}

inline bool area_allows(double p_area, double p_limit) {
	return p_area > p_limit;
}

inline bool fan_area_allows(double p_area) {
	return std::fabs(p_area) >= FAN_AREA_LIMIT;
}

inline bool covers(Vec2 p_flat_point, Vec2 p_a, Vec2 p_b, Vec2 p_c, double p_area, double &r_first, double &r_middle, double &r_last) {
	const Vec2 offset = p_flat_point - p_a;
	r_middle = (double)cross(offset, p_c - p_a) / p_area;
	r_last = (double)cross(p_b - p_a, offset) / p_area;
	r_first = 1.0 - r_middle - r_last;
	return r_first > COVER_MARGIN && r_middle > COVER_MARGIN && r_last > COVER_MARGIN;
}

struct Weights {
	double first;
	double middle;
	double last;
};

inline Weights blend_weights(Vec3 p_a, Vec3 p_b, Vec3 p_c, Vec3 p_removed, Vec3 p_winding, double p_winding_squared, bool &r_found) {
	const Vec3 side = p_removed - p_a;
	double middle = clampd((double)dot(cross(p_c - p_a, side), p_winding) / p_winding_squared, 0.0, 1.0);
	double last = clampd((double)dot(cross(p_b - p_a, side), p_winding) / p_winding_squared, 0.0, 1.0);
	double first = clampd(1.0 - middle - last, 0.0, 1.0);
	const double total = first + middle + last;
	Weights weights = { 0.0, 0.0, 0.0 };
	if (total <= 0.0) {
		r_found = false;
		return weights;
	}
	const double inverse = 1.0 / total;
	weights.first = first * inverse;
	weights.middle = middle * inverse;
	weights.last = last * inverse;
	r_found = true;
	return weights;
}

struct Fan {
	const Vec3 *points;
	const Vec3 *normals;
	const Col *colours;
	const Vec2 *flat;
	Vec2 flat_point;
	Vec3 removed_position;
	Vec3 removed_normal;
	Col removed_colour;
	Vec3 outward;
	double normal_cosine;
};

struct FanVerdict {
	double spread;
	double quality;
	bool covers;
};

inline bool fan_cut(const Fan &p_fan, int p_first, int p_middle, int p_last, FanVerdict &r_verdict) {
	const Vec2 a = p_fan.flat[(size_t)p_first];
	const Vec2 b = p_fan.flat[(size_t)p_middle];
	const Vec2 c = p_fan.flat[(size_t)p_last];
	const double area = (double)cross(b - a, c - a);
	if (!area_allows(area, AREA_LIMIT)) {
		return false;
	}
	const double squared = (double)distance_squared_to(a, b) + (double)distance_squared_to(b, c) + (double)distance_squared_to(c, a);
	const double quality = area / squared;
	if (quality < QUALITY_LIMIT) {
		return false;
	}
	double flat_first = 0.0;
	double flat_middle = 0.0;
	double flat_last = 0.0;
	if (covers(p_fan.flat_point, a, b, c, area, flat_first, flat_middle, flat_last)) {
		const Vec3 point_a = p_fan.points[(size_t)p_first];
		const Vec3 point_b = p_fan.points[(size_t)p_middle];
		const Vec3 point_c = p_fan.points[(size_t)p_last];
		const Vec3 winding = cross(point_b - point_a, point_c - point_a);
		const double winding_squared = (double)length_squared(winding);
		if (!winding_allows(winding_squared)) {
			return false;
		}
		bool found = false;
		const Weights weights = blend_weights(point_a, point_b, point_c, p_fan.removed_position, winding, winding_squared, found);
		if (!found) {
			return false;
		}
		const Vec3 blended = p_fan.normals[(size_t)p_first] * (float)weights.first +
				p_fan.normals[(size_t)p_middle] * (float)weights.middle +
				p_fan.normals[(size_t)p_last] * (float)weights.last;
		if (!normal_allows(blended, p_fan.removed_normal, p_fan.normal_cosine)) {
			return false;
		}
		const Col colour = p_fan.colours[(size_t)p_first] * (float)weights.first +
				p_fan.colours[(size_t)p_middle] * (float)weights.middle +
				p_fan.colours[(size_t)p_last] * (float)weights.last;
		if (!colour_allows(colour, p_fan.removed_colour, COLOUR_LIMIT)) {
			return false;
		}
	}
	const Vec3 normal_first = p_fan.normals[(size_t)p_first];
	const Vec3 normal_second = p_fan.normals[(size_t)p_middle];
	const Vec3 normal_third = p_fan.normals[(size_t)p_last];
	double spread = 2.0 - 2.0 * (double)dot(normal_first, normal_second);
	spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_second, normal_third));
	spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_third, normal_first));
	r_verdict.spread = spread;
	r_verdict.quality = quality;
	return true;
}

inline bool fan_triangle(const Fan &p_fan, int p_first, int p_middle, int p_last, FanVerdict &r_verdict) {
	const Vec3 point_a = p_fan.points[(size_t)p_first];
	const Vec3 point_b = p_fan.points[(size_t)p_middle];
	const Vec3 point_c = p_fan.points[(size_t)p_last];
	const Vec3 winding = cross(point_b - point_a, point_c - point_a);
	if ((double)dot(winding, p_fan.outward) >= 0.0) {
		return false;
	}
	const double squared = (double)length_squared(winding);
	if (!winding_allows(squared)) {
		return false;
	}
	const Vec2 a = p_fan.flat[(size_t)p_first];
	const Vec2 b = p_fan.flat[(size_t)p_middle];
	const Vec2 c = p_fan.flat[(size_t)p_last];
	const double area = (double)cross(b - a, c - a);
	if (!area_allows(area, AREA_LIMIT)) {
		return false;
	}
	double flat_first = 0.0;
	double flat_middle = 0.0;
	double flat_last = 0.0;
	r_verdict.covers = covers(p_fan.flat_point, a, b, c, area, flat_first, flat_middle, flat_last);
	if (!r_verdict.covers) {
		return true;
	}
	bool found = false;
	const Weights weights = blend_weights(point_a, point_b, point_c, p_fan.removed_position, winding, squared, found);
	if (!found) {
		return false;
	}
	const Vec3 blended = p_fan.normals[(size_t)p_first] * (float)weights.first +
			p_fan.normals[(size_t)p_middle] * (float)weights.middle +
			p_fan.normals[(size_t)p_last] * (float)weights.last;
	if (!normal_allows(blended, p_fan.removed_normal, p_fan.normal_cosine)) {
		return false;
	}
	const Col colour = p_fan.colours[(size_t)p_first] * (float)weights.first +
			p_fan.colours[(size_t)p_middle] * (float)weights.middle +
			p_fan.colours[(size_t)p_last] * (float)weights.last;
	return colour_allows(colour, p_fan.removed_colour, COLOUR_LIMIT);
}

namespace detail {

// Assumes a counter-clockwise loop. With a clockwise loop every point tests
// as clear and the ear can cross the loop. fan_triangulate reaches this only
// after a turn is not positive, and both callers normalise the loop area
// before they triangulate, so the loops that arrive here are counter-clockwise.
inline bool ear_clear(const Fan &p_fan, int p_position, const std::vector<int32_t> &p_remaining) {
	const int size = (int)p_remaining.size();
	const Vec2 a = p_fan.flat[(size_t)p_remaining[(size_t)((p_position + size - 1) % size)]];
	const Vec2 b = p_fan.flat[(size_t)p_remaining[(size_t)p_position]];
	const Vec2 c = p_fan.flat[(size_t)p_remaining[(size_t)((p_position + 1) % size)]];
	for (int index = 0; index < size; index++) {
		if (index == p_position || index == (p_position + size - 1) % size || index == (p_position + 1) % size) {
			continue;
		}
		const Vec2 point = p_fan.flat[(size_t)p_remaining[(size_t)index]];
		if ((double)cross(b - a, point - a) > 0.0 && (double)cross(c - b, point - b) > 0.0 && (double)cross(a - c, point - c) > 0.0) {
			return false;
		}
	}
	return true;
}

inline std::vector<int32_t> ear_triangulation(const Fan &p_fan, int p_count, FanVerdict &r_verdict) {
	std::vector<int32_t> remaining;
	remaining.reserve((size_t)p_count);
	for (int index = 0; index < p_count; index++) {
		remaining.push_back(index);
	}
	std::vector<int32_t> list;
	while (remaining.size() > 3) {
		const int size = (int)remaining.size();
		int chosen = -1;
		std::vector<uint8_t> tried((size_t)size, 0);
		while (chosen < 0) {
			int best_position = -1;
			double best_spread = INFINITY;
			double best_quality = -1.0;
			for (int position = 0; position < size; position++) {
				if (tried[(size_t)position] != 0) {
					continue;
				}
				if (!fan_cut(p_fan, remaining[(size_t)((position + size - 1) % size)], remaining[(size_t)position], remaining[(size_t)((position + 1) % size)], r_verdict)) {
					tried[(size_t)position] = 1;
					continue;
				}
				const double spread = r_verdict.spread;
				const double quality = r_verdict.quality;
				if (size == 4) {
					const int32_t tail_first = remaining[(size_t)((position + 1) % size)];
					const int32_t tail_second = remaining[(size_t)((position + 2) % size)];
					const int32_t tail_last = remaining[(size_t)((position + 3) % size)];
					if (!fan_cut(p_fan, tail_first, tail_second, tail_last, r_verdict)) {
						tried[(size_t)position] = 1;
						continue;
					}
				}
				if (spread < best_spread - SPREAD_TIE || (spread < best_spread + SPREAD_TIE && quality > best_quality + SPREAD_TIE)) {
					best_spread = spread;
					best_quality = quality;
					best_position = position;
				}
			}
			if (best_position < 0) {
				return {};
			}
			if (!ear_clear(p_fan, best_position, remaining)) {
				tried[(size_t)best_position] = 1;
				continue;
			}
			chosen = best_position;
		}
		list.push_back(remaining[(size_t)((chosen + size - 1) % size)]);
		list.push_back(remaining[(size_t)chosen]);
		list.push_back(remaining[(size_t)((chosen + 1) % size)]);
		remaining.erase(remaining.begin() + chosen);
	}
	if (!fan_cut(p_fan, remaining[0], remaining[1], remaining[2], r_verdict)) {
		return {};
	}
	list.push_back(remaining[0]);
	list.push_back(remaining[1]);
	list.push_back(remaining[2]);
	return list;
}

}  // namespace detail

inline std::vector<int32_t> fan_triangulate(const Fan &p_fan, int p_count, FanVerdict &r_verdict) {
	if (p_count < 3) {
		return {};
	}
	if (p_count == 3) {
		if (!fan_cut(p_fan, 0, 1, 2, r_verdict)) {
			return {};
		}
		return { 0, 1, 2 };
	}
	for (int index = 0; index < p_count; index++) {
		const Vec2 first = p_fan.flat[(size_t)index];
		const Vec2 second = p_fan.flat[(size_t)((index + 1) % p_count)];
		const Vec2 third = p_fan.flat[(size_t)((index + 2) % p_count)];
		if ((double)cross(second - first, third - second) <= 0.0) {
			return detail::ear_triangulation(p_fan, p_count, r_verdict);
		}
	}
	int first = -1;
	int second = -1;
	int third = -1;
	double first_distance = INFINITY;
	double second_distance = INFINITY;
	double third_distance = INFINITY;
	for (int index = 0; index < p_count; index++) {
		const double distance = (double)distance_squared_to(p_fan.flat[(size_t)index], p_fan.flat_point);
		if (distance < first_distance) {
			third = second;
			third_distance = second_distance;
			second = first;
			second_distance = first_distance;
			first = index;
			first_distance = distance;
		} else if (distance < second_distance) {
			third = second;
			third_distance = second_distance;
			second = index;
			second_distance = distance;
		} else if (distance < third_distance) {
			third = index;
			third_distance = distance;
		}
	}
	int best_apex = -1;
	double best_spread = INFINITY;
	double best_quality = -1.0;
	const int apexes[3] = { first, second, third };
	for (int apex_index = 0; apex_index < 3; apex_index++) {
		const int apex = apexes[apex_index];
		if (apex < 0) {
			continue;
		}
		double spread = 0.0;
		double quality = 1.0;
		bool valid = true;
		for (int step = 1; step < p_count - 1; step++) {
			if (!fan_cut(p_fan, apex, (apex + step) % p_count, (apex + step + 1) % p_count, r_verdict)) {
				valid = false;
				break;
			}
			spread = std::max(spread, r_verdict.spread);
			quality = std::min(quality, r_verdict.quality);
		}
		if (!valid) {
			continue;
		}
		if (spread < best_spread - SPREAD_TIE || (spread < best_spread + SPREAD_TIE && quality > best_quality + SPREAD_TIE)) {
			best_spread = spread;
			best_quality = quality;
			best_apex = apex;
		}
	}
	if (best_apex < 0) {
		return detail::ear_triangulation(p_fan, p_count, r_verdict);
	}
	std::vector<int32_t> list((size_t)(p_count - 2) * 3);
	size_t cursor = 0;
	for (int step = 1; step < p_count - 1; step++) {
		list[cursor] = best_apex;
		list[cursor + 1] = (best_apex + step) % p_count;
		list[cursor + 2] = (best_apex + step + 1) % p_count;
		cursor += 3;
	}
	return list;
}

}  // namespace dissolve

}  // namespace lve

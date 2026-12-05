#pragma once

#include "rounding.h"

#include <cmath>
#include <cstddef>
#include <cstdint>

namespace lve {

struct Vec2 {
	float x = 0.0f;
	float y = 0.0f;
};

struct Vec3 {
	float x = 0.0f;
	float y = 0.0f;
	float z = 0.0f;
};

struct Vec3i {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;
};

struct Vec4i {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;
	int32_t w = 0;
};

struct Col {
	float r = 0.0f;
	float g = 0.0f;
	float b = 0.0f;
	float a = 0.0f;
};

inline Vec2 vec2(float p_x, float p_y) {
	Vec2 value = { p_x, p_y };
	return value;
}

inline Vec3 vec3(float p_x, float p_y, float p_z) {
	Vec3 value = { p_x, p_y, p_z };
	return value;
}

inline Vec3i vec3i(int32_t p_x, int32_t p_y, int32_t p_z) {
	Vec3i value = { p_x, p_y, p_z };
	return value;
}

inline Vec4i vec4i(int32_t p_x, int32_t p_y, int32_t p_z, int32_t p_w) {
	Vec4i value = { p_x, p_y, p_z, p_w };
	return value;
}

inline Col col4(float p_r, float p_g, float p_b, float p_a) {
	Col value = { p_r, p_g, p_b, p_a };
	return value;
}

inline Vec2 operator+(Vec2 p_a, Vec2 p_b) { return vec2(p_a.x + p_b.x, p_a.y + p_b.y); }
inline Vec2 operator-(Vec2 p_a, Vec2 p_b) { return vec2(p_a.x - p_b.x, p_a.y - p_b.y); }
inline Vec2 operator*(Vec2 p_a, float p_b) { return vec2(p_a.x * p_b, p_a.y * p_b); }
inline Vec2 operator/(Vec2 p_a, float p_b) { return vec2(p_a.x / p_b, p_a.y / p_b); }

inline Vec3 operator+(Vec3 p_a, Vec3 p_b) { return vec3(p_a.x + p_b.x, p_a.y + p_b.y, p_a.z + p_b.z); }
inline Vec3 operator-(Vec3 p_a, Vec3 p_b) { return vec3(p_a.x - p_b.x, p_a.y - p_b.y, p_a.z - p_b.z); }
inline Vec3 operator*(Vec3 p_a, float p_b) { return vec3(p_a.x * p_b, p_a.y * p_b, p_a.z * p_b); }
inline Vec3 operator/(Vec3 p_a, float p_b) { return vec3(p_a.x / p_b, p_a.y / p_b, p_a.z / p_b); }
inline Vec3 operator-(Vec3 p_a) { return vec3(-p_a.x, -p_a.y, -p_a.z); }

inline Vec3i operator+(Vec3i p_a, Vec3i p_b) { return vec3i(p_a.x + p_b.x, p_a.y + p_b.y, p_a.z + p_b.z); }
inline Vec3i operator-(Vec3i p_a, Vec3i p_b) { return vec3i(p_a.x - p_b.x, p_a.y - p_b.y, p_a.z - p_b.z); }
inline Vec3i operator*(Vec3i p_a, int32_t p_b) { return vec3i(p_a.x * p_b, p_a.y * p_b, p_a.z * p_b); }
inline bool operator==(Vec3i p_a, Vec3i p_b) { return p_a.x == p_b.x && p_a.y == p_b.y && p_a.z == p_b.z; }
inline bool operator==(Vec4i p_a, Vec4i p_b) { return p_a.x == p_b.x && p_a.y == p_b.y && p_a.z == p_b.z && p_a.w == p_b.w; }

inline Col operator+(Col p_a, Col p_b) { return col4(p_a.r + p_b.r, p_a.g + p_b.g, p_a.b + p_b.b, p_a.a + p_b.a); }
inline Col operator*(Col p_a, float p_b) { return col4(p_a.r * p_b, p_a.g * p_b, p_a.b * p_b, p_a.a * p_b); }

inline float dot(Vec2 p_a, Vec2 p_b) {
	const float x = p_a.x * p_b.x;
	const float y = p_a.y * p_b.y;
	return x + y;
}

inline float cross(Vec2 p_a, Vec2 p_b) {
	const float first = p_a.x * p_b.y;
	const float second = p_a.y * p_b.x;
	return first - second;
}

inline float length_squared(Vec2 p_value) { return dot(p_value, p_value); }
inline float length(Vec2 p_value) { return std::sqrt(length_squared(p_value)); }
inline float distance_squared_to(Vec2 p_a, Vec2 p_b) { return length_squared(p_a - p_b); }
inline float distance_to(Vec2 p_a, Vec2 p_b) { return length(p_a - p_b); }

inline float dot(Vec3 p_a, Vec3 p_b) {
	const float x = p_a.x * p_b.x;
	const float y = p_a.y * p_b.y;
	const float z = p_a.z * p_b.z;
	return x + y + z;
}

inline Vec3 cross(Vec3 p_a, Vec3 p_b) {
	const float first_x = p_a.y * p_b.z;
	const float second_x = p_a.z * p_b.y;
	const float first_y = p_a.z * p_b.x;
	const float second_y = p_a.x * p_b.z;
	const float first_z = p_a.x * p_b.y;
	const float second_z = p_a.y * p_b.x;
	return vec3(first_x - second_x, first_y - second_y, first_z - second_z);
}

inline float length_squared(Vec3 p_value) { return dot(p_value, p_value); }
inline float length(Vec3 p_value) { return std::sqrt(length_squared(p_value)); }
inline float distance_squared_to(Vec3 p_a, Vec3 p_b) { return length_squared(p_a - p_b); }
inline float distance_to(Vec3 p_a, Vec3 p_b) { return length(p_a - p_b); }

inline Vec3 normalized(Vec3 p_value) {
	const float squared = length_squared(p_value);
	if (squared == 0.0f) {
		return vec3(0.0f, 0.0f, 0.0f);
	}
	const float magnitude = std::sqrt(squared);
	return p_value / magnitude;
}

inline bool is_zero_approx(Vec3 p_value) {
	const float epsilon = 0.00001f;
	return std::fabs(p_value.x) < epsilon && std::fabs(p_value.y) < epsilon && std::fabs(p_value.z) < epsilon;
}

inline Vec3 lerp(Vec3 p_from, Vec3 p_to, float p_weight) {
	return p_from + (p_to - p_from) * p_weight;
}

inline Vec2 lerp(Vec2 p_from, Vec2 p_to, float p_weight) {
	return p_from + (p_to - p_from) * p_weight;
}

inline int32_t position_key_component(float p_value) {
	return (int32_t)std::llround((double)p_value * 1024.0);
}

inline Vec3i position_key(Vec3 p_point) {
	return vec3i(position_key_component(p_point.x), position_key_component(p_point.y), position_key_component(p_point.z));
}

inline Vec3i normal_key(Vec3 p_normal) {
	return position_key(p_normal);
}

inline double clampd(double p_value, double p_min, double p_max) {
	return p_value < p_min ? p_min : (p_value > p_max ? p_max : p_value);
}

struct Vec3iHash {
	size_t operator()(const Vec3i &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct Vec3iEqual {
	bool operator()(const Vec3i &p_first, const Vec3i &p_second) const {
		return p_first == p_second;
	}
};

struct Vec4iHash {
	size_t operator()(const Vec4i &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.w) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct Vec4iEqual {
	bool operator()(const Vec4i &p_first, const Vec4i &p_second) const {
		return p_first == p_second;
	}
};

}  // namespace lve

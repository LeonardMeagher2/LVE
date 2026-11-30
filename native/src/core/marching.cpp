#include "marching.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace lve {

namespace {

constexpr int CHUNK = VOXEL_CHUNK_SIZE;
constexpr int MESH_PADDING = 2;
constexpr int SAMPLE_PADDING = MARCH_SAMPLE_PADDING;
constexpr int SAMPLE_SIZE = MARCH_SAMPLE_SIZE;
constexpr int FIELD_RADIUS = 2;
constexpr int FIELD_SIZE = SAMPLE_SIZE + FIELD_RADIUS * 2;
constexpr int FIELD_PADDING = SAMPLE_PADDING + FIELD_RADIUS;
constexpr int FACE_COUNT = 6;
constexpr int EDGE_COUNT = 12;
constexpr int TOTAL_EDGES = EDGE_COUNT + FACE_COUNT * 2;
constexpr int DEGENERATE_NORMAL_KEY = -999999;
constexpr double DISSOLVE_CREASE_COSINE = 0.9063077870366499;
constexpr double DISSOLVE_NORMAL_COSINE = 0.9902680687415704;
constexpr double DISSOLVE_COLOUR_LIMIT = 0.02;
constexpr double DISSOLVE_PLANAR_LIMIT = 0.2;
constexpr double DISSOLVE_QUALITY_LIMIT = 0.022;
constexpr double DISSOLVE_AREA_LIMIT = 0.000001;

const int FACE_CORNERS[FACE_COUNT][4] = {
	{ 0, 1, 3, 2 },
	{ 4, 5, 7, 6 },
	{ 0, 2, 6, 4 },
	{ 1, 3, 7, 5 },
	{ 0, 4, 5, 1 },
	{ 2, 3, 7, 6 },
};

const int FACE_EDGES[FACE_COUNT][4] = {
	{ 0, 1, 2, 3 },
	{ 4, 5, 6, 7 },
	{ 3, 11, 7, 8 },
	{ 1, 10, 5, 9 },
	{ 8, 4, 9, 0 },
	{ 2, 10, 6, 11 },
};

const int FACE_AXES[3] = { 2, 0, 1 };

const int EDGE_CORNERS[EDGE_COUNT][2] = {
	{ 0, 1 }, { 1, 3 }, { 3, 2 }, { 2, 0 },
	{ 4, 5 }, { 5, 7 }, { 7, 6 }, { 6, 4 },
	{ 0, 4 }, { 1, 5 }, { 3, 7 }, { 2, 6 },
};

const int CORNER_OFFSETS[8][3] = {
	{ 0, 0, 0 }, { 1, 0, 0 }, { 0, 1, 0 }, { 1, 1, 0 },
	{ 0, 0, 1 }, { 1, 0, 1 }, { 0, 1, 1 }, { 1, 1, 1 },
};

const int COMPONENT_STEPS[4] = { -1, 1, -4, 4 };

struct Vec2 {
	float x;
	float y;
};

struct Vec3 {
	float x;
	float y;
	float z;
};

struct Vec3i {
	int32_t x;
	int32_t y;
	int32_t z;
};

struct Col {
	float r;
	float g;
	float b;
	float a;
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
	const float magnitude = length(p_value);
	return p_value / magnitude;
}

inline Vec3 lerp(Vec3 p_from, Vec3 p_to, float p_weight) {
	return p_from + (p_to - p_from) * p_weight;
}

inline Vec2 lerp(Vec2 p_from, Vec2 p_to, float p_weight) {
	return p_from + (p_to - p_from) * p_weight;
}

inline int round_int(double p_value) { return (int)std::llround(p_value); }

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

inline int32_t sign_int(int32_t p_value) {
	return p_value > 0 ? 1 : (p_value < 0 ? -1 : 0);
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

inline int edge_faces_bits(int p_edge, int p_face) {
	return (1 << p_face);
}

int diagonal_faces(int p_bits) {
	int mask = 0;
	for (int face = 0; face < FACE_COUNT; face++) {
		int solid[4];
		int solid_count = 0;
		for (int index = 0; index < 4; index++) {
			if (p_bits & (1 << FACE_CORNERS[face][index])) {
				solid[solid_count++] = index;
			}
		}
		if (solid_count != 2) {
			continue;
		}
		const int first = solid[0];
		const int second = solid[1];
		const bool adjacent = (first + 1) % 4 == second || (second + 1) % 4 == first;
		if (adjacent) {
			continue;
		}
		mask |= 1 << face;
	}
	return mask;
}

bool opposite_pair_for(int p_bits) {
	int solid[8];
	int solid_count = 0;
	for (int corner = 0; corner < 8; corner++) {
		if (p_bits & (1 << corner)) {
			solid[solid_count++] = corner;
		}
	}
	if (solid_count != 2) {
		return false;
	}
	const int *first = CORNER_OFFSETS[solid[0]];
	const int *second = CORNER_OFFSETS[solid[1]];
	return first[0] + second[0] == 1 && first[1] + second[1] == 1 && first[2] + second[2] == 1;
}

bool key_before(const std::vector<float> &p_first, const std::vector<float> &p_second) {
	const size_t count = p_first.size() < p_second.size() ? p_first.size() : p_second.size();
	for (size_t index = 0; index < count; index++) {
		if ((double)p_first[index] < (double)p_second[index] - 0.0000001) {
			return true;
		}
		if ((double)p_first[index] > (double)p_second[index] + 0.0000001) {
			return false;
		}
	}
	return p_first.size() < p_second.size();
}

bool point_in_triangle(Vec2 p_point, Vec2 p_first, Vec2 p_second, Vec2 p_third) {
	const float first_side = cross(p_second - p_first, p_point - p_first);
	const float second_side = cross(p_third - p_second, p_point - p_second);
	const float third_side = cross(p_first - p_third, p_point - p_third);
	const bool positive = first_side >= 0.0f && second_side >= 0.0f && third_side >= 0.0f;
	const bool negative = first_side <= 0.0f && second_side <= 0.0f && third_side <= 0.0f;
	return positive || negative;
}

bool is_ear(const std::vector<Vec2> &p_flat, const std::vector<int32_t> &p_order, int p_previous, int p_current, int p_next, double p_orientation) {
	const Vec2 first = p_flat[p_previous];
	const Vec2 middle = p_flat[p_current];
	const Vec2 last = p_flat[p_next];
	const float turn = cross(middle - first, last - middle);
	if ((double)turn * p_orientation <= 0.0) {
		return false;
	}
	for (size_t index = 0; index < p_order.size(); index++) {
		const int32_t candidate = p_order[index];
		if (candidate == p_previous || candidate == p_current || candidate == p_next) {
			continue;
		}
		if (point_in_triangle(p_flat[candidate], first, middle, last)) {
			return false;
		}
	}
	return true;
}

struct CanonicalLoop {
	std::vector<int32_t> edges;
	std::vector<Vec3> points;
};

CanonicalLoop canonical_loop(const std::vector<int32_t> &p_loop, const std::vector<Vec3> &p_points) {
	const int count = (int)p_loop.size();
	std::vector<float> best_key;
	std::vector<int32_t> best_edges;
	std::vector<Vec3> best_points;
	for (int reflected = 0; reflected < 2; reflected++) {
		for (int direction = 0; direction < 2; direction++) {
			for (int rotation = 0; rotation < count; rotation++) {
				std::vector<float> key;
				std::vector<int32_t> edges;
				std::vector<Vec3> ordered;
				key.reserve((size_t)count * 3);
				edges.reserve((size_t)count);
				ordered.reserve((size_t)count);
				for (int step = 0; step < count; step++) {
					const int index = direction == 0 ? (rotation + step) % count : (rotation - step + count * count) % count;
					Vec3 point = p_points[index];
					if (reflected == 1) {
						point = vec3((float)(1.0 - (double)point.x), point.y, point.z);
					}
					edges.push_back(p_loop[index]);
					ordered.push_back(point);
					key.push_back((float)(std::round((double)point.x * 1024.0) / 1024.0));
					key.push_back((float)(std::round((double)point.y * 1024.0) / 1024.0));
					key.push_back((float)(std::round((double)point.z * 1024.0) / 1024.0));
				}
				if (best_key.empty() || key_before(key, best_key)) {
					best_key = key;
					best_edges = edges;
					best_points = ordered;
				}
			}
		}
	}
	CanonicalLoop result;
	result.edges = best_edges.empty() ? p_loop : best_edges;
	result.points = best_points.empty() ? p_points : best_points;
	return result;
}

std::vector<float> split_intrinsic_key(const std::vector<Vec3> &p_points, const int p_order[4]) {
	const int triangles[2][3] = {
		{ p_order[0], p_order[1], p_order[2] },
		{ p_order[0], p_order[2], p_order[3] },
	};
	std::array<float, 3> keys[2];
	for (int triangle = 0; triangle < 2; triangle++) {
		std::array<float, 3> lengths;
		for (int index = 0; index < 3; index++) {
			lengths[(size_t)index] = distance_to(p_points[triangles[triangle][index]], p_points[triangles[triangle][(index + 1) % 3]]);
		}
		std::sort(lengths.begin(), lengths.end());
		keys[triangle] = lengths;
	}
	bool ordered = true;
	for (int index = 0; index < 3; index++) {
		const double difference = std::fabs((double)keys[0][(size_t)index] - (double)keys[1][(size_t)index]);
		if (difference > 0.0001) {
			ordered = keys[0][(size_t)index] < keys[1][(size_t)index];
			break;
		}
	}
	if (!ordered) {
		std::swap(keys[0], keys[1]);
	}
	std::vector<float> key;
	key.reserve(6);
	for (int triangle = 0; triangle < 2; triangle++) {
		for (int index = 0; index < 3; index++) {
			const double length_value = (double)keys[triangle][(size_t)index];
			key.push_back((float)(std::round(length_value * 10000.0) / 10000.0));
		}
	}
	return key;
}

std::vector<int32_t> triangulate_loop(const std::vector<int32_t> &p_source, const int *p_edge_faces);

bool face_aligned(const std::vector<int32_t> &p_loop, const int *p_edge_faces) {
	int common = 63;
	for (size_t index = 0; index < p_loop.size(); index++) {
		common &= p_edge_faces[p_loop[index]];
	}
	return common != 0;
}

std::vector<int32_t> triangulate_loop(const std::vector<int32_t> &p_source, const int *p_edge_faces) {
	std::vector<int32_t> triangles;
	std::vector<int32_t> loop = p_source;
	if (loop.size() < 3) {
		return triangles;
	}
	for (size_t index = 0; index < loop.size(); index++) {
		if (loop[index] < EDGE_COUNT) {
			continue;
		}
		const int32_t previous = loop[(index + loop.size() - 1) % loop.size()];
		const int32_t following = loop[(index + 1) % loop.size()];
		triangles.push_back(previous);
		triangles.push_back(loop[index]);
		triangles.push_back(following);
		std::vector<int32_t> rest;
		for (size_t other = 0; other < loop.size(); other++) {
			if (other == index) {
				continue;
			}
			rest.push_back(loop[other]);
		}
		std::vector<int32_t> tail = triangulate_loop(rest, p_edge_faces);
		triangles.insert(triangles.end(), tail.begin(), tail.end());
		return triangles;
	}
	if (loop.size() == 3) {
		triangles.push_back(loop[0]);
		triangles.push_back(loop[1]);
		triangles.push_back(loop[2]);
		return triangles;
	}
	std::vector<Vec3> points;
	points.reserve(loop.size());
	for (size_t index = 0; index < loop.size(); index++) {
		const int32_t edge = loop[index];
		if (edge >= EDGE_COUNT) {
			const int face = (edge - EDGE_COUNT) / 2;
			int offsets[3] = { 0, 0, 0 };
			for (int corner = 0; corner < 4; corner++) {
				const int *offset = CORNER_OFFSETS[FACE_CORNERS[face][corner]];
				offsets[0] += offset[0];
				offsets[1] += offset[1];
				offsets[2] += offset[2];
			}
			points.push_back(vec3((float)offsets[0], (float)offsets[1], (float)offsets[2]) * 0.25f);
			continue;
		}
		const int *first = CORNER_OFFSETS[EDGE_CORNERS[edge][0]];
		const int *second = CORNER_OFFSETS[EDGE_CORNERS[edge][1]];
		const Vec3 first_point = vec3((float)first[0], (float)first[1], (float)first[2]);
		const Vec3 second_point = vec3((float)second[0], (float)second[1], (float)second[2]);
		points.push_back((first_point + second_point) * 0.5f);
	}
	const CanonicalLoop canonical = canonical_loop(loop, points);
	loop = canonical.edges;
	points = canonical.points;
	Vec3 normal = vec3(0.0f, 0.0f, 0.0f);
	for (size_t index = 0; index < points.size(); index++) {
		const Vec3 current = points[index];
		const Vec3 next = points[(index + 1) % points.size()];
		normal.x = (float)((double)normal.x + ((double)current.y - (double)next.y) * ((double)current.z + (double)next.z));
		normal.y = (float)((double)normal.y + ((double)current.z - (double)next.z) * ((double)current.x + (double)next.x));
		normal.z = (float)((double)normal.z + ((double)current.x - (double)next.x) * ((double)current.y + (double)next.y));
	}
	Vec3 axis = vec3(1.0f, 0.0f, 0.0f);
	if (std::fabs((double)normal.y) <= std::fabs((double)normal.x) && std::fabs((double)normal.y) <= std::fabs((double)normal.z)) {
		axis = vec3(0.0f, 1.0f, 0.0f);
	} else if (std::fabs((double)normal.z) <= std::fabs((double)normal.x)) {
		axis = vec3(0.0f, 0.0f, -1.0f);
	}
	Vec3 across = cross(normal, axis);
	if (length_squared(across) < 0.0000000001f) {
		for (size_t position = 1; position + 1 < loop.size(); position++) {
			triangles.push_back(loop[0]);
			triangles.push_back(loop[position]);
			triangles.push_back(loop[position + 1]);
		}
		return triangles;
	}
	across = normalized(across);
	const Vec3 down = cross(normalized(normal), across);
	std::vector<Vec2> flat;
	flat.reserve(points.size());
	for (size_t index = 0; index < points.size(); index++) {
		flat.push_back(vec2(dot(points[index], across), dot(points[index], down)));
	}
	double area = 0.0;
	for (size_t index = 0; index < flat.size(); index++) {
		const Vec2 current = flat[index];
		const Vec2 next = flat[(index + 1) % flat.size()];
		area += (double)current.x * (double)next.y - (double)next.x * (double)current.y;
	}
	const double orientation = area >= 0.0 ? 1.0 : -1.0;
	std::vector<int32_t> order;
	order.reserve(points.size());
	for (size_t index = 0; index < points.size(); index++) {
		order.push_back((int32_t)index);
	}
	const bool longest = !face_aligned(loop, p_edge_faces);
	const Vec3 plane = normalized(normal);
	while (order.size() > 3) {
		int clipped = -1;
		double best_span = -INFINITY;
		double best_area = -INFINITY;
		double best_alignment = -INFINITY;
		const int order_size = (int)order.size();
		for (int position = 0; position < order_size; position++) {
			const int previous = order[(size_t)((position + order_size - 1) % order_size)];
			const int current = order[(size_t)position];
			const int next = order[(size_t)((position + 1) % order_size)];
			if (!is_ear(flat, order, previous, current, next, orientation)) {
				continue;
			}
			if (!longest) {
				clipped = position;
				break;
			}
			const double span = distance_squared_to(points[(size_t)previous], points[(size_t)next]);
			const double ear_area = std::fabs((double)cross(flat[(size_t)current] - flat[(size_t)previous], flat[(size_t)next] - flat[(size_t)previous]));
			const Vec3 ear_normal = cross(points[(size_t)current] - points[(size_t)previous], points[(size_t)next] - points[(size_t)previous]);
			const double alignment = length_squared(ear_normal) > 0.000000001f ? std::fabs((double)dot(normalized(ear_normal), plane)) : 0.0;
			if (span > best_span + 0.000000001 || (std::fabs(span - best_span) <= 0.000000001 && (ear_area > best_area + 0.000000001 || (std::fabs(ear_area - best_area) <= 0.000000001 && alignment > best_alignment + 0.000000001)))) {
				best_span = span;
				best_area = ear_area;
				best_alignment = alignment;
				clipped = position;
			}
		}
		if (clipped < 0) {
			break;
		}
		const int size = (int)order.size();
		const int previous = order[(size_t)((clipped + size - 1) % size)];
		const int current = order[(size_t)clipped];
		const int next = order[(size_t)((clipped + 1) % size)];
		triangles.push_back(loop[(size_t)previous]);
		triangles.push_back(loop[(size_t)current]);
		triangles.push_back(loop[(size_t)next]);
		order.erase(order.begin() + clipped);
	}
	if (order.size() == 3) {
		triangles.push_back(loop[(size_t)order[0]]);
		triangles.push_back(loop[(size_t)order[1]]);
		triangles.push_back(loop[(size_t)order[2]]);
	} else if (order.size() > 3) {
		for (size_t position = 1; position + 1 < order.size(); position++) {
			triangles.push_back(loop[(size_t)order[0]]);
			triangles.push_back(loop[(size_t)order[position]]);
			triangles.push_back(loop[(size_t)order[position + 1]]);
		}
	}
	return triangles;
}

struct CaseData {
	std::vector<std::vector<int32_t>> loops;
	std::vector<std::vector<int32_t>> triangles;
	std::vector<std::array<int32_t, 3>> face_triangles[FACE_COUNT];
};

struct CaseTable {
	int edge_faces[TOTAL_EDGES];
	int diagonal[256];
	bool opposite[256];
	CaseData cases[256];
};

std::vector<std::vector<int32_t>> case_loops_for(int p_bits, int p_mask, const int *p_edge_faces) {
	std::vector<std::pair<int, int>> segments;
	for (int face = 0; face < FACE_COUNT; face++) {
		int face_bits = 0;
		for (int index = 0; index < 4; index++) {
			if (p_bits & (1 << FACE_CORNERS[face][index])) {
				face_bits |= 1 << index;
			}
		}
		if (face_bits == 0 || face_bits == 15) {
			continue;
		}
		int inside[4];
		int inside_count = 0;
		for (int index = 0; index < 4; index++) {
			if (face_bits & (1 << index)) {
				inside[inside_count++] = index;
			}
		}
		const int *edges = FACE_EDGES[face];
		if (inside_count == 1) {
			const int corner = inside[0];
			segments.push_back(std::make_pair(edges[(corner + 3) % 4], edges[corner]));
		} else if (inside_count == 3) {
			int outside = 0;
			for (int index = 0; index < 4; index++) {
				if (!(face_bits & (1 << index))) {
					outside = index;
				}
			}
			segments.push_back(std::make_pair(edges[(outside + 3) % 4], edges[outside]));
		} else if ((inside[0] + 1) % 4 == inside[1] || (inside[1] + 1) % 4 == inside[0]) {
			const int corner = (inside[0] + 1) % 4 == inside[1] ? inside[0] : inside[1];
			segments.push_back(std::make_pair(edges[(corner + 3) % 4], edges[(corner + 1) % 4]));
		} else if (p_mask & (1 << face)) {
			const int corner = inside[0];
			segments.push_back(std::make_pair(edges[corner], edges[(corner + 1) % 4]));
			segments.push_back(std::make_pair(edges[(corner + 2) % 4], edges[(corner + 3) % 4]));
		} else {
			const int corner = inside[0];
			segments.push_back(std::make_pair(edges[(corner + 3) % 4], edges[corner]));
			segments.push_back(std::make_pair(edges[(corner + 1) % 4], edges[(corner + 2) % 4]));
		}
	}
	std::vector<int> neighbors[TOTAL_EDGES];
	for (size_t index = 0; index < segments.size(); index++) {
		neighbors[segments[index].first].push_back(segments[index].second);
		neighbors[segments[index].second].push_back(segments[index].first);
	}
	std::vector<std::vector<int32_t>> loops;
	bool visited[TOTAL_EDGES] = { false };
	for (int edge = 0; edge < EDGE_COUNT; edge++) {
		if (visited[edge] || neighbors[edge].empty()) {
			continue;
		}
		std::vector<int32_t> loop;
		int previous = -1;
		int current = edge;
		while (true) {
			visited[current] = true;
			loop.push_back(current);
			const std::vector<int> &options = neighbors[current];
			if (options.size() != 2) {
				break;
			}
			const int next = options[0] != previous ? options[0] : options[1];
			previous = current;
			current = next;
			if (current == edge) {
				break;
			}
			if (loop.size() > 12) {
				break;
			}
		}
		loops.push_back(loop);
	}
	return loops;
}

const CaseTable &case_table() {
	static const CaseTable table = []() {
		CaseTable built;
		std::memset(built.edge_faces, 0, sizeof(built.edge_faces));
		for (int face = 0; face < FACE_COUNT; face++) {
			for (int index = 0; index < 4; index++) {
				built.edge_faces[FACE_EDGES[face][index]] |= edge_faces_bits(FACE_EDGES[face][index], face);
			}
			built.edge_faces[EDGE_COUNT + face * 2] |= edge_faces_bits(0, face);
			built.edge_faces[EDGE_COUNT + face * 2 + 1] |= edge_faces_bits(1, face);
		}
		for (int bits = 0; bits < 256; bits++) {
			built.diagonal[bits] = diagonal_faces(bits);
			built.opposite[bits] = opposite_pair_for(bits);
			CaseData &data = built.cases[bits];
			data.loops = case_loops_for(bits, built.diagonal[bits], built.edge_faces);
			for (size_t loop = 0; loop < data.loops.size(); loop++) {
				data.triangles.push_back(triangulate_loop(data.loops[loop], built.edge_faces));
			}
			for (size_t group = 0; group < data.triangles.size(); group++) {
				const std::vector<int32_t> &triangles = data.triangles[group];
				for (size_t index = 0; index + 2 < triangles.size(); index += 3) {
					int common = 63;
					for (int corner = 0; corner < 3; corner++) {
						common &= built.edge_faces[triangles[index + (size_t)corner]];
					}
					int face = -1;
					for (int candidate = 0; candidate < FACE_COUNT; candidate++) {
						if (common == (1 << candidate)) {
							face = candidate;
							break;
						}
					}
					if (face < 0) {
						continue;
					}
					std::array<int32_t, 3> triangle = { triangles[index], triangles[index + 1], triangles[index + 2] };
					data.face_triangles[face].push_back(triangle);
				}
			}
		}
		return built;
	}();
	return table;
}

const int CORNER_STEPS[8] = {
	0,
	1,
	SAMPLE_SIZE,
	SAMPLE_SIZE + 1,
	SAMPLE_SIZE * SAMPLE_SIZE,
	SAMPLE_SIZE * SAMPLE_SIZE + 1,
	SAMPLE_SIZE * SAMPLE_SIZE + SAMPLE_SIZE,
	SAMPLE_SIZE * SAMPLE_SIZE + SAMPLE_SIZE + 1,
};

const int FIELD_CORNER_STEPS[8] = {
	0,
	1,
	FIELD_SIZE,
	FIELD_SIZE + 1,
	FIELD_SIZE * FIELD_SIZE,
	FIELD_SIZE * FIELD_SIZE + 1,
	FIELD_SIZE * FIELD_SIZE + FIELD_SIZE,
	FIELD_SIZE * FIELD_SIZE + FIELD_SIZE + 1,
};

double field_distance(int p_x, int p_y, int p_z) {
	const double qx = std::fabs((double)p_x) - 0.5;
	const double qy = std::fabs((double)p_y) - 0.5;
	const double qz = std::fabs((double)p_z) - 0.5;
	const double outside_x = qx > 0.0 ? qx : 0.0;
	const double outside_y = qy > 0.0 ? qy : 0.0;
	const double outside_z = qz > 0.0 ? qz : 0.0;
	const double outside = std::sqrt(outside_x * outside_x + outside_y * outside_y + outside_z * outside_z);
	const double inner = qx > qy ? (qx > qz ? qx : qz) : (qy > qz ? qy : qz);
	return outside + (inner < 0.0 ? inner : 0.0);
}

const float *field_distances() {
	static const std::vector<float> distances = []() {
		std::vector<float> values;
		values.reserve(125);
		for (int z = -FIELD_RADIUS; z <= FIELD_RADIUS; z++) {
			for (int y = -FIELD_RADIUS; y <= FIELD_RADIUS; y++) {
				for (int x = -FIELD_RADIUS; x <= FIELD_RADIUS; x++) {
					values.push_back((float)field_distance(x, y, z));
				}
			}
		}
		return values;
	}();
	return distances.data();
}

struct LoopData {
	Vec3 points[4];
	Vec3 site_points[4];
	Vec3i sites[4];
	int32_t labels[4];
	int32_t components[16];
	bool has_components;
	int32_t component_sizes[16];
	int sums[2];
	bool uniform;
};

struct Surfaces {
	std::vector<Vec3> positions;
	std::vector<Vec3> normals;
	std::vector<Col> colors;
	std::vector<int32_t> materials;
	std::vector<int32_t> indices;
};

class Builder {
public:
	Builder(const uint8_t *p_occupancy, const int32_t *p_material_ids, const float *p_materials,
			int p_material_stride, int p_material_count, const uint8_t *p_present, bool p_smooth_normals,
			bool p_merge_coplanar, bool p_dissolve_limited, int p_dissolve_link_limit,
			bool p_skip_normals, bool p_collect_dissolve_edges) :
			occupancy(p_occupancy),
			material_ids(p_material_ids),
			materials(p_materials),
			present(p_present),
			material_stride(p_material_stride),
			material_count(p_material_count),
			smooth_normals(p_smooth_normals),
			merge_coplanar(p_merge_coplanar),
			dissolve_limited(p_dissolve_limited),
			dissolve_link_limit(p_dissolve_link_limit),
			skip_normals(p_skip_normals),
			collect_dissolve_edges(p_collect_dissolve_edges),
			edge_site(vec3(0.0f, 0.0f, 0.0f)),
			edge_label(0),
			dissolve_outward(vec3(0.0f, 0.0f, 0.0f)),
			dissolve_removed_position(vec3(0.0f, 0.0f, 0.0f)),
			dissolve_flat_point(vec2(0.0f, 0.0f)),
			dissolve_removed_normal(vec3(0.0f, 0.0f, 0.0f)),
			dissolve_removed_colour(col4(0.0f, 0.0f, 0.0f, 0.0f)),
			triangle_spread(0.0),
			triangle_quality(0.0),
			triangle_covers(false),
			dissolve_stamp(0),
			merge_stamp(0) {}

	void run(MarchingOutput &r_out) {
		Surfaces surfaces = build();
		r_out.positions.clear();
		r_out.normals.clear();
		r_out.colors.clear();
		r_out.indices.clear();
		r_out.vertex_materials.clear();
		r_out.positions.reserve(surfaces.positions.size() * 3);
		r_out.normals.reserve(surfaces.normals.size() * 3);
		r_out.colors.reserve(surfaces.colors.size() * 4);
		for (size_t index = 0; index < surfaces.positions.size(); index++) {
			r_out.positions.push_back(surfaces.positions[index].x);
			r_out.positions.push_back(surfaces.positions[index].y);
			r_out.positions.push_back(surfaces.positions[index].z);
		}
		for (size_t index = 0; index < surfaces.normals.size(); index++) {
			r_out.normals.push_back(surfaces.normals[index].x);
			r_out.normals.push_back(surfaces.normals[index].y);
			r_out.normals.push_back(surfaces.normals[index].z);
		}
		for (size_t index = 0; index < surfaces.colors.size(); index++) {
			r_out.colors.push_back(surfaces.colors[index].r);
			r_out.colors.push_back(surfaces.colors[index].g);
			r_out.colors.push_back(surfaces.colors[index].b);
			r_out.colors.push_back(surfaces.colors[index].a);
		}
		r_out.indices = surfaces.indices;
		r_out.vertex_materials = surfaces.materials;
		r_out.material_table.assign(materials, materials + (size_t)material_count * material_stride);
		r_out.dissolve_edges = collected_edges;
	}

private:
	const uint8_t *occupancy;
	const int32_t *material_ids;
	const float *materials;
	const uint8_t *present;
	int material_stride;
	int material_count;
	bool smooth_normals;
	bool merge_coplanar;
	bool dissolve_limited;
	int dissolve_link_limit;
	bool skip_normals;
	bool collect_dissolve_edges;
	std::vector<int64_t> collected_edges;

	Vec3 edge_site;
	int32_t edge_label;

	std::vector<int32_t> merge_next;
	std::vector<int32_t> merge_next_stamp;
	std::vector<int32_t> merge_previous_stamp;
	int32_t merge_stamp;

	std::vector<int32_t> dissolve_next;
	std::vector<int32_t> dissolve_next_stamp;
	std::vector<int32_t> dissolve_previous_stamp;
	int32_t dissolve_stamp;
	std::vector<Vec3> dissolve_points;
	std::vector<Vec3> dissolve_normals;
	std::vector<Col> dissolve_colours;
	std::vector<Vec2> dissolve_flat;
	Vec3 dissolve_outward;
	Vec3 dissolve_removed_position;
	Vec2 dissolve_flat_point;
	Vec3 dissolve_removed_normal;
	Col dissolve_removed_colour;
	std::unordered_set<int64_t> dissolve_edges;
	double triangle_spread;
	double triangle_quality;
	bool triangle_covers;

	Col material_colour(int32_t p_id) const {
		if (p_id < 0 || p_id >= material_count) {
			return col4(0.0f, 0.0f, 0.0f, 0.0f);
		}
		const float *base = materials + (size_t)p_id * (size_t)material_stride;
		return col4(base[0], base[1], base[2], base[3]);
	}

	std::vector<float> material_key(int32_t p_id) const {
		std::vector<float> key;
		key.reserve((size_t)material_stride);
		const float *base = materials + (size_t)p_id * (size_t)material_stride;
		for (int index = 0; index < material_stride; index++) {
			key.push_back(base[index]);
		}
		return key;
	}

	void edge_point(Vec3i p_cell, int p_edge, Vec3 &r_point) const {
		if (p_edge >= EDGE_COUNT) {
			const int face = (p_edge - EDGE_COUNT) / 2;
			int offsets[3] = { 0, 0, 0 };
			for (int corner = 0; corner < 4; corner++) {
				const int *offset = CORNER_OFFSETS[FACE_CORNERS[face][corner]];
				offsets[0] += offset[0];
				offsets[1] += offset[1];
				offsets[2] += offset[2];
			}
			r_point = vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z) + vec3((float)offsets[0], (float)offsets[1], (float)offsets[2]) * 0.25f;
			return;
		}
		const int *first = CORNER_OFFSETS[EDGE_CORNERS[p_edge][0]];
		const int *second = CORNER_OFFSETS[EDGE_CORNERS[p_edge][1]];
		r_point = vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z) + (vec3((float)first[0], (float)first[1], (float)first[2]) + vec3((float)second[0], (float)second[1], (float)second[2])) * 0.5f;
	}

	Vec3 corner_point(int p_corner) const {
		const int *offset = CORNER_OFFSETS[p_corner];
		return vec3((float)offset[0], (float)offset[1], (float)offset[2]);
	}

	void field_point(Vec3i p_cell, int p_edge, const std::vector<float> &p_field, Vec3 &r_point) const {
		if (p_edge >= EDGE_COUNT) {
			edge_point(p_cell, p_edge, r_point);
			return;
		}
		const int *corners = EDGE_CORNERS[p_edge];
		const Vec3i first = vec3i(CORNER_OFFSETS[corners[0]][0], CORNER_OFFSETS[corners[0]][1], CORNER_OFFSETS[corners[0]][2]);
		const Vec3i second = vec3i(CORNER_OFFSETS[corners[1]][0], CORNER_OFFSETS[corners[1]][1], CORNER_OFFSETS[corners[1]][2]);
		const int origin = (p_cell.x + FIELD_PADDING) + FIELD_SIZE * ((p_cell.y + FIELD_PADDING) + FIELD_SIZE * (p_cell.z + FIELD_PADDING));
		const int first_index = origin + FIELD_CORNER_STEPS[corners[0]];
		const int second_index = origin + FIELD_CORNER_STEPS[corners[1]];
		const double first_value = (double)p_field[(size_t)first_index];
		const double second_value = (double)p_field[(size_t)second_index];
		const double difference = first_value - second_value;
		double t = 0.5;
		if (std::fabs(difference) > 0.0001) {
			t = clampd(first_value / difference, 0.02, 0.98);
		}
		const Vec3 base = vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z);
		const Vec3 first_vector = vec3((float)first.x, (float)first.y, (float)first.z);
		const Vec3 delta = vec3((float)(second.x - first.x), (float)(second.y - first.y), (float)(second.z - first.z));
		r_point = base + first_vector + delta * (float)t;
	}

	Vec3 loop_point(const std::vector<int32_t> &p_loop, const std::vector<Vec3> &p_points, int p_edge, Vec3i p_cell, const std::vector<float> &p_field) const {
		for (size_t index = 0; index < p_loop.size(); index++) {
			if (p_loop[index] == p_edge) {
				return p_points[index];
			}
		}
		Vec3 point;
		field_point(p_cell, p_edge, p_field, point);
		return point;
	}

	void edge_sample(Vec3i p_cell, int p_edge) {
		const int origin = (p_cell.x + SAMPLE_PADDING) + SAMPLE_SIZE * ((p_cell.y + SAMPLE_PADDING) + SAMPLE_SIZE * (p_cell.z + SAMPLE_PADDING));
		const Vec3 cell_point = vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z);
		if (p_edge >= EDGE_COUNT) {
			Vec3 point;
			edge_point(p_cell, p_edge, point);
			double closest = INFINITY;
			int32_t label = -1;
			for (int corner = 0; corner < 8; corner++) {
				const int sample_index = origin + CORNER_STEPS[corner];
				if (occupancy[sample_index] == 0) {
					continue;
				}
				const double distance = (double)distance_squared_to(point, cell_point + corner_point(corner));
				if (distance < closest - 0.000001 || (distance <= closest + 0.000001 && (label < 0 || material_ids[sample_index] < label))) {
					closest = distance;
					label = material_ids[sample_index];
				}
			}
			Vec3 site = vec3(0.0f, 0.0f, 0.0f);
			int tied = 0;
			for (int corner = 0; corner < 8; corner++) {
				const int sample_index = origin + CORNER_STEPS[corner];
				if (occupancy[sample_index] == 0 || material_ids[sample_index] != label) {
					continue;
				}
				const double distance = (double)distance_squared_to(point, cell_point + corner_point(corner));
				if (distance <= closest + 0.000001) {
					site = site + cell_point + corner_point(corner);
					tied++;
				}
			}
			if (tied > 0) {
				site = site / (float)tied;
			}
			edge_site = site;
			edge_label = label;
			return;
		}
		const int *corners = EDGE_CORNERS[p_edge];
		for (int index = 0; index < 2; index++) {
			const int corner = corners[index];
			const int sample_index = origin + CORNER_STEPS[corner];
			if (occupancy[sample_index] != 0) {
				edge_site = cell_point + corner_point(corner);
				edge_label = material_ids[sample_index];
				return;
			}
		}
		edge_site = cell_point;
		edge_label = 0;
	}

	Vec3 inside_gradient(int p_bits, Vec3 p_point) const {
		Vec3 gradient = vec3(0.0f, 0.0f, 0.0f);
		for (int corner = 0; corner < 8; corner++) {
			if (!(p_bits & (1 << corner))) {
				continue;
			}
			const int *offset = CORNER_OFFSETS[corner];
			const double along_x = offset[0] == 1 ? 1.0 : -1.0;
			const double along_y = offset[1] == 1 ? 1.0 : -1.0;
			const double along_z = offset[2] == 1 ? 1.0 : -1.0;
			const double weight_x = offset[0] == 1 ? (double)p_point.x : 1.0 - (double)p_point.x;
			const double weight_y = offset[1] == 1 ? (double)p_point.y : 1.0 - (double)p_point.y;
			const double weight_z = offset[2] == 1 ? (double)p_point.z : 1.0 - (double)p_point.z;
			gradient.x = (float)((double)gradient.x + along_x * weight_y * weight_z);
			gradient.y = (float)((double)gradient.y + along_y * weight_x * weight_z);
			gradient.z = (float)((double)gradient.z + along_z * weight_x * weight_y);
		}
		return gradient;
	}

	Vec3 material_cut(Vec3 p_first, Vec3 p_first_site, Vec3 p_second, Vec3 p_second_site) const {
		if (p_first_site.x > 999998.0f || p_second_site.x > 999998.0f) {
			return lerp(p_first, p_second, 0.5f);
		}
		const Vec3 middle = (p_first_site + p_second_site) * 0.5f;
		const Vec3 normal = p_second_site - p_first_site;
		const double first_side = (double)dot(p_first - middle, normal);
		const double second_side = (double)dot(p_second - middle, normal);
		const double difference = first_side - second_side;
		if (std::fabs(difference) > 0.0001) {
			return lerp(p_first, p_second, (float)clampd(first_side / difference, 0.05, 0.95));
		}
		return lerp(p_first, p_second, 0.5f);
	}

	bool first_diagonal_wins(Vec3 p_first_cut, Vec3 p_first, Vec3 p_last, Vec3 p_last_cut, Vec3 p_reference) const {
		const double first_diagonal = (double)distance_squared_to(p_first_cut, p_last);
		const double second_diagonal = (double)distance_squared_to(p_first, p_last_cut);
		if (first_diagonal != second_diagonal) {
			return first_diagonal < second_diagonal;
		}
		const double first_dot = std::fabs((double)dot(p_first_cut - p_last, p_reference));
		const double second_dot = std::fabs((double)dot(p_first - p_last_cut, p_reference));
		if (std::fabs(first_dot - second_dot) > 0.000001) {
			return first_dot < second_dot;
		}
		return true;
	}

	Vec3 triple_point(const Vec3 *p_points, const Vec3 *p_sites, Vec3 p_fallback) const {
		const Vec3 first_axis = p_sites[1] - p_sites[0];
		const Vec3 second_axis = p_sites[2] - p_sites[0];
		const Vec3 normal = cross(p_points[1] - p_points[0], p_points[2] - p_points[0]);
		const Vec3 cross_value = cross(first_axis, second_axis);
		const double determinant = (double)dot(normal, cross_value);
		if (std::fabs(determinant) < 0.000001) {
			return p_fallback;
		}
		const double first_value = ((double)length_squared(p_sites[1]) - (double)length_squared(p_sites[0])) * 0.5;
		const double second_value = ((double)length_squared(p_sites[2]) - (double)length_squared(p_sites[0])) * 0.5;
		const double plane = (double)dot(normal, p_points[0]);
		const Vec3 point = (cross(second_axis, normal) * (float)first_value + cross(normal, first_axis) * (float)second_value + cross_value * (float)plane) / (float)determinant;
		const double squared = (double)length_squared(normal);
		double second_weight = (double)dot(cross(point - p_points[0], p_points[2] - p_points[0]), normal) / squared;
		double third_weight = (double)dot(cross(p_points[1] - p_points[0], point - p_points[0]), normal) / squared;
		second_weight = clampd(second_weight, 0.0, 1.0);
		third_weight = clampd(third_weight, 0.0, 1.0);
		if (second_weight + third_weight > 1.0) {
			const double scale = 1.0 / (second_weight + third_weight);
			second_weight *= scale;
			third_weight *= scale;
		}
		return p_points[0] + (p_points[1] - p_points[0]) * (float)second_weight + (p_points[2] - p_points[0]) * (float)third_weight;
	}

	void append_oriented_triangle(Vec3i p_cell, int p_bits, Vec3 p_first, Vec3 p_second, Vec3 p_third,
			int32_t p_first_material, int32_t p_second_material, int32_t p_third_material,
			Vec3 p_reference, Surfaces &r_surfaces) {
		Vec3 winding = cross(p_second - p_first, p_third - p_first);
		if (length_squared(winding) < 0.0000000001f) {
			return;
		}
		Vec3 inside = p_reference;
		if (!(length_squared(p_reference) > 0.0f)) {
			inside = inside_gradient(p_bits, (p_first + p_second + p_third) / 3.0f - vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z));
		}
		if (dot(winding, inside) < 0.0f) {
			const Vec3 swap = p_second;
			p_second = p_third;
			p_third = swap;
			const int32_t swap_material = p_second_material;
			p_second_material = p_third_material;
			p_third_material = swap_material;
			winding = -winding;
		}
		const Vec3 shading = -normalized(winding);
		const int32_t first_vertex = (int32_t)r_surfaces.positions.size();
		r_surfaces.positions.push_back(p_first);
		r_surfaces.positions.push_back(p_second);
		r_surfaces.positions.push_back(p_third);
		if (p_first_material == p_second_material && p_second_material == p_third_material) {
			const Col colour = material_colour(p_first_material);
			r_surfaces.normals.push_back(shading);
			r_surfaces.normals.push_back(shading);
			r_surfaces.normals.push_back(shading);
			r_surfaces.colors.push_back(colour);
			r_surfaces.colors.push_back(colour);
			r_surfaces.colors.push_back(colour);
			r_surfaces.materials.push_back(p_first_material);
			r_surfaces.materials.push_back(p_first_material);
			r_surfaces.materials.push_back(p_first_material);
		} else {
			const int32_t ids[3] = { p_first_material, p_second_material, p_third_material };
			for (int index = 0; index < 3; index++) {
				r_surfaces.normals.push_back(shading);
				r_surfaces.colors.push_back(material_colour(ids[index]));
				r_surfaces.materials.push_back(ids[index]);
			}
		}
		r_surfaces.indices.push_back(first_vertex);
		r_surfaces.indices.push_back(first_vertex + 1);
		r_surfaces.indices.push_back(first_vertex + 2);
	}

	void append_material_triangle(Vec3i p_cell, int p_bits, const Vec3 *p_points, const int32_t *p_labels, const Vec3 *p_sites, Vec3 p_reference, Surfaces &r_surfaces) {
		Vec3 reference = p_reference;
		if (length_squared(reference) == 0.0f) {
			reference = inside_gradient(p_bits, (p_points[0] + p_points[1] + p_points[2]) / 3.0f - vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z));
		}
		int unique = -1;
		for (int index = 0; index < 3; index++) {
			if (p_labels[index] != p_labels[(index + 1) % 3] && p_labels[index] != p_labels[(index + 2) % 3]) {
				unique = index;
				break;
			}
		}
		if (unique < 0) {
			append_oriented_triangle(p_cell, p_bits, p_points[0], p_points[1], p_points[2], p_labels[0], p_labels[0], p_labels[0], reference, r_surfaces);
			return;
		}
		const int first = (unique + 1) % 3;
		const int last = (unique + 2) % 3;
		const Vec3 first_cut = material_cut(p_points[unique], p_sites[unique], p_points[first], p_sites[first]);
		const Vec3 last_cut = material_cut(p_points[last], p_sites[last], p_points[unique], p_sites[unique]);
		if (p_labels[first] == p_labels[last]) {
			append_oriented_triangle(p_cell, p_bits, p_points[unique], first_cut, last_cut, p_labels[unique], p_labels[unique], p_labels[unique], reference, r_surfaces);
			if (first_diagonal_wins(first_cut, p_points[first], p_points[last], last_cut, reference)) {
				append_oriented_triangle(p_cell, p_bits, first_cut, p_points[first], p_points[last], p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
				append_oriented_triangle(p_cell, p_bits, first_cut, p_points[last], last_cut, p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
			} else {
				append_oriented_triangle(p_cell, p_bits, first_cut, p_points[first], last_cut, p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
				append_oriented_triangle(p_cell, p_bits, p_points[first], p_points[last], last_cut, p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
			}
			return;
		}
		const Vec3 middle_cut = material_cut(p_points[first], p_sites[first], p_points[last], p_sites[last]);
		const Vec3 centre = triple_point(p_points, p_sites, (first_cut + middle_cut + last_cut) / 3.0f);
		append_oriented_triangle(p_cell, p_bits, p_points[unique], first_cut, centre, p_labels[unique], p_labels[unique], p_labels[unique], reference, r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_points[unique], centre, last_cut, p_labels[unique], p_labels[unique], p_labels[unique], reference, r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_points[first], middle_cut, centre, p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_points[first], centre, first_cut, p_labels[first], p_labels[first], p_labels[first], reference, r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_points[last], last_cut, centre, p_labels[last], p_labels[last], p_labels[last], reference, r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_points[last], centre, middle_cut, p_labels[last], p_labels[last], p_labels[last], reference, r_surfaces);
	}

	bool quad_components(const Vec3i *p_quad, int p_constant_axis, int p_first_axis, int p_second_axis,
			int p_first_low, int p_second_low, int32_t *r_components) const {
		const int quad_values[4][3] = {
			{ p_quad[0].x, p_quad[0].y, p_quad[0].z },
			{ p_quad[1].x, p_quad[1].y, p_quad[1].z },
			{ p_quad[2].x, p_quad[2].y, p_quad[2].z },
			{ p_quad[3].x, p_quad[3].y, p_quad[3].z },
		};
		const int constant_sample = quad_values[0][p_constant_axis] + SAMPLE_PADDING;
		const int first_start = p_first_low + SAMPLE_PADDING;
		const int second_start = p_second_low + SAMPLE_PADDING;
		if (first_start < 0 || second_start < 0 || constant_sample < 0) {
			return false;
		}
		if (first_start + 3 >= SAMPLE_SIZE || second_start + 3 >= SAMPLE_SIZE || constant_sample >= SAMPLE_SIZE) {
			return false;
		}
		const int first_stride = p_first_axis == 0 ? 1 : (p_first_axis == 1 ? SAMPLE_SIZE : SAMPLE_SIZE * SAMPLE_SIZE);
		const int second_stride = p_second_axis == 0 ? 1 : (p_second_axis == 1 ? SAMPLE_SIZE : SAMPLE_SIZE * SAMPLE_SIZE);
		const int constant_stride = p_constant_axis == 0 ? 1 : (p_constant_axis == 1 ? SAMPLE_SIZE : SAMPLE_SIZE * SAMPLE_SIZE);
		const int base = constant_sample * constant_stride + first_start * first_stride + second_start * second_stride;
		int samples[16];
		for (int second = 0; second < 4; second++) {
			const int row = base + second * second_stride;
			for (int first = 0; first < 4; first++) {
				samples[second * 4 + first] = row + first * first_stride;
			}
		}
		for (int index = 0; index < 16; index++) {
			r_components[index] = -1;
		}
		int component = 0;
		int stack[16];
		int stack_size = 0;
		for (int start = 0; start < 16; start++) {
			if (r_components[start] >= 0 || occupancy[samples[start]] == 0) {
				continue;
			}
			const int32_t material = material_ids[samples[start]];
			r_components[start] = component;
			stack[stack_size++] = start;
			while (stack_size > 0) {
				const int current = stack[--stack_size];
				const int current_first = current % 4;
				for (int step = 0; step < 4; step++) {
					const int offset = COMPONENT_STEPS[step];
					const int neighbor = current + offset;
					if (neighbor < 0 || neighbor >= 16) {
						continue;
					}
					if (offset == -1 && current_first == 0) {
						continue;
					}
					if (offset == 1 && current_first == 3) {
						continue;
					}
					if (r_components[neighbor] >= 0) {
						continue;
					}
					const int neighbor_index = samples[neighbor];
					if (occupancy[neighbor_index] == 0 || material_ids[neighbor_index] != material) {
						continue;
					}
					r_components[neighbor] = component;
					stack[stack_size++] = neighbor;
				}
			}
			component++;
		}
		return true;
	}

	int component_at(const Vec3i &p_site, int p_first_axis, int p_second_axis, int p_first_low, int p_second_low, const int32_t *p_components) const {
		const int values[3] = { p_site.x, p_site.y, p_site.z };
		const int first = values[p_first_axis] - p_first_low;
		const int second = values[p_second_axis] - p_second_low;
		if (first < 0 || first > 3 || second < 0 || second > 3) {
			return -1;
		}
		return p_components[second * 4 + first];
	}

	void loop_data(Vec3i p_cell, const std::vector<int32_t> &p_loop, const std::vector<float> &p_field, LoopData &r_data) {
		for (int index = 0; index < 4; index++) {
			field_point(p_cell, p_loop[(size_t)index], p_field, r_data.points[index]);
		}
		for (int index = 0; index < 4; index++) {
			edge_sample(p_cell, p_loop[(size_t)index]);
			r_data.labels[index] = edge_label;
			r_data.site_points[index] = edge_site;
			r_data.sites[index] = vec3i(round_int((double)edge_site.x), round_int((double)edge_site.y), round_int((double)edge_site.z));
		}
		int constant_axis = -1;
		for (int axis = 0; axis < 3; axis++) {
			const int values[4] = {
				axis == 0 ? r_data.sites[0].x : (axis == 1 ? r_data.sites[0].y : r_data.sites[0].z),
				axis == 0 ? r_data.sites[1].x : (axis == 1 ? r_data.sites[1].y : r_data.sites[1].z),
				axis == 0 ? r_data.sites[2].x : (axis == 1 ? r_data.sites[2].y : r_data.sites[2].z),
				axis == 0 ? r_data.sites[3].x : (axis == 1 ? r_data.sites[3].y : r_data.sites[3].z),
			};
			if (values[0] == values[1] && values[0] == values[2] && values[0] == values[3]) {
				constant_axis = axis;
				break;
			}
		}
		r_data.has_components = false;
		r_data.sums[0] = -1;
		r_data.sums[1] = -1;
		if (constant_axis >= 0) {
			const int first_axis = (constant_axis + 1) % 3;
			const int second_axis = (constant_axis + 2) % 3;
			const int first_values[4] = {
				first_axis == 0 ? r_data.sites[0].x : (first_axis == 1 ? r_data.sites[0].y : r_data.sites[0].z),
				first_axis == 0 ? r_data.sites[1].x : (first_axis == 1 ? r_data.sites[1].y : r_data.sites[1].z),
				first_axis == 0 ? r_data.sites[2].x : (first_axis == 1 ? r_data.sites[2].y : r_data.sites[2].z),
				first_axis == 0 ? r_data.sites[3].x : (first_axis == 1 ? r_data.sites[3].y : r_data.sites[3].z),
			};
			const int second_values[4] = {
				second_axis == 0 ? r_data.sites[0].x : (second_axis == 1 ? r_data.sites[0].y : r_data.sites[0].z),
				second_axis == 0 ? r_data.sites[1].x : (second_axis == 1 ? r_data.sites[1].y : r_data.sites[1].z),
				second_axis == 0 ? r_data.sites[2].x : (second_axis == 1 ? r_data.sites[2].y : r_data.sites[2].z),
				second_axis == 0 ? r_data.sites[3].x : (second_axis == 1 ? r_data.sites[3].y : r_data.sites[3].z),
			};
			const int first_low = std::min(std::min(first_values[0], first_values[1]), std::min(first_values[2], first_values[3])) - 1;
			const int second_low = std::min(std::min(second_values[0], second_values[1]), std::min(second_values[2], second_values[3])) - 1;
			r_data.has_components = quad_components(r_data.sites, constant_axis, first_axis, second_axis, first_low, second_low, r_data.components);
			if (r_data.has_components) {
				for (int index = 0; index < 16; index++) {
					r_data.component_sizes[index] = 0;
				}
				for (int index = 0; index < 16; index++) {
					if (r_data.components[index] >= 0) {
						r_data.component_sizes[r_data.components[index]] += 1;
					}
				}
				const int first_component = component_at(r_data.sites[0], first_axis, second_axis, first_low, second_low, r_data.components);
				const int second_component = component_at(r_data.sites[1], first_axis, second_axis, first_low, second_low, r_data.components);
				const int third_component = component_at(r_data.sites[2], first_axis, second_axis, first_low, second_low, r_data.components);
				const int fourth_component = component_at(r_data.sites[3], first_axis, second_axis, first_low, second_low, r_data.components);
				if (first_component >= 0 && second_component >= 0 && third_component >= 0 && fourth_component >= 0) {
					r_data.sums[0] = r_data.component_sizes[first_component] + r_data.component_sizes[third_component];
					r_data.sums[1] = r_data.component_sizes[second_component] + r_data.component_sizes[fourth_component];
				}
			}
		}
		r_data.uniform = r_data.labels[0] == r_data.labels[1] && r_data.labels[1] == r_data.labels[2] && r_data.labels[2] == r_data.labels[3];
	}

	bool quad_fan_ambiguous(const LoopData &p_data) const {
		if (p_data.sums[0] >= 0 && p_data.sums[1] >= 0 && p_data.sums[0] != p_data.sums[1]) {
			return false;
		}
		const double first_diagonal = (double)distance_to(p_data.points[0], p_data.points[2]);
		const double second_diagonal = (double)distance_to(p_data.points[1], p_data.points[3]);
		if (std::fabs(first_diagonal - second_diagonal) > 0.0001) {
			return false;
		}
		const int first_order[4] = { 0, 1, 2, 3 };
		const int second_order[4] = { 1, 2, 3, 0 };
		const std::vector<float> first_key = split_intrinsic_key({ p_data.points[0], p_data.points[1], p_data.points[2], p_data.points[3] }, first_order);
		const std::vector<float> second_key = split_intrinsic_key({ p_data.points[0], p_data.points[1], p_data.points[2], p_data.points[3] }, second_order);
		return !key_before(first_key, second_key) && !key_before(second_key, first_key);
	}

	void append_quad_fan(Vec3i p_cell, int p_bits, const std::vector<int32_t> &p_loop, const LoopData &p_data, bool p_mixed, Surfaces &r_surfaces) {
		if (p_loop.size() != 4) {
			return;
		}
		const Vec3 centre = (p_data.points[0] + p_data.points[1] + p_data.points[2] + p_data.points[3]) * 0.25f;
		if (p_mixed) {
			int32_t majority = -1;
			int best = 0;
			for (int index = 0; index < 4; index++) {
				int count = 0;
				for (int other = 0; other < 4; other++) {
					if (p_data.labels[other] == p_data.labels[index]) {
						count++;
					}
				}
				if (count > best) {
					best = count;
					majority = p_data.labels[index];
				}
			}
			const Vec3 centre_site = (p_data.site_points[0] + p_data.site_points[1] + p_data.site_points[2] + p_data.site_points[3]) * 0.25f;
			for (int index = 0; index < 4; index++) {
				const int next = (index + 1) % 4;
				const Vec3 points[3] = { p_data.points[index], p_data.points[next], centre };
				const int32_t labels[3] = { p_data.labels[index], p_data.labels[next], majority };
				const Vec3 sites[3] = { p_data.site_points[index], p_data.site_points[next], centre_site };
				append_material_triangle(p_cell, p_bits, points, labels, sites, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			}
			return;
		}
		const int32_t material = p_data.labels[0];
		for (int index = 0; index < 4; index++) {
			const int next = (index + 1) % 4;
			append_oriented_triangle(p_cell, p_bits, p_data.points[index], p_data.points[next], centre, material, material, material, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		}
	}

	int distinct_count(const int32_t *p_labels, const int *p_indices, int p_count) const {
		int32_t seen[4];
		int seen_count = 0;
		for (int index = 0; index < p_count; index++) {
			const int32_t label = p_labels[p_indices[index]];
			bool found = false;
			for (int existing = 0; existing < seen_count; existing++) {
				if (seen[existing] == label) {
					found = true;
					break;
				}
			}
			if (!found) {
				seen[seen_count++] = label;
			}
		}
		return seen_count;
	}

	std::vector<int32_t> canonical_flat_quad(const std::vector<int32_t> &p_loop, const LoopData &p_data) const {
		std::vector<int32_t> result;
		if (p_loop.size() != 4) {
			return result;
		}
		const Vec3 normal = cross(p_data.points[1] - p_data.points[0], p_data.points[2] - p_data.points[0]);
		if (length_squared(normal) < 0.0000000001f) {
			return result;
		}
		const bool clean_a = p_data.labels[0] == p_data.labels[1] && p_data.labels[1] == p_data.labels[2] && p_data.labels[2] == p_data.labels[3];
		const bool clean_b = clean_a;
		const int first_indices[3] = { 0, 1, 2 };
		const int second_indices[3] = { 0, 2, 3 };
		const int third_indices[3] = { 1, 2, 3 };
		const int fourth_indices[3] = { 1, 3, 0 };
		const int first_distinct = distinct_count(p_data.labels, first_indices, 3) + distinct_count(p_data.labels, second_indices, 3);
		const int second_distinct = distinct_count(p_data.labels, third_indices, 3) + distinct_count(p_data.labels, fourth_indices, 3);
		bool choose_a = true;
		if (clean_a != clean_b) {
			choose_a = clean_a;
		} else if (first_distinct != second_distinct) {
			choose_a = first_distinct > second_distinct;
		} else if (p_data.sums[0] >= 0 && p_data.sums[1] >= 0 && p_data.sums[0] != p_data.sums[1]) {
			choose_a = p_data.sums[0] < p_data.sums[1];
		} else {
			const double first_diagonal = (double)distance_to(p_data.points[0], p_data.points[2]);
			const double second_diagonal = (double)distance_to(p_data.points[1], p_data.points[3]);
			if (std::fabs(first_diagonal - second_diagonal) > 0.0001) {
				choose_a = first_diagonal > second_diagonal;
			} else {
				const int first_order[4] = { 0, 1, 2, 3 };
				const int second_order[4] = { 1, 2, 3, 0 };
				choose_a = key_before(
						split_intrinsic_key({ p_data.points[0], p_data.points[1], p_data.points[2], p_data.points[3] }, first_order),
						split_intrinsic_key({ p_data.points[0], p_data.points[1], p_data.points[2], p_data.points[3] }, second_order));
			}
		}
		if (choose_a) {
			result = { p_loop[0], p_loop[1], p_loop[2], p_loop[0], p_loop[2], p_loop[3] };
		} else {
			result = { p_loop[1], p_loop[2], p_loop[3], p_loop[1], p_loop[3], p_loop[0] };
		}
		return result;
	}

	std::vector<int32_t> material_diagonal(const std::vector<int32_t> &p_loop, const LoopData &p_data) const {
		std::vector<int32_t> result;
		if (p_loop.size() != 4) {
			return result;
		}
		if (p_data.labels[0] != p_data.labels[2] || p_data.labels[1] != p_data.labels[3] || p_data.labels[0] == p_data.labels[1]) {
			return result;
		}
		const int quad_values[4][3] = {
			{ p_data.sites[0].x, p_data.sites[0].y, p_data.sites[0].z },
			{ p_data.sites[1].x, p_data.sites[1].y, p_data.sites[1].z },
			{ p_data.sites[2].x, p_data.sites[2].y, p_data.sites[2].z },
			{ p_data.sites[3].x, p_data.sites[3].y, p_data.sites[3].z },
		};
		int constant_axis = -1;
		for (int axis = 0; axis < 3; axis++) {
			if (quad_values[0][axis] == quad_values[1][axis] && quad_values[0][axis] == quad_values[2][axis] && quad_values[0][axis] == quad_values[3][axis]) {
				constant_axis = axis;
				break;
			}
		}
		if (constant_axis < 0) {
			return result;
		}
		const int first_axis = (constant_axis + 1) % 3;
		const int second_axis = (constant_axis + 2) % 3;
		int first_low = quad_values[0][first_axis];
		int second_low = quad_values[0][second_axis];
		int first_high = first_low;
		int second_high = second_low;
		for (int index = 1; index < 4; index++) {
			first_low = std::min(first_low, quad_values[index][first_axis]);
			second_low = std::min(second_low, quad_values[index][second_axis]);
			first_high = std::max(first_high, quad_values[index][first_axis]);
			second_high = std::max(second_high, quad_values[index][second_axis]);
		}
		if (first_high - first_low != 1 || second_high - second_low != 1) {
			return result;
		}
		if (!p_data.has_components) {
			return result;
		}
		const int first_component = component_at(p_data.sites[0], first_axis, second_axis, first_low - 1, second_low - 1, p_data.components);
		const int second_component = component_at(p_data.sites[1], first_axis, second_axis, first_low - 1, second_low - 1, p_data.components);
		const int third_component = component_at(p_data.sites[2], first_axis, second_axis, first_low - 1, second_low - 1, p_data.components);
		const int fourth_component = component_at(p_data.sites[3], first_axis, second_axis, first_low - 1, second_low - 1, p_data.components);
		if (first_component != third_component && second_component == fourth_component) {
			return { p_loop[0], p_loop[1], p_loop[2], p_loop[0], p_loop[2], p_loop[3] };
		}
		if (second_component != fourth_component && first_component == third_component) {
			return { p_loop[1], p_loop[2], p_loop[3], p_loop[1], p_loop[3], p_loop[0] };
		}
		if (first_component != third_component && second_component != fourth_component) {
			const int first_size = (first_component >= 0 ? p_data.component_sizes[first_component] : 0) + (third_component >= 0 ? p_data.component_sizes[third_component] : 0);
			const int second_size = (second_component >= 0 ? p_data.component_sizes[second_component] : 0) + (fourth_component >= 0 ? p_data.component_sizes[fourth_component] : 0);
			if (first_size < second_size) {
				return { p_loop[0], p_loop[1], p_loop[2], p_loop[0], p_loop[2], p_loop[3] };
			}
			if (second_size < first_size) {
				return { p_loop[1], p_loop[2], p_loop[3], p_loop[1], p_loop[3], p_loop[0] };
			}
		}
		return result;
	}

	bool append_two_two_face_partition(Vec3i p_cell, int p_bits, const std::vector<int32_t> &p_loop, const LoopData &p_data, Surfaces &r_surfaces) {
		if (p_loop.size() != 4) {
			return false;
		}
		int32_t labels[4];
		for (int index = 0; index < 4; index++) {
			labels[index] = p_data.labels[index];
		}
		int32_t unique[4];
		int unique_count = 0;
		int counts[4] = { 0, 0, 0, 0 };
		for (int index = 0; index < 4; index++) {
			int found = -1;
			for (int existing = 0; existing < unique_count; existing++) {
				if (unique[existing] == labels[index]) {
					found = existing;
					break;
				}
			}
			if (found < 0) {
				unique[unique_count] = labels[index];
				found = unique_count;
				unique_count++;
			}
			counts[found]++;
		}
		if (unique_count != 2) {
			return false;
		}
		if (counts[0] != 2 || counts[1] != 2) {
			return false;
		}
		for (int index = 0; index < 4; index++) {
			const int next = (index + 1) % 4;
			if (labels[index] == labels[next]) {
				return false;
			}
			const Vec3 cut = material_cut(p_data.points[index], p_data.site_points[index], p_data.points[next], p_data.site_points[next]);
			const Vec3 middle = (p_data.points[index] + p_data.points[next]) * 0.5f;
			if ((double)distance_to(cut, middle) > 0.001) {
				return false;
			}
		}
		int constant_axis = -1;
		for (int axis = 0; axis < 3; axis++) {
			const float first = axis == 0 ? p_data.points[0].x : (axis == 1 ? p_data.points[0].y : p_data.points[0].z);
			const float second = axis == 0 ? p_data.points[1].x : (axis == 1 ? p_data.points[1].y : p_data.points[1].z);
			const float third = axis == 0 ? p_data.points[2].x : (axis == 1 ? p_data.points[2].y : p_data.points[2].z);
			const float fourth = axis == 0 ? p_data.points[3].x : (axis == 1 ? p_data.points[3].y : p_data.points[3].z);
			if (std::fabs((double)first - (double)second) < 0.001 && std::fabs((double)first - (double)third) < 0.001 && std::fabs((double)first - (double)fourth) < 0.001) {
				constant_axis = axis;
				break;
			}
		}
		if (constant_axis < 0) {
			return false;
		}
		const int first_axis = (constant_axis + 1) % 3;
		const int second_axis = (constant_axis + 2) % 3;
		double first_low = INFINITY;
		double first_high = -INFINITY;
		double second_low = INFINITY;
		double second_high = -INFINITY;
		for (int index = 0; index < 4; index++) {
			const float first = first_axis == 0 ? p_data.points[index].x : (first_axis == 1 ? p_data.points[index].y : p_data.points[index].z);
			const float second = second_axis == 0 ? p_data.points[index].x : (second_axis == 1 ? p_data.points[index].y : p_data.points[index].z);
			first_low = std::min(first_low, (double)first);
			first_high = std::max(first_high, (double)first);
			second_low = std::min(second_low, (double)second);
			second_high = std::max(second_high, (double)second);
		}
		if (std::fabs(first_high - first_low - 1.0) > 0.001 || std::fabs(second_high - second_low - 1.0) > 0.001) {
			return false;
		}
		const Vec3 centre = (p_data.points[0] + p_data.points[1] + p_data.points[2] + p_data.points[3]) * 0.25f;
		const Vec3 inside = inside_gradient(p_bits, centre - vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z));
		if (length_squared(inside) < 0.0000000001f) {
			return false;
		}
		const float inside_values[3] = { inside.x, inside.y, inside.z };
		const int side = sign_int(round_int((double)inside_values[constant_axis] * 2.0));
		if (side == 0) {
			return false;
		}
		int32_t corner_materials[4];
		Vec3i behind[4];
		int behind_count = 0;
		for (int index = 0; index < 4; index++) {
			const float values[3] = { p_data.points[index].x, p_data.points[index].y, p_data.points[index].z };
			int behind_values[3] = { round_int((double)values[0]), round_int((double)values[1]), round_int((double)values[2]) };
			behind_values[constant_axis] = round_int((double)values[constant_axis] + (double)side * 0.5);
			const Vec3i behind_cell = vec3i(behind_values[0], behind_values[1], behind_values[2]);
			const Vec3i sample = behind_cell + vec3i(SAMPLE_PADDING, SAMPLE_PADDING, SAMPLE_PADDING);
			if (sample.x < 0 || sample.y < 0 || sample.z < 0 || sample.x >= SAMPLE_SIZE || sample.y >= SAMPLE_SIZE || sample.z >= SAMPLE_SIZE) {
				return false;
			}
			const int sample_index = sample.x + SAMPLE_SIZE * (sample.y + SAMPLE_SIZE * sample.z);
			if (occupancy[sample_index] == 0) {
				return false;
			}
			for (int existing = 0; existing < behind_count; existing++) {
				if (behind[existing] == behind_cell) {
					return false;
				}
			}
			behind[behind_count++] = behind_cell;
			corner_materials[index] = material_ids[sample_index];
		}
		for (int index = 0; index < 4; index++) {
			const Vec3 point = p_data.points[index];
			const Vec3 next = p_data.points[(index + 1) % 4];
			const Vec3 previous = p_data.points[(index + 3) % 4];
			const Vec3 next_middle = (point + next) * 0.5f;
			const Vec3 previous_middle = (point + previous) * 0.5f;
			const int32_t material = corner_materials[index];
			append_oriented_triangle(p_cell, p_bits, point, next_middle, centre, material, material, material, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			append_oriented_triangle(p_cell, p_bits, point, centre, previous_middle, material, material, material, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		}
		return true;
	}

	bool append_material_corner(Vec3i p_cell, int p_bits, const std::vector<int32_t> &p_loop, const std::vector<int32_t> &p_triangle_edges, const LoopData &p_data, Surfaces &r_surfaces) {
		if (p_loop.size() != 4 || p_triangle_edges.size() != 6) {
			return false;
		}
		int32_t unique[4];
		int counts[4] = { 0, 0, 0, 0 };
		int unique_count = 0;
		for (int index = 0; index < 4; index++) {
			int found = -1;
			for (int existing = 0; existing < unique_count; existing++) {
				if (unique[existing] == p_data.labels[index]) {
					found = existing;
					break;
				}
			}
			if (found < 0) {
				unique[unique_count] = p_data.labels[index];
				found = unique_count;
				unique_count++;
			}
			counts[found]++;
		}
		if (unique_count != 2) {
			return false;
		}
		const Vec3 normal = cross(p_data.points[1] - p_data.points[0], p_data.points[2] - p_data.points[0]);
		if (length_squared(normal) < 0.0000000001f) {
			return false;
		}
		if (std::fabs((double)dot(normal, p_data.points[3] - p_data.points[0])) > 0.0001) {
			return false;
		}
		for (int index = 0; index < 4; index++) {
			const int next_index = (index + 1) % 4;
			const int after_index = (index + 2) % 4;
			if ((double)dot(cross(p_data.points[next_index] - p_data.points[index], p_data.points[after_index] - p_data.points[next_index]), normal) < 0.0) {
				return false;
			}
		}
		int outlier = -1;
		int32_t majority = -1;
		for (int label_index = 0; label_index < unique_count; label_index++) {
			if (counts[label_index] == 1) {
				for (int index = 0; index < 4; index++) {
					if (p_data.labels[index] == unique[label_index]) {
						outlier = index;
						break;
					}
				}
			} else {
				majority = unique[label_index];
			}
		}
		if (outlier < 0 || majority < 0) {
			return false;
		}
		int constant_axis = -1;
		for (int axis = 0; axis < 3; axis++) {
			const float first = axis == 0 ? p_data.points[0].x : (axis == 1 ? p_data.points[0].y : p_data.points[0].z);
			const float second = axis == 0 ? p_data.points[1].x : (axis == 1 ? p_data.points[1].y : p_data.points[1].z);
			const float third = axis == 0 ? p_data.points[2].x : (axis == 1 ? p_data.points[2].y : p_data.points[2].z);
			const float fourth = axis == 0 ? p_data.points[3].x : (axis == 1 ? p_data.points[3].y : p_data.points[3].z);
			if (std::fabs((double)first - (double)second) < 0.0001 && std::fabs((double)first - (double)third) < 0.0001 && std::fabs((double)first - (double)fourth) < 0.0001) {
				constant_axis = axis;
				break;
			}
		}
		if (constant_axis < 0) {
			return false;
		}
		const int first_axis = (constant_axis + 1) % 3;
		const int second_axis = (constant_axis + 2) % 3;
		const int site_values[3] = { p_data.sites[outlier].x, p_data.sites[outlier].y, p_data.sites[outlier].z };
		const Vec3i origin = vec3i(site_values[0], site_values[1], site_values[2]);
		const int opposite = (outlier + 2) % 4;
		const float outlier_values[3] = { p_data.points[outlier].x, p_data.points[outlier].y, p_data.points[outlier].z };
		const float opposite_values[3] = { p_data.points[opposite].x, p_data.points[opposite].y, p_data.points[opposite].z };
		const int first_step = sign_int(round_int((double)opposite_values[first_axis] - (double)outlier_values[first_axis]));
		const int second_step = sign_int(round_int((double)opposite_values[second_axis] - (double)outlier_values[second_axis]));
		if (first_step == 0 || second_step == 0) {
			return false;
		}
		int beyond_values[3] = { origin.x, origin.y, origin.z };
		beyond_values[first_axis] -= first_step;
		beyond_values[second_axis] -= second_step;
		const Vec3i beyond = vec3i(beyond_values[0], beyond_values[1], beyond_values[2]);
		const Vec3i sample = beyond + vec3i(SAMPLE_PADDING, SAMPLE_PADDING, SAMPLE_PADDING);
		if (sample.x < 0 || sample.y < 0 || sample.z < 0 || sample.x >= SAMPLE_SIZE || sample.y >= SAMPLE_SIZE || sample.z >= SAMPLE_SIZE) {
			return false;
		}
		const int sample_index = sample.x + SAMPLE_SIZE * (sample.y + SAMPLE_SIZE * sample.z);
		const bool capped = occupancy[sample_index] != 0 && material_ids[sample_index] == p_data.labels[outlier];
		if (mirror_on_face(p_cell, p_triangle_edges[0], p_triangle_edges[1], p_triangle_edges[2])) {
			return false;
		}
		if (mirror_on_face(p_cell, p_triangle_edges[3], p_triangle_edges[4], p_triangle_edges[5])) {
			return false;
		}
		const int previous = (outlier + 3) % 4;
		const int next = (outlier + 1) % 4;
		const Vec3 previous_cut = material_cut(p_data.points[outlier], p_data.site_points[outlier], p_data.points[previous], p_data.site_points[previous]);
		const Vec3 next_cut = material_cut(p_data.points[outlier], p_data.site_points[outlier], p_data.points[next], p_data.site_points[next]);
		append_oriented_triangle(p_cell, p_bits, p_data.points[outlier], previous_cut, next_cut, p_data.labels[outlier], p_data.labels[outlier], p_data.labels[outlier], vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		if (capped) {
			const Vec3 centre = (p_data.points[0] + p_data.points[1] + p_data.points[2] + p_data.points[3]) * 0.25f;
			append_oriented_triangle(p_cell, p_bits, centre, previous_cut, next_cut, p_data.labels[outlier], p_data.labels[outlier], p_data.labels[outlier], vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			append_oriented_triangle(p_cell, p_bits, centre, next_cut, p_data.points[next], majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			append_oriented_triangle(p_cell, p_bits, centre, p_data.points[next], p_data.points[opposite], majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			append_oriented_triangle(p_cell, p_bits, centre, p_data.points[opposite], p_data.points[previous], majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			append_oriented_triangle(p_cell, p_bits, centre, p_data.points[previous], previous_cut, majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
			return true;
		}
		append_oriented_triangle(p_cell, p_bits, p_data.points[opposite], p_data.points[next], next_cut, majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_data.points[opposite], next_cut, previous_cut, majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		append_oriented_triangle(p_cell, p_bits, p_data.points[opposite], previous_cut, p_data.points[previous], majority, majority, majority, vec3(0.0f, 0.0f, 0.0f), r_surfaces);
		return true;
	}

	void recolour_same_material_bridge(Vec3i p_cell, const std::vector<int32_t> &p_loop, int p_range_start, Surfaces &r_surfaces) {
		int32_t labels[4];
		for (int index = 0; index < 4; index++) {
			edge_sample(p_cell, p_loop[(size_t)index]);
			labels[index] = edge_label;
		}
		int32_t unique[4];
		int counts[4] = { 0, 0, 0, 0 };
		int unique_count = 0;
		for (int index = 0; index < 4; index++) {
			int found = -1;
			for (int existing = 0; existing < unique_count; existing++) {
				if (unique[existing] == labels[index]) {
					found = existing;
					break;
				}
			}
			if (found < 0) {
				unique[unique_count] = labels[index];
				found = unique_count;
				unique_count++;
			}
			counts[found]++;
		}
		if (unique_count != 3) {
			return;
		}
		int32_t duplicate = -1;
		for (int index = 0; index < unique_count; index++) {
			if (counts[index] == 2) {
				duplicate = unique[index];
			}
		}
		if (duplicate < 0) {
			return;
		}
		int first = -1;
		int second = -1;
		for (int index = 0; index < 4; index++) {
			if (labels[index] == duplicate) {
				if (first < 0) {
					first = index;
				} else if (second < 0) {
					second = index;
				}
			}
		}
		if (first < 0 || second < 0) {
			return;
		}
		if ((second - first) % 4 != 2) {
			return;
		}
		const int opposite = (first + 1) % 4;
		const int beyond = (first + 3) % 4;
		const std::vector<float> opposite_key = material_key(labels[opposite]);
		const std::vector<float> beyond_key = material_key(labels[beyond]);
		int32_t bridge = -1;
		if (key_before(opposite_key, beyond_key)) {
			bridge = labels[beyond];
		} else if (key_before(beyond_key, opposite_key)) {
			bridge = labels[opposite];
		} else {
			return;
		}
		const Col colour = material_colour(duplicate);
		for (size_t index = (size_t)p_range_start; index < r_surfaces.materials.size(); index++) {
			if (r_surfaces.materials[index] != bridge) {
				continue;
			}
			r_surfaces.materials[index] = duplicate;
			r_surfaces.colors[index] = colour;
		}
	}

	Vec3i vertex_key(Vec3i p_cell, int p_edge) const {
		if (p_edge < EDGE_COUNT) {
			const int *first = CORNER_OFFSETS[EDGE_CORNERS[p_edge][0]];
			const int *second = CORNER_OFFSETS[EDGE_CORNERS[p_edge][1]];
			const Vec3i offsets = vec3i(first[0] + second[0], first[1] + second[1], first[2] + second[2]);
			return p_cell * 4 + offsets * 2;
		}
		const int face = (p_edge - EDGE_COUNT) / 2;
		int offsets[3] = { 0, 0, 0 };
		for (int corner = 0; corner < 4; corner++) {
			const int *offset = CORNER_OFFSETS[FACE_CORNERS[face][corner]];
			offsets[0] += offset[0];
			offsets[1] += offset[1];
			offsets[2] += offset[2];
		}
		return p_cell * 4 + vec3i(offsets[0], offsets[1], offsets[2]);
	}

	bool same_face_triangle(Vec3i p_first_cell, const int *p_first_edges, int p_first_count, Vec3i p_second_cell, const std::array<int32_t, 3> &p_second_edges) const {
		if (p_first_count != 3) {
			return false;
		}
		Vec3i first[3];
		Vec3i second[3];
		for (int index = 0; index < 3; index++) {
			first[index] = vertex_key(p_first_cell, p_first_edges[index]);
			second[index] = vertex_key(p_second_cell, p_second_edges[index]);
		}
		for (int left = 0; left < 3; left++) {
			for (int right = left + 1; right < 3; right++) {
				const auto less = [](Vec3i p_a, Vec3i p_b) {
					if (p_a.x != p_b.x) return p_a.x < p_b.x;
					if (p_a.y != p_b.y) return p_a.y < p_b.y;
					return p_a.z < p_b.z;
				};
				if (less(first[right], first[left])) {
					const Vec3i swap = first[left];
					first[left] = first[right];
					first[right] = swap;
				}
				if (less(second[right], second[left])) {
					const Vec3i swap = second[left];
					second[left] = second[right];
					second[right] = swap;
				}
			}
		}
		for (int index = 0; index < 3; index++) {
			if (!(first[index] == second[index])) {
				return false;
			}
		}
		return true;
	}

	bool mirror_on_face(Vec3i p_cell, int p_first_edge, int p_second_edge, int p_third_edge) const {
		const CaseTable &table = case_table();
		const int common = table.edge_faces[p_first_edge] & table.edge_faces[p_second_edge] & table.edge_faces[p_third_edge];
		int face = -1;
		for (int candidate = 0; candidate < FACE_COUNT; candidate++) {
			if (common == (1 << candidate)) {
				face = candidate;
				break;
			}
		}
		if (face < 0) {
			return false;
		}
		const int axis = FACE_AXES[face / 2];
		Vec3i neighbor = p_cell;
		int neighbor_face = face + 1;
		int values[3] = { neighbor.x, neighbor.y, neighbor.z };
		if (face % 2 == 0) {
			values[axis] -= 1;
		} else {
			values[axis] += 1;
			neighbor_face = face - 1;
		}
		neighbor = vec3i(values[0], values[1], values[2]);
		int neighbor_bits = 0;
		for (int corner = 0; corner < 8; corner++) {
			const Vec3i sample = neighbor + vec3i(CORNER_OFFSETS[corner][0], CORNER_OFFSETS[corner][1], CORNER_OFFSETS[corner][2]) + vec3i(SAMPLE_PADDING, SAMPLE_PADDING, SAMPLE_PADDING);
			const int index = sample.x + SAMPLE_SIZE * (sample.y + SAMPLE_SIZE * sample.z);
			if (occupancy[index] != 0) {
				neighbor_bits |= 1 << corner;
			}
		}
		const int edges[3] = { p_first_edge, p_second_edge, p_third_edge };
		const std::vector<std::array<int32_t, 3>> &candidates = table.cases[neighbor_bits].face_triangles[neighbor_face];
		for (size_t index = 0; index < candidates.size(); index++) {
			if (same_face_triangle(p_cell, edges, 3, neighbor, candidates[index])) {
				return true;
			}
		}
		return false;
	}

	bool append_antiprism(Vec3i p_cell, int p_bits, const std::vector<std::vector<int32_t>> &p_groups, const std::vector<float> &p_field, Surfaces &r_surfaces) {
		if (p_groups.size() != 2) {
			return false;
		}
		std::array<int32_t, 3> caps[2];
		int edges[6];
		Vec3 points[6];
		int edge_count = 0;
		for (int group = 0; group < 2; group++) {
			if (p_groups[group].size() != 3) {
				return false;
			}
			std::array<int32_t, 3> cap = { p_groups[group][0], p_groups[group][1], p_groups[group][2] };
			std::sort(cap.begin(), cap.end());
			caps[group] = cap;
			for (int index = 0; index < 3; index++) {
				edges[edge_count] = p_groups[group][index];
				field_point(p_cell, p_groups[group][index], p_field, points[edge_count]);
				edge_count++;
			}
		}
		if (edge_count != 6) {
			return false;
		}
		const Vec3 centre = vec3((float)p_cell.x, (float)p_cell.y, (float)p_cell.z) + vec3(0.5f, 0.5f, 0.5f);
		int sides[6][3];
		int side_count = 0;
		for (int first = 0; first < 6; first++) {
			for (int second = first + 1; second < 6; second++) {
				for (int third = second + 1; third < 6; third++) {
					const Vec3 a = points[first];
					const Vec3 b = points[second];
					const Vec3 c = points[third];
					const Vec3 normal = cross(b - a, c - a);
					if (length_squared(normal) < 0.0000000001f) {
						continue;
					}
					int above = 0;
					int below = 0;
					for (int other = 0; other < 6; other++) {
						if (other == first || other == second || other == third) {
							continue;
						}
						const double side = (double)dot(normal, points[other] - a);
						if (side > 0.0001) {
							above++;
						} else if (side < -0.0001) {
							below++;
						}
					}
					if (above > 0 && below > 0) {
						continue;
					}
					std::array<int32_t, 3> triple = { edges[first], edges[second], edges[third] };
					std::sort(triple.begin(), triple.end());
					if (triple == caps[0] || triple == caps[1]) {
						continue;
					}
					if (side_count < 6) {
						sides[side_count][0] = first;
						sides[side_count][1] = second;
						sides[side_count][2] = third;
					}
					side_count++;
				}
			}
		}
		if (side_count != 6) {
			return false;
		}
		for (int index = 0; index < 6; index++) {
			const int first = sides[index][0];
			const int second = sides[index][1];
			const int third = sides[index][2];
			const Vec3 face_centre = (points[first] + points[second] + points[third]) / 3.0f;
			const Vec3 inside = centre - face_centre;
			int order[3] = { first, second, third };
			if ((double)dot(cross(points[second] - points[first], points[third] - points[first]), inside) > 0.0) {
				order[0] = first;
				order[1] = third;
				order[2] = second;
			}
			int32_t labels[3];
			Vec3 sites[3];
			Vec3 triangle[3];
			for (int corner = 0; corner < 3; corner++) {
				edge_sample(p_cell, edges[order[corner]]);
				labels[corner] = edge_label;
				sites[corner] = edge_site;
				triangle[corner] = points[order[corner]];
			}
			append_material_triangle(p_cell, p_bits, triangle, labels, sites, inside, r_surfaces);
		}
		return true;
	}

	static std::vector<float> uniform_field(const std::vector<uint8_t> &p_occupancy) {
		std::vector<float> field((size_t)FIELD_SIZE * FIELD_SIZE * FIELD_SIZE, 4.0f);
		const float *distances = field_distances();
		const int row_step = SAMPLE_SIZE;
		const int layer_step = SAMPLE_SIZE * SAMPLE_SIZE;
		const int field_row_step = FIELD_SIZE;
		const int field_layer_step = FIELD_SIZE * FIELD_SIZE;
		int solid_count = 0;
		for (size_t index = 0; index < p_occupancy.size(); index++) {
			solid_count += p_occupancy[index];
		}
		const bool skip_interior = solid_count * 4 > (int)p_occupancy.size();
		for (int z = 0; z < SAMPLE_SIZE; z++) {
			for (int y = 0; y < SAMPLE_SIZE; y++) {
				for (int x = 0; x < SAMPLE_SIZE; x++) {
					const int solid = x + SAMPLE_SIZE * (y + SAMPLE_SIZE * z);
					if (p_occupancy[solid] == 0) {
						continue;
					}
					bool surface = true;
					if (skip_interior && x > 0 && y > 0 && z > 0 && x < SAMPLE_SIZE - 1 && y < SAMPLE_SIZE - 1 && z < SAMPLE_SIZE - 1) {
						surface = false;
						if (p_occupancy[solid - 1] == 0 || p_occupancy[solid + 1] == 0) {
							surface = true;
						} else if (p_occupancy[solid - row_step] == 0 || p_occupancy[solid + row_step] == 0) {
							surface = true;
						} else if (p_occupancy[solid - layer_step] == 0 || p_occupancy[solid + layer_step] == 0) {
							surface = true;
						}
						if (!surface) {
							for (int dz = -1; dz <= 1 && !surface; dz++) {
								for (int dy = -1; dy <= 1 && !surface; dy++) {
									for (int dx = -1; dx <= 1; dx++) {
										if (dx == 0 && dy == 0 && dz == 0) {
											continue;
										}
										if (p_occupancy[solid + dx + row_step * dy + layer_step * dz] == 0) {
											surface = true;
											break;
										}
									}
								}
							}
						}
					}
					if (!surface) {
						continue;
					}
					const int target = (x + FIELD_RADIUS) + FIELD_SIZE * ((y + FIELD_RADIUS) + FIELD_SIZE * (z + FIELD_RADIUS));
					int distance_index = 0;
					for (int dz = 0; dz < FIELD_RADIUS * 2 + 1; dz++) {
						const int layer_base = target + (dz - FIELD_RADIUS) * field_layer_step - FIELD_RADIUS * field_row_step - FIELD_RADIUS;
						for (int dy = 0; dy < FIELD_RADIUS * 2 + 1; dy++) {
							const int row_base = layer_base + dy * field_row_step;
							for (int dx = 0; dx < FIELD_RADIUS * 2 + 1; dx++) {
								const float distance = distances[distance_index];
								distance_index++;
								const int slot = row_base + dx;
								if (distance < field[(size_t)slot]) {
									field[(size_t)slot] = distance;
								}
							}
						}
					}
				}
			}
		}
		return field;
	}

	std::array<uint8_t, 27> build_owners(const uint8_t *p_present) const {
		std::array<uint8_t, 27> owners;
		for (int state_x = 0; state_x < 3; state_x++) {
			for (int state_y = 0; state_y < 3; state_y++) {
				for (int state_z = 0; state_z < 3; state_z++) {
					bool found = false;
					Vec3i winner = vec3i(0, 0, 0);
					int x_offsets[2];
					int x_count = 0;
					int y_offsets[2];
					int y_count = 0;
					int z_offsets[2];
					int z_count = 0;
					for (int axis = 0; axis < 3; axis++) {
						const int state = axis == 0 ? state_x : (axis == 1 ? state_y : state_z);
						int offsets[2];
						int count = 0;
						if (state == 0) {
							offsets[count++] = -1;
							offsets[count++] = 0;
						} else if (state == 2) {
							offsets[count++] = 0;
							offsets[count++] = 1;
						} else {
							offsets[count++] = 0;
						}
						if (axis == 0) {
							for (int index = 0; index < count; index++) x_offsets[index] = offsets[index];
							x_count = count;
						} else if (axis == 1) {
							for (int index = 0; index < count; index++) y_offsets[index] = offsets[index];
							y_count = count;
						} else {
							for (int index = 0; index < count; index++) z_offsets[index] = offsets[index];
							z_count = count;
						}
					}
					for (int xi = 0; xi < x_count && !found; xi++) {
						for (int yi = 0; yi < y_count && !found; yi++) {
							for (int zi = 0; zi < z_count; zi++) {
								const int index = (x_offsets[xi] + 1) + 3 * ((y_offsets[yi] + 1) + 3 * (z_offsets[zi] + 1));
								if (p_present[index] != 0) {
									winner = vec3i(x_offsets[xi], y_offsets[yi], z_offsets[zi]);
									found = true;
									break;
								}
							}
						}
					}
					owners[(size_t)((state_x * 3 + state_y) * 3 + state_z)] = winner == vec3i(0, 0, 0) ? 1 : 2;
				}
			}
		}
		return owners;
	}

	Surfaces build_surfaces() {
		Surfaces surfaces;
		std::vector<uint8_t> occupancy_copy(occupancy, occupancy + MARCH_SAMPLE_CELLS);
		std::vector<float> field = uniform_field(occupancy_copy);
		const std::array<uint8_t, 27> owners = build_owners(present);
		const CaseTable &table = case_table();
		for (int z = -MESH_PADDING; z <= CHUNK; z++) {
			for (int y = -MESH_PADDING; y <= CHUNK; y++) {
				for (int x = -MESH_PADDING; x <= CHUNK; x++) {
					const int origin = (x + SAMPLE_PADDING) + SAMPLE_SIZE * ((y + SAMPLE_PADDING) + SAMPLE_SIZE * (z + SAMPLE_PADDING));
					int bits = 0;
					int32_t cell_material = -1;
					bool cell_mixed = false;
					for (int corner = 0; corner < 8; corner++) {
						const int sample = origin + CORNER_STEPS[corner];
						if (occupancy[sample] == 0) {
							continue;
						}
						bits |= 1 << corner;
						const int32_t corner_material = material_ids[sample];
						if (cell_material < 0) {
							cell_material = corner_material;
						} else if (corner_material != cell_material) {
							cell_mixed = true;
						}
					}
					if (bits == 0 || bits == 255) {
						continue;
					}
					const Vec3i cell = vec3i(x, y, z);
					const int state_x = x <= 0 ? 0 : (x >= CHUNK - 2 ? 2 : 1);
					const int state_y = y <= 0 ? 0 : (y >= CHUNK - 2 ? 2 : 1);
					const int state_z = z <= 0 ? 0 : (z >= CHUNK - 2 ? 2 : 1);
					const int owner_index = (state_x * 3 + state_y) * 3 + state_z;
					if (owners[(size_t)owner_index] == 2) {
						continue;
					}
					const CaseData &data = table.cases[bits];
					if (table.opposite[bits] && append_antiprism(cell, bits, data.triangles, field, surfaces)) {
						continue;
					}
					for (size_t loop_index = 0; loop_index < data.loops.size(); loop_index++) {
						const std::vector<int32_t> &loop = data.loops[loop_index];
						std::vector<int32_t> triangle_edges = data.triangles[loop_index];
						std::vector<Vec3> loop_points;
						LoopData data_loop;
						if (loop.size() == 4) {
							loop_data(cell, loop, field, data_loop);
							loop_points.assign(data_loop.points, data_loop.points + 4);
							if (cell_mixed && append_two_two_face_partition(cell, bits, loop, data_loop, surfaces)) {
								continue;
							}
							if (cell_mixed && append_material_corner(cell, bits, loop, triangle_edges, data_loop, surfaces)) {
								continue;
							}
							if (data_loop.uniform && quad_fan_ambiguous(data_loop)) {
								append_quad_fan(cell, bits, loop, data_loop, false, surfaces);
								continue;
							}
							std::vector<int32_t> flat_diagonal = canonical_flat_quad(loop, data_loop);
							if (!flat_diagonal.empty()) {
								triangle_edges = flat_diagonal;
							} else if (cell_mixed) {
								std::vector<int32_t> material_diagonal_edges = material_diagonal(loop, data_loop);
								if (!material_diagonal_edges.empty()) {
									triangle_edges = material_diagonal_edges;
								}
							}
						} else {
							for (size_t index = 0; index < loop.size(); index++) {
								Vec3 point;
								field_point(cell, loop[index], field, point);
								loop_points.push_back(point);
							}
						}
						const int range_start = (int)surfaces.positions.size();
						for (size_t index = 0; index + 2 < triangle_edges.size(); index += 3) {
							const int first_edge = triangle_edges[index];
							const int second_edge = triangle_edges[index + 1];
							const int third_edge = triangle_edges[index + 2];
							if (mirror_on_face(cell, first_edge, second_edge, third_edge)) {
								continue;
							}
							const Vec3 first_point = loop_point(loop, loop_points, first_edge, cell, field);
							const Vec3 second_point = loop_point(loop, loop_points, second_edge, cell, field);
							const Vec3 third_point = loop_point(loop, loop_points, third_edge, cell, field);
							if (cell_mixed) {
								edge_sample(cell, first_edge);
								const Vec3 first_site = edge_site;
								const int32_t first_label = edge_label;
								edge_sample(cell, second_edge);
								const Vec3 second_site = edge_site;
								const int32_t second_label = edge_label;
								edge_sample(cell, third_edge);
								const Vec3 third_site = edge_site;
								const int32_t third_label = edge_label;
								const Vec3 points[3] = { first_point, second_point, third_point };
								const int32_t labels[3] = { first_label, second_label, third_label };
								const Vec3 sites[3] = { first_site, second_site, third_site };
								append_material_triangle(cell, bits, points, labels, sites, vec3(0.0f, 0.0f, 0.0f), surfaces);
								continue;
							}
							append_oriented_triangle(cell, bits, first_point, second_point, third_point, cell_material, cell_material, cell_material, vec3(0.0f, 0.0f, 0.0f), surfaces);
						}
						if (cell_mixed && loop.size() == 4) {
							recolour_same_material_bridge(cell, loop, range_start, surfaces);
						}
					}
				}
			}
		}
		return surfaces;
	}

	std::vector<int32_t> position_ids(const std::vector<Vec3> &p_positions) const {
		std::vector<int32_t> ids(p_positions.size());
		std::unordered_map<Vec3i, int32_t, Vec3iHash, Vec3iEqual> known;
		for (size_t vertex = 0; vertex < p_positions.size(); vertex++) {
			const Vec3i key = position_key(p_positions[vertex]);
			auto found = known.find(key);
			if (found != known.end()) {
				ids[vertex] = found->second;
			} else {
				ids[vertex] = (int32_t)known.size();
				known.emplace(key, ids[vertex]);
			}
		}
		return ids;
	}

	static std::vector<int32_t> drop_degenerate_triangles(const std::vector<int32_t> &p_ids, const std::vector<int32_t> &p_indices) {
		std::vector<int32_t> kept;
		for (size_t triangle = 0; triangle + 2 < p_indices.size(); triangle += 3) {
			const int32_t first = p_ids[(size_t)p_indices[triangle]];
			const int32_t second = p_ids[(size_t)p_indices[triangle + 1]];
			const int32_t third = p_ids[(size_t)p_indices[triangle + 2]];
			if (first == second || second == third || first == third) {
				continue;
			}
			kept.push_back(p_indices[triangle]);
			kept.push_back(p_indices[triangle + 1]);
			kept.push_back(p_indices[triangle + 2]);
		}
		return kept;
	}

	Vec3 triangle_normal(const std::vector<Vec3> &p_positions, const std::vector<int32_t> &p_indices, size_t p_base) const {
		return cross(p_positions[(size_t)p_indices[p_base + 1]] - p_positions[(size_t)p_indices[p_base]], p_positions[(size_t)p_indices[p_base + 2]] - p_positions[(size_t)p_indices[p_base]]);
	}

	std::vector<int32_t> drop_opposite_duplicate_triangles(const std::vector<Vec3> &p_positions, const std::vector<int32_t> &p_ids, const std::vector<int32_t> &p_indices) const {
		std::unordered_map<int64_t, std::vector<int32_t>> groups;
		const size_t triangle_count = p_indices.size() / 3;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			int32_t first = p_ids[(size_t)p_indices[triangle * 3]];
			int32_t second = p_ids[(size_t)p_indices[triangle * 3 + 1]];
			int32_t third = p_ids[(size_t)p_indices[triangle * 3 + 2]];
			if (first > second) {
				const int32_t swap = first;
				first = second;
				second = swap;
			}
			if (second > third) {
				const int32_t swap = second;
				second = third;
				third = swap;
			}
			if (first > second) {
				const int32_t swap = first;
				first = second;
				second = swap;
			}
			const int64_t key = ((int64_t)first << 42) | ((int64_t)second << 21) | (int64_t)third;
			groups[key].push_back((int32_t)triangle);
		}
		std::vector<uint8_t> removed(triangle_count, 0);
		for (auto &entry : groups) {
			std::vector<int32_t> &list = entry.second;
			if (list.size() < 2) {
				continue;
			}
			const int32_t head = list[0];
			const Vec3 head_normal = triangle_normal(p_positions, p_indices, (size_t)head * 3);
			for (size_t index = 1; index < list.size(); index++) {
				const int32_t other = list[index];
				if ((double)dot(head_normal, triangle_normal(p_positions, p_indices, (size_t)other * 3)) < 0.0) {
					removed[(size_t)head] = 1;
					removed[(size_t)other] = 1;
				} else {
					removed[(size_t)other] = 1;
				}
			}
		}
		std::vector<int32_t> kept;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			if (removed[triangle] != 0) {
				continue;
			}
			kept.push_back(p_indices[triangle * 3]);
			kept.push_back(p_indices[triangle * 3 + 1]);
			kept.push_back(p_indices[triangle * 3 + 2]);
		}
		return kept;
	}

	Surfaces weld(const Surfaces &p_surfaces) const {
		Surfaces welded;
		welded.indices.resize(p_surfaces.indices.size());
		struct WeldKey {
			Vec3i position;
			Vec3i normal;
			int32_t material;
			bool operator==(const WeldKey &p_other) const {
				return position == p_other.position && normal == p_other.normal && material == p_other.material;
			}
		};
		struct WeldHash {
			size_t operator()(const WeldKey &p_key) const {
				Vec3iHash hasher;
				uint64_t hash = hasher(p_key.position);
				hash = (hash ^ (uint32_t)p_key.normal.x) * 1099511628211ull;
				hash = (hash ^ (uint32_t)p_key.normal.y) * 1099511628211ull;
				hash = (hash ^ (uint32_t)p_key.normal.z) * 1099511628211ull;
				hash = (hash ^ (uint32_t)p_key.material) * 1099511628211ull;
				return (size_t)hash;
			}
		};
		std::unordered_map<WeldKey, int32_t, WeldHash> vertices;
		for (size_t index = 0; index < p_surfaces.indices.size(); index++) {
			const int32_t source = p_surfaces.indices[index];
			const Vec3 position = p_surfaces.positions[(size_t)source];
			const Vec3 normal = p_surfaces.normals[(size_t)source];
			const WeldKey key = { position_key(position), normal_key(normal), p_surfaces.materials[(size_t)source] };
			auto found = vertices.find(key);
			if (found != vertices.end()) {
				welded.indices[index] = found->second;
				continue;
			}
			const int32_t vertex = (int32_t)welded.positions.size();
			welded.positions.push_back(position);
			welded.normals.push_back(normal);
			welded.colors.push_back(p_surfaces.colors[(size_t)source]);
			welded.materials.push_back(p_surfaces.materials[(size_t)source]);
			vertices.emplace(key, vertex);
			welded.indices[index] = vertex;
		}
		return welded;
	}

	Surfaces rebuild_flat_normals(const Surfaces &p_surfaces) {
		Surfaces result;
		if (p_surfaces.indices.empty()) {
			return p_surfaces;
		}
		std::vector<Vec3> face_normals;
		std::unordered_map<Vec3i, Vec3, Vec3iHash, Vec3iEqual> smooth_map;
		const bool use_smooth = smooth_normals && !p_surfaces.indices.empty() && !skip_normals;
		if (use_smooth) {
			face_normals.resize(p_surfaces.indices.size() / 3);
			for (size_t triangle = 0; triangle + 2 < p_surfaces.indices.size(); triangle += 3) {
				const Vec3 first = p_surfaces.positions[(size_t)p_surfaces.indices[triangle]];
				const Vec3 second = p_surfaces.positions[(size_t)p_surfaces.indices[triangle + 1]];
				const Vec3 third = p_surfaces.positions[(size_t)p_surfaces.indices[triangle + 2]];
				Vec3 normal = p_surfaces.normals[(size_t)p_surfaces.indices[triangle]];
				const Vec3 winding = cross(second - first, third - first);
				if (length_squared(winding) >= 0.0000000001f) {
					const Vec3 face = normalized(winding);
					const Vec3 centre = (first + second + third) / 3.0f;
					const int32_t plus_values[3] = { round_int((double)centre.x + (double)face.x * 0.3), round_int((double)centre.y + (double)face.y * 0.3), round_int((double)centre.z + (double)face.z * 0.3) };
					const int32_t minus_values[3] = { round_int((double)centre.x - (double)face.x * 0.3), round_int((double)centre.y - (double)face.y * 0.3), round_int((double)centre.z - (double)face.z * 0.3) };
					const Vec3i plus = vec3i(plus_values[0] + SAMPLE_PADDING, plus_values[1] + SAMPLE_PADDING, plus_values[2] + SAMPLE_PADDING);
					const Vec3i minus = vec3i(minus_values[0] + SAMPLE_PADDING, minus_values[1] + SAMPLE_PADDING, minus_values[2] + SAMPLE_PADDING);
					if (plus.x >= 0 && plus.y >= 0 && plus.z >= 0 && plus.x < SAMPLE_SIZE && plus.y < SAMPLE_SIZE && plus.z < SAMPLE_SIZE &&
							minus.x >= 0 && minus.y >= 0 && minus.z >= 0 && minus.x < SAMPLE_SIZE && minus.y < SAMPLE_SIZE && minus.z < SAMPLE_SIZE) {
						const bool plus_solid = occupancy[plus.x + SAMPLE_SIZE * (plus.y + SAMPLE_SIZE * plus.z)] != 0;
						const bool minus_solid = occupancy[minus.x + SAMPLE_SIZE * (minus.y + SAMPLE_SIZE * minus.z)] != 0;
						if (plus_solid != minus_solid) {
							normal = plus_solid ? -face : face;
						}
					}
				}
				face_normals[triangle / 3] = normal;
				const float area = length(winding);
				const Vec3 points[3] = { first, second, third };
				for (int index = 0; index < 3; index++) {
					const Vec3i key = position_key(points[index]);
					auto found = smooth_map.find(key);
					const Vec3 scaled = normal * area;
					if (found == smooth_map.end()) {
						smooth_map.emplace(key, scaled);
					} else {
						found->second = found->second + scaled;
					}
				}
			}
		}
		result.positions.reserve(p_surfaces.indices.size());
		result.normals.reserve(p_surfaces.indices.size());
		result.colors.reserve(p_surfaces.indices.size());
		result.materials.reserve(p_surfaces.indices.size());
		result.indices.reserve(p_surfaces.indices.size());
		for (size_t triangle = 0; triangle + 2 < p_surfaces.indices.size(); triangle += 3) {
			const Vec3 first = p_surfaces.positions[(size_t)p_surfaces.indices[triangle]];
			const Vec3 second = p_surfaces.positions[(size_t)p_surfaces.indices[triangle + 1]];
			const Vec3 third = p_surfaces.positions[(size_t)p_surfaces.indices[triangle + 2]];
			Vec3 normal = p_surfaces.normals[(size_t)p_surfaces.indices[triangle]];
			if (!skip_normals) {
				if (smooth_normals) {
					normal = face_normals[triangle / 3];
				} else {
					const Vec3 winding = cross(second - first, third - first);
					if (length_squared(winding) >= 0.0000000001f) {
						const Vec3 face = normalized(winding);
						const Vec3 centre = (first + second + third) / 3.0f;
						const int32_t plus_values[3] = { round_int((double)centre.x + (double)face.x * 0.3), round_int((double)centre.y + (double)face.y * 0.3), round_int((double)centre.z + (double)face.z * 0.3) };
						const int32_t minus_values[3] = { round_int((double)centre.x - (double)face.x * 0.3), round_int((double)centre.y - (double)face.y * 0.3), round_int((double)centre.z - (double)face.z * 0.3) };
						const Vec3i plus = vec3i(plus_values[0] + SAMPLE_PADDING, plus_values[1] + SAMPLE_PADDING, plus_values[2] + SAMPLE_PADDING);
						const Vec3i minus = vec3i(minus_values[0] + SAMPLE_PADDING, minus_values[1] + SAMPLE_PADDING, minus_values[2] + SAMPLE_PADDING);
						if (plus.x >= 0 && plus.y >= 0 && plus.z >= 0 && plus.x < SAMPLE_SIZE && plus.y < SAMPLE_SIZE && plus.z < SAMPLE_SIZE &&
								minus.x >= 0 && minus.y >= 0 && minus.z >= 0 && minus.x < SAMPLE_SIZE && minus.y < SAMPLE_SIZE && minus.z < SAMPLE_SIZE) {
							const bool plus_solid = occupancy[plus.x + SAMPLE_SIZE * (plus.y + SAMPLE_SIZE * plus.z)] != 0;
							const bool minus_solid = occupancy[minus.x + SAMPLE_SIZE * (minus.y + SAMPLE_SIZE * minus.z)] != 0;
							if (plus_solid != minus_solid) {
								normal = plus_solid ? -face : face;
							}
						}
					}
				}
			}
			const int32_t vertex = (int32_t)result.positions.size();
			result.positions.push_back(first);
			result.positions.push_back(second);
			result.positions.push_back(third);
			Vec3 first_normal = normal;
			Vec3 second_normal = normal;
			Vec3 third_normal = normal;
			if (smooth_normals && !skip_normals) {
				first_normal = smooth_value(smooth_map, first, normal);
				second_normal = smooth_value(smooth_map, second, normal);
				third_normal = smooth_value(smooth_map, third, normal);
			}
			result.normals.push_back(first_normal);
			result.normals.push_back(second_normal);
			result.normals.push_back(third_normal);
			const Col colour = p_surfaces.colors[(size_t)p_surfaces.indices[triangle]];
			result.colors.push_back(colour);
			result.colors.push_back(colour);
			result.colors.push_back(colour);
			const int32_t material = p_surfaces.materials[(size_t)p_surfaces.indices[triangle]];
			result.materials.push_back(material);
			result.materials.push_back(material);
			result.materials.push_back(material);
			result.indices.push_back(vertex);
			result.indices.push_back(vertex + 1);
			result.indices.push_back(vertex + 2);
		}
		return weld(result);
	}

	Vec3 smooth_value(std::unordered_map<Vec3i, Vec3, Vec3iHash, Vec3iEqual> &p_map, Vec3 p_point, Vec3 p_normal) const {
		auto found = p_map.find(position_key(p_point));
		Vec3 value = found == p_map.end() ? vec3(0.0f, 0.0f, 0.0f) : found->second;
		if (length_squared(value) > 0.0000000001f) {
			return normalized(value);
		}
		return p_normal;
	}

	Surfaces compact_mesh(const Surfaces &p_surfaces, const std::vector<int32_t> &p_triangles, const std::unordered_set<int32_t> &p_removed) const {
		std::vector<int32_t> kept;
		const size_t triangle_count = p_triangles.size() / 3;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			if (p_removed.find((int32_t)triangle) != p_removed.end()) {
				continue;
			}
			kept.push_back(p_triangles[triangle * 3]);
			kept.push_back(p_triangles[triangle * 3 + 1]);
			kept.push_back(p_triangles[triangle * 3 + 2]);
		}
		std::unordered_map<int32_t, int32_t> vertex_map;
		Surfaces merged;
		for (size_t index = 0; index < kept.size(); index++) {
			const int32_t vertex = kept[index];
			auto found = vertex_map.find(vertex);
			if (found != vertex_map.end()) {
				continue;
			}
			vertex_map.emplace(vertex, (int32_t)merged.positions.size());
			merged.positions.push_back(p_surfaces.positions[(size_t)vertex]);
			merged.normals.push_back(p_surfaces.normals[(size_t)vertex]);
			merged.colors.push_back(p_surfaces.colors[(size_t)vertex]);
			merged.materials.push_back(p_surfaces.materials[(size_t)vertex]);
		}
		merged.indices.resize(kept.size());
		for (size_t index = 0; index < kept.size(); index++) {
			merged.indices[index] = vertex_map[kept[index]];
		}
		return merged;
	}

	void cache_merge_triangle(int32_t p_triangle, const std::vector<int32_t> &p_triangles, const Surfaces &p_surfaces,
			std::vector<Vec3> &r_triangle_normals, std::vector<int32_t> &r_triangle_keys, std::vector<int32_t> &r_triangle_materials) const {
		const size_t base = (size_t)p_triangle * 3;
		const Vec3 first = p_surfaces.positions[(size_t)p_triangles[base]];
		Vec3 normal = cross(p_surfaces.positions[(size_t)p_triangles[base + 1]] - first, p_surfaces.positions[(size_t)p_triangles[base + 2]] - first);
		r_triangle_materials[(size_t)p_triangle] = p_surfaces.materials[(size_t)p_triangles[base]];
		if (length_squared(normal) < 0.0000000001f) {
			r_triangle_keys[base] = DEGENERATE_NORMAL_KEY;
			r_triangle_keys[base + 1] = 0;
			r_triangle_keys[base + 2] = 0;
			return;
		}
		normal = -normalized(normal);
		r_triangle_normals[(size_t)p_triangle] = normal;
		r_triangle_keys[base] = round_int((double)normal.x * 1024.0);
		r_triangle_keys[base + 1] = round_int((double)normal.y * 1024.0);
		r_triangle_keys[base + 2] = round_int((double)normal.z * 1024.0);
	}

	static void register_merge_triangle(int32_t p_triangle, const std::vector<int32_t> &p_triangles, std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles) {
		const size_t base = (size_t)p_triangle * 3;
		for (int corner = 0; corner < 3; corner++) {
			r_vertex_triangles[p_triangles[base + (size_t)corner]].push_back(p_triangle);
		}
	}

	static void unregister_merge_triangle(int32_t p_triangle, const std::vector<int32_t> &p_triangles, std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles) {
		const size_t base = (size_t)p_triangle * 3;
		for (int corner = 0; corner < 3; corner++) {
			auto found = r_vertex_triangles.find(p_triangles[base + (size_t)corner]);
			if (found == r_vertex_triangles.end()) {
				continue;
			}
			std::vector<int32_t> &incident = found->second;
			for (size_t index = 0; index < incident.size(); index++) {
				if (incident[index] == p_triangle) {
					incident.erase(incident.begin() + index);
					break;
				}
			}
		}
	}

	std::vector<int32_t> merge_coplanar_vertex(int32_t p_vertex, std::vector<int32_t> &r_triangles, const Surfaces &r_surfaces,
			std::vector<Vec3> &r_triangle_normals, std::vector<int32_t> &r_triangle_keys, std::vector<int32_t> &r_triangle_materials,
			const std::vector<int32_t> &p_incident, std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles,
			std::unordered_set<int32_t> &r_removed) {
		const int incident_count = (int)p_incident.size();
		const int32_t first_index = p_incident[0];
		const size_t first_base = (size_t)first_index * 3;
		if (r_triangle_keys[first_base] == DEGENERATE_NORMAL_KEY) {
			return {};
		}
		const int32_t normal_key_x = r_triangle_keys[first_base];
		const int32_t normal_key_y = r_triangle_keys[first_base + 1];
		const int32_t normal_key_z = r_triangle_keys[first_base + 2];
		const int32_t material = r_triangle_materials[(size_t)first_index];
		for (int index = 0; index < incident_count; index++) {
			const int32_t triangle_index = p_incident[(size_t)index];
			if (r_triangle_materials[(size_t)triangle_index] != material) {
				return {};
			}
			const size_t key_base = (size_t)triangle_index * 3;
			if (r_triangle_keys[key_base] != normal_key_x || r_triangle_keys[key_base + 1] != normal_key_y || r_triangle_keys[key_base + 2] != normal_key_z) {
				return {};
			}
		}
		const Vec3 first_normal = r_triangle_normals[(size_t)first_index];
		merge_stamp += 1;
		const int32_t stamp = merge_stamp;
		if (merge_next.size() < r_surfaces.positions.size()) {
			merge_next.resize(r_surfaces.positions.size());
			merge_next_stamp.resize(r_surfaces.positions.size());
			merge_previous_stamp.resize(r_surfaces.positions.size());
		}
		int32_t start = -1;
		int links = 0;
		for (int index = 0; index < incident_count; index++) {
			const int32_t triangle_index = p_incident[(size_t)index];
			const size_t base = (size_t)triangle_index * 3;
			int corner = -1;
			if (r_triangles[base] == p_vertex) {
				corner = 0;
			} else if (r_triangles[base + 1] == p_vertex) {
				corner = 1;
			} else if (r_triangles[base + 2] == p_vertex) {
				corner = 2;
			} else {
				return {};
			}
			const int32_t first = r_triangles[base + (size_t)((corner + 1) % 3)];
			const int32_t second = r_triangles[base + (size_t)((corner + 2) % 3)];
			if (merge_next_stamp[(size_t)first] == stamp || merge_previous_stamp[(size_t)second] == stamp) {
				return {};
			}
			if (start < 0) {
				start = first;
			}
			merge_next[(size_t)first] = second;
			merge_next_stamp[(size_t)first] = stamp;
			merge_previous_stamp[(size_t)second] = stamp;
			links++;
		}
		if (links != incident_count) {
			return {};
		}
		std::vector<int32_t> cycle;
		cycle.reserve((size_t)links);
		cycle.push_back(start);
		int32_t current = merge_next[(size_t)start];
		while (current != start) {
			if ((int)cycle.size() > links || merge_next_stamp[(size_t)current] != stamp) {
				return {};
			}
			cycle.push_back(current);
			current = merge_next[(size_t)current];
		}
		if ((int)cycle.size() != links) {
			return {};
		}
		const Vec3 shading_normal = r_surfaces.normals[(size_t)p_vertex];
		const Vec3i shading_key = normal_key(shading_normal);
		for (size_t index = 0; index < cycle.size(); index++) {
			if (!(normal_key(r_surfaces.normals[(size_t)cycle[index]]) == shading_key)) {
				return {};
			}
		}
		int orientation = 0;
		for (size_t index = 0; index < cycle.size(); index++) {
			const Vec3 first = r_surfaces.positions[(size_t)cycle[index]];
			const Vec3 second = r_surfaces.positions[(size_t)cycle[(index + 1) % cycle.size()]];
			const Vec3 third = r_surfaces.positions[(size_t)cycle[(index + 2) % cycle.size()]];
			const double turn = (double)dot(cross(second - first, third - second), first_normal);
			if (std::fabs(turn) < 0.000001) {
				return {};
			}
			const int direction = turn > 0.0 ? 1 : -1;
			if (orientation == 0) {
				orientation = direction;
			} else if (orientation != direction) {
				return {};
			}
		}
		if ((double)dot(cross(r_surfaces.positions[(size_t)cycle[1]] - r_surfaces.positions[(size_t)cycle[0]], r_surfaces.positions[(size_t)cycle[2]] - r_surfaces.positions[(size_t)cycle[0]]), first_normal) > 0.0) {
			std::reverse(cycle.begin(), cycle.end());
		}
		std::vector<std::array<int32_t, 3>> added;
		for (size_t index = 1; index + 1 < cycle.size(); index++) {
			const std::array<int32_t, 3> triangle = { cycle[0], cycle[index], cycle[index + 1] };
			const Vec3 first = r_surfaces.positions[(size_t)triangle[0]];
			const Vec3 second = r_surfaces.positions[(size_t)triangle[1]];
			const Vec3 third = r_surfaces.positions[(size_t)triangle[2]];
			if ((double)dot(cross(second - first, third - first), first_normal) >= 0.0) {
				return {};
			}
			added.push_back(triangle);
		}
		for (int index = 0; index < incident_count; index++) {
			const int32_t triangle_index = p_incident[(size_t)index];
			r_removed.insert(triangle_index);
			unregister_merge_triangle(triangle_index, r_triangles, r_vertex_triangles);
		}
		for (size_t index = 0; index < added.size(); index++) {
			const std::array<int32_t, 3> &triangle = added[index];
			const int32_t triangle_index = (int32_t)(r_triangles.size() / 3);
			r_triangles.push_back(triangle[0]);
			r_triangles.push_back(triangle[1]);
			r_triangles.push_back(triangle[2]);
			const Vec3 first = r_surfaces.positions[(size_t)triangle[0]];
			Vec3 normal = cross(r_surfaces.positions[(size_t)triangle[1]] - first, r_surfaces.positions[(size_t)triangle[2]] - first);
			r_triangle_materials.push_back(r_surfaces.materials[(size_t)triangle[0]]);
			if (length_squared(normal) < 0.0000000001f) {
				r_triangle_keys.push_back(DEGENERATE_NORMAL_KEY);
				r_triangle_keys.push_back(0);
				r_triangle_keys.push_back(0);
				r_triangle_normals.push_back(vec3(0.0f, 0.0f, 0.0f));
			} else {
				normal = -normalized(normal);
				r_triangle_normals.push_back(normal);
				r_triangle_keys.push_back(round_int((double)normal.x * 1024.0));
				r_triangle_keys.push_back(round_int((double)normal.y * 1024.0));
				r_triangle_keys.push_back(round_int((double)normal.z * 1024.0));
			}
			register_merge_triangle(triangle_index, r_triangles, r_vertex_triangles);
		}
		return cycle;
	}

	Surfaces merge_coplanar_fans(const Surfaces &p_surfaces) {
		if (p_surfaces.indices.empty()) {
			return p_surfaces;
		}
		std::vector<int32_t> triangles = p_surfaces.indices;
		const size_t triangle_count = triangles.size() / 3;
		std::vector<Vec3> triangle_normals(triangle_count);
		std::vector<int32_t> triangle_keys(triangle_count * 3);
		std::vector<int32_t> triangle_materials(triangle_count);
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			cache_merge_triangle((int32_t)triangle, triangles, p_surfaces, triangle_normals, triangle_keys, triangle_materials);
		}
		std::unordered_map<int32_t, std::vector<int32_t>> vertex_triangles;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			register_merge_triangle((int32_t)triangle, triangles, vertex_triangles);
		}
		merge_next.assign(p_surfaces.positions.size(), 0);
		merge_next_stamp.assign(p_surfaces.positions.size(), 0);
		merge_previous_stamp.assign(p_surfaces.positions.size(), 0);
		std::unordered_set<int32_t> removed;
		std::vector<uint8_t> merged(p_surfaces.positions.size(), 0);
		std::vector<int32_t> queue;
		for (size_t vertex = 0; vertex < p_surfaces.positions.size(); vertex++) {
			auto found = vertex_triangles.find((int32_t)vertex);
			if (found != vertex_triangles.end() && found->second.size() >= 3) {
				queue.push_back((int32_t)vertex);
			}
		}
		std::vector<uint8_t> queued(p_surfaces.positions.size(), 0);
		for (size_t index = 0; index < queue.size(); index++) {
			queued[(size_t)queue[index]] = 1;
		}
		while (!queue.empty()) {
			const int32_t vertex = queue.back();
			queue.pop_back();
			queued[(size_t)vertex] = 0;
			if (merged[(size_t)vertex] != 0) {
				continue;
			}
			auto found = vertex_triangles.find(vertex);
			if (found == vertex_triangles.end()) {
				continue;
			}
			if (found->second.size() < 3) {
				continue;
			}
			std::vector<int32_t> incident = found->second;
			std::vector<int32_t> cycle = merge_coplanar_vertex(vertex, triangles, p_surfaces, triangle_normals, triangle_keys, triangle_materials, incident, vertex_triangles, removed);
			if (cycle.empty()) {
				continue;
			}
			merged[(size_t)vertex] = 1;
			for (size_t index = 0; index < cycle.size(); index++) {
				const int32_t link_vertex = cycle[index];
				if (queued[(size_t)link_vertex] == 0) {
					queued[(size_t)link_vertex] = 1;
					queue.push_back(link_vertex);
				}
			}
		}
		if (removed.empty()) {
			return p_surfaces;
		}
		return compact_mesh(p_surfaces, triangles, removed);
	}

	std::vector<uint8_t> dissolve_seam_vertices(const Surfaces &p_surfaces, const std::vector<Vec3> &p_triangle_normals) {
		const size_t count = p_surfaces.positions.size();
		std::vector<uint8_t> seam(count, 0);
		std::unordered_map<int64_t, int64_t> edges;
		const size_t triangle_count = p_surfaces.indices.size() / 3;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			const size_t base = triangle * 3;
			for (int corner = 0; corner < 3; corner++) {
				const int32_t first = p_surfaces.indices[base + (size_t)corner];
				const int32_t second = p_surfaces.indices[base + (size_t)((corner + 1) % 3)];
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
				if ((double)dot(p_triangle_normals[(size_t)other], p_triangle_normals[triangle]) < DISSOLVE_CREASE_COSINE) {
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
		for (size_t index = 0; index < p_surfaces.positions.size(); index++) {
			const Vec3i key = position_key(p_surfaces.positions[index]);
			auto found = known.find(key);
			if (found != known.end()) {
				seam[index] = 1;
				seam[(size_t)found->second] = 1;
			} else {
				known.emplace(key, (int32_t)index);
			}
		}
		dissolve_edges.clear();
		for (auto &entry : edges) {
			dissolve_edges.insert(entry.first);
		}
		return seam;
	}

	bool dissolve_ear_clear(int p_position, const std::vector<int32_t> &p_remaining) const {
		const int size = (int)p_remaining.size();
		const Vec2 a = dissolve_flat[(size_t)p_remaining[(size_t)((p_position + size - 1) % size)]];
		const Vec2 b = dissolve_flat[(size_t)p_remaining[(size_t)p_position]];
		const Vec2 c = dissolve_flat[(size_t)p_remaining[(size_t)((p_position + 1) % size)]];
		for (int index = 0; index < size; index++) {
			if (index == p_position || index == (p_position + size - 1) % size || index == (p_position + 1) % size) {
				continue;
			}
			const Vec2 point = dissolve_flat[(size_t)p_remaining[(size_t)index]];
			if ((double)cross(b - a, point - a) > 0.0 && (double)cross(c - b, point - b) > 0.0 && (double)cross(a - c, point - c) > 0.0) {
				return false;
			}
		}
		return true;
	}

	bool dissolve_shape(int p_first, int p_middle, int p_last) {
		const Vec2 a = dissolve_flat[(size_t)p_first];
		const Vec2 b = dissolve_flat[(size_t)p_middle];
		const Vec2 c = dissolve_flat[(size_t)p_last];
		const double area = (double)cross(b - a, c - a);
		if (area <= DISSOLVE_AREA_LIMIT) {
			return false;
		}
		const double squared = (double)distance_squared_to(a, b) + (double)distance_squared_to(b, c) + (double)distance_squared_to(c, a);
		const double shape = area / squared;
		if (shape < DISSOLVE_QUALITY_LIMIT) {
			return false;
		}
		const Vec2 offset = dissolve_flat_point - a;
		const double flat_middle = (double)cross(offset, c - a) / area;
		const double flat_last = (double)cross(b - a, offset) / area;
		const double flat_first = 1.0 - flat_middle - flat_last;
		if (flat_first > -0.001 && flat_middle > -0.001 && flat_last > -0.001) {
			const Vec3 point_a = dissolve_points[(size_t)p_first];
			const Vec3 point_b = dissolve_points[(size_t)p_middle];
			const Vec3 point_c = dissolve_points[(size_t)p_last];
			const Vec3 winding = cross(point_b - point_a, point_c - point_a);
			const double winding_squared = (double)length_squared(winding);
			if (winding_squared < 0.0000000000000001) {
				return false;
			}
			const Vec3 side = dissolve_removed_position - point_a;
			double weight_middle = clampd((double)dot(cross(point_c - point_a, side), winding) / winding_squared, 0.0, 1.0);
			double weight_last = clampd((double)dot(cross(point_b - point_a, side), winding) / winding_squared, 0.0, 1.0);
			double weight_first = clampd(1.0 - weight_middle - weight_last, 0.0, 1.0);
			const double total = weight_first + weight_middle + weight_last;
			if (total <= 0.0) {
				return false;
			}
			const double inverse = 1.0 / total;
			weight_first *= inverse;
			weight_middle *= inverse;
			weight_last *= inverse;
			const Vec3 normal_a = dissolve_normals[(size_t)p_first];
			const Vec3 normal_b = dissolve_normals[(size_t)p_middle];
			const Vec3 normal_c = dissolve_normals[(size_t)p_last];
			const Vec3 blended = normal_a * (float)weight_first + normal_b * (float)weight_middle + normal_c * (float)weight_last;
			if (length_squared(blended) < 0.0000000001f) {
				return false;
			}
			if ((double)dot(normalized(blended), dissolve_removed_normal) < DISSOLVE_NORMAL_COSINE) {
				return false;
			}
			const Col colour_a = dissolve_colours[(size_t)p_first];
			const Col colour_b = dissolve_colours[(size_t)p_middle];
			const Col colour_c = dissolve_colours[(size_t)p_last];
			const Col colour = colour_a * (float)weight_first + colour_b * (float)weight_middle + colour_c * (float)weight_last;
			if (std::fabs((double)colour.r - (double)dissolve_removed_colour.r) > DISSOLVE_COLOUR_LIMIT ||
					std::fabs((double)colour.g - (double)dissolve_removed_colour.g) > DISSOLVE_COLOUR_LIMIT ||
					std::fabs((double)colour.b - (double)dissolve_removed_colour.b) > DISSOLVE_COLOUR_LIMIT) {
				return false;
			}
		}
		const Vec3 normal_first = dissolve_normals[(size_t)p_first];
		const Vec3 normal_second = dissolve_normals[(size_t)p_middle];
		const Vec3 normal_third = dissolve_normals[(size_t)p_last];
		double spread = 2.0 - 2.0 * (double)dot(normal_first, normal_second);
		spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_second, normal_third));
		spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_third, normal_first));
		triangle_spread = spread;
		triangle_quality = shape;
		return true;
	}

	bool dissolve_triangle_check(int p_first, int p_middle, int p_last) {
		const Vec3 point_a = dissolve_points[(size_t)p_first];
		const Vec3 point_b = dissolve_points[(size_t)p_middle];
		const Vec3 point_c = dissolve_points[(size_t)p_last];
		const Vec3 winding = cross(point_b - point_a, point_c - point_a);
		if ((double)dot(winding, dissolve_outward) >= 0.0) {
			return false;
		}
		const double squared = (double)length_squared(winding);
		if (squared < 0.0000000000000001) {
			return false;
		}
		const Vec2 a = dissolve_flat[(size_t)p_first];
		const Vec2 b = dissolve_flat[(size_t)p_middle];
		const Vec2 c = dissolve_flat[(size_t)p_last];
		const double area = (double)cross(b - a, c - a);
		if (area <= DISSOLVE_AREA_LIMIT) {
			return false;
		}
		const Vec2 offset = dissolve_flat_point - a;
		const double flat_middle = (double)cross(offset, c - a) / area;
		const double flat_last = (double)cross(b - a, offset) / area;
		const double flat_first = 1.0 - flat_middle - flat_last;
		triangle_covers = flat_first > -0.001 && flat_middle > -0.001 && flat_last > -0.001;
		if (!triangle_covers) {
			return true;
		}
		const Vec3 side = dissolve_removed_position - point_a;
		double weight_middle = clampd((double)dot(cross(point_c - point_a, side), winding) / squared, 0.0, 1.0);
		double weight_last = clampd((double)dot(cross(point_b - point_a, side), winding) / squared, 0.0, 1.0);
		double weight_first = clampd(1.0 - weight_middle - weight_last, 0.0, 1.0);
		const double total = weight_first + weight_middle + weight_last;
		if (total <= 0.0) {
			return false;
		}
		const double inverse = 1.0 / total;
		weight_first *= inverse;
		weight_middle *= inverse;
		weight_last *= inverse;
		const Vec3 blended = dissolve_normals[(size_t)p_first] * (float)weight_first + dissolve_normals[(size_t)p_middle] * (float)weight_middle + dissolve_normals[(size_t)p_last] * (float)weight_last;
		if (length_squared(blended) < 0.0000000001f) {
			return false;
		}
		if ((double)dot(normalized(blended), dissolve_removed_normal) < DISSOLVE_NORMAL_COSINE) {
			return false;
		}
		const Col colour = dissolve_colours[(size_t)p_first] * (float)weight_first + dissolve_colours[(size_t)p_middle] * (float)weight_middle + dissolve_colours[(size_t)p_last] * (float)weight_last;
		const double colour_error = std::max(std::max(std::fabs((double)colour.r - (double)dissolve_removed_colour.r), std::fabs((double)colour.g - (double)dissolve_removed_colour.g)), std::fabs((double)colour.b - (double)dissolve_removed_colour.b));
		return colour_error <= DISSOLVE_COLOUR_LIMIT;
	}

	std::vector<int32_t> dissolve_ear_triangulation(int p_count) {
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
					if (!dissolve_shape(remaining[(size_t)((position + size - 1) % size)], remaining[(size_t)position], remaining[(size_t)((position + 1) % size)])) {
						tried[(size_t)position] = 1;
						continue;
					}
					const double spread = triangle_spread;
					const double quality = triangle_quality;
					if (size == 4) {
						const int32_t tail_first = remaining[(size_t)((position + 1) % size)];
						const int32_t tail_second = remaining[(size_t)((position + 2) % size)];
						const int32_t tail_last = remaining[(size_t)((position + 3) % size)];
						if (!dissolve_shape(tail_first, tail_second, tail_last)) {
							tried[(size_t)position] = 1;
							continue;
						}
					}
					if (spread < best_spread - 0.0000001 || (spread < best_spread + 0.0000001 && quality > best_quality + 0.0000001)) {
						best_spread = spread;
						best_quality = quality;
						best_position = position;
					}
				}
				if (best_position < 0) {
					return {};
				}
				if (!dissolve_ear_clear(best_position, remaining)) {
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
		if (!dissolve_shape(remaining[0], remaining[1], remaining[2])) {
			return {};
		}
		list.push_back(remaining[0]);
		list.push_back(remaining[1]);
		list.push_back(remaining[2]);
		return list;
	}

	std::vector<int32_t> dissolve_triangulate(int p_count) {
		if (p_count <= 3) {
			if (!dissolve_shape(0, 1, 2)) {
				return {};
			}
			return { 0, 1, 2 };
		}
		for (int index = 0; index < p_count; index++) {
			const Vec2 first = dissolve_flat[(size_t)index];
			const Vec2 second = dissolve_flat[(size_t)((index + 1) % p_count)];
			const Vec2 third = dissolve_flat[(size_t)((index + 2) % p_count)];
			if ((double)cross(second - first, third - second) <= 0.0) {
				return dissolve_ear_triangulation(p_count);
			}
		}
		int first = -1;
		int second = -1;
		int third = -1;
		double first_distance = INFINITY;
		double second_distance = INFINITY;
		double third_distance = INFINITY;
		for (int index = 0; index < p_count; index++) {
			const double distance = (double)distance_squared_to(dissolve_flat[(size_t)index], dissolve_flat_point);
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
				if (!dissolve_shape(apex, (apex + step) % p_count, (apex + step + 1) % p_count)) {
					valid = false;
					break;
				}
				spread = std::max(spread, triangle_spread);
				quality = std::min(quality, triangle_quality);
			}
			if (!valid) {
				continue;
			}
			if (spread < best_spread - 0.0000001 || (spread < best_spread + 0.0000001 && quality > best_quality + 0.0000001)) {
				best_spread = spread;
				best_quality = quality;
				best_apex = apex;
			}
		}
		if (best_apex < 0) {
			return dissolve_ear_triangulation(p_count);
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

	std::vector<int32_t> dissolve_vertex(int32_t p_vertex, std::vector<int32_t> &r_triangles, const Surfaces &r_surfaces,
			const std::vector<int32_t> &p_incident, const std::vector<Vec3> &p_triangle_normals,
			std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles, std::vector<uint8_t> &r_removed) {
		const int count = (int)p_incident.size();
		if (count < 3 || count > dissolve_link_limit) {
			return {};
		}
		const int32_t material = r_surfaces.materials[(size_t)p_vertex];
		for (int index = 0; index < count; index++) {
			const size_t base = (size_t)p_incident[(size_t)index] * 3;
			if (r_surfaces.materials[(size_t)r_triangles[base]] != material ||
					r_surfaces.materials[(size_t)r_triangles[base + 1]] != material ||
					r_surfaces.materials[(size_t)r_triangles[base + 2]] != material) {
				return {};
			}
		}
		dissolve_stamp += 1;
		const int32_t stamp = dissolve_stamp;
		if (dissolve_next.size() < r_surfaces.positions.size()) {
			dissolve_next.resize(r_surfaces.positions.size());
			dissolve_next_stamp.resize(r_surfaces.positions.size());
			dissolve_previous_stamp.resize(r_surfaces.positions.size());
		}
		int32_t start = -1;
		int links = 0;
		for (int index = 0; index < count; index++) {
			const size_t base = (size_t)p_incident[(size_t)index] * 3;
			int corner = -1;
			if (r_triangles[base] == p_vertex) {
				corner = 0;
			} else if (r_triangles[base + 1] == p_vertex) {
				corner = 1;
			} else if (r_triangles[base + 2] == p_vertex) {
				corner = 2;
			} else {
				return {};
			}
			const int32_t first = r_triangles[base + (size_t)((corner + 1) % 3)];
			const int32_t second = r_triangles[base + (size_t)((corner + 2) % 3)];
			if (first == second) {
				return {};
			}
			if (dissolve_next_stamp[(size_t)first] == stamp || dissolve_previous_stamp[(size_t)second] == stamp) {
				return {};
			}
			if (start < 0) {
				start = first;
			}
			dissolve_next[(size_t)first] = second;
			dissolve_next_stamp[(size_t)first] = stamp;
			dissolve_previous_stamp[(size_t)second] = stamp;
			links++;
		}
		if (links != count) {
			return {};
		}
		std::vector<int32_t> cycle((size_t)count);
		cycle[0] = start;
		int32_t current = dissolve_next[(size_t)start];
		int filled = 1;
		while (current != start) {
			if (filled >= count || dissolve_next_stamp[(size_t)current] != stamp) {
				return {};
			}
			cycle[(size_t)filled] = current;
			filled++;
			current = dissolve_next[(size_t)current];
		}
		if (filled != count) {
			return {};
		}
		Vec3 outward = vec3(0.0f, 0.0f, 0.0f);
		for (int index = 0; index < count; index++) {
			const size_t base = (size_t)p_incident[(size_t)index] * 3;
			const Vec3 first = r_surfaces.positions[(size_t)r_triangles[base]];
			const Vec3 normal = cross(r_surfaces.positions[(size_t)r_triangles[base + 1]] - first, r_surfaces.positions[(size_t)r_triangles[base + 2]] - first);
			outward = outward - normal;
		}
		if (length_squared(outward) < 0.0000000001f) {
			return {};
		}
		dissolve_outward = normalized(outward);
		const Vec3 removed_position = r_surfaces.positions[(size_t)p_vertex];
		double offset = 0.0;
		for (int index = 0; index < count; index++) {
			const double value = std::fabs((double)dot(r_surfaces.positions[(size_t)cycle[(size_t)index]] - removed_position, dissolve_outward));
			offset = std::max(offset, value);
		}
		if (offset > DISSOLVE_PLANAR_LIMIT) {
			return {};
		}
		Vec3 axis = vec3(1.0f, 0.0f, 0.0f);
		if (std::fabs((double)dissolve_outward.y) <= std::fabs((double)dissolve_outward.x) && std::fabs((double)dissolve_outward.y) <= std::fabs((double)dissolve_outward.z)) {
			axis = vec3(0.0f, 1.0f, 0.0f);
		} else if (std::fabs((double)dissolve_outward.z) <= std::fabs((double)dissolve_outward.x)) {
			axis = vec3(0.0f, 0.0f, -1.0f);
		}
		Vec3 across = cross(dissolve_outward, axis);
		if (length_squared(across) < 0.0000000001f) {
			return {};
		}
		across = normalized(across);
		const Vec3 down = cross(dissolve_outward, across);
		if (dissolve_points.size() < (size_t)dissolve_link_limit) {
			dissolve_points.resize((size_t)dissolve_link_limit);
			dissolve_normals.resize((size_t)dissolve_link_limit);
			dissolve_colours.resize((size_t)dissolve_link_limit);
			dissolve_flat.resize((size_t)dissolve_link_limit);
		}
		for (int index = 0; index < count; index++) {
			const Vec3 point = r_surfaces.positions[(size_t)cycle[(size_t)index]];
			dissolve_points[(size_t)index] = point;
			dissolve_normals[(size_t)index] = r_surfaces.normals[(size_t)cycle[(size_t)index]];
			dissolve_colours[(size_t)index] = r_surfaces.colors[(size_t)cycle[(size_t)index]];
			dissolve_flat[(size_t)index] = vec2(dot(point, across), dot(point, down));
		}
		dissolve_flat_point = vec2(dot(removed_position, across), dot(removed_position, down));
		double area = 0.0;
		for (int index = 0; index < count; index++) {
			const Vec2 current_value = dissolve_flat[(size_t)index];
			const Vec2 next_value = dissolve_flat[(size_t)((index + 1) % count)];
			area += (double)cross(current_value, next_value);
		}
		if (std::fabs(area) < DISSOLVE_AREA_LIMIT * 4.0) {
			return {};
		}
		if (area < 0.0) {
			for (int index = 0; index < count; index++) {
				dissolve_flat[(size_t)index] = vec2(dissolve_flat[(size_t)index].x, -dissolve_flat[(size_t)index].y);
			}
			dissolve_flat_point = vec2(dissolve_flat_point.x, -dissolve_flat_point.y);
		}
		dissolve_removed_normal = r_surfaces.normals[(size_t)p_vertex];
		dissolve_removed_colour = r_surfaces.colors[(size_t)p_vertex];
		dissolve_removed_position = removed_position;
		std::vector<int32_t> list = dissolve_triangulate(count);
		if (list.empty()) {
			return {};
		}
		std::vector<int64_t> diagonal_keys;
		for (size_t index = 0; index + 2 < list.size(); index += 3) {
			for (int corner = 0; corner < 3; corner++) {
				const int32_t first = list[index + (size_t)corner];
				const int32_t second = list[index + (size_t)((corner + 1) % 3)];
				const int step = (second - first + count) % count;
				if (step == 1 || step == count - 1) {
					continue;
				}
				const int32_t cycle_first = cycle[(size_t)first];
				const int32_t cycle_second = cycle[(size_t)second];
				const int64_t key = cycle_first < cycle_second ? (((int64_t)cycle_first << 32) | (uint32_t)cycle_second) : (((int64_t)cycle_second << 32) | (uint32_t)cycle_first);
				bool seen = false;
				for (size_t existing = 0; existing < diagonal_keys.size(); existing++) {
					if (diagonal_keys[existing] == key) {
						seen = true;
						break;
					}
				}
				if (seen) {
					continue;
				}
				if (dissolve_edges.find(key) != dissolve_edges.end()) {
					return {};
				}
				diagonal_keys.push_back(key);
			}
		}
		bool covered = false;
		for (size_t index = 0; index + 2 < list.size(); index += 3) {
			if (!dissolve_triangle_check(list[index], list[index + 1], list[index + 2])) {
				return {};
			}
			if (triangle_covers) {
				covered = true;
			}
		}
		if (!covered) {
			return {};
		}
		for (size_t index = 0; index < diagonal_keys.size(); index++) {
			dissolve_edges.insert(diagonal_keys[index]);
		}
		std::vector<int32_t> added(list.size());
		for (size_t index = 0; index < list.size(); index++) {
			added[index] = cycle[(size_t)list[index]];
		}
		return added;
	}

	Surfaces dissolve_smooth_vertices(const Surfaces &p_surfaces) {
		if (p_surfaces.indices.empty()) {
			return p_surfaces;
		}
		const size_t triangle_count = p_surfaces.indices.size() / 3;
		std::vector<Vec3> triangle_normals(triangle_count, vec3(0.0f, 0.0f, 0.0f));
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			const size_t base = triangle * 3;
			const Vec3 first = p_surfaces.positions[(size_t)p_surfaces.indices[base]];
			const Vec3 winding = cross(p_surfaces.positions[(size_t)p_surfaces.indices[base + 1]] - first, p_surfaces.positions[(size_t)p_surfaces.indices[base + 2]] - first);
			if (length_squared(winding) < 0.0000000001f) {
				continue;
			}
			triangle_normals[triangle] = -normalized(winding);
		}
		const std::vector<uint8_t> seam = dissolve_seam_vertices(p_surfaces, triangle_normals);
		std::vector<int32_t> triangles = p_surfaces.indices;
		std::unordered_map<int32_t, std::vector<int32_t>> vertex_triangles;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			register_merge_triangle((int32_t)triangle, triangles, vertex_triangles);
		}
		std::vector<uint8_t> removed(triangle_count + 64, 0);
		std::vector<uint8_t> dirty(p_surfaces.positions.size(), 0);
		dissolve_next.assign(p_surfaces.positions.size(), 0);
		dissolve_next_stamp.assign(p_surfaces.positions.size(), 0);
		dissolve_previous_stamp.assign(p_surfaces.positions.size(), 0);
		std::vector<int32_t> queue;
		std::vector<uint8_t> queued(p_surfaces.positions.size(), 0);
		for (size_t vertex = 0; vertex < p_surfaces.positions.size(); vertex++) {
			if (seam[vertex] != 0) {
				continue;
			}
			auto found = vertex_triangles.find((int32_t)vertex);
			if (found == vertex_triangles.end()) {
				continue;
			}
			if (found->second.size() >= 3 && (int)found->second.size() <= dissolve_link_limit) {
				queue.push_back((int32_t)vertex);
				queued[vertex] = 1;
			}
		}
		int dissolved = 0;
		while (!queue.empty()) {
			const int32_t vertex = queue.back();
			queue.pop_back();
			queued[(size_t)vertex] = 0;
			if (seam[(size_t)vertex] != 0) {
				continue;
			}
			auto found = vertex_triangles.find(vertex);
			if (found == vertex_triangles.end()) {
				continue;
			}
			std::vector<int32_t> &incident = found->second;
			if (dirty[(size_t)vertex] != 0) {
				dirty[(size_t)vertex] = 0;
				size_t write = 0;
				for (size_t read = 0; read < incident.size(); read++) {
					if (removed[(size_t)incident[read]] == 0) {
						incident[write] = incident[read];
						write++;
					}
				}
				if (write != incident.size()) {
					incident.resize(write);
				}
			}
			if (incident.size() < 3) {
				continue;
			}
			std::vector<int32_t> added = dissolve_vertex(vertex, triangles, p_surfaces, incident, triangle_normals, vertex_triangles, removed);
			if (added.empty()) {
				continue;
			}
			for (size_t index = 0; index < incident.size(); index++) {
				removed[(size_t)incident[index]] = 1;
			}
			dissolved++;
			const int32_t first_triangle = (int32_t)(triangles.size() / 3);
			triangles.insert(triangles.end(), added.begin(), added.end());
			if (removed.size() < triangles.size() / 3) {
				removed.resize(triangles.size() / 3 + 64);
			}
			for (size_t index = 0; index < added.size(); index += 3) {
				const int32_t triangle_index = first_triangle + (int32_t)(index / 3);
				for (int corner = 0; corner < 3; corner++) {
					const int32_t link_vertex = added[index + (size_t)corner];
					dirty[(size_t)link_vertex] = 1;
					r_vertex_triangles_append(vertex_triangles, link_vertex, triangle_index);
					const std::vector<int32_t> &link_incident = vertex_triangles.find(link_vertex)->second;
					if (queued[(size_t)link_vertex] != 0) {
						continue;
					}
					if (seam[(size_t)link_vertex] != 0) {
						continue;
					}
					if (link_incident.size() >= 3 && (int)link_incident.size() <= dissolve_link_limit) {
						queue.push_back(link_vertex);
						queued[(size_t)link_vertex] = 1;
					}
				}
			}
		}
		if (dissolved == 0) {
			return p_surfaces;
		}
		std::unordered_set<int32_t> removed_triangles;
		for (size_t triangle = 0; triangle < triangles.size() / 3; triangle++) {
			if (removed[triangle] != 0) {
				removed_triangles.insert((int32_t)triangle);
			}
		}
		return compact_mesh(p_surfaces, triangles, removed_triangles);
	}

	static void r_vertex_triangles_append(std::unordered_map<int32_t, std::vector<int32_t>> &r_map, int32_t p_vertex, int32_t p_triangle) {
		r_map[p_vertex].push_back(p_triangle);
	}

	Surfaces build() {
		Surfaces surfaces = build_surfaces();
		std::vector<int32_t> ids = position_ids(surfaces.positions);
		surfaces.indices = drop_degenerate_triangles(ids, surfaces.indices);
		surfaces.indices = drop_opposite_duplicate_triangles(surfaces.positions, ids, surfaces.indices);
		surfaces = rebuild_flat_normals(surfaces);
		if (merge_coplanar) {
			surfaces = merge_coplanar_fans(surfaces);
		}
		if (smooth_normals && merge_coplanar && dissolve_limited) {
			surfaces = dissolve_smooth_vertices(surfaces);
			if (collect_dissolve_edges) {
				collected_edges.assign(dissolve_edges.begin(), dissolve_edges.end());
			}
		}
		return surfaces;
	}

};

} // namespace

void build_marching(
		const uint8_t *p_occupancy,
		const int32_t *p_material_ids,
		const float *p_materials,
		int p_material_stride,
		int p_material_count,
		const uint8_t *p_present,
		bool p_smooth_normals,
		bool p_merge_coplanar,
		bool p_dissolve_limited,
		int p_dissolve_link_limit,
		bool p_skip_normals,
		bool p_collect_dissolve_edges,
		MarchingOutput &r_out) {
	Builder builder(p_occupancy, p_material_ids, p_materials, p_material_stride, p_material_count, p_present,
			p_smooth_normals, p_merge_coplanar, p_dissolve_limited, p_dissolve_link_limit, p_skip_normals, p_collect_dissolve_edges);
	builder.run(r_out);
}

} // namespace lve

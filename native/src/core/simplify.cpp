#include "simplify.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace lve {

namespace {

constexpr double DISSOLVE_COLOUR_LIMIT = 0.02;
constexpr double DISSOLVE_PLANAR_LIMIT = 0.2;
constexpr double DISSOLVE_QUALITY_LIMIT = 0.022;
constexpr double DISSOLVE_AREA_LIMIT = 0.000001;

struct Vec2 {
	float x;
	float y;
};

struct Vec3 {
	float x;
	float y;
	float z;
};

struct Col {
	float r;
	float g;
	float b;
	float a;
};

struct Vec3i {
	int32_t x;
	int32_t y;
	int32_t z;
};

struct Mesh {
	std::vector<Vec3> positions;
	std::vector<Vec3> normals;
	std::vector<Col> colors;
	std::vector<int32_t> materials;
	std::vector<int32_t> indices;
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
inline float distance_squared_to(Vec2 p_a, Vec2 p_b) { return length_squared(p_a - p_b); }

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

inline int32_t position_key_component(float p_value) {
	return (int32_t)std::llround((double)p_value * 1024.0);
}

inline Vec3i position_key(Vec3 p_point) {
	return vec3i(position_key_component(p_point.x), position_key_component(p_point.y), position_key_component(p_point.z));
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

inline int64_t edge_key(int32_t p_first, int32_t p_second) {
	return p_first < p_second
			? (((int64_t)p_first << 32) | (uint32_t)p_second)
			: (((int64_t)p_second << 32) | (uint32_t)p_first);
}

class Dissolver {
public:
	Dissolver(int p_link_limit, double p_crease_cosine, double p_normal_cosine) :
			link_limit(p_link_limit),
			crease_cosine(p_crease_cosine),
			normal_cosine(p_normal_cosine),
			outward(vec3(0.0f, 0.0f, 0.0f)),
			removed_position(vec3(0.0f, 0.0f, 0.0f)),
			flat_point(vec2(0.0f, 0.0f)),
			removed_normal(vec3(0.0f, 0.0f, 0.0f)),
			removed_colour(col4(0.0f, 0.0f, 0.0f, 0.0f)),
			triangle_spread(0.0),
			triangle_quality(0.0),
			triangle_covers(false),
			stamp(0) {}

	void run(const Mesh &p_mesh, Mesh &r_out) {
		if (p_mesh.indices.empty()) {
			r_out = p_mesh;
			return;
		}
		const size_t triangle_count = p_mesh.indices.size() / 3;
		std::vector<Vec3> triangle_normals(triangle_count, vec3(0.0f, 0.0f, 0.0f));
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			const size_t base = triangle * 3;
			const Vec3 first = p_mesh.positions[(size_t)p_mesh.indices[base]];
			const Vec3 winding = cross(p_mesh.positions[(size_t)p_mesh.indices[base + 1]] - first, p_mesh.positions[(size_t)p_mesh.indices[base + 2]] - first);
			if (length_squared(winding) < 0.0000000001f) {
				continue;
			}
			triangle_normals[triangle] = -normalized(winding);
		}
		const std::vector<uint8_t> seam = seam_vertices(p_mesh, triangle_normals);
		std::vector<int32_t> triangles = p_mesh.indices;
		std::unordered_map<int32_t, std::vector<int32_t>> vertex_triangles;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			register_triangle((int32_t)triangle, triangles, vertex_triangles);
		}
		std::vector<uint8_t> removed(triangle_count + 64, 0);
		std::vector<uint8_t> dirty(p_mesh.positions.size(), 0);
		dissolve_next.assign(p_mesh.positions.size(), 0);
		dissolve_next_stamp.assign(p_mesh.positions.size(), 0);
		dissolve_previous_stamp.assign(p_mesh.positions.size(), 0);
		std::vector<int32_t> queue;
		std::vector<uint8_t> queued(p_mesh.positions.size(), 0);
		for (size_t vertex = 0; vertex < p_mesh.positions.size(); vertex++) {
			if (seam[vertex] != 0) {
				continue;
			}
			auto found = vertex_triangles.find((int32_t)vertex);
			if (found == vertex_triangles.end()) {
				continue;
			}
			if (found->second.size() >= 3 && (int)found->second.size() <= link_limit) {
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
			std::vector<int32_t> added = dissolve_vertex(vertex, triangles, p_mesh, incident, vertex_triangles, removed);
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
					vertex_triangles[link_vertex].push_back(triangle_index);
					const std::vector<int32_t> &link_incident = vertex_triangles.find(link_vertex)->second;
					if (queued[(size_t)link_vertex] != 0) {
						continue;
					}
					if (seam[(size_t)link_vertex] != 0) {
						continue;
					}
					if (link_incident.size() >= 3 && (int)link_incident.size() <= link_limit) {
						queue.push_back(link_vertex);
						queued[(size_t)link_vertex] = 1;
					}
				}
			}
		}
		if (dissolved == 0) {
			r_out = p_mesh;
			return;
		}
		std::unordered_set<int32_t> removed_triangles;
		for (size_t triangle = 0; triangle < triangles.size() / 3; triangle++) {
			if (removed[triangle] != 0) {
				removed_triangles.insert((int32_t)triangle);
			}
		}
		compact_mesh(p_mesh, triangles, removed_triangles, r_out);
	}

private:
	static void register_triangle(int32_t p_triangle, const std::vector<int32_t> &p_triangles, std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles) {
		const size_t base = (size_t)p_triangle * 3;
		for (int corner = 0; corner < 3; corner++) {
			r_vertex_triangles[p_triangles[base + (size_t)corner]].push_back(p_triangle);
		}
	}

	std::vector<uint8_t> seam_vertices(const Mesh &p_mesh, const std::vector<Vec3> &p_triangle_normals) {
		const size_t count = p_mesh.positions.size();
		std::vector<uint8_t> seam(count, 0);
		std::unordered_map<int64_t, int64_t> edges;
		const size_t triangle_count = p_mesh.indices.size() / 3;
		for (size_t triangle = 0; triangle < triangle_count; triangle++) {
			const size_t base = triangle * 3;
			for (int corner = 0; corner < 3; corner++) {
				const int32_t first = p_mesh.indices[base + (size_t)corner];
				const int32_t second = p_mesh.indices[base + (size_t)((corner + 1) % 3)];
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
				if ((double)dot(p_triangle_normals[(size_t)other], p_triangle_normals[triangle]) < crease_cosine) {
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
		for (size_t index = 0; index < p_mesh.positions.size(); index++) {
			const Vec3i key = position_key(p_mesh.positions[index]);
			auto found = known.find(key);
			if (found != known.end()) {
				seam[index] = 1;
				seam[(size_t)found->second] = 1;
			} else {
				known.emplace(key, (int32_t)index);
			}
		}
		edges_set.clear();
		for (auto &entry : edges) {
			edges_set.insert(entry.first);
		}
		return seam;
	}

	bool ear_clear(int p_position, const std::vector<int32_t> &p_remaining) const {
		const int size = (int)p_remaining.size();
		const Vec2 a = flat[(size_t)p_remaining[(size_t)((p_position + size - 1) % size)]];
		const Vec2 b = flat[(size_t)p_remaining[(size_t)p_position]];
		const Vec2 c = flat[(size_t)p_remaining[(size_t)((p_position + 1) % size)]];
		for (int index = 0; index < size; index++) {
			if (index == p_position || index == (p_position + size - 1) % size || index == (p_position + 1) % size) {
				continue;
			}
			const Vec2 point = flat[(size_t)p_remaining[(size_t)index]];
			if ((double)cross(b - a, point - a) > 0.0 && (double)cross(c - b, point - b) > 0.0 && (double)cross(a - c, point - c) > 0.0) {
				return false;
			}
		}
		return true;
	}

	bool shape(int p_first, int p_middle, int p_last) {
		const Vec2 a = flat[(size_t)p_first];
		const Vec2 b = flat[(size_t)p_middle];
		const Vec2 c = flat[(size_t)p_last];
		const double area = (double)cross(b - a, c - a);
		if (area <= DISSOLVE_AREA_LIMIT) {
			return false;
		}
		const double squared = (double)distance_squared_to(a, b) + (double)distance_squared_to(b, c) + (double)distance_squared_to(c, a);
		const double shape_value = area / squared;
		if (shape_value < DISSOLVE_QUALITY_LIMIT) {
			return false;
		}
		const Vec2 offset = flat_point - a;
		const double flat_middle = (double)cross(offset, c - a) / area;
		const double flat_last = (double)cross(b - a, offset) / area;
		const double flat_first = 1.0 - flat_middle - flat_last;
		if (flat_first > -0.001 && flat_middle > -0.001 && flat_last > -0.001) {
			const Vec3 point_a = points[(size_t)p_first];
			const Vec3 point_b = points[(size_t)p_middle];
			const Vec3 point_c = points[(size_t)p_last];
			const Vec3 winding = cross(point_b - point_a, point_c - point_a);
			const double winding_squared = (double)length_squared(winding);
			if (winding_squared < 0.0000000000000001) {
				return false;
			}
			const Vec3 side = removed_position - point_a;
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
			const Vec3 normal_a = normals[(size_t)p_first];
			const Vec3 normal_b = normals[(size_t)p_middle];
			const Vec3 normal_c = normals[(size_t)p_last];
			const Vec3 blended = normal_a * (float)weight_first + normal_b * (float)weight_middle + normal_c * (float)weight_last;
			if (length_squared(blended) < 0.0000000001f) {
				return false;
			}
			if ((double)dot(normalized(blended), removed_normal) < normal_cosine) {
				return false;
			}
			const Col colour_a = colours[(size_t)p_first];
			const Col colour_b = colours[(size_t)p_middle];
			const Col colour_c = colours[(size_t)p_last];
			const Col colour = colour_a * (float)weight_first + colour_b * (float)weight_middle + colour_c * (float)weight_last;
			if (std::fabs((double)colour.r - (double)removed_colour.r) > DISSOLVE_COLOUR_LIMIT ||
					std::fabs((double)colour.g - (double)removed_colour.g) > DISSOLVE_COLOUR_LIMIT ||
					std::fabs((double)colour.b - (double)removed_colour.b) > DISSOLVE_COLOUR_LIMIT) {
				return false;
			}
		}
		const Vec3 normal_first = normals[(size_t)p_first];
		const Vec3 normal_second = normals[(size_t)p_middle];
		const Vec3 normal_third = normals[(size_t)p_last];
		double spread = 2.0 - 2.0 * (double)dot(normal_first, normal_second);
		spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_second, normal_third));
		spread = std::max(spread, 2.0 - 2.0 * (double)dot(normal_third, normal_first));
		triangle_spread = spread;
		triangle_quality = shape_value;
		return true;
	}

	bool triangle_check(int p_first, int p_middle, int p_last) {
		const Vec3 point_a = points[(size_t)p_first];
		const Vec3 point_b = points[(size_t)p_middle];
		const Vec3 point_c = points[(size_t)p_last];
		const Vec3 winding = cross(point_b - point_a, point_c - point_a);
		if ((double)dot(winding, outward) >= 0.0) {
			return false;
		}
		const double squared = (double)length_squared(winding);
		if (squared < 0.0000000000000001) {
			return false;
		}
		const Vec2 a = flat[(size_t)p_first];
		const Vec2 b = flat[(size_t)p_middle];
		const Vec2 c = flat[(size_t)p_last];
		const double area = (double)cross(b - a, c - a);
		if (area <= DISSOLVE_AREA_LIMIT) {
			return false;
		}
		const Vec2 offset = flat_point - a;
		const double flat_middle = (double)cross(offset, c - a) / area;
		const double flat_last = (double)cross(b - a, offset) / area;
		const double flat_first = 1.0 - flat_middle - flat_last;
		triangle_covers = flat_first > -0.001 && flat_middle > -0.001 && flat_last > -0.001;
		if (!triangle_covers) {
			return true;
		}
		const Vec3 side = removed_position - point_a;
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
		const Vec3 blended = normals[(size_t)p_first] * (float)weight_first + normals[(size_t)p_middle] * (float)weight_middle + normals[(size_t)p_last] * (float)weight_last;
		if (length_squared(blended) < 0.0000000001f) {
			return false;
		}
		if ((double)dot(normalized(blended), removed_normal) < normal_cosine) {
			return false;
		}
		const Col colour = colours[(size_t)p_first] * (float)weight_first + colours[(size_t)p_middle] * (float)weight_middle + colours[(size_t)p_last] * (float)weight_last;
		const double colour_error = std::max(std::max(std::fabs((double)colour.r - (double)removed_colour.r), std::fabs((double)colour.g - (double)removed_colour.g)), std::fabs((double)colour.b - (double)removed_colour.b));
		return colour_error <= DISSOLVE_COLOUR_LIMIT;
	}

	std::vector<int32_t> ear_triangulation(int p_count) {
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
					if (!shape(remaining[(size_t)((position + size - 1) % size)], remaining[(size_t)position], remaining[(size_t)((position + 1) % size)])) {
						tried[(size_t)position] = 1;
						continue;
					}
					const double spread_value = triangle_spread;
					const double quality_value = triangle_quality;
					if (size == 4) {
						const int32_t tail_first = remaining[(size_t)((position + 1) % size)];
						const int32_t tail_second = remaining[(size_t)((position + 2) % size)];
						const int32_t tail_last = remaining[(size_t)((position + 3) % size)];
						if (!shape(tail_first, tail_second, tail_last)) {
							tried[(size_t)position] = 1;
							continue;
						}
					}
					if (spread_value < best_spread - 0.0000001 || (spread_value < best_spread + 0.0000001 && quality_value > best_quality + 0.0000001)) {
						best_spread = spread_value;
						best_quality = quality_value;
						best_position = position;
					}
				}
				if (best_position < 0) {
					return {};
				}
				if (!ear_clear(best_position, remaining)) {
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
		if (!shape(remaining[0], remaining[1], remaining[2])) {
			return {};
		}
		list.push_back(remaining[0]);
		list.push_back(remaining[1]);
		list.push_back(remaining[2]);
		return list;
	}

	std::vector<int32_t> triangulate(int p_count) {
		if (p_count <= 3) {
			if (!shape(0, 1, 2)) {
				return {};
			}
			return { 0, 1, 2 };
		}
		for (int index = 0; index < p_count; index++) {
			const Vec2 first = flat[(size_t)index];
			const Vec2 second = flat[(size_t)((index + 1) % p_count)];
			const Vec2 third = flat[(size_t)((index + 2) % p_count)];
			if ((double)cross(second - first, third - second) <= 0.0) {
				return ear_triangulation(p_count);
			}
		}
		int first = -1;
		int second = -1;
		int third = -1;
		double first_distance = INFINITY;
		double second_distance = INFINITY;
		double third_distance = INFINITY;
		for (int index = 0; index < p_count; index++) {
			const double distance = (double)distance_squared_to(flat[(size_t)index], flat_point);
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
			double spread_value = 0.0;
			double quality_value = 1.0;
			bool valid = true;
			for (int step = 1; step < p_count - 1; step++) {
				if (!shape(apex, (apex + step) % p_count, (apex + step + 1) % p_count)) {
					valid = false;
					break;
				}
				spread_value = std::max(spread_value, triangle_spread);
				quality_value = std::min(quality_value, triangle_quality);
			}
			if (!valid) {
				continue;
			}
			if (spread_value < best_spread - 0.0000001 || (spread_value < best_spread + 0.0000001 && quality_value > best_quality + 0.0000001)) {
				best_spread = spread_value;
				best_quality = quality_value;
				best_apex = apex;
			}
		}
		if (best_apex < 0) {
			return ear_triangulation(p_count);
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

	std::vector<int32_t> dissolve_vertex(int32_t p_vertex, std::vector<int32_t> &r_triangles, const Mesh &r_mesh,
			const std::vector<int32_t> &p_incident,
			std::unordered_map<int32_t, std::vector<int32_t>> &r_vertex_triangles, std::vector<uint8_t> &r_removed) {
		const int count = (int)p_incident.size();
		if (count < 3 || count > link_limit) {
			return {};
		}
		const int32_t material = r_mesh.materials[(size_t)p_vertex];
		for (int index = 0; index < count; index++) {
			const size_t base = (size_t)p_incident[(size_t)index] * 3;
			if (r_mesh.materials[(size_t)r_triangles[base]] != material ||
					r_mesh.materials[(size_t)r_triangles[base + 1]] != material ||
					r_mesh.materials[(size_t)r_triangles[base + 2]] != material) {
				return {};
			}
		}
		stamp += 1;
		const int32_t current_stamp = stamp;
		if (dissolve_next.size() < r_mesh.positions.size()) {
			dissolve_next.resize(r_mesh.positions.size());
			dissolve_next_stamp.resize(r_mesh.positions.size());
			dissolve_previous_stamp.resize(r_mesh.positions.size());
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
			if (dissolve_next_stamp[(size_t)first] == current_stamp || dissolve_previous_stamp[(size_t)second] == current_stamp) {
				return {};
			}
			if (start < 0) {
				start = first;
			}
			dissolve_next[(size_t)first] = second;
			dissolve_next_stamp[(size_t)first] = current_stamp;
			dissolve_previous_stamp[(size_t)second] = current_stamp;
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
			if (filled >= count || dissolve_next_stamp[(size_t)current] != current_stamp) {
				return {};
			}
			cycle[(size_t)filled] = current;
			filled++;
			current = dissolve_next[(size_t)current];
		}
		if (filled != count) {
			return {};
		}
		Vec3 sum = vec3(0.0f, 0.0f, 0.0f);
		for (int index = 0; index < count; index++) {
			const size_t base = (size_t)p_incident[(size_t)index] * 3;
			const Vec3 first = r_mesh.positions[(size_t)r_triangles[base]];
			const Vec3 normal = cross(r_mesh.positions[(size_t)r_triangles[base + 1]] - first, r_mesh.positions[(size_t)r_triangles[base + 2]] - first);
			sum = sum - normal;
		}
		if (length_squared(sum) < 0.0000000001f) {
			return {};
		}
		outward = normalized(sum);
		const Vec3 removed_at = r_mesh.positions[(size_t)p_vertex];
		double offset = 0.0;
		for (int index = 0; index < count; index++) {
			const double value = std::fabs((double)dot(r_mesh.positions[(size_t)cycle[(size_t)index]] - removed_at, outward));
			offset = std::max(offset, value);
		}
		if (offset > DISSOLVE_PLANAR_LIMIT) {
			return {};
		}
		Vec3 axis = vec3(1.0f, 0.0f, 0.0f);
		if (std::fabs((double)outward.y) <= std::fabs((double)outward.x) && std::fabs((double)outward.y) <= std::fabs((double)outward.z)) {
			axis = vec3(0.0f, 1.0f, 0.0f);
		} else if (std::fabs((double)outward.z) <= std::fabs((double)outward.x)) {
			axis = vec3(0.0f, 0.0f, -1.0f);
		}
		Vec3 across = cross(outward, axis);
		if (length_squared(across) < 0.0000000001f) {
			return {};
		}
		across = normalized(across);
		const Vec3 down = cross(outward, across);
		if (points.size() < (size_t)link_limit) {
			points.resize((size_t)link_limit);
			normals.resize((size_t)link_limit);
			colours.resize((size_t)link_limit);
			flat.resize((size_t)link_limit);
		}
		for (int index = 0; index < count; index++) {
			const Vec3 point = r_mesh.positions[(size_t)cycle[(size_t)index]];
			points[(size_t)index] = point;
			normals[(size_t)index] = r_mesh.normals[(size_t)cycle[(size_t)index]];
			colours[(size_t)index] = r_mesh.colors[(size_t)cycle[(size_t)index]];
			flat[(size_t)index] = vec2(dot(point, across), dot(point, down));
		}
		flat_point = vec2(dot(removed_at, across), dot(removed_at, down));
		double area = 0.0;
		for (int index = 0; index < count; index++) {
			const Vec2 current_value = flat[(size_t)index];
			const Vec2 next_value = flat[(size_t)((index + 1) % count)];
			area += (double)cross(current_value, next_value);
		}
		if (std::fabs(area) < DISSOLVE_AREA_LIMIT * 4.0) {
			return {};
		}
		if (area < 0.0) {
			for (int index = 0; index < count; index++) {
				flat[(size_t)index] = vec2(flat[(size_t)index].x, -flat[(size_t)index].y);
			}
			flat_point = vec2(flat_point.x, -flat_point.y);
		}
		removed_normal = r_mesh.normals[(size_t)p_vertex];
		removed_colour = r_mesh.colors[(size_t)p_vertex];
		removed_position = removed_at;
		std::vector<int32_t> list = triangulate(count);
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
				const int64_t key = edge_key(cycle[(size_t)first], cycle[(size_t)second]);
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
				if (edges_set.find(key) != edges_set.end()) {
					return {};
				}
				diagonal_keys.push_back(key);
			}
		}
		bool covered = false;
		for (size_t index = 0; index + 2 < list.size(); index += 3) {
			if (!triangle_check(list[index], list[index + 1], list[index + 2])) {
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
			edges_set.insert(diagonal_keys[index]);
		}
		std::vector<int32_t> added(list.size());
		for (size_t index = 0; index < list.size(); index++) {
			added[index] = cycle[(size_t)list[index]];
		}
		return added;
	}

	void compact_mesh(const Mesh &p_mesh, const std::vector<int32_t> &p_triangles, const std::unordered_set<int32_t> &p_removed, Mesh &r_out) const {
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
		r_out = Mesh();
		for (size_t index = 0; index < kept.size(); index++) {
			const int32_t vertex = kept[index];
			auto found = vertex_map.find(vertex);
			if (found != vertex_map.end()) {
				continue;
			}
			vertex_map.emplace(vertex, (int32_t)r_out.positions.size());
			r_out.positions.push_back(p_mesh.positions[(size_t)vertex]);
			r_out.normals.push_back(p_mesh.normals[(size_t)vertex]);
			r_out.colors.push_back(p_mesh.colors[(size_t)vertex]);
			r_out.materials.push_back(p_mesh.materials[(size_t)vertex]);
		}
		r_out.indices.resize(kept.size());
		for (size_t index = 0; index < kept.size(); index++) {
			r_out.indices[index] = vertex_map[kept[index]];
		}
	}

	const int link_limit;
	const double crease_cosine;
	const double normal_cosine;
	std::vector<int32_t> dissolve_next;
	std::vector<int32_t> dissolve_next_stamp;
	std::vector<int32_t> dissolve_previous_stamp;
	int32_t stamp;
	std::vector<Vec3> points;
	std::vector<Vec3> normals;
	std::vector<Col> colours;
	std::vector<Vec2> flat;
	Vec3 outward;
	Vec3 removed_position;
	Vec2 flat_point;
	Vec3 removed_normal;
	Col removed_colour;
	std::unordered_set<int64_t> edges_set;
	double triangle_spread;
	double triangle_quality;
	bool triangle_covers;
};

Vec3i triangle_key(int32_t p_first, int32_t p_second, int32_t p_third) {
	const int32_t low = std::min(std::min(p_first, p_second), p_third);
	const int32_t high = std::max(std::max(p_first, p_second), p_third);
	return vec3i(low, p_first + p_second + p_third - low - high, high);
}

Mesh weld_positions(const Mesh &p_mesh) {
	std::unordered_map<Vec3i, int32_t, Vec3iHash, Vec3iEqual> lookup;
	std::vector<int32_t> counts;
	std::vector<int32_t> canonical(p_mesh.positions.size(), 0);
	Mesh out;
	const bool wants_colors = p_mesh.colors.size() == p_mesh.positions.size();
	for (size_t vertex = 0; vertex < p_mesh.positions.size(); vertex++) {
		const Vec3i key = position_key(p_mesh.positions[vertex]);
		auto found = lookup.find(key);
		if (found == lookup.end()) {
			const int32_t target = (int32_t)out.positions.size();
			lookup.emplace(key, target);
			out.positions.push_back(p_mesh.positions[vertex]);
			out.normals.push_back(p_mesh.normals[vertex]);
			out.colors.push_back(wants_colors ? p_mesh.colors[vertex] : col4(1.0f, 1.0f, 1.0f, 1.0f));
			out.materials.push_back(p_mesh.materials[vertex]);
			counts.push_back(1);
			canonical[vertex] = target;
		} else {
			const int32_t target = found->second;
			out.normals[(size_t)target] = out.normals[(size_t)target] + p_mesh.normals[vertex];
			if (wants_colors) {
				out.colors[(size_t)target] = out.colors[(size_t)target] + p_mesh.colors[vertex];
			}
			counts[(size_t)target] += 1;
			canonical[vertex] = target;
		}
	}
	for (size_t target = 0; target < out.normals.size(); target++) {
		const Vec3 normal = out.normals[target];
		out.normals[target] = length_squared(normal) > 0.0000000001f ? normalized(normal) : vec3(0.0f, 1.0f, 0.0f);
		if (wants_colors) {
			const float count = (float)std::max(counts[target], 1);
			out.colors[target] = col4(out.colors[target].r / count, out.colors[target].g / count, out.colors[target].b / count, out.colors[target].a / count);
		}
	}
	for (size_t triangle = 0; triangle < p_mesh.indices.size() / 3; triangle++) {
		const int32_t first = canonical[(size_t)p_mesh.indices[triangle * 3]];
		const int32_t second = canonical[(size_t)p_mesh.indices[triangle * 3 + 1]];
		const int32_t third = canonical[(size_t)p_mesh.indices[triangle * 3 + 2]];
		if (first == second || second == third || first == third) {
			continue;
		}
		out.indices.push_back(first);
		out.indices.push_back(second);
		out.indices.push_back(third);
	}
	return out;
}

bool segments_cross(Vec2 p_first_start, Vec2 p_first_end, Vec2 p_second_start, Vec2 p_second_end) {
	const double first_side = (double)cross(p_first_end - p_first_start, p_second_start - p_first_start);
	const double second_side = (double)cross(p_first_end - p_first_start, p_second_end - p_first_start);
	const double third_side = (double)cross(p_second_end - p_second_start, p_first_start - p_second_start);
	const double fourth_side = (double)cross(p_second_end - p_second_start, p_first_end - p_second_start);
	const bool first_pair = (first_side > 0.000000001 && second_side < -0.000000001) || (first_side < -0.000000001 && second_side > 0.000000001);
	const bool second_pair = (third_side > 0.000000001 && fourth_side < -0.000000001) || (third_side < -0.000000001 && fourth_side > 0.000000001);
	return first_pair && second_pair;
}

bool simple_loop(const std::vector<Vec2> &p_flat) {
	const int count = (int)p_flat.size();
	for (int first = 0; first < count; first++) {
		const Vec2 first_start = p_flat[(size_t)first];
		const Vec2 first_end = p_flat[(size_t)((first + 1) % count)];
		for (int second = first + 2; second < count; second++) {
			if (first == 0 && second == count - 1) {
				continue;
			}
			const Vec2 second_start = p_flat[(size_t)second];
			const Vec2 second_end = p_flat[(size_t)((second + 1) % count)];
			if (segments_cross(first_start, first_end, second_start, second_end)) {
				return false;
			}
		}
	}
	return true;
}

bool point_in_triangle_flat(Vec2 p_point, Vec2 p_first, Vec2 p_second, Vec2 p_third) {
	const double first_edge = (double)cross(p_second - p_first, p_point - p_first);
	const double second_edge = (double)cross(p_third - p_second, p_point - p_second);
	const double third_edge = (double)cross(p_first - p_third, p_point - p_third);
	return first_edge >= -0.000000001 && second_edge >= -0.000000001 && third_edge >= -0.000000001;
}

double ear_quality(Vec2 p_first, Vec2 p_second, Vec2 p_third) {
	const double first = (double)distance_squared_to(p_first, p_second);
	const double second = (double)distance_squared_to(p_second, p_third);
	const double third = (double)distance_squared_to(p_third, p_first);
	const double longest = std::max(first, std::max(second, third));
	if (longest <= 0.000000000001) {
		return 0.0;
	}
	return std::fabs((double)cross(p_second - p_first, p_third - p_first)) / longest;
}

std::vector<int32_t> ear_clip_flat(const std::vector<Vec2> &p_flat, const std::vector<int32_t> &p_loop) {
	std::vector<int32_t> remaining;
	for (size_t index = 0; index < p_flat.size(); index++) {
		remaining.push_back((int32_t)index);
	}
	std::vector<int32_t> result;
	int guard = 0;
	const int limit = (int)p_flat.size() * (int)p_flat.size();
	while (remaining.size() > 3 && guard < limit) {
		guard++;
		int best_position = -1;
		double best_diagonal = INFINITY;
		double best_quality = -1.0;
		int fallback_position = -1;
		double fallback_diagonal = INFINITY;
		for (int position = 0; position < (int)remaining.size(); position++) {
			const int previous = remaining[(size_t)((position + remaining.size() - 1) % remaining.size())];
			const int current = remaining[(size_t)position];
			const int next = remaining[(size_t)((position + 1) % remaining.size())];
			const Vec2 first = p_flat[(size_t)previous];
			const Vec2 second = p_flat[(size_t)current];
			const Vec2 third = p_flat[(size_t)next];
			if ((double)cross(second - first, third - second) <= 0.000000001) {
				continue;
			}
			bool contains = false;
			for (size_t other_index = 0; other_index < remaining.size(); other_index++) {
				const int other = remaining[other_index];
				if (other == previous || other == current || other == next) {
					continue;
				}
				if (point_in_triangle_flat(p_flat[(size_t)other], first, second, third)) {
					contains = true;
					break;
				}
			}
			if (contains) {
				continue;
			}
			const double diagonal = (double)distance_squared_to(first, third);
			if (diagonal < fallback_diagonal) {
				fallback_diagonal = diagonal;
				fallback_position = position;
			}
			const double quality = ear_quality(first, second, third);
			if (quality < 0.005) {
				continue;
			}
			if (diagonal < best_diagonal - 0.0000001 || (std::fabs(diagonal - best_diagonal) <= 0.0000001 && quality > best_quality)) {
				best_position = position;
				best_diagonal = diagonal;
				best_quality = quality;
			}
		}
		if (best_position < 0) {
			best_position = fallback_position;
		}
		if (best_position < 0) {
			return {};
		}
		const int previous = remaining[(size_t)((best_position + remaining.size() - 1) % remaining.size())];
		const int current = remaining[(size_t)best_position];
		const int next = remaining[(size_t)((best_position + 1) % remaining.size())];
		result.push_back(p_loop[(size_t)previous]);
		result.push_back(p_loop[(size_t)current]);
		result.push_back(p_loop[(size_t)next]);
		remaining.erase(remaining.begin() + best_position);
	}
	if (remaining.size() != 3) {
		return {};
	}
	result.push_back(p_loop[(size_t)remaining[0]]);
	result.push_back(p_loop[(size_t)remaining[1]]);
	result.push_back(p_loop[(size_t)remaining[2]]);
	return result;
}

std::vector<int32_t> ear_clip_region(const Mesh &p_mesh, const std::vector<int32_t> &p_region, const std::vector<int32_t> &p_indices, Vec3 p_normal) {
	std::unordered_map<int64_t, int32_t> edge_count;
	std::vector<int64_t> edge_order;
	for (size_t index = 0; index < p_region.size(); index++) {
		const int32_t triangle = p_region[index];
		for (int corner = 0; corner < 3; corner++) {
			const int64_t key = edge_key(p_indices[(size_t)triangle * 3 + (size_t)corner], p_indices[(size_t)triangle * 3 + (size_t)((corner + 1) % 3)]);
			auto found = edge_count.find(key);
			if (found == edge_count.end()) {
				edge_count.emplace(key, 1);
				edge_order.push_back(key);
			} else {
				found->second += 1;
			}
		}
	}
	std::unordered_map<int32_t, std::vector<int32_t>> links;
	std::vector<int32_t> link_order;
	for (size_t index = 0; index < edge_order.size(); index++) {
		const int64_t key = edge_order[index];
		if (edge_count[key] != 1) {
			continue;
		}
		const int32_t first = (int32_t)(key >> 32);
		const int32_t second = (int32_t)(key & 0xFFFFFFFF);
		auto first_found = links.find(first);
		if (first_found == links.end()) {
			links.emplace(first, std::vector<int32_t>());
			link_order.push_back(first);
			first_found = links.find(first);
		}
		first_found->second.push_back(second);
		auto second_found = links.find(second);
		if (second_found == links.end()) {
			links.emplace(second, std::vector<int32_t>());
			link_order.push_back(second);
			second_found = links.find(second);
		}
		second_found->second.push_back(first);
	}
	if (links.size() < 3) {
		return {};
	}
	for (auto &entry : links) {
		if (entry.second.size() != 2) {
			return {};
		}
	}
	const int32_t start = link_order[0];
	std::vector<int32_t> loop;
	loop.push_back(start);
	int32_t previous = -1;
	int32_t current = start;
	while (true) {
		const std::vector<int32_t> &neighbors = links[current];
		const int32_t next = neighbors[0] != previous ? neighbors[0] : neighbors[1];
		if (next == start) {
			break;
		}
		bool seen = false;
		for (size_t index = 0; index < loop.size(); index++) {
			if (loop[index] == next) {
				seen = true;
				break;
			}
		}
		if (seen || loop.size() > links.size()) {
			return {};
		}
		loop.push_back(next);
		previous = current;
		current = next;
	}
	if (loop.size() != links.size()) {
		return {};
	}
	Vec3 tangent = vec3(1.0f, 0.0f, 0.0f) - p_normal * p_normal.x;
	if (length_squared(tangent) <= 0.00000000000001f) {
		tangent = vec3(0.0f, 1.0f, 0.0f) - p_normal * p_normal.y;
	}
	if (length_squared(tangent) <= 0.00000000000001f) {
		tangent = vec3(0.0f, 0.0f, -1.0f) - p_normal * p_normal.z;
	}
	tangent = normalized(tangent);
	const Vec3 bitangent = cross(p_normal, tangent);
	std::vector<Vec2> flat;
	flat.reserve(loop.size());
	for (size_t index = 0; index < loop.size(); index++) {
		const Vec3 point = p_mesh.positions[(size_t)loop[index]];
		flat.push_back(vec2(dot(point, tangent), dot(point, bitangent)));
	}
	double area = 0.0;
	for (size_t index = 0; index < flat.size(); index++) {
		area += (double)cross(flat[index], flat[(index + 1) % flat.size()]);
	}
	if (std::fabs(area) <= 0.0000001) {
		return {};
	}
	if (area < 0.0) {
		std::reverse(flat.begin(), flat.end());
		std::reverse(loop.begin(), loop.end());
	}
	if (!simple_loop(flat)) {
		return {};
	}
	std::vector<int32_t> result = ear_clip_flat(flat, loop);
	if (result.empty()) {
		return {};
	}
	for (size_t triangle = 0; triangle + 2 < result.size(); triangle += 3) {
		const int32_t first = result[triangle];
		const int32_t second = result[triangle + 1];
		const int32_t third = result[triangle + 2];
		const Vec3 face = cross(p_mesh.positions[(size_t)second] - p_mesh.positions[(size_t)first], p_mesh.positions[(size_t)third] - p_mesh.positions[(size_t)first]);
		if (length_squared(face) <= 0.000000000001f) {
			return {};
		}
		if ((double)dot(face, p_normal) > 0.0) {
			result[triangle + 1] = third;
			result[triangle + 2] = second;
		}
	}
	return result;
}

bool valid_replacement(const std::vector<int32_t> &p_region, const std::vector<int32_t> &p_indices, const std::vector<int32_t> &p_replacement) {
	std::unordered_map<int64_t, int32_t> region_edges;
	for (size_t index = 0; index < p_region.size(); index++) {
		const int32_t triangle = p_region[index];
		for (int corner = 0; corner < 3; corner++) {
			const int64_t key = edge_key(p_indices[(size_t)triangle * 3 + (size_t)corner], p_indices[(size_t)triangle * 3 + (size_t)((corner + 1) % 3)]);
			region_edges[key] += 1;
		}
	}
	std::unordered_set<int64_t> boundary;
	for (auto &entry : region_edges) {
		if (entry.second == 1) {
			boundary.insert(entry.first);
		} else if (entry.second != 2) {
			return false;
		}
	}
	std::unordered_map<int64_t, int32_t> replacement_edges;
	for (size_t triangle = 0; triangle < p_replacement.size() / 3; triangle++) {
		for (int corner = 0; corner < 3; corner++) {
			const int64_t key = edge_key(p_replacement[triangle * 3 + (size_t)corner], p_replacement[triangle * 3 + (size_t)((corner + 1) % 3)]);
			replacement_edges[key] += 1;
		}
	}
	for (auto &entry : replacement_edges) {
		const int32_t expected = boundary.find(entry.first) != boundary.end() ? 1 : 2;
		if (entry.second != expected) {
			return false;
		}
	}
	for (int64_t key : boundary) {
		auto found = replacement_edges.find(key);
		if (found == replacement_edges.end() || found->second != 1) {
			return false;
		}
	}
	return true;
}

Mesh merge_planar(const Mesh &p_mesh, double p_cosine, double p_plane_limit) {
	const Mesh welded = weld_positions(p_mesh);
	if (welded.indices.empty()) {
		return welded;
	}
	const size_t triangle_count = welded.indices.size() / 3;
	std::vector<Vec3> triangle_normals(triangle_count, vec3(0.0f, 0.0f, 0.0f));
	std::vector<float> triangle_planes(triangle_count, 0.0f);
	std::unordered_map<int64_t, std::vector<int32_t>> edges;
	std::vector<int64_t> edge_order;
	for (size_t triangle = 0; triangle < triangle_count; triangle++) {
		const size_t base = triangle * 3;
		const Vec3 first = welded.positions[(size_t)welded.indices[base]];
		const Vec3 second = welded.positions[(size_t)welded.indices[base + 1]];
		const Vec3 third = welded.positions[(size_t)welded.indices[base + 2]];
		const Vec3 winding = cross(second - first, third - first);
		if (length_squared(winding) > 0.00000000000001f) {
			const Vec3 normal = -normalized(winding);
			triangle_normals[triangle] = normal;
			triangle_planes[triangle] = dot(normal, first);
		}
		for (int corner = 0; corner < 3; corner++) {
			const int64_t key = edge_key(welded.indices[base + (size_t)corner], welded.indices[base + (size_t)((corner + 1) % 3)]);
			auto found = edges.find(key);
			if (found == edges.end()) {
				edges.emplace(key, std::vector<int32_t>());
				edge_order.push_back(key);
				found = edges.find(key);
			}
			found->second.push_back((int32_t)triangle);
		}
	}
	std::vector<int32_t> region_of(triangle_count, -1);
	std::vector<int32_t> triangles = welded.indices;
	std::unordered_set<int32_t> removed;
	bool merged = false;
	std::unordered_map<Vec3i, int32_t, Vec3iHash, Vec3iEqual> live_keys;
	for (size_t triangle = 0; triangle < triangle_count; triangle++) {
		const Vec3i key = triangle_key(welded.indices[triangle * 3], welded.indices[triangle * 3 + 1], welded.indices[triangle * 3 + 2]);
		live_keys[key] += 1;
	}
	for (size_t seed = 0; seed < triangle_count; seed++) {
		if (region_of[seed] >= 0 || (double)length_squared(triangle_normals[seed]) <= 0.00000000000001) {
			continue;
		}
		const Vec3 normal = triangle_normals[seed];
		const float plane = triangle_planes[seed];
		std::vector<int32_t> region;
		region.push_back((int32_t)seed);
		std::vector<int32_t> queue;
		queue.push_back((int32_t)seed);
		region_of[seed] = (int32_t)seed;
		while (!queue.empty()) {
			const int32_t current = queue.back();
			queue.pop_back();
			for (int corner = 0; corner < 3; corner++) {
				const int64_t key = edge_key(welded.indices[(size_t)current * 3 + (size_t)corner], welded.indices[(size_t)current * 3 + (size_t)((corner + 1) % 3)]);
				auto found = edges.find(key);
				if (found == edges.end()) {
					continue;
				}
				const std::vector<int32_t> &neighbors = found->second;
				for (size_t index = 0; index < neighbors.size(); index++) {
					const int32_t neighbor = neighbors[index];
					if (neighbor == current || region_of[(size_t)neighbor] >= 0) {
						continue;
					}
					if ((double)dot(triangle_normals[(size_t)neighbor], normal) < p_cosine) {
						continue;
					}
					bool inside = true;
					for (int vertex = 0; vertex < 3; vertex++) {
						const Vec3 point = welded.positions[(size_t)welded.indices[(size_t)neighbor * 3 + (size_t)vertex]];
						if (std::fabs((double)dot(point, normal) - (double)plane) > p_plane_limit) {
							inside = false;
							break;
						}
					}
					if (!inside) {
						continue;
					}
					region_of[(size_t)neighbor] = (int32_t)seed;
					queue.push_back(neighbor);
					region.push_back(neighbor);
				}
			}
		}
		if (region.size() < 2) {
			continue;
		}
		const std::vector<int32_t> replacement = ear_clip_region(welded, region, welded.indices, normal);
		if (replacement.empty()) {
			continue;
		}
		if (!valid_replacement(region, welded.indices, replacement)) {
			continue;
		}
		std::unordered_set<Vec3i, Vec3iHash, Vec3iEqual> region_keys;
		for (size_t index = 0; index < region.size(); index++) {
			const int32_t triangle = region[index];
			region_keys.insert(triangle_key(welded.indices[(size_t)triangle * 3], welded.indices[(size_t)triangle * 3 + 1], welded.indices[(size_t)triangle * 3 + 2]));
		}
		bool collision = false;
		for (size_t triangle = 0; triangle < replacement.size() / 3; triangle++) {
			const Vec3i key = triangle_key(replacement[triangle * 3], replacement[triangle * 3 + 1], replacement[triangle * 3 + 2]);
			if (live_keys.find(key) != live_keys.end() && region_keys.find(key) == region_keys.end()) {
				collision = true;
				break;
			}
		}
		if (collision) {
			continue;
		}
		merged = true;
		for (size_t index = 0; index < region.size(); index++) {
			const int32_t triangle = region[index];
			const Vec3i key = triangle_key(welded.indices[(size_t)triangle * 3], welded.indices[(size_t)triangle * 3 + 1], welded.indices[(size_t)triangle * 3 + 2]);
			auto found = live_keys.find(key);
			found->second -= 1;
			if (found->second <= 0) {
				live_keys.erase(found);
			}
			removed.insert(triangle);
		}
		for (size_t triangle = 0; triangle < replacement.size() / 3; triangle++) {
			const Vec3i key = triangle_key(replacement[triangle * 3], replacement[triangle * 3 + 1], replacement[triangle * 3 + 2]);
			live_keys[key] += 1;
		}
		triangles.insert(triangles.end(), replacement.begin(), replacement.end());
	}
	if (!merged) {
		return welded;
	}
	Mesh out;
	std::vector<int32_t> kept;
	for (size_t triangle = 0; triangle < triangles.size() / 3; triangle++) {
		if (removed.find((int32_t)triangle) != removed.end()) {
			continue;
		}
		kept.push_back(triangles[triangle * 3]);
		kept.push_back(triangles[triangle * 3 + 1]);
		kept.push_back(triangles[triangle * 3 + 2]);
	}
	std::unordered_map<int32_t, int32_t> vertex_map;
	for (size_t index = 0; index < kept.size(); index++) {
		const int32_t vertex = kept[index];
		auto found = vertex_map.find(vertex);
		if (found != vertex_map.end()) {
			continue;
		}
		vertex_map.emplace(vertex, (int32_t)out.positions.size());
		out.positions.push_back(welded.positions[(size_t)vertex]);
		out.normals.push_back(welded.normals[(size_t)vertex]);
		out.colors.push_back(welded.colors[(size_t)vertex]);
		out.materials.push_back(welded.materials[(size_t)vertex]);
	}
	out.indices.resize(kept.size());
	for (size_t index = 0; index < kept.size(); index++) {
		out.indices[index] = vertex_map[kept[index]];
	}
	return out;
}

Vec3 face_normal(const Mesh &p_mesh, const std::vector<int32_t> &p_indices, const std::vector<int32_t> &p_incident, int32_t p_first, int32_t p_second) {
	for (size_t index = 0; index < p_incident.size(); index++) {
		const int32_t triangle = p_incident[index];
		int found = 0;
		for (int corner = 0; corner < 3; corner++) {
			const int32_t vertex = p_indices[(size_t)triangle * 3 + (size_t)corner];
			if (vertex == p_first || vertex == p_second) {
				found += 1;
			}
		}
		if (found != 2) {
			continue;
		}
		const Vec3 a = p_mesh.positions[(size_t)p_indices[(size_t)triangle * 3]];
		const Vec3 b = p_mesh.positions[(size_t)p_indices[(size_t)triangle * 3 + 1]];
		const Vec3 c = p_mesh.positions[(size_t)p_indices[(size_t)triangle * 3 + 2]];
		const Vec3 winding = cross(b - a, c - a);
		if (length_squared(winding) > 0.000000000001f) {
			return -normalized(winding);
		}
	}
	return vec3(0.0f, 0.0f, 0.0f);
}

Vec3 side_normal(const Mesh &p_mesh, const std::vector<int32_t> &p_indices, const std::vector<int32_t> &p_incident, const std::vector<int32_t> &p_chain, double p_crease_cosine) {
	Vec3 normal = vec3(0.0f, 0.0f, 0.0f);
	for (size_t index = 0; index + 1 < p_chain.size(); index++) {
		const Vec3 face = face_normal(p_mesh, p_indices, p_incident, p_chain[index], p_chain[index + 1]);
		if (is_zero_approx(face)) {
			return vec3(0.0f, 0.0f, 0.0f);
		}
		if (is_zero_approx(normal)) {
			normal = face;
		} else if ((double)dot(normal, face) < p_crease_cosine) {
			return vec3(0.0f, 0.0f, 0.0f);
		}
	}
	return normal;
}

std::vector<int32_t> triangulate_polygon(const Mesh &p_mesh, std::vector<int32_t> p_polygon, Vec3 p_normal) {
	Vec3 tangent = vec3(1.0f, 0.0f, 0.0f) - p_normal * p_normal.x;
	if (length_squared(tangent) <= 0.00000000000001f) {
		tangent = vec3(0.0f, 1.0f, 0.0f) - p_normal * p_normal.y;
	}
	if (length_squared(tangent) <= 0.00000000000001f) {
		tangent = vec3(0.0f, 0.0f, -1.0f) - p_normal * p_normal.z;
	}
	tangent = normalized(tangent);
	const Vec3 bitangent = cross(p_normal, tangent);
	std::vector<Vec2> flat;
	flat.reserve(p_polygon.size());
	for (size_t index = 0; index < p_polygon.size(); index++) {
		const Vec3 point = p_mesh.positions[(size_t)p_polygon[index]];
		flat.push_back(vec2(dot(point, tangent), dot(point, bitangent)));
	}
	double area = 0.0;
	for (size_t index = 0; index < flat.size(); index++) {
		area += (double)cross(flat[index], flat[(index + 1) % flat.size()]);
	}
	if (std::fabs(area) <= 0.0000001) {
		return {};
	}
	if (area < 0.0) {
		std::reverse(flat.begin(), flat.end());
		std::reverse(p_polygon.begin(), p_polygon.end());
	}
	if (!simple_loop(flat)) {
		return {};
	}
	std::vector<int32_t> result = ear_clip_flat(flat, p_polygon);
	if (result.empty()) {
		return {};
	}
	for (size_t triangle = 0; triangle + 2 < result.size(); triangle += 3) {
		const int32_t first = result[triangle];
		const int32_t second = result[triangle + 1];
		const int32_t third = result[triangle + 2];
		const Vec3 face = cross(p_mesh.positions[(size_t)second] - p_mesh.positions[(size_t)first], p_mesh.positions[(size_t)third] - p_mesh.positions[(size_t)first]);
		if (length_squared(face) <= 0.000000000001f) {
			return {};
		}
		if ((double)dot(face, p_normal) > 0.0) {
			result[triangle + 1] = third;
			result[triangle + 2] = second;
		}
	}
	return result;
}

void append_link(std::unordered_map<int32_t, std::vector<int32_t>> &r_links, std::vector<int32_t> &r_order, int32_t p_first, int32_t p_second) {
	auto found = r_links.find(p_first);
	if (found == r_links.end()) {
		r_links.emplace(p_first, std::vector<int32_t>());
		r_order.push_back(p_first);
		found = r_links.find(p_first);
	}
	found->second.push_back(p_second);
}

std::vector<int32_t> link_cycle(const std::unordered_map<int32_t, std::vector<int32_t>> &p_links, const std::vector<int32_t> &p_order) {
	if (p_order.empty()) {
		return {};
	}
	const int32_t start = p_order[0];
	std::vector<int32_t> order;
	order.push_back(start);
	int32_t previous = -1;
	int32_t current = start;
	while (order.size() < p_order.size()) {
		auto found = p_links.find(current);
		if (found == p_links.end() || found->second.size() != 2) {
			return {};
		}
		const std::vector<int32_t> &neighbors = found->second;
		const int32_t next = neighbors[0] != previous ? neighbors[0] : neighbors[1];
		if (next == start) {
			return {};
		}
		bool seen = false;
		for (size_t index = 0; index < order.size(); index++) {
			if (order[index] == next) {
				seen = true;
				break;
			}
		}
		if (seen) {
			return {};
		}
		order.push_back(next);
		previous = current;
		current = next;
	}
	auto last = p_links.find(current);
	if (last == p_links.end()) {
		return {};
	}
	bool closes = false;
	for (size_t index = 0; index < last->second.size(); index++) {
		if (last->second[index] == start) {
			closes = true;
			break;
		}
	}
	if (!closes) {
		return {};
	}
	return order;
}

bool valid_collinear(const std::vector<int32_t> &p_chain, const std::vector<int32_t> &p_polygon) {
	std::unordered_set<int64_t> boundary;
	for (size_t index = 0; index + 1 < p_chain.size(); index++) {
		boundary.insert(edge_key(p_chain[index], p_chain[index + 1]));
	}
	if (!p_chain.empty()) {
		boundary.insert(edge_key(p_chain[p_chain.size() - 1], p_chain[0]));
	}
	std::unordered_map<int64_t, int32_t> counts;
	for (size_t triangle = 0; triangle < p_polygon.size() / 3; triangle++) {
		for (int corner = 0; corner < 3; corner++) {
			counts[edge_key(p_polygon[triangle * 3 + (size_t)corner], p_polygon[triangle * 3 + (size_t)((corner + 1) % 3)])] += 1;
		}
	}
	for (auto &entry : counts) {
		const int32_t expected = boundary.find(entry.first) != boundary.end() ? 1 : 2;
		if (entry.second != expected) {
			return false;
		}
	}
	for (int64_t key : boundary) {
		auto found = counts.find(key);
		if (found == counts.end() || found->second != 1) {
			return false;
		}
	}
	return true;
}

Mesh compact_simple(const Mesh &p_mesh, const std::vector<int32_t> &p_triangles, const std::unordered_set<int32_t> &p_removed) {
	std::vector<int32_t> kept;
	for (size_t triangle = 0; triangle < p_triangles.size() / 3; triangle++) {
		if (p_removed.find((int32_t)triangle) != p_removed.end()) {
			continue;
		}
		kept.push_back(p_triangles[triangle * 3]);
		kept.push_back(p_triangles[triangle * 3 + 1]);
		kept.push_back(p_triangles[triangle * 3 + 2]);
	}
	Mesh out;
	std::unordered_map<int32_t, int32_t> vertex_map;
	for (size_t index = 0; index < kept.size(); index++) {
		const int32_t vertex = kept[index];
		auto found = vertex_map.find(vertex);
		if (found != vertex_map.end()) {
			continue;
		}
		vertex_map.emplace(vertex, (int32_t)out.positions.size());
		out.positions.push_back(p_mesh.positions[(size_t)vertex]);
		out.normals.push_back(p_mesh.normals[(size_t)vertex]);
		out.colors.push_back(p_mesh.colors[(size_t)vertex]);
		out.materials.push_back(p_mesh.materials[(size_t)vertex]);
	}
	out.indices.resize(kept.size());
	for (size_t index = 0; index < kept.size(); index++) {
		out.indices[index] = vertex_map[kept[index]];
	}
	return out;
}

void register_vertex_triangles(const std::vector<int32_t> &p_indices, std::vector<std::vector<int32_t>> &r_vertex_triangles, std::vector<int32_t> &r_order) {
	for (size_t triangle = 0; triangle < p_indices.size() / 3; triangle++) {
		for (int corner = 0; corner < 3; corner++) {
			const int32_t vertex = p_indices[triangle * 3 + (size_t)corner];
			if (r_vertex_triangles[(size_t)vertex].empty()) {
				r_order.push_back(vertex);
			}
			r_vertex_triangles[(size_t)vertex].push_back((int32_t)triangle);
		}
	}
}

Mesh dissolve_straight(const Mesh &p_mesh, int p_iterations, double p_crease_cosine) {
	Mesh current = p_mesh;
	for (int iteration = 0; iteration < p_iterations; iteration++) {
		std::vector<int32_t> triangles = current.indices;
		std::vector<std::vector<int32_t>> vertex_triangles(current.positions.size());
		std::vector<int32_t> vertex_order;
		register_vertex_triangles(current.indices, vertex_triangles, vertex_order);
		std::unordered_set<int32_t> removed;
		bool changed = false;
		for (size_t order_index = 0; order_index < vertex_order.size(); order_index++) {
			const int32_t vertex = vertex_order[order_index];
			const std::vector<int32_t> &incident = vertex_triangles[(size_t)vertex];
			if (incident.size() < 3) {
				continue;
			}
			bool blocked = false;
			for (size_t index = 0; index < incident.size(); index++) {
				if (removed.find(incident[index]) != removed.end()) {
					blocked = true;
					break;
				}
			}
			if (blocked) {
				continue;
			}
			std::unordered_map<int32_t, std::vector<int32_t>> links;
			std::vector<int32_t> link_order;
			for (size_t index = 0; index < incident.size(); index++) {
				const int32_t triangle = incident[index];
				int32_t first = -1;
				int32_t second = -1;
				for (int corner = 0; corner < 3; corner++) {
					const int32_t candidate = current.indices[(size_t)triangle * 3 + (size_t)corner];
					if (candidate == vertex) {
						continue;
					}
					if (first < 0) {
						first = candidate;
					} else {
						second = candidate;
					}
				}
				if (first < 0 || second < 0) {
					blocked = true;
					break;
				}
				append_link(links, link_order, first, second);
				append_link(links, link_order, second, first);
			}
			if (blocked) {
				continue;
			}
			const std::vector<int32_t> order = link_cycle(links, link_order);
			if (order.size() < 4) {
				continue;
			}
			bool applied = false;
			const Vec3 vertex_position = current.positions[(size_t)vertex];
			for (int first_index = 0; first_index < (int)order.size() && !applied; first_index++) {
				const int32_t first = order[(size_t)first_index];
				for (int second_index = first_index + 2; second_index < (int)order.size(); second_index++) {
					if (first_index == 0 && second_index == (int)order.size() - 1) {
						continue;
					}
					const int32_t second = order[(size_t)second_index];
					const Vec3 first_direction = normalized(current.positions[(size_t)first] - vertex_position);
					const Vec3 second_direction = normalized(current.positions[(size_t)second] - vertex_position);
					if ((double)dot(first_direction, second_direction) > -0.999) {
						continue;
					}
					std::vector<int32_t> first_chain;
					for (int index = first_index; index <= second_index; index++) {
						first_chain.push_back(order[(size_t)index]);
					}
					std::vector<int32_t> second_chain;
					for (int index = second_index; index < (int)order.size(); index++) {
						second_chain.push_back(order[(size_t)index]);
					}
					for (int index = 0; index <= first_index; index++) {
						second_chain.push_back(order[(size_t)index]);
					}
					if (first_chain.size() < 3 || second_chain.size() < 3) {
						continue;
					}
					const Vec3 first_normal = side_normal(current, current.indices, incident, first_chain, p_crease_cosine);
					const Vec3 second_normal = side_normal(current, current.indices, incident, second_chain, p_crease_cosine);
					if (is_zero_approx(first_normal) || is_zero_approx(second_normal)) {
						continue;
					}
					const std::vector<int32_t> first_polygon = triangulate_polygon(current, first_chain, first_normal);
					const std::vector<int32_t> second_polygon = triangulate_polygon(current, second_chain, second_normal);
					if (first_polygon.empty() || second_polygon.empty()) {
						continue;
					}
					if (!valid_collinear(first_chain, first_polygon) || !valid_collinear(second_chain, second_polygon)) {
						continue;
					}
					for (size_t index = 0; index < incident.size(); index++) {
						removed.insert(incident[index]);
					}
					triangles.insert(triangles.end(), first_polygon.begin(), first_polygon.end());
					triangles.insert(triangles.end(), second_polygon.begin(), second_polygon.end());
					changed = true;
					applied = true;
					break;
				}
			}
		}
		if (!changed) {
			break;
		}
		current = compact_simple(current, triangles, removed);
	}
	return current;
}

Mesh dissolve_flat_faces(const Mesh &p_mesh, double p_cosine, int p_iterations) {
	Mesh current = p_mesh;
	for (int iteration = 0; iteration < p_iterations; iteration++) {
		std::vector<int32_t> triangles = current.indices;
		std::vector<std::vector<int32_t>> vertex_triangles(current.positions.size());
		std::vector<int32_t> vertex_order;
		register_vertex_triangles(current.indices, vertex_triangles, vertex_order);
		std::unordered_set<int32_t> removed;
		bool changed = false;
		for (size_t order_index = 0; order_index < vertex_order.size(); order_index++) {
			const int32_t vertex = vertex_order[order_index];
			const std::vector<int32_t> &incident = vertex_triangles[(size_t)vertex];
			if (incident.size() < 3) {
				continue;
			}
			bool blocked = false;
			for (size_t index = 0; index < incident.size(); index++) {
				if (removed.find(incident[index]) != removed.end()) {
					blocked = true;
					break;
				}
			}
			if (blocked) {
				continue;
			}
			std::unordered_map<int32_t, std::vector<int32_t>> links;
			std::vector<int32_t> link_order;
			Vec3 first_normal = vec3(0.0f, 0.0f, 0.0f);
			bool coplanar = true;
			for (size_t index = 0; index < incident.size(); index++) {
				const int32_t triangle = incident[index];
				int32_t first = -1;
				int32_t second = -1;
				const Vec3 a = current.positions[(size_t)current.indices[(size_t)triangle * 3]];
				const Vec3 b = current.positions[(size_t)current.indices[(size_t)triangle * 3 + 1]];
				const Vec3 c = current.positions[(size_t)current.indices[(size_t)triangle * 3 + 2]];
				const Vec3 winding = cross(b - a, c - a);
				if (length_squared(winding) <= 0.000000000001f) {
					coplanar = false;
					break;
				}
				const Vec3 face = -normalized(winding);
				if (is_zero_approx(first_normal)) {
					first_normal = face;
				} else if ((double)dot(first_normal, face) < p_cosine) {
					coplanar = false;
					break;
				}
				for (int corner = 0; corner < 3; corner++) {
					const int32_t candidate = current.indices[(size_t)triangle * 3 + (size_t)corner];
					if (candidate == vertex) {
						continue;
					}
					if (first < 0) {
						first = candidate;
					} else {
						second = candidate;
					}
				}
				if (first < 0 || second < 0) {
					coplanar = false;
					break;
				}
				append_link(links, link_order, first, second);
				append_link(links, link_order, second, first);
			}
			if (!coplanar) {
				continue;
			}
			const std::vector<int32_t> cycle = link_cycle(links, link_order);
			if (cycle.size() < 3) {
				continue;
			}
			const std::vector<int32_t> polygon = triangulate_polygon(current, cycle, first_normal);
			if (polygon.empty()) {
				continue;
			}
			if (!valid_collinear(cycle, polygon)) {
				continue;
			}
			for (size_t index = 0; index < incident.size(); index++) {
				removed.insert(incident[index]);
			}
			triangles.insert(triangles.end(), polygon.begin(), polygon.end());
			changed = true;
		}
		if (!changed) {
			break;
		}
		current = compact_simple(current, triangles, removed);
	}
	return current;
}

bool read_mesh(const float *p_positions, const float *p_normals, const float *p_colors, const int32_t *p_materials, int64_t p_vertex_count, const int32_t *p_indices, int64_t p_index_count, Mesh &r_mesh) {
	r_mesh = Mesh();
	if (p_vertex_count < 0 || p_index_count < 0 || p_index_count % 3 != 0) {
		return false;
	}
	if (p_vertex_count > 0 && (p_positions == nullptr || p_normals == nullptr || p_colors == nullptr || p_materials == nullptr)) {
		return false;
	}
	if (p_index_count > 0 && p_indices == nullptr) {
		return false;
	}
	for (int64_t index = 0; index < p_index_count; index++) {
		if (p_indices[index] < 0 || p_indices[index] >= p_vertex_count) {
			return false;
		}
	}
	r_mesh.positions.resize((size_t)p_vertex_count);
	r_mesh.normals.resize((size_t)p_vertex_count);
	r_mesh.colors.resize((size_t)p_vertex_count);
	r_mesh.materials.resize((size_t)p_vertex_count);
	for (int64_t vertex = 0; vertex < p_vertex_count; vertex++) {
		r_mesh.positions[(size_t)vertex] = vec3(p_positions[vertex * 3], p_positions[vertex * 3 + 1], p_positions[vertex * 3 + 2]);
		r_mesh.normals[(size_t)vertex] = vec3(p_normals[vertex * 3], p_normals[vertex * 3 + 1], p_normals[vertex * 3 + 2]);
		r_mesh.colors[(size_t)vertex] = col4(p_colors[vertex * 4], p_colors[vertex * 4 + 1], p_colors[vertex * 4 + 2], p_colors[vertex * 4 + 3]);
		r_mesh.materials[(size_t)vertex] = p_materials[vertex];
	}
	if (p_index_count > 0) {
		r_mesh.indices.assign(p_indices, p_indices + p_index_count);
	}
	return true;
}

void write_mesh(const Mesh &p_mesh, SimplifyMesh &r_out) {
	r_out.positions.resize(p_mesh.positions.size() * 3);
	r_out.normals.resize(p_mesh.normals.size() * 3);
	r_out.colors.resize(p_mesh.colors.size() * 4);
	r_out.materials.resize(p_mesh.materials.size());
	r_out.indices = p_mesh.indices;
	for (size_t vertex = 0; vertex < p_mesh.positions.size(); vertex++) {
		r_out.positions[vertex * 3] = p_mesh.positions[vertex].x;
		r_out.positions[vertex * 3 + 1] = p_mesh.positions[vertex].y;
		r_out.positions[vertex * 3 + 2] = p_mesh.positions[vertex].z;
		r_out.normals[vertex * 3] = p_mesh.normals[vertex].x;
		r_out.normals[vertex * 3 + 1] = p_mesh.normals[vertex].y;
		r_out.normals[vertex * 3 + 2] = p_mesh.normals[vertex].z;
		r_out.colors[vertex * 4] = p_mesh.colors[vertex].r;
		r_out.colors[vertex * 4 + 1] = p_mesh.colors[vertex].g;
		r_out.colors[vertex * 4 + 2] = p_mesh.colors[vertex].b;
		r_out.colors[vertex * 4 + 3] = p_mesh.colors[vertex].a;
		r_out.materials[vertex] = p_mesh.materials[vertex];
	}
}

} // namespace

bool dissolve_collinear(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		int p_iterations,
		double p_crease_cosine,
		SimplifyMesh &r_out) {
	r_out = SimplifyMesh();
	Mesh mesh;
	if (!read_mesh(p_positions, p_normals, p_colors, p_materials, p_vertex_count, p_indices, p_index_count, mesh)) {
		return false;
	}
	write_mesh(dissolve_straight(mesh, p_iterations, p_crease_cosine), r_out);
	return true;
}

bool dissolve_coplanar(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		double p_cosine,
		int p_iterations,
		SimplifyMesh &r_out) {
	r_out = SimplifyMesh();
	Mesh mesh;
	if (!read_mesh(p_positions, p_normals, p_colors, p_materials, p_vertex_count, p_indices, p_index_count, mesh)) {
		return false;
	}
	write_mesh(dissolve_flat_faces(mesh, p_cosine, p_iterations), r_out);
	return true;
}

bool dissolve_surface(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		int p_link_limit,
		double p_crease_cosine,
		double p_normal_cosine,
		SimplifyMesh &r_out) {
	r_out = SimplifyMesh();
	if (p_vertex_count < 0 || p_index_count < 0 || p_index_count % 3 != 0) {
		return false;
	}
	if (p_vertex_count > 0 && (p_positions == nullptr || p_normals == nullptr || p_colors == nullptr || p_materials == nullptr)) {
		return false;
	}
	if (p_index_count > 0 && p_indices == nullptr) {
		return false;
	}
	if (p_link_limit < 0 || p_link_limit > 1024) {
		return false;
	}
	for (int64_t index = 0; index < p_index_count; index++) {
		if (p_indices[index] < 0 || p_indices[index] >= p_vertex_count) {
			return false;
		}
	}
	Mesh mesh;
	mesh.positions.resize((size_t)p_vertex_count);
	mesh.normals.resize((size_t)p_vertex_count);
	mesh.colors.resize((size_t)p_vertex_count);
	mesh.materials.resize((size_t)p_vertex_count);
	for (int64_t vertex = 0; vertex < p_vertex_count; vertex++) {
		mesh.positions[(size_t)vertex] = vec3(p_positions[vertex * 3], p_positions[vertex * 3 + 1], p_positions[vertex * 3 + 2]);
		mesh.normals[(size_t)vertex] = vec3(p_normals[vertex * 3], p_normals[vertex * 3 + 1], p_normals[vertex * 3 + 2]);
		mesh.colors[(size_t)vertex] = col4(p_colors[vertex * 4], p_colors[vertex * 4 + 1], p_colors[vertex * 4 + 2], p_colors[vertex * 4 + 3]);
		mesh.materials[(size_t)vertex] = p_materials[vertex];
	}
	if (p_index_count > 0) {
		mesh.indices.assign(p_indices, p_indices + p_index_count);
	}

	Mesh simplified;
	Dissolver dissolver(p_link_limit, p_crease_cosine, p_normal_cosine);
	dissolver.run(mesh, simplified);

	r_out.positions.resize(simplified.positions.size() * 3);
	r_out.normals.resize(simplified.normals.size() * 3);
	r_out.colors.resize(simplified.colors.size() * 4);
	r_out.materials.resize(simplified.materials.size());
	r_out.indices = simplified.indices;
	for (size_t vertex = 0; vertex < simplified.positions.size(); vertex++) {
		r_out.positions[vertex * 3] = simplified.positions[vertex].x;
		r_out.positions[vertex * 3 + 1] = simplified.positions[vertex].y;
		r_out.positions[vertex * 3 + 2] = simplified.positions[vertex].z;
		r_out.normals[vertex * 3] = simplified.normals[vertex].x;
		r_out.normals[vertex * 3 + 1] = simplified.normals[vertex].y;
		r_out.normals[vertex * 3 + 2] = simplified.normals[vertex].z;
		r_out.colors[vertex * 4] = simplified.colors[vertex].r;
		r_out.colors[vertex * 4 + 1] = simplified.colors[vertex].g;
		r_out.colors[vertex * 4 + 2] = simplified.colors[vertex].b;
		r_out.colors[vertex * 4 + 3] = simplified.colors[vertex].a;
		r_out.materials[vertex] = simplified.materials[vertex];
	}
	return true;
}

bool merge_planar_regions(
		const float *p_positions,
		const float *p_normals,
		const float *p_colors,
		const int32_t *p_materials,
		int64_t p_vertex_count,
		const int32_t *p_indices,
		int64_t p_index_count,
		double p_cosine,
		double p_plane_limit,
		SimplifyMesh &r_out) {
	r_out = SimplifyMesh();
	if (p_vertex_count < 0 || p_index_count < 0 || p_index_count % 3 != 0) {
		return false;
	}
	if (p_vertex_count > 0 && (p_positions == nullptr || p_normals == nullptr || p_colors == nullptr || p_materials == nullptr)) {
		return false;
	}
	if (p_index_count > 0 && p_indices == nullptr) {
		return false;
	}
	for (int64_t index = 0; index < p_index_count; index++) {
		if (p_indices[index] < 0 || p_indices[index] >= p_vertex_count) {
			return false;
		}
	}
	Mesh mesh;
	mesh.positions.resize((size_t)p_vertex_count);
	mesh.normals.resize((size_t)p_vertex_count);
	mesh.colors.resize((size_t)p_vertex_count);
	mesh.materials.resize((size_t)p_vertex_count);
	for (int64_t vertex = 0; vertex < p_vertex_count; vertex++) {
		mesh.positions[(size_t)vertex] = vec3(p_positions[vertex * 3], p_positions[vertex * 3 + 1], p_positions[vertex * 3 + 2]);
		mesh.normals[(size_t)vertex] = vec3(p_normals[vertex * 3], p_normals[vertex * 3 + 1], p_normals[vertex * 3 + 2]);
		mesh.colors[(size_t)vertex] = col4(p_colors[vertex * 4], p_colors[vertex * 4 + 1], p_colors[vertex * 4 + 2], p_colors[vertex * 4 + 3]);
		mesh.materials[(size_t)vertex] = p_materials[vertex];
	}
	if (p_index_count > 0) {
		mesh.indices.assign(p_indices, p_indices + p_index_count);
	}

	Mesh merged = merge_planar(mesh, p_cosine, p_plane_limit);

	r_out.positions.resize(merged.positions.size() * 3);
	r_out.normals.resize(merged.normals.size() * 3);
	r_out.colors.resize(merged.colors.size() * 4);
	r_out.materials.resize(merged.materials.size());
	r_out.indices = merged.indices;
	for (size_t vertex = 0; vertex < merged.positions.size(); vertex++) {
		r_out.positions[vertex * 3] = merged.positions[vertex].x;
		r_out.positions[vertex * 3 + 1] = merged.positions[vertex].y;
		r_out.positions[vertex * 3 + 2] = merged.positions[vertex].z;
		r_out.normals[vertex * 3] = merged.normals[vertex].x;
		r_out.normals[vertex * 3 + 1] = merged.normals[vertex].y;
		r_out.normals[vertex * 3 + 2] = merged.normals[vertex].z;
		r_out.colors[vertex * 4] = merged.colors[vertex].r;
		r_out.colors[vertex * 4 + 1] = merged.colors[vertex].g;
		r_out.colors[vertex * 4 + 2] = merged.colors[vertex].b;
		r_out.colors[vertex * 4 + 3] = merged.colors[vertex].a;
		r_out.materials[vertex] = merged.materials[vertex];
	}
	return true;
}

} // namespace lve

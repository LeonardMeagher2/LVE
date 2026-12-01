#include "planar.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "unit_square.h"

namespace lve {

namespace {

constexpr int32_t BOX_LIMIT = 64;
constexpr int32_t DIRECTION_X[4] = { 1, 0, -1, 0 };
constexpr int32_t DIRECTION_Y[4] = { 0, 1, 0, -1 };
constexpr int32_t TURNS[4] = { 1, 0, 3, 2 };

struct Point {
	int32_t x = 0;
	int32_t y = 0;

	bool operator==(const Point &p_other) const {
		return x == p_other.x && y == p_other.y;
	}
};

struct PointHash {
	size_t operator()(const Point &p_point) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_point.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_point.y) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct Edge {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const Edge &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct EdgeHash {
	size_t operator()(const Edge &p_edge) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_edge.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_edge.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_edge.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct Box {
	int32_t origin_x = 0;
	int32_t origin_y = 0;
	int32_t width = 0;
	int32_t height = 0;
	int64_t count = 0;
	std::vector<uint64_t> rows;
};

struct Vec2Equal {
	bool operator()(const Vec2 &p_first, const Vec2 &p_second) const {
		return p_first.x == p_second.x && p_first.y == p_second.y;
	}
};

struct Vec2Hash {
	size_t operator()(const Vec2 &p_point) const {
		uint32_t x = 0;
		uint32_t y = 0;
		std::memcpy(&x, &p_point.x, sizeof(x));
		std::memcpy(&y, &p_point.y, sizeof(y));
		if ((x & 0x7fffffffu) == 0u) {
			x = 0u;
		}
		if ((y & 0x7fffffffu) == 0u) {
			y = 0u;
		}
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ x) * 1099511628211ull;
		hash = (hash ^ y) * 1099511628211ull;
		return (size_t)hash;
	}
};

typedef std::unordered_set<Point, PointHash> CellSet;
typedef std::vector<Vec2> Loop;
typedef std::unordered_set<int64_t> KeySet;

const KeySet NO_PROTECTED;

enum class Layout {
	Empty,
	Compact,
	Scattered
};

inline uint64_t pair_key(int32_t p_x, int32_t p_y) {
	return (uint64_t)(uint32_t)p_x | ((uint64_t)(uint32_t)p_y << 32);
}

inline int32_t pair_first(uint64_t p_key) {
	return (int32_t)(uint32_t)(p_key & 0xffffffffull);
}

inline int32_t pair_second(uint64_t p_key) {
	return (int32_t)(uint32_t)(p_key >> 32);
}

inline uint64_t point_key(const Vec2 &p_point) {
	return pair_key((int32_t)p_point.x, (int32_t)p_point.y);
}

inline uint64_t shift_left(uint64_t p_bits, int p_shift) {
	return p_bits << p_shift;
}

inline uint64_t shift_right_signed(uint64_t p_bits, int p_shift) {
	if ((p_bits & 0x8000000000000000ull) == 0ull) {
		return p_bits >> p_shift;
	}
	return (p_bits >> p_shift) | ~(~0ull >> p_shift);
}

inline Vec2 subtract(const Vec2 &p_first, const Vec2 &p_second) {
	return { p_first.x - p_second.x, p_first.y - p_second.y };
}

inline float cross_product(const Vec2 &p_first, const Vec2 &p_second) {
	const float first = (float)((double)p_first.x * (double)p_second.y);
	const float second = (float)((double)p_first.y * (double)p_second.x);
	return first - second;
}

inline float dot_product(const Vec2 &p_first, const Vec2 &p_second) {
	const float first = (float)((double)p_first.x * (double)p_second.x);
	const float second = (float)((double)p_first.y * (double)p_second.y);
	return first + second;
}

inline float length_squared(const Vec2 &p_point) {
	const float first = (float)((double)p_point.x * (double)p_point.x);
	const float second = (float)((double)p_point.y * (double)p_point.y);
	return first + second;
}

inline double orientation(const Vec2 &p_first, const Vec2 &p_second, const Vec2 &p_third) {
	const double bx = (double)p_second.x - (double)p_first.x;
	const double by = (double)p_second.y - (double)p_first.y;
	const double cx = (double)p_third.x - (double)p_first.x;
	const double cy = (double)p_third.y - (double)p_first.y;
	return bx * cy - by * cx;
}

inline bool inside_circle(const Vec2 &p_first, const Vec2 &p_second, const Vec2 &p_third, const Vec2 &p_fourth) {
	const double ax = (double)p_first.x - (double)p_fourth.x;
	const double ay = (double)p_first.y - (double)p_fourth.y;
	const double bx = (double)p_second.x - (double)p_fourth.x;
	const double by = (double)p_second.y - (double)p_fourth.y;
	const double cx = (double)p_third.x - (double)p_fourth.x;
	const double cy = (double)p_third.y - (double)p_fourth.y;
	const double first = (ax * ax + ay * ay) * (bx * cy - by * cx);
	const double second = (bx * bx + by * by) * (cx * ay - cy * ax);
	const double third = (cx * cx + cy * cy) * (ax * by - ay * bx);
	return first + second + third > (std::fabs(first) + std::fabs(second) + std::fabs(third)) * 1.0e-12;
}

double twice_area(const Loop &p_loop) {
	double area = 0.0;
	for (size_t index = 1; index + 1 < p_loop.size(); index++) {
		area += (double)cross_product(subtract(p_loop[index], p_loop[0]), subtract(p_loop[index + 1], p_loop[0]));
	}
	return area;
}

bool unit_square(const Loop &p_points) {
	if (p_points.size() != 4) {
		return false;
	}
	Vec2 minimum = p_points[0];
	Vec2 maximum = p_points[0];
	for (size_t index = 0; index < p_points.size(); index++) {
		minimum = { std::min(minimum.x, p_points[index].x), std::min(minimum.y, p_points[index].y) };
		maximum = { std::max(maximum.x, p_points[index].x), std::max(maximum.y, p_points[index].y) };
	}
	if (maximum.x - minimum.x != 1.0f || maximum.y - minimum.y != 1.0f) {
		return false;
	}
	double area = 0.0;
	for (size_t index = 0; index < 4; index++) {
		const Vec2 step = subtract(p_points[(index + 1) % 4], p_points[index]);
		if ((double)std::fabs(step.x) + (double)std::fabs(step.y) != 1.0) {
			return false;
		}
		area += (double)cross_product(p_points[index], p_points[(index + 1) % 4]);
	}
	return area == 2.0;
}

bool all_unit_squares(const std::vector<Loop> &p_loops) {
	for (size_t index = 0; index < p_loops.size(); index++) {
		if (!unit_square(p_loops[index])) {
			return false;
		}
	}
	return true;
}

Layout compact(const int32_t *p_cells, int64_t p_count, Box &r_box) {
	int64_t origin_x = 1073741824;
	int64_t origin_y = 1073741824;
	int64_t extent_x = -1073741824;
	int64_t extent_y = -1073741824;
	for (int64_t index = 0; index < p_count; index++) {
		const int64_t x = p_cells[index * 2];
		const int64_t y = p_cells[index * 2 + 1];
		if (x < origin_x) {
			origin_x = x;
		}
		if (y < origin_y) {
			origin_y = y;
		}
		if (x > extent_x) {
			extent_x = x;
		}
		if (y > extent_y) {
			extent_y = y;
		}
	}
	if (extent_x - origin_x >= BOX_LIMIT) {
		return Layout::Scattered;
	}
	const int64_t area = (extent_x - origin_x + 1) * (extent_y - origin_y + 1);
	const int64_t limit = std::max<int64_t>(p_count * 4, 16);
	if (area <= 0 || area > limit) {
		return Layout::Scattered;
	}
	const int64_t width = extent_x - origin_x + 1;
	const int64_t height = extent_y - origin_y + 1;
	if (width < 1 || width > BOX_LIMIT || height < 1) {
		return Layout::Scattered;
	}
	r_box.origin_x = (int32_t)origin_x;
	r_box.origin_y = (int32_t)origin_y;
	r_box.width = (int32_t)width;
	r_box.height = (int32_t)height;
	r_box.count = p_count;
	r_box.rows.assign((size_t)height, 0ull);
	for (int64_t index = 0; index < p_count; index++) {
		const int64_t x = (int64_t)p_cells[index * 2] - origin_x;
		const int64_t y = (int64_t)p_cells[index * 2 + 1] - origin_y;
		if (x < 0 || x >= width || y < 0 || y >= height) {
			return Layout::Scattered;
		}
		r_box.rows[(size_t)y] |= (uint64_t)1 << (int)x;
	}
	return Layout::Compact;
}

Box split_box(const Box &p_box, int32_t p_cut, bool p_upper) {
	const int32_t local_cut = (int32_t)std::clamp<int64_t>((int64_t)p_cut - p_box.origin_y, 0, p_box.height);
	Box out;
	out.width = p_box.width;
	if (p_upper) {
		out.origin_x = p_box.origin_x;
		out.origin_y = p_box.origin_y + local_cut;
		out.height = p_box.height - local_cut;
	} else {
		out.origin_x = p_box.origin_x;
		out.origin_y = p_box.origin_y;
		out.height = local_cut;
	}
	out.rows.resize((size_t)out.height);
	for (int32_t y = 0; y < out.height; y++) {
		out.rows[(size_t)y] = p_box.rows[(size_t)(y + (p_upper ? local_cut : 0))];
	}
	out.count = 0;
	for (size_t y = 0; y < out.rows.size(); y++) {
		uint64_t bits = out.rows[y];
		while (bits != 0ull) {
			out.count += 1;
			bits &= bits - 1;
		}
	}
	return out;
}

bool all_cells_isolated(const Box &p_box) {
	for (int32_t y = 0; y < p_box.height; y++) {
		const uint64_t row = p_box.rows[(size_t)y];
		const uint64_t above = y > 0 ? p_box.rows[(size_t)(y - 1)] : 0ull;
		const uint64_t below = y + 1 < p_box.height ? p_box.rows[(size_t)(y + 1)] : 0ull;
		for (int32_t x = 0; x < p_box.width; x++) {
			const uint64_t bit = (uint64_t)1 << x;
			if ((row & bit) == 0ull) {
				continue;
			}
			if ((above & bit) != 0ull || (below & bit) != 0ull ||
					(row & shift_left(bit, 1)) != 0ull || (row & shift_right_signed(bit, 1)) != 0ull) {
				return false;
			}
		}
	}
	return true;
}

void isolated_loops(const Box &p_box, std::vector<Loop> &r_out) {
	for (int32_t y = 0; y < p_box.height; y++) {
		const uint64_t row = p_box.rows[(size_t)y];
		for (int32_t x = 0; x < p_box.width; x++) {
			if ((row & ((uint64_t)1 << x)) == 0ull) {
				continue;
			}
			Loop loop(4);
			loop[0] = { (float)(p_box.origin_x + x), (float)(p_box.origin_y + y) };
			loop[1] = { (float)(p_box.origin_x + x + 1), (float)(p_box.origin_y + y) };
			loop[2] = { (float)(p_box.origin_x + x + 1), (float)(p_box.origin_y + y + 1) };
			loop[3] = { (float)(p_box.origin_x + x), (float)(p_box.origin_y + y + 1) };
			r_out.push_back(std::move(loop));
		}
	}
}

std::vector<Edge> edge_starts(const Box &p_box) {
	std::vector<Edge> starts;
	for (int32_t y = 0; y < p_box.height; y++) {
		const uint64_t row = p_box.rows[(size_t)y];
		const uint64_t above = y > 0 ? p_box.rows[(size_t)(y - 1)] : 0ull;
		const uint64_t below = y + 1 < p_box.height ? p_box.rows[(size_t)(y + 1)] : 0ull;
		for (int32_t x = 0; x < p_box.width; x++) {
			const uint64_t bit = (uint64_t)1 << x;
			if ((row & bit) == 0ull) {
				continue;
			}
			const int32_t cell_x = p_box.origin_x + x;
			const int32_t cell_y = p_box.origin_y + y;
			if ((above & bit) == 0ull) {
				starts.push_back({ cell_x, cell_y, 0 });
			}
			if ((row & shift_left(bit, 1)) == 0ull) {
				starts.push_back({ cell_x + 1, cell_y, 1 });
			}
			if ((below & bit) == 0ull) {
				starts.push_back({ cell_x + 1, cell_y + 1, 2 });
			}
			if ((row & shift_right_signed(bit, 1)) == 0ull) {
				starts.push_back({ cell_x, cell_y + 1, 3 });
			}
		}
	}
	return starts;
}

void box_loops(const Box &p_box, std::vector<Loop> &r_out) {
	if (all_cells_isolated(p_box)) {
		isolated_loops(p_box, r_out);
		return;
	}
	const std::vector<Edge> starts = edge_starts(p_box);
	if (starts.empty()) {
		return;
	}
	const int32_t origin_x = p_box.origin_x;
	const int32_t origin_y = p_box.origin_y;
	const int32_t grid_w = p_box.width + 1;
	const int32_t grid_h = p_box.height + 1;
	std::vector<int32_t> state((size_t)grid_w * (size_t)grid_h, 0);
	for (size_t index = 0; index < starts.size(); index++) {
		const Edge &start = starts[index];
		state[(size_t)(start.x - origin_x) + (size_t)grid_w * (size_t)(start.y - origin_y)] |= 1 << start.z;
	}
	Loop loop;
	for (size_t index = 0; index < starts.size(); index++) {
		const Edge &start = starts[index];
		if ((state[(size_t)(start.x - origin_x) + (size_t)grid_w * (size_t)(start.y - origin_y)] & (1 << start.z)) == 0) {
			continue;
		}
		loop.clear();
		Edge edge = start;
		while (true) {
			const size_t corner = (size_t)(edge.x - origin_x) + (size_t)grid_w * (size_t)(edge.y - origin_y);
			state[corner] &= ~(1 << edge.z);
			loop.push_back({ (float)edge.x, (float)edge.y });
			const int32_t end_x = edge.x + DIRECTION_X[edge.z];
			const int32_t end_y = edge.y + DIRECTION_Y[edge.z];
			bool found = false;
			if (end_x >= origin_x && end_x < origin_x + grid_w && end_y >= origin_y && end_y < origin_y + grid_h) {
				const size_t end_corner = (size_t)(end_x - origin_x) + (size_t)grid_w * (size_t)(end_y - origin_y);
				for (int turn = 0; turn < 4; turn++) {
					const int32_t next_z = (edge.z + TURNS[turn]) % 4;
					const bool is_first = end_x == start.x && end_y == start.y && next_z == start.z;
					if (is_first || (state[end_corner] & (1 << next_z)) != 0) {
						edge = { end_x, end_y, next_z };
						found = true;
						break;
					}
				}
			}
			if (!found) {
				r_out.clear();
				return;
			}
			if (edge.x == start.x && edge.y == start.y && edge.z == start.z) {
				break;
			}
		}
		r_out.push_back(loop);
	}
}

void ordered_cells(const std::vector<Point> &p_cells, std::vector<Point> &r_out) {
	r_out.clear();
	if (p_cells.empty()) {
		return;
	}
	int64_t min_x = 1 << 30;
	int64_t max_x = -(1 << 30);
	int64_t min_y = 1 << 30;
	for (size_t index = 0; index < p_cells.size(); index++) {
		min_x = std::min<int64_t>(min_x, p_cells[index].x);
		max_x = std::max<int64_t>(max_x, p_cells[index].x);
		min_y = std::min<int64_t>(min_y, p_cells[index].y);
	}
	const int64_t span = max_x - min_x + 1;
	std::vector<int64_t> keys;
	keys.reserve(p_cells.size());
	for (size_t index = 0; index < p_cells.size(); index++) {
		const uint64_t row = (uint64_t)((int64_t)p_cells[index].y - min_y);
		const uint64_t column = (uint64_t)((int64_t)p_cells[index].x - min_x);
		keys.push_back((int64_t)(row * (uint64_t)span + column));
	}
	std::sort(keys.begin(), keys.end());
	r_out.resize(keys.size());
	for (size_t index = 0; index < keys.size(); index++) {
		const int64_t key = keys[index];
		r_out[index] = { (int32_t)(key % span + min_x), (int32_t)(key / span + min_y) };
	}
}

void contour_loops(const CellSet &p_cells, const std::vector<Point> &p_order, std::vector<Loop> &r_out) {
	std::vector<Edge> starts;
	starts.reserve(p_cells.size() * 4);
	std::unordered_set<Edge, EdgeHash> edges;
	edges.reserve(p_cells.size() * 4);
	for (size_t index = 0; index < p_order.size(); index++) {
		const Point cell = p_order[index];
		const Point corners[4] = { cell, { cell.x + 1, cell.y }, { cell.x + 1, cell.y + 1 }, { cell.x, cell.y + 1 } };
		const Point neighbours[4] = { { cell.x, cell.y - 1 }, { cell.x + 1, cell.y }, { cell.x, cell.y + 1 }, { cell.x - 1, cell.y } };
		for (int32_t side = 0; side < 4; side++) {
			if (p_cells.count(neighbours[side]) != 0) {
				continue;
			}
			const Edge edge = { corners[side].x, corners[side].y, side };
			edges.insert(edge);
			starts.push_back(edge);
		}
	}

	Loop loop;
	for (size_t index = 0; index < starts.size(); index++) {
		const Edge &first = starts[index];
		if (edges.count(first) == 0) {
			continue;
		}
		Edge edge = first;
		loop.clear();
		while (true) {
			if (edges.count(edge) == 0) {
				r_out.clear();
				return;
			}
			edges.erase(edge);
			loop.push_back({ (float)edge.x, (float)edge.y });
			const int32_t end_x = edge.x + DIRECTION_X[edge.z];
			const int32_t end_y = edge.y + DIRECTION_Y[edge.z];
			bool found = false;
			for (int turn = 0; turn < 4; turn++) {
				const Edge next = { end_x, end_y, (edge.z + TURNS[turn]) % 4 };
				if (next == first || edges.count(next) != 0) {
					edge = next;
					found = true;
					break;
				}
			}
			if (!found) {
				r_out.clear();
				return;
			}
			if (edge == first) {
				break;
			}
		}
		r_out.push_back(loop);
	}
}

void simplify(const Loop &p_loop, const KeySet &p_protected, Loop &r_out) {
	r_out.clear();
	const size_t size = p_loop.size();
	if (size == 0) {
		return;
	}
	const bool has_protected = !p_protected.empty();
	Vec2 previous = p_loop[size - 1];
	Vec2 point = p_loop[0];
	for (size_t index = 0; index < size; index++) {
		const Vec2 next = index + 1 < size ? p_loop[index + 1] : p_loop[0];
		if (has_protected && p_protected.count(point_key(point)) != 0) {
			r_out.push_back(point);
		} else if (cross_product(subtract(point, previous), subtract(next, point)) != 0.0f) {
			r_out.push_back(point);
		}
		previous = point;
		point = next;
	}
}

void split_loops(const Loop &p_loop, std::vector<Loop> &r_out) {
	std::vector<Loop> pending;
	pending.push_back(p_loop);
	while (!pending.empty()) {
		Loop current = std::move(pending.back());
		pending.pop_back();
		std::unordered_map<Vec2, int32_t, Vec2Hash, Vec2Equal> first_index;
		first_index.reserve(current.size());
		int32_t repeated_at = -1;
		for (size_t index = 0; index < current.size(); index++) {
			const std::pair<std::unordered_map<Vec2, int32_t, Vec2Hash, Vec2Equal>::iterator, bool> inserted =
					first_index.emplace(current[index], (int32_t)index);
			if (!inserted.second) {
				repeated_at = (int32_t)index;
				break;
			}
		}
		if (repeated_at < 0) {
			if (current.size() >= 3) {
				r_out.push_back(std::move(current));
			}
			continue;
		}
		const int32_t start = first_index[current[(size_t)repeated_at]];
		Loop head;
		for (int32_t index = start; index < repeated_at; index++) {
			head.push_back(current[(size_t)index]);
		}
		Loop tail;
		for (size_t index = (size_t)repeated_at; index < current.size(); index++) {
			tail.push_back(current[index]);
		}
		for (int32_t index = 0; index < start; index++) {
			tail.push_back(current[(size_t)index]);
		}
		pending.push_back(std::move(head));
		pending.push_back(std::move(tail));
	}
}

void improve(const Loop &p_points, std::vector<int32_t> &r_indices) {
	std::unordered_map<int64_t, int32_t> adjacency;
	std::vector<int64_t> queue_list;
	std::unordered_set<int64_t> pending;

	for (size_t base = 0; base + 3 <= r_indices.size(); base += 3) {
		for (int side = 0; side < 3; side++) {
			const int32_t x = r_indices[base + side];
			const int32_t y = r_indices[base + (size_t)((side + 1) % 3)];
			adjacency[pair_key(x, y)] = (int32_t)(base + (size_t)side);
			if (adjacency.find(pair_key(y, x)) == adjacency.end()) {
				continue;
			}
			const int64_t key = pair_key(std::min(x, y), std::max(x, y));
			if (pending.insert(key).second) {
				queue_list.push_back(key);
			}
		}
	}

	const int32_t limit = (int32_t)(r_indices.size() / 3) * 8;
	size_t cursor = 0;
	int32_t flips = 0;
	while (cursor < queue_list.size() && flips < limit) {
		const int64_t key = queue_list[cursor];
		cursor++;
		pending.erase(key);
		const int32_t a = pair_first(key);
		const int32_t b = pair_second(key);
		const std::unordered_map<int64_t, int32_t>::iterator first_found = adjacency.find(key);
		const std::unordered_map<int64_t, int32_t>::iterator second_found = adjacency.find(pair_key(b, a));
		if (first_found == adjacency.end() || second_found == adjacency.end()) {
			continue;
		}
		const int32_t first = first_found->second;
		const int32_t second = second_found->second;
		const int32_t first_base = first - first % 3;
		const int32_t second_base = second - second % 3;
		const int32_t c = r_indices[(size_t)(first_base + (first % 3 + 2) % 3)];
		const int32_t d = r_indices[(size_t)(second_base + (second % 3 + 2) % 3)];
		if (orientation(p_points[(size_t)c], p_points[(size_t)d], p_points[(size_t)b]) <= 0.0 ||
				orientation(p_points[(size_t)d], p_points[(size_t)c], p_points[(size_t)a]) <= 0.0) {
			continue;
		}
		if (!inside_circle(p_points[(size_t)a], p_points[(size_t)b], p_points[(size_t)c], p_points[(size_t)d])) {
			continue;
		}
		for (int pass = 0; pass < 2; pass++) {
			const int32_t base = pass == 0 ? first_base : second_base;
			for (int side = 0; side < 3; side++) {
				adjacency.erase(pair_key(r_indices[(size_t)(base + side)], r_indices[(size_t)(base + (side + 1) % 3)]));
			}
		}
		r_indices[(size_t)first_base] = c;
		r_indices[(size_t)first_base + 1] = d;
		r_indices[(size_t)first_base + 2] = b;
		r_indices[(size_t)second_base] = d;
		r_indices[(size_t)second_base + 1] = c;
		r_indices[(size_t)second_base + 2] = a;
		for (int pass = 0; pass < 2; pass++) {
			const int32_t base = pass == 0 ? first_base : second_base;
			for (int side = 0; side < 3; side++) {
				const int32_t x = r_indices[(size_t)(base + side)];
				const int32_t y = r_indices[(size_t)(base + (side + 1) % 3)];
				adjacency[pair_key(x, y)] = base + side;
				if (adjacency.find(pair_key(y, x)) == adjacency.end()) {
					continue;
				}
				const int64_t next_key = pair_key(std::min(x, y), std::max(x, y));
				if (pending.insert(next_key).second) {
					queue_list.push_back(next_key);
				}
			}
		}
		flips++;
	}
}

bool triangles(const Loop &p_points, TriangulateFn p_triangulate, std::vector<int32_t> &r_indices) {
	r_indices.clear();
	if (unit_square(p_points)) {
		r_indices = { 3, 0, 1, 1, 2, 3 };
		return true;
	}
	Loop turns;
	simplify(p_points, NO_PROTECTED, turns);
	std::vector<int32_t> source;
	p_triangulate(turns.empty() ? nullptr : turns.data(), (int32_t)turns.size(), source);

	std::unordered_map<Vec2, int32_t, Vec2Hash, Vec2Equal> lookup;
	lookup.reserve(p_points.size());
	for (size_t index = 0; index < p_points.size(); index++) {
		lookup[p_points[index]] = (int32_t)index;
	}

	std::unordered_set<int32_t> used;
	for (size_t offset = 0; offset + 3 <= source.size(); offset += 3) {
		int32_t corner[3] = { 0, 0, 0 };
		for (int side = 0; side < 3; side++) {
			const Vec2 &turn = turns[(size_t)source[offset + (size_t)side]];
			const std::unordered_map<Vec2, int32_t, Vec2Hash, Vec2Equal>::iterator found = lookup.find(turn);
			if (found == lookup.end()) {
				r_indices.clear();
				return false;
			}
			corner[side] = found->second;
		}
		const float cross = cross_product(subtract(p_points[(size_t)corner[1]], p_points[(size_t)corner[0]]),
				subtract(p_points[(size_t)corner[2]], p_points[(size_t)corner[0]]));
		if (cross == 0.0f) {
			continue;
		}
		if (cross < 0.0f) {
			r_indices.clear();
			return false;
		}
		for (int side = 0; side < 3; side++) {
			r_indices.push_back(corner[side]);
			used.insert(corner[side]);
		}
	}

	for (int32_t index = 0; index < (int32_t)p_points.size(); index++) {
		if (used.count(index) != 0) {
			continue;
		}
		bool inserted = false;
		for (size_t offset = 0; offset + 3 <= r_indices.size(); offset += 3) {
			for (int side = 0; side < 3; side++) {
				const int32_t a = r_indices[offset + (size_t)side];
				const int32_t b = r_indices[offset + (size_t)((side + 1) % 3)];
				const int32_t c = r_indices[offset + (size_t)((side + 2) % 3)];
				const Vec2 delta = subtract(p_points[(size_t)index], p_points[(size_t)a]);
				const Vec2 edge = subtract(p_points[(size_t)b], p_points[(size_t)a]);
				const float along = dot_product(delta, edge);
				if (cross_product(delta, edge) != 0.0f || along <= 0.0f || along >= length_squared(edge)) {
					continue;
				}
				r_indices[offset] = a;
				r_indices[offset + 1] = index;
				r_indices[offset + 2] = c;
				r_indices.push_back(index);
				r_indices.push_back(b);
				r_indices.push_back(c);
				inserted = true;
				break;
			}
			if (inserted) {
				break;
			}
		}
		if (!inserted) {
			r_indices.clear();
			return false;
		}
	}

	improve(p_points, r_indices);

	std::unordered_set<int64_t> boundary;
	double area = 0.0;
	for (size_t offset = 0; offset + 3 <= r_indices.size(); offset += 3) {
		const Vec2 &a = p_points[(size_t)r_indices[offset]];
		const Vec2 &b = p_points[(size_t)r_indices[offset + 1]];
		const Vec2 &c = p_points[(size_t)r_indices[offset + 2]];
		const float cross = cross_product(subtract(b, a), subtract(c, a));
		if (cross <= 0.0f) {
			r_indices.clear();
			return false;
		}
		area += (double)cross;
		for (int side = 0; side < 3; side++) {
			const int32_t x = r_indices[offset + (size_t)side];
			const int32_t y = r_indices[offset + (size_t)((side + 1) % 3)];
			if (boundary.erase(pair_key(y, x)) != 0) {
				continue;
			}
			if (boundary.count(pair_key(x, y)) != 0) {
				r_indices.clear();
				return false;
			}
			boundary.insert(pair_key(x, y));
		}
	}
	if (area != twice_area(p_points) || (int64_t)boundary.size() != (int64_t)p_points.size()) {
		r_indices.clear();
		return false;
	}
	for (size_t index = 0; index < p_points.size(); index++) {
		if (boundary.count(pair_key((int32_t)index, (int32_t)((index + 1) % p_points.size()))) == 0) {
			r_indices.clear();
			return false;
		}
	}
	return true;
}

void unit_faces(const std::vector<Point> &p_order, std::vector<RegionPolygon> &r_out) {
	r_out.clear();
	r_out.reserve(p_order.size());
	for (size_t index = 0; index < p_order.size(); index++) {
		const Point &cell = p_order[index];
		RegionPolygon polygon;
		polygon.points = {
			{ (float)cell.x, (float)cell.y },
			{ (float)(cell.x + 1), (float)cell.y },
			{ (float)(cell.x + 1), (float)(cell.y + 1) },
			{ (float)cell.x, (float)(cell.y + 1) },
		};
		polygon.indices = { 0, 1, 2, 0, 2, 3 };
		r_out.push_back(std::move(polygon));
	}
}

void unit_square_faces(const std::vector<Loop> &p_loops, int64_t p_cell_count, const std::vector<Point> &p_order, std::vector<RegionPolygon> &r_out) {
	r_out.clear();
	r_out.reserve(p_loops.size());
	for (size_t index = 0; index < p_loops.size(); index++) {
		RegionPolygon polygon;
		polygon.points = p_loops[index];
		append_unit_square_order(polygon.indices);
		r_out.push_back(std::move(polygon));
	}
	if ((int64_t)r_out.size() != p_cell_count) {
		unit_faces(p_order, r_out);
	}
}

struct Mask {
	CellSet cells;
	std::vector<Point> order;
	bool has_box = false;
	Box box;
};

} // namespace

bool planar_loops(const int32_t *p_cells, int64_t p_count, PlanarLoops &r_out) {
	r_out.points.clear();
	r_out.counts.clear();
	std::vector<Loop> loops;
	if (!planar_loop_set(p_cells, p_count, loops)) {
		return false;
	}
	for (size_t index = 0; index < loops.size(); index++) {
		const Loop &loop = loops[index];
		r_out.counts.push_back((int32_t)loop.size());
		for (size_t point = 0; point < loop.size(); point++) {
			r_out.points.push_back((int32_t)loop[point].x);
			r_out.points.push_back((int32_t)loop[point].y);
		}
	}
	return true;
}

static bool region_polygons_core(
		const int32_t *p_cells,
		int64_t p_cell_count,
		const int32_t *p_protected,
		int64_t p_protected_count,
		const std::vector<Loop> &p_prepared,
		bool p_prepared_units,
		TriangulateFn p_triangulate,
		std::vector<RegionPolygon> &r_out) {
	r_out.clear();
	if (p_cell_count < 0 || p_protected_count < 0) {
		return false;
	}
	if (p_triangulate == nullptr) {
		return false;
	}
	if ((p_cell_count > 0 && p_cells == nullptr) || (p_protected_count > 0 && p_protected == nullptr)) {
		return false;
	}

	if (p_cell_count == 0) {
		return true;
	}

	std::vector<Point> input_cells((size_t)p_cell_count);
	for (int64_t index = 0; index < p_cell_count; index++) {
		input_cells[(size_t)index] = { p_cells[index * 2], p_cells[index * 2 + 1] };
	}

	std::vector<Point> cell_order;
	bool order_ready = false;
	const auto make_order = [&]() -> const std::vector<Point> & {
		if (!order_ready) {
			ordered_cells(input_cells, cell_order);
			order_ready = true;
		}
		return cell_order;
	};

	KeySet protected_keys;
	protected_keys.reserve((size_t)p_protected_count);
	for (int64_t index = 0; index < p_protected_count; index++) {
		protected_keys.insert(pair_key(p_protected[index * 2], p_protected[index * 2 + 1]));
	}

	const std::vector<Loop> &prepared = p_prepared;

	Box box;
	const Layout layout = compact(p_cells, p_cell_count, box);
	CellSet cells;
	if (layout == Layout::Scattered) {
		cells.reserve((size_t)p_cell_count);
		for (int64_t index = 0; index < p_cell_count; index++) {
			if (!cells.insert(input_cells[(size_t)index]).second) {
				return false;
			}
		}
	}

	if (!prepared.empty() && (p_prepared_units || all_unit_squares(prepared))) {
		unit_square_faces(prepared, p_cell_count, make_order(), r_out);
		return true;
	}

	std::vector<Mask> queue_masks;
	queue_masks.reserve(8);
	{
		Mask mask;
		if (layout == Layout::Compact) {
			mask.has_box = true;
			mask.box = box;
		} else {
			mask.cells = std::move(cells);
			mask.order = make_order();
		}
		queue_masks.push_back(std::move(mask));
	}

	std::vector<Loop> leaves;
	KeySet retained = protected_keys;
	size_t cursor = 0;
	bool first = true;
	while (cursor < queue_masks.size()) {
		Mask mask = std::move(queue_masks[cursor]);
		cursor++;

		std::vector<Loop> loops;
		if (first && !prepared.empty()) {
			loops = prepared;
		} else if (!mask.has_box) {
			contour_loops(mask.cells, mask.order, loops);
		} else {
			box_loops(mask.box, loops);
		}
		first = false;
		if (loops.empty()) {
			unit_faces(make_order(), r_out);
			return true;
		}

		std::vector<Loop> parts;
		for (size_t index = 0; index < loops.size(); index++) {
			split_loops(loops[index], parts);
		}
		if (parts.empty()) {
			unit_faces(make_order(), r_out);
			return true;
		}

		int32_t cut = 0;
		bool has_hole = false;
		for (size_t index = 0; index < parts.size(); index++) {
			const Loop &loop = parts[index];
			if (twice_area(loop) < 0.0) {
				int32_t bottom = (int32_t)loop[0].y;
				int32_t top = bottom;
				for (size_t point = 0; point < loop.size(); point++) {
					bottom = std::min(bottom, (int32_t)loop[point].y);
					top = std::max(top, (int32_t)loop[point].y);
				}
				cut = top - bottom > 1 ? bottom + 1 : bottom;
				has_hole = true;
				break;
			}
		}

		if (has_hole) {
			Mask below;
			Mask above;
			if (!mask.has_box) {
				for (size_t index = 0; index < mask.order.size(); index++) {
					const Point &cell = mask.order[index];
					if (cell.y < cut) {
						below.cells.insert(cell);
						below.order.push_back(cell);
					} else {
						above.cells.insert(cell);
						above.order.push_back(cell);
					}
				}
				if (below.order.empty() || above.order.empty()) {
					unit_faces(make_order(), r_out);
					return true;
				}
			} else {
				below.has_box = true;
				below.box = split_box(mask.box, cut, false);
				above.has_box = true;
				above.box = split_box(mask.box, cut, true);
				if (below.box.count == 0 || above.box.count == 0) {
					unit_faces(make_order(), r_out);
					return true;
				}
			}
			queue_masks.push_back(std::move(below));
			queue_masks.push_back(std::move(above));
			continue;
		}

		for (size_t index = 0; index < parts.size(); index++) {
			Loop simplified;
			simplify(parts[index], NO_PROTECTED, simplified);
			for (size_t point = 0; point < simplified.size(); point++) {
				retained.insert(point_key(simplified[point]));
			}
		}
		for (size_t index = 0; index < parts.size(); index++) {
			leaves.push_back(std::move(parts[index]));
		}
	}

	double area = 0.0;
	for (size_t index = 0; index < leaves.size(); index++) {
		Loop points;
		simplify(leaves[index], retained, points);
		std::vector<int32_t> indices;
		if (!triangles(points, p_triangulate, indices)) {
			unit_faces(make_order(), r_out);
			return true;
		}
		if (indices.empty()) {
			unit_faces(make_order(), r_out);
			return true;
		}
		area += twice_area(points);
		RegionPolygon polygon;
		polygon.points = std::move(points);
		polygon.indices = std::move(indices);
		r_out.push_back(std::move(polygon));
	}
	if (area != (double)p_cell_count * 2.0) {
		unit_faces(make_order(), r_out);
		return true;
	}
	return true;
}

bool planar_loop_set(const int32_t *p_cells, int64_t p_count, std::vector<Loop> &r_loops) {
	r_loops.clear();
	if (p_count < 0) {
		return false;
	}
	if (p_count == 0) {
		return true;
	}
	if (p_cells == nullptr) {
		return false;
	}
	std::vector<Point> input_cells((size_t)p_count);
	for (int64_t index = 0; index < p_count; index++) {
		input_cells[(size_t)index] = { p_cells[index * 2], p_cells[index * 2 + 1] };
	}
	Box box;
	if (compact(p_cells, p_count, box) == Layout::Compact) {
		box_loops(box, r_loops);
		return true;
	}
	CellSet cells;
	cells.reserve((size_t)p_count);
	for (int64_t index = 0; index < p_count; index++) {
		if (!cells.insert(input_cells[(size_t)index]).second) {
			return false;
		}
	}
	std::vector<Point> order;
	ordered_cells(input_cells, order);
	contour_loops(cells, order, r_loops);
	return true;
}

bool region_polygons_for(
		const int32_t *p_cells,
		int64_t p_cell_count,
		const int32_t *p_protected,
		int64_t p_protected_count,
		const std::vector<Loop> &p_prepared,
		bool p_prepared_units,
		TriangulateFn p_triangulate,
		std::vector<RegionPolygon> &r_out) {
	return region_polygons_core(p_cells, p_cell_count, p_protected, p_protected_count, p_prepared, p_prepared_units, p_triangulate, r_out);
}

bool region_polygons(
		const int32_t *p_cells,
		int64_t p_cell_count,
		const int32_t *p_protected,
		int64_t p_protected_count,
		const float *p_prepared_points,
		int64_t p_prepared_point_count,
		const int32_t *p_prepared_counts,
		int64_t p_prepared_loop_count,
		bool p_prepared_units,
		TriangulateFn p_triangulate,
		std::vector<RegionPolygon> &r_out) {
	r_out.clear();
	if (p_prepared_point_count < 0 || p_prepared_loop_count < 0) {
		return false;
	}
	if ((p_prepared_point_count > 0 && p_prepared_points == nullptr) || (p_prepared_loop_count > 0 && p_prepared_counts == nullptr)) {
		return false;
	}
	std::vector<Loop> prepared;
	prepared.reserve((size_t)p_prepared_loop_count);
	int64_t prepared_offset = 0;
	for (int64_t index = 0; index < p_prepared_loop_count; index++) {
		const int32_t count = p_prepared_counts[index];
		if (count <= 0 || prepared_offset + count > p_prepared_point_count) {
			return false;
		}
		Loop loop((size_t)count);
		for (int32_t point = 0; point < count; point++) {
			const int64_t source = (prepared_offset + point) * 2;
			loop[(size_t)point] = { p_prepared_points[source], p_prepared_points[source + 1] };
		}
		prepared.push_back(std::move(loop));
		prepared_offset += count;
	}
	if (prepared_offset != p_prepared_point_count) {
		return false;
	}
	return region_polygons_core(p_cells, p_cell_count, p_protected, p_protected_count, prepared, p_prepared_units, p_triangulate, r_out);
}

} // namespace lve

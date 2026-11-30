#include "planar.h"

#include <algorithm>
#include <cstddef>
#include <unordered_set>
#include <vector>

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
	std::vector<uint64_t> rows;
};

enum class Layout {
	Empty,
	Compact,
	Scattered
};

inline uint64_t shift_left(uint64_t p_bits, int p_shift) {
	return p_bits << p_shift;
}

inline uint64_t shift_right_signed(uint64_t p_bits, int p_shift) {
	if ((p_bits & 0x8000000000000000ull) == 0ull) {
		return p_bits >> p_shift;
	}
	return (p_bits >> p_shift) | ~(~0ull >> p_shift);
}

void append_loop(PlanarLoops &r_out, const std::vector<Point> &p_loop) {
	r_out.counts.push_back((int32_t)p_loop.size());
	for (size_t index = 0; index < p_loop.size(); index++) {
		r_out.points.push_back(p_loop[index].x);
		r_out.points.push_back(p_loop[index].y);
	}
}

void clear_loops(PlanarLoops &r_out) {
	r_out.points.clear();
	r_out.counts.clear();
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

void isolated_loops(const Box &p_box, PlanarLoops &r_out) {
	std::vector<Point> loop(4);
	for (int32_t y = 0; y < p_box.height; y++) {
		const uint64_t row = p_box.rows[(size_t)y];
		for (int32_t x = 0; x < p_box.width; x++) {
			if ((row & ((uint64_t)1 << x)) == 0ull) {
				continue;
			}
			loop[0] = { p_box.origin_x + x, p_box.origin_y + y };
			loop[1] = { p_box.origin_x + x + 1, p_box.origin_y + y };
			loop[2] = { p_box.origin_x + x + 1, p_box.origin_y + y + 1 };
			loop[3] = { p_box.origin_x + x, p_box.origin_y + y + 1 };
			append_loop(r_out, loop);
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

void box_loops(const Box &p_box, PlanarLoops &r_out) {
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
	std::vector<Point> loop;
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
			loop.push_back({ edge.x, edge.y });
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
				clear_loops(r_out);
				return;
			}
			if (edge.x == start.x && edge.y == start.y && edge.z == start.z) {
				break;
			}
		}
		append_loop(r_out, loop);
	}
}

bool contour_loops(const int32_t *p_cells, int64_t p_count, PlanarLoops &r_out) {
	std::unordered_set<Point, PointHash> cells;
	cells.reserve((size_t)p_count);
	for (int64_t index = 0; index < p_count; index++) {
		const Point cell = { p_cells[index * 2], p_cells[index * 2 + 1] };
		if (!cells.insert(cell).second) {
			return false;
		}
	}

	int64_t min_x = p_cells[0];
	int64_t max_x = min_x;
	int64_t min_y = p_cells[1];
	for (int64_t index = 1; index < p_count; index++) {
		const int64_t x = p_cells[index * 2];
		const int64_t y = p_cells[index * 2 + 1];
		min_x = std::min(min_x, x);
		max_x = std::max(max_x, x);
		min_y = std::min(min_y, y);
	}
	const int64_t span = max_x - min_x + 1;

	std::vector<int64_t> keys((size_t)p_count);
	for (int64_t index = 0; index < p_count; index++) {
		const uint64_t row = (uint64_t)((int64_t)p_cells[index * 2 + 1] - min_y);
		const uint64_t column = (uint64_t)((int64_t)p_cells[index * 2] - min_x);
		keys[(size_t)index] = (int64_t)(row * (uint64_t)span + column);
	}
	std::sort(keys.begin(), keys.end());

	std::vector<Point> order((size_t)p_count);
	for (size_t index = 0; index < keys.size(); index++) {
		const int64_t key = keys[index];
		order[index] = { (int32_t)(key % span + min_x), (int32_t)(key / span + min_y) };
	}

	std::vector<Edge> starts;
	starts.reserve((size_t)p_count * 4);
	std::unordered_set<Edge, EdgeHash> edges;
	edges.reserve((size_t)p_count * 4);
	for (size_t index = 0; index < order.size(); index++) {
		const Point cell = order[index];
		const Point corners[4] = { cell, { cell.x + 1, cell.y }, { cell.x + 1, cell.y + 1 }, { cell.x, cell.y + 1 } };
		const Point neighbours[4] = { { cell.x, cell.y - 1 }, { cell.x + 1, cell.y }, { cell.x, cell.y + 1 }, { cell.x - 1, cell.y } };
		for (int32_t side = 0; side < 4; side++) {
			if (cells.count(neighbours[side]) != 0) {
				continue;
			}
			const Edge edge = { corners[side].x, corners[side].y, side };
			edges.insert(edge);
			starts.push_back(edge);
		}
	}

	std::vector<Point> loop;
	for (size_t index = 0; index < starts.size(); index++) {
		const Edge &first = starts[index];
		if (edges.count(first) == 0) {
			continue;
		}
		Edge edge = first;
		loop.clear();
		while (true) {
			if (edges.count(edge) == 0) {
				clear_loops(r_out);
				return true;
			}
			edges.erase(edge);
			loop.push_back({ edge.x, edge.y });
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
				clear_loops(r_out);
				return true;
			}
			if (edge == first) {
				break;
			}
		}
		append_loop(r_out, loop);
	}
	return true;
}

} // namespace

bool planar_loops(const int32_t *p_cells, int64_t p_count, PlanarLoops &r_out) {
	clear_loops(r_out);
	if (p_count < 0) {
		return false;
	}
	if (p_count == 0) {
		return true;
	}
	if (p_cells == nullptr) {
		return false;
	}
	Box box;
	const Layout layout = compact(p_cells, p_count, box);
	if (layout == Layout::Scattered) {
		return contour_loops(p_cells, p_count, r_out);
	}
	if (layout == Layout::Compact) {
		box_loops(box, r_out);
	}
	return true;
}

} // namespace lve

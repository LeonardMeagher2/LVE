#pragma once

#include <cstdint>
#include <vector>

namespace lve {

struct PlanarLoops {
	std::vector<int32_t> points;
	std::vector<int32_t> counts;
};

bool planar_loops(const int32_t *p_cells, int64_t p_count, PlanarLoops &r_out);

struct Vec2 {
	float x = 0.0f;
	float y = 0.0f;
};

typedef std::vector<Vec2> Loop;

struct RegionPolygon {
	std::vector<Vec2> points;
	std::vector<int32_t> indices;
};

typedef void (*TriangulateFn)(const Vec2 *p_points, int32_t p_point_count, std::vector<int32_t> &r_indices);

bool planar_loop_set(const int32_t *p_cells, int64_t p_count, std::vector<Loop> &r_loops);

bool region_polygons_for(
		const int32_t *p_cells,
		int64_t p_cell_count,
		const int32_t *p_protected,
		int64_t p_protected_count,
		const std::vector<Loop> &p_prepared,
		bool p_prepared_units,
		TriangulateFn p_triangulate,
		std::vector<RegionPolygon> &r_out);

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
		std::vector<RegionPolygon> &r_out);

} // namespace lve

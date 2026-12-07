#include "surface.h"

#include <cmath>
#include <cstddef>
#include <cstring>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include "mesh_data.h"

#include "rounding.h"
#include "unit_square.h"

namespace lve {

namespace {

constexpr int CHUNK = VOXEL_CHUNK_SIZE;
constexpr int PADDED = CHUNK + 2;
constexpr int AXIS_STRIDE[3] = { 1, PADDED, PADDED * PADDED };
constexpr int PADDED_ORIGIN = 1 + PADDED * (1 + PADDED);
constexpr int STRIDE = VOXEL_MATERIAL_STRIDE;
constexpr int PLANE_SLOTS = 3 * 64;
constexpr int32_t COORD_OFFSET = 128;
constexpr int32_t COORD_LIMIT = 128;

const float TRANSPARENT_COLOR[4] = { 1.0f, 1.0f, 1.0f, 0.0f };

inline bool colors_equal(const float *p_first, const float *p_second) {
	return p_first[0] == p_second[0] && p_first[1] == p_second[1] &&
			p_first[2] == p_second[2] && p_first[3] == p_second[3];
}

inline float cross_f(const Vec2 &p_first, const Vec2 &p_second) {
	const float first = (float)((double)p_first.x * (double)p_second.y);
	const float second = (float)((double)p_first.y * (double)p_second.x);
	return first - second;
}



struct MaterialKey {
	float values[STRIDE];
};

struct MaterialKeyEqual {
	bool operator()(const MaterialKey &p_first, const MaterialKey &p_second) const {
		for (int index = 0; index < STRIDE; index++) {
			if (p_first.values[index] != p_second.values[index]) {
				return false;
			}
		}
		return true;
	}
};

struct MaterialKeyHash {
	size_t operator()(const MaterialKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		for (int index = 0; index < STRIDE; index++) {
			uint32_t bits = 0;
			std::memcpy(&bits, &p_key.values[index], sizeof(bits));
			if ((bits & 0x7fffffffu) == 0u) {
				bits = 0u;
			}
			hash = (hash ^ bits) * 1099511628211ull;
		}
		return (size_t)hash;
	}
};

struct Cell {
	int32_t column = 0;
	int32_t row = 0;
};

struct Group {
	int32_t axis = 0;
	int32_t sign = 1;
	int32_t depth2 = 0;
	int32_t patch = 0;
	int32_t plane_slot = 0;
	bool isolated = false;
	bool unit_loops = false;
	std::vector<Cell> cells;
	std::vector<Loop> loops;
	std::vector<RegionPolygon> polygons;
};

struct PlaneState {
	std::unordered_set<int64_t> cells;
};

inline int64_t cell_key(int32_t p_column, int32_t p_row) {
	return (int64_t)((uint32_t)p_column | ((uint64_t)(uint32_t)p_row << 32));
}

inline int64_t plane_key(int32_t p_axis, int32_t p_sign, int32_t p_coord) {
	const uint64_t packed = (uint64_t)(int64_t)p_coord << 8;
	return (int64_t)(packed | (uint64_t)((p_axis << 1) | (p_sign > 0 ? 1 : 0)));
}

inline int64_t position_key(int32_t p_x, int32_t p_y, int32_t p_z) {
	return ((int64_t)(p_x + COORD_OFFSET) << 16) | ((int64_t)(p_y + COORD_OFFSET) << 8) | (int64_t)(p_z + COORD_OFFSET);
}

inline int32_t position_axis(int64_t p_key, int p_axis) {
	return (int32_t)((p_key >> (16 - 8 * p_axis)) & 0xff) - COORD_OFFSET;
}

bool cells_isolated(const std::vector<Cell> &p_cells, std::vector<uint64_t> &r_occupancy) {
	r_occupancy.assign(4, 0ull);
	for (size_t index = 0; index < p_cells.size(); index++) {
		const int32_t slot = p_cells[index].column + CHUNK * p_cells[index].row;
		r_occupancy[(size_t)(slot >> 6)] |= (uint64_t)1 << (slot & 63);
	}
	for (size_t index = 0; index < p_cells.size(); index++) {
		const int32_t column = p_cells[index].column;
		const int32_t row = p_cells[index].row;
		for (int side = 0; side < 4; side++) {
			const int32_t next_column = column + (side == 0 ? 1 : (side == 1 ? -1 : 0));
			const int32_t next_row = row + (side == 2 ? 1 : (side == 3 ? -1 : 0));
			if (next_column < 0 || next_column >= CHUNK || next_row < 0 || next_row >= CHUNK) {
				continue;
			}
			const int32_t slot = next_column + CHUNK * next_row;
			if ((r_occupancy[(size_t)(slot >> 6)] & ((uint64_t)1 << (slot & 63))) != 0ull) {
				return false;
			}
		}
	}
	return true;
}

bool cell_turn_position(const Group &p_group, const Vec2 &p_point, int32_t *r_dbl) {
	r_dbl[0] = 0;
	r_dbl[1] = 0;
	r_dbl[2] = 0;
	if (p_group.axis == 0) {
		r_dbl[0] = p_group.depth2;
		r_dbl[1] = round_half_away(2.0 * (double)p_point.x - 1.0);
		r_dbl[2] = round_half_away(2.0 * (double)p_point.y - 1.0);
	} else if (p_group.axis == 1) {
		r_dbl[1] = p_group.depth2;
		r_dbl[0] = round_half_away(2.0 * (double)p_point.y - 1.0);
		r_dbl[2] = round_half_away(2.0 * (double)p_point.x - 1.0);
	} else {
		r_dbl[2] = p_group.depth2;
		r_dbl[0] = round_half_away(2.0 * (double)p_point.x - 1.0);
		r_dbl[1] = round_half_away(2.0 * (double)p_point.y - 1.0);
	}
	return r_dbl[0] >= -COORD_OFFSET && r_dbl[0] < COORD_LIMIT &&
			r_dbl[1] >= -COORD_OFFSET && r_dbl[1] < COORD_LIMIT &&
			r_dbl[2] >= -COORD_OFFSET && r_dbl[2] < COORD_LIMIT;
}

void mark_positions(const std::vector<int64_t> &p_positions, const std::unordered_map<int64_t, int32_t> &p_plane_by_key, std::vector<PlaneState> &r_planes) {
	for (size_t index = 0; index < p_positions.size(); index++) {
		const int64_t key = p_positions[index];
		const int32_t x = position_axis(key, 0);
		const int32_t y = position_axis(key, 1);
		const int32_t z = position_axis(key, 2);
		for (int side = 0; side < 2; side++) {
			const int32_t sign = side == 0 ? -1 : 1;
			const std::unordered_map<int64_t, int32_t>::const_iterator along_x = p_plane_by_key.find(plane_key(0, sign, x));
			if (along_x != p_plane_by_key.end()) {
				r_planes[(size_t)along_x->second].cells.insert(cell_key((y + 1) / 2, (z + 1) / 2));
			}
			const std::unordered_map<int64_t, int32_t>::const_iterator along_y = p_plane_by_key.find(plane_key(1, sign, y));
			if (along_y != p_plane_by_key.end()) {
				r_planes[(size_t)along_y->second].cells.insert(cell_key((z + 1) / 2, (x + 1) / 2));
			}
			const std::unordered_map<int64_t, int32_t>::const_iterator along_z = p_plane_by_key.find(plane_key(2, sign, z));
			if (along_z != p_plane_by_key.end()) {
				r_planes[(size_t)along_z->second].cells.insert(cell_key((x + 1) / 2, (y + 1) / 2));
			}
		}
	}
}

void append_unit_square(const Cell &p_cell, SurfacePlan &r_plan, int32_t p_group_index) {
	const float column = (float)p_cell.column;
	const float row = (float)p_cell.row;
	SurfacePolygonRecord record;
	record.group = p_group_index;
	record.point_offset = (int32_t)(r_plan.points.size() / 2);
	record.point_count = 4;
	record.index_offset = (int32_t)r_plan.indices.size();
	record.index_count = 6;
	r_plan.points.push_back(column);
	r_plan.points.push_back(row);
	r_plan.points.push_back(column + 1.0f);
	r_plan.points.push_back(row);
	r_plan.points.push_back(column + 1.0f);
	r_plan.points.push_back(row + 1.0f);
	r_plan.points.push_back(column);
	r_plan.points.push_back(row + 1.0f);
	append_unit_square_order(r_plan.indices);
	r_plan.polygons.push_back(record);
}

} // namespace

bool build_surface_plan(
		const float *p_padded_colors,
		const int32_t *p_padded_ids,
		const float *p_materials,
		int64_t p_material_count,
		const int32_t *p_occupied_planes,
		const int32_t *p_face_ids,
		TriangulateFn p_triangulate,
		SurfacePlan &r_out) {
	r_out.groups.clear();
	r_out.polygons.clear();
	r_out.points.clear();
	r_out.indices.clear();
	r_out.patch_materials.clear();

	if (p_triangulate == nullptr || p_padded_colors == nullptr || p_padded_ids == nullptr || p_occupied_planes == nullptr) {
		return false;
	}
	if (p_material_count < 0 || (p_material_count > 0 && p_materials == nullptr)) {
		return false;
	}

	std::vector<Group> groups;
	std::vector<PlaneState> planes;
	std::unordered_map<int64_t, int32_t> plane_by_key;
	std::vector<std::unordered_map<int32_t, int32_t> > groups_by_plane((size_t)PLANE_SLOTS);
	std::vector<MaterialKey> materials;
	std::unordered_map<MaterialKey, int32_t, MaterialKeyHash, MaterialKeyEqual> material_ids;
	std::vector<int32_t> canonical_by_id((size_t)p_material_count, -1);

	for (int axis = 0; axis < 3; axis++) {
		const int column_axis = (axis + 1) % 3;
		const int row_axis = (axis + 2) % 3;
		const int column_stride = AXIS_STRIDE[column_axis];
		const int row_stride = AXIS_STRIDE[row_axis];
		const int face_stride = AXIS_STRIDE[axis];
		for (int side = 0; side < 2; side++) {
			const int32_t sign = side == 0 ? -1 : 1;
			const int neighbor_step = sign * face_stride;
			for (int layer = 0; layer < CHUNK; layer++) {
				if ((p_occupied_planes[axis] & (1 << (layer + 1))) == 0) {
					continue;
				}
				const int layer_base = PADDED_ORIGIN + layer * face_stride;
				for (int row = 0; row < CHUNK; row++) {
					const int row_base = layer_base + row * row_stride;
					for (int column = 0; column < CHUNK; column++) {
						const int sample = row_base + column * column_stride;
						const float *voxel = p_padded_colors + (size_t)sample * 4;
						if (colors_equal(voxel, TRANSPARENT_COLOR)) {
							continue;
						}
						const float *neighbor = p_padded_colors + (size_t)(sample + neighbor_step) * 4;
						if (!(neighbor[3] < 1.0f) || colors_equal(neighbor, voxel)) {
							continue;
						}
						int32_t id = p_padded_ids[sample];
						if (p_face_ids != nullptr) {
							int32_t coord[3];
							coord[axis] = layer;
							coord[column_axis] = column;
							coord[row_axis] = row;
							const int local_slot = coord[0] + CHUNK * (coord[1] + CHUNK * coord[2]);
							const int32_t override = p_face_ids[local_slot * 6 + (axis * 2 + side)];
							if (override > 0) {
								id = override;
							}
						}
						if (id < 0 || id >= p_material_count) {
							return false;
						}
						int32_t canonical = canonical_by_id[(size_t)id];
						if (canonical < 0) {
							MaterialKey key;
							std::memcpy(key.values, p_materials + (size_t)id * STRIDE, sizeof(key.values));
							const std::unordered_map<MaterialKey, int32_t, MaterialKeyHash, MaterialKeyEqual>::iterator found = material_ids.find(key);
							if (found == material_ids.end()) {
								canonical = (int32_t)materials.size();
								materials.push_back(key);
								material_ids.emplace(key, canonical);
							} else {
								canonical = found->second;
							}
							canonical_by_id[(size_t)id] = canonical;
						}
						const int32_t plane_index = axis * 64 + (sign > 0 ? 32 : 0) + layer;
						int32_t group_index = -1;
						std::unordered_map<int32_t, int32_t> &plane_groups = groups_by_plane[(size_t)plane_index];
						const std::unordered_map<int32_t, int32_t>::iterator found_group = plane_groups.find(canonical);
						if (found_group == plane_groups.end()) {
							group_index = (int32_t)groups.size();
							plane_groups.emplace(canonical, group_index);
							Group group;
							group.axis = axis;
							group.sign = sign;
							group.depth2 = 2 * layer + sign;
							group.patch = canonical;
							const int64_t key = plane_key(axis, sign, group.depth2);
							std::unordered_map<int64_t, int32_t>::iterator found_plane = plane_by_key.find(key);
							if (found_plane == plane_by_key.end()) {
								group.plane_slot = (int32_t)planes.size();
								planes.push_back(PlaneState());
								plane_by_key.emplace(key, group.plane_slot);
							} else {
								group.plane_slot = found_plane->second;
							}
							groups.push_back(std::move(group));
						} else {
							group_index = found_group->second;
						}
						groups[(size_t)group_index].cells.push_back({ column, row });
					}
				}
			}
		}
	}

	std::vector<std::vector<int32_t> > cell_pairs(groups.size());
	std::vector<uint64_t> occupancy;
	bool uses_planes = false;
	for (size_t index = 0; index < groups.size(); index++) {
		Group &group = groups[index];
		group.isolated = cells_isolated(group.cells, occupancy);
		if (group.isolated) {
			group.unit_loops = true;
			continue;
		}
		std::vector<int32_t> &pairs = cell_pairs[index];
		pairs.reserve(group.cells.size() * 2);
		for (size_t cell = 0; cell < group.cells.size(); cell++) {
			pairs.push_back(group.cells[cell].column);
			pairs.push_back(group.cells[cell].row);
		}
		if (!planar_loop_set(pairs.data(), (int64_t)group.cells.size(), group.loops)) {
			return false;
		}
		int32_t turns = 0;
		for (size_t loop_index = 0; loop_index < group.loops.size(); loop_index++) {
			const Loop &loop = group.loops[loop_index];
			if (loop.empty()) {
				continue;
			}
			Vec2 previous = loop[loop.size() - 1];
			for (size_t point = 0; point < loop.size(); point++) {
				const Vec2 current = loop[point];
				const Vec2 next = point + 1 < loop.size() ? loop[point + 1] : loop[0];
				const Vec2 incoming = { current.x - previous.x, current.y - previous.y };
				const Vec2 outgoing = { next.x - current.x, next.y - current.y };
				if (cross_f(incoming, outgoing) != 0.0f) {
					turns++;
				}
				previous = current;
			}
		}
		group.unit_loops = turns == (int32_t)group.cells.size() * 4;
		if (!group.unit_loops) {
			uses_planes = true;
		}
	}

	std::unordered_set<int64_t> position_set;
	if (uses_planes) {
		int32_t dbl[3] = { 0, 0, 0 };
		for (size_t index = 0; index < groups.size(); index++) {
			const Group &group = groups[index];
			if (group.isolated) {
				for (size_t cell = 0; cell < group.cells.size(); cell++) {
					const Cell &value = group.cells[cell];
					const float column = (float)value.column;
					const float row = (float)value.row;
					const Vec2 corners[4] = { { column, row }, { column + 1.0f, row }, { column + 1.0f, row + 1.0f }, { column, row + 1.0f } };
					for (int corner = 0; corner < 4; corner++) {
						if (!cell_turn_position(group, corners[corner], dbl)) {
							return false;
						}
						position_set.insert(position_key(dbl[0], dbl[1], dbl[2]));
					}
				}
				continue;
			}
			for (size_t loop_index = 0; loop_index < group.loops.size(); loop_index++) {
				const Loop &loop = group.loops[loop_index];
				if (loop.empty()) {
					continue;
				}
				Vec2 previous = loop[loop.size() - 1];
				for (size_t point = 0; point < loop.size(); point++) {
					const Vec2 current = loop[point];
					const Vec2 next = point + 1 < loop.size() ? loop[point + 1] : loop[0];
					const Vec2 incoming = { current.x - previous.x, current.y - previous.y };
					const Vec2 outgoing = { next.x - current.x, next.y - current.y };
					if (cross_f(incoming, outgoing) != 0.0f) {
						if (!cell_turn_position(group, current, dbl)) {
							return false;
						}
						position_set.insert(position_key(dbl[0], dbl[1], dbl[2]));
					}
					previous = current;
				}
			}
		}
		std::vector<int64_t> all(position_set.begin(), position_set.end());
		mark_positions(all, plane_by_key, planes);
	}

	std::vector<std::vector<int32_t> > protected_pairs;
	for (;;) {
		std::vector<int64_t> added;
		protected_pairs.assign(planes.size(), std::vector<int32_t>());
		if (uses_planes) {
			for (size_t plane_index = 0; plane_index < planes.size(); plane_index++) {
				std::vector<int32_t> &pairs = protected_pairs[plane_index];
				const std::unordered_set<int64_t> &cells = planes[plane_index].cells;
				pairs.reserve(cells.size() * 2);
				for (std::unordered_set<int64_t>::const_iterator cell = cells.begin(); cell != cells.end(); ++cell) {
					pairs.push_back((int32_t)(uint32_t)((uint64_t)*cell & 0xffffffffull));
					pairs.push_back((int32_t)(uint32_t)((uint64_t)*cell >> 32));
				}
			}
		}
		for (size_t index = 0; index < groups.size(); index++) {
			Group &group = groups[index];
			if (group.isolated) {
				continue;
			}
			const std::vector<int32_t> &pairs = protected_pairs[(size_t)group.plane_slot];
			std::vector<RegionPolygon> polygons;
			if (!region_polygons_for(
						cell_pairs[index].data(),
						(int64_t)group.cells.size(),
						pairs.empty() ? nullptr : pairs.data(),
						(int64_t)(pairs.size() / 2),
						group.loops,
						group.unit_loops,
						p_triangulate,
						polygons)) {
				return false;
			}
			if (polygons.empty()) {
				return false;
			}
			group.polygons = std::move(polygons);
			if (group.unit_loops) {
				continue;
			}
			for (size_t polygon_index = 0; polygon_index < group.polygons.size(); polygon_index++) {
				const RegionPolygon &polygon = group.polygons[polygon_index];
				for (size_t point = 0; point < polygon.points.size(); point++) {
					int32_t dbl[3] = { 0, 0, 0 };
					if (!cell_turn_position(group, polygon.points[point], dbl)) {
						return false;
					}
					const int64_t key = position_key(dbl[0], dbl[1], dbl[2]);
					if (position_set.insert(key).second) {
						added.push_back(key);
					}
				}
			}
		}
		if (added.empty()) {
			break;
		}
		mark_positions(added, plane_by_key, planes);
	}

	r_out.groups.reserve(groups.size());
	r_out.patch_materials.resize(materials.size() * (size_t)STRIDE);
	for (size_t index = 0; index < materials.size(); index++) {
		std::memcpy(r_out.patch_materials.data() + index * (size_t)STRIDE, materials[index].values, sizeof(float) * (size_t)STRIDE);
	}
	int64_t polygon_total = 0;
	for (size_t index = 0; index < groups.size(); index++) {
		polygon_total += groups[index].isolated ? (int64_t)groups[index].cells.size() : (int64_t)groups[index].polygons.size();
	}
	r_out.polygons.reserve((size_t)polygon_total);
	r_out.points.reserve((size_t)polygon_total * 8);
	r_out.indices.reserve((size_t)polygon_total * 6);
	for (size_t index = 0; index < groups.size(); index++) {
		const Group &group = groups[index];
		SurfaceGroupRecord record;
		record.axis = group.axis;
		record.sign = group.sign;
		record.depth2 = group.depth2;
		record.patch = group.patch;
		const int32_t group_index = (int32_t)r_out.groups.size();
		r_out.groups.push_back(record);
		if (group.isolated) {
			for (size_t cell = 0; cell < group.cells.size(); cell++) {
				append_unit_square(group.cells[cell], r_out, group_index);
			}
			continue;
		}
		for (size_t polygon_index = 0; polygon_index < group.polygons.size(); polygon_index++) {
			const RegionPolygon &polygon = group.polygons[polygon_index];
			SurfacePolygonRecord polygon_record;
			polygon_record.group = group_index;
			polygon_record.point_offset = (int32_t)(r_out.points.size() / 2);
			polygon_record.point_count = (int32_t)polygon.points.size();
			polygon_record.index_offset = (int32_t)r_out.indices.size();
			polygon_record.index_count = (int32_t)polygon.indices.size();
			for (size_t point = 0; point < polygon.points.size(); point++) {
				r_out.points.push_back(polygon.points[point].x);
				r_out.points.push_back(polygon.points[point].y);
			}
			for (size_t value = 0; value < polygon.indices.size(); value++) {
				r_out.indices.push_back(polygon.indices[value]);
			}
			r_out.polygons.push_back(polygon_record);
		}
	}
	return true;
}

} // namespace lve

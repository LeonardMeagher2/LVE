#include "lve_native.h"

#include "core/change_set.h"
#include "core/expand.h"
#include "core/finish.h"
#include "core/gif.h"
#include "core/greedy.h"
#include "core/marching.h"
#include "core/outline.h"
#include "core/pick.h"
#include "core/planar.h"
#include "core/region.h"
#include "core/simplify.h"
#include "core/snapshot.h"
#include "core/spray.h"
#include "core/surface.h"
#include "core/terrain.h"

#include <godot_cpp/classes/geometry2d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <cstring>
#include <vector>

using namespace godot;

constexpr int LVE_NATIVE_VERSION = 19;

void LVENative::_bind_methods() {
	ClassDB::bind_method(D_METHOD("native_version"), &LVENative::native_version);
	ClassDB::bind_method(D_METHOD("count_values", "values"), &LVENative::count_values);
	ClassDB::bind_method(D_METHOD("build_greedy", "padded_colors", "padded_ids", "materials", "occupied_planes", "smooth_normals"), &LVENative::build_greedy);
	ClassDB::bind_method(D_METHOD("build_snapshot", "offsets", "grids", "sparse_slots", "sparse_values", "materials", "origin_chunk", "slice_axis", "slice_index", "slice_count", "count_reads"), &LVENative::build_snapshot);
	ClassDB::bind_method(D_METHOD("finish_surface", "groups", "polygons", "points", "indices", "corner_ids", "corner_mode"), &LVENative::finish_surface);
	ClassDB::bind_method(D_METHOD("assign_uvs", "patch_ids", "patch_data", "atlas_width", "atlas_height"), &LVENative::assign_uvs);
	ClassDB::bind_method(D_METHOD("planar_loops", "points"), &LVENative::planar_loops);
	ClassDB::bind_method(D_METHOD("region_polygons", "cells", "protected_points", "prepared_points", "prepared_counts", "prepared_units"), &LVENative::region_polygons);
	ClassDB::bind_method(D_METHOD("build_surface", "padded_colors", "padded_ids", "materials", "occupied_planes", "smooth_normals"), &LVENative::build_surface);
	ClassDB::bind_method(D_METHOD("build_marching", "occupancy", "material_ids", "materials", "present", "occupied", "smooth_normals", "merge_coplanar", "dissolve_limited", "dissolve_link_limit", "skip_normals", "collect_dissolve_edges"), &LVENative::build_marching);
	ClassDB::bind_method(D_METHOD("build_outline", "locations", "grids", "cancel"), &LVENative::build_outline);
	ClassDB::bind_method(D_METHOD("ray_voxel", "origin", "direction", "bounds", "locations", "grids", "sparse_slots", "sparse_values", "slice_axis", "slice_first", "slice_count"), &LVENative::ray_voxel);
	ClassDB::bind_method(D_METHOD("search_region", "locations", "grids", "sparse_slots", "sparse_values", "materials", "seed", "target", "connected", "slice_axis", "slice_first", "slice_count", "mask", "cancel"), &LVENative::search_region);
	ClassDB::bind_method(D_METHOD("spray_candidates", "center", "size", "min_chunk", "max_chunk", "row_masks", "selection_masks", "use_selection", "cancel"), &LVENative::spray_candidates);
	ClassDB::bind_method(D_METHOD("terrain_surface_along", "locations", "grids", "sparse_slots", "sparse_values", "point", "normal", "direction", "depth"), &LVENative::terrain_surface_along);
	ClassDB::bind_method(D_METHOD("terrain_surface_batch", "locations", "grids", "sparse_slots", "sparse_values", "points", "normal", "direction", "depth"), &LVENative::terrain_surface_batch);
	ClassDB::bind_method(D_METHOD("terrain_smooth_fields", "offsets", "weights", "bases", "selection", "slice_axis", "slice_index", "slice_count", "bounded_axes", "bounds_min", "bounds_max", "cancel"), &LVENative::terrain_smooth_fields);
	ClassDB::bind_method(D_METHOD("terrain_sample_map", "locations", "grids", "sparse_slots", "sparse_values", "center_point", "base_tangent_u", "base_tangent_v", "field_centers", "field_origins", "field_normals", "field_tangent_u", "field_tangent_v", "field_directions", "field_masks", "disk_u", "disk_v", "disk_weights", "known_anchors", "known_surfaces", "known_keys", "known_key_surfaces", "base_keys", "base_values", "none_cell", "origin_twice", "floor_axis", "floor_cell", "depth", "cancel"), &LVENative::terrain_sample_map);
	ClassDB::bind_method(D_METHOD("terrain_collect_steps", "anchors", "surfaces", "points", "normals", "planes", "seeds", "weights", "group_by_column", "strength", "none_cell"), &LVENative::terrain_collect_steps);
	ClassDB::bind_method(D_METHOD("terrain_build_steps", "locations", "grids", "sparse_slots", "sparse_values", "anchors", "surfaces", "seeds", "normals", "steps", "selection", "slice_axis", "slice_index", "slice_count", "bounded_axes", "bounds_min", "bounds_max", "add", "none_cell", "cancel"), &LVENative::terrain_build_steps);
	ClassDB::bind_method(D_METHOD("apply_change_set", "grid", "sparse_slots", "sparse_values", "materials", "occupied", "shared", "bounds_min", "bounds_max", "bounds_dirty", "incoming_slots", "incoming_ids", "set_materials", "uniform_material"), &LVENative::apply_change_set);
	ClassDB::bind_method(D_METHOD("expand_offsets", "offsets", "centers", "offset_ids", "uniform_id", "materials", "existing_only", "locations", "grids", "sparse_slots", "sparse_values", "cancel"), &LVENative::expand_offsets);
	ClassDB::bind_method(D_METHOD("dissolve_surface", "positions", "normals", "colors", "materials", "indices", "link_limit", "crease_cosine", "normal_cosine"), &LVENative::dissolve_surface);
	ClassDB::bind_method(D_METHOD("merge_planar_regions", "positions", "normals", "colors", "materials", "indices", "cosine", "plane_limit"), &LVENative::merge_planar_regions);
	ClassDB::bind_method(D_METHOD("dissolve_collinear", "positions", "normals", "colors", "materials", "indices", "iterations", "crease_cosine"), &LVENative::dissolve_collinear);
	ClassDB::bind_method(D_METHOD("dissolve_coplanar", "positions", "normals", "colors", "materials", "indices", "cosine", "iterations"), &LVENative::dissolve_coplanar);
	ClassDB::bind_method(D_METHOD("gif_lzw_encode", "indices", "min_code_size"), &LVENative::gif_lzw_encode);
	ClassDB::bind_method(D_METHOD("gif_index_image", "rgba", "width", "height", "palette", "alpha_threshold"), &LVENative::gif_index_image);
}

int LVENative::native_version() const {
	return LVE_NATIVE_VERSION;
}

int LVENative::count_values(const PackedInt32Array &p_values) const {
	const int32_t *values = p_values.ptr();
	const int64_t size = p_values.size();
	int64_t total = 0;
	for (int64_t index = 0; index < size; index++) {
		total += values[index];
	}
	return static_cast<int>(total & 0x7fffffff);
}

Array LVENative::build_greedy(const PackedColorArray &p_padded_colors, const PackedInt32Array &p_padded_ids, const PackedFloat32Array &p_materials, const PackedInt32Array &p_occupied_planes, bool p_smooth_normals) const {
	static_assert(sizeof(Color) == 4 * sizeof(float), "A Color must hold four floats.");
	static_assert(sizeof(Vector3) == 3 * sizeof(float), "A Vector3 must hold three floats.");

	Array result;

	const int64_t padded_cells = (int64_t)lve::VOXEL_CHUNK_SIZE + 2;
	const int64_t expected_cells = padded_cells * padded_cells * padded_cells;
	if (p_padded_colors.size() != expected_cells ||
			p_padded_ids.size() != expected_cells ||
			p_occupied_planes.size() != 3 ||
			p_materials.size() < lve::VOXEL_MATERIAL_STRIDE * 2) {
		return result;
	}

	lve::MeshData mesh;
	static const float transparent_color[4] = { 1.0f, 1.0f, 1.0f, 0.0f };
	lve::build_greedy(
			reinterpret_cast<const float *>(p_padded_colors.ptr()),
			p_padded_ids.ptr(),
			p_occupied_planes.ptr(),
			p_materials.ptr(),
			transparent_color,
			lve::VOXEL_MATERIAL_STRIDE,
			(int)(p_materials.size() / lve::VOXEL_MATERIAL_STRIDE),
			p_smooth_normals,
			mesh);

	const int vertex_count = (int)(mesh.positions.size() / 3);
	PackedVector3Array positions;
	positions.resize(vertex_count);
	Vector3 *position_values = positions.ptrw();
	PackedVector3Array normals;
	normals.resize(vertex_count);
	Vector3 *normal_values = normals.ptrw();
	PackedColorArray colors;
	colors.resize(vertex_count);
	Color *color_values = colors.ptrw();
	for (int index = 0; index < vertex_count; index++) {
		position_values[index] = Vector3(mesh.positions[index * 3], mesh.positions[index * 3 + 1], mesh.positions[index * 3 + 2]);
		normal_values[index] = Vector3(mesh.normals[index * 3], mesh.normals[index * 3 + 1], mesh.normals[index * 3 + 2]);
		color_values[index] = Color(mesh.colors[index * 4], mesh.colors[index * 4 + 1], mesh.colors[index * 4 + 2], mesh.colors[index * 4 + 3]);
	}

	PackedInt32Array indices;
	indices.resize((int64_t)mesh.indices.size());
	if (!mesh.indices.empty()) {
		std::memcpy(indices.ptrw(), mesh.indices.data(), mesh.indices.size() * sizeof(int32_t));
	}

	result.append(positions);
	result.append(normals);
	result.append(colors);
	result.append(indices);
	return result;
}

Array LVENative::build_snapshot(const PackedInt32Array &p_offsets, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Array &p_materials, const Vector3i &p_origin_chunk, int p_slice_axis, int p_slice_index, int p_slice_count, bool p_count_reads) const {
	Array result;
	if (p_offsets.size() % 3 != 0) {
		return result;
	}
	const int neighbor_count = (int)(p_offsets.size() / 3);
	if (p_grids.size() != neighbor_count ||
			p_sparse_slots.size() != neighbor_count ||
			p_sparse_values.size() != neighbor_count ||
			p_materials.size() != neighbor_count) {
		return result;
	}

	std::vector<PackedInt32Array> grids;
	std::vector<PackedInt32Array> slots;
	std::vector<PackedInt32Array> values;
	std::vector<PackedFloat32Array> materials;
	grids.reserve(neighbor_count);
	slots.reserve(neighbor_count);
	values.reserve(neighbor_count);
	materials.reserve(neighbor_count);
	for (int index = 0; index < neighbor_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		const Variant &materials_variant = p_materials[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				materials_variant.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
			return result;
		}
		grids.push_back(grid_variant);
		slots.push_back(slots_variant);
		values.push_back(values_variant);
		materials.push_back(materials_variant);
	}

	std::vector<lve::ChunkView> views((size_t)neighbor_count);
	for (int index = 0; index < neighbor_count; index++) {
		lve::ChunkView &view = views[index];
		if (materials[index].size() == 0) {
			continue;
		}
		view.present = true;
		view.grid = grids[index].size() > 0 ? grids[index].ptr() : nullptr;
		view.grid_size = grids[index].size();
		if (view.grid == nullptr) {
			view.sparse_slots = slots[index].ptr();
			view.sparse_values = values[index].ptr();
			view.sparse_size = slots[index].size() < values[index].size() ? slots[index].size() : values[index].size();
		}
		view.materials = materials[index].ptr();
		view.materials_size = materials[index].size();
	}

	const int32_t origin_chunk[3] = { p_origin_chunk.x, p_origin_chunk.y, p_origin_chunk.z };
	lve::SnapshotResult snapshot;
	lve::build_snapshot(p_offsets.ptr(), neighbor_count, views.data(), origin_chunk, p_slice_axis, p_slice_index, p_slice_count, snapshot);

	const int64_t padded_cells = (int64_t)lve::VOXEL_CHUNK_SIZE + 2;
	const int64_t cell_count = padded_cells * padded_cells * padded_cells;
	PackedColorArray colors;
	colors.resize(cell_count);
	Color *color_values = colors.ptrw();
	for (int64_t cell = 0; cell < cell_count; cell++) {
		color_values[cell] = Color(snapshot.colors[cell * 4], snapshot.colors[cell * 4 + 1], snapshot.colors[cell * 4 + 2], snapshot.colors[cell * 4 + 3]);
	}

	PackedInt32Array ids;
	ids.resize(cell_count);
	if (!snapshot.ids.empty()) {
		std::memcpy(ids.ptrw(), snapshot.ids.data(), snapshot.ids.size() * sizeof(int32_t));
	}

	PackedFloat32Array material_table;
	material_table.resize((int64_t)snapshot.materials.size());
	if (!snapshot.materials.empty()) {
		std::memcpy(material_table.ptrw(), snapshot.materials.data(), snapshot.materials.size() * sizeof(float));
	}

	PackedInt32Array occupied_planes;
	occupied_planes.resize(3);
	int32_t *plane_values = occupied_planes.ptrw();
	plane_values[0] = snapshot.occupied_planes[0];
	plane_values[1] = snapshot.occupied_planes[1];
	plane_values[2] = snapshot.occupied_planes[2];

	PackedInt32Array reads;
	reads.resize(3);
	int32_t *read_values = reads.ptrw();
	read_values[0] = (int32_t)snapshot.chunks_read;
	read_values[1] = (int32_t)snapshot.cells_read;
	read_values[2] = (int32_t)snapshot.decodes;

	result.append(colors);
	result.append(ids);
	result.append(material_table);
	result.append(occupied_planes);
	result.append(reads);
	return result;
}

Array LVENative::finish_surface(const PackedInt32Array &p_groups, const PackedInt32Array &p_polygons, const PackedVector2Array &p_points, const PackedInt32Array &p_indices, const PackedInt32Array &p_corner_ids, bool p_corner_mode) const {
	static_assert(sizeof(Vector2) == 2 * sizeof(float), "A Vector2 must hold two floats.");

	Array result;
	if (p_groups.size() % 4 != 0 || p_polygons.size() % 5 != 0) {
		return result;
	}
	const int group_count = (int)(p_groups.size() / 4);
	const int polygon_count = (int)(p_polygons.size() / 5);
	const int64_t point_count = p_points.size();
	const int64_t index_count = p_indices.size();

	const int64_t padded_cells = (int64_t)lve::VOXEL_CHUNK_SIZE + 2;
	const int64_t expected_cells = padded_cells * padded_cells * padded_cells;
	if (p_corner_mode && p_corner_ids.size() != expected_cells) {
		return result;
	}

	std::vector<lve::FinishGroup> groups((size_t)group_count);
	const int32_t *group_values = p_groups.ptr();
	for (int index = 0; index < group_count; index++) {
		lve::FinishGroup &group = groups[index];
		group.axis = group_values[index * 4];
		group.sign = group_values[index * 4 + 1];
		group.depth2 = group_values[index * 4 + 2];
		group.patch = group_values[index * 4 + 3];
		if (group.axis < 0 || group.axis > 2) {
			return result;
		}
	}

	std::vector<lve::FinishPolygon> polygons((size_t)polygon_count);
	const int32_t *polygon_values = p_polygons.ptr();
	for (int index = 0; index < polygon_count; index++) {
		lve::FinishPolygon &polygon = polygons[index];
		polygon.group = polygon_values[index * 5];
		polygon.point_offset = polygon_values[index * 5 + 1];
		polygon.point_count = polygon_values[index * 5 + 2];
		polygon.index_offset = polygon_values[index * 5 + 3];
		polygon.index_count = polygon_values[index * 5 + 4];
		if (polygon.group < 0 || polygon.group >= group_count ||
				polygon.point_offset < 0 || polygon.point_count < 0 ||
				(int64_t)polygon.point_offset + polygon.point_count > point_count ||
				polygon.index_offset < 0 || polygon.index_count < 0 ||
				(int64_t)polygon.index_offset + polygon.index_count > index_count) {
			return result;
		}
	}

	lve::MeshData mesh;
	lve::finish_surface(
			groups.data(),
			group_count,
			polygons.data(),
			polygon_count,
			reinterpret_cast<const float *>(p_points.ptr()),
			p_indices.ptr(),
			(int)index_count,
			p_corner_mode ? p_corner_ids.ptr() : nullptr,
			p_corner_mode,
			mesh);

	const int vertex_count = (int)(mesh.positions.size() / 3);
	PackedVector3Array positions;
	positions.resize(vertex_count);
	Vector3 *position_values = positions.ptrw();
	PackedVector3Array normals;
	normals.resize(vertex_count);
	Vector3 *normal_values = normals.ptrw();
	for (int index = 0; index < vertex_count; index++) {
		position_values[index] = Vector3(mesh.positions[index * 3], mesh.positions[index * 3 + 1], mesh.positions[index * 3 + 2]);
		normal_values[index] = Vector3(mesh.normals[index * 3], mesh.normals[index * 3 + 1], mesh.normals[index * 3 + 2]);
	}

	PackedInt32Array indices;
	indices.resize((int64_t)mesh.indices.size());
	if (!mesh.indices.empty()) {
		std::memcpy(indices.ptrw(), mesh.indices.data(), mesh.indices.size() * sizeof(int32_t));
	}

	PackedInt32Array patch_ids;
	patch_ids.resize((int64_t)mesh.patch_ids.size());
	if (!mesh.patch_ids.empty()) {
		std::memcpy(patch_ids.ptrw(), mesh.patch_ids.data(), mesh.patch_ids.size() * sizeof(int32_t));
	}

	result.append(positions);
	result.append(normals);
	result.append(indices);
	result.append(patch_ids);
	return result;
}

PackedVector2Array LVENative::assign_uvs(const PackedInt32Array &p_patch_ids, const PackedInt32Array &p_patch_data, int p_atlas_width, int p_atlas_height) const {
	static_assert(sizeof(Vector2) == 2 * sizeof(float), "A Vector2 must hold two floats.");

	PackedVector2Array uvs;
	if (p_patch_data.size() % 4 != 0 || p_atlas_width <= 0 || p_atlas_height <= 0) {
		return uvs;
	}
	const int patch_count = (int)(p_patch_data.size() / 4);
	uvs.resize(p_patch_ids.size());
	lve::assign_uvs(
			p_patch_ids.ptr(),
			p_patch_ids.size(),
			p_patch_data.ptr(),
			patch_count,
			(float)p_atlas_width,
			(float)p_atlas_height,
			reinterpret_cast<float *>(uvs.ptrw()));
	return uvs;
}

Array LVENative::planar_loops(const PackedInt32Array &p_points) const {
	static_assert(sizeof(Vector2) == 2 * sizeof(float), "A Vector2 must hold two floats.");

	Array result;
	if (p_points.size() % 2 != 0) {
		return result;
	}
	lve::PlanarLoops loops;
	if (!lve::planar_loops(p_points.ptr(), p_points.size() / 2, loops)) {
		return result;
	}
	if (loops.points.size() % 2 != 0) {
		return result;
	}
	const int64_t point_count = (int64_t)loops.points.size() / 2;
	int64_t counted = 0;
	for (size_t index = 0; index < loops.counts.size(); index++) {
		if (loops.counts[index] <= 0) {
			return result;
		}
		counted += loops.counts[index];
	}
	if (counted != point_count) {
		return result;
	}

	PackedVector2Array points;
	points.resize(point_count);
	Vector2 *point_values = points.ptrw();
	for (int64_t index = 0; index < point_count; index++) {
		point_values[index] = Vector2((float)loops.points[(size_t)index * 2], (float)loops.points[(size_t)index * 2 + 1]);
	}

	PackedInt32Array counts;
	counts.resize((int64_t)loops.counts.size());
	if (!loops.counts.empty()) {
		std::memcpy(counts.ptrw(), loops.counts.data(), loops.counts.size() * sizeof(int32_t));
	}

	result.append(points);
	result.append(counts);
	return result;
}

namespace {

void triangulate_polygon_engine(const lve::Vec2 *p_points, int32_t p_point_count, std::vector<int32_t> &r_indices) {
	r_indices.clear();
	if (p_point_count <= 0 || p_points == nullptr) {
		return;
	}
	PackedVector2Array polygon;
	polygon.resize(p_point_count);
	Vector2 *values = polygon.ptrw();
	for (int32_t index = 0; index < p_point_count; index++) {
		values[index] = Vector2(p_points[index].x, p_points[index].y);
	}
	const PackedInt32Array source = Geometry2D::get_singleton()->triangulate_polygon(polygon);
	const int64_t count = source.size();
	if (count <= 0) {
		return;
	}
	const int32_t *source_values = source.ptr();
	r_indices.assign(source_values, source_values + count);
}

} // namespace

Array LVENative::region_polygons(const PackedInt32Array &p_cells, const PackedInt32Array &p_protected, const PackedVector2Array &p_prepared_points, const PackedInt32Array &p_prepared_counts, bool p_prepared_units) const {
	static_assert(sizeof(Vector2) == 2 * sizeof(float), "A Vector2 must hold two floats.");

	Array result;
	if (p_cells.size() % 2 != 0 || p_protected.size() % 2 != 0) {
		return result;
	}

	std::vector<lve::RegionPolygon> polygons;
	const bool built = lve::region_polygons(
			p_cells.size() > 0 ? p_cells.ptr() : nullptr,
			p_cells.size() / 2,
			p_protected.size() > 0 ? p_protected.ptr() : nullptr,
			p_protected.size() / 2,
			p_prepared_points.size() > 0 ? reinterpret_cast<const float *>(p_prepared_points.ptr()) : nullptr,
			p_prepared_points.size(),
			p_prepared_counts.size() > 0 ? p_prepared_counts.ptr() : nullptr,
			p_prepared_counts.size(),
			p_prepared_units,
			&triangulate_polygon_engine,
			polygons);
	if (!built) {
		return result;
	}

	int64_t total_points = 0;
	int64_t total_indices = 0;
	for (size_t index = 0; index < polygons.size(); index++) {
		total_points += (int64_t)polygons[index].points.size();
		total_indices += (int64_t)polygons[index].indices.size();
	}

	const int64_t polygon_count = (int64_t)polygons.size();
	PackedVector2Array points;
	points.resize(total_points);
	PackedInt32Array indices;
	indices.resize(total_indices);
	PackedInt32Array point_offsets;
	point_offsets.resize(polygon_count);
	PackedInt32Array point_counts;
	point_counts.resize(polygon_count);
	PackedInt32Array index_offsets;
	index_offsets.resize(polygon_count);
	PackedInt32Array index_counts;
	index_counts.resize(polygon_count);

	Vector2 *point_values = total_points > 0 ? points.ptrw() : nullptr;
	int32_t *index_values = total_indices > 0 ? indices.ptrw() : nullptr;
	int32_t *point_offset_values = polygon_count > 0 ? point_offsets.ptrw() : nullptr;
	int32_t *point_count_values = polygon_count > 0 ? point_counts.ptrw() : nullptr;
	int32_t *index_offset_values = polygon_count > 0 ? index_offsets.ptrw() : nullptr;
	int32_t *index_count_values = polygon_count > 0 ? index_counts.ptrw() : nullptr;

	int64_t point_cursor = 0;
	int64_t index_cursor = 0;
	for (size_t index = 0; index < polygons.size(); index++) {
		const lve::RegionPolygon &polygon = polygons[index];
		point_offset_values[index] = (int32_t)point_cursor;
		point_count_values[index] = (int32_t)polygon.points.size();
		index_offset_values[index] = (int32_t)index_cursor;
		index_count_values[index] = (int32_t)polygon.indices.size();
		for (size_t point = 0; point < polygon.points.size(); point++) {
			point_values[point_cursor] = Vector2(polygon.points[point].x, polygon.points[point].y);
			point_cursor++;
		}
		for (size_t value = 0; value < polygon.indices.size(); value++) {
			index_values[index_cursor] = polygon.indices[value];
			index_cursor++;
		}
	}

	result.append(points);
	result.append(indices);
	result.append(point_offsets);
	result.append(point_counts);
	result.append(index_offsets);
	result.append(index_counts);
	return result;
}

Array LVENative::build_marching(const PackedByteArray &p_occupancy, const PackedInt32Array &p_material_ids, const PackedFloat32Array &p_materials, const PackedByteArray &p_present, int p_occupied, bool p_smooth_normals, bool p_merge_coplanar, bool p_dissolve_limited, int p_dissolve_link_limit, bool p_skip_normals, bool p_collect_dissolve_edges) const {
	Array result;
	if (p_occupancy.size() != lve::MARCH_SAMPLE_CELLS ||
			p_material_ids.size() != lve::MARCH_SAMPLE_CELLS ||
			p_present.size() != lve::MARCH_PRESENT_COUNT ||
			p_materials.size() == 0 ||
			p_materials.size() % lve::VOXEL_MATERIAL_STRIDE != 0 ||
			p_occupied <= 0 ||
			p_occupied >= lve::MARCH_SAMPLE_CELLS ||
			p_dissolve_link_limit < 3) {
		return result;
	}

	lve::MarchingOutput output;
	lve::build_marching(
			p_occupancy.ptr(),
			p_material_ids.ptr(),
			p_materials.ptr(),
			lve::VOXEL_MATERIAL_STRIDE,
			(int)(p_materials.size() / lve::VOXEL_MATERIAL_STRIDE),
			p_present.ptr(),
			p_smooth_normals,
			p_merge_coplanar,
			p_dissolve_limited,
			p_dissolve_link_limit,
			p_skip_normals,
			p_collect_dissolve_edges,
			output);

	const int vertex_count = (int)(output.positions.size() / 3);
	PackedVector3Array positions;
	positions.resize(vertex_count);
	Vector3 *position_values = positions.ptrw();
	PackedVector3Array normals;
	normals.resize(vertex_count);
	Vector3 *normal_values = normals.ptrw();
	PackedColorArray colors;
	colors.resize(vertex_count);
	Color *color_values = colors.ptrw();
	for (int index = 0; index < vertex_count; index++) {
		position_values[index] = Vector3(output.positions[index * 3], output.positions[index * 3 + 1], output.positions[index * 3 + 2]);
		normal_values[index] = Vector3(output.normals[index * 3], output.normals[index * 3 + 1], output.normals[index * 3 + 2]);
		color_values[index] = Color(output.colors[index * 4], output.colors[index * 4 + 1], output.colors[index * 4 + 2], output.colors[index * 4 + 3]);
	}

	PackedInt32Array indices;
	indices.resize((int64_t)output.indices.size());
	if (!output.indices.empty()) {
		std::memcpy(indices.ptrw(), output.indices.data(), output.indices.size() * sizeof(int32_t));
	}

	PackedInt32Array vertex_materials;
	vertex_materials.resize((int64_t)output.vertex_materials.size());
	if (!output.vertex_materials.empty()) {
		std::memcpy(vertex_materials.ptrw(), output.vertex_materials.data(), output.vertex_materials.size() * sizeof(int32_t));
	}

	PackedFloat32Array material_table;
	material_table.resize((int64_t)output.material_table.size());
	if (!output.material_table.empty()) {
		std::memcpy(material_table.ptrw(), output.material_table.data(), output.material_table.size() * sizeof(float));
	}

	result.append(1);
	result.append(positions);
	result.append(normals);
	result.append(colors);
	result.append(indices);
	PackedInt64Array dissolve_edges;
	dissolve_edges.resize((int64_t)output.dissolve_edges.size());
	if (!output.dissolve_edges.empty()) {
		std::memcpy(dissolve_edges.ptrw(), output.dissolve_edges.data(), output.dissolve_edges.size() * sizeof(int64_t));
	}

	result.append(vertex_materials);
	result.append(material_table);
	result.append(dissolve_edges);
	return result;
}

namespace {

constexpr int64_t OUTLINE_MASK_SIZE = 16 * 16;
constexpr int64_t PICK_GRID_CELLS = 16 * 16 * 16;

bool outline_cancel(void *p_user) {
	const Callable *cancel = static_cast<const Callable *>(p_user);
	if (cancel == nullptr || !cancel->is_valid()) {
		return false;
	}
	const Variant value = cancel->call(0);
	return !(bool)value;
}

} // namespace

Array LVENative::build_outline(const PackedInt32Array &p_locations, const Array &p_grids, const Callable &p_cancel) const {
	Array result;
	if (p_locations.size() % 3 != 0) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != (int64_t)chunk_count * 3) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count * 3);
	for (int index = 0; index < chunk_count * 3; index++) {
		const Variant &grid_variant = p_grids[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		if (grid_values[index].size() != OUTLINE_MASK_SIZE) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::OutlineChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::OutlineChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		for (int axis = 0; axis < 3; axis++) {
			chunk.grids[axis] = grid_values[(size_t)index * 3 + axis].ptr();
		}
	}

	std::vector<float> positions;
	const bool completed = lve::build_outline(chunks.data(), chunk_count, outline_cancel, (void *)&p_cancel, positions);
	PackedVector3Array vertices;
	vertices.resize((int64_t)positions.size() / 3);
	if (!positions.empty()) {
		Vector3 *values = vertices.ptrw();
		for (size_t index = 0; index < positions.size() / 3; index++) {
			values[index] = Vector3(positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2]);
		}
	}
	result.append(completed ? 1 : 0);
	result.append(vertices);
	return result;
}

Array LVENative::ray_voxel(const Vector3 &p_origin, const Vector3 &p_direction, const AABB &p_bounds, const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, int p_slice_axis, int p_slice_first, int p_slice_count) const {
	Array result;
	if (p_locations.size() % 3 != 0) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count || p_sparse_slots.size() != chunk_count || p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != PICK_GRID_CELLS) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::PickChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::PickChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size() < sparse_values[index].size() ? slot_values[index].size() : sparse_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	const Vector3 bounds_end = p_bounds.get_end();
	const float origin_values[3] = { p_origin.x, p_origin.y, p_origin.z };
	const float direction_values[3] = { p_direction.x, p_direction.y, p_direction.z };
	const float position_values[3] = { p_bounds.position.x, p_bounds.position.y, p_bounds.position.z };
	const float end_values[3] = { bounds_end.x, bounds_end.y, bounds_end.z };

	lve::PickHit hit;
	lve::ray_voxel(origin_values, direction_values, position_values, end_values, chunks.data(), chunk_count, p_slice_axis, p_slice_first, p_slice_count, hit);

	result.append(hit.hit);
	result.append(Vector3i(hit.cell[0], hit.cell[1], hit.cell[2]));
	result.append(Vector3i(hit.entry[0], hit.entry[1], hit.entry[2]));
	return result;
}

namespace {

bool region_cancel(void *p_user, int64_t p_completed) {
	const Callable *cancel = static_cast<const Callable *>(p_user);
	if (cancel == nullptr || !cancel->is_valid()) {
		return true;
	}
	const Variant value = cancel->call(p_completed);
	return (bool)value;
}

} // namespace

Array LVENative::search_region(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Array &p_materials, const Vector3i &p_seed, const PackedFloat32Array &p_target, bool p_connected, int p_slice_axis, int p_slice_first, int p_slice_count, const PackedInt32Array &p_mask, const Callable &p_cancel) const {
	Array result;
	if (p_locations.size() % 3 != 0 ||
			p_target.size() != lve::REGION_MATERIAL_STRIDE ||
			p_mask.size() % 3 != 0) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count ||
			p_sparse_slots.size() != chunk_count ||
			p_sparse_values.size() != chunk_count ||
			p_materials.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	std::vector<PackedFloat32Array> material_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		const Variant &materials_variant = p_materials[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				materials_variant.get_type() != Variant::PACKED_FLOAT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		material_values[index] = materials_variant;
		if (grid_values[index].size() != 0 && grid_values[index].size() != lve::REGION_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
		if (material_values[index].size() % lve::REGION_MATERIAL_STRIDE != 0) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::RegionChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::RegionChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
		chunk.materials = material_values[index].size() > 0 ? material_values[index].ptr() : nullptr;
		chunk.materials_size = material_values[index].size();
	}

	const int32_t seed[3] = { p_seed.x, p_seed.y, p_seed.z };
	std::vector<int32_t> cells;
	bool done = false;
	const bool built = lve::search_region(
			chunks.data(),
			chunk_count,
			seed,
			p_target.ptr(),
			p_connected,
			p_slice_axis,
			p_slice_first,
			p_slice_count,
			p_mask.size() > 0 ? p_mask.ptr() : nullptr,
			p_mask.size(),
			p_cancel.is_valid() ? region_cancel : nullptr,
			(void *)&p_cancel,
			cells,
			done);
	if (!built) {
		return result;
	}

	PackedInt32Array cell_values;
	cell_values.resize((int64_t)cells.size());
	if (!cells.empty()) {
		std::memcpy(cell_values.ptrw(), cells.data(), cells.size() * sizeof(int32_t));
	}
	result.append(done ? 1 : 0);
	result.append(cell_values);
	return result;
}

namespace {

bool spray_cancel(void *p_user, int64_t p_completed) {
	const Callable *cancel = static_cast<const Callable *>(p_user);
	if (cancel == nullptr || !cancel->is_valid()) {
		return true;
	}
	const Variant value = cancel->call(p_completed);
	return (bool)value;
}

} // namespace

Array LVENative::spray_candidates(const Vector3i &p_center, int p_size, const Vector3i &p_min_chunk, const Vector3i &p_max_chunk, const Array &p_row_masks, const Array &p_selection_masks, bool p_use_selection, const Callable &p_cancel) const {
	Array result;
	if (p_size < 1 || p_size > 64 || p_row_masks.size() != p_selection_masks.size()) {
		return result;
	}
	const int64_t nx = (int64_t)p_max_chunk.x - p_min_chunk.x + 1;
	const int64_t ny = (int64_t)p_max_chunk.y - p_min_chunk.y + 1;
	const int64_t nz = (int64_t)p_max_chunk.z - p_min_chunk.z + 1;
	if (nx <= 0 || ny <= 0 || nz <= 0) {
		return result;
	}
	const int64_t chunk_count = nx * ny * nz;
	if (p_row_masks.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> row_values((size_t)chunk_count);
	std::vector<PackedInt32Array> selection_values((size_t)chunk_count);
	std::vector<const int32_t *> row_ptrs((size_t)chunk_count, nullptr);
	std::vector<const int32_t *> selection_ptrs((size_t)chunk_count, nullptr);
	std::vector<int64_t> row_sizes((size_t)chunk_count, 0);
	std::vector<int64_t> selection_sizes((size_t)chunk_count, 0);
	for (int64_t index = 0; index < chunk_count; index++) {
		const Variant &row_variant = p_row_masks[index];
		const Variant &selection_variant = p_selection_masks[index];
		if (row_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				selection_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		row_values[index] = row_variant;
		selection_values[index] = selection_variant;
		row_sizes[index] = row_values[index].size();
		selection_sizes[index] = selection_values[index].size();
		if (row_sizes[index] != 0 && row_sizes[index] != lve::SPRAY_ROW_COUNT) {
			return result;
		}
		if (selection_sizes[index] != 0 && selection_sizes[index] != lve::SPRAY_ROW_COUNT) {
			return result;
		}
		row_ptrs[index] = row_sizes[index] > 0 ? row_values[index].ptr() : nullptr;
		selection_ptrs[index] = selection_sizes[index] > 0 ? selection_values[index].ptr() : nullptr;
	}

	const int32_t center[3] = { p_center.x, p_center.y, p_center.z };
	const int32_t min_chunk[3] = { p_min_chunk.x, p_min_chunk.y, p_min_chunk.z };
	const int32_t max_chunk[3] = { p_max_chunk.x, p_max_chunk.y, p_max_chunk.z };

	std::vector<int32_t> cells;
	lve::SprayStats stats;
	bool done = false;
	const bool built = lve::spray_candidates(
			center,
			p_size,
			min_chunk,
			max_chunk,
			row_ptrs.data(),
			row_sizes.data(),
			selection_ptrs.data(),
			selection_sizes.data(),
			p_use_selection,
			p_cancel.is_valid() ? spray_cancel : nullptr,
			(void *)&p_cancel,
			cells,
			stats,
			done);
	if (!built) {
		return result;
	}

	PackedInt32Array cell_values;
	cell_values.resize((int64_t)cells.size());
	if (!cells.empty()) {
		std::memcpy(cell_values.ptrw(), cells.data(), cells.size() * sizeof(int32_t));
	}

	PackedInt32Array stat_values;
	stat_values.resize(4);
	int32_t *stat_ptr = stat_values.ptrw();
	stat_ptr[0] = stats.total;
	stat_ptr[1] = stats.chunks_scanned;
	stat_ptr[2] = stats.rows_scanned;
	stat_ptr[3] = stats.selection_checked;

	result.append(done ? 1 : 0);
	result.append(cell_values);
	result.append(stat_values);
	return result;
}

Array LVENative::terrain_surface_along(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Vector3 &p_point, const Vector3 &p_normal, const Vector3 &p_direction, int p_depth) const {
	Array result;
	if (p_locations.size() % 3 != 0 || p_depth < 0 || p_depth > 4096) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count ||
			p_sparse_slots.size() != chunk_count ||
			p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != lve::TERRAIN_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::TerrainChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::TerrainChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	const float point[3] = { p_point.x, p_point.y, p_point.z };
	const float normal[3] = { p_normal.x, p_normal.y, p_normal.z };
	const float direction[3] = { p_direction.x, p_direction.y, p_direction.z };
	int32_t cell[3] = { 0, 0, 0 };
	bool found = false;
	const bool built = lve::terrain_surface_along(
			chunks.data(),
			chunk_count,
			point,
			normal,
			direction,
			p_depth,
			cell,
			found);
	if (!built) {
		return result;
	}

	result.append(found ? 1 : 0);
	result.append(Vector3i(cell[0], cell[1], cell[2]));
	return result;
}

Array LVENative::terrain_surface_batch(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const PackedVector3Array &p_points, const Vector3 &p_normal, const Vector3 &p_direction, int p_depth) const {
	Array result;
	if (p_locations.size() % 3 != 0 || p_depth < 0 || p_depth > 4096) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count ||
			p_sparse_slots.size() != chunk_count ||
			p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != lve::TERRAIN_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::TerrainChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::TerrainChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	const int64_t point_count = p_points.size();
	const float normal[3] = { p_normal.x, p_normal.y, p_normal.z };
	const float direction[3] = { p_direction.x, p_direction.y, p_direction.z };
	PackedByteArray found;
	found.resize(point_count);
	PackedInt32Array cells;
	cells.resize(point_count * 3);
	const bool built = lve::terrain_surface_along_batch(
			chunks.data(),
			chunk_count,
			point_count > 0 ? reinterpret_cast<const float *>(p_points.ptr()) : nullptr,
			(int)point_count,
			normal,
			direction,
			p_depth,
			point_count > 0 ? found.ptrw() : nullptr,
			point_count > 0 ? cells.ptrw() : nullptr);
	if (!built) {
		return result;
	}

	PackedInt32Array records;
	records.resize(point_count * 4);
	if (point_count > 0) {
		const uint8_t *found_values = found.ptr();
		const int32_t *cell_values = cells.ptr();
		int32_t *record_values = records.ptrw();
		for (int64_t index = 0; index < point_count; index++) {
			record_values[index * 4] = found_values[index] != 0 ? 1 : 0;
			record_values[index * 4 + 1] = cell_values[index * 3];
			record_values[index * 4 + 2] = cell_values[index * 3 + 1];
			record_values[index * 4 + 3] = cell_values[index * 3 + 2];
		}
	}
	result.append(records);
	return result;
}

Array LVENative::terrain_smooth_fields(const PackedInt32Array &p_offsets, const PackedFloat64Array &p_weights, const PackedInt32Array &p_bases, const PackedInt32Array &p_selection, int p_slice_axis, int p_slice_index, int p_slice_count, int p_bounded_axes, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, const Callable &p_cancel) const {
	Array result;
	if (p_offsets.size() % 3 != 0 ||
			p_bases.size() % 3 != 0 ||
			p_selection.size() % 3 != 0 ||
			p_slice_axis < -1 || p_slice_axis > 2 ||
			p_slice_count < 0 ||
			p_bounded_axes < 0 || p_bounded_axes > 7) {
		return result;
	}
	const int64_t offset_count = p_offsets.size() / 3;
	if (p_weights.size() != offset_count) {
		return result;
	}
	const int field_count = (int)(p_bases.size() / 3);
	if (field_count < 0 || field_count > 64) {
		return result;
	}

	const int32_t bounds_min[3] = { p_bounds_min.x, p_bounds_min.y, p_bounds_min.z };
	const int32_t bounds_max[3] = { p_bounds_max.x, p_bounds_max.y, p_bounds_max.z };
	std::vector<int32_t> cells;
	std::vector<double> weights;
	std::vector<int32_t> starts;
	std::vector<int32_t> counts;
	bool done = false;
	const bool built = lve::terrain_smooth_fields(
			offset_count > 0 ? p_offsets.ptr() : nullptr,
			offset_count,
			offset_count > 0 ? p_weights.ptr() : nullptr,
			field_count > 0 ? p_bases.ptr() : nullptr,
			field_count,
			p_selection.size() > 0 ? p_selection.ptr() : nullptr,
			p_selection.size(),
			p_slice_axis,
			p_slice_index,
			p_slice_count,
			p_bounded_axes,
			bounds_min,
			bounds_max,
			p_cancel.is_valid() ? spray_cancel : nullptr,
			(void *)&p_cancel,
			cells,
			weights,
			starts,
			counts,
			done);
	if (!built) {
		return result;
	}

	PackedInt32Array starts_array;
	starts_array.resize((int64_t)starts.size());
	if (!starts.empty()) {
		std::memcpy(starts_array.ptrw(), starts.data(), starts.size() * sizeof(int32_t));
	}
	PackedInt32Array counts_array;
	counts_array.resize((int64_t)counts.size());
	if (!counts.empty()) {
		std::memcpy(counts_array.ptrw(), counts.data(), counts.size() * sizeof(int32_t));
	}
	PackedInt32Array cells_array;
	cells_array.resize((int64_t)cells.size());
	if (!cells.empty()) {
		std::memcpy(cells_array.ptrw(), cells.data(), cells.size() * sizeof(int32_t));
	}
	PackedFloat64Array weights_array;
	weights_array.resize((int64_t)weights.size());
	if (!weights.empty()) {
		std::memcpy(weights_array.ptrw(), weights.data(), weights.size() * sizeof(double));
	}

	result.append(done ? 1 : 0);
	result.append(starts_array);
	result.append(counts_array);
	result.append(cells_array);
	result.append(weights_array);
	return result;
}

Array LVENative::terrain_sample_map(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Vector3 &p_center_point, const Vector3 &p_base_tangent_u, const Vector3 &p_base_tangent_v, const PackedFloat32Array &p_field_centers, const PackedFloat32Array &p_field_origins, const PackedFloat32Array &p_field_normals, const PackedFloat32Array &p_field_tangent_u, const PackedFloat32Array &p_field_tangent_v, const PackedFloat32Array &p_field_directions, const PackedInt32Array &p_field_masks, const PackedInt32Array &p_disk_u, const PackedInt32Array &p_disk_v, const PackedFloat64Array &p_disk_weights, const PackedInt32Array &p_known_anchors, const PackedInt32Array &p_known_surfaces, const PackedInt32Array &p_known_keys, const PackedInt32Array &p_known_key_surfaces, const PackedInt32Array &p_base_keys, const PackedInt32Array &p_base_values, const Vector3i &p_none_cell, const Vector3i &p_origin_twice, int p_floor_axis, int p_floor_cell, int p_depth, const Callable &p_cancel) const {
	Array result;
	if (p_locations.size() % 3 != 0 ||
			p_field_masks.size() <= 0 ||
			p_field_centers.size() != p_field_masks.size() * 3 ||
			p_field_origins.size() != p_field_masks.size() * 3 ||
			p_field_normals.size() != p_field_masks.size() * 3 ||
			p_field_tangent_u.size() != p_field_masks.size() * 3 ||
			p_field_tangent_v.size() != p_field_masks.size() * 3 ||
			p_field_directions.size() != p_field_masks.size() * 3 ||
			p_disk_u.size() != p_disk_v.size() ||
			p_disk_u.size() != p_disk_weights.size() ||
			p_known_anchors.size() % 3 != 0 ||
			p_known_surfaces.size() != p_known_anchors.size() ||
			p_known_keys.size() % 3 != 0 ||
			p_known_key_surfaces.size() != p_known_keys.size() ||
			p_base_keys.size() % 3 != 0 ||
			p_base_values.size() != p_base_keys.size()) {
		return result;
	}
	if (p_floor_axis < -1 || p_floor_axis > 2 || p_depth < 0 || p_depth > 4096) {
		return result;
	}
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count ||
			p_sparse_slots.size() != chunk_count ||
			p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != lve::TERRAIN_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::TerrainChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::TerrainChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	const float center_point[3] = { p_center_point.x, p_center_point.y, p_center_point.z };
	const float base_tangent_u[3] = { p_base_tangent_u.x, p_base_tangent_u.y, p_base_tangent_u.z };
	const float base_tangent_v[3] = { p_base_tangent_v.x, p_base_tangent_v.y, p_base_tangent_v.z };
	const int32_t none_cell[3] = { p_none_cell.x, p_none_cell.y, p_none_cell.z };
	const int32_t origin_twice[3] = { p_origin_twice.x, p_origin_twice.y, p_origin_twice.z };
	const int field_count = (int)p_field_masks.size();
	const int64_t disk_count = p_disk_u.size();
	const int64_t known_count = p_known_anchors.size() / 3;
	const int64_t known_key_count = p_known_keys.size() / 3;
	const int64_t base_count = p_base_keys.size() / 3;

	std::vector<lve::TerrainSampleRow> rows;
	std::vector<int32_t> new_bases;
	bool done = false;
	const bool built = lve::terrain_sample_map(
			chunks.data(),
			chunk_count,
			center_point,
			base_tangent_u,
			base_tangent_v,
			p_field_centers.ptr(),
			p_field_origins.ptr(),
			p_field_normals.ptr(),
			p_field_tangent_u.ptr(),
			p_field_tangent_v.ptr(),
			p_field_directions.ptr(),
			p_field_masks.ptr(),
			field_count,
			disk_count > 0 ? p_disk_u.ptr() : nullptr,
			disk_count > 0 ? p_disk_v.ptr() : nullptr,
			disk_count > 0 ? p_disk_weights.ptr() : nullptr,
			disk_count,
			known_count > 0 ? p_known_anchors.ptr() : nullptr,
			known_count > 0 ? p_known_surfaces.ptr() : nullptr,
			known_count,
			known_key_count > 0 ? p_known_keys.ptr() : nullptr,
			known_key_count > 0 ? p_known_key_surfaces.ptr() : nullptr,
			known_key_count,
			base_count > 0 ? p_base_keys.ptr() : nullptr,
			base_count > 0 ? p_base_values.ptr() : nullptr,
			base_count,
			none_cell,
			origin_twice,
			p_floor_axis,
			p_floor_cell,
			p_depth,
			p_cancel.is_valid() ? spray_cancel : nullptr,
			(void *)&p_cancel,
			rows,
			new_bases,
			done);
	if (!built) {
		return result;
	}

	const int64_t row_count = (int64_t)rows.size();
	PackedInt32Array anchors;
	anchors.resize(row_count * 3);
	PackedInt32Array surfaces;
	surfaces.resize(row_count * 3);
	PackedInt32Array base_surfaces;
	base_surfaces.resize(row_count * 3);
	PackedInt32Array seeds;
	seeds.resize(row_count * 3);
	PackedInt32Array claims;
	claims.resize(row_count * 3);
	PackedInt32Array base_keys;
	base_keys.resize(row_count * 3);
	PackedFloat32Array points;
	points.resize(row_count * 3);
	PackedFloat32Array normals;
	normals.resize(row_count * 3);
	PackedFloat32Array planes;
	planes.resize(row_count * 3);
	PackedFloat64Array weights;
	weights.resize(row_count);
	PackedByteArray tracked;
	tracked.resize(row_count);
	if (row_count > 0) {
		int32_t *anchor_values = anchors.ptrw();
		int32_t *surface_values = surfaces.ptrw();
		int32_t *base_surface_values = base_surfaces.ptrw();
		int32_t *seed_values = seeds.ptrw();
		int32_t *claim_values = claims.ptrw();
		int32_t *base_key_values = base_keys.ptrw();
		float *point_values = points.ptrw();
		float *normal_values = normals.ptrw();
		float *plane_values = planes.ptrw();
		double *weight_values = weights.ptrw();
		uint8_t *tracked_values = tracked.ptrw();
		for (int64_t index = 0; index < row_count; index++) {
			const lve::TerrainSampleRow &row = rows[(size_t)index];
			for (int axis = 0; axis < 3; axis++) {
				anchor_values[index * 3 + axis] = row.anchor[axis];
				surface_values[index * 3 + axis] = row.surface[axis];
				base_surface_values[index * 3 + axis] = row.base_surface[axis];
				seed_values[index * 3 + axis] = row.seed[axis];
				claim_values[index * 3 + axis] = row.claim[axis];
				base_key_values[index * 3 + axis] = row.base_key[axis];
				point_values[index * 3 + axis] = row.point[axis];
				normal_values[index * 3 + axis] = row.normal[axis];
				plane_values[index * 3 + axis] = row.plane_origin[axis];
			}
			weight_values[index] = row.weight;
			tracked_values[index] = row.tracked ? 1 : 0;
		}
	}

	PackedInt32Array new_base_values;
	new_base_values.resize((int64_t)new_bases.size());
	if (!new_bases.empty()) {
		std::memcpy(new_base_values.ptrw(), new_bases.data(), new_bases.size() * sizeof(int32_t));
	}

	result.append(done ? 1 : 0);
	result.append(anchors);
	result.append(surfaces);
	result.append(base_surfaces);
	result.append(seeds);
	result.append(claims);
	result.append(base_keys);
	result.append(points);
	result.append(normals);
	result.append(planes);
	result.append(weights);
	result.append(tracked);
	result.append(new_base_values);
	return result;
}

Array LVENative::terrain_collect_steps(const PackedInt32Array &p_anchors, const PackedInt32Array &p_surfaces, const PackedFloat32Array &p_points, const PackedFloat32Array &p_normals, const PackedFloat32Array &p_planes, const PackedInt32Array &p_seeds, const PackedFloat64Array &p_weights, bool p_group_by_column, int p_strength, const Vector3i &p_none_cell) const {
	Array result;
	if (p_anchors.size() % 3 != 0 ||
			p_surfaces.size() != p_anchors.size() ||
			p_points.size() != p_anchors.size() ||
			p_normals.size() != p_anchors.size() ||
			p_planes.size() != p_anchors.size() ||
			p_seeds.size() != p_anchors.size() ||
			p_weights.size() != p_anchors.size() / 3 ||
			p_strength < 0 || p_strength > 1024) {
		return result;
	}
	const int64_t count = p_anchors.size() / 3;
	const int32_t none_cell[3] = { p_none_cell.x, p_none_cell.y, p_none_cell.z };

	std::vector<lve::TerrainStepRow> rows;
	const bool built = lve::terrain_collect_steps(
			count > 0 ? p_anchors.ptr() : nullptr,
			count > 0 ? p_surfaces.ptr() : nullptr,
			count > 0 ? p_points.ptr() : nullptr,
			count > 0 ? p_normals.ptr() : nullptr,
			count > 0 ? p_planes.ptr() : nullptr,
			count > 0 ? p_seeds.ptr() : nullptr,
			count > 0 ? p_weights.ptr() : nullptr,
			count,
			p_group_by_column,
			p_strength,
			none_cell,
			rows);
	if (!built) {
		return result;
	}

	const int64_t row_count = (int64_t)rows.size();
	PackedInt32Array anchors;
	anchors.resize(row_count * 3);
	PackedInt32Array keys;
	keys.resize(row_count * 3);
	PackedFloat32Array points;
	points.resize(row_count * 3);
	PackedFloat32Array normals;
	normals.resize(row_count * 3);
	PackedFloat32Array planes;
	planes.resize(row_count * 3);
	PackedInt32Array surfaces;
	surfaces.resize(row_count * 3);
	PackedInt32Array seeds;
	seeds.resize(row_count * 3);
	PackedInt32Array steps;
	steps.resize(row_count);
	if (row_count > 0) {
		int32_t *anchor_values = anchors.ptrw();
		int32_t *key_values = keys.ptrw();
		float *point_values = points.ptrw();
		float *normal_values = normals.ptrw();
		float *plane_values = planes.ptrw();
		int32_t *surface_values = surfaces.ptrw();
		int32_t *seed_values = seeds.ptrw();
		int32_t *step_values = steps.ptrw();
		for (int64_t index = 0; index < row_count; index++) {
			const lve::TerrainStepRow &row = rows[(size_t)index];
			for (int axis = 0; axis < 3; axis++) {
				anchor_values[index * 3 + axis] = row.anchor[axis];
				key_values[index * 3 + axis] = row.key[axis];
				point_values[index * 3 + axis] = row.point[axis];
				normal_values[index * 3 + axis] = row.normal[axis];
				plane_values[index * 3 + axis] = row.plane_origin[axis];
				surface_values[index * 3 + axis] = row.surface[axis];
				seed_values[index * 3 + axis] = row.seed[axis];
			}
			step_values[index] = row.steps;
		}
	}

	result.append((int)row_count);
	result.append(anchors);
	result.append(keys);
	result.append(points);
	result.append(normals);
	result.append(planes);
	result.append(surfaces);
	result.append(seeds);
	result.append(steps);
	return result;
}

Array LVENative::terrain_build_steps(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const PackedInt32Array &p_anchors, const PackedInt32Array &p_surfaces, const PackedInt32Array &p_seeds, const PackedFloat32Array &p_normals, const PackedInt32Array &p_steps, const PackedInt32Array &p_selection, int p_slice_axis, int p_slice_index, int p_slice_count, int p_bounded_axes, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, bool p_add, const Vector3i &p_none_cell, const Callable &p_cancel) const {
	Array result;
	if (p_locations.size() % 3 != 0 ||
			p_anchors.size() % 3 != 0 ||
			p_surfaces.size() != p_anchors.size() ||
			p_seeds.size() != p_anchors.size() ||
			p_normals.size() != p_anchors.size() ||
			p_steps.size() != p_anchors.size() / 3 ||
			p_selection.size() % 3 != 0 ||
			p_slice_axis < -1 || p_slice_axis > 2 ||
			p_slice_count < 0 ||
			p_bounded_axes < 0 || p_bounded_axes > 7) {
		return result;
	}
	const int count = (int)(p_anchors.size() / 3);
	const int chunk_count = (int)(p_locations.size() / 3);
	if (p_grids.size() != chunk_count ||
			p_sparse_slots.size() != chunk_count ||
			p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != lve::TERRAIN_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
	}

	const int32_t *locations = p_locations.ptr();
	std::vector<lve::TerrainChunk> chunks((size_t)chunk_count);
	for (int index = 0; index < chunk_count; index++) {
		lve::TerrainChunk &chunk = chunks[index];
		chunk.location[0] = locations[index * 3];
		chunk.location[1] = locations[index * 3 + 1];
		chunk.location[2] = locations[index * 3 + 2];
		chunk.grid_size = grid_values[index].size();
		chunk.grid = chunk.grid_size > 0 ? grid_values[index].ptr() : nullptr;
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	const int32_t bounds_min[3] = { p_bounds_min.x, p_bounds_min.y, p_bounds_min.z };
	const int32_t bounds_max[3] = { p_bounds_max.x, p_bounds_max.y, p_bounds_max.z };
	const int32_t none_cell[3] = { p_none_cell.x, p_none_cell.y, p_none_cell.z };
	std::vector<lve::TerrainBuildWrite> writes;
	std::vector<lve::TerrainBuildResult> results;
	bool done = false;
	const bool built = lve::terrain_build_steps(
			chunks.data(),
			chunk_count,
			count > 0 ? p_anchors.ptr() : nullptr,
			count > 0 ? p_surfaces.ptr() : nullptr,
			count > 0 ? p_seeds.ptr() : nullptr,
			count > 0 ? p_normals.ptr() : nullptr,
			count > 0 ? p_steps.ptr() : nullptr,
			count,
			p_selection.size() > 0 ? p_selection.ptr() : nullptr,
			p_selection.size(),
			p_slice_axis,
			p_slice_index,
			p_slice_count,
			p_bounded_axes,
			bounds_min,
			bounds_max,
			p_add,
			none_cell,
			p_cancel.is_valid() ? spray_cancel : nullptr,
			(void *)&p_cancel,
			writes,
			results,
			done);
	if (!built) {
		return result;
	}

	PackedInt32Array write_values;
	write_values.resize((int64_t)writes.size() * 4);
	if (!writes.empty()) {
		int32_t *values = write_values.ptrw();
		for (size_t index = 0; index < writes.size(); index++) {
			values[index * 4] = writes[index].cell[0];
			values[index * 4 + 1] = writes[index].cell[1];
			values[index * 4 + 2] = writes[index].cell[2];
			values[index * 4 + 3] = writes[index].add ? 1 : 0;
		}
	}
	PackedInt32Array result_values;
	result_values.resize((int64_t)results.size() * 6);
	if (!results.empty()) {
		int32_t *values = result_values.ptrw();
		for (size_t index = 0; index < results.size(); index++) {
			for (int axis = 0; axis < 3; axis++) {
				values[index * 6 + axis] = results[index].surface[axis];
				values[index * 6 + 3 + axis] = results[index].key[axis];
			}
		}
	}

	result.append(done ? 1 : 0);
	result.append(write_values);
	result.append(result_values);
	return result;
}

Array LVENative::apply_change_set(const PackedInt32Array &p_grid, const PackedInt32Array &p_sparse_slots, const PackedInt32Array &p_sparse_values, const PackedFloat32Array &p_materials, int p_occupied, bool p_shared, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, bool p_bounds_dirty, const PackedInt32Array &p_incoming_slots, const PackedInt32Array &p_incoming_ids, const PackedFloat32Array &p_set_materials, const PackedFloat32Array &p_uniform_material) const {
	Array result;
	const int64_t grid_size = p_grid.size();
	const int64_t sparse_size = p_sparse_slots.size();
	if (sparse_size != p_sparse_values.size()) {
		return result;
	}
	if (grid_size != 0 && grid_size != lve::CHANGESET_CELLS) {
		return result;
	}
	if (p_incoming_slots.size() != p_incoming_ids.size()) {
		return result;
	}
	if (p_materials.size() % lve::CHANGESET_MATERIAL_STRIDE != 0) {
		return result;
	}
	if (p_set_materials.size() < lve::CHANGESET_MATERIAL_STRIDE ||
			p_set_materials.size() % lve::CHANGESET_MATERIAL_STRIDE != 0) {
		return result;
	}
	if (p_uniform_material.size() != 0 && p_uniform_material.size() != lve::CHANGESET_MATERIAL_STRIDE) {
		return result;
	}

	const int32_t bounds_min[3] = { p_bounds_min.x, p_bounds_min.y, p_bounds_min.z };
	const int32_t bounds_max[3] = { p_bounds_max.x, p_bounds_max.y, p_bounds_max.z };

	lve::ChangeSetChunk chunk;
	chunk.grid = grid_size > 0 ? p_grid.ptr() : nullptr;
	chunk.grid_size = grid_size;
	chunk.sparse_slots = sparse_size > 0 ? p_sparse_slots.ptr() : nullptr;
	chunk.sparse_values = sparse_size > 0 ? p_sparse_values.ptr() : nullptr;
	chunk.sparse_size = sparse_size;
	chunk.materials = p_materials.size() > 0 ? p_materials.ptr() : nullptr;
	chunk.materials_size = p_materials.size();
	chunk.occupied = p_occupied;
	chunk.shared = p_shared;
	chunk.bounds_min = bounds_min;
	chunk.bounds_max = bounds_max;
	chunk.bounds_dirty = p_bounds_dirty;
	chunk.incoming_slots = p_incoming_slots.size() > 0 ? p_incoming_slots.ptr() : nullptr;
	chunk.incoming_count = p_incoming_slots.size();
	chunk.incoming_ids = p_incoming_ids.size() > 0 ? p_incoming_ids.ptr() : nullptr;
	chunk.set_materials = p_set_materials.ptr();
	chunk.set_materials_size = p_set_materials.size();
	chunk.uniform_material = p_uniform_material.size() > 0 ? p_uniform_material.ptr() : nullptr;
	chunk.uniform_size = p_uniform_material.size();

	lve::ChangeSetResult applied;
	if (!lve::apply_change_set(chunk, applied)) {
		return result;
	}

	PackedInt32Array grid_out;
	grid_out.resize((int64_t)applied.grid.size());
	if (!applied.grid.empty()) {
		std::memcpy(grid_out.ptrw(), applied.grid.data(), applied.grid.size() * sizeof(int32_t));
	}
	PackedInt32Array sparse_slots_out;
	sparse_slots_out.resize((int64_t)applied.sparse_slots.size());
	if (!applied.sparse_slots.empty()) {
		std::memcpy(sparse_slots_out.ptrw(), applied.sparse_slots.data(), applied.sparse_slots.size() * sizeof(int32_t));
	}
	PackedInt32Array sparse_values_out;
	sparse_values_out.resize((int64_t)applied.sparse_values.size());
	if (!applied.sparse_values.empty()) {
		std::memcpy(sparse_values_out.ptrw(), applied.sparse_values.data(), applied.sparse_values.size() * sizeof(int32_t));
	}
	PackedFloat32Array materials_out;
	materials_out.resize((int64_t)applied.materials.size());
	if (!applied.materials.empty()) {
		std::memcpy(materials_out.ptrw(), applied.materials.data(), applied.materials.size() * sizeof(float));
	}

	result.append(true);
	result.append(grid_out);
	result.append(sparse_slots_out);
	result.append(sparse_values_out);
	result.append(materials_out);
	result.append(applied.occupied);
	result.append(applied.changed);
	result.append(applied.face_bits);
	result.append(applied.occupied == 0);
	result.append(applied.occupancy_increments);
	result.append(applied.bounds_hit);
	result.append(Vector3i(applied.changed_min[0], applied.changed_min[1], applied.changed_min[2]));
	result.append(Vector3i(applied.changed_max[0], applied.changed_max[1], applied.changed_max[2]));
	result.append(applied.has_extent);
	result.append(applied.shared);
	result.append(applied.bulk);
	return result;
}

Array LVENative::dissolve_surface(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, int p_link_limit, double p_crease_cosine, double p_normal_cosine) const {
	static_assert(sizeof(Vector3) == 3 * sizeof(float), "A Vector3 must hold three floats.");
	static_assert(sizeof(Color) == 4 * sizeof(float), "A Color must hold four floats.");

	Array result;
	const int64_t vertex_count = p_positions.size();
	if (p_normals.size() != vertex_count || p_colors.size() != vertex_count || p_materials.size() != vertex_count) {
		return result;
	}
	if (p_indices.size() % 3 != 0) {
		return result;
	}

	lve::SimplifyMesh simplified;
	const float *positions = vertex_count > 0 ? reinterpret_cast<const float *>(p_positions.ptr()) : nullptr;
	const float *normals = vertex_count > 0 ? reinterpret_cast<const float *>(p_normals.ptr()) : nullptr;
	const float *colors = vertex_count > 0 ? reinterpret_cast<const float *>(p_colors.ptr()) : nullptr;
	const int32_t *materials = vertex_count > 0 ? p_materials.ptr() : nullptr;
	const int32_t *indices = p_indices.size() > 0 ? p_indices.ptr() : nullptr;
	if (!lve::dissolve_surface(positions, normals, colors, materials, vertex_count, indices, p_indices.size(), p_link_limit, p_crease_cosine, p_normal_cosine, simplified)) {
		return result;
	}

	const int output_vertices = (int)(simplified.positions.size() / 3);
	PackedVector3Array out_positions;
	out_positions.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_positions.ptrw(), simplified.positions.data(), simplified.positions.size() * sizeof(float));
	}
	PackedVector3Array out_normals;
	out_normals.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_normals.ptrw(), simplified.normals.data(), simplified.normals.size() * sizeof(float));
	}
	PackedColorArray out_colors;
	out_colors.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_colors.ptrw(), simplified.colors.data(), simplified.colors.size() * sizeof(float));
	}
	PackedInt32Array out_indices;
	out_indices.resize((int64_t)simplified.indices.size());
	if (!simplified.indices.empty()) {
		std::memcpy(out_indices.ptrw(), simplified.indices.data(), simplified.indices.size() * sizeof(int32_t));
	}
	PackedInt32Array out_materials;
	out_materials.resize((int64_t)simplified.materials.size());
	if (!simplified.materials.empty()) {
		std::memcpy(out_materials.ptrw(), simplified.materials.data(), simplified.materials.size() * sizeof(int32_t));
	}

	result.append(out_positions);
	result.append(out_normals);
	result.append(out_colors);
	result.append(out_indices);
	result.append(out_materials);
	return result;
}

Array LVENative::merge_planar_regions(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, double p_cosine, double p_plane_limit) const {
	static_assert(sizeof(Vector3) == 3 * sizeof(float), "A Vector3 must hold three floats.");
	static_assert(sizeof(Color) == 4 * sizeof(float), "A Color must hold four floats.");

	Array result;
	const int64_t vertex_count = p_positions.size();
	if (p_normals.size() != vertex_count || p_colors.size() != vertex_count || p_materials.size() != vertex_count) {
		return result;
	}
	if (p_indices.size() % 3 != 0) {
		return result;
	}

	lve::SimplifyMesh merged;
	const float *positions = vertex_count > 0 ? reinterpret_cast<const float *>(p_positions.ptr()) : nullptr;
	const float *normals = vertex_count > 0 ? reinterpret_cast<const float *>(p_normals.ptr()) : nullptr;
	const float *colors = vertex_count > 0 ? reinterpret_cast<const float *>(p_colors.ptr()) : nullptr;
	const int32_t *materials = vertex_count > 0 ? p_materials.ptr() : nullptr;
	const int32_t *indices = p_indices.size() > 0 ? p_indices.ptr() : nullptr;
	if (!lve::merge_planar_regions(positions, normals, colors, materials, vertex_count, indices, p_indices.size(), p_cosine, p_plane_limit, merged)) {
		return result;
	}

	const int output_vertices = (int)(merged.positions.size() / 3);
	PackedVector3Array out_positions;
	out_positions.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_positions.ptrw(), merged.positions.data(), merged.positions.size() * sizeof(float));
	}
	PackedVector3Array out_normals;
	out_normals.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_normals.ptrw(), merged.normals.data(), merged.normals.size() * sizeof(float));
	}
	PackedColorArray out_colors;
	out_colors.resize(output_vertices);
	if (output_vertices > 0) {
		std::memcpy(out_colors.ptrw(), merged.colors.data(), merged.colors.size() * sizeof(float));
	}
	PackedInt32Array out_indices;
	out_indices.resize((int64_t)merged.indices.size());
	if (!merged.indices.empty()) {
		std::memcpy(out_indices.ptrw(), merged.indices.data(), merged.indices.size() * sizeof(int32_t));
	}
	PackedInt32Array out_materials;
	out_materials.resize((int64_t)merged.materials.size());
	if (!merged.materials.empty()) {
		std::memcpy(out_materials.ptrw(), merged.materials.data(), merged.materials.size() * sizeof(int32_t));
	}

	result.append(out_positions);
	result.append(out_normals);
	result.append(out_colors);
	result.append(out_indices);
	result.append(out_materials);
	return result;
}

static Array simplify_output(const lve::SimplifyMesh &p_mesh) {
	static_assert(sizeof(Vector3) == 3 * sizeof(float), "A Vector3 must hold three floats.");
	static_assert(sizeof(Color) == 4 * sizeof(float), "A Color must hold four floats.");
	const int vertex_count = (int)(p_mesh.positions.size() / 3);
	PackedVector3Array positions;
	positions.resize(vertex_count);
	if (vertex_count > 0) {
		std::memcpy(positions.ptrw(), p_mesh.positions.data(), p_mesh.positions.size() * sizeof(float));
	}
	PackedVector3Array normals;
	normals.resize(vertex_count);
	if (vertex_count > 0) {
		std::memcpy(normals.ptrw(), p_mesh.normals.data(), p_mesh.normals.size() * sizeof(float));
	}
	PackedColorArray colors;
	colors.resize(vertex_count);
	if (vertex_count > 0) {
		std::memcpy(colors.ptrw(), p_mesh.colors.data(), p_mesh.colors.size() * sizeof(float));
	}
	PackedInt32Array indices;
	indices.resize((int64_t)p_mesh.indices.size());
	if (!p_mesh.indices.empty()) {
		std::memcpy(indices.ptrw(), p_mesh.indices.data(), p_mesh.indices.size() * sizeof(int32_t));
	}
	PackedInt32Array materials;
	materials.resize((int64_t)p_mesh.materials.size());
	if (!p_mesh.materials.empty()) {
		std::memcpy(materials.ptrw(), p_mesh.materials.data(), p_mesh.materials.size() * sizeof(int32_t));
	}
	Array result;
	result.append(positions);
	result.append(normals);
	result.append(colors);
	result.append(indices);
	result.append(materials);
	return result;
}

Array LVENative::dissolve_collinear(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, int p_iterations, double p_crease_cosine) const {
	Array result;
	const int64_t vertex_count = p_positions.size();
	if (p_normals.size() != vertex_count || p_colors.size() != vertex_count || p_materials.size() != vertex_count) {
		return result;
	}
	if (p_indices.size() % 3 != 0) {
		return result;
	}
	lve::SimplifyMesh simplified;
	const float *positions = vertex_count > 0 ? reinterpret_cast<const float *>(p_positions.ptr()) : nullptr;
	const float *normals = vertex_count > 0 ? reinterpret_cast<const float *>(p_normals.ptr()) : nullptr;
	const float *colors = vertex_count > 0 ? reinterpret_cast<const float *>(p_colors.ptr()) : nullptr;
	const int32_t *materials = vertex_count > 0 ? p_materials.ptr() : nullptr;
	const int32_t *indices = p_indices.size() > 0 ? p_indices.ptr() : nullptr;
	if (!lve::dissolve_collinear(positions, normals, colors, materials, vertex_count, indices, p_indices.size(), p_iterations, p_crease_cosine, simplified)) {
		return result;
	}
	return simplify_output(simplified);
}

Array LVENative::dissolve_coplanar(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, double p_cosine, int p_iterations) const {
	Array result;
	const int64_t vertex_count = p_positions.size();
	if (p_normals.size() != vertex_count || p_colors.size() != vertex_count || p_materials.size() != vertex_count) {
		return result;
	}
	if (p_indices.size() % 3 != 0) {
		return result;
	}
	lve::SimplifyMesh simplified;
	const float *positions = vertex_count > 0 ? reinterpret_cast<const float *>(p_positions.ptr()) : nullptr;
	const float *normals = vertex_count > 0 ? reinterpret_cast<const float *>(p_normals.ptr()) : nullptr;
	const float *colors = vertex_count > 0 ? reinterpret_cast<const float *>(p_colors.ptr()) : nullptr;
	const int32_t *materials = vertex_count > 0 ? p_materials.ptr() : nullptr;
	const int32_t *indices = p_indices.size() > 0 ? p_indices.ptr() : nullptr;
	if (!lve::dissolve_coplanar(positions, normals, colors, materials, vertex_count, indices, p_indices.size(), p_cosine, p_iterations, simplified)) {
		return result;
	}
	return simplify_output(simplified);
}

PackedByteArray LVENative::gif_lzw_encode(const PackedByteArray &p_indices, int p_min_code_size) const {
	PackedByteArray result;
	std::vector<uint8_t> encoded;
	if (!lve::gif_lzw_encode(p_indices.size() > 0 ? p_indices.ptr() : nullptr, p_indices.size(), p_min_code_size, encoded)) {
		return result;
	}
	result.resize((int64_t)encoded.size());
	if (!encoded.empty()) {
		std::memcpy(result.ptrw(), encoded.data(), encoded.size() * sizeof(uint8_t));
	}
	return result;
}

PackedByteArray LVENative::gif_index_image(const PackedByteArray &p_rgba, int p_width, int p_height, const PackedInt32Array &p_palette, int p_alpha_threshold) const {
	PackedByteArray result;
	if (p_width <= 0 || p_height <= 0) {
		return result;
	}
	const int64_t pixel_count = (int64_t)p_width * (int64_t)p_height;
	if (p_rgba.size() != pixel_count * 4 || p_palette.size() < 1) {
		return result;
	}
	std::vector<uint8_t> indices;
	if (!lve::gif_index_image(p_rgba.ptr(), pixel_count, p_palette.ptr(), p_palette.size(), p_alpha_threshold, indices)) {
		return result;
	}
	result.resize((int64_t)indices.size());
	if (!indices.empty()) {
		std::memcpy(result.ptrw(), indices.data(), indices.size() * sizeof(uint8_t));
	}
	return result;
}
Array LVENative::build_surface(const PackedColorArray &p_padded_colors, const PackedInt32Array &p_padded_ids, const PackedFloat32Array &p_materials, const PackedInt32Array &p_occupied_planes, bool p_smooth_normals) const {
	static_assert(sizeof(Color) == 4 * sizeof(float), "A Color must hold four floats.");
	static_assert(sizeof(Vector2) == 2 * sizeof(float), "A Vector2 must hold two floats.");

	Array result;
	const int64_t padded_cells = (int64_t)lve::VOXEL_CHUNK_SIZE + 2;
	const int64_t expected_cells = padded_cells * padded_cells * padded_cells;
	if (p_padded_colors.size() != expected_cells ||
			p_padded_ids.size() != expected_cells ||
			p_occupied_planes.size() != 3 ||
			p_materials.size() % lve::VOXEL_MATERIAL_STRIDE != 0 ||
			p_materials.size() < lve::VOXEL_MATERIAL_STRIDE * 2) {
		return result;
	}

	lve::SurfacePlan plan;
	if (!lve::build_surface_plan(
				reinterpret_cast<const float *>(p_padded_colors.ptr()),
				p_padded_ids.ptr(),
				p_materials.ptr(),
				p_materials.size() / lve::VOXEL_MATERIAL_STRIDE,
				p_occupied_planes.ptr(),
				&triangulate_polygon_engine,
				plan)) {
		return result;
	}

	std::vector<lve::FinishGroup> groups(plan.groups.size());
	for (size_t index = 0; index < plan.groups.size(); index++) {
		lve::FinishGroup &group = groups[index];
		group.axis = plan.groups[index].axis;
		group.sign = plan.groups[index].sign;
		group.depth2 = plan.groups[index].depth2;
		group.patch = plan.groups[index].patch;
	}
	std::vector<lve::FinishPolygon> polygons(plan.polygons.size());
	for (size_t index = 0; index < plan.polygons.size(); index++) {
		lve::FinishPolygon &polygon = polygons[index];
		polygon.group = plan.polygons[index].group;
		polygon.point_offset = plan.polygons[index].point_offset;
		polygon.point_count = plan.polygons[index].point_count;
		polygon.index_offset = plan.polygons[index].index_offset;
		polygon.index_count = plan.polygons[index].index_count;
	}

	lve::MeshData mesh;
	lve::finish_surface(
			groups.empty() ? nullptr : groups.data(),
			(int)groups.size(),
			polygons.empty() ? nullptr : polygons.data(),
			(int)polygons.size(),
			plan.points.empty() ? nullptr : plan.points.data(),
			plan.indices.empty() ? nullptr : plan.indices.data(),
			(int)plan.indices.size(),
			p_smooth_normals ? p_padded_ids.ptr() : nullptr,
			p_smooth_normals,
			mesh);

	const int vertex_count = (int)(mesh.positions.size() / 3);
	PackedVector3Array positions;
	positions.resize(vertex_count);
	Vector3 *position_values = positions.ptrw();
	PackedVector3Array normals;
	normals.resize(vertex_count);
	Vector3 *normal_values = normals.ptrw();
	for (int index = 0; index < vertex_count; index++) {
		position_values[index] = Vector3(mesh.positions[index * 3], mesh.positions[index * 3 + 1], mesh.positions[index * 3 + 2]);
		normal_values[index] = Vector3(mesh.normals[index * 3], mesh.normals[index * 3 + 1], mesh.normals[index * 3 + 2]);
	}

	PackedInt32Array indices;
	indices.resize((int64_t)mesh.indices.size());
	if (!mesh.indices.empty()) {
		std::memcpy(indices.ptrw(), mesh.indices.data(), mesh.indices.size() * sizeof(int32_t));
	}

	PackedInt32Array patch_ids;
	patch_ids.resize((int64_t)mesh.patch_ids.size());
	if (!mesh.patch_ids.empty()) {
		std::memcpy(patch_ids.ptrw(), mesh.patch_ids.data(), mesh.patch_ids.size() * sizeof(int32_t));
	}
	PackedFloat32Array patch_materials;
	patch_materials.resize((int64_t)plan.patch_materials.size());
	if (!plan.patch_materials.empty()) {
		std::memcpy(patch_materials.ptrw(), plan.patch_materials.data(), plan.patch_materials.size() * sizeof(float));
	}

	PackedInt32Array stats;
	stats.resize(3);
	int32_t *stat_values = stats.ptrw();
	stat_values[0] = (int32_t)plan.groups.size();
	stat_values[1] = (int32_t)plan.patch_materials.size() / lve::VOXEL_MATERIAL_STRIDE;
	stat_values[2] = (int32_t)plan.polygons.size();

	result.append(positions);
	result.append(normals);
	result.append(indices);
	result.append(patch_ids);
	result.append(patch_materials);
	result.append(stats);
	return result;
}

namespace {

bool expand_cancel(void *p_user, int64_t p_completed) {
	const Callable *cancel = static_cast<const Callable *>(p_user);
	if (cancel == nullptr || !cancel->is_valid()) {
		return true;
	}
	const Variant value = cancel->call(p_completed);
	return (bool)value;
}

} // namespace

Array LVENative::expand_offsets(const PackedInt32Array &p_offsets, const PackedInt32Array &p_centers, const PackedInt32Array &p_offset_ids, int p_uniform_id, const PackedFloat32Array &p_materials, bool p_existing_only, const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Callable &p_cancel) const {
	Array result;
	if (p_offsets.size() % 3 != 0 || p_centers.size() % 3 != 0) {
		return result;
	}
	if (p_materials.size() < lve::CHANGESET_MATERIAL_STRIDE || p_materials.size() % lve::CHANGESET_MATERIAL_STRIDE != 0) {
		return result;
	}
	const int64_t offset_count = p_offsets.size() / 3;
	const int64_t material_rows = p_materials.size() / lve::CHANGESET_MATERIAL_STRIDE;
	if (p_offset_ids.size() != 0) {
		if (p_offset_ids.size() != offset_count) {
			return result;
		}
		const int32_t *ids = p_offset_ids.ptr();
		for (int64_t index = 0; index < offset_count; index++) {
			if (ids[index] < 0 || (int64_t)ids[index] >= material_rows) {
				return result;
			}
		}
	} else if (p_uniform_id < 0 || (int64_t)p_uniform_id >= material_rows) {
		return result;
	}
	if (p_locations.size() % 3 != 0) {
		return result;
	}
	const int64_t chunk_count = p_locations.size() / 3;
	if (p_grids.size() != chunk_count || p_sparse_slots.size() != chunk_count || p_sparse_values.size() != chunk_count) {
		return result;
	}

	std::vector<PackedInt32Array> grid_values((size_t)chunk_count);
	std::vector<PackedInt32Array> slot_values((size_t)chunk_count);
	std::vector<PackedInt32Array> sparse_values((size_t)chunk_count);
	for (int64_t index = 0; index < chunk_count; index++) {
		const Variant &grid_variant = p_grids[index];
		const Variant &slots_variant = p_sparse_slots[index];
		const Variant &values_variant = p_sparse_values[index];
		if (grid_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				slots_variant.get_type() != Variant::PACKED_INT32_ARRAY ||
				values_variant.get_type() != Variant::PACKED_INT32_ARRAY) {
			return result;
		}
		grid_values[index] = grid_variant;
		slot_values[index] = slots_variant;
		sparse_values[index] = values_variant;
		const int64_t grid_size = grid_values[index].size();
		if (grid_size != 0 && grid_size != lve::EXPAND_CHUNK_CELLS) {
			return result;
		}
		if (slot_values[index].size() != sparse_values[index].size()) {
			return result;
		}
	}

	std::vector<lve::ExpandChunk> chunks((size_t)chunk_count);
	for (int64_t index = 0; index < chunk_count; index++) {
		lve::ExpandChunk &chunk = chunks[index];
		chunk.grid = grid_values[index].size() > 0 ? grid_values[index].ptr() : nullptr;
		chunk.grid_size = grid_values[index].size();
		chunk.sparse_size = slot_values[index].size();
		chunk.sparse_slots = chunk.sparse_size > 0 ? slot_values[index].ptr() : nullptr;
		chunk.sparse_values = chunk.sparse_size > 0 ? sparse_values[index].ptr() : nullptr;
	}

	lve::ExpandInput input;
	input.offsets = offset_count > 0 ? p_offsets.ptr() : nullptr;
	input.offset_count = offset_count;
	input.centers = p_centers.size() > 0 ? p_centers.ptr() : nullptr;
	input.center_count = p_centers.size() / 3;
	input.offset_ids = p_offset_ids.size() > 0 ? p_offset_ids.ptr() : nullptr;
	input.uniform_id = p_uniform_id;
	input.existing_only = p_existing_only;
	input.locations = chunk_count > 0 ? p_locations.ptr() : nullptr;
	input.chunk_count = chunk_count;
	input.chunks = chunk_count > 0 ? chunks.data() : nullptr;
	input.cancel = p_cancel.is_valid() ? expand_cancel : nullptr;
	input.cancel_user = (void *)&p_cancel;

	lve::ExpandOutput output;
	const bool built = lve::expand_offsets(input, output);
	if (!built) {
		if (output.canceled) {
			result.append(false);
			result.append(true);
			result.append(PackedInt32Array());
			result.append(Array());
			result.append(Array());
			result.append(0);
			result.append(p_materials);
		}
		return result;
	}

	PackedInt32Array locations;
	locations.resize((int64_t)output.locations.size());
	if (!output.locations.empty()) {
		std::memcpy(locations.ptrw(), output.locations.data(), output.locations.size() * sizeof(int32_t));
	}

	Array slots;
	for (size_t index = 0; index < output.slots.size(); index++) {
		PackedInt32Array values;
		values.resize((int64_t)output.slots[index].size());
		if (!output.slots[index].empty()) {
			std::memcpy(values.ptrw(), output.slots[index].data(), output.slots[index].size() * sizeof(int32_t));
		}
		slots.append(values);
	}
	Array ids;
	for (size_t index = 0; index < output.ids.size(); index++) {
		PackedInt32Array values;
		values.resize((int64_t)output.ids[index].size());
		if (!output.ids[index].empty()) {
			std::memcpy(values.ptrw(), output.ids[index].data(), output.ids[index].size() * sizeof(int32_t));
		}
		ids.append(values);
	}

	result.append(true);
	result.append(false);
	result.append(locations);
	result.append(slots);
	result.append(ids);
	result.append((int)output.cell_count);
	result.append(p_materials);
	return result;
}
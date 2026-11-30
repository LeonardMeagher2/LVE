#pragma once

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/variant/aabb.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <godot_cpp/variant/vector3i.hpp>

namespace godot {

class LVENative : public Object {
	GDCLASS(LVENative, Object)

protected:
	static void _bind_methods();

public:
	int native_version() const;
	int count_values(const PackedInt32Array &p_values) const;
	Array build_greedy(const PackedColorArray &p_padded_colors, const PackedInt32Array &p_padded_ids, const PackedFloat32Array &p_materials, const PackedInt32Array &p_occupied_planes, bool p_smooth_normals) const;
	Array build_snapshot(const PackedInt32Array &p_offsets, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Array &p_materials, const Vector3i &p_origin_chunk, int p_slice_axis, int p_slice_index, int p_slice_count, bool p_count_reads) const;
	Array finish_surface(const PackedInt32Array &p_groups, const PackedInt32Array &p_polygons, const PackedVector2Array &p_points, const PackedInt32Array &p_indices, const PackedInt32Array &p_corner_ids, bool p_corner_mode) const;
	PackedVector2Array assign_uvs(const PackedInt32Array &p_patch_ids, const PackedInt32Array &p_patch_data, int p_atlas_width, int p_atlas_height) const;
	Array planar_loops(const PackedInt32Array &p_points) const;
	Array region_polygons(const PackedInt32Array &p_cells, const PackedInt32Array &p_protected, const PackedVector2Array &p_prepared_points, const PackedInt32Array &p_prepared_counts, bool p_prepared_units) const;
	Array build_surface(const PackedColorArray &p_padded_colors, const PackedInt32Array &p_padded_ids, const PackedFloat32Array &p_materials, const PackedInt32Array &p_occupied_planes, bool p_smooth_normals) const;
	Array build_marching(const PackedByteArray &p_occupancy, const PackedInt32Array &p_material_ids, const PackedFloat32Array &p_materials, const PackedByteArray &p_present, int p_occupied, bool p_smooth_normals, bool p_merge_coplanar, bool p_dissolve_limited, int p_dissolve_link_limit, bool p_skip_normals, bool p_collect_dissolve_edges) const;
	Array build_outline(const PackedInt32Array &p_locations, const Array &p_grids, const Callable &p_cancel) const;
	Array ray_voxel(const Vector3 &p_origin, const Vector3 &p_direction, const AABB &p_bounds, const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, int p_slice_axis, int p_slice_first, int p_slice_count) const;
	Array search_region(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Array &p_materials, const Vector3i &p_seed, const PackedFloat32Array &p_target, bool p_connected, int p_slice_axis, int p_slice_first, int p_slice_count, const PackedInt32Array &p_mask, const Callable &p_cancel) const;
	Array spray_candidates(const Vector3i &p_center, int p_size, const Vector3i &p_min_chunk, const Vector3i &p_max_chunk, const Array &p_row_masks, const Array &p_selection_masks, bool p_use_selection, const Callable &p_cancel) const;
	Array terrain_surface_along(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Vector3 &p_point, const Vector3 &p_normal, const Vector3 &p_direction, int p_depth) const;
	Array terrain_surface_batch(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const PackedVector3Array &p_points, const Vector3 &p_normal, const Vector3 &p_direction, int p_depth) const;
	Array terrain_smooth_fields(const PackedInt32Array &p_offsets, const PackedFloat64Array &p_weights, const PackedInt32Array &p_bases, const PackedInt32Array &p_selection, int p_slice_axis, int p_slice_index, int p_slice_count, int p_bounded_axes, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, const Callable &p_cancel) const;
	Array terrain_sample_map(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Vector3 &p_center_point, const Vector3 &p_base_tangent_u, const Vector3 &p_base_tangent_v, const PackedFloat32Array &p_field_centers, const PackedFloat32Array &p_field_origins, const PackedFloat32Array &p_field_normals, const PackedFloat32Array &p_field_tangent_u, const PackedFloat32Array &p_field_tangent_v, const PackedFloat32Array &p_field_directions, const PackedInt32Array &p_field_masks, const PackedInt32Array &p_disk_u, const PackedInt32Array &p_disk_v, const PackedFloat64Array &p_disk_weights, const PackedInt32Array &p_known_anchors, const PackedInt32Array &p_known_surfaces, const PackedInt32Array &p_known_keys, const PackedInt32Array &p_known_key_surfaces, const PackedInt32Array &p_base_keys, const PackedInt32Array &p_base_values, const Vector3i &p_none_cell, const Vector3i &p_origin_twice, int p_floor_axis, int p_floor_cell, int p_depth, const Callable &p_cancel) const;
	Array terrain_collect_steps(const PackedInt32Array &p_anchors, const PackedInt32Array &p_surfaces, const PackedFloat32Array &p_points, const PackedFloat32Array &p_normals, const PackedFloat32Array &p_planes, const PackedInt32Array &p_seeds, const PackedFloat64Array &p_weights, bool p_group_by_column, int p_strength, const Vector3i &p_none_cell) const;
	Array terrain_build_steps(const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const PackedInt32Array &p_anchors, const PackedInt32Array &p_surfaces, const PackedInt32Array &p_seeds, const PackedFloat32Array &p_normals, const PackedInt32Array &p_steps, const PackedInt32Array &p_selection, int p_slice_axis, int p_slice_index, int p_slice_count, int p_bounded_axes, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, bool p_add, const Vector3i &p_none_cell, const Callable &p_cancel) const;
	Array apply_change_set(const PackedInt32Array &p_grid, const PackedInt32Array &p_sparse_slots, const PackedInt32Array &p_sparse_values, const PackedFloat32Array &p_materials, int p_occupied, bool p_shared, const Vector3i &p_bounds_min, const Vector3i &p_bounds_max, bool p_bounds_dirty, const PackedInt32Array &p_incoming_slots, const PackedInt32Array &p_incoming_ids, const PackedFloat32Array &p_set_materials, const PackedFloat32Array &p_uniform_material) const;
	Array expand_offsets(const PackedInt32Array &p_offsets, const PackedInt32Array &p_centers, const PackedInt32Array &p_offset_ids, int p_uniform_id, const PackedFloat32Array &p_materials, bool p_existing_only, const PackedInt32Array &p_locations, const Array &p_grids, const Array &p_sparse_slots, const Array &p_sparse_values, const Callable &p_cancel) const;
	Array dissolve_surface(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, int p_link_limit, double p_crease_cosine, double p_normal_cosine) const;
	Array merge_planar_regions(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, double p_cosine, double p_plane_limit) const;
	Array dissolve_collinear(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, int p_iterations, double p_crease_cosine) const;
	Array dissolve_coplanar(const PackedVector3Array &p_positions, const PackedVector3Array &p_normals, const PackedColorArray &p_colors, const PackedInt32Array &p_materials, const PackedInt32Array &p_indices, double p_cosine, int p_iterations) const;
	PackedByteArray gif_lzw_encode(const PackedByteArray &p_indices, int p_min_code_size) const;
	PackedByteArray gif_index_image(const PackedByteArray &p_rgba, int p_width, int p_height, const PackedInt32Array &p_palette, int p_alpha_threshold) const;
};

} // namespace godot

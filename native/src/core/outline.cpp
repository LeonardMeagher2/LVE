#include "outline.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace lve {

namespace {

constexpr int32_t OUTLINE_CHUNK = 16;
constexpr int32_t OUTLINE_CELL_BITS = 0xFFFF;

struct CellKey {
	int32_t x = 0;
	int32_t y = 0;
	int32_t z = 0;

	bool operator==(const CellKey &p_other) const {
		return x == p_other.x && y == p_other.y && z == p_other.z;
	}
};

struct CellKeyHash {
	size_t operator()(const CellKey &p_key) const {
		uint64_t hash = 1469598103934665603ull;
		hash = (hash ^ (uint32_t)p_key.x) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.y) * 1099511628211ull;
		hash = (hash ^ (uint32_t)p_key.z) * 1099511628211ull;
		return (size_t)hash;
	}
};

struct Run {
	int32_t first = 0;
	int32_t second = 0;
};

struct Line {
	int32_t axis = 0;
	int32_t first = 0;
	int32_t second = 0;
};

struct OutlineState {
	const OutlineChunk *chunks = nullptr;
	std::unordered_map<CellKey, int, CellKeyHash> chunk_index;
	std::vector<Line> lines;
	std::unordered_map<CellKey, size_t, CellKeyHash> line_index;
	std::vector<std::vector<Run>> runs;
	OutlineCancelFn cancel = nullptr;
	void *cancel_user = nullptr;
};

int32_t mask_at(OutlineState &p_state, const int32_t p_location[3], int p_grid_index, const int32_t *p_own_grid,
		int32_t p_first, int32_t p_second, int p_first_axis, int p_second_axis) {
	if (p_first > 0 && p_first <= OUTLINE_CHUNK && p_second > 0 && p_second <= OUTLINE_CHUNK) {
		return p_own_grid[(p_first - 1) * OUTLINE_CHUNK + (p_second - 1)];
	}
	if (p_first < 0 || p_first > OUTLINE_CHUNK + 1 || p_second < 0 || p_second > OUTLINE_CHUNK + 1) {
		return 0;
	}
	int32_t neighbor[3] = { p_location[0], p_location[1], p_location[2] };
	int32_t first_own = p_first - 1;
	int32_t second_own = p_second - 1;
	if (p_first == 0) {
		neighbor[p_first_axis] -= 1;
		first_own = OUTLINE_CHUNK - 1;
	} else if (p_first == OUTLINE_CHUNK + 1) {
		neighbor[p_first_axis] += 1;
		first_own = 0;
	}
	if (p_second == 0) {
		neighbor[p_second_axis] -= 1;
		second_own = OUTLINE_CHUNK - 1;
	} else if (p_second == OUTLINE_CHUNK + 1) {
		neighbor[p_second_axis] += 1;
		second_own = 0;
	}
	const CellKey key = { neighbor[0], neighbor[1], neighbor[2] };
	const auto found = p_state.chunk_index.find(key);
	if (found == p_state.chunk_index.end()) {
		return 0;
	}
	const int32_t *grid = p_state.chunks[found->second].grids[p_grid_index];
	return grid[first_own * OUTLINE_CHUNK + second_own];
}

void collect_runs(OutlineState &p_state, int32_t p_edge_axis, int32_t p_first_coord, int32_t p_second_coord,
		int32_t p_run_offset, int32_t p_cell, int32_t p_first, int32_t p_second, int32_t p_diagonal) {
	const int32_t bits = p_cell & (~(p_first & p_second)) & ((~(p_first ^ p_second)) | p_diagonal) & OUTLINE_CELL_BITS;
	if (bits == 0) {
		return;
	}
	const CellKey key = { p_edge_axis, p_first_coord, p_second_coord };
	const auto found = p_state.line_index.find(key);
	size_t line_slot = 0;
	if (found == p_state.line_index.end()) {
		line_slot = p_state.lines.size();
		p_state.lines.push_back({ p_edge_axis, p_first_coord, p_second_coord });
		p_state.line_index.emplace(key, line_slot);
		p_state.runs.emplace_back();
	} else {
		line_slot = found->second;
	}
	std::vector<Run> &line_runs = p_state.runs[line_slot];
	int32_t bit = 0;
	while (bit < OUTLINE_CHUNK) {
		if ((bits & (1 << bit)) == 0) {
			bit += 1;
			continue;
		}
		const int32_t run_start = bit;
		while (bit + 1 < OUTLINE_CHUNK && (bits & (1 << (bit + 1))) != 0) {
			bit += 1;
		}
		line_runs.push_back({ p_run_offset + run_start * 2 - 1, p_run_offset + bit * 2 + 1 });
		bit += 1;
	}
}

void collect_chunk(OutlineState &p_state, const OutlineChunk &p_chunk) {
	const int32_t *x_grid = p_chunk.grids[0];
	const int32_t *y_grid = p_chunk.grids[1];
	const int32_t *z_grid = p_chunk.grids[2];
	const int32_t offset_x = p_chunk.location[0] * 32;
	const int32_t offset_y = p_chunk.location[1] * 32;
	const int32_t offset_z = p_chunk.location[2] * 32;

	for (int32_t y = 0; y < OUTLINE_CHUNK; y++) {
		const int32_t py = y + 1;
		const int32_t row = y * OUTLINE_CHUNK;
		const bool y_inner = py > 1 && py < OUTLINE_CHUNK;
		for (int32_t z = 0; z < OUTLINE_CHUNK; z++) {
			const int32_t cell = x_grid[row + z];
			if (cell == 0) {
				continue;
			}
			const int32_t pz = z + 1;
			const bool z_inner = pz > 1 && pz < OUTLINE_CHUNK;
			for (int y_sign = -1; y_sign <= 1; y_sign += 2) {
				const int32_t first_y = py + y_sign;
				for (int z_sign = -1; z_sign <= 1; z_sign += 2) {
					const int32_t second_z = pz + z_sign;
					if (y_inner && z_inner) {
						collect_runs(p_state, 0, offset_y + y * 2 + y_sign, offset_z + z * 2 + z_sign, offset_x, cell,
								x_grid[(first_y - 1) * OUTLINE_CHUNK + z],
								x_grid[row + second_z - 1],
								x_grid[(first_y - 1) * OUTLINE_CHUNK + second_z - 1]);
					} else {
						collect_runs(p_state, 0, offset_y + y * 2 + y_sign, offset_z + z * 2 + z_sign, offset_x, cell,
								mask_at(p_state, p_chunk.location, 0, x_grid, first_y, pz, 1, 2),
								mask_at(p_state, p_chunk.location, 0, x_grid, py, second_z, 1, 2),
								mask_at(p_state, p_chunk.location, 0, x_grid, first_y, second_z, 1, 2));
					}
				}
			}
		}
	}

	for (int32_t z = 0; z < OUTLINE_CHUNK; z++) {
		const int32_t pz = z + 1;
		const int32_t row = z * OUTLINE_CHUNK;
		const bool z_inner = pz > 1 && pz < OUTLINE_CHUNK;
		for (int32_t x = 0; x < OUTLINE_CHUNK; x++) {
			const int32_t cell = y_grid[row + x];
			if (cell == 0) {
				continue;
			}
			const int32_t px = x + 1;
			const bool x_inner = px > 1 && px < OUTLINE_CHUNK;
			for (int z_sign = -1; z_sign <= 1; z_sign += 2) {
				const int32_t first_z = pz + z_sign;
				for (int x_sign = -1; x_sign <= 1; x_sign += 2) {
					const int32_t second_x = px + x_sign;
					if (z_inner && x_inner) {
						collect_runs(p_state, 1, offset_z + z * 2 + z_sign, offset_x + x * 2 + x_sign, offset_y, cell,
								y_grid[(first_z - 1) * OUTLINE_CHUNK + x],
								y_grid[row + second_x - 1],
								y_grid[(first_z - 1) * OUTLINE_CHUNK + second_x - 1]);
					} else {
						collect_runs(p_state, 1, offset_z + z * 2 + z_sign, offset_x + x * 2 + x_sign, offset_y, cell,
								mask_at(p_state, p_chunk.location, 1, y_grid, first_z, px, 2, 0),
								mask_at(p_state, p_chunk.location, 1, y_grid, pz, second_x, 2, 0),
								mask_at(p_state, p_chunk.location, 1, y_grid, first_z, second_x, 2, 0));
					}
				}
			}
		}
	}

	for (int32_t x = 0; x < OUTLINE_CHUNK; x++) {
		const int32_t px = x + 1;
		const int32_t row = x * OUTLINE_CHUNK;
		const bool x_inner = px > 1 && px < OUTLINE_CHUNK;
		for (int32_t y = 0; y < OUTLINE_CHUNK; y++) {
			const int32_t cell = z_grid[row + y];
			if (cell == 0) {
				continue;
			}
			const int32_t py = y + 1;
			const bool y_inner = py > 1 && py < OUTLINE_CHUNK;
			for (int x_sign = -1; x_sign <= 1; x_sign += 2) {
				const int32_t first_x = px + x_sign;
				for (int y_sign = -1; y_sign <= 1; y_sign += 2) {
					const int32_t second_y = py + y_sign;
					if (x_inner && y_inner) {
						collect_runs(p_state, 2, offset_x + x * 2 + x_sign, offset_y + y * 2 + y_sign, offset_z, cell,
								z_grid[(first_x - 1) * OUTLINE_CHUNK + y],
								z_grid[row + second_y - 1],
								z_grid[(first_x - 1) * OUTLINE_CHUNK + second_y - 1]);
					} else {
						collect_runs(p_state, 2, offset_x + x * 2 + x_sign, offset_y + y * 2 + y_sign, offset_z, cell,
								mask_at(p_state, p_chunk.location, 2, z_grid, first_x, py, 0, 1),
								mask_at(p_state, p_chunk.location, 2, z_grid, px, second_y, 0, 1),
								mask_at(p_state, p_chunk.location, 2, z_grid, first_x, second_y, 0, 1));
					}
				}
			}
		}
	}
}

void emit_run(std::vector<float> &r_positions, int32_t p_edge_axis, int32_t p_first_side, int32_t p_second_side, const Run &p_run) {
	const int32_t first_side_axis = (p_edge_axis + 1) % 3;
	const int32_t second_side_axis = (p_edge_axis + 2) % 3;
	float start[3] = { 0.0f, 0.0f, 0.0f };
	float end[3] = { 0.0f, 0.0f, 0.0f };
	start[p_edge_axis] = (float)(p_run.first * 0.5);
	end[p_edge_axis] = (float)(p_run.second * 0.5);
	start[first_side_axis] = (float)(p_first_side * 0.5);
	end[first_side_axis] = (float)(p_first_side * 0.5);
	start[second_side_axis] = (float)(p_second_side * 0.5);
	end[second_side_axis] = (float)(p_second_side * 0.5);
	r_positions.push_back(start[0]);
	r_positions.push_back(start[1]);
	r_positions.push_back(start[2]);
	r_positions.push_back(end[0]);
	r_positions.push_back(end[1]);
	r_positions.push_back(end[2]);
}

} // namespace

bool build_outline(
		const OutlineChunk *p_chunks,
		int p_chunk_count,
		OutlineCancelFn p_cancel,
		void *p_cancel_user,
		std::vector<float> &r_positions) {
	r_positions.clear();
	if (p_chunks == nullptr && p_chunk_count > 0) {
		return false;
	}
	OutlineState state;
	state.chunks = p_chunks;
	state.cancel = p_cancel;
	state.cancel_user = p_cancel_user;
	state.chunk_index.reserve((size_t)p_chunk_count);
	for (int index = 0; index < p_chunk_count; index++) {
		const CellKey key = { p_chunks[index].location[0], p_chunks[index].location[1], p_chunks[index].location[2] };
		state.chunk_index.emplace(key, index);
	}
	for (int index = 0; index < p_chunk_count; index++) {
		if (p_cancel != nullptr && p_cancel(p_cancel_user)) {
			r_positions.clear();
			return false;
		}
		collect_chunk(state, p_chunks[index]);
	}

	// Line and run order follow the first appearance of each line key, as the
	// GDScript builder does.
	for (size_t line_slot = 0; line_slot < state.lines.size(); line_slot++) {
		if (p_cancel != nullptr && p_cancel(p_cancel_user)) {
			r_positions.clear();
			return false;
		}
		std::vector<Run> &line_runs = state.runs[line_slot];
		std::sort(line_runs.begin(), line_runs.end(), [](const Run &p_first, const Run &p_second) {
			if (p_first.first != p_second.first) {
				return p_first.first < p_second.first;
			}
			return p_first.second < p_second.second;
		});
		const Line &line = state.lines[line_slot];
		Run merged = line_runs[0];
		for (size_t run_index = 1; run_index < line_runs.size(); run_index++) {
			const Run &next_run = line_runs[run_index];
			if (next_run.first <= merged.second) {
				merged.second = std::max(merged.second, next_run.second);
			} else {
				emit_run(r_positions, line.axis, line.first, line.second, merged);
				merged = next_run;
			}
		}
		emit_run(r_positions, line.axis, line.first, line.second, merged);
	}
	return true;
}

} // namespace lve

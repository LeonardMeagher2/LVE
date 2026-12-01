# Dependencies

This document maps what depends on what in the editor and in the native library. One graph shows the layers from a tool to godot-cpp. Two graphs show the native surface, with the argument count and the result shape of every kernel. One graph shows which test holds which kernel in place. One graph shows where the same work exists more than once. The last section lists the changes that the graphs make easy to justify.

## How to read this

- Every node names a real file, class, method, or namespace. Read the file before you change an edge.
- Edge labels name the data that crosses. `Array` means a Godot `Array` of `Packed*` arrays or a `Callable`. `Ptr` means a raw pointer into a packed array.
- Counts and shapes come from the source. `13 -> 16` means 13 arguments and 16 result slots.
- Line numbers are current as of this document. A diff will move them.
- A relation that the code does not prove carries a question in the prose. Do not draw it as an edge.

---

## 1. Layers

```mermaid
flowchart TD
  subgraph UI["plugins/ and ui/"]
    ST["StrokeTool"]
    FT["FillTool"]
    WT["WandSelectTool"]
    TT["TerrainTool"]
    SPI["SelectionPlugin"]
    EPL["ExportPlugin"]
    GLTF["GLTFExport.ExportJob"]
  end

  subgraph STATE["Globals/State"]
    STG["State.gd"]
    VF["VoxelFrame"]
    VCS["VoxelChangeSet"]
    VET["VoxelEditTransaction"]
    ES["EditSession"]
    SEL["VoxelSelection"]
    VRS["VoxelRegionSearch"]
    VPK["VoxelPicking"]
  end

  subgraph RENDER["Globals/Rendering and ui/Viewport"]
    VR["VoxelRenderer"]
    VMB["VoxelMeshBuilder"]
    VMMB["VoxelMarchingMeshBuilder"]
    VSF["VoxelSurface"]
    VSM["VoxelMeshSimplifier"]
    VPV["VoxelPreview"]
  end

  K["Globals/Native/Kernels.gd LVENativeKernels"]
  B["native/src/lve_native.cpp LVENative"]

  subgraph CORE["native/src/core"]
    C1["change_set.cpp expand.cpp"]
    C2["greedy.cpp surface.cpp finish.cpp planar.cpp"]
    C3["marching.cpp simplify.cpp"]
    C4["snapshot.cpp outline.cpp pick.cpp region.cpp spray.cpp"]
    C5["terrain.cpp gif.cpp"]
  end

  GC["godot-cpp bindings"]
  STD["C++ standard library"]
  ENG["Godot 4.7 engine"]

  ST -->|"VoxelFrame Chunk objects"| VF
  FT -->|"Dictionary Vector3i to PackedFloat32Array"| VCS
  WT -->|"VoxelSelection typed object"| SEL
  TT -->|"packed step arrays"| K
  SPI -->|"VoxelSelection reference"| VPV
  EPL -->|"VoxelFrame frames"| GLTF
  GLTF -->|"mesh arrays"| VSM

  STG -->|"signals with Vector3i lists"| VR
  VF -->|"chunk Dictionary snapshot"| VR
  VET -->|"chunk Dictionary captures"| ES

  VF -->|"PackedInt32Array grid, sparse slots"| K
  VCS -->|"PackedInt32Array offsets and centers"| K
  VRS -->|"Array of PackedInt32Array grids"| K
  VPK -->|"Vector3 ray, AABB bounds"| K
  VMB -->|"PackedColorArray padded cells"| K
  VMMB -->|"PackedByteArray occupancy"| K
  VSF -->|"PackedInt32Array group records"| K
  VSM -->|"PackedVector3Array positions"| K
  VPV -->|"PackedInt32Array masks, Callable"| K
  VR -->|"mesh arrays, no kernel call"| VMB
  VR -->|"mesh arrays, no kernel call"| VMMB

  K -->|"Array of Packed arrays, Callable"| B
  B -->|"Ptr into packed arrays, std vector"| CORE
  B -->|"PackedXArray, Variant, Callable"| GC
  GC -->|"class registration, engine calls"| ENG
  CORE -->|"no engine header, C++ standard library only"| STD
  CORE -.->|"no Godot header, no Godot object"| ENG
```

The core kernels hold no Godot type. `native/src/core/*.cpp` includes only `vector`, `cstdint`, `cstring`, `cmath`, `algorithm`, `unordered_map`, `unordered_set`, `map`, `array`, `limits`, `utility`, `cstddef`, and its own headers. No file under `native/src/core/` includes `godot_cpp/`. The files outside that folder do: `lve_native.cpp`, `lve_native.h`, `register_types.cpp` and `register_types.h`.

The renderer depends on the mesh builders, not on `Kernels.gd`. `VoxelRenderer._launch_surface` builds a `VoxelMeshBuilder` or a `VoxelMarchingMeshBuilder` and starts it on `WorkerThreadPool`. The builder is the last GDScript object before the kernel.

`VoxelSurface` depends on `VoxelAtlas` for the patch layout and on the `Kernels.gd` UV and finish calls. `VoxelSurface._native_polygons` has no fallback. `VoxelPlanarRegion.triangulate` serves the unit-square groups at runtime, and `tests/planar_cleanup_reference.gd` is the oracle in `planar_geometry`.

Every plugin is one folder under `plugins/` and one `VoxelPlugin` script. `PluginHost` adds each one under `/root` and gives it an `EditorContext`. A tool reaches the document through the `State` autoload. It marks changed chunks with `State.chunks_changed` and `State.cells_changed`, and `VoxelRenderer` listens to both. A tool reads its camera from its own viewport in `VoxelTool._ray` and `VoxelTool._forward`. The export plugin is the exception: `ExportPlugin` owns a `GLTFExport.ExportJob` and a `GifEncoder`, and it drives `VoxelRenderer` inside a `SubViewport` for the sprite and GIF sheets.

The MCP server is another caller of the same tools. It reaches `State`, the current tool and the renderer by the same path. See [MCP.md](MCP.md). It is not a separate layer.

---

## 2. The native surface

The graph below is the one to simplify. Each kernel node shows its argument count and its result shape. A result shape such as `13 [0]=done 1..12 arrays` tells a reader that the caller must know twelve index positions by memory.

### 2.1 State, query, and terrain kernels

```mermaid
flowchart LR
  subgraph WRITE["write path"]
    VF["VoxelFrame._apply_changes_native"]
    VCS["VoxelChangeSet._add_offsets"]
  end
  subgraph QUERY["query path"]
    VRS["VoxelRegionSearch._native_find"]
    VPK["VoxelPicking._native_ray_voxel"]
    VPV["VoxelPreview._native_outline"]
    SOI["SprayOccupancyIndex._native_candidates"]
  end
  subgraph TERRAIN["terrain path"]
    TPV["TerrainPreview._native_sample_map"]
    TPS["TerrainPreview._native_smooth_fields"]
    TPR["TerrainPrep._native_collect_steps"]
    TTB["TerrainTool._apply_build_samples_native"]
    TGB["TerrainGeometry.surface_batch"]
    TGA["TerrainGeometry._native_surface_along"]
  end

  VF -->|"13 args"| ACS["apply_change_set: 13 -> 12 slots"]
  VCS -->|"11 args"| EXO["expand_offsets: 11 -> 5 slots"]
  VRS -->|"13 args"| SRE["search_region: 13 -> 2 done and flat cells"]
  VPK -->|"10 args"| RVX["ray_voxel: 10 -> 3 hit, cell, entry"]
  VPV -->|"3 args"| BOL["build_outline: 3 -> 2 done and vertices"]
  SOI -->|"8 args"| SPC["spray_candidates: 8 -> 3 done, cells, 4 stats"]
  TPV -->|"29 args"| TSM["terrain_sample_map: 29 -> 13 slots, nine 3-strided arrays"]
  TPS -->|"11 args"| TSF["terrain_smooth_fields: 11 -> 5 done, starts, counts, cells, weights"]
  TPR -->|"10 args"| TCS["terrain_collect_steps: 10 -> 9 count, eight arrays"]
  TTB -->|"19 args"| TBS["terrain_build_steps: 19 -> 3 done, writes 4N, results 6N"]
  TGB -->|"8 args"| TSB["terrain_surface_batch: 8 -> 1 records 4N"]
  TGA -->|"8 args"| TSA["terrain_surface_along: 8 -> 2 found and cell"]
```

`terrain_sample_map` is the widest call in the library. `Globals/Native/Kernels.gd` line 209 names the 29 parameters. `native/src/lve_native.cpp` line 1150 repeats them as typed parameters. Lines 1152 to 1167 hold sixteen size checks between them, and line 1170 holds the axis and depth range check. Seventeen of the 29 are `Packed*` arrays. `TerrainPreview._native_sample_map` rebuilds thirteen of them on every call, from its field loop and its three known maps. It takes the three disk arrays from `_weighted_disk`, which caches them by radius and falloff.

`apply_change_set` returns 12 slots at `native/src/lve_native.cpp` lines 1621 to 1632. `Globals/State/Document/VoxelFrame.gd` reads all of them at lines 948 to 977. The constant flag, the two always-empty sparse arrays and the repeated `occupied == 0` flag are gone.

`expand_offsets` returns five slots after a successful call, and seven when the job cancels. The cancel shape puts empty placeholders in slots 1 to 4, and `VoxelChangeSet._add_offsets` reads none of them, because slot 0 is false. The two shapes are one hazard for the next caller.

### 2.2 Mesh and export kernels

```mermaid
flowchart LR
  subgraph MESH["mesh path"]
    VMB["VoxelMeshBuilder._native_snapshot"]
    NG["VoxelMeshBuilder._native_greedy"]
    NS["VoxelSurface.run_native"]
    NF["VoxelSurface._native_finish"]
    NU["VoxelSurface._native_uvs"]
    NP["VoxelSurface._native_polygons"]
    NL["VoxelSurface planar loops"]
    NM["VoxelMarchingMeshBuilder._native_surface"]
  end
  subgraph EXPO["export path"]
    SIM["VoxelMeshSimplifier four kernels"]
    GIF["GifEncoder"]
  end
  subgraph PROBE["probe"]
    CV["tests/native_probe.gd"]
  end

  VMB -->|"10 args"| BSN["build_snapshot: 10 -> 5 colors, ids, materials, planes, reads"]
  NG -->|"5 args"| BGR["build_greedy: 5 -> 4 positions, normals, colors, indices"]
  NS -->|"5 args"| BSU["build_surface: 5 -> 6 positions, normals, indices, patch ids, patch materials, 3 stats"]
  NF -->|"6 args"| FSU["finish_surface: 6 -> 4 positions, normals, indices, patch ids"]
  NU -->|"4 args"| AUV["assign_uvs: 4 -> PackedVector2Array"]
  NP -->|"5 args"| RPO["region_polygons: 5 -> 6 points, indices, 4 offset tables"]
  NL -->|"1 arg"| PLO["planar_loops: 1 -> 2 points, counts"]
  NM -->|"11 args"| BMA["build_marching: 11 -> 7 slots"]
  SIM -->|"8 args"| DSU["dissolve_surface: 8 -> 5"]
  SIM -->|"7 args"| MPR["merge_planar_regions: 7 -> 5"]
  SIM -->|"7 args"| DCL["dissolve_collinear: 7 -> 5"]
  SIM -->|"7 args"| DCP["dissolve_coplanar: 7 -> 5"]
  GIF -->|"2 args"| GLZ["gif_lzw_encode: 2 -> PackedByteArray"]
  GIF -->|"5 args"| GID["gif_index_image: 5 -> PackedByteArray"]
  CV -->|"1 arg"| CNT["count_values: 1 -> int"]
```

The simplifier kernels share one result shape. All four return positions, normals, colors, indices, materials in that order, so `VoxelMeshSimplifier` unpacks the same five slots four times. `native/src/lve_native.cpp` writes that shape three times: once inline in `dissolve_surface` at lines 1686 to 1690, once inline in `merge_planar_regions` at lines 1744 to 1748, and once in the `simplify_output` helper at line 1752. `dissolve_collinear` and `dissolve_coplanar` use the helper.

`build_surface` returns 6 slots. `VoxelSurface.run_native` stores slot 3 in `Mesh.ARRAY_TEX_UV` as patch ids, and `VoxelSurface._finish_uvs` replaces them with the `assign_uvs` output.

`build_marching` returns 7 slots. The constant first slot is gone, so `VoxelMarchingMeshBuilder._native_surface` starts at `result[0]`.

---

## 3. Tests

```mermaid
flowchart TD
  subgraph PARITY["parity scenes in tests/"]
    RSP["region_search_parity"]
    OLP["outline_parity"]
    ERP["erase_parity"]
    MRP["mesher_read_parity"]
    PGE["planar_geometry"]
    TER["terrain_normals"]
    TEN["terrain_occupancy"]
    SPC["spray_perf"]
    SKP["surface_key"]
  end
  subgraph REFERENCE["frozen GDScript oracles in tests/"]
    R1["region_search_reference.gd"]
    R2["outline_reference.gd"]
    R3["erase_reference.gd"]
    R4["mesher_read_reference.gd"]
    R5["planar_cleanup_reference.gd"]
    R6["terrain_occupancy_reference.gd"]
    R7["spray_reference.gd"]
    R8["surface_key_reference.gd"]
  end
  subgraph FALLBACK["live GDScript fallbacks"]
    F1["TerrainPreview._sample_map_body"]
    F2["TerrainPreview._smooth_fields_body"]
    F3["TerrainGeometry._surface_along_body"]
    F4["TerrainTool._apply_samples_body"]
    F5["SprayOccupancyIndex._build_indexed"]
    F6["VoxelSurface._finish and _finish_uvs"]
  end
  subgraph GOLDEN["tests/golden"]
    CAP["capture_native.gd"]
    GA["outline.json"]
    GB["picking.json"]
    GC["marching.json"]
    GD["simplify.json"]
    GE["gif.json"]
    GF["change_set.json"]
    GG["mesher.json"]
    GN["golden_native"]
  end
  subgraph BENCH["tests/benchmarks"]
    SW["stroke_write"]
    MSP["mesher_phases"]
    MSU["marching_surface"]
    MPI["mesh_parallel"]
    TLC["terrain_latency"]
    SLC["spray_latency"]
    RCL["renderer_cycle"]
    ECL["export_cost"]
  end

  RSP --> R1
  OLP --> R2
  ERP --> R3
  MRP --> R4
  PGE --> R5
  TEN --> R6
  SPC --> R7
  SKP --> R8

  TER --> F1
  TER --> F2
  TER --> F3
  PGE --> F6

  CAP -->|"writes"| GA
  CAP -->|"writes"| GB
  CAP -->|"writes"| GC
  CAP -->|"writes"| GD
  CAP -->|"writes"| GE
  CAP -->|"writes"| GF
  CAP -->|"writes"| GG
  GN -->|"compares"| GA
  GN -->|"compares"| GB
  GN -->|"compares"| GC
  GN -->|"compares"| GD
  GN -->|"compares"| GE
  GN -->|"compares"| GF
  GN -->|"compares"| GG

  MSP --> R4
  TLC --> R6
```

The parity scenes compare a native result with a frozen GDScript oracle. The oracle is a copy that must not name the production class. `tests/erase_parity.gd` line 107, `tests/outline_parity.gd` line 266, `tests/region_search_parity.gd` line 107, `tests/terrain_occupancy.gd` line 46 and `tests/spray_perf.gd` line 143 read the oracle source and check that it never calls the production class and still declares the helpers it reuses. They do not hash the file. The comparison itself runs both paths on the same input.

Seven golden files pin the native output. `tests/golden/capture_native.gd` writes them with the current native code and makes no comparison. `tests/golden_native.gd` reads them and compares a 64-bit hash of each production entry point with the stored hash:

| File | Pins | Cases |
| --- | --- | --- |
| `outline.json` | `build_outline` vertices for nine selections | 9 |
| `picking.json` | `ray_voxel` hit, cell and entry face for four frames | 4 |
| `marching.json` | `build_marching` arrays, materials and atlas per flag set | 189 |
| `simplify.json` | the four simplifier passes | 20 |
| `gif.json` | `gif_index_image`, `gif_lzw_encode` and the whole file | 1 |
| `change_set.json` | `apply_change_set` chunk grids and materials | 45 |
| `mesher.json` | `build_snapshot`, `build_greedy`, `build_surface`, `finish_surface` and `assign_uvs` through `VoxelMeshBuilder` | 64 |

`planar_geometry` covers the two region kernels. `_planar_native` compares `planar_loops` with `VoxelPlanarRegion.raw_loops`, and `_planar_native_polygons` compares `region_polygons` with `VoxelPlanarRegion.triangulate`.

`count_values` has no golden. `tests/native_probe.gd` covers it.

Nine paths carry a GDScript body next to the kernel. Five are in `plugins/Terrain/`: the sample map and the smooth fields in `TerrainPreview`, the surface walk in `TerrainGeometry`, the step walk in `TerrainTool`, and the step grouping in `TerrainPrep.collect_steps`. `SprayOccupancyIndex._build_indexed` serves the spray candidates. `VoxelSurface` keeps three: the vertex loop in `_finish`, `_finish_uvs`, and `_group_loops`, which calls `VoxelPlanarRegion.raw_loops` when `planar_loops` returns nothing. `terrain_normals` compares three of the terrain bodies directly. The other six have no direct comparison.

`VoxelMeshBuilder._native_snapshot` returns an empty array when the library is missing, and `_snapshot` pushes an error. `run` then reads `snapshot[0]` at `Globals/Rendering/VoxelMeshBuilder.gd` line 48. `VoxelMeshBuilder._greedy_dense` pushes the same error and returns the empty result, so a blocky mesh also needs the library. `build_greedy` and `build_snapshot` have no fallback.

### 3.1 The test kit

`addons/test_kit/run.gd` finds every `*.test.tscn` under `res://`, reads the case names from each root script with `addons/test_kit/test_case.gd`, and runs the scenes in one process. It writes reports to `res://.tests/` and exits non-zero when a scene fails. It stops after three failed scenes. A name on the command line selects a scene, and a case name selects one case. `addons/test_kit/selfcheck.gd` tests the kit itself.

`tests/test.gd` extends `addons/test_kit/test_case.gd` by path. It resets the document, the palette, the slice, the symmetry and every tool settings resource before each case. A scene that needs the editor inherits `tests/test_base.tscn`, whose `Main` child wires the viewport. A case that records no check fails.

No workflow runs the suite. `.github/workflows/build-presets.yml` builds the native library with `scons` and exports each runnable preset. It does not run `addons/test_kit/run.gd`, so a change is not gated by the tests.

---

## 4. Duplication

```mermaid
flowchart TD
  subgraph CPP["inside native/src/core"]
    M1["marching.cpp:26-31 dissolve constants"]
    M2["marching.cpp:90-199 Vec2 Vec3 Vec3i Col and operators"]
    M3["marching.cpp:841-857 dissolve state"]
    S1["simplify.cpp:52-165 Vec2 Vec3 Vec3i Col and operators"]
    S2["simplify.cpp:1238 merge_planar"]
    S3["simplify.cpp:1623 dissolve_straight"]
    S4["simplify.cpp:1739 dissolve_flat_faces"]
    U1["surface.cpp:182 append_unit_square"]
    U2["planar.cpp:761 unit_faces"]
    U3["planar.cpp:778 unit_square_faces"]
    R1["surface.cpp:39 round_double"]
    R2["finish.cpp:112 round_half_away"]
    R3["marching.cpp:181 round_int"]
    F1["finish.cpp:126 finish_surface"]
    L1["lve_native.cpp:1910 build_surface calls finish_surface"]
    L2["lve_native.cpp:236 finish_surface binding"]
  end

  subgraph GD["GDScript copies"]
    G1["VoxelMarchingMeshBuilder.gd:52-58 dissolve constants"]
    G5["VoxelSurface.gd:397 _native_finish rebuilds records"]
    G6["VoxelSurface.gd unit-loop groups use REGION"]
  end

  M1 -.->|"same six values"| G1
  M2 -.->|"same math, 110 lines each"| S1
  M3 -.->|"same vertex dissolve"| S3
  M3 -.->|"same vertex dissolve"| S4
  F1 --> L1
  F1 --> L2
  L1 -.->|"records rebuilt in GDScript"| G5
  U1 -.->|"same quad, other winding"| U2
  U1 -.->|"same quad, other winding"| U3
  R1 -.->|"three rounding rules"| R2
  R2 -.->|"three rounding rules"| R3
```

`marching.cpp` and `simplify.cpp` each carry a private copy of the same small vector library. Both define `Vec2`, `Vec3`, `Vec3i`, `Col`, the arithmetic operators, `dot`, `cross`, `length`, `normalized`, `position_key`, and `clampd`. `marching.cpp` lines 90 to 199 and `simplify.cpp` lines 52 to 165 hold the two copies.

`marching.cpp` and `simplify.cpp` also both remove vertices to flatten a surface. `marching.cpp` keeps the state in the `dissolve_*` members at lines 841 to 857. `simplify.cpp` has `dissolve_straight` at 1623 and `dissolve_flat_faces` at 1739. Six `DISSOLVE_*` constants appear in `marching.cpp` lines 26 to 31, and seven in `VoxelMarchingMeshBuilder.gd` lines 52 to 58. Only `DISSOLVE_LINK_LIMIT` is read from the GDScript copy, at line 98. `VoxelMeshSimplifier.gd` lines 4 to 6 hold a third copy of three of them.

A unit square polygon is written three times. `surface.cpp` line 182 emits corners `3,0,1,1,2,3`. `planar.cpp` line 773 emits `0,1,2,0,2,3`. `planar.cpp` line 784 emits `3,0,1,1,2,3`. Two winding conventions describe the same quad.

`finish_surface` has one implementation, at `finish.cpp` line 126. The duplication sits above it. `build_surface` finishes a plan internally. `VoxelSurface._native_finish` rebuilds the group and polygon records in GDScript and then calls the `finish_surface` binding. Both doors end in the same C++ loop, and the second one pays for a second pass over the same face hits.

---

## 5. Simplification targets

The table ranks the targets by value over risk. Value is what the change removes. Risk is the chance that it alters output. Every row names the check that proves the output did not change. A row with no proof is not ready to start.

| # | Target | Evidence | Change | Proof | Risk |
| --- | --- | --- | --- | --- | --- |
| 1 | A dead write fallback calls a method that no class defines | `Globals/State/Document/VoxelFrame.gd:907-908` calls `start.apply_changes(...)`. The only definition is `tests/erase_reference.gd:67` | Delete the branch and `_change_set_chunk_dictionary` at `:980-990`. Report the missing library instead | `erase_parity`, `fill_wand`, `paint_strokes`, `change_set.json` (45 cases) | Low. The branch runs only when the kernel returns nothing, and it raises an error today |
| 2 | Two test scenes measure methods that were deleted | `tests/planar_geometry.gd:384` calls `_collect_groups` and `:411` calls `run_groups`. `tests/normal_geometry.gd:220` calls `_collect_groups` and `:223` calls `run_groups` | Point the timing steps at `VoxelSurface._finish` and at `tests/planar_cleanup_surface_reference.gd`. Delete the dead step | Run both scenes and require no `SCRIPT ERROR` line | Low. Both steps record no check today, so they cannot fail |
| 3 | `expand_offsets` returns two shapes | `native/src/lve_native.cpp:2063-2069` returns seven slots, `:2099-2103` returns five | Return five slots on both paths. Keep the cancel flag in slot 0 | `fill_wand` cancel case, `change_set.json` | Low. The caller reads slots 1 to 4 and ignores the rest |
| 4 | The test runner stops after three failed scenes | `addons/test_kit/run.gd:6` sets `MAX_FAILURES := 3` | Run every scene and report all failures, or take a skip list of the six known headless failures | A full run reaches all 187 scenes and names every failure | Low. A bare run stops after the third failure and never reaches a native scene |
| 5 | `terrain_sample_map` takes 29 positional arguments | `Globals/Native/Kernels.gd:209`, `native/src/lve_native.cpp:1150`, sixteen size checks at `:1152-1167`, thirteen rebuilt arrays at `plugins/Terrain/TerrainPreview.gd:140-187` | One request object, or one packed buffer per group | `terrain_normals` `sample_map_parity`, `terrain_sample_ownership` | High. The kernel reads eleven pointer and length pairs. A struct must keep the same sixteen checks |
| 6 | Nine GDScript bodies sit behind a kernel, and six have no direct test | `TerrainPreview._sample_map_body` and `_smooth_fields_body`, `TerrainGeometry._surface_along_body`, `TerrainTool._apply_samples_body`, `TerrainPrep.collect_steps`, `SprayOccupancyIndex._build_indexed`, `VoxelSurface._finish`, `_finish_uvs` and `_group_loops` | Keep each body. Add a test hook that clears the cached `_available` in `Kernels.gd`, then compare every body with its kernel | `terrain_normals` covers three. The hook extends that to nine | Medium. The bodies must stay, because the editor can start with a stale library |
| 7 | The chunk grid view is rebuilt by seven modules | `VoxelChangeSet.gd:163`, `VoxelPicking.gd:147`, `VoxelRegionSearch.gd:140`, `TerrainGeometry.gd:261`, `VoxelMeshBuilder.gd:284`, `PrimitiveField.gd:804`, `VoxelFrame.gd:941` | One `Chunk.packed_view()`, or one cached view keyed by `voxel_revision` | `change_set.json`, `mesher.json`, `picking.json`, `region_search_parity` | Medium. A cache must follow every write. `voxel_revision` already stamps it |
| 8 | Twenty-seven kernels repeat one prologue | `Globals/Native/Kernels.gd` has 334 lines, 27 `if not available()` guards and 27 result type checks | One guard helper that returns the singleton, and one unwrap helper per result type | `golden_native`, `native_probe` | Medium. A missing library must still report once, with the build command |
| 9 | `VoxelSurface` holds seven jobs in 805 lines | the finish loop `:185-357`, the native bridge and the planar cleanup `:359-681`, the UV pass `:772-805` | Split the planar cleanup, the finish and the UV pass into three files | `mesher.json` (64 cases), `planar_geometry` region cases | High. The renderer and two exports call these statics |
| 10 | `16` and `9` are restated in six headers | `16` at `mesh_data.h:8`, `change_set.h:8`, `region.h:8`, `expand.h:8`, `terrain.h:8`, `spray.h:8`. `9` at `mesh_data.h:9`, `change_set.h:10`, `region.h:10` | One header that the others include | `probe()` and the version gate | High. This is the storage format. A mismatch corrupts saved files |
| 11 | Vector math copied in two kernels | `marching.cpp:90-197`, `simplify.cpp:52-147`. 72 of the 87 non-empty lines in the first copy appear in the second | One `native/src/core/vec_math.h` | `marching.json` (189 cases), `simplify.json` (20) | Medium. `normalized` differs on a zero vector. Check it before you merge |
| 12 | Vertex dissolve implemented twice | `marching.cpp:841-857`, `simplify.cpp:1623` and `:1739` | One rule with two thin adapters | `marching_dissolve` | High. This is the visual quality path |
| 13 | Three rounding helpers for one rule | `surface.cpp:39`, `marching.cpp:181`, `finish.cpp:112` | One helper | `mesher.json` vertex hashes | Low. The three must agree on a tie |
| 14 | A unit square is emitted in three places | `surface.cpp:182` and `planar.cpp:784` both emit `3,0,1,1,2,3`. `planar.cpp:773` emits `0,1,2,0,2,3` | One emitter with one documented winding | `mesher.json`, `planar_geometry` region cases | Medium. A swapped winding flips the face |
| 15 | The atlas block is copied inside one function | `Globals/Rendering/VoxelMeshBuilder.gd:74-80` and `:106-113` | One helper | `mesher.json` atlas and `geometry_bytes` hashes | Low. The two copies are identical today |

### 5.1 Considered and dropped

- The surface key is already content based and cached. `Chunk.content_key` returns its stored value while `voxel_revision` holds, so `_signature` pays one cache hit per neighbor, not a 4096-cell hash. A revision stamp would not remove that call.
- The mask and sample sizes are two values, and `probe()` compares the library version on every run. A shared header would not prevent a stale library, which is the real failure.
- The two doors to `finish_surface` are not equal. The second door serves a projected surface, which the blocky export builds, and a missing library. It is not a copy of the first.
- The six unused GDScript dissolve constants need a delete, not a unification. Six of the seven in `VoxelMarchingMeshBuilder.gd` are never read.
- The per-kernel `available()` type check costs one branch. No measurement shows it matters.

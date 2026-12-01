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

Six paths carry a GDScript body next to the kernel. The terrain sample map, the terrain smooth fields, the terrain surface walk and the terrain step walk keep theirs in `plugins/Terrain/`. The spray candidate index keeps `SprayOccupancyIndex._build_indexed`. The surface finish and UV pass keep `VoxelSurface._finish` and `_finish_uvs`. `terrain_normals` compares three of the terrain bodies directly, and `planar_geometry` compares `VoxelSurface._finish` with a frozen surface oracle.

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
    G1["VoxelMarchingMeshBuilder.gd:53-58 dissolve constants"]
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

`marching.cpp` and `simplify.cpp` also both remove vertices to flatten a surface. `marching.cpp` keeps the state in the `dissolve_*` members at lines 841 to 857. `simplify.cpp` has `dissolve_straight` at 1623 and `dissolve_flat_faces` at 1739. The six `DISSOLVE_*` constants appear in `marching.cpp` lines 26 to 31 and again in `VoxelMarchingMeshBuilder.gd` lines 53 to 58.

A unit square polygon is written three times. `surface.cpp` line 182 emits corners `3,0,1,1,2,3`. `planar.cpp` line 773 emits `0,1,2,0,2,3`. `planar.cpp` line 784 emits `3,0,1,1,2,3`. Two winding conventions describe the same quad.

`finish_surface` has one implementation, at `finish.cpp` line 126. The duplication sits above it. `build_surface` finishes a plan internally. `VoxelSurface._native_finish` rebuilds the group and polygon records in GDScript and then calls the `finish_surface` binding. Both doors end in the same C++ loop, and the second one pays for a second pass over the same face hits.

---

## 5. Simplification targets

| Target | File and line | What it costs today | What removing it buys | Risk |
| --- | --- | --- | --- | --- |
| `terrain_sample_map` takes 29 positional arguments | `Globals/Native/Kernels.gd:209`, `native/src/lve_native.cpp:1150` | Thirteen packed arrays are rebuilt for every dab, `plugins/Terrain/TerrainPreview.gd:140-187`. Sixteen size checks run on every call, `native/src/lve_native.cpp:1152-1167` | One `TerrainSampleRequest` object or one packed buffer per group. The call becomes readable and the rebuild becomes one loop | High. The kernel reads eleven pointer and length pairs. A struct must keep the same sixteen checks or a bad call writes out of bounds |
| `available()` guard repeated in every kernel | `Globals/Native/Kernels.gd:13-327`, plus 18 call sites outside the tests | Every kernel repeats the same prologue, the same `_report_missing` call, and the same result type check. Seven of the 18 callers hand the call to a GDScript body | One load check at startup and one shared guard in the facade. The 27 kernel bodies keep only the binding call and the unpack | Medium. A missing library must still fail with one clear message, not one per call |
| Surface key hashes whole chunks | `ui/Viewport/VoxelRenderer.gd:318-338`, `Globals/State/Document/VoxelFrame.gd:545-556` | `_signature` calls `content_key` for up to 27 neighbors. Each miss hashes 4096 ints plus the material table | A revision stamp per chunk, bumped by `set_change_set`. The request becomes O(neighbors) instead of O(neighbors times 4096) | Medium. The cache key must stay content based. Two chunks with the same revision but different content must never share a key |
| Six dissolve constants in two languages | `native/src/core/marching.cpp:26-31`, `Globals/Rendering/VoxelMarchingMeshBuilder.gd:53-58` | Six values must change in two files or the two copies disagree | One source, generated or exported by a getter | Low. The golden marching file would catch a drift, but only after the change |
| Vector math copied in two kernels | `native/src/core/marching.cpp:90-199`, `native/src/core/simplify.cpp:52-165` | About 110 duplicated lines per file, and two chances to fix a `cross` bug | One `native/src/core/vec_math.h` shared by the two files | Medium. The two copies are not identical in every helper. Diff them before you merge |
| Unit square polygon written three times | `native/src/core/surface.cpp:182`, `native/src/core/planar.cpp:773`, `native/src/core/planar.cpp:784` | Three code paths, two winding orders, one shape | One emitter with one documented winding | Medium. The winding order is visible in the mesh. A swap flips the face |
| Vertex dissolve in two kernels | `native/src/core/marching.cpp:841-857`, `native/src/core/simplify.cpp:1623` and `:1739` | Two implementations of the same removal rule, in different data layouts | One rule, two thin adapters | High. This is the visual quality path. Compare on the marching dissolve tests, `tests/marching_dissolve.gd` |
| `finish_surface` reached by two doors | `native/src/lve_native.cpp:1910` and `:236`, `Globals/Rendering/VoxelSurface.gd:397` | The chunk path uses the native door. The GDScript door remains for a projected surface, which the blocky export builds, and for a missing library | One mesh door for the native path, and the record rebuild only for previews | Low. `VoxelSurface.run_groups` is gone |
| Chunk size and material stride in two languages | `Globals/State/Document/VoxelFrame.gd:16` and `:30`, `native/src/core/mesh_data.h:8-9`, `native/src/core/change_set.h:8` and `:10`, `native/src/core/region.h:8` and `:10` | `16` and `9` are restated in four headers and one script. A change to either breaks the extension silently | One generated header plus one GDScript constant, checked by `probe()` | High. This is the storage format. A mismatch corrupts saved files |
| Mask and sample sizes in two languages | `Globals/Rendering/VoxelPreview.gd:13`, `native/src/lve_native.cpp:579`, `Globals/Rendering/VoxelMarchingMeshBuilder.gd:7`, `native/src/core/marching.h:10` and `:13` | The 16 by 16 mask, the 4096 pick cells, the sample padding 3, and the present count 27 are all restated | One shared header, or a `native_version` bump that states the contract | Medium. `LVE_NATIVE_VERSION` already exists at `native/src/lve_native.cpp:29` and the tests gate on it |

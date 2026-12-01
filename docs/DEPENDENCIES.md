# Dependencies

This document maps what depends on what in the editor and in the native library. The first graph shows the layers from a tool to godot-cpp. The second graph shows the native surface, with the argument count and the result shape of every kernel. The third graph shows which test holds which kernel in place. The fourth graph shows where the same work exists more than once. The last section lists the changes that the graphs make easy to justify.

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
  TT -->|"Array of step Dictionaries"| VF
  SPI -->|"VoxelSelection reference"| VPV
  EPL -->|"Array of VoxelFrame frames"| VSM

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
  CORE -->|"only vector, cstdint, cmath, unordered_map"| STD
  CORE -.->|"no Godot header, no Godot object"| ENG
```

The core kernels hold no Godot type. `native/src/core/*.cpp` includes only `vector`, `cstdint`, `cstring`, `cmath`, `algorithm`, `unordered_map`, `unordered_set`, `map`, `array`, `limits`, `utility`, `cstddef`, and its own headers. `lve_native.cpp` is the only file that includes `godot_cpp/`.

The renderer depends on the mesh builders, not on `Kernels.gd`. `VoxelRenderer._launch_surface` builds a `VoxelMeshBuilder` or a `VoxelMarchingMeshBuilder` and starts it on `WorkerThreadPool`. The builder is the last GDScript object before the kernel.

`VoxelSurface` depends on `VoxelAtlas` for the patch layout and on the `Kernels.gd` UV and finish calls. `VoxelSurface._native_polygons` falls back to `VoxelPlanarRegion.triangulate`, so `VoxelPlanarRegion` is a second triangulation path beside `planar.cpp`.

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

  VF -->|"13 args"| ACS["apply_change_set: 13 -> 16 slots, caller reads 12"]
  VCS -->|"11 args"| EXO["expand_offsets: 11 -> 7 slots, caller reads 5"]
  VRS -->|"13 args"| SRE["search_region: 13 -> 2 done and flat cells"]
  VPK -->|"10 args"| RVX["ray_voxel: 10 -> 3 hit, cell, entry"]
  VPV -->|"3 args"| BOL["build_outline: 3 -> 2 done and vertices"]
  SOI -->|"8 args"| SPC["spray_candidates: 8 -> 3 done, cells, 4 stats"]
  TPV -->|"29 args"| TSM["terrain_sample_map: 29 -> 13 slots, 6 strided arrays"]
  TPS -->|"11 args"| TSF["terrain_smooth_fields: 11 -> 5 done, starts, counts, cells, weights"]
  TPR -->|"10 args"| TCS["terrain_collect_steps: 10 -> 9 count, 7 arrays, steps"]
  TTB -->|"19 args"| TBS["terrain_build_steps: 19 -> 3 done, writes 4N, results 6N"]
  TGB -->|"8 args"| TSB["terrain_surface_batch: 8 -> 1 records 4N"]
  TGA -->|"8 args"| TSA["terrain_surface_along: 8 -> 2 found and cell"]
```

`terrain_sample_map` is the widest call in the library. `Kernels.gd` line 197 names the 29 parameters. `lve_native.cpp` line 1151 repeats them as typed parameters. Lines 1153 to 1169 hold sixteen size checks between them. Seventeen of the 29 are `Packed*` arrays. `TerrainPreview._native_sample_map` rebuilds ten of them on every call, from its field loop and its three known maps. It takes the three disk arrays from `_weighted_disk`, which caches them by radius and falloff.

`apply_change_set` is the widest result. The 16 slots are appended at `lve_native.cpp` lines 1633 to 1648. `VoxelFrame.gd` reads 12 of them at lines 1198 to 1227. Slot 0 is a constant `true`. Slot 2 and slot 3 are always empty, because `change_set.cpp` line 405 sets `dense` and line 406 returns a full grid. The binding still allocates and appends them. Slot 8 repeats the test `occupied == 0` that slot 5 already answers.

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
  NS -->|"5 args"| BSU["build_surface: 5 -> 6 positions, normals, indices, uvs, patch materials, 3 stats"]
  NF -->|"6 args"| FSU["finish_surface: 6 -> 4 positions, normals, indices, patch ids"]
  NU -->|"4 args"| AUV["assign_uvs: 4 -> PackedVector2Array"]
  NP -->|"5 args"| RPO["region_polygons: 5 -> 6 points, indices, 4 offset tables"]
  NL -->|"1 arg"| PLO["planar_loops: 1 -> 2 points, counts"]
  NM -->|"11 args"| BMA["build_marching: 11 -> 8, slot 0 is the constant 1"]
  SIM -->|"8 args"| DSU["dissolve_surface: 8 -> 5"]
  SIM -->|"7 args"| MPR["merge_planar_regions: 7 -> 5"]
  SIM -->|"7 args"| DCL["dissolve_collinear: 7 -> 5"]
  SIM -->|"7 args"| DCP["dissolve_coplanar: 7 -> 5"]
  GIF -->|"2 args"| GLZ["gif_lzw_encode: 2 -> PackedByteArray"]
  GIF -->|"5 args"| GID["gif_index_image: 5 -> PackedByteArray"]
  CV -->|"1 arg"| CNT["count_values: 1 -> int"]
```

The simplifier kernels share one result shape. All four return positions, normals, colors, indices, materials in that order, so `VoxelMeshSimplifier` unpacks the same five slots four times. `lve_native.cpp` writes that shape three times: once inline in `dissolve_surface`, once inline in `merge_planar_regions`, and once in the `simplify_output` helper at line 1767. `dissolve_collinear` and `dissolve_coplanar` use the helper.

`build_marching` appends a literal `1` at slot 0 (`lve_native.cpp` line 560). No caller reads it. `VoxelMarchingMeshBuilder._native_surface` starts at `result[1]` on line 373.

---

## 3. Tests

```mermaid
flowchart TD
  subgraph PARITY["parity tests in tests/"]
    CSP["change_set_parity"]
    MNP["marching_native_parity"]
    RSP["region_search_parity"]
    OLP["outline_parity"]
    ERP["erase_parity"]
    MRP["mesher_read_parity"]
    NHP["native_hot_paths_parity"]
    EXS["export_simplification"]
    GIF["gif_export"]
    PGE["planar_geometry"]
    TER["terrain_normals"]
    SPC["spray_perf"]
    TEN["terrain_occupancy"]
  end
  subgraph GOLDEN["tests/golden"]
    CAP["capture_native.gd"]
    GOJ["outline.json"]
    GPJ["picking.json"]
    GN["golden_native"]
  end
  subgraph BENCH["tests/benchmarks"]
    SW["stroke_write"]
    MSP["mesher_phases"]
    TLC["terrain_latency"]
    SLC["spray_latency"]
    RCL["renderer_cycle"]
    ECL["export_cost"]
  end
  subgraph TWIN["GDScript twins"]
    T1["Chunk.apply_changes"]
    T2["VoxelMarchingMeshBuilder full body"]
    T3["_find_connected _find_occupied"]
    T4["VoxelPreview._outline_from_masks_reference"]
    T5["VoxelPicking._ray_voxel_reference"]
    T6["VoxelChangeSet._add_offsets_fallback"]
    T7["VoxelSurface._finish and REGION.triangulate"]
    T8["VoxelMeshSimplifier inline bodies"]
    T9["GifEncoder._index_image_reference lzw_encode_reference"]
    T10["TerrainPreview._sample_map_body _smooth_fields_body"]
    T11["TerrainPrep.collect_steps body"]
    T12["TerrainTool._apply_samples_body"]
    T13["TerrainGeometry._surface_along_body"]
    T14["SprayOccupancyIndex._build_indexed"]
    T15["VoxelMeshBuilder._greedy_sparse_reference"]
  end

  CSP --> T1
  MNP --> T2
  RSP --> T3
  OLP --> T4
  NHP --> T4
  NHP --> T5
  ERP --> T1
  MRP --> T7
  EXS --> T8
  GIF --> T9
  PGE --> T7
  TER --> T10
  TER --> T13
  TEN --> T12
  SPC --> T14
  CSP --> T6
  CSP --> T15

  CAP -->|"writes"| GOJ
  CAP -->|"writes"| GPJ
  GN -->|"compares"| GOJ
  GN -->|"compares"| GPJ
  GOJ -.->|"covers build_outline"| T4
  GPJ -.->|"covers ray_voxel"| T5

  SW --> T15
  MSP --> T2
  TLC --> T10
  SLC --> T14
  RCL --> T7
  ECL --> T8
```

`outline_parity`, `erase_parity`, `region_search_parity`, and `terrain_occupancy` compare a hash of the twin file with a stored value. They fail when the twin changes. `tests/erase_parity.gd` line 107 and `tests/region_search_parity.gd` line 107 hold that check.

The golden files cover two kernels only: `build_outline` and `ray_voxel`. `tests/golden/capture_native.gd` refuses to write a file when the native output differs from the twin, so a golden file proves parity at the moment of capture.

Kernels with no twin and no golden: `build_snapshot`, `build_greedy` for dense chunks, and the `count_values` probe. `VoxelMeshBuilder._native_snapshot` returns an empty array when the library is missing, and `_snapshot` pushes an error. The textured mesh path then reads an empty array at `VoxelMeshBuilder.gd` line 48. `VoxelMeshBuilder._greedy_dense` pushes the same error and returns the empty result, so a blocky mesh also needs the library. `build_surface`, `finish_surface`, and `assign_uvs` do keep twins, at `VoxelSurface.gd` lines 235, 441, and 802. Confirm the intended fallback before you remove the library from a build.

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
    L1["lve_native.cpp:1879 build_surface calls finish_surface"]
    L2["lve_native.cpp:236 finish_surface binding"]
  end

  subgraph GD["GDScript twins"]
    G1["VoxelMarchingMeshBuilder.gd:53-58 dissolve constants"]
    G2["VoxelMarchingMeshBuilder.gd full marching body"]
    G3["VoxelMeshSimplifier.gd:61 _dissolve_smooth_vertices"]
    G4["VoxelMeshSimplifier.gd:635 inline merge body"]
    G5["VoxelSurface.gd:412 _native_finish rebuilds records"]
    G6["VoxelSurface.gd:472 _native_polygons vs REGION.triangulate"]
    G7["VoxelPreview.gd:578 outline reference"]
    G8["VoxelPicking.gd:154 ray reference"]
    G9["GifEncoder.gd:77 and 162 reference codecs"]
  end

  M1 -.->|"same six values"| G1
  M2 -.->|"same math, 110 lines each"| S1
  M3 -.->|"same vertex dissolve"| S3
  M3 -.->|"same vertex dissolve"| S4
  S2 -.->|"same fan merge"| G4
  M2 -.->|"same algorithm"| G2
  F1 --> L1
  F1 --> L2
  L1 -.->|"records rebuilt in GDScript"| G5
  U1 -.->|"same quad, other winding"| U2
  U1 -.->|"same quad, other winding"| U3
  R1 -.->|"three rounding rules"| R2
  R2 -.->|"three rounding rules"| R3
  G3 -.-> G5
  G6 -.->|"fallback"| G5
  G7 -.-> G8
  G9 -.-> G1
```

`marching.cpp` and `simplify.cpp` each carry a private copy of the same small vector library. Both define `Vec2`, `Vec3`, `Vec3i`, `Col`, the arithmetic operators, `dot`, `cross`, `length`, `normalized`, `position_key`, and `clampd`. `marching.cpp` lines 90 to 199 and `simplify.cpp` lines 52 to 165 hold the two copies.

`marching.cpp` and `simplify.cpp` also both remove vertices to flatten a surface. `marching.cpp` keeps the state in the `dissolve_*` members at lines 841 to 857. `simplify.cpp` has `dissolve_straight` at 1623 and `dissolve_flat_faces` at 1739. The six `DISSOLVE_*` constants appear in `marching.cpp` lines 26 to 31 and again in `VoxelMarchingMeshBuilder.gd` lines 53 to 58.

A unit square polygon is written three times. `surface.cpp` line 182 emits corners `3,0,1,1,2,3`. `planar.cpp` line 773 emits `0,1,2,0,2,3`. `planar.cpp` line 784 emits `3,0,1,1,2,3`. Two winding conventions describe the same quad.

`finish_surface` has one implementation, at `finish.cpp` line 126. The duplication sits above it. `build_surface` finishes a plan internally. `VoxelSurface._native_finish` rebuilds the group and polygon records in GDScript and then calls the `finish_surface` binding. Both doors end in the same C++ loop, and the second one pays for a second pass over the same face hits.

---

## 5. Simplification targets

| Target | File and line | What it costs today | What removing it buys | Risk |
| --- | --- | --- | --- | --- |
| `terrain_sample_map` takes 29 positional arguments | `Globals/Native/Kernels.gd:197`, `native/src/lve_native.cpp:1151` | Twelve packed arrays are rebuilt for every dab, `TerrainPreview.gd:140-187`. Sixteen size checks run on every call, `lve_native.cpp:1153-1169` | One `TerrainSampleRequest` object or one packed buffer per group. The call becomes readable and the rebuild becomes one loop | High. The kernel reads eleven pointer and length pairs. A struct must keep the same sixteen checks or a bad call writes out of bounds |
| `apply_change_set` returns 16 slots, callers read 12 | `native/src/lve_native.cpp:1633-1648`, `Globals/State/Document/VoxelFrame.gd:1198-1227` | The binding allocates and appends two sparse result arrays that are always empty, because `change_set.cpp:405` always returns a dense grid. Slot 0 is a constant `true`. Slot 8 repeats `occupied == 0` | Four magic indexes less, and two dead allocations per chunk per sample batch | Low. `_apply_changes_native` calls `ensure_dense` before it assigns `result[1]`, so a sparse result was never usable there |
| `expand_offsets` returns 7 slots, callers read 5 | `native/src/lve_native.cpp:2114-2120`, `Globals/State/VoxelChangeSet.gd:127` | Slot 6 hands the caller its own material table back inside the result. Slot 1 is a cancel flag that no caller reads | Two unused slots and a result that hides the real payload behind index arithmetic | Low. Both values are unused. Confirm with a caller grep first |
| `build_marching` slot 0 is a constant `1` | `native/src/lve_native.cpp:560`, `Globals/Rendering/VoxelMarchingMeshBuilder.gd:373` | One `Variant` per surface job, plus a shape that a reader must decode | Result slots start at positions and end at edges | Low. Every reader already skips slot 0 |
| `use_native` flag in three modules plus tests | `VoxelMarchingMeshBuilder.gd:117`, `VoxelMeshSimplifier.gd:12`, `GifEncoder.gd:15`, `tests/marching_native_parity.gd:84` | A per-call branch and a test-only switch that the release path never flips | One code path, one way to test | High order risk. The flag is how the parity tests compare C++ with the twin. Delete the twins first, then the flag |
| `available()` guard repeated in every kernel | `Globals/Native/Kernels.gd:13-322`, plus 18 call sites outside the tests | Every kernel repeats the same prologue, the same `_report_missing` call, and the same result type check | One load check at startup and one shared guard in the facade. The 27 kernel bodies keep only the binding call and the unpack | Medium. A missing library must still fail with one clear message, not one per call |
| Surface key hashes whole chunks | `ui/Viewport/VoxelRenderer.gd:318-338`, `Globals/State/Document/VoxelFrame.gd:545-556` | `_signature` calls `content_key` for up to 27 neighbors. Each miss hashes 4096 ints plus the material table | A revision stamp per chunk, bumped by `set_change_set`. The request becomes O(neighbors) instead of O(neighbors times 4096) | Medium. The cache key must stay content based. Two chunks with the same revision but different content must never share a key |
| Six dissolve constants in two languages | `native/src/core/marching.cpp:26-31`, `Globals/Rendering/VoxelMarchingMeshBuilder.gd:53-58` | Six values must change in two files or the native and the twin disagree | One source, generated or exported by a getter | Low. The parity test would catch a drift, but only after the change |
| Vector math copied in two kernels | `native/src/core/marching.cpp:90-199`, `native/src/core/simplify.cpp:52-165` | About 110 duplicated lines per file, and two chances to fix a `cross` bug | One `native/src/core/vec_math.h` shared by the two files | Medium. The two copies are not identical in every helper. Diff them before you merge |
| Unit square polygon written three times | `native/src/core/surface.cpp:182`, `native/src/core/planar.cpp:773`, `native/src/core/planar.cpp:784` | Three code paths, two winding orders, one shape | One emitter with one documented winding | Medium. The winding order is visible in the mesh. A swap flips the face |
| Vertex dissolve in two kernels | `native/src/core/marching.cpp:841-857`, `native/src/core/simplify.cpp:1623` and `:1739` | Two implementations of the same removal rule, in different data layouts | One rule, two thin adapters | High. This is the visual quality path. Compare on the marching dissolve tests, `tests/marching_dissolve.gd` |
| `finish_surface` reached by two doors | `native/src/lve_native.cpp:1879` and `:236`, `Globals/Rendering/VoxelSurface.gd:412` | The GDScript side rebuilds group and polygon records for a plan the kernel can build itself | One mesh door for the native path, and the record rebuild only for the group fallback | Medium. `run_groups` must keep the two-phase path for the GDScript group collector |
| Chunk size and material stride in two languages | `VoxelFrame.gd:16` and `:30`, `native/src/core/mesh_data.h:8-9`, `change_set.h:8` and `:10`, `region.h:8` and `:10` | `16` and `9` are restated in four headers and one script. A change to either breaks the extension silently | One generated header plus one GDScript constant, checked by `probe()` | High. This is the storage format. A mismatch corrupts saved files |
| Mask and sample sizes in two languages | `VoxelPreview.gd:13`, `lve_native.cpp:579-580`, `VoxelMarchingMeshBuilder.gd:7`, `marching.h:10` and `:13` | The 16 by 16 mask, the 4096 pick cells, the padding 3, and the present count 27 are all restated | One shared header, or a `native_version` bump that states the contract | Medium. `LVE_NATIVE_VERSION` already exists at `lve_native.cpp:29` and the tests gate on it |

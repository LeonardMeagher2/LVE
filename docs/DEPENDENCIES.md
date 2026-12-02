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
    H1["chunk_coords.h seam.h vec_math.h dissolve_rule.h"]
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
  K -.->|"requires native_version 5"| B
  B -->|"Ptr into packed arrays, std vector"| CORE
  B -->|"PackedXArray, Variant, Callable"| GC
  GC -->|"class registration, engine calls"| ENG
  CORE -->|"no engine header, C++ standard library only"| STD
  CORE -.->|"no Godot header, no Godot object"| ENG
```

The core kernels hold no Godot type. `native/src/core/*.cpp` includes only `vector`, `cstdint`, `cstring`, `cmath`, `algorithm`, `unordered_map`, `unordered_set`, `map`, `array`, `limits`, `utility`, `cstddef`, and its own headers. No file under `native/src/core/` includes `godot_cpp/`. The files outside that folder do: `lve_native.cpp`, `lve_native.h`, `register_types.cpp` and `register_types.h`.

The renderer depends on the mesh builders, not on `Kernels.gd`. `VoxelRenderer._launch_surface` builds a `VoxelMeshBuilder` or a `VoxelMarchingMeshBuilder` and starts it on `WorkerThreadPool`. The builder is the last GDScript object before the kernel.

`VoxelSurface` depends on `VoxelAtlas` for the patch layout. `run_native` sends the padded cell arrays to `build_surface` and then finishes the UVs. `build_projected` builds the blocky export surface through `_finish`, which walks the groups in GDScript. The region path, `VoxelSurfaceCleanup._native_polygons`, has no GDScript body, so a missing kernel gives no polygon. `_group_loops` returns the `planar_loops` result only. `_group_polygons` sends a unit-loop group to `VoxelPlanarRegion.triangulate` and every other group to `region_polygons`. The unit-loop group stays in GDScript because the triangulator reuses the prepared loops, and the native call would copy them in and slice each polygon out. `planar_geometry` holds both region kernels.

Every plugin is one folder under `plugins/` and one `VoxelPlugin` script. `PluginHost.add_plugin` sets the plugin context and adds the plugin under `/root`. A tool reaches the document through the `State` autoload. It marks changed chunks with `State.chunks_changed` and `State.cells_changed`, and `VoxelRenderer` listens to both. A tool reads its camera from its own viewport in `VoxelTool._ray` and `VoxelTool._forward`. The export plugin is the exception. `ExportPlugin` owns a `GLTFExport.ExportJob` and a `GifEncoder`. It drives `VoxelRenderer` inside a `SubViewport` for the sprite and GIF sheets.

The MCP server is another caller of the same tools. It reaches `State`, the current tool and the renderer by the same path. See [MCP.md](MCP.md). It is not a separate layer.

---

## 2. The native surface

The graph below is the one to simplify. Each kernel node shows its argument count and its result shape. A result shape such as `13 [0]=done 1..12 arrays` tells a reader that the caller must know twelve index positions by memory.

`Globals/Native/Kernels.gd` line 6 requires native version 5. The binding reports `LVE_NATIVE_VERSION`, which is 5 at `native/src/lve_native.cpp` line 29. A lower version reports the build step. The library is mandatory. `State._ready` calls `available()` first, pushes one error and quits with code 1 when the library is missing. An older library also pushes the version error.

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
  subgraph SAMPLE["sample inputs"]
    SC["TerrainPreview.SurfaceCache"]
    WD["TerrainPreview._weighted_disk"]
  end

  VF -->|"13 args"| ACS["apply_change_set: 13 -> 12 slots"]
  VCS -->|"11 args"| EXO["expand_offsets: 11 -> 5 slots"]
  VRS -->|"13 args"| SRE["search_region: 13 -> 2 done and flat cells"]
  VPK -->|"10 args"| RVX["ray_voxel: 10 -> 3 hit, cell, entry"]
  VPV -->|"3 args"| BOL["build_outline: 3 -> 2 done and vertices"]
  SOI -->|"8 args"| SPC["spray_candidates: 8 -> 3 done, cells, 4 stats"]
  TPV -->|"21 args"| TSM["terrain_sample_map: 21 -> 13 slots, nine 3-strided arrays"]
  TPS -->|"11 args"| TSF["terrain_smooth_fields: 11 -> 5 done, starts, counts, cells, weights"]
  TPR -->|"10 args"| TCS["terrain_collect_steps: 10 -> 9 count, eight arrays"]
  TTB -->|"19 args"| TBS["terrain_build_steps: 19 -> 3 done, writes 4N, results 6N"]
  TGB -->|"8 args"| TSB["terrain_surface_batch: 8 -> 1 records 4N"]
  TGA -->|"8 args"| TSA["terrain_surface_along: 8 -> 2 found and cell"]
  SC -->|"known-key and base records, no repack per dab"| TSM
  WD -->|"three disk arrays, cached by radius and falloff"| TSM
```

`terrain_sample_map` is the widest call in the library, at 21 arguments. `Globals/Native/Kernels.gd` line 210 names them. `native/src/lve_native.cpp` line 1152 repeats them as typed parameters. Lines 1154 to 1161 hold eight group checks, and line 1164 holds the axis and depth range check. The six field channels travel in one `PackedFloat32Array` with stride 18, and the known, known-key and base pairs in stride-6 `PackedInt32Array`s. The kernel reads the interleaved layout through `TerrainSampleArgs`, so the binding copies nothing. `TerrainPreview._native_sample_map` builds the field array and the per-dab known records on each dab. The two stroke-long maps, the known columns and the bases, travel in a `SurfaceCache`. `SurfaceCache.set_surface` writes the packed record in place, so a dab does not repack them. The call takes the three disk arrays from `_weighted_disk`, which caches them by radius and falloff.

`apply_change_set` returns 12 slots at `native/src/lve_native.cpp` lines 1608 to 1619. `Globals/State/Document/VoxelFrame.gd` reads all of them at lines 966 to 995. The constant flag, the two always-empty sparse arrays and the repeated `occupied == 0` flag are gone.

`expand_offsets` returns five slots on both paths. A cancel sets slot 0 to false and leaves the four payload slots empty, so `VoxelChangeSet._add_offsets` returns before it reads them.

### 2.2 Mesh and export kernels

```mermaid
flowchart LR
  subgraph MESH["mesh path"]
    VMB["VoxelMeshBuilder._native_snapshot"]
    NG["VoxelMeshBuilder._native_greedy"]
    NS["VoxelSurface.run_native"]
    NU["VoxelSurfaceUv._native_uvs"]
    NP["VoxelSurfaceCleanup._native_polygons"]
    NL["VoxelSurfaceCleanup planar loops"]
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
  NU -->|"4 args"| AUV["assign_uvs: 4 -> PackedVector2Array"]
  NP -->|"5 args"| RPO["region_polygons: 5 -> 6 points, indices, 4 offset tables"]
  NL -->|"1 arg"| PLO["planar_loops: 1 -> 2 points, counts"]
  NM -->|"11 args"| BMA["build_marching: 11 -> 7 positions, normals, colors, indices, vertex materials, material table, dissolve edges"]
  SIM -->|"8 args"| DSU["dissolve_surface: 8 -> 5"]
  SIM -->|"7 args"| MPR["merge_planar_regions: 7 -> 5"]
  SIM -->|"7 args"| DCL["dissolve_collinear: 7 -> 5"]
  SIM -->|"7 args"| DCP["dissolve_coplanar: 7 -> 5"]
  GIF -->|"2 args"| GLZ["gif_lzw_encode: 2 -> PackedByteArray"]
  GIF -->|"5 args"| GID["gif_index_image: 5 -> PackedByteArray"]
  CV -->|"1 arg"| CNT["count_values: 1 -> int"]
```

The simplifier kernels share one result shape. All four return positions, normals, colors, indices and materials in that order. `native/src/lve_native.cpp` writes that shape three times. The first is inline in `dissolve_surface` at lines 1676 to 1680. The second is inline in `merge_planar_regions` at lines 1734 to 1738. The third is the `simplify_output` helper at lines 1772 to 1776. `dissolve_collinear` and `dissolve_coplanar` use the helper. `VoxelMeshSimplifier` checks that a result holds five slots and returns it. It does not index a slot.

`build_surface` returns 6 slots. `VoxelSurface.run_native` stores slot 3 in `Mesh.ARRAY_TEX_UV` as patch ids, and `_finish_uvs` replaces them with the `assign_uvs` output.

`finish_surface` has no binding. `build_surface` is its only caller, at `native/src/lve_native.cpp` line 1807.

`build_marching` returns 7 slots. The constant first slot is gone, so `VoxelMarchingMeshBuilder._native_surface` starts at `result[0]`. It reads slots 0 to 5, and slot 6, the dissolve edge list, only when `trace_native_edges` is set.

---

## 3. Tests

```mermaid
flowchart TD
  subgraph WRITE["write and query scenes"]
    ERP["erase_parity"]
    PRP["paint_strokes"]
    RSP["region_search_parity"]
    OLP["outline_parity"]
    SPC["spray_perf, spray_search_scaling"]
    PKP["screen_select, selection_interaction, sparse"]
  end
  subgraph MESH["mesh and export scenes"]
    MRP["mesher_read_parity"]
    PGE["planar_geometry"]
    MSC["marching_snapshot, marching_mesh, marching_chunks, marching_material, marching_dissolve, marching_bridge"]
    EXP["export_atlas, export_low_poly, export_simplification, export_smooth_meshing, export_vertex_welding, gltf_export"]
    GEX["gif_export"]
  end
  subgraph FIELD["terrain and probe scenes"]
    TER["terrain_normals"]
    TTS["terrain_tools"]
    NPS["native_probe"]
  end
  subgraph KERNEL["native kernels"]
    K1["apply_change_set"]
    K2["expand_offsets"]
    K3["search_region"]
    K4["build_outline"]
    K5["ray_voxel"]
    K6["build_snapshot, build_greedy"]
    K7["build_surface"]
    K8["build_marching"]
    K9["planar_loops"]
    K10["region_polygons"]
    K11["dissolve_surface, merge_planar_regions, dissolve_collinear, dissolve_coplanar"]
    K12["assign_uvs"]
    K13["gif_index_image, gif_lzw_encode"]
    K14["spray_candidates"]
    K15["terrain_sample_map"]
    K16["terrain_smooth_fields"]
    K17["terrain_surface_along, terrain_surface_batch"]
    K18["terrain_collect_steps, terrain_build_steps"]
    K19["count_values"]
  end
  subgraph BENCH["tests/benchmarks"]
    SW["stroke_write"]
    MSP["mesher_phases"]
    MSU["marching_surface"]
    MPI["mesh_parallel"]
    TLC["terrain_latency"]
    SLC["spray_cost"]
    RCL["renderer_cycle"]
  end

  ERP -->|"surviving cells, chunk set, round trip"| K1
  PRP -->|"bulk stamp build"| K2
  RSP -->|"connected, disconnected, barrier, slice band"| K3
  OLP -->|"lattice, axis alignment, counts, determinism"| K4
  PKP -->|"hit cell and entry face"| K5
  MRP -->|"quads, lattice, normals, enclosure, translucency"| K6
  MRP -->|"textured patches and UV invariants"| K7
  PGE -->|"exact cell coverage on every mask"| K9
  PGE -->|"exact cell coverage on every fixture"| K10
  MSC -->|"watertight mesh, dissolve, atlas, chunks"| K8
  EXP -->|"export geometry and atlas look"| K8
  EXP -->|"simplified export mesh"| K11
  EXP -->|"one UV per vertex"| K12
  GEX -->|"index stream and whole file"| K13
  SPC -->|"distinct exposed cells at every width"| K14
  TER -->|"anchored surfaces on a rough fixture"| K15
  TER -->|"field weights inside the context"| K16
  TER -->|"open surface per normal and depth"| K17
  TTS -->|"Build steps and an empty-floor stroke"| K18
  TTS -->|"Build footprint"| K15
  NPS -->|"the library loads and reads packed arrays"| K19

  SW --> K1
  SW --> K2
  MSP --> K6
  MSP --> K7
  MSU --> K8
  MPI --> K6
  MPI --> K7
  TLC --> K16
  TLC --> K17
  SLC --> K14
  RCL --> K7
```

The scenes keep their names and now assert behaviour. Each scene checks a property of the result, not equality with a second implementation. The library is mandatory, so no scene can run with a kernel absent.

`erase_parity` erases eleven fixtures through a selection mask. It checks the surviving cells, the erased cells, the chunk set, a mixed batch, a cancellation, a document round trip and undo. `paint_strokes` builds a bulk brush stamp. `region_search_parity` checks connected and disconnected membership, the seed contract, a barrier split, the slice band, the batch cursor and both tool workflows. `outline_parity` checks the lattice, the axis alignment, the segment counts, determinism and the preview cache. The pick scenes check the hit cell and the entry face.

`mesher_read_parity` checks whole quads, the half-integer lattice, unit smooth normals, axis-aligned flat normals, the index range, enclosure and a translucent cell. Its second case checks the textured patch ids, UVs, normals and atlas. `planar_geometry` checks exact cell coverage through the native loops and through the native polygons on every mask and edge fixture. The marching scenes check the bridge, the chunk ownership, the dissolve, the atlas patch and the snapshot hash. The export scenes check the simplified mesh, the atlas look and one UV per vertex. `gif_export` checks the index stream and the whole file.

`terrain_normals` checks that each returned cell is occupied and open toward its normal, that the smooth weights stay inside their context, and that the sample map anchors a live surface and rejects a buried one. `terrain_tools` runs the Build steps and the first stroke on an empty floor. `native_probe` checks that the library loads and reads packed arrays.

`terrain_occupancy`, `surface_key` and `primitive_field` held an oracle that copied GDScript code, not a kernel. They now check the occupancy halo, the packed surface key and the primitive raster.

The nine GDScript oracles are deleted, with `tests/primitive_field_parity.gd`, `tests/spray_reference.gd` and `tests/spray_reference_size.gd`. The golden set is deleted: `tests/golden_native.gd`, `tests/helpers/native_golden_fixtures.gd`, `tests/golden/capture_native.gd` and the seven JSON files. The coverage that is gone: exact equality of loops, polygons, meshes, keys and occupancy with a second implementation, the A/B timings against an oracle, the 189 marching entries, the 64 mesher entries, the 45 change-set grids, the 28-ray pick sweep and the 9-link 25-degree dissolve preset. The native loop build takes no checkpoint. That is not new: the old raw fallback only ran when the kernel returned no loops, so a run with the library never reached its cancel checks.

`count_values` has no dedicated scene of its own. `tests/native_probe.gd` covers it.

Four paths carry a GDScript body next to a kernel. `TerrainTool._apply_samples_body` serves Flatten. `VoxelPlanarRegion.triangulate` serves unit-loop groups. `VoxelSurface._finish` walks the projected blocky export. `VoxelSurfaceUv._finish_uvs` serves a mesh that already carries local UVs. Every other kernel reports an error and stops.

The Build apply does not fall back. `TerrainTool._apply_build_samples_native` returns 1 when it wrote the cells, 2 on a cancel checkpoint and 0 when it rejected its inputs. A 0 stops the job and writes nothing.

`VoxelMeshBuilder.run` checks each result before it reads a slot. A failed snapshot, a failed greedy scan or a failed textured surface clears the surface and stops.

### 3.1 The test kit

`addons/test_kit/run.gd` finds every `*.test.tscn` under `res://`, reads the case names from each root script with `addons/test_kit/test_case.gd`, and runs the scenes in one process. It writes reports to `res://.tests/` and exits non-zero when a scene fails. It runs every scene, because `MAX_FAILURES` is 0. A name on the command line selects a scene, and a case name selects one case. `addons/test_kit/selfcheck.gd` tests the kit itself.

`tests/test.gd` extends `addons/test_kit/test_case.gd` by path. It resets the document, the palette, the slice, the symmetry and every tool settings resource before each case. A scene that needs the editor inherits `tests/test_base.tscn`, whose `Main` child wires the viewport. A case that records no check fails.

No workflow runs the suite. `.github/workflows/build-presets.yml` builds the native library with `scons` and exports each runnable preset. It does not run `addons/test_kit/run.gd`, so a change is not gated by the tests.

---

## 4. Duplication

```mermaid
flowchart TD
  subgraph CPP["inside native/src/core"]
    D1["dissolve_rule.h:15-27 dissolve constants"]
    D2["dissolve_rule.h:135 fan_cut, :316 fan_triangulate"]
    M3["marching.cpp:693-706 dissolve state"]
    S3["simplify.cpp:1137 dissolve_straight"]
    S4["simplify.cpp:1253 dissolve_flat_faces"]
    U1["surface.cpp:183 append_unit_square"]
    U2["planar.cpp:757 unit_faces"]
    U3["planar.cpp:774 unit_square_faces"]
    HC["chunk_coords.h:18 chunk_coordinate"]
    T1["terrain.cpp:34 chunk_coordinate"]
    F1["finish.cpp:112 finish_surface"]
    L1["lve_native.cpp:1807 build_surface calls finish_surface"]
  end

  subgraph GD["GDScript copies"]
    G1["VoxelMarchingMeshBuilder.gd:52-58 dissolve constants"]
    G7["VoxelMeshSimplifier.gd:4-6 three constants"]
    G6["VoxelSurfaceCleanup.gd:16 unit-loop groups use REGION"]
  end

  D1 -.->|"seven of the thirteen"| G1
  D1 -.->|"three of them"| G7
  M3 -.->|"fan gate and walk"| D2
  S3 -.->|"scalar gates"| D2
  S4 -.->|"scalar gates"| D2
  F1 --> L1
  U1 -.->|"same quad, other winding"| U2
  U1 -.->|"same quad, other winding"| U3
  T1 -.->|"a second copy with a literal shift of 4"| HC
```

`marching.cpp` and `simplify.cpp` used to carry a private copy of the same small vector library. Both now include `native/src/core/vec_math.h`, which holds `Vec2`, `Vec3`, `Vec3i`, `Col`, the arithmetic operators, `dot`, `cross`, `length`, `normalized`, `position_key` and `clampd`. `planar.h` includes the same header, so `surface.cpp` and `planar.cpp` see one `Vec2`.

`round_half_away` lives in `native/src/core/rounding.h`. `surface.cpp` called the same rule `round_double`, and `finish.cpp` re-implemented it with a truncate and a compare. Both now call the one helper.

`marching.cpp` and `simplify.cpp` both remove vertices to flatten a surface. The rule and the fan triangulator now live in `native/src/core/dissolve_rule.h`. `fan_cut` at line 135 answers whether an ear can be cut. `fan_triangulate` at line 316 runs the ear walk and the closest-apex fan. The scalar gates serve both files. The vertex queue walk stays duplicated. `marching.cpp:2834` `dissolve_smooth_vertices` walks a `Surfaces` and reports its edge set. The simplifier walks a `Mesh` in `Dissolver.run` with its own compaction. Merging the loop means merging the mesh types. `marching.cpp` keeps its state in the members at 693 to 706. `simplify.cpp` has `dissolve_straight` at 1137 and `dissolve_flat_faces` at 1253.

`dissolve_rule.h` holds thirteen constants at lines 15 to 27. `VoxelMarchingMeshBuilder.gd` lines 52 to 58 restate seven of them, and only `DISSOLVE_LINK_LIMIT` is read, at line 98. `VoxelMeshSimplifier.gd` lines 4 to 6 hold a third copy of three of them, and all three are read.

A unit square polygon uses two index orders. `unit_square.h` holds `3,0,1,1,2,3`. `append_unit_square_order` serves three sites: `append_unit_square` in `surface.cpp`, and `triangles` and `unit_square_faces` in `planar.cpp`. `unit_faces` in `planar.cpp` keeps `0,1,2,0,2,3`, which is the other diagonal. The two orders describe the same quad, and the second one cannot move to the helper without changing the mesh.

`finish_surface` has one implementation, at `finish.cpp` line 112, and one caller. `build_surface` finishes its plan internally through it. The projected blocky export takes the other route: `VoxelSurface._finish` builds the vertices in GDScript, because the projected path uses the group index as the patch and appends no patch ids, which the native result cannot express without an atlas patch.

`chunk_coords.h` line 18 holds `chunk_coordinate`, and `outline.cpp`, `pick.cpp`, `region.cpp` and `spray.cpp` include it. `terrain.cpp` line 34 keeps a private copy of the same rule with a literal shift of 4. The shared header derives that shift from `CHUNK_SIZE`.

---

## 5. Simplification targets

The table ranks the targets by value over risk. Value is what the change removes. Risk is the chance that it alters output. Every row names the check that proves the output did not change. A row with no proof is not ready to start.

Section 3 lists the deleted goldens and references. A row whose proof named one names the behavioural scene that holds the same kernel now.

### 5.1 Applied

| Id | Change | Commit | Proof |
| --- | --- | --- | --- |
| 1 | The dead write fallback that called `Chunk.apply_changes` is gone. The write reports the missing kernel and stops | `c45476c` | `erase_parity`, `fill_wand`, `paint_strokes` |
| 2 | The two scenes that measured `_collect_groups` and `run_groups` now build groups through `_groups_from_arrays`. `normal_geometry` runs 21 checks instead of 1 | `e124bfa` | both scenes, no `SCRIPT ERROR` |
| 4 | The runner runs every scene. `MAX_FAILURES` of 0 means no cap | `f6fa096` | a full run reaches every scene |
| 8 | One `_native()` helper replaces 27 copies of the guard, the report and the singleton lookup. `Kernels.gd` drops from 334 to 314 lines, and 324 with the version check | `b65f47b` | `native_probe` |
| 11 | `vec_math.h` holds the one copy of `Vec2`, `Vec3`, `Vec3i`, `Col`, the operators and the helpers. `marching.cpp` drops from 3466 to 3319 lines, `simplify.cpp` from 2062 to 1927 | `73b0a87` | `marching_snapshot`, `marching_dissolve`, `export_simplification` |
| 13 | `rounding.h` holds `round_half_away`. `surface.cpp` and `finish.cpp` use it instead of two other names | `73b0a87` | `mesher_read_parity`, `surface_rendering` |
| 7 | `VoxelFrame.pack_chunks(locations, chunks)` replaces the four hand-written packing loops. The helper never reads `chunk.location` | `eac1904` | `fill_wand`, `paint_strokes`, `region_search_parity`, `terrain_normals`, `terrain_occupancy` |
| 9 | The planar cleanup moves to `VoxelSurfaceCleanup.gd` and the UV pass to `VoxelSurfaceUv.gd`. `VoxelSurface.gd` drops from 805 to 534 lines and keeps one-line delegates. The review checks bring it to 548 | `a96f497` | `planar_geometry`, `surface_rendering`, the three export scenes |
| 3 | `expand_offsets` returns five slots on both paths, with the cancel flag in slot 0 | `0a2148a` | `fill_wand`, `erase_parity` |
| 10 | `change_set.h`, `region.h`, `expand.h`, `terrain.h` and `spray.h` alias `mesh_data.h` instead of restating 16 and 9 | `d6ce86e` | `spray_perf`, `region_search_parity` |
| 14 | `unit_square.h` holds the `3,0,1,1,2,3` order for `append_unit_square`, `triangles` and `unit_square_faces`. `unit_faces` keeps the other diagonal | `57ff509` | `planar_geometry` |
| 12 | `dissolve_rule.h` holds the thirteen constants, the term gates and the fan triangulator. `marching.cpp` 3319 to 3054 lines, `simplify.cpp` 1927 to 1663. The queue walk stays per mesh type | `b88978b` | `marching_dissolve`, `marching_snapshot`, `export_simplification` |
| 5 | `terrain_sample_map` takes 21 arguments, down from 29. The six field channels and the three known maps travel as four interleaved records, read through `TerrainSampleArgs`. `TerrainPreview` builds the field array and one per-dab known record, not thirteen arrays | `bae2b31` | `terrain_normals`, the terrain scene set. The Build tap at radius 32 stays within 1.5 percent |
| 15 | `_take_atlas` replaces the two copies of the atlas block in `VoxelMeshBuilder.run` | `48be308` | `mesher_read_parity`, `surface_rendering` |

### 5.2 Open targets

| Id | Target | Evidence | Change | Proof | Risk |
| --- | --- | --- | --- | --- | --- |
| 16 | The vertex queue walk is duplicated. The rule and the fan triangulator are shared, the loop is not | `marching.cpp:2834` `dissolve_smooth_vertices` walks a `Surfaces`, `simplify.cpp:49` `Dissolver.run` walks a `Mesh` with its own compaction | One walk behind a mesh adapter | `marching_dissolve`, `export_simplification` | High. Moving the state machine is the visual quality path |

### 5.3 Considered and dropped

- The surface key is already content based and cached. `Chunk.content_key` returns its stored value while `voxel_revision` holds, so `_signature` pays one cache hit per neighbor, not a 4096-cell hash. A revision stamp would not remove that call.
- The mask and sample sizes are two values, and `probe()` reads the library version on every call. A shared header would not prevent a stale library, which is the real failure.
- The projected blocky export keeps its own GDScript vertex loop in `VoxelSurface._finish`. That loop is not a copy of `finish_surface`, because the projected path uses the group index as the patch and appends no patch ids, which the native result cannot express without an atlas patch.
- The six unused GDScript dissolve constants need a delete, not a unification. Six of the seven in `VoxelMarchingMeshBuilder.gd` are never read.
- The cached `available()` check costs one branch after the first call. No measurement shows it matters.
- Id 6 is dropped. The test-only availability switch is gone from `Kernels.gd`, and `tests/native_fallbacks` is deleted with the GDScript bodies. The library is mandatory, so no body runs without it.
- R6 is dropped. The golden capture and the seven fixtures are deleted with the set.

### 5.4 Review fixes

| Id | Change | Commit | Proof |
| --- | --- | --- | --- |
| R1 | A one-row material table is valid. Marching input is checked and the link limit is capped at 1024. Three bindings reject a slice axis outside -1 to 2. The burial step uses the cell centre | `1a3daea` | `native_probe`, `marching_mesh`, `terrain_normals` |
| R2 | One seam walk and one unit-square order. `seam.h` holds `seam_vertices` for `marching.cpp` and `simplify.cpp`. `chunk_coords.h` holds `chunk_coordinate` for `outline.cpp`, `pick.cpp`, `region.cpp` and `spray.cpp`. `Vec2` lives once in `vec_math.h`. `marching.cpp` 3054 to 3001 lines, `simplify.cpp` 1663 to 1576 | `1a3daea` | `marching_snapshot`, `marching_dissolve` |
| R3 | The builder, the export and the region search check a native result before they index it. The finish adds atlas patches after the kernel accepts | `e22df44` | `mesher_read_parity`, `export_simplification`, the full suite |
| R4 | The stroke surface maps travel in a `SurfaceCache`. A dab does not repack them. The build view covers the seed only where the kernel reads it | `d1679fc` | `terrain_normals`, the terrain scenes, `terrain_latency` |
| R5 | The parity scenes call the kernel entry points, so a silent kernel failure cannot pass. The textured path gains invariants | `f46f516` | `mesher_read_parity`, `region_search_parity` |

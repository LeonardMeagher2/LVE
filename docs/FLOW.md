# User flows

This document follows six user actions from the pointer event to the pixels in the viewport. Each section names the GDScript methods that run and the point where the C++ extension takes over. The text also marks the steps that would collapse if a stroke became one job. Today each pointer sample starts its own job.

## How to read this

- Every node names a real class, method, or file. Read the code before you trust a diagram.
- A blue node is the C++ boundary. `LVENativeKernels.<name>` is the GDScript call in `Globals/Native/Kernels.gd`. The binding is the same method in `native/src/lve_native.cpp`. The kernel is the matching function in `native/src/core/`. The next GDScript node is the return crossing.
- An amber node repeats for each pointer sample, seed, or dab today. The planned coalescing runs it once for the whole stroke. The stroke flows carry the most amber.
- The graphs mark no fallback node. Four paths still keep a GDScript body: `TerrainTool._apply_samples_body` for Flatten, `VoxelPlanarRegion.triangulate` for unit-loop groups, `VoxelSurface._finish` for the projected blocky export, and the local-UV branch of `VoxelSurfaceUv._finish_uvs`. The other kernels report an error and stop.
- A question in the prose marks a link that the code does not prove.

`Globals/Native/Kernels.gd` is the only door to the library. It holds `REQUIRED_VERSION`, which must equal `LVE_NATIVE_VERSION` in `native/src/lve_native.cpp`. Both hold 14 today. The library is mandatory. `State._ready` calls `available()` before anything else, pushes one error and quits with code 1 when the check fails. `available()` caches its answer after the first call and compares the library version with `REQUIRED_VERSION`. `probe()` reads the version on every call and reports a missing library once. Each kernel takes the singleton from `_native()`, which checks `available()` and reports the missing library once. The caller tests the size or the type of the result before it unpacks it.

Every tool is a `VoxelPlugin` under `/root`, added by `PluginHost`. A tool reads and writes the `State` autoload, and it reaches the viewport through `State.chunks_changed` and `State.cells_changed`. A tool never holds the renderer. `VoxelRenderer` listens to those signals and owns the mesh jobs.

| Flow | Entry point | Native kernels on the path |
| --- | --- | --- |
| Pencil stroke | `VoxelTool.handle_input` | `expand_offsets`, `apply_change_set`, `build_snapshot`, `build_surface`, `build_greedy` |
| Fill and wand | `FillTool.handle_input`, `WandSelectTool.handle_input` | `search_region`, `apply_change_set`, `build_outline` |
| Terrain drag | `TerrainTool.handle_input` | `terrain_sample_map`, `terrain_surface_batch`, `terrain_surface_along`, `terrain_collect_steps`, `terrain_build_steps`, `terrain_smooth_fields` |
| Outline and picking | `SelectionPlugin._on_selection_changed`, `VoxelPicking.start_pick` | `build_outline`, `ray_voxel` |
| Export | `ExportPlugin.export_gltf_settings`, `ExportPlugin.export_sprite_sheet_settings`, `ExportPlugin.export_gif_settings` | `build_snapshot`, `build_greedy`, `assign_uvs`, `sprite_sample`, both `gif_*` kernels |
| Undo and redo | `State.undo`, `State.redo` | none on the restore path |

---

## 1. Pencil stroke

The pointer press opens a `VoxelEditTransaction`. Each drag sample becomes a stroke segment. `StrokeTool` turns the segment into brush centers and starts a `BrushJob`. The job builds a `VoxelChangeSet` and hands it to `VoxelFrame.set_change_set`. The frame applies every chunk through `apply_change_set` in C++. Changed chunk locations go back to `StrokeTool._finish_edit`. That method publishes the edited chunks into the document frame and emits `State.chunks_changed`. `VoxelRenderer` then schedules one surface job per dirty chunk.

The stroke write path and the draw path are separate. Read them in that order.

### 1.1 Sample to changed chunks

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  IN["VoxelTool.handle_input"] --> AP["StrokeTool._apply_pick"]
  IN --> AST["StrokeTool._apply_stroke_to"]
  AST --> FIL["PixelPerfectStroke.feed / StrokeLine.cells"]
  FIL --> QC["StrokeTool._queue_centers"]:::perSample
  AP --> QC
  QC --> RS["StrokeTool._run_stroke"]:::perSample
  RS --> JOB["StrokeTool.BrushJob.run"]:::perSample
  JOB --> PAT["StampPattern.build_pattern / _settings.pattern"]
  PAT --> BULK{"bulk_build"}
  BULK -- "true" --> AO["VoxelChangeSet.add_offsets / add_offset_ids"]
  BULK -- "false" --> AC["VoxelChangeSet.add per cell"]:::perSample
  AO --> EX["LVENativeKernels.expand_offsets"]:::native
  EX --> CS["VoxelChangeSet"]
  AC --> CS
  CS --> DONE{"centers_are_final"}
  DONE -- "true" --> SCS["VoxelFrame.set_change_set"]
  DONE -- "false" --> EAC["VoxelFrame.EditJob.apply_change_set"]:::perSample
  EAC --> SCS
  SCS --> FLT["VoxelChangeSet.filtered"]
  SCS --> NAT["LVENativeKernels.apply_change_set"]:::native
  NAT --> FACE["VoxelFrame._touched_neighbors"]
  FACE --> SFIN["StrokeTool._finish_edit"]
  SFIN --> PUB["VoxelFrame.apply_published"]
  PUB --> EMIT["State.chunks_changed.emit"]:::perSample
  EMIT --> CELLS["State.cells_changed.emit"]:::perSample
```

The bulk branch builds the change set in C++ before the write. `BrushJob.run` takes it when the edit context is the identity and the brush has no dither. The brush must also not carry the `surface_only` flag. `add_offsets` serves a constant material. `add_offset_ids` serves one material per brush offset, for a stamp or a textured brush. The per-cell branch covers dither, the `surface_only` flag, and mirror contexts. The paint tools write faces through `_run_faces` and never take this cell path.

The bulk branch writes at once and does not test `centers_are_final`. The per-cell branch reaches `EditJob.apply_change_set` while the centers are still open. That method adds the mirror cells and then calls `set_change_set`.

The write itself runs per chunk. `VoxelFrame.set_change_set` loops over `changes.chunk_count()` and calls `_apply_changes_native` once for each chunk. A stroke that spans four chunks crosses into C++ four times per sample batch.

`VoxelFrame.set_change_set` has no GDScript fallback. When `_apply_changes_native` returns no result, `set_change_set` reports the missing kernel and returns an empty list. That code sits at `Globals/State/Document/VoxelFrame.gd` lines 924 to 926. The write stops instead of writing the cells in GDScript. A cancel checkpoint also returns an empty list. It runs before the first write for a change set of 4096 cells or more, and between chunks.

### 1.2 Changed chunks to installed surface

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  EMIT["State.chunks_changed"] --> UC["VoxelRenderer._update_chunks"]
  UC --> SCH["VoxelRenderer._schedule_update"]
  SCH --> FL["VoxelRenderer._flush_updates"]:::perSample
  FL --> CX["VoxelFrame.crosstalk_chunks"]:::perSample
  FL --> RQ["VoxelRenderer._request"]:::perSample
  CX --> RQ
  RQ --> SIG["VoxelRenderer._signature with Chunk.content_key"]:::perSample
  SIG --> PEND["_pending_surface_keys"]
  PEND --> US["VoxelRenderer._update_surfaces"]
  US --> LS["VoxelRenderer._launch_surface"]:::perSample
  LS --> TASK["WorkerThreadPool.add_task"]
  TASK --> GB["VoxelMeshBuilder.run"]
  GB --> SNAP["LVENativeKernels.build_snapshot"]:::native
  SNAP --> SHAPE{"snapshot has five arrays"}
  SHAPE -- "no" --> EMPTY["VoxelMeshBuilder._clear_surface"]
  SHAPE -- "yes" --> TM{"texture_materials and a frame"}
  TM -- "yes" --> NS["VoxelSurface.run_native"]
  TM -- "no" --> NG["LVENativeKernels.build_greedy"]:::native
  NS --> KS["LVENativeKernels.build_surface"]:::native
  KS --> UVS["VoxelSurfaceUv._finish_uvs"]
  NG --> CACHE["VoxelRenderer._cache_surface"]
  UVS --> CACHE
  CACHE --> INST["VoxelRenderer._install"]
  INST --> MI["MeshInstance3D"]
```

The surface job runs on a worker thread. `_update_surfaces` reaps a finished task and caches its surface. A chunk that is not ready stays in `_pending_surface_keys` until a later pass.

`_flush_updates` calls `VoxelFrame.crosstalk_chunks` for every changed cell. A cell on a chunk face asks for its own chunk and the chunks that share that face. A coalesced stroke could ask once per union of the affected chunks.

The renderer never clears `VoxelMeshBuilder.texture_materials`, so the viewport takes the `run_native` route and reaches `build_surface`. A blocky glTF export clears the flag and reaches `build_greedy` instead. `VoxelPreview` sets the flag for its solid preview from `use_material_atlas` only.

`_signature` hashes the content of every neighbor chunk. `VoxelFrame.Chunk.content_key` hashes the 4096-entry grid, the material table, the face overrides and the occupied count. The hash is cached against `voxel_revision`. The first request after an edit pays for the chunk and its neighbors.

`VoxelMeshBuilder.run` also stops early when the chunk is enclosed. The same path serves a failed `VoxelSurface.run_native` and a greedy result of the wrong shape. Each path calls `_clear_surface` and returns, so the last cached surface stays in place.

---

## 2. Fill and wand

A fill starts from one seed cell. `FillTool` copies the frame, then `VoxelRegionSearch.find` classifies cells. The native `search_region` walks the chunk grids in C++ and returns one flat cell array. The write path is the same one the pencil uses. Large fills stream batches through `VoxelRegionSearch.BatchQueue` and apply a bounded slice per frame.

The wand uses the same search and turns the result into a selection.

### 2.1 Seed to written cells

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  IN["FillTool.handle_input"] --> QS["FillTool._queue_seed"]:::perSample
  QS --> CP["FillTool._process_seeds / VoxelFrame.copy_frame"]
  CP --> FJ["FillJob.run"]:::perSample
  FJ --> FIND["VoxelRegionSearch.find"]
  FIND --> NF["VoxelRegionSearch._native_find"]
  NF --> SR["LVENativeKernels.search_region"]:::native
  SR --> FLAT["flat PackedInt32Array of cells"]
  FLAT --> STREAM{"stream callable"}
  STREAM -- "set" --> BQ["BatchQueue.push"]
  STREAM -- "empty" --> CELLS["matching cells Dictionary"]
  BQ --> SLICE["FillTool._apply_fill_slice"]:::perSample
  CELLS --> ACS["VoxelChangeSet.add_cells"]
  SLICE --> SET["VoxelFrame.set_change_set"]
  ACS --> SET
  SET --> AC["LVENativeKernels.apply_change_set"]:::native
  AC --> MARK["FillTool._mark_changed"]
  MARK --> FLUSHC["FillTool._flush_chunk_notifications"]
  FLUSHC --> EMIT["FillTool._emit_chunk_notifications"]
```

`_queue_seed` runs once for each press and once for each `driver_fill` call. A drag adds one seed per cell through `_enqueue_seed`. Each seed starts its own `FillJob`. The coalescing plan is not identical to the stroke case. A fill must finish its search before the next seed can use the new state.

`_fill_current` stops the seed loop when the document, the frame or the revision moved. `_flush_chunk_notifications` holds a notification back until the minimum frame gap passes, unless the caller forces it.

`search_region` gathers all chunk grids into four parallel `Array`s through `VoxelFrame.pack_chunks`. It builds that view on the GDScript side for every seed. That view is a per-seed cost that a stroke-level batch would not remove. The search has no GDScript fallback. A missing library fails the fill and reports an error. A cancelled search does not flush its last batch.

### 2.2 Wand to outline

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  IN["WandSelectTool.handle_input"] --> CMT["WandSelectTool._commit"]:::perSample
  CMT --> WJ["WandJob.run"]:::perSample
  WJ --> FIND["VoxelRegionSearch.find"]
  FIND --> SR["LVENativeKernels.search_region"]:::native
  FIND --> QUEUE["VoxelRegionSearch.BatchQueue"]:::perSample
  QUEUE --> DRAIN["WandSelectTool._drain_selection_batches"]
  DRAIN --> APPLY["VoxelSelection.add_range / erase_range"]
  APPLY --> PUB["WandSelectTool._publish_selection"]
  PUB --> SIG["State.selection_changed.emit"]
  SIG --> PLUG["SelectionPlugin._on_selection_changed"]
  PLUG --> SHOW["VoxelPreview.show_selection"]
  SHOW --> MASKS["VoxelSelection.mask_snapshot"]
  MASKS --> OUT["LVENativeKernels.build_outline"]:::native
  OUT --> MESH["VoxelPreview._install_surface"]
```

`_drain_selection_batches` applies a slice under the frame deadline. The progressive flag on `show_selection` routes the outline through `VoxelPreview._queue_stream` instead of the one-shot request.

---

## 3. Terrain drag

`TerrainTool` builds a `TerrainFrame` from the surface under the pointer. Each dab prepares a footprint of samples, groups them into steps, and writes cells. `TerrainPreview.compute_sample_map` decides the surface under every sample. The build tool then walks the steps in C++ through `terrain_build_steps`. The smooth tool uses a different path: `TerrainPreview.compute_smooth_fields` and `terrain_smooth_fields`.

The terrain kernels have no GDScript twin. `TerrainPreview.compute_sample_map` returns `{}` and `compute_smooth_fields` returns `[]` when the call fails, and `TerrainPrep.collect_steps` returns `[]`. Each failure pushes an error. A malformed kernel result therefore applies no cells and reports success, because an empty footprint is a valid stroke. The version gate and the binding tests make that path unreachable except for a build mismatch. `TerrainGeometry.surface_along` returns `VoxelPicking.NONE`. The build apply returns 0, and the job stops. The surface walk also reaches `TerrainGeometry.surface_batch` and `TerrainGeometry.surface_along_view`, which call `terrain_surface_batch` and `terrain_surface_along`.

`TerrainPreview.SurfaceCache` holds the known surface of an anchor and of a column. `compute_sample_map` packs both caches for the kernel. `_native_sample_map` writes a new base entry into the cache it is given. A dab reuses the cache of the stroke, so it does not repack stroke-long state. The native sample call is the only path. The ring walk uses the query context. The sample map and the hover surface do not.

A sample record also carries a seed. The build-step bounds include the seed only when the surface is `VoxelPicking.NONE`, because the kernel reads it only there.

### 3.1 Build dab

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  IN["TerrainTool.handle_input"] --> AP["TerrainTool._apply_pick"]:::perSample
  AP --> RUN["TerrainTool._run_dab"]:::perSample
  RUN --> JOB["TerrainTool.TerrainTickJob.run"]:::perSample
  JOB --> PREP["TerrainTickJob._prepare"]
  PREP --> CSM["TerrainPreview.compute_sample_map"]:::perSample
  CSM --> NSM["LVENativeKernels.terrain_sample_map"]:::native
  NSM --> SAMPLES["samples Dictionary keyed by anchor"]
  SAMPLES --> COL["TerrainPrep.collect_steps"]:::perSample
  COL --> NCS["LVENativeKernels.terrain_collect_steps"]:::native
  NCS --> STEPS["Array of step records"]
  STEPS --> BUILD["TerrainTickJob._apply_build_samples_native"]:::perSample
  BUILD --> NBS["LVENativeKernels.terrain_build_steps"]:::native
  NBS --> WRITES["writes and results PackedInt32Array"]
  WRITES --> CELLS["VoxelFrame.EditJob.apply_cells"]
  CELLS --> SET["VoxelFrame.set_change_set"]
  SET --> AC["LVENativeKernels.apply_change_set"]:::native
  AC --> FIN["TerrainTool._finish_tick"]
  FIN --> APR["VoxelFrame.apply_published"]
  APR --> EMIT["State.chunks_changed.emit"]
  FIN --> HOVER["TerrainTool._mark_hover_dirty"]
  HOVER --> INTENT["TerrainPreview.mark_intent"]
```

`_apply_build_samples_native` returns a status code. `1` means the native path wrote the cells. `2` means the job stopped on a cancel checkpoint. `0` means the call was unavailable or rejected its inputs. `_apply_samples` then returns null, so the job stops and writes nothing.

`_finish_tick` publishes the edited chunks only when the job wrote to a copy of the frame. A dab that fits under `INLINE_EDIT_LIMIT` writes the live frame and skips the publish.

`TerrainPreview.invalidate` marks the hover preview stale and cancels the running hover job. A `TerrainPreview.HoverJob` then rebuilds the preview through `compute_hover_frame` and `TerrainFrame.from_surface`.

### 3.2 Smooth dab

The smooth path replaces the sample map and the step walk. It computes one weighted field per mirror mask and then relocates occupied cells.

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  RUN["TerrainTool.SmoothJob.run"]:::perSample --> PREP["SmoothJob._prepare"]
  PREP --> SFF["TerrainPrep.smooth_surface_frame"]
  PREP --> SF["TerrainPrep.smooth_fields"]
  SF --> CSF["TerrainPreview.compute_smooth_fields"]:::perSample
  CSF --> NSF["LVENativeKernels.terrain_smooth_fields"]:::native
  NSF --> FIELDS["starts, counts, cells, weights"]
  FIELDS --> OCC["SmoothJob._occupancy"]
  OCC --> ADV["SmoothOperation.advance"]
  ADV --> CHG["additions and removals"]
  CHG --> APPLY["VoxelFrame.EditJob.apply_cells"]
  APPLY --> SET["VoxelFrame.set_change_set"]
  SET --> AC["LVENativeKernels.apply_change_set"]:::native
```

`TerrainPrep.smooth_fields` copies the edit context when the selection differs. Read `TerrainPrep.smooth_fields` before you change the field path, because the copy decides which cells the kernel filters.

---

## 4. Selection outline and picking

The outline is a set of line vertices around selected cells. The pick is the first occupied cell under a mouse ray. Both run in C++. `outline_parity` holds `build_outline` and the pick scenes hold `ray_voxel`.

### 4.1 Selection to outline

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  SEL["VoxelSelection update"] --> SIG["State.selection_changed.emit"]
  SIG --> PLUG["SelectionPlugin._on_selection_changed"]
  PLUG --> SHOW["VoxelPreview.show_selection"]
  SHOW --> LIMIT{"progressive"}
  LIMIT -- "false" --> REQ["VoxelPreview._request"]:::perSample
  LIMIT -- "true" --> STREAM["VoxelPreview._queue_stream"]:::perSample
  REQ --> MASKS["VoxelSelection.mask_snapshot"]
  STREAM --> MASKS
  MASKS --> JOB["VoxelPreview.PreviewJob.run"]
  JOB --> OEM["VoxelPreview._outline_from_masks"]
  OEM --> NAT["LVENativeKernels.build_outline"]:::native
  NAT --> VERTS["completed flag and PackedVector3Array"]
  VERTS --> INSTALL["VoxelPreview._install_surface"]
```

`_native_outline` flattens the three 16 by 16 masks of each chunk into one `Array`. The kernel needs `locations` in triples and `grids` in groups of three. A mask that is not a `PackedInt32Array` stops the call and the preview reports the error. No GDScript twin remains. `outline_parity` checks the result: every vertex on the half-integer lattice, every segment axis aligned, twelve segments for a solid cell, and a repeated build that gives the same vertices.

### 4.2 Mouse ray to cell

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  EV["VoxelTool.handle_input"] --> PS["VoxelTool.pick_start"]:::perSample
  PS --> SLICE{"State.slice_enabled"}
  SLICE -- "true" --> RV["VoxelPicking.start_pick"]:::perSample
  SLICE -- "false" --> RV
  RV --> NORD["VoxelFrame.get_bounds"]
  NORD --> NRV["LVENativeKernels.ray_voxel"]:::native
  NRV --> HIT["hit flag, cell, entry face"]
  HIT --> NONE{"hit"}
  NONE -- "no hit, slice" --> SLICEP["VoxelPicking.slice_pick"]
  NONE -- "no hit, no slice" --> GROUND["VoxelPicking.ground_pick"]
  HIT -- "yes" --> RES["PickResult target and add_target"]
```

`start_pick` calls `ray_voxel` once for each press. A drag continues on the stroke plane through `VoxelPicking.drag_pick`, which intersects the plane and pays no kernel. Diagram 1.2 shows the per-sample pattern on the draw side. No GDScript body remains. `screen_select`, `selection_interaction` and `sparse` check the hit cell and the entry face.

---

## 5. Export

Three exporters share the kernels. The GLTF path builds a blocky mesh for each frame in C++ and projects it into an atlas. `ExportJob.textured` selects the full chart atlas or the one-texel palette. The sprite sheet and the GIF sample the voxels on the CPU. `PixelSprites` builds one ray for each output pixel. `sprite_sample` marches the frame and returns the color, the entry face, the depth, and the material of each pixel. No viewport, mesher, or GPU is involved, so the sprite export works headless.

The turntable count comes from the sheet settings. With the turntable off, `ExportPlugin._view_count` returns 1. With it on, `_view_count` clamps the count to `MIN_VIEWS` 2 through `MAX_VIEWS` 64. The sprite sheet and the GIF read `views` from the settings dictionary and reject only a count below 1.

The tile follows the content bounds. A translation of the model does not move the sample. `center` chooses the anchor. When `center` is on, every view shares one anchor. A turntable then holds the model in place. When `center` is off, each view centres its own content box.

### 5.1 GLTF

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff

  IN["ExportPlugin.export_gltf_settings"] --> JOB["GLTFExport.ExportJob.run"]
  JOB --> BLOCK["GLTFExport.ExportJob._build_blocky_mesh"]
  BLOCK --> BCT["GLTFExport.ExportJob._build_blocky_chunk_task"]
  BCT --> BC["GLTFExport.ExportJob._build_blocky_chunk"]
  BC --> VMB["VoxelMeshBuilder.run"]
  VMB --> NG["LVENativeKernels.build_greedy"]:::native
  VMB --> SNAP2["LVENativeKernels.build_snapshot"]:::native
  BLOCK --> WELD["GLTFExport.ExportJob._weld_frame"]
  WELD --> BCHARTS["GLTFExport.ExportJob._blocky_charts"]
  BCHARTS --> PROJ["VoxelSurface.build_projected"]
  BCHARTS --> CHART["VoxelChartUVBake.build"]
  PROJ --> FIN["VoxelSurface._finish"]
  JOB --> ATLAS["VoxelAtlas.bake"]
  ATLAS --> UV["VoxelSurface.finish_shared_uvs"]
  UV --> KUV["LVENativeKernels.assign_uvs"]:::native
  UV --> DOC["GLTFExport.export_gltf writes GLTFDocument"]
```

The blocky path passes through `_finish`. Its groups come from the pressed arrays of its mesh, and the blocky export projects them. The projection reads the face material of each quad. The chart bake reads the same face material for each texel. A face override changes the atlas color and not the geometry. The projected call passes no corner occupancy, so `_finish` walks the vertex loop in GDScript. `finish_surface` has no binding, and `build_surface` is its only caller.

The UV pass at the end of `run_native` reaches `assign_uvs` through `_finish_uvs`. `VoxelSurfaceUv._finish_uvs` takes the local-UV branch only for a mesh that already carries `Mesh.ARRAY_TEX_UV2`. It has no per-patch loop for a missing kernel, so a failed call returns false and the surface is dropped. The blocky path reaches that pass.

When `textured` is false, which is the default, the blocky path uses one atlas texel per material. It projects each plane by its face material and adds a one-texel patch for each material. `_compact_frame` then removes unreferenced vertices and merges vertices with the same position, normal, and UV before the GLTF scene is written. It runs for both texture modes.

### 5.2 Sprite sheet and GIF

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff

  IN["ExportPlugin.export_sprite_sheet_settings"] --> PLAN["ExportPlugin._sprite_plan"]
  PLAN --> POSES["PixelSprites.poses"]
  PLAN --> BOX["PixelSprites.content_boxes"]
  PLAN --> RAYS["PixelSprites.build_rays"]
  PLAN --> LAYOUT["ExportPlugin.sheet_layout_tiles"]
  IN --> RS["ExportPlugin._render_sheet"]
  RS --> SMP["PixelSprites.sample"]:::native
  RS --> NORM["PixelSprites.normal_image"]
  RS --> SPEC["PixelSprites.specular_image"]
  RS -- "tiles" --> SIG["ExportPalette.adaptive_colors"]
  SIG --> ENC["GifEncoder.new"]
  ENC --> FRAME["GifEncoder.add_frame"]
  FRAME --> IDX["LVENativeKernels.gif_index_image"]:::native
  FRAME --> WRITE["GifEncoder._write_frame"]
  WRITE --> LZW["GifEncoder.lzw_encode"]
  LZW --> KLZW["LVENativeKernels.gif_lzw_encode"]:::native
  ENC -- "no error" --> FIN["GifEncoder.finish"]
  FIN --> FILE["ExportPlugin.export_gif_settings writes the file"]
```

`_sprite_plan` owns one `k` and one anchor for the whole sheet. It builds a pose for each turntable angle. The content box comes from the document bounds, so every frame shares the same anchor. The tile is the largest content box plus one pixel of padding on each side. With `center` on, every view uses the union of the view boxes, so the sheet keeps one ray grid and the model holds its place as the turntable turns. Off, each view centres its own box and the model moves between views.

Each axis pose is a parallel projection. The isometric pose is the two-to-one pixel projection, not a camera, and it faces the same corner as the editor isometric view. Only a 90 degree turntable turn keeps a voxel corner on a pixel boundary. The current view reads the rotation of the model camera. A perspective pose places the camera at `EditorCameraRig.fit_bounds`, the same fit distance that the viewport centre and the thumbnail camera use. The fit follows the field of view and stops one voxel beyond the bounding sphere, so a wide lens cannot put the camera inside the model. The preview zoom does not change the sprite. Each pixel then takes its own ray direction.

`sprite_sample` returns the RGBA bytes, the entry face, the depth, the material row, the material table, and the per-pixel normal. It stops at the first cell whose material alpha is one, so a translucent cell passes the ray. Each channel is `albedo * (1 - metallic) * (ambient + light * level) + emission`. The kernel adds `specular` only when it does not fold the specular into the level. It folds the specular when `ramp_steps` is two or more and metallic is below 0.5. The level is the clamped dot of the normal and the light direction, quantised into `ramp_steps` levels. With a fold, the level comes from the clamped dot plus the specular luma. The kernel clamps that sum to one before it quantises. A `dither_strength` from zero to one blends the Bayer threshold from the nearest step to the full four-by-four pattern. The specular term follows the forward renderer: GGX `D` with `a = max(roughness^2, 0.01)`, the height-correlated `V_GGX` visibility `0.5 / mix(2 * (N.L) * (N.V), (N.L) + (N.V), a)`, and Schlick Fresnel from `F0 = 0.04 + (albedo - 0.04) * metallic` and `f90 = clamp(16.5 * F0, metallic, 1)`. The light energy carries the renderer's pi factor, so the highlight is `fresnel * light * (N.L) * D * V_GGX`. The kernel does not quantise or dither the specular. With smooth normals it blends the corner normals of the struck face. When `shadows` is true and the face points at the light, the kernel marches one shadow ray from the hit point along the light direction. An opaque cell sets the level to zero and adds no specular. A translucent cell passes the ray. The export light Shadows choice sets that flag.

There are two stored lights. The editor light sits in `State.document.lighting_settings`. The export light sits in `State.document.export_settings.lighting`. `Viewport._save_document_lighting` writes the editor light when the viewport owns the document. `ExportPlugin._save_export_settings` writes the export light from the preview scene. The sprite and the model preview use the export light. `ExportPlugin._normalized_lighting` accepts both stored forms: the document form keeps the energy in the colour alpha, and the viewport form keeps it in `energy` and `ambient_energy`.

The sprite uses the light direction that the export light stores. The view lock stores the light direction relative to the camera in `view_basis`, so the light turns with the camera. In a locked turntable, the first tile uses the stored direction and each later tile turns the direction by its view angle. The light then stays at the same screen position and the model appears to rotate. In an unlocked turntable, every tile uses the stored direction, so the light sweeps across the model. A light edit in the export preview writes this direction.

The GDScript passes then quantise the shade to the document palette. The normal sheet encodes the returned normal. The specular sheet holds the material metallic and shininess.

Both `gif_*` kernels are small and pure. They take packed byte arrays and return packed byte arrays. No GDScript body remains. `gif_export` checks the index stream and the whole file. `sprite_sampling` checks the sampled pixels, the projections, the palette, the layout, and the byte-for-byte repeat.

---

## 6. Undo and redo

A stroke opens a transaction. `VoxelEditTransaction.begin` captures the chunks and the selection. `VoxelEditTransaction.finish` captures them again and builds a `Change` with both snapshots. `EditSession.finish_edit` adds the two restore calls to `UndoRedo` and commits the action without running it.

Undo swaps the chunk dictionaries back and asks the renderer to rebuild. The restore itself runs no kernel. The cost is the chunk copy and the surface rebuild.

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  EDIT["VoxelFrame.EditJob.apply_cells"]:::perSample --> SET["VoxelFrame.set_cells"]
  ACS["VoxelFrame.EditJob.apply_change_set"]:::perSample --> SCS["VoxelFrame.set_change_set"]
  SET --> SCS
  SCS --> AC["LVENativeKernels.apply_change_set"]:::native
  TX["VoxelEditTransaction.begin"] --> CAP["VoxelFrame.capture"]
  TX --> FIN["VoxelEditTransaction.finish"]
  HIST["EditSession.finish_edit"] --> FIN
  FIN --> DIFF["VoxelEditTransaction._chunks_equal"]
  HIST --> UR["UndoRedo.add_undo_method and add_do_method"]
  UR --> COMMIT["State._commit_history"]
  UNDO["State.undo"] --> POP["UndoRedo.undo"]
  POP --> REST["EditSession.restore_history_chunks"]
  REST --> RC["EditSession._restore_chunks"]
  RC --> SETDOWN["VoxelFrame.restore"]
  RC --> EMIT["EditSession.cells_changed"]
  EMIT --> RB["VoxelRenderer._update"]
```

`_chunks_equal` hands the pair to `_compare_chunks`, which compares each captured chunk with `VoxelFrame.Chunk.equals`. The compare skips the cell loop for two chunks that are the same object. A large stroke pays for the diff after the write.

`State.undo` and `State.redo` refuse to run while an edit transaction is open. `VoxelTool._end` closes the transaction before the next undo can start.

The MCP server is a second door to the same path. Each write tool uses the current tool, options and material. It commits one undo action through `State.commit_changes`, so an agent write lands on the path above. A user edit blocks an agent write. Read [MCP.md](MCP.md) for the tool list and the workspace rules.

The renderer path after `restore` is the same path as diagram 1.2, with an empty cell list. `VoxelRenderer._update` treats an empty list as a full rebuild.

# User flows

This document follows six user actions from the pointer event to the pixels in the viewport. Each section names the GDScript methods that run and the point where the C++ extension takes over. The text also marks the steps that would collapse if a stroke became one job instead of one job per pointer sample.

## How to read this

- Every node names a real class, method, or file. Read the code before you trust a diagram.
- A blue node is the C++ boundary. `LVENativeKernels.<name>` is the GDScript call in `Globals/Native/Kernels.gd`. The binding is the same method in `native/src/lve_native.cpp`. The kernel is the matching function in `native/src/core/`. The next GDScript node is the return crossing.
- An amber node repeats for each pointer sample, seed, or dab today. The planned coalescing runs it once for the whole stroke. The stroke flows carry the most amber.
- A slate node is a GDScript twin. It is the fallback that takes over when the library is absent. The tests use it as the parity reference.
- A question in the prose marks a link that the code does not prove.

| Flow | Entry point | Native kernels on the path |
| --- | --- | --- |
| Pencil stroke | `VoxelTool.handle_input` | `expand_offsets`, `apply_change_set`, `build_greedy`, `build_surface` |
| Fill and wand | `FillTool.handle_input`, `WandSelectTool.handle_input` | `search_region`, `apply_change_set`, `build_outline` |
| Terrain drag | `TerrainTool.handle_input` | `terrain_sample_map`, `terrain_collect_steps`, `terrain_build_steps`, `terrain_smooth_fields` |
| Outline and picking | `SelectionPlugin._on_selection_changed`, `VoxelPicking.start_pick` | `build_outline`, `ray_voxel` |
| Export | `ExportPlugin.export_gltf_settings`, `ExportPlugin.export_gif_settings` | `build_marching`, all four simplifier kernels, both `gif_*` kernels |
| Undo and redo | `State.undo`, `State.redo` | none on the restore path |

---

## 1. Pencil stroke

The pointer press opens a `VoxelEditTransaction`. Each drag sample becomes a stroke segment. `StrokeTool` turns the segment into brush centers and starts a `BrushJob`. The job builds a `VoxelChangeSet` and hands it to `VoxelFrame.set_change_set`. The frame applies every chunk through `apply_change_set` in C++. Changed chunk locations go back to `StrokeTool._finish_edit`. The job publishes the edited chunks into the document frame and emits `State.chunks_changed`. `VoxelRenderer` then schedules one surface job per dirty chunk.

The stroke write path and the draw path are separate. Read them in that order.

### 1.1 Sample to changed chunks

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff
  classDef twin fill:#4d5d6c,stroke:#2b363f,color:#ffffff

  IN["VoxelTool.handle_input"] --> AP["StrokeTool._apply_pick"]
  IN --> AST["StrokeTool._apply_stroke_to"]
  AST --> FIL["PixelPerfectStroke.feed / StrokeLine.cells"]
  FIL --> QC["StrokeTool._queue_centers"]:::perSample
  AP --> QC
  QC --> RS["StrokeTool._run_stroke"]:::perSample
  RS --> JOB["StrokeTool.BrushJob.run"]:::perSample
  JOB --> PAT["StampPattern.build_pattern / _settings.pattern"]
  PAT --> BULK{"bulk_build"}
  BULK -- "true" --> AO["VoxelChangeSet.add_offsets"]
  BULK -- "false" --> AC["VoxelChangeSet.add per cell"]:::perSample
  AO --> EX["LVENativeKernels.expand_offsets"]:::native
  EX --> CS["VoxelChangeSet"]
  AC --> CS
  CS --> SCS["VoxelFrame.set_change_set"]
  SCS --> FLT["VoxelChangeSet.filtered"]
  SCS --> NAT["LVENativeKernels.apply_change_set"]:::native
  SCS -.->|"empty result"| TWIN["Chunk.apply_changes"]:::twin
  NAT --> FACE["Chunk._face_bits to _touched_neighbors"]
  TWIN --> FACE
  FACE --> PUB["VoxelFrame.apply_published"]
  PUB --> EMIT["State.chunks_changed.emit"]:::perSample
```

The bulk branch builds the change set in C++ before the write. `BrushJob.run` takes it when the brush is uniform and the edit context is the identity. The per-cell branch covers dither, surface-only paint, and mirror contexts.

The write itself runs per chunk. `VoxelFrame.set_change_set` loops over `changes.chunk_count()` and calls `_apply_changes_native` once for each chunk. A stroke that spans four chunks crosses into C++ four times per sample batch.

### 1.2 Changed chunks to installed surface

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  EMIT["State.chunks_changed"] --> UC["VoxelRenderer._update_chunks"]
  UC --> SCH["VoxelRenderer._schedule_update"]
  SCH --> FL["VoxelRenderer._flush_updates"]:::perSample
  FL --> RQ["VoxelRenderer._request"]:::perSample
  RQ --> SIG["VoxelRenderer._signature with Chunk.content_key"]:::perSample
  SIG --> PEND["_pending_surface_keys"]
  PEND --> US["VoxelRenderer._update_surfaces"]
  US --> LS["VoxelRenderer._launch_surface"]:::perSample
  LS --> GB["VoxelMeshBuilder.run"]
  LS --> MB["VoxelMarchingMeshBuilder.run"]
  GB --> NS["VoxelSurface.run_native"]
  GB --> NG["LVENativeKernels.build_greedy"]:::native
  NS --> KS["LVENativeKernels.build_surface"]:::native
  MB --> NM["LVENativeKernels.build_marching"]:::native
  NG --> WTP["WorkerThreadPool surface job"]
  KS --> WTP
  NM --> WTP
  WTP --> CACHE["VoxelRenderer._cache_surface"]
  CACHE --> GATE["_consume_inflight and _group_ready"]
  GATE --> INST["VoxelRenderer._install"]
  INST --> MI["MeshInstance3D"]
```

`_flush_updates` calls `VoxelFrame.crosstalk_chunks` for every changed cell. With marching on, the reach is `VoxelMarchingMeshBuilder.MESH_PADDING`. A cell within that reach of a chunk face asks for up to 27 neighbor chunks. A coalesced stroke could ask once per union of the affected chunks.

`_signature` hashes the content of every neighbor chunk. `VoxelFrame.Chunk.content_key` hashes the 4096-entry grid and the material table. The hash is cached against `voxel_revision`, so the first request after an edit pays for the chunk and its neighbors.

`_group_ready` is the install gate. It holds a chunk surface back until each neighbor that shares a seam face has a cached or displayed surface. This keeps the seam consistent while chunks land out of order.

---

## 2. Fill and wand

A fill starts from one seed cell. `FillTool` copies the frame, then `VoxelRegionSearch.find` classifies cells. The native `search_region` walks the chunk grids in C++ and returns one flat cell array. The write path is the same one the pencil uses. Large fills stream batches through `VoxelRegionSearch.BatchQueue` and apply a bounded slice per frame.

The wand uses the same search and turns the result into a selection.

### 2.1 Seed to written cells

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff
  classDef twin fill:#4d5d6c,stroke:#2b363f,color:#ffffff

  IN["FillTool.handle_input"] --> QS["FillTool._queue_seed"]:::perSample
  QS --> CP["VoxelFrame.copy_frame"]
  CP --> FJ["FillJob.run"]:::perSample
  FJ --> FIND["VoxelRegionSearch.find"]
  FIND --> NF["VoxelRegionSearch._native_find"]
  NF --> SR["LVENativeKernels.search_region"]:::native
  FIND -.->|"absent or short result"| FC["_find_connected"]:::twin
  FIND -.-> FG["_find_occupied"]:::twin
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
  MARK --> EMIT["FillTool._emit_chunk_notifications"]
```

`_queue_seed` runs once for each press and once for each cell of a drag segment. Each seed starts its own `FillJob`. The coalescing plan is not identical to the stroke case here, because a fill must finish its search before the next seed can use the new state.

`search_region` gathers all chunk grids into four parallel `Array`s. It builds that view on the GDScript side for every seed. That view is a per-seed cost that a stroke-level batch would not remove.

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
  APPLY --> SIG["State.selection_changed.emit"]
  SIG --> PLUG["SelectionPlugin._on_selection_changed"]
  PLUG --> SHOW["VoxelPreview.show_selection"]
  SHOW --> MASKS["VoxelSelection.mask_chunks"]
  MASKS --> OUT["LVENativeKernels.build_outline"]:::native
  OUT --> MESH["VoxelPreview._install_surface"]
```

`_drain_selection_batches` applies a slice under the frame deadline. The progressive flag on `show_selection` routes the outline through `VoxelPreview._queue_stream` instead of the one-shot request.

---

## 3. Terrain drag

`TerrainTool` builds a `TerrainFrame` from the surface under the pointer. Each dab prepares a footprint of samples, groups them into steps, and writes cells. `TerrainPreview.compute_sample_map` decides the surface under every sample. The build tool then walks the steps in C++ through `terrain_build_steps`. The smooth tool uses a different path: `TerrainPreview.compute_smooth_fields` and `terrain_smooth_fields`.

### 3.1 Build dab

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  IN["TerrainTool.handle_input"] --> AP["TerrainTool._apply_pick"]:::perSample
  AP --> RUN["TerrainTool._run_dab"]:::perSample
  RUN --> JOB["TerrainTool.TerrainTickJob.run"]:::perSample
  JOB --> PREP["TerrainTool._prepare"]
  PREP --> CSM["TerrainPreview.compute_sample_map"]:::perSample
  CSM --> NSM["LVENativeKernels.terrain_sample_map"]:::native
  NSM --> SAMPLES["samples Dictionary keyed by anchor"]
  SAMPLES --> COL["TerrainPrep.collect_steps"]:::perSample
  COL --> NCS["LVENativeKernels.terrain_collect_steps"]:::native
  NCS --> STEPS["Array of step records"]
  STEPS --> BUILD["TerrainTool._apply_build_samples_native"]:::perSample
  BUILD --> NBS["LVENativeKernels.terrain_build_steps"]:::native
  NBS --> WRITES["writes and results PackedInt32Array"]
  WRITES --> CELLS["TerrainTool.apply_cells"]
  CELLS --> SET["VoxelFrame.set_change_set"]
  SET --> AC["LVENativeKernels.apply_change_set"]:::native
  SET --> PREV["TerrainPreview.invalidate"]
```

`_apply_build_samples_native` returns a status code. `1` means the native path wrote the cells. `2` means the job stopped on a cancel checkpoint. `0` means the native path was unavailable or rejected its inputs, and `_apply_samples_body` walks the steps in GDScript instead.

`TerrainPreview.invalidate` marks the hover preview stale. A `TerrainPreview.HoverJob` then rebuilds the preview through `compute_hover_frame` and `TerrainFrame.from_surface`.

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
  FIELDS --> ADV["SmoothOperation.advance"]
  ADV --> CHG["additions and removals"]
  CHG --> APPLY["TerrainTool.apply_cells"]
  APPLY --> SET["VoxelFrame.set_change_set"]
  SET --> AC["LVENativeKernels.apply_change_set"]:::native
  PREP --> OCC["SmoothJob._occupancy"]
```

`TerrainPrep.smooth_fields` copies the edit context when the selection differs. Read `TerrainPrep.smooth_fields` before you change the field path, because the copy decides which cells the kernel filters.

---

## 4. Selection outline and picking

The outline is a set of line vertices around selected cells. The pick is the first occupied cell under a mouse ray. Both run in C++ with a GDScript twin.

### 4.1 Selection to outline

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff
  classDef twin fill:#4d5d6c,stroke:#2b363f,color:#ffffff

  SEL["VoxelSelection update"] --> SIG["State.selection_changed.emit"]
  SIG --> PLUG["SelectionPlugin._on_selection_changed"]
  PLUG --> SHOW["VoxelPreview.show_selection"]
  SHOW --> LIMIT{"progressive"}
  LIMIT -- "false" --> REQ["VoxelPreview._request"]:::perSample
  LIMIT -- "true" --> STREAM["VoxelPreview._queue_stream"]:::perSample
  REQ --> MASKS["VoxelSelection.mask_chunks"]
  STREAM --> MASKS
  MASKS --> JOB["VoxelPreview preview job"]
  JOB --> NAT["LVENativeKernels.build_outline"]:::native
  NAT --> VERTS["completed flag and PackedVector3Array"]
  VERTS --> INSTALL["VoxelPreview._install_surface"]
```

`_native_outline` flattens the three 16 by 16 masks of each chunk into one `Array`. The kernel needs `locations` in triples and `grids` in groups of three. A mask that is not a `PackedInt32Array` stops the call and the preview reports the error. The GDScript reference is gone. `tests/golden/outline.json` holds the expected vertices.

### 4.2 Mouse ray to cell

```mermaid
flowchart TD
  classDef native fill:#123f63,color:#ffffff
  classDef twin fill:#4d5d6c,stroke:#2b363f,color:#ffffff
  classDef perSample fill:#7a4a00,stroke:#452a00,color:#ffffff

  EV["VoxelTool.handle_input"] --> PS["VoxelPicking.start_pick"]:::perSample
  PS --> SLICE{"State.slice_enabled"}
  SLICE -- "true" --> RV["VoxelPicking.ray_voxel"]:::perSample
  SLICE -- "false" --> RV
  RV --> NORD["VoxelFrame.get_bounds"]
  NORD --> NRV["LVENativeKernels.ray_voxel"]:::native
  NRV --> HIT["hit flag, cell, entry face"]
  HIT --> NONE{"hit"}
  NONE -- "no hit, slice" --> SLICEP["VoxelPicking.slice_pick"]
  NONE -- "no hit, no slice" --> GROUND["VoxelPicking.ground_pick"]
  HIT -- "yes" --> RES["PickResult target and add_target"]
```

`ray_voxel` runs on every pick, so a dragging pointer pays it once per sample. Diagram 1.2 shows the same per-sample pattern on the draw side. The GDScript reference is gone. `tests/golden/picking.json` holds the expected hit and entry face for every fixture ray.

---

## 5. Export

Two exporters share the renderer and the kernels. The GLTF path meshes each frame in C++ and then simplifies it. The GIF path renders each frame through a `SubViewport` and encodes the images.

### 5.1 GLTF

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff

  IN["ExportPlugin.export_gltf_settings"] --> JOB["GLTFExport.ExportJob.run"]
  JOB --> CHUNK["GLTFExport.ExportJob._build_marching_chunks"]
  CHUNK --> MB["VoxelMarchingMeshBuilder.run"]
  MB --> NM["LVENativeKernels.build_marching"]:::native
  CHUNK --> BODY["GLTFExport.ExportJob._build_chunk_shape"]
  BODY --> VMB["VoxelMeshBuilder.run"]
  VMB --> NG["LVENativeKernels.build_greedy"]:::native
  NM --> MERGE["GLTFExport.ExportJob._merge_marching_frame"]
  NG --> MERGE
  MERGE --> SIMP["GLTFExport.ExportJob._simplify_marching"]
  SIMP --> DS["VoxelMeshSimplifier.dissolve_surface"]
  DS --> KDS["LVENativeKernels.dissolve_surface"]:::native
  SIMP --> MP["VoxelMeshSimplifier.merge_planar_regions"]
  MP --> KMP["LVENativeKernels.merge_planar_regions"]:::native
  SIMP --> DC["VoxelMeshSimplifier.dissolve_collinear"]
  DC --> KDC["LVENativeKernels.dissolve_collinear"]:::native
  SIMP --> DP["VoxelMeshSimplifier.dissolve_coplanar"]
  DP --> KDP["LVENativeKernels.dissolve_coplanar"]:::native
  SIMP --> BAKE["VoxelChartUVBake"]
  BAKE --> DOC["GLTFDocument.append_from_scene and write_to_filesystem"]
```

`_simplify_marching` calls the simplifier six times. The order is dissolve, planar merge, dissolve again, collinear, coplanar, collinear again. `GLTFExport.gd` lines 698 to 738 hold that order.

### 5.2 GIF

```mermaid
flowchart TD
  classDef native fill:#123f63,stroke:#08283f,color:#ffffff

  IN["ExportPlugin.export_gif_settings"] --> RF["ExportPlugin._render_gif_frames"]
  RF --> VR["VoxelRenderer over a SubViewport"]
  VR --> NM["LVENativeKernels.build_marching"]:::native
  VR --> IMG["viewport texture get_image"]
  IMG --> FIT["ExportPlugin._fit_frames"]
  FIT --> PAL["ExportPalette.adaptive_colors"]
  PAL --> ENC["GifEncoder.new"]
  ENC --> FRAME["GifEncoder.add_frame"]
  FRAME --> IDX["GifEncoder._index_image"]
  IDX --> KIDX["LVENativeKernels.gif_index_image"]:::native
  FRAME --> WRITE["GifEncoder._write_frame"]
  WRITE --> LZW["GifEncoder.lzw_encode"]
  LZW --> KLZW["LVENativeKernels.gif_lzw_encode"]:::native
  ENC --> FIN["GifEncoder.finish"]
```

Both `gif_*` kernels are small and pure. They take packed byte arrays and return packed byte arrays. `GifEncoder.use_native` and `lzw_encode` both check the native result and fall back to `_index_image_reference` and `lzw_encode_reference`.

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
  FIN --> DIFF["VoxelEditTransaction._chunks_equal"]
  DIFF --> HIST["EditSession.finish_edit"]
  HIST --> UR["UndoRedo.add_undo_method and add_do_method"]
  UR --> COMMIT["State._commit_history"]
  UNDO["State.undo"] --> POP["UndoRedo.undo"]
  POP --> REST["EditSession.restore_history_chunks"]
  REST --> SETDOWN["VoxelFrame.restore"]
  SETDOWN --> EMIT["EditSession.cells_changed"]
  EMIT --> RB["VoxelRenderer._update"]
```

`_chunks_equal` compares each captured chunk with `VoxelFrame.Chunk.equals`. The compare falls back to a cell loop when the grids differ, so a large stroke pays for the diff after the write.

`State.undo` and `State.redo` refuse to run while an edit transaction is open. `VoxelTool._end` closes the transaction before the next undo can start.

The renderer path after `restore` is the same path as diagram 1.2, with an empty cell list. `VoxelRenderer._update` treats an empty list as a full rebuild.

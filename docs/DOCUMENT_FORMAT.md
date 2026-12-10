# LVE document format

Leonard's Voxel Editor uses one document encoding in two file types.

- `.lve` contains the binary document.
- `.lve.png` contains a PNG preview and the same binary document.

**Made with LVE.**

## Binary envelope

Version 4 uses this 16-byte header.
Header integers use little-endian byte order.

| Offset | Bytes | Contents |
| --- | --- | --- |
| 0 | 4 | Signature: `4C 56 45 00`, or `LVE` and a zero byte |
| 4 | 4 | Unsigned format version: `4` |
| 8 | 4 | Unsigned payload byte count |
| 12 | 4 | First four bytes of the SHA-256 digest of the payload |
| 16 | Variable | Godot 4 Variant binary payload |

The digest detects accidental corruption.
The digest does not authenticate a file.
Version 4 files store a SHA-256 prefix.
Versions 1 to 3 store a CRC-32.
The decoder accepts both forms.

The payload has no additional compression.
Octree leaves keep uniform voxel regions compact.
The Variant encoding is Godot-specific.

## Payload schema

The payload is an untyped dictionary with string keys.
All document fields are required, except the workspace fields and `size`.
Older version 3 files omit them.
A missing `size` means no document bound.
Older files can contain `mesh_style`.
The loader ignores that key.

| Key | Type | Contents |
| --- | --- | --- |
| `palette` | Untyped array | Ordered `PackedFloat32Array` material entries |
| `frames` | Untyped array | Frame dictionaries |
| `tags` | Untyped array | Animation tag dictionaries |
| `smooth_normals` | Boolean | Model shading option |
| `lighting` | Untyped dictionary | Editor lighting settings |
| `export` | Untyped dictionary | Export workspace settings |
| `material` | `PackedFloat32Array` | Active nine-float material. Optional. |
| `editing` | Untyped dictionary | Floor, slice, and symmetry setup. Optional. |
| `view` | Untyped dictionary | Editor view state. Optional. |
| `camera` | Untyped dictionary | Editor camera pose. Optional. |
| `edit_frame` | Integer | The frame that the editor shows. Optional. |
| `edit_tag` | Integer | The active animation tag, or -1. Optional. |
| `edit_playing` | Boolean | Whether animation playback runs. Optional. |
| `size` | `Vector3i` | Optional centered document size. Zero on an axis means that axis is infinite. |

Each frame has these fields.

| Key | Type | Contents |
| --- | --- | --- |
| `delay_ms` | Integer | Frame duration in milliseconds |
| `voxels` | Untyped array | `[4, chunk_records]` |

Each material holds nine floats: color RGBA, emission RGB, metallic, and roughness.
Palette entries and voxels use the same material layout.
The palette combines entries only when all nine values match.
Voxels store their own values, not palette indices.
Editing a swatch changes future strokes, not existing voxels.
The palette controls use the voxel color multiplied by emission strength for emission RGB.
Older independent emission RGB values remain stored until the color or emission strength changes.

Each chunk record is `[location, materials, nodes, faces]`.

- `location` is a `Vector3i` chunk coordinate.
- Each chunk contains 16 × 16 × 16 voxel positions.
- `materials` is a `PackedFloat32Array` with nine floats per material.
- Material index zero contains an empty material with Godot's `Color.TRANSPARENT`.
- `nodes` is a `PackedInt32Array` in depth-first order.
- A nonnegative node is a uniform leaf with that material index.
- A node of `-1` has eight children.
- Each child has half the parent's region size.
- Child index bits select X, Y, and Z offsets, in that order.
- No node can subdivide a one-voxel region.
- Every node must belong to the chunk tree.
- `faces` is a `PackedInt32Array` of pairs.
- Each pair holds a face key and a material index.
- The face key is `slot * 6 + face`.
- The slot is `x + 16 * (y + 16 * z)` in the chunk.
- The face index is `axis * 2` for a negative face and `axis * 2 + 1` for a positive face.
- A material index at a face must differ from the base material of its slot.
- The loader also reads voxel storage version 3.
- Version 3 records have no face list.

The loader also reads document versions 1 and 2.
Their color palettes receive black emission, metallic 0, and roughness 1.
The loader also reads voxel storage versions 1, 2, and 3.
Saving writes the current versions.

Palette PNG export stores colors only.
It does not store emission, metallic, or roughness.
The private `lvPL` PNG chunk stores the entry count, not material settings.
The importer uses this count to retain transparent colors from exported 16-pixel tiles.
Same-color variants become identical default materials after color-only import and combine into one swatch.

Each tag has `name`, `from`, `to`, `loop_mode`, and `repeats` fields.
Frame ranges are inclusive.
Loop modes are forward, reverse, ping-pong, and reverse ping-pong, numbered zero through three.
A repeat count of zero means continuous playback.

Editor lighting supports `basis`, `color`, `ambient_color`, `shadows`, `shaded`, `view_locked`, and `view_basis`.
Color alpha stores the light strength.
The view lock stores the light direction relative to the camera.

## Editor workspace state

The workspace fields restore the editor setup with the document.
Older files omit them.
A missing workspace field keeps the current editor setup.
Missing lighting uses the default lighting.
A missing camera frames the document content.

### `material`

`material` holds the active nine-float material.
A missing key keeps the current material.

### `editing`

`editing` supports these keys.

| Key | Type | Range |
| --- | --- | --- |
| `symmetry_axes` | Integer | Bit mask from 0 to 7 |
| `symmetry_origin` | `Vector3` | Finite cell position, snapped to half units |
| `floor_axis` | Integer | 0 for X, 1 for Y, or 2 for Z |
| `floor_index` | Integer | Cell index along the floor axis |
| `slice_layers` | Integer | 0 to 8 layers on each side of the floor |

A missing key keeps the current editing setup.

### Legacy `tools`

Older files hold the material and the editing setup under `tools`.
The loader reads `tools.material` and `tools.editing` when the new keys are absent.
The loader ignores `tools.active` and the plugin option entries.
Tool options are session state.
The file does not store them.
They start from the defaults in the plugin `.tres` files at every application start.
The stamp source and pattern are also not stored. They follow the document tab in memory.

### `view`

`view` supports these keys.

| Key | Type | Contents |
| --- | --- | --- |
| `grid` | Boolean | Whether the grid shows |
| `wireframe` | Boolean | Whether the view uses the wireframe draw mode |
| `orthographic` | Boolean | Whether the camera uses an orthographic projection |
| `view_mode` | Integer | 0 for none, 1 for pan, 2 for rotate, or 3 for the light handle |

Older files can also hold `environment_open`.
The editor ignores it.

### `camera`

`camera` supports `yaw`, `pitch`, `distance`, `initial_distance`, `target`, and `fov`.
`fov` is the perspective field of view in degrees.
The editor uses 10 to 135 degrees.
A value below 10 uses an orthographic view.
An orthographic view uses `fov` to frame the model.
The angle values are in radians.
`initial_distance` keeps the zoom percent stable.
A restored distance clamps to a view of eight voxels at the closest and to twice the model framing at the farthest.

### Frame and playback

`edit_frame` and `edit_tag` store the current frame and tag.
`edit_playing` opens the document with playback running.
Playback restarts at the start of its loop.
A reverse loop starts at the last frame.
Workspace changes do not mark the document as edited.

Export settings support these keys.

- `view`, `pixels_per_voxel`, `pixel_art`, `ramp_steps`, `dither`, `dither_strength`, `palette`, and `palette_size`
- `turntable`, `views`, `metadata`, `normal`, `specular`, `specular_intensity`, `center`, and `textured`
- `model_tag` and `sheet_tag`, with `-1` for all tags
- `lighting` and `camera`

Older files can also hold `automatic_size`, `frame_size`, `sprite_ortho`, `unlit`, `ao`, `outline`, `outline_color`, and `seam`.
The editor ignores these keys.
The editor type-checks all of them except `ao`.
A wrongly typed legacy value rejects the export block, and the file does not open.
A sprite sheet derives its tile from `pixels_per_voxel` and the content bounds.
The sprite projection follows the export camera.
The `center` and `sprite_center` choices centre every turntable view on one sheet anchor. Off, each view centres its own content box.
`normal` writes an aligned normal sheet with the sprite sheet.
`dither_strength` sets the Bayer dithering strength from zero to one.
Zero rounds to the nearest ramp step.
One uses the full four-by-four pattern.
The old `dither` flag is true when stepped shading is on and `dither_strength` is above zero.
`specular` writes an aligned specular sheet. Its red, green, and blue channels hold metallic. Its alpha holds `1 - roughness`. `specular_intensity` is a preview value. It is not baked into the sheet. The color sheet keeps the baked lighting.

Export lighting requires `basis`, `color`, `energy`, `ambient_color`, `ambient_energy`, `shadows`, and `shaded`.
It also supports `view_locked` and `view_basis`. The lock stores the light direction relative to the preview camera.
The sprite and the model preview use the export light.
A locked sprite light turns with each turntable view. An unlocked sprite light keeps one world direction.
Shadows affect the sampled sprite and the renderer. The sprite casts hard sampled shadows when the export light has shadows on.
Export camera settings support `yaw`, `pitch`, `distance`, `initial_distance`, `target`, `orthographic`, and `fov`.
Settings dictionaries can be empty when the document uses defaults.
If export lighting exists, its required fields must be present.

## Recovery copies

The editor writes a recovery copy of each edited document.
The copy sits next to the original with a `~` prefix, for example `~Pumpkin.lve`.
The copy uses the normal `.lve` encoding, so you can open it by hand.
A normal save or a discard deletes the copy.
An unsaved document uses `user://recovery/~Untitled-<id>.lve`.
A small manifest at `user://recovery/manifest.json` indexes the copies.
The editor offers the copies for recovery on startup.

The document size is centered on the origin and uses whole cells.
A size of `32` on an axis covers the cells `-16` through `15`.
A size of `33` covers `-16` through `16`.
A size of zero on an axis means that axis is infinite.
The file excludes script references, resources, source paths, geometry caches, selection, and undo history.

## PNG container

The PNG uses a transparent 256 × 256 preview of the first frame.
The preview uses saved editor lighting and an orthographic isometric camera.
Empty first frames produce transparent previews.

The private ancillary chunk type is `lvED`.
Its data is the complete binary envelope and payload described above.
The writer places one document chunk immediately before `IEND`.
Chunk lengths and CRC values use PNG's big-endian byte order.

The chunk name marks the data as unsafe to copy after pixel changes.
PNG editors can remove the chunk.
Image services can remove the chunk during resizing or re-encoding.

For every PNG, the Open command checks the document chunk first.
If its data is valid, the command opens the complete document.
Otherwise, the command imports the visible image through the Image importer.
Duplicate document chunks are invalid.
The `.lve.png` suffix identifies the file to users but is not required for loading.

## Validation and limits

The loader checks the envelope and CRC before decoding the payload.
It checks Variant types, counts, lengths, and nesting before calling `bytes_to_var()`.
It rejects objects, script-typed containers, and unsupported Variant types.
It validates all frames before expanding octree leaves into voxel dictionaries.

The current format uses these limits.

| Item | Limit |
| --- | --- |
| Complete file | 64 MiB |
| Animation frames | 10,000 |
| Animation tags | 10,000 |
| Tag name | 1,024 characters |
| Palette entries | 65,536 |
| Occupied voxels across all frames | 4,194,304 |
| Chunk records per frame | 65,536 |
| Absolute chunk coordinate on each axis | 65,535 |
| Materials per chunk, including the empty entry | 4,097 |
| Octree nodes per chunk | 4,681 |
| Variant nesting | 16 levels |
| Decoded Variant values | 1,000,000 |
| Frame duration | 1 through 86,400,000 milliseconds |
| Finite repeat count | 1 through 1,000,000 |

Voxel and palette material components must be finite and between zero and one.
Light color components and strengths must be finite and between zero and sixteen.
Lighting bases must be finite and invertible.
Camera and export values must satisfy their supported ranges.

Unsupported versions and invalid binary documents leave the current document unchanged.
Saving writes a temporary file beside the destination.
The writer replaces the destination only after the temporary write succeeds.
The document's save path changes only after the replacement succeeds.

The editor does not import `.tres` documents.

## References

- [Godot Variant binary serialization](https://docs.godotengine.org/en/stable/tutorials/io/binary_serialization_api.html)
- [PNG chunk naming](https://www.w3.org/TR/png-3/#5Chunk-naming-conventions)

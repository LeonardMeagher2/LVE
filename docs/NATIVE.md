# Native extension

The hot kernels run in a C++ GDExtension. The bindings come from godot-cpp. GDScript keeps orchestration, UI, document state, and history.

## Layout

- `godot-cpp/` is a submodule pinned to a commit. It holds the C++ bindings.
- `native/SConstruct` builds the extension.
- `native/src/lve_native.cpp` binds the methods of `LVENative`.
- `native/src/core/` holds the kernels. The kernels must not include Godot headers.
- `bin/lve_native.gdextension` names the library for each platform and target.
- `Globals/Native/Kernels.gd` is the GDScript door. It checks the library version at the first call. The project quits at startup when the check fails.

The built libraries are not tracked. Build them before you open the project or run tests.

## Build

Run the command for your platform from the `native/` folder.

| Platform | Command |
| --- | --- |
| Windows editor | `scons platform=windows arch=x86_64 target=template_debug -j8` |
| Windows export | `scons platform=windows arch=x86_64 target=template_release -j8` |
| Linux editor | `scons platform=linux arch=x86_64 target=template_debug -j8` |
| Linux export | `scons platform=linux arch=x86_64 target=template_release -j8` |
| macOS editor | `scons platform=macos arch=universal target=template_debug -j8` |
| macOS export | `scons platform=macos arch=universal target=template_release -j8` |
| Android debug APK | `scons platform=android arch=arm64 target=template_debug ndk_version=<version> -j8` |
| Android release APK | `scons platform=android arch=arm64 target=template_release ndk_version=<version> -j8` |

Set `ANDROID_HOME` to the Android SDK folder before an Android build. Set `ndk_version` to the folder name of an installed NDK under `ANDROID_HOME/ndk`. godot-cpp ignores `ANDROID_NDK_ROOT` when `ANDROID_HOME` is set.

The first build compiles the bindings. It takes several minutes. Later builds compile only the changed files.

Close every Godot process before you run `scons`. The link replaces `bin/lve_native.windows.template_debug.x86_64.dll` while the editor holds it. Windows allows a rename of the loaded file, and a rebuild after that rename leaves the running editor with a mapped image the linker no longer knows about. On 2026-12-01 an editor that stayed open through that sequence crashed with an access violation at address zero 3 minutes later. Renaming the loaded file to `*.stale` is not a workaround: it hides the lock and leaves the process running on a file that no longer exists at its path.

## Boundary rules

1. Register one class, `LVENative`. Give it no state that outlives a call.
2. Pass packed arrays, integers, booleans, and `Vector3i`. Do not pass a `Dictionary` of per-cell data.
3. Read an input array with `ptr()`. Write an output array with `resize()` and `ptrw()`.
4. Do not touch the scene tree, signals, or `ClassDB` from a worker thread. A stateless engine singleton is allowed off-thread when its method reads only its arguments. `Geometry2D` is the one current case. `triangulate_polygon_engine` in `native/src/lve_native.cpp` calls `Geometry2D::triangulate_polygon`, and `VoxelPlanarRegion._triangles` and `VoxelChartUVBake` call `Geometry2D` from group tasks too. In Godot 4.7 those methods are pure functions of their arguments and keep no state, but the documentation does not promise that. `register_types.cpp` calls `Geometry2D::get_singleton()` once on the main thread, so no worker task can race the lazy singleton binding.
5. Keep bounds checks in debug builds. A bad native write must not stop the editor.
6. Keep no GDScript twin of a kernel. A kernel is held by the behavioural scenes in [DEPENDENCIES.md](DEPENDENCIES.md). Give each new kernel a scene that checks the result a user sees.
7. Bump `LVE_NATIVE_VERSION` in `native/src/lve_native.cpp` and `REQUIRED_VERSION` in `Globals/Native/Kernels.gd` together when a binding changes. Both hold 14 now. A stale library then fails the version check instead of reading a wrong result.
8. An exception must not cross the binding. Open each bound method with `LVE_GUARD_BEGIN` and close it with `LVE_GUARD_END` before the last brace. A caught exception pushes one error that names the method, and the method returns its failure shape.

## Load check

The library is mandatory. `State._ready` calls `available()` before anything else. The guard pushes one error and quits with code 1 when the check fails. An older library also pushes the version error. `REQUIRED_VERSION` in `Globals/Native/Kernels.gd` and `LVE_NATIVE_VERSION` in `native/src/lve_native.cpp` are 14. The editor needs version 14 or newer.

The probe is not a startup test. A missing or old library stops the run in `State._ready` with exit code 1, before any scene runs. `tests/native_probe.gd` checks the version of a built library:

```text
godot --path . res://tests/native_probe.test.tscn
```

It passes when the library reports version 14 or newer.

## Sprite sample

`sprite_sample` in `native/src/core/sprite.cpp` marches one ray for each sprite pixel. It takes the packed frame chunks, the frame bounds, the ray array, the light direction, the light and ambient colours, the art scale, and the shade settings. `PixelSprites` builds the rays in GDScript. The kernel returns six arrays: the RGBA bytes, the entry face, the depth, the material row, the material table, and the per-pixel normal.

The kernel stops at the first cell whose material alpha is one. It reads a face override for the crossed face. It converts the material colour and the emission from sRGB to linear. It shades each channel as `albedo * (1 - metallic) * (ambient + light * level) + emission`, where `level` is the clamped dot of the normal and the light direction, quantised into `ramp_steps` levels. A step of zero or less keeps the dot unquantised. With two or more steps, the kernel adds the specular luminance to the dot before it quantises. The fold needs a metallic value below 0.5. The specular energy then reaches the result through the step index only, so one material shows only its own ramp steps. A metallic value of 0.5 or more keeps the additive specular. A step count below two also keeps it. Both cases shade each channel as `albedo * (1 - metallic) * (ambient + light * level) + specular + emission`. It can dither between the two nearest steps. A dither strength from zero to one blends the Bayer threshold from the nearest step to the full four-by-four pattern. The kernel takes the Bayer cell from the surface point in voxel space and the art scale. The pattern then belongs to the material and moves with the geometry. It writes the result after a linear to sRGB conversion. `ExportPlugin` passes the light and ambient colours in linear space. `tests/sprite_sampling.gd` holds the kernel.

The specular term uses the material metallic and roughness as stored, because the viewport samples the finish texture without a colour-space conversion. It matches `light_compute` in the forward renderer: GGX `D` with `a = max(roughness^2, 0.01)`, the height-correlated `V_GGX` visibility `0.5 / mix(2 * (N.L) * (N.V), (N.L) + (N.V), a)`, and Schlick Fresnel from `F0 = 0.04 + (albedo - 0.04) * metallic` and `f90 = clamp(16.5 * F0, metallic, 1)`. The kernel builds the half vector of the light direction and the view direction. The renderer scales the light energy by pi and divides it out of the diffuse term, so the kernel applies pi to the specular light only. A zero-length half vector and a shadowed face give no highlight.

With `smooth_normals` true it uses the same corner rule as `VoxelSurface._corner_normal`. A corner sums `0.5 - offset` over the occupied cells of its 2 by 2 by 2 block and normalizes the sum. The kernel bilinearly blends the four corners of the struck face at the hit point, and it keeps a corner cache for the call. A zero corner falls back to the face normal. The returned normal drives both the shade and the normal sheet.

## Verifying a kernel

There is no golden set and no capture step. Verify a kernel with the behavioural scene that holds it. Section 3 of [DEPENDENCIES.md](DEPENDENCIES.md) maps each kernel to its scene.

Run one scene:

```text
godot --path . res://tests/outline_parity.test.tscn
```

Run the full suite:

```text
godot --path . -s res://addons/test_kit/run.gd
```

A scene checks a property of the result, such as the surviving cells or the exact cell coverage. It does not compare bytes with a stored file. A case that records no check fails.

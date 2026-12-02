# Native extension

The hot kernels run in a C++ GDExtension. The bindings come from godot-cpp. GDScript keeps orchestration, UI, document state, and history.

## Layout

- `godot-cpp/` is a submodule pinned to a commit. It holds the C++ bindings.
- `native/SConstruct` builds the extension.
- `native/src/lve_native.cpp` binds the methods of `LVENative`.
- `native/src/core/` holds the kernels. The kernels must not include Godot headers.
- `bin/lve_native.gdextension` names the library for each platform and target.
- `Globals/Native/Kernels.gd` is the GDScript door. It checks the library version at the first call.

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
4. Do not touch the scene tree, signals, or `ClassDB` from a worker thread. A stateless engine singleton is allowed off-thread when its method reads only its arguments. `Geometry2D` is the one current case. `triangulate_polygon_engine` in `native/src/lve_native.cpp` calls `Geometry2D::triangulate_polygon`. It runs inside `WorkerThreadPool` tasks, through `build_surface` and `region_polygons`. The call is safe because `triangulate_polygon` keeps no state between calls.
5. Keep bounds checks in debug builds. A bad native write must not stop the editor.
6. Keep the GDScript path until a parity test covers the native kernel.
7. Bump `LVE_NATIVE_VERSION` in `native/src/lve_native.cpp` and `REQUIRED_VERSION` in `Globals/Native/Kernels.gd` together when a binding changes. A stale library then fails the version check instead of reading a wrong result.

## Load check

Run the probe test after you build:

```text
godot --path . res://tests/native_probe.test.tscn
```

The test fails when the library is missing. A warning names the build command.

## Golden fixtures

The tests compare the native output with frozen files under `tests/golden/`.
Freeze an output only after the GDScript reference agrees with it.
Run this command to capture the current native output:

```text
godot --headless --path . res://tests/golden/capture_native.tscn
```

The capture never writes a fixture.
It writes each result to `<name>.captured.json`, for example `tests/golden/marching.captured.json`. Git ignores those files.
Then it compares the captured text with the committed fixture, byte for byte.
It deletes the captured file when the text matches, so a clean run leaves no file behind.
It prints one line for each file: `match`, `differs`, or `missing`.
A difference, a missing fixture, or a failed capture makes the command exit non-zero.
Review the captured file, then move it over the fixture by hand. Commit both in one change.
The tool cannot re-bless a fixture on its own.

The mesher fixture under `tests/golden/mesher.json` was frozen from native output. The capture compared it with no GDScript reference, so the fixture records the native result alone.
Store a small output as values.
Store a large output as a count and a hash.
The hash is FNV-1a over the float32 bytes. It assumes a little-endian machine.
Keep the golden file with the code that produces it.

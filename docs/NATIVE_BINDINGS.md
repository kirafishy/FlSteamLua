# Native Steam bindings

The Steam worker calls the Windows x64 C ABI declared in
`native/steam_bridge/steam_bridge.h`. `tool/ffigen.dart` generates its Dart
bindings under `lib/src/third_party/`. Keep the bridge header
in the native CMake project so the DLL and generator use the same declarations.

Install LLVM for Windows and put its `bin` directory on `PATH`. The generator
uses `clang -print-resource-dir` to locate the matching C standard headers;
`package:ffigen` loads libclang. With the project's dependencies installed, run:

```powershell
dart run tool/ffigen.dart
dart analyze --fatal-infos
```

Regenerate the `.g.dart` file whenever the header changes. Keep the targeted
function inclusion list in the generator aligned with the methods used by
`NativeSteam`. Edit the generator and header instead of editing generated code.
The generated preamble retains the bridge's upstream zlib license notices.

The runtime continues to load `steam_bridge.dll` beside the per-AppID worker.
Binding generation is a development step; the application does not require
LLVM or ffigen on the user's machine.

The generated wrapper uses instance methods for the dynamically loaded DLL.
`RecordUse` applies to static/top-level functions and extension methods, so the
generator does not add that annotation or a native-assets tree-shaking map.

## Test the C ABI without Steam

The fixture DLL includes the production header and supplies deterministic
responses for all bridge methods. With CMake and Visual Studio C++ available:

```powershell
cmake -S test/achievements/fixtures -B build/steam_bridge_fixture -A x64
cmake --build build/steam_bridge_fixture --config Release
$env:FLSTEAMLUA_STEAM_BRIDGE_TEST_LIBRARY = (Resolve-Path build/steam_bridge_fixture/Release/steam_bridge_fixture.dll).Path
flutter test --no-pub --concurrency=1 test/achievements/native_steam_test.dart
```

These tests cover UTF-16 paths, UTF-8 text, signed and unsigned integer widths,
floating point values, save polling, binary ticket buffers and 64-bit handles.
They skip explicitly when the fixture path is absent. They exercise the Dart
facade and C ABI, and do not establish compatibility with a running Steam client.

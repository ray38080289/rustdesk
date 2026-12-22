# RustDesk Desktop v3 for Android ARM64

Use a Linux x86-64 host with Docker. Run one build at a time. The container
compiles the dedicated checkout in `src/`. Make subsequent edits there.

Start in an empty directory. The branch is based on upstream commit
`2bb79522c04a0b34952f7a86812be60884b824cf`.

```bash
git clone --branch android17-desktop-v3 --recursive https://github.com/ray38080289/rustdesk.git src
cp src/tools/android-arm64/{Dockerfile,run.sh,build.sh} .
bash run.sh full
```

The SDK setup accepts Android SDK licenses. Use only where authorized.
The Ubuntu image contains host tools. The container runs as the caller and
downloads the remaining toolchains into the writable cache. Keep the cache
private, including the Android debug keystore. Keep src/target, src/flutter/build
and generated bridge files for incremental builds. The build temporarily edits
Gradle properties and signing settings in src and restores them on normal exit.
Check git status before editing after any interrupted run.

```bash
# Kotlin or Dart changes with unchanged dependencies and FFI
bash run.sh apk
# Rust implementation changes
bash run.sh lib && bash run.sh apk
# Dependency or FFI changes
bash run.sh full
(cd out && sha256sum -c *.sha256)
```

The release-mode test APK uses `com.carriez.flutter_hbb.desktop` and a local
debug signature. Updates need the same signing key. Builds overwrite the
output for the same commit, including builds with uncommitted changes.

The workflow uses Flutter 3.24.5 for Android and bridge generation, Rust 1.75,
cargo-ndk 3.1.2, NDK r28c, JDK 17 and the upstream vcpkg revision. It builds
only arm64-v8a. The full build writes cache/{rust,dart,native}.log.
If a stage fails, run bash run.sh with sdk, native, rust, dart, bridge, lib or
apk to repeat that stage. Run subsequent stages as needed.
